/// Upstream-aligned pure-Dart [DigitalController] wrapping a mutable [Editor]
/// (VM-safe, zero browser imports).
///
/// Port of the non-DOM controller core from
/// `packages/digital/src/editor-digital/digital-controller.ts`.
library;

import '../components/component_registry.dart';
import '../decorations/builtin_highlights.dart';
import '../decorations/decoration_layers.dart';
import '../decorations/decorations.dart';
import '../editor/anchors.dart';
import '../editor/editor.dart';
import '../editor/editor_action.dart';
import '../editor/editor_state.dart';
import '../editor/extensions.dart';
import '../editor/find_session.dart';
import '../editor/foreign_change.dart';
import '../editor/mapping_log.dart';
import '../editor/proposals.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/find_matches.dart';
import '../state/position_mapping.dart';
import '../state/serialize/html_node.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import 'html_parser.dart';
import 'map_digital_key.dart';
import 'rich_clipboard.dart';
import 'selected_paragraphs.dart';

typedef DigitalControllerListener = void Function();

const FindStatus _emptyFindStatus = FindStatus(total: 0, activeIndex: -1);

/// Pure-Dart digital controller backed by a mutable [Editor].
///
/// Coordinates:
/// - Mutable [Editor] lifecycle (`editor`, `setEditor`, `subscribe`, `dispatch`, `dispose`)
/// - Extensions, named commands, keybindings, and `escapeWouldChange` gating
/// - [FindSession] (`findStart`, `findNext`, `findPrev`, `findClose`, `findStatus`,
///   `replaceActive`, `replaceAll`)
/// - [DecorationLayers] (host decorations with `basedOn` mapping, find, comments,
///   suggestions, and per-group suggestion styles)
/// - Versioning, [MappingLog], [AnchorSet], and [Proposal] dispatch
/// - [SelectedParagraphsTracker] (`selectedParagraphIds`)
/// - Rich 3-flavor clipboard helpers (`copyPayload`, `pastePayload`)
class DigitalController {
  Editor _editor;
  EditorSnapshot _rendered;
  final HtmlParser? _configuredHtmlParser;
  final ModConvention _modConvention;
  final Set<DigitalControllerListener> _listeners = {};
  final MappingLog _log = createMappingLog();
  final AnchorSet _anchors = createAnchorSet();
  final FindSession _find = createFindSession();
  final SelectedParagraphsTracker _selected = SelectedParagraphsTracker();
  DecorationLayers _layers = createDecorationLayers();
  late void Function() _unsubscribeEditor;
  bool _disposed = false;

  DigitalController._(
    Editor editor, {
    HtmlParser? htmlParser,
    List<Decoration>? decorations,
    ModConvention modConvention = ModConvention.ctrl,
  })  : _editor = editor,
        _rendered = editor.snapshot(),
        _configuredHtmlParser = htmlParser,
        _modConvention = modConvention {
    _ensureHtmlParser(_editor);
    _log.reset(_rendered.document);
    if (decorations != null) {
      _layers.setHost(_rendered.document, decorations);
    }
    _selected.sync(_rendered.document, _rendered.selection);
    _unsubscribeEditor = _editor.subscribe(_onEditorChange);
  }

  /// The live mutable [Editor] managed by this controller.
  Editor get editor => _editor;

  /// Whether [dispose] has been called.
  bool get isDisposed => _disposed;

  /// The host decoration layer, position-mapped through every edit since set.
  DecorationSet get decorations => _layers.host;

  /// All decoration layers merged bottom-to-top (suggestions, group styles,
  /// comments, find highlights, host decorations).
  DecorationSet get mergedDecorations => _layers.merged;

  /// The current document version token for [mapPosition], [createAnchor], and
  /// [setDecorations] (`basedOn`).
  Document get version => _rendered.document;

  /// Covered paragraph block IDs tracked incrementally for the live selection.
  Set<BlockId> get selectedParagraphIds => _selected.marked;

  /// Subscribe to controller updates (editor transitions, decoration / find
  /// changes, and [setEditor]). Returns the unsubscribe callback.
  void Function() subscribe(DigitalControllerListener listener) {
    _listeners.add(listener);
    return () {
      _listeners.remove(listener);
    };
  }

  /// Dispatches [action] to the underlying [Editor] (no-op after [dispose]).
  void dispatch(EditorAction action) {
    if (_disposed) return;
    _editor.dispatch(action);
  }

  /// Replaces the managed [Editor], unsubscribing from the previous one.
  ///
  /// Restarts the mapping log, advances existing anchors with [unknownMapping],
  /// resets all decoration layers and the find session, and re-syncs selected
  /// paragraphs. Passing the same [Editor] instance is a no-op.
  void setEditor(Editor nextEditor) {
    if (_disposed || identical(nextEditor, _editor)) return;
    final prev = _rendered;
    _unsubscribeEditor();
    _editor = nextEditor;
    _ensureHtmlParser(_editor);
    _unsubscribeEditor = _editor.subscribe(_onEditorChange);
    _rendered = _editor.snapshot();
    _log.reset(_rendered.document);
    _anchors.advance(prev.document, _rendered.document, unknownMapping);
    _layers = createDecorationLayers();
    _find.close();
    _selected.reset();
    _selected.sync(_rendered.document, _rendered.selection);
    _notifyListeners();
  }

  /// Runs a named command from `editor.config.extensions?.commands`.
  /// Returns whether the command existed and ran.
  bool runCommand(String name) {
    if (_disposed) return false;
    final resolved =
        resolveCommand(NamedKeyBinding(name), _editor.config.extensions);
    return resolved != null && resolved(_editor, dispatch);
  }

  /// Runs a [Command] directly against the current editor with this
  /// controller's [dispatch].
  bool executeCommand(Command command) {
    if (_disposed) return false;
    return command(_editor, dispatch);
  }

  /// Handles a key event: consults host `extensions.keymap` first (when not
  /// composing), then falls back to [mapDigitalKey] defaults with
  /// [escapeWouldChange] gating on `Escape`.
  ///
  /// Returns `true` when the key was handled or explicitly blocked by a `null`
  /// keymap binding, and `false` when the key should fall through to the host.
  bool handleKeyBinding(
    KeyEventLike event, {
    ModConvention? modConvention,
    bool? mac,
    bool? inListItem,
    bool isComposing = false,
  }) {
    if (_disposed) return false;
    final effectiveMod = modConvention ??
        (mac != null
            ? (mac ? ModConvention.meta : ModConvention.ctrl)
            : _modConvention);

    if (!isComposing) {
      final outcome = runKeyBinding(
        _editor.config.extensions,
        event,
        effectiveMod,
        _editor,
        dispatch,
      );
      if (outcome != KeyBindingResult.fallback) {
        return true;
      }
    }

    final effectiveInListItem = inListItem ??
        (getBlock(_editor.document, _editor.selection.focus.blockId)?.type ==
            'list-item');
    final action = mapDigitalKey(
      key: event.key,
      ctrl: event.ctrlKey,
      meta: event.metaKey,
      mac: effectiveMod == ModConvention.meta,
      shift: event.shiftKey,
      inListItem: effectiveInListItem,
    );
    if (action == null) return false;

    if (action is EscapeAction) {
      final registry =
          _editor.config.componentRegistry ?? createDefaultComponentRegistry();
      if (!escapeWouldChange(_editor, registry)) {
        return false;
      }
    }

    dispatch(action);
    return true;
  }

  // ─── Find / Replace ───────────────────────────────────────────────────────

  FindStatus findStart(String query, [FindMatchesOptions? options]) {
    if (_disposed) return _emptyFindStatus;
    _find.start(_editor.document, _editor.selection.focus, query, options);
    _layers.setFind(_rendered.document, _find.matches(), _find.activeIndex());
    _notifyListeners();
    return _find.status();
  }

  FindStatus findNext() {
    if (_disposed) return _emptyFindStatus;
    _find.next();
    _layers.setFind(_rendered.document, _find.matches(), _find.activeIndex());
    _notifyListeners();
    return _find.status();
  }

  FindStatus findPrev() {
    if (_disposed) return _emptyFindStatus;
    _find.prev();
    _layers.setFind(_rendered.document, _find.matches(), _find.activeIndex());
    _notifyListeners();
    return _find.status();
  }

  void findClose() {
    if (_disposed) return;
    _find.close();
    _layers.setFind(_rendered.document, const [], -1);
    _notifyListeners();
  }

  FindStatus findStatus() => _disposed ? _emptyFindStatus : _find.status();

  FindStatus replaceActive(String replacement) {
    if (_disposed) return _emptyFindStatus;
    final action = _find.replaceActiveAction(replacement);
    if (action != null) dispatch(action);
    return _find.status();
  }

  FindStatus replaceAll(String replacement) {
    if (_disposed) return _emptyFindStatus;
    final action = _find.replaceAllAction(replacement);
    if (action != null) dispatch(action);
    return _find.status();
  }

  // ─── Decoration Layers ────────────────────────────────────────────────────

  void setDecorations(List<Decoration> decorations, {Document? basedOn}) {
    if (_disposed) return;
    var current = decorations;
    if (basedOn != null && !identical(basedOn, _rendered.document)) {
      final mapping = _log.mappingFrom(basedOn);
      if (mapping == null) {
        current = const [];
      } else {
        current = mapDecorationSet(
          createDecorationSet(basedOn, decorations),
          _rendered.document,
          mapping,
        ).decorations;
      }
    }
    _layers.setHost(_rendered.document, current);
    _notifyListeners();
  }

  void setFindHighlights(List<TextMatch> matches, int activeIndex) {
    if (_disposed) return;
    _layers.setFind(_rendered.document, matches, activeIndex);
    _notifyListeners();
  }

  void clearFindHighlights() {
    if (_disposed) return;
    _layers.setFind(_rendered.document, const [], -1);
    _notifyListeners();
  }

  void setCommentHighlights(List<CommentHighlight> highlights) {
    if (_disposed) return;
    _layers.setComments(_rendered.document, highlights);
    _notifyListeners();
  }

  void clearCommentHighlights() {
    if (_disposed) return;
    _layers.setComments(_rendered.document, null);
    _notifyListeners();
  }

  void setSuggestionHighlights(List<SuggestionHighlight> highlights) {
    if (_disposed) return;
    _layers.setSuggestions(_rendered.document, highlights);
    _notifyListeners();
  }

  void clearSuggestionHighlights() {
    if (_disposed) return;
    _layers.setSuggestions(_rendered.document, null);
    _notifyListeners();
  }

  void setSuggestionStyles(SuggestionGroupStyle? styleOf) {
    if (_disposed) return;
    _layers.setSuggestionStyles(_rendered.document, styleOf);
    _notifyListeners();
  }

  // ─── Versioning, Anchors & Proposals ──────────────────────────────────────

  MappedPosition? mapPosition(
    Position pos,
    Document fromVersion, {
    Assoc assoc = Assoc.after,
  }) {
    if (_disposed) return null;
    return mapPositionFrom(_log, _rendered.document, fromVersion, pos, assoc);
  }

  Anchor? createAnchor(
    Position from, {
    Position? to,
    Document? basedOn,
    bool? inclusive,
    Assoc? assoc,
  }) {
    if (_disposed) return null;
    return _anchors.createAt(
      _log,
      _rendered.document,
      basedOn ?? _rendered.document,
      from,
      to,
      AnchorOptions(inclusive: inclusive, assoc: assoc),
    );
  }

  Future<ProposeResult> propose(Proposal proposal, {Document? basedOn}) {
    if (_disposed) {
      return Future.value(
        const ProposeRejected(InvalidProposalProblem('controller disposed')),
      );
    }
    return dispatchProposal(_editor, proposal, basedOn: basedOn);
  }

  // ─── Rich 3-Flavor Clipboard ──────────────────────────────────────────────

  /// Extracts a 3-flavor [ClipboardPayload] (`plainText`, `html`, `clip`) for
  /// the current selection.
  ClipboardPayload copyPayload({
    SuggestionView suggestionView = SuggestionView.suggesting,
    BlockIdAllocator? allocator,
  }) {
    return buildClipboardPayload(
      _editor.document,
      _editor.selection,
      suggestionView: suggestionView,
      allocator: allocator,
    );
  }

  /// Dispatches a unified [PasteAction] (`clip` > `html` > `text`) through
  /// [Editor.dispatch], using the configured [HtmlParser] (defaulting to
  /// [dartHtmlParser]) so paste participates in history and suggesting mode.
  void pastePayload({String? text, String? html, String? clip}) {
    if (_disposed) return;
    final hasText = text != null && text.isNotEmpty;
    final hasHtml = html != null && html.isNotEmpty;
    final hasClip = clip != null && clip.isNotEmpty;
    if (!hasText && !hasHtml && !hasClip) return;
    dispatch(PasteAction(
      text: hasText ? text : null,
      html: hasHtml ? html : null,
      clip: hasClip ? clip : null,
    ));
  }

  /// Disposes this controller, unsubscribing from the underlying [Editor] and
  /// clearing controller listeners. Idempotent.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _unsubscribeEditor();
    _listeners.clear();
  }

  void _ensureHtmlParser(Editor target) {
    final desired =
        _configuredHtmlParser ?? target.config.htmlParser ?? dartHtmlParser;
    if (identical(target.config.htmlParser, desired)) return;
    final c = target.config;
    target.setConfig(EditorConfig(
      containerWidth: c.containerWidth,
      now: c.now,
      suggestingAuthor: c.suggestingAuthor,
      componentRegistry: c.componentRegistry,
      pageConfig: c.pageConfig,
      attrRegistry: c.attrRegistry,
      htmlParser: desired,
      extensions: c.extensions,
    ));
  }

  void _onEditorChange(EditorChange _) {
    if (_disposed) return;
    final prev = _rendered;
    _rendered = _editor.snapshot();
    final next = _rendered;
    final docChanged = !identical(prev.document, next.document);
    final dirtyIds = _editor.lastDirtyIds;

    if (docChanged) {
      final mapping = transitionMapping(prev, _editor);
      _log.record(prev.document, next.document, mapping);
      _layers.advance(prev.document, next.document, dirtyIds, mapping: mapping);
      _anchors.advance(prev.document, next.document, mapping);
      if (_find.active) {
        final refreshed = _find.refresh(next.document, mapping);
        if (refreshed.changedBlocks == null) {
          _layers.setFind(next.document, _find.matches(), _find.activeIndex());
        } else {
          _layers.patchFind(
            next.document,
            _find.matches(),
            _find.activeIndex(),
            refreshed.changedBlocks!,
          );
        }
      }
    }

    _selected.sync(
      next.document,
      next.selection,
      dirtyIds: docChanged ? dirtyIds : null,
      previousDocument: prev.document,
    );
    _notifyListeners();
  }

  void _notifyListeners() {
    for (final listener in List<DigitalControllerListener>.of(_listeners)) {
      listener();
    }
  }
}

/// Creates a pure-Dart [DigitalController] wrapping a mutable [Editor].
///
/// Ensures [EditorConfig.htmlParser] defaults to [htmlParser] (or
/// [dartHtmlParser] when omitted) so [PasteAction] HTML decoding works out of
/// the box on both VM and Web.
DigitalController createDigitalController(
  Editor editor, {
  HtmlParser? htmlParser,
  List<Decoration>? decorations,
  ModConvention modConvention = ModConvention.ctrl,
}) {
  return DigitalController._(
    editor,
    htmlParser: htmlParser,
    decorations: decorations,
    modConvention: modConvention,
  );
}
