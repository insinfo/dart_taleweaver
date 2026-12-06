/// Browser DOM host for the framework-independent digital editor controller.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../cascade/attr_registry.dart';
import '../components/component_registry.dart';
import '../cursor/cursor_ops.dart' show caretBeforeMarkers;
import '../decorations/builtin_highlights.dart';
import '../decorations/decoration_layers.dart';
import '../decorations/decorations.dart';
import '../editor/anchors.dart';
import '../editor/editor_action.dart';
import '../editor/editor_state.dart';
import '../editor/extensions.dart'
    show Command, KeyBindingResult, KeyEventLike, ModConvention;
import '../editor/find_session.dart';
import '../editor/foreign_change.dart' show transitionMappingFromChange;
import '../editor/mapping_log.dart';
import '../editor/proposals.dart';
import '../perf/perf_trace.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/collab.dart' show subscribeForeignChanges;
import '../state/find_matches.dart';
import '../state/inline_content.dart';
import '../state/mark_attrs.dart';
import '../state/position_mapping.dart';
import '../state/serialize/fragment_clip.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import '../state/tw_doc.dart' show TwDoc;
import 'browser_selection_bridge.dart';
import 'cell_clip.dart';
import 'decorate_dom.dart' show decoIdAttr;
import 'decoration_pointer_dom.dart';
import 'digital_editor_host_config.dart';
import 'dom_browser_reconciler.dart';
import 'dom_text_diff.dart';
import 'editor_controller.dart';
import 'formatting_marks_style.dart';
import 'html_parser.dart';
import 'map_before_input.dart';
import 'map_digital_key.dart';
import 'platform_modifier.dart';
import 'render_to_dom.dart'
    show createEndAnchor, endAnchorAttr, suggestionIdAttr;
import 'rich_clipboard.dart';
import 'selected_paragraphs.dart';
import 'widget_caret_dom.dart';

/// Mounts a browser-flowed, DOM-backed Taleweaver editing surface.
///
/// The host deliberately owns only the contenteditable surface and its input
/// pipeline. Toolbars, ribbons, page views, rulers, and application styling
/// remain outside this class, so it can be embedded by any web framework.
class DigitalEditorHost {
  /// Parent supplied by the embedding application.
  final web.HTMLElement container;

  /// The real contenteditable element created under [container].
  final web.HTMLElement surface;

  /// Controller that owns all document mutations and history.
  final DigitalEditorController controller;

  /// Browser configuration selected at mount time.
  final DigitalEditorHostConfig config;

  /// Document that owns [surface] and emits `selectionchange`.
  final web.Document document;

  /// Window that owns the browser Selection API.
  final web.Window window;

  final DigitalDomReconciler _reconciler;
  final Map<BlockId, web.HTMLElement> _blockElements = {};
  final List<_DigitalDomListener> _listeners = [];

  late final BrowserSelectionBridge _selectionBridge;
  late final CellClip _cellClip;
  late final SelectedParagraphsTracker _selected;
  late final EditorStateListener _controllerListener;

  /// The document [_selected] was last synced against.
  State? _selectedSyncedState;

  /// View-only decoration layers (suggestion highlights, host group styles,
  /// comment highlights, find matches, host decorations), mapped through
  /// every document transition since they were set.
  final DecorationLayers _layers = createDecorationLayers();

  /// Recent document transitions, so decorations computed against an older
  /// document (`setDecorations(basedOn:)`) map onto the current one.
  final MappingLog _log = createMappingLog();

  /// The find / replace session (`findStart` … `findClose`).
  final FindSession _find = createFindSession();

  /// Host anchors (`createAnchor`), carried through every document
  /// transition.
  final AnchorSet _anchors = createAnchorSet();

  /// Peer-change observation (`config.remoteChanges`): the shared document
  /// observed and its unsubscribe callback.
  TwDoc? _observedDoc;
  void Function()? _unsubscribeRemote;

  /// Delegated pointer tracking over decorated DOM (only with
  /// `config.onDecorationPointer`).
  DomDecorationPointer? _pointer;

  /// The document the decoration layers were last advanced to.
  late State _layersDocument;

  /// The DOM selection focus captured at `compositionstart`: locates the
  /// composed block when the live selection has left the surface.
  web.Node? _compositionNode;

  /// The model range the active composition replaces, read from the first
  /// `insertCompositionText` target range (the DOM still matched the model
  /// then), with the document it refers to; null: the model selection.
  Selection? _compositionRange;
  State? _compositionRangeDocument;
  bool _compositionTargetSeen = false;

  /// The text the IME currently shows (`compositionupdate` /
  /// `insertCompositionText` data).
  String _compositionText = '';

  /// Blocks a native (non-cancelled) browser edit may touch, noted at its
  /// `beforeinput`; their DOM text is read back on `input`.
  Set<BlockId>? _nativeInputBlocks;

  bool _destroyed = false;
  bool _readOnly = false;
  bool _pendingDropBeforeInput = false;
  late final bool _mac;
  Selection? _lastSelectionNotification;
  late int _lastDocumentRevision;

  /// The shared document last rendered. Revisions count per document, so a
  /// replacement document (DOCX import, "Novo documento") can carry the same
  /// revision number as the one it replaces: identity tells them apart.
  TwDoc? _lastDocument;

  DigitalEditorHost._({
    required this.container,
    required this.surface,
    required this.controller,
    required this.config,
    required this.document,
    required this.window,
    required DigitalDomReconciler reconciler,
    required bool mac,
  })  : _reconciler = reconciler,
        _mac = mac,
        _readOnly = config.readOnly {
    _mount();
  }

  /// Creates and mounts a DOM surface below [container].
  ///
  /// Passing an existing [controller] lets an application share the document,
  /// undo history, or collaboration wiring it already owns. Otherwise a
  /// controller is created from [config]. The explicit [document] parameter is
  /// useful for an iframe or test document and takes precedence over config.
  static DigitalEditorHost mount(
    web.HTMLElement container, {
    DigitalEditorHostConfig config = const DigitalEditorHostConfig(),
    DigitalEditorController? controller,
    web.Document? document,
  }) {
    if (controller != null && config.initialEditorState != null) {
      throw ArgumentError(
          'controller e config.initialEditorState não podem ser usados juntos.');
    }
    final ownerDocument =
        document ?? config.document ?? container.ownerDocument ?? web.document;
    final ownerWindow =
        config.window ?? ownerDocument.defaultView ?? web.window;
    final mac = config.mac ?? isMacLikePlatform(ownerWindow.navigator);
    final components = config.componentRegistry ??
        config.editorConfig.componentRegistry ??
        controller?.config.componentRegistry ??
        createDefaultComponentRegistry();
    final attrs = config.attrRegistry ??
        config.editorConfig.attrRegistry ??
        controller?.config.attrRegistry ??
        createDefaultAttrRegistry();
    final editorConfig = _editorConfigFor(config.editorConfig, components,
        config.attrRegistry ?? config.editorConfig.attrRegistry);
    final effectiveController = controller ??
        DigitalEditorController(
          initial: config.initialEditorState ??
              createInitialEditorState(config: editorConfig),
          mac: mac,
          config: editorConfig,
        );
    final surface = ownerDocument.createElement('div') as web.HTMLElement;
    final reconciler = DigitalDomReconciler(
      host: surface,
      document: ownerDocument,
      components: components,
      attrs: attrs,
      suggestionView: config.suggestionView,
      templateBodyId: config.templateBodyId,
      embedBodyId: config.embedBodyId,
      templatePageNumber: config.templatePageNumber,
      templatePageCount: config.templatePageCount,
    );
    return DigitalEditorHost._(
      container: container,
      surface: surface,
      controller: effectiveController,
      config: config,
      document: ownerDocument,
      window: ownerWindow,
      reconciler: reconciler,
      mac: config.mac ?? effectiveController.mac,
    );
  }

  /// Current editor state. This is the same object exposed by [controller].
  EditorState get editorState => controller.editor;

  /// The selection bridge backed by the currently reconciled block elements.
  BrowserSelectionBridge get selectionBridge => _selectionBridge;

  /// The renderer-owned root below [surface].
  ///
  /// Browser-only presentation layers may place inert siblings before this
  /// node (for example physical-page decorations) without becoming part of
  /// the keyed document reconciliation contract.
  web.Element? get renderRoot => _reconciler.root;

  /// Returns the currently mounted DOM element for a model block.
  ///
  /// This is observational: callers must never mutate the returned keyed
  /// element.  Browser presentation layers use it to locate the physical page
  /// containing the editor's selection without rescanning or inventing an
  /// independent DOM-to-model mapping.
  web.HTMLElement? blockElement(BlockId blockId) => _blockElements[blockId];

  /// The text blocks whose paragraph mark (`¶`) the selection covers, drawn
  /// selected at their END anchor (a highlighted tracked `¶` glyph, or a
  /// generated `.tw-selected-mark` indicator).
  Set<BlockId> get selectedParagraphIds => _selected.marked;

  /// Whether this host has been destroyed.
  bool get isDestroyed => _destroyed;

  /// The host decoration layer, mapped through every edit since it was set.
  DecorationSet get decorations => _layers.host;

  /// Every decoration layer merged — what this host draws.
  DecorationSet get mergedDecorations => _layers.merged;

  /// The current document version (the token for `setDecorations(basedOn:)`,
  /// [mapPosition], [createAnchor] and [propose]).
  State get version => _layersDocument;

  /// Maps [position] in the older document [fromVersion] onto the current
  /// one; null when that version is no longer mappable (or after destroy).
  MappedPosition? mapPosition(Position position, State fromVersion,
      {Assoc assoc = Assoc.after}) {
    if (_destroyed) return null;
    return mapPositionFrom(_log, _layersDocument, fromVersion, position, assoc);
  }

  /// Tracks `[from, to]` (or the point [from]) through every later edit,
  /// undo and peer change. With [basedOn] the positions are in that older
  /// document and are mapped first; null when it can no longer be mapped or
  /// the content is gone (or after destroy).
  Anchor? createAnchor(Position from,
      {Position? to, State? basedOn, bool? inclusive, Assoc? assoc}) {
    if (_destroyed) return null;
    return _anchors.createAt(
      _log,
      _layersDocument,
      basedOn ?? _layersDocument,
      from,
      to,
      AnchorOptions(inclusive: inclusive, assoc: assoc),
    );
  }

  /// Applies a host [proposal] as one suggestion group (never moving the
  /// caret, never entering the user's undo stack) and reports the reducer's
  /// verdict. [basedOn] is the document the proposal was computed against
  /// (default: the current one); its ranges are mapped through the edits
  /// made since, and a range edited meanwhile is `stale`.
  Future<ProposeResult> propose(Proposal proposal, {State? basedOn}) {
    if (_destroyed) {
      return Future.value(const ProposeRejected(
          InvalidProposalProblem('controller destroyed')));
    }
    controller.dispatch(
        ProposeAction(proposal, basedOn: basedOn ?? controller.editor.state));
    final outcome = controller.editor.lastProposal;
    return Future.value(proposeResultOf(
        outcome != null && identical(outcome.proposal, proposal)
            ? outcome
            : null));
  }

  /// Runs the named host command (`EditorConfig.extensions.commands`).
  /// Returns whether it exists and ran.
  bool runCommand(String name) {
    if (_destroyed || _readOnly) return false;
    return controller.runCommand(name);
  }

  /// Runs a host [command] against the current state. Returns whether it
  /// ran.
  bool executeCommand(Command command) {
    if (_destroyed || _readOnly) return false;
    return controller.executeCommand(command);
  }

  /// Replaces the host decorations. They stay attached through later edits
  /// (position-mapped) until replaced; a decoration whose range is deleted
  /// disappears.
  ///
  /// [basedOn] is the document the decorations were computed against
  /// (default: the current one). A host that computes asynchronously passes
  /// it so its result is mapped through the edits made meanwhile; if that
  /// document is too old to map (outside the mapping log) the decorations are
  /// dropped rather than drawn on the wrong text.
  void setDecorations(List<Decoration> decorations, {State? basedOn}) {
    if (_destroyed) return;
    var current = decorations;
    if (basedOn != null && !identical(basedOn, _layersDocument)) {
      final mapping = _log.mappingFrom(basedOn);
      current = mapping == null
          ? const []
          : mapDecorationSet(
              createDecorationSet(basedOn, decorations),
              _layersDocument,
              mapping,
            ).decorations;
    }
    _layerOp((doc) => _layers.setHost(doc, current));
  }

  /// Highlights find matches ([activeIndex] emphasized); mapped through edits
  /// until cleared. Find highlights are ONE layer: this writes it directly,
  /// [findStart] takes it over while its session is open, and [findClose]
  /// clears it.
  void setFindHighlights(List<TextMatch> matches, int activeIndex) =>
      _layerOp((doc) => _layers.setFind(doc, matches, activeIndex));

  void clearFindHighlights() =>
      _layerOp((doc) => _layers.setFind(doc, const [], -1));

  /// Highlights comment ranges; re-resolved from live state on every edit.
  void setCommentHighlights(List<CommentHighlight> highlights) =>
      _layerOp((doc) => _layers.setComments(doc, highlights));

  void clearCommentHighlights() =>
      _layerOp((doc) => _layers.setComments(doc, null));

  /// Highlights pending suggestion ranges (and the tracked ¶ glyphs naming
  /// them); re-resolved from live state on every edit.
  void setSuggestionHighlights(List<SuggestionHighlight> highlights) =>
      _layerOp((doc) => _layers.setSuggestions(doc, highlights));

  void clearSuggestionHighlights() =>
      _layerOp((doc) => _layers.setSuggestions(doc, null));

  /// Host per-group styling of suggestions (e.g. per `metadata.source`), kept
  /// live through proposals, accept / reject and undo. `null` clears it.
  void setSuggestionStyles(SuggestionGroupStyle? styleOf) =>
      _layerOp((doc) => _layers.setSuggestionStyles(doc, styleOf));

  /// The suggestion view currently drawn (initially `config.suggestionView`).
  SuggestionView get suggestionView => _reconciler.suggestionView;

  /// Redraws the document in another suggestion [view] (Word's *Toda a
  /// marcação* / *Sem marcação* / *Original*). Display-only: no action is
  /// dispatched. The hidden runs of a final/original view are absent from
  /// the DOM, so hosts should keep such a view read-only.
  void setSuggestionView(SuggestionView view) {
    if (_destroyed || _reconciler.suggestionView == view) return;
    _reconciler.suggestionView = view;
    _reconciler.restore();
    _indexBlockElements();
    _remountSelectedParagraphs();
    _pointer?.sync();
    restoreSelection();
  }

  /// Whether Word's formatting marks (¶ after every paragraph, → on tabs)
  /// are shown — display-only CSS generated content
  /// (`formatting_marks_style.dart`); the document is untouched.
  bool get showFormattingMarks =>
      surface.classList.contains(formattingMarksClass);

  /// Shows or hides the formatting marks ("Mostrar/ocultar ¶").
  void setShowFormattingMarks(bool value) {
    if (_destroyed) return;
    setFormattingMarksVisible(surface, value);
  }

  /// The on-screen rects of a pending suggestion (the counterpart of print's
  /// `getSuggestionRangeRects`): its text's client rects + every boundary ¶
  /// glyph naming it (a paragraph / section-break suggestion covers no
  /// character). Empty when the suggestion has no live range.
  List<web.DOMRect> suggestionRects(SuggestionId suggestionId) {
    if (_destroyed) return const [];
    final state = controller.editor.state;
    final range = resolveSuggestionRange(state, suggestionId);
    if (range == null) return const [];
    // The tracked ¶ glyphs naming the suggestion (a ¶'s range covers no
    // character), in the range's blocks: O(its blocks).
    final generated = <web.DOMRect>[];
    final blocks = [
      ...?blocksBetween(state, range.start.blockId, range.end.blockId),
      range.end.blockId,
    ];
    for (final id in blocks) {
      final glyph = _blockElements[id]
          ?.querySelector(':scope > .tw-break-mark')
          ?.firstElementChild;
      if (glyph == null) continue;
      final named = (glyph.parentElement?.getAttribute(suggestionIdAttr) ?? '')
          .split(' ');
      if (!named.contains(suggestionId.value)) continue;
      _addRect(generated, glyph.getBoundingClientRect());
    }
    bool within(web.DOMRect r, web.DOMRect g) =>
        r.left >= g.left &&
        r.top >= g.top &&
        r.right <= g.right &&
        r.bottom <= g.bottom;
    final out = <web.DOMRect>[];
    final a = _selectionBridge.pointAt(range.start);
    final b = _selectionBridge.pointAt(range.end);
    if (a != null && b != null) {
      final r = (surface.ownerDocument ?? document).createRange();
      r.setStart(a.node, a.offset);
      r.setEnd(b.node, b.offset);
      // Zero-width rects (a caret-like edge, a generated anchor, the empty
      // slice at a block start) and rects inside a ¶ glyph / section-break
      // label (added once below) are not highlight area.
      final rects = r.getClientRects();
      for (var i = 0; i < rects.length; i++) {
        final rect = rects.item(i)!;
        if (rect.width > 0 &&
            rect.height > 0 &&
            !generated.any((g) => within(rect, g))) {
          _addRect(out, rect);
        }
      }
    }
    for (final g in generated) {
      _addRect(out, g);
    }
    return out;
  }

  /// Find / replace (same contract as the print controller): highlights
  /// every match, activates the first at/after the caret and scrolls it into
  /// view; matches are re-found after every edit while the session is open.
  /// Never moves the caret.
  FindStatus findStart(String query, [FindMatchesOptions? options]) {
    if (_destroyed) return _emptyFindStatus;
    _find.start(controller.editor.state, controller.editor.selection.focus,
        query, options);
    return _showFind(true);
  }

  FindStatus findNext() {
    if (_destroyed) return _emptyFindStatus;
    _find.next();
    return _showFind(true);
  }

  FindStatus findPrev() {
    if (_destroyed) return _emptyFindStatus;
    _find.prev();
    return _showFind(true);
  }

  void findClose() {
    if (_destroyed) return;
    _find.close();
    _layerOp((doc) => _layers.setFind(doc, const [], -1));
  }

  FindStatus findStatus() => _destroyed ? _emptyFindStatus : _find.status();

  /// Replaces the active match (one undo step); the session re-finds
  /// afterwards.
  FindStatus replaceActive(String replacement) {
    if (_destroyed) return _emptyFindStatus;
    final action = _find.replaceActiveAction(replacement);
    if (action != null) controller.dispatch(action);
    return _find.status();
  }

  /// Replaces every match (one undo step).
  FindStatus replaceAll(String replacement) {
    if (_destroyed) return _emptyFindStatus;
    final action = _find.replaceAllAction(replacement);
    if (action != null) controller.dispatch(action);
    return _find.status();
  }

  /// Whether user-originated edits are disabled.
  bool get readOnly => _readOnly;

  /// Alias retained for integrations that use the all-lowercase spelling.
  bool get readonly => readOnly;

  /// Dispatches a programmatic editor action and returns the resulting state.
  ///
  /// Read-only mode blocks browser-originated editing only; programmatic
  /// dispatch remains available for controlled/document-viewer integrations.
  EditorState dispatch(EditorAction action) {
    if (_destroyed) return controller.editor;
    return controller.dispatch(action);
  }

  /// Focuses the contenteditable surface and restores its model selection.
  void focus() {
    if (_destroyed) return;
    surface.focus();
    restoreSelection();
  }

  /// Restores [editorState]'s potentially multi-block, directional selection.
  void restoreSelection() {
    if (_destroyed || controller.isComposing) return;
    _selectionBridge.positionToDom(controller.editor.selection);
  }

  /// Changes whether browser input is accepted without remounting the editor.
  void setReadOnly(bool value) {
    if (_destroyed || _readOnly == value) return;
    _readOnly = value;
    // An in-flight IME composition is abandoned: its composed DOM text is
    // dropped and the DOM shows the last good projection again.
    if (value) cancelComposition();
    _applyEditability();
  }

  /// Whether an IME composition is in progress in this surface.
  bool get isComposing => controller.isComposing;

  /// The text the active IME composition currently shows (empty when none).
  String get compositionText => controller.isComposing ? _compositionText : '';

  /// Abandons an in-flight IME composition: nothing is committed, the
  /// composed DOM text is dropped and the last good projection is restored
  /// (wholesale, from the model). A no-op when not composing.
  void cancelComposition() {
    if (_destroyed || !controller.isComposing) return;
    controller.compositionCancel();
    _resetCompositionTracking();
    _dropComposedDom();
  }

  /// Alias for [setReadOnly].
  void setReadonly(bool value) => setReadOnly(value);

  /// Updates concrete PAGE/NUMPAGES values when this host renders a template.
  /// The call is display-only and does not dispatch an editor action.
  void setTemplatePageValues(int pageNumber, int pageCount) {
    if (_destroyed) return;
    _reconciler.setTemplatePageValues(pageNumber, pageCount);
  }

  /// Removes listeners, the reconciled DOM tree, and the generated surface.
  ///
  /// It is intentionally idempotent. A controller passed into [mount] is not
  /// destroyed because it may be shared by its embedding application.
  void destroy() {
    if (_destroyed) return;
    _destroyed = true;

    for (final listener in _listeners) {
      listener.target.removeEventListener(listener.type, listener.callback);
    }
    _listeners.clear();
    _unsubscribeRemote?.call();
    _unsubscribeRemote = null;
    _observedDoc = null;
    _pointer?.destroy();
    _pointer = null;
    controller.removeListener(_controllerListener);
    _cellClip.disconnect();
    _reconciler.destroy();
    _blockElements.clear();
    surface.contentEditable = 'false';
    surface.setAttribute('aria-readonly', 'true');
    config.onDestroy?.call(surface);
    if (surface.parentNode == container) {
      container.removeChild(surface);
    }
  }

  void _mount() {
    _configureSurface();
    container.appendChild(surface);
    // Clips hanging ¶ glyphs at their table cell's border box (cell-clip.ts);
    // a no-op without ResizeObserver.
    _cellClip = createCellClip(document, _isMountedBlockElement);
    // Draws every ¶ the selection covers selected (selected-paragraphs.ts);
    // a newly drawn indicator is handed to the cell clip.
    _selected = SelectedParagraphsTracker(onChange: _onSelectedParagraph);
    _layersDocument = controller.editor.state;
    _log.reset(_layersDocument);
    final initialDecorations = config.decorations;
    if (initialDecorations != null) {
      _layers.setHost(_layersDocument, initialDecorations);
    }
    _reconciler.mount(controller.editor.state, decorations: _layers.merged);
    _indexBlockElements();
    _syncSelectedParagraphs(controller.editor);
    _selectionBridge = BrowserSelectionBridge(
      surface,
      window: window,
      blockElementLookup: (id) => _blockElements[id],
      stateOf: () => controller.editor.state,
    );
    _lastSelectionNotification = controller.editor.selection;
    _lastDocumentRevision = controller.editor.state.doc.revision;
    _lastDocument = controller.editor.state.doc;
    _controllerListener = _onControllerState;
    controller.addListener(_controllerListener);
    _observeRemoteChanges();
    _installListeners();
    final onPointer = config.onDecorationPointer;
    if (onPointer != null) {
      _pointer = DomDecorationPointer(
        surface,
        () => _layers.merged,
        onPointer,
        (id) => _blockElements[id],
      );
    }
    restoreSelection();
    config.onMount?.call(surface);
  }

  void _configureSurface() {
    surface.setAttribute('data-tw-digital-surface', '');
    surface.setAttribute('role', 'textbox');
    surface.setAttribute('aria-multiline', 'true');
    surface.tabIndex = config.tabIndex;
    if (config.surfaceClassName != null) {
      surface.setAttribute('class', config.surfaceClassName!);
    }
    if (config.ariaLabel != null) {
      surface.setAttribute('aria-label', config.ariaLabel!);
    }
    for (final entry in config.surfaceAttributes.entries) {
      if (_hostOwnedAttributes.contains(entry.key.toLowerCase())) continue;
      surface.setAttribute(entry.key, entry.value);
    }
    _applyEditability();
  }

  void _applyEditability() {
    surface.contentEditable = _readOnly ? 'false' : 'true';
    surface.setAttribute('aria-readonly', _readOnly ? 'true' : 'false');
  }

  void _installListeners() {
    _listen(surface, 'beforeinput', _onBeforeInput);
    _listen(surface, 'keydown', _onKeyDown);
    _listen(surface, 'input', _onInput);
    _listen(surface, 'compositionstart', _onCompositionStart);
    _listen(surface, 'compositionupdate', _onCompositionUpdate);
    _listen(surface, 'compositionend', _onCompositionEnd);
    _listen(surface, 'compositioncancel', _onCompositionCancel);
    _listen(surface, 'copy', _onCopy);
    _listen(surface, 'cut', _onCut);
    _listen(surface, 'paste', _onPaste);
    _listen(surface, 'drop', _onDrop);
    _listen(surface, 'focus', _onFocus);
    _listen(surface, 'blur', _onBlur);
    _listen(document, 'selectionchange', _onSelectionChange);
  }

  void _listen(
      web.EventTarget target, String type, void Function(web.Event) handler) {
    final callback = handler.toJS;
    target.addEventListener(type, callback);
    _listeners.add(_DigitalDomListener(target, type, callback));
  }

  /// Observes peer writes to the shared document (`config.remoteChanges`):
  /// a transaction with a foreign origin is applied as one
  /// `ApplyForeignChangeAction` (rendered, selection / decorations / anchors
  /// rebased, never in the local undo stack). Follows the controller onto a
  /// replaced document.
  void _observeRemoteChanges() {
    if (config.remoteChanges != DigitalRemoteChanges.observe) return;
    final state = controller.editor.state;
    if (identical(_observedDoc, state.doc)) return;
    _unsubscribeRemote?.call();
    _observedDoc = state.doc;
    _unsubscribeRemote = subscribeForeignChanges(state, null, (dirtyIds) {
      if (_destroyed) return;
      controller.dispatch(ApplyForeignChangeAction(dirtyIds));
    });
  }

  void _onControllerState(EditorState state) {
    if (_destroyed) return;
    _observeRemoteChanges();
    final revision = state.state.doc.revision;
    final documentReplaced = !identical(state.state.doc, _lastDocument);
    final documentChanged =
        documentReplaced || revision != _lastDocumentRevision;
    _lastDocumentRevision = revision;
    _lastDocument = state.state.doc;
    _advanceLayers(state, documentChanged: documentChanged);
    if (documentChanged) {
      // Under an active IME composition the composed block (and any
      // structural change that would rebuild or remove it) is deferred.
      _reconciler.reconcile(state.state,
          decorations: _layers.merged, composing: _composingNode());
      _indexBlockElements();
      _remountSelectedParagraphs();
      _pointer?.sync();
    }
    _syncSelectedParagraphs(state);
    restoreSelection();

    final previousSelection = _lastSelectionNotification;
    if (previousSelection == null ||
        !selectionsEqual(previousSelection, state.selection)) {
      _lastSelectionNotification = state.selection;
      config.onSelectionChange?.call(state.selection);
    }
    if (documentChanged) config.onChange?.call(state);
    config.onStateChange?.call(state);
  }

  void _onBeforeInput(web.Event event) {
    if (_destroyed) return;
    final input = event as web.InputEvent;
    config.onBeforeInput?.call(input);
    if (input.defaultPrevented) return;
    if (_readOnly) {
      input.preventDefault();
      return;
    }

    // The clipboard handler is the single paste source. A browser drop is
    // normally handled by `drop`; its paired beforeinput is suppressed below,
    // while a standalone `insertFromDrop` remains a useful browser fallback.
    if (input.inputType == 'insertFromPaste' ||
        input.inputType == 'deleteByCut') {
      input.preventDefault();
      return;
    }
    if (input.inputType == 'insertFromDrop' && _pendingDropBeforeInput) {
      _pendingDropBeforeInput = false;
      input.preventDefault();
      return;
    }

    // The IME owns the DOM until `compositionend` (which commits once):
    // composition input is never cancelled nor dispatched, and the model
    // selection is not re-read from the composed DOM.
    if (_isCompositionInput(input.inputType) || controller.isComposing) {
      if (input.inputType == 'insertCompositionText') {
        _trackCompositionInput(input);
      }
      return;
    }

    // Capture these while the browser's original nodes are still mounted.
    final domSelection = _selectionBridge.readDomSelection();
    final targetRanges = _targetRanges(input);
    _syncSelection(domSelection);

    // A non-cancelable input (e.g. some Android keyboard deletions) mutates
    // the DOM whatever we do: dispatching it too would apply it twice. Let
    // the browser edit, then read the text back on `input`.
    if (!input.cancelable) {
      _noteNativeInput(targetRanges);
      return;
    }

    final action = controller.beforeInput(DigitalInputEvent(
      inputType: input.inputType,
      data: input.data,
      dataTransferText: _plainText(input.dataTransfer),
      // `deleteByCut`/`deleteByDrag` is specified to use the live selection;
      // other commands prefer their target range when one is supplied.
      selection: input.inputType == 'deleteByDrag'
          ? controller.editor.selection
          : null,
      targetRanges: targetRanges,
    ));
    if (action != null) {
      input.preventDefault();
      _nativeInputBlocks = null;
    } else {
      // Unhandled: the browser edits natively; read it back on `input`.
      _noteNativeInput(targetRanges);
    }
  }

  static bool _isCompositionInput(String inputType) =>
      inputType == 'insertCompositionText' ||
      inputType == 'deleteCompositionText' ||
      inputType == 'insertFromComposition';

  /// Records the model range a composition replaces from its FIRST
  /// `insertCompositionText` (the DOM still matches the model then): the
  /// caret, the selection it replaces, or — on Android — the existing word
  /// the keyboard re-opened for composition.
  void _trackCompositionInput(web.InputEvent input) {
    if (!controller.isComposing) {
      // Some engines send composition input without `compositionstart`.
      if (_readOnly) return;
      _beginComposition();
    }
    final data = input.data;
    if (data != null) _compositionText = data;
    if (_compositionTargetSeen) return;
    _compositionTargetSeen = true;
    final ranges = _targetRanges(input);
    if (ranges.isEmpty) return;
    _compositionRange = ranges.first;
    _compositionRangeDocument = controller.editor.state;
  }

  /// Notes the blocks a native edit may touch (the selection's and the
  /// target ranges' blocks).
  void _noteNativeInput(List<Selection> targetRanges) {
    final selection = controller.editor.selection;
    _nativeInputBlocks = {
      selection.anchor.blockId,
      selection.focus.blockId,
      for (final range in targetRanges) ...[
        range.anchor.blockId,
        range.focus.blockId,
      ],
    };
  }

  /// `input` fires only for an edit the browser made itself (every handled
  /// `beforeinput` is cancelled): spellcheck / autocorrect replacements
  /// without target ranges, non-cancelable or unmapped input types. Read the
  /// edited block's DOM text back into the model as one replacement, or —
  /// when that is not possible — repair the DOM from the model.
  void _onInput(web.Event event) {
    if (_destroyed || _readOnly) return;
    final input = event as web.InputEvent;
    if (controller.isComposing ||
        input.isComposing ||
        _isCompositionInput(input.inputType)) {
      return;
    }
    final candidates = _nativeInputBlocks ?? _blocksAtDomSelection();
    _nativeInputBlocks = null;
    if (candidates.length == 1 && _readBackBlock(candidates.single)) return;
    _repairDom();
  }

  Set<BlockId> _blocksAtDomSelection() {
    web.Node? cur = window.getSelection()?.focusNode;
    if (cur == null || !surface.contains(cur)) return const {};
    while (cur != null && !cur.isSameNode(surface)) {
      if (cur.nodeType == web.Node.ELEMENT_NODE) {
        final raw = (cur as web.Element).getAttribute('data-block-id');
        if (raw != null && raw.isNotEmpty) return {BlockId(raw)};
      }
      cur = cur.parentNode;
    }
    return const {};
  }

  /// Reads [id]'s DOM text back and dispatches the difference from the model
  /// as ONE replacement. Only plain-text leaves (every item a text run, no
  /// soft breaks) are read back — their DOM text maps 1:1 to model offsets.
  /// Returns false when the block cannot be read back.
  bool _readBackBlock(BlockId id) {
    final element = _blockElements[id];
    if (element == null || !surface.contains(element)) return false;
    final modelText = _plainBlockText(controller.editor.state, id);
    if (modelText == null || modelText.contains('\n')) return false;
    final domText = _selectionBridge.blockText(element);
    if (domText == null) return false;
    final caret = _selectionBridge.domCaretOffsetIn(element);
    final change = diffDomText(modelText, domText, caret: caret);
    if (change == null) {
      // Same text (e.g. native formatting): put the model's DOM back.
      _repairDom();
      return true;
    }
    final span = Selection(
      anchor: Position(blockId: id, offset: change.start),
      focus: Position(blockId: id, offset: change.end),
    );
    final before = controller.editor.state;
    controller.dispatchAll([
      SetSelectionAction(span),
      change.isDeletion
          ? DeleteRangeAction(span)
          : InsertTextAction(change.text, userInput: true),
    ]);
    // When the model now reads exactly what the DOM showed (not so in
    // suggesting mode or after an input rule), the browser's caret maps 1:1:
    // keep it where the browser put it (e.g. after an autocorrected word).
    if (caret != null &&
        !identical(controller.editor.state, before) &&
        _plainBlockText(controller.editor.state, id) == domText) {
      final at = Position(blockId: id, offset: caret);
      _syncSelection(Selection(anchor: at, focus: at));
    }
    // Refused by the reducer (e.g. a protected range): the DOM still shows
    // the native edit, so restore the model's projection.
    if (identical(controller.editor.state, before)) _repairDom();
    return true;
  }

  /// [id]'s text when every inline item is a text run, else null.
  static String? _plainBlockText(State document, BlockId id) {
    final content = resolveBlock(document, id)?.block.inlineContent;
    if (content == null) return null;
    final out = StringBuffer();
    for (final item in content.items) {
      if (item is! TextItem) return null;
      out.write(item.text);
    }
    return out.toString();
  }

  /// Re-projects the model over a DOM the browser changed natively, then
  /// restores the model selection.
  void _repairDom() {
    if (_destroyed) return;
    _reconciler.reconcile(controller.editor.state,
        decorations: _layers.merged, composing: _composingNode());
    _indexBlockElements();
    _remountSelectedParagraphs();
    _pointer?.sync();
    restoreSelection();
  }

  /// The DOM node under the active IME composition (the selection focus, or
  /// the one captured at `compositionstart`), or null when not composing.
  web.Node? _composingNode() {
    if (!controller.isComposing) return null;
    final focus = window.getSelection()?.focusNode;
    if (focus != null && surface.contains(focus)) return focus;
    final captured = _compositionNode;
    return captured != null && surface.contains(captured) ? captured : null;
  }

  void _onKeyDown(web.Event event) {
    if (_destroyed) return;
    final key = event as web.KeyboardEvent;
    config.onKeyDown?.call(key);
    if (key.defaultPrevented) return;
    if (_readOnly) return;
    // While composing, keys belong to the IME (Enter confirms a candidate,
    // arrows move within it): never re-read the selection from the composed
    // DOM nor run a key binding. 229 is the IME-processing key code (Safari
    // sends the commit's Enter after `compositionend` with it).
    if (controller.isComposing || key.isComposing || key.keyCode == 229) {
      return;
    }

    _syncSelection(_selectionBridge.readDomSelection());

    // The host keymap runs BEFORE the defaults (never mid-composition: the
    // IME owns keys until it commits). A command that runs claims the key; an
    // unbound (`null`) key is swallowed so neither our default nor the
    // browser's runs.
    final outcome = controller.runKeyBinding(
      KeyEventLike(
        key: key.key,
        code: key.code,
        ctrlKey: key.ctrlKey,
        metaKey: key.metaKey,
        altKey: key.altKey,
        shiftKey: key.shiftKey,
        getModifierState: (modifier) => key.getModifierState(modifier),
      ),
      _mac ? ModConvention.meta : ModConvention.ctrl,
    );
    if (outcome != KeyBindingResult.fallback) {
      key.preventDefault();
      return;
    }

    // Ctrl/Cmd+Shift+V: paste without formatting (plain text only from the
    // async Clipboard API).
    if (isPasteWithoutFormattingKey(
      key: key.key,
      ctrl: key.ctrlKey,
      meta: key.metaKey,
      shift: key.shiftKey,
    )) {
      key.preventDefault();
      _pasteWithoutFormattingFromClipboard();
      return;
    }

    // Generated markers / END anchors and decoration widgets carry no caret
    // stop in the model: before the browser's default inline-axis arrow move,
    // put the DOM caret past them so no keypress is dead.
    if (key.key.startsWith('Arrow') &&
        !key.metaKey &&
        !key.ctrlKey &&
        !key.altKey) {
      final sel = window.getSelection();
      final focusNode = sel?.focusNode;
      final focusEl = focusNode == null
          ? null
          : focusNode.nodeType == web.Node.ELEMENT_NODE
              ? focusNode as web.Element
              : focusNode.parentElement;
      final forward = sel == null || focusEl == null
          ? null
          : inlineArrowForward(key.key, window.getComputedStyle(focusEl));
      if (sel != null && forward != null) {
        final model = controller.editor.selection;
        if (key.shiftKey || positionsEqual(model.anchor, model.focus)) {
          _hopMarkers(sel, forward, key.shiftKey);
        }
        hopWidgets(sel, forward, key.shiftKey);
      }
    }

    final focusBlock = resolveBlock(
            controller.editor.state, controller.editor.selection.focus.blockId)
        ?.block;
    final action = mapDigitalKey(
      key: key.key,
      ctrl: key.ctrlKey,
      meta: key.metaKey,
      mac: _mac,
      shift: key.shiftKey,
      inListItem: focusBlock?.type == 'list-item',
    );
    if (action == null) return;
    // Claim Escape only when it dismisses something (an object selection or
    // a host trigger); otherwise it must reach the page (e.g. close a
    // containing dialog).
    if (action is EscapeAction && !controller.escapeWouldChange()) return;
    key.preventDefault();
    controller.dispatch(action);
  }

  void _onCompositionStart(web.Event event) {
    if (_destroyed) return;
    final composition = event as web.CompositionEvent;
    config.onCompositionStart?.call(composition);
    if (_readOnly || composition.defaultPrevented) return;
    _beginComposition();
  }

  /// Starts tracking a composition at the current DOM selection. The model
  /// selection is synced first (selectionchange is asynchronous) and then
  /// frozen: the commit lands where the composition started, however the
  /// DOM caret moves inside the composed text.
  void _beginComposition() {
    if (controller.isComposing) return;
    final domSelection = _selectionBridge.readDomSelection();
    controller.compositionStart();
    // Composing already: the sync never writes the DOM selection back.
    _syncSelection(domSelection);
    _compositionNode = window.getSelection()?.focusNode;
    _compositionRange = null;
    _compositionRangeDocument = null;
    _compositionTargetSeen = false;
    _compositionText = '';
  }

  void _onCompositionUpdate(web.Event event) {
    if (_destroyed) return;
    final composition = event as web.CompositionEvent;
    config.onCompositionUpdate?.call(composition);
    if (_readOnly) return;
    if (!controller.isComposing) _beginComposition();
    _compositionText = _eventData(composition) ?? '';
  }

  void _onCompositionEnd(web.Event event) {
    if (_destroyed) return;
    final composition = event as web.CompositionEvent;
    config.onCompositionEnd?.call(composition);
    if (_readOnly || composition.defaultPrevented) {
      // Nothing is committed; drop whatever the IME wrote into the DOM.
      controller.compositionCancel();
      _resetCompositionTracking();
      _dropComposedDom();
      return;
    }
    // A stray end (no start seen) still commits at the model selection.
    if (!controller.isComposing) controller.compositionStart();
    final range = _compositionCommitRange();
    _resetCompositionTracking();
    final before = controller.editor.state;
    // `data` is null for a cancelled composition (at runtime, despite the
    // binding's type).
    controller.compositionEnd(_eventData(composition), range: range);
    // Nothing committed (cancelled / empty), or the commit left DOM stale:
    // apply what was deferred meanwhile, drop the composed DOM text and
    // re-project the selection (never written while composing).
    if (identical(controller.editor.state, before) || _reconciler.hasPending) {
      _repairDom();
    }
  }

  void _onCompositionCancel(web.Event _) {
    if (_destroyed) return;
    if (!controller.isComposing) return;
    controller.compositionCancel();
    _resetCompositionTracking();
    _repairDom();
  }

  /// The model range the ending composition replaces: its recorded target
  /// range, mapped through any change made meanwhile (a peer edit); null
  /// (the model selection, already rebased by such changes) when it was not
  /// recorded or no longer maps.
  Selection? _compositionCommitRange() {
    final range = _compositionRange;
    final from = _compositionRangeDocument;
    if (range == null || from == null) return null;
    final current = controller.editor.state;
    if (identical(from, current)) return range;
    // A caret: the model selection was rebased by the change itself.
    if (positionsEqual(range.anchor, range.focus)) return null;
    final mapping = _log.mappingFrom(from);
    if (mapping == null) return null;
    // Target ranges run start → end; text a peer put at either edge is not
    // part of what the composition replaces.
    final anchor = mapping.map(range.anchor, Assoc.after);
    final focus = mapping.map(range.focus, Assoc.before);
    final anchorAt = anchor.position;
    final focusAt = focus.position;
    if (anchor.deleted ||
        focus.deleted ||
        anchorAt == null ||
        focusAt == null) {
      return null;
    }
    return Selection(anchor: anchorAt, focus: focusAt);
  }

  void _resetCompositionTracking() {
    _compositionNode = null;
    _compositionRange = null;
    _compositionRangeDocument = null;
    _compositionTargetSeen = false;
    _compositionText = '';
  }

  /// Re-materializes the last good projection wholesale (an abandoned
  /// composition's DOM is dropped), then restores the model selection.
  void _dropComposedDom() {
    _reconciler.restore();
    _indexBlockElements();
    _remountSelectedParagraphs();
    _pointer?.sync();
    if (!_readOnly) restoreSelection();
  }

  void _onSelectionChange(web.Event _) {
    if (_destroyed || controller.isComposing) return;
    final selection = _selectionBridge.readDomSelection();
    // A caret in / after a generated ¶: keep it before the mark.
    if (selection != null &&
        positionsEqual(selection.anchor, selection.focus)) {
      _selectionBridge.normalizeCaret(selection.focus);
    }
    _syncSelection(selection);
  }

  void _onCopy(web.Event event) {
    if (_destroyed) return;
    final copy = event as web.ClipboardEvent;
    config.onCopy?.call(copy);
    if (copy.defaultPrevented) return;
    copy.preventDefault();
    final selection = _selectionBridge.readDomSelection();
    _syncSelection(selection);
    final payload = buildClipboardPayload(
      controller.editor.state,
      controller.editor.selection,
      suggestionView: config.suggestionView,
    );
    _writeClipboardPayload(copy.clipboardData, payload);
  }

  void _onCut(web.Event event) {
    if (_destroyed) return;
    final cut = event as web.ClipboardEvent;
    config.onCut?.call(cut);
    if (cut.defaultPrevented) return;
    cut.preventDefault();
    final selection = _selectionBridge.readDomSelection();
    _syncSelection(selection);
    final activeSelection = controller.editor.selection;
    final payload = buildClipboardPayload(
      controller.editor.state,
      activeSelection,
      suggestionView: config.suggestionView,
    );
    _writeClipboardPayload(cut.clipboardData, payload);
    if (!_readOnly) controller.dispatch(DeleteRangeAction(activeSelection));
  }

  void _onPaste(web.Event event) {
    if (_destroyed) return;
    final paste = event as web.ClipboardEvent;
    config.onPaste?.call(paste);
    if (paste.defaultPrevented) return;
    paste.preventDefault();
    if (_readOnly) return;
    _syncSelection(_selectionBridge.readDomSelection());
    final text = _clipboardData(paste.clipboardData, 'text/plain');
    final html = _clipboardData(paste.clipboardData, 'text/html');
    final clip = _clipboardData(paste.clipboardData, taleweaverClipMime);
    if (text.isEmpty && html.isEmpty && clip.isEmpty) return;

    final hasParser = controller.config.htmlParser != null;
    final needsRichFallback = !hasParser &&
        html.isNotEmpty &&
        (clip.isEmpty ||
            decodeFragmentClip(
                  clip,
                  attrRegistry: controller.config.attrRegistry ??
                      attrRegistryOf(controller.editor.state.doc),
                ) ==
                null);

    if (!needsRichFallback) {
      controller.dispatch(PasteAction(
        text: text.isNotEmpty ? text : null,
        html: html.isNotEmpty ? html : null,
        clip: clip.isNotEmpty ? clip : null,
      ));
      return;
    }

    // Fallback when an externally provided controller's EditorConfig omits
    // htmlParser: decode HTML via applyRichPaste so rich paste still works.
    final history = controller.editor.history;
    history.beginCapture(selectionBefore: controller.editor.selection);
    final pasted = applyRichPaste(
      controller.editor.state,
      controller.editor.selection,
      text: text.isNotEmpty ? text : null,
      html: html,
      clip: clip.isNotEmpty ? clip : null,
    );
    history.commit(selectionAfter: pasted.selection);
    if (pasted.source != RichPasteSource.none) {
      controller.replaceState(EditorState(
        state: pasted.state,
        selection: pasted.selection,
        history: history,
        containerWidth: controller.editor.containerWidth,
        lastDirtyIds: pasted.dirtyIds,
      ));
    }
  }

  void _pasteWithoutFormattingFromClipboard() {
    try {
      window.navigator.clipboard.readText().toDart.then((JSString jsText) {
        if (_destroyed || _readOnly) return;
        final text = jsText.toDart;
        if (text.isNotEmpty) controller.dispatch(PasteTextAction(text));
      }).catchError((Object _) {
        // Clipboard read permission denied or unavailable; ignore cleanly.
      });
    } catch (_) {
      // Clipboard API unavailable in this browser context.
    }
  }

  void _onDrop(web.Event event) {
    if (_destroyed) return;
    final drop = event as web.DragEvent;
    config.onDrop?.call(drop);
    if (drop.defaultPrevented) return;
    drop.preventDefault();
    _pendingDropBeforeInput = true;
    if (_readOnly) return;
    _syncSelection(_selectionBridge.readDomSelection());
    final text = _plainText(drop.dataTransfer);
    if (text.isNotEmpty) controller.dispatch(PasteTextAction(text));
  }

  void _onFocus(web.Event _) {
    if (!_destroyed) config.onFocus?.call(surface);
  }

  void _onBlur(web.Event _) {
    if (!_destroyed) config.onBlur?.call(surface);
  }

  void _syncSelection(Selection? selection) {
    if (selection == null ||
        _sameRange(selection, controller.editor.selection)) {
      return;
    }
    controller.dispatch(SetSelectionAction(selection));
  }

  /// Whether [a] and [b] cover the same range in either direction (TS
  /// `selectionsEqual`): a DOM selection that only flips the model's
  /// direction is not re-dispatched.
  static bool _sameRange(Selection a, Selection b) =>
      selectionsEqual(a, b) ||
      (positionsEqual(a.anchor, b.focus) && positionsEqual(a.focus, b.anchor));

  List<Selection> _targetRanges(web.InputEvent input) {
    try {
      final result = <Selection>[];
      for (final range in input.getTargetRanges().toDart) {
        final start = _selectionBridge.domToPosition(
            range.startContainer, range.startOffset);
        final end =
            _selectionBridge.domToPosition(range.endContainer, range.endOffset);
        if (start != null && end != null) {
          result.add(Selection(anchor: start, focus: end));
        }
      }
      return result;
    } catch (_) {
      // Older/synthetic browser events can omit getTargetRanges. The mapper
      // has a safe fallback for commands without an explicit range.
      return const [];
    }
  }

  /// Structural markers and generated END anchors carry no caret stop in the
  /// model, but the browser gives each one: the DOM caret can sit before a
  /// marker the model stands after (re-reading it changes nothing, so it is
  /// not re-placed), and a caret past an END anchor is pulled back before it.
  /// Before the browser's default arrow move, put the DOM caret past them in
  /// the direction of travel, so the move advances one real character (or
  /// leaves the ¶).
  void _hopMarkers(web.Selection sel, bool forward, bool extend) {
    final document = controller.editor.state;
    final focus = controller.editor.selection.focus;
    final el = _blockElements[focus.blockId];
    final content = resolveBlock(document, focus.blockId)?.block.inlineContent;
    if (el == null || content == null) return;
    final before = caretBeforeMarkers(document, focus);
    ({web.Node node, int offset})? point;
    if (!forward) {
      if (before.offset < focus.offset) {
        point = _selectionBridge.pointAt(before);
      }
    } else {
      final anchors = el.querySelectorAll(':scope > [$endAnchorAttr]');
      final last =
          anchors.length == 0 ? null : anchors.item(anchors.length - 1);
      if (last != null && focus.offset == inlineContentLength(content)) {
        var index = 0;
        for (var i = 0; i < el.childNodes.length; i++) {
          if (el.childNodes.item(i)!.isSameNode(last)) {
            index = i;
            break;
          }
        }
        point = (node: el, offset: index + 1);
      } else if (before.offset < focus.offset) {
        point = _selectionBridge.pointAt(focus);
      }
    }
    if (point == null) return;
    if (extend) {
      sel.extend(point.node, point.offset);
    } else {
      sel.collapse(point.node, point.offset);
    }
  }

  /// Carries every decoration layer (and the open find session) through the
  /// transition to [state].
  ///
  /// Selection-only transitions keep the same [State] (and are skipped here).
  /// A different [State] over the same document revision (e.g. a snapshot
  /// handed in through `replaceState`) is logged as an identity step, so
  /// `basedOn` versions taken before it keep mapping, and moves no decoration.
  /// A text-identical change (formatting, accepting / rejecting a formatting
  /// suggestion) maps as identity; the layers derived from live state judge
  /// it by its dirty set ([DecorationLayers.advance]).
  void _advanceLayers(EditorState state, {required bool documentChanged}) {
    final prev = _layersDocument;
    final next = state.state;
    if (identical(prev, next)) return;
    _layersDocument = next;
    if (!documentChanged) {
      _log.record(prev, next, identityMapping);
      return;
    }
    var mapping = transitionMappingFromChange(prev, next, state.lastChange);
    final dirty = state.lastDirtyIds;
    if (identical(mapping, unknownMapping) && dirty != null) {
      mapping = createPositionMapping(prev, next, dirty);
    }
    _log.record(prev, next, mapping);
    _layers.advance(prev, next, dirty, mapping: mapping);
    _anchors.advance(prev, next, mapping);
    if (_find.active) {
      // Re-find only in the edited blocks; redraw only the blocks whose
      // matches changed.
      final refreshed = _find.refresh(next, mapping);
      final changed = refreshed.changedBlocks;
      if (changed == null) {
        _layers.setFind(next, _find.matches(), _find.activeIndex());
      } else {
        _layers.patchFind(next, _find.matches(), _find.activeIndex(), changed);
      }
    }
  }

  /// Runs a decoration-layer setter against the current document, then
  /// redraws.
  void _layerOp(void Function(State document) op) {
    if (_destroyed) return;
    op(_layersDocument);
    _redraw();
  }

  /// Re-draws after a decoration-only change (no document transition). Under
  /// an active IME composition the composed block is not redrawn: it is
  /// deferred to the composition's end (every other block is drawn now).
  void _redraw() {
    if (_destroyed) return;
    // Re-project the selection only if the DOM selection is in this surface:
    // a decoration change made from elsewhere (a find box, a side panel)
    // must not pull the page selection into the editor.
    final focusNode = window.getSelection()?.focusNode;
    final ownsSelection = focusNode != null && surface.contains(focusNode);
    _reconciler.reconcile(controller.editor.state,
        decorations: _layers.merged, composing: _composingNode());
    _indexBlockElements();
    _remountSelectedParagraphs();
    if (ownsSelection) restoreSelection();
    _pointer?.sync();
  }

  /// Shows the session's matches and scrolls the active one into view (never
  /// moves the caret).
  FindStatus _showFind(bool scroll) {
    _layerOp(
        (doc) => _layers.setFind(doc, _find.matches(), _find.activeIndex()));
    if (scroll) {
      final matches = _find.matches();
      final active = _find.activeIndex();
      if (active >= 0 && active < matches.length) {
        final match = matches[active];
        final id = findDecorationId(match);
        final nodes =
            _blockElements[match.blockId]?.querySelectorAll('[$decoIdAttr]');
        for (var i = 0; i < (nodes?.length ?? 0); i++) {
          final el = nodes!.item(i)! as web.Element;
          if (el.getAttribute(decoIdAttr) != id) continue;
          el.scrollIntoView(web.ScrollIntoViewOptions(
            block: 'nearest',
            inline: 'nearest',
          ));
          break;
        }
      }
    }
    return _find.status();
  }

  void _indexBlockElements() {
    _blockElements.clear();
    final root = _reconciler.root;
    if (root is web.HTMLElement) _indexBlockElement(root);
    final candidates = surface.querySelectorAll('[data-block-id]');
    for (var index = 0; index < candidates.length; index++) {
      final candidate = candidates.item(index);
      if (candidate is web.HTMLElement) _indexBlockElement(candidate);
    }
  }

  void _indexBlockElement(web.HTMLElement element) {
    final rawId = element.getAttribute('data-block-id');
    if (rawId == null || rawId.isEmpty) return;
    _blockElements[BlockId(rawId)] = element;
    _cellClip.watch(element);
  }

  /// Brings the drawn selected-¶ indicators in line with [state]'s selection.
  ///
  /// A document change of known extent (`lastChange` made from the document
  /// synced last) re-judges only its changed blocks; any other document change
  /// re-derives the covered set (touching only blocks whose state differs).
  void _syncSelectedParagraphs(EditorState state) {
    final previous = _selectedSyncedState;
    _selectedSyncedState = state.state;
    final change = state.lastChange;
    final known = previous != null &&
        !identical(previous, state.state) &&
        change != null &&
        identical(change.from, previous);
    _selected.sync(
      state.state,
      state.selection,
      dirtyIds: known ? change.dirtyIds : null,
      previousDocument: known ? change.from : null,
    );
  }

  /// A block element was (re)mounted: draw its indicator again if its ¶ is
  /// selected. The reconciler patches every keyed element to the fresh render,
  /// which drops generated indicators, so every marked block is repainted.
  void _remountSelectedParagraphs() {
    for (final id in _selected.marked) {
      final element = _blockElements[id];
      if (element != null) _paintSelected(element, true);
    }
  }

  void _onSelectedParagraph(BlockId id, bool selected) {
    final element = _blockElements[id];
    if (element != null) _paintSelected(element, selected);
  }

  /// Draws (or clears) [element]'s selected-¶ look: a tracked ¶ glyph /
  /// section label is highlighted; any other paragraph gets a generated
  /// two-space indicator after its content.
  void _paintSelected(web.HTMLElement element, bool on) {
    // Deterministic perf counter (no-op unless tracing).
    recordSample('digital.selectedParagraph', 0);
    final tracked = element.querySelector(':scope > .tw-break-mark');
    if (tracked != null) {
      tracked.classList.toggle('tw-selected', on);
      final glyph = tracked.firstElementChild;
      if (glyph != null) {
        final style = (glyph as web.HTMLElement).style;
        if (on) {
          style.setProperty('background-color', 'Highlight');
        } else {
          style.removeProperty('background-color');
        }
      }
    } else if (on) {
      if (element.querySelector(':scope > .$selectedMarkClass') == null) {
        // Two spaces wide (print's newline-indicator extent), after the
        // content: before an empty line's filler, a list marker and nested
        // sub-lists.
        final mark = createEndAnchor(
          element.ownerDocument ?? document,
          '$selectedMarkClass tw-selected',
          'tw-selected-mark-glyph',
          '  ',
          'pointer-events: none; background-color: Highlight',
        );
        element.insertBefore(
          mark,
          element.querySelector(':scope > br[data-tw-empty-line], '
              ':scope > [data-tw-marker], :scope > ul, :scope > ol'),
        );
      }
    } else {
      element.querySelector(':scope > .$selectedMarkClass')?.remove();
    }
    // A block element just received an indicator: the cell clip measures it.
    if (on) _cellClip.watch(element);
  }

  /// Whether [element] is still the element mounted for its block id.
  bool _isMountedBlockElement(web.HTMLElement element) {
    final rawId = element.getAttribute('data-block-id');
    if (rawId == null || rawId.isEmpty) return false;
    final mounted = _blockElements[BlockId(rawId)];
    return mounted != null && mounted.isSameNode(element);
  }
}

const FindStatus _emptyFindStatus = FindStatus(total: 0, activeIndex: -1);

/// A composition event's `data`, null when the engine reports none (a
/// cancelled composition) — the binding types it non-null.
String? _eventData(web.CompositionEvent event) {
  final raw = (event as JSObject).getProperty<JSAny?>('data'.toJS);
  return raw != null && raw.typeofEquals('string')
      ? (raw as JSString).toDart
      : null;
}

/// Pushes [r] unless an identical rect is already in [rects].
void _addRect(List<web.DOMRect> rects, web.DOMRect r) {
  if (!rects.any((x) =>
      x.left == r.left &&
      x.top == r.top &&
      x.width == r.width &&
      x.height == r.height)) {
    rects.add(r);
  }
}

const Set<String> _hostOwnedAttributes = {
  'contenteditable',
  'role',
  'aria-multiline',
  'aria-readonly',
  'tabindex',
};

class _DigitalDomListener {
  final web.EventTarget target;
  final String type;
  final JSFunction callback;

  const _DigitalDomListener(this.target, this.type, this.callback);
}

EditorConfig _editorConfigFor(EditorConfig source,
    ComponentRegistry componentRegistry, AttrRegistry? attrRegistry) {
  return EditorConfig(
    containerWidth: source.containerWidth,
    now: source.now,
    suggestingAuthor: source.suggestingAuthor,
    componentRegistry: source.componentRegistry ?? componentRegistry,
    pageConfig: source.pageConfig,
    // The renderer and the reducer share one attr registry (host marks).
    attrRegistry: source.attrRegistry ?? attrRegistry,
    htmlParser: source.htmlParser ?? dartHtmlParser,
    extensions: source.extensions,
  );
}

String _plainText(web.DataTransfer? transfer) =>
    _clipboardData(transfer, 'text/plain');

String _clipboardData(web.DataTransfer? transfer, String mimeType) {
  if (transfer == null) return '';
  try {
    return transfer.getData(mimeType);
  } catch (_) {
    // Synthetic events may expose no functional DataTransfer object.
    return '';
  }
}

void _writeClipboardPayload(
  web.DataTransfer? transfer,
  ClipboardPayload payload,
) {
  if (transfer == null) return;
  try {
    transfer.setData('text/plain', payload.plainText);
    transfer.setData('text/html', payload.html);
    transfer.setData(taleweaverClipMime, payload.clip);
  } catch (_) {
    // Synthetic events may expose no functional DataTransfer object.
  }
}
