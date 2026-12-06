/// Browser wiring of the headless [PrintEditorController] to its DOM
/// surfaces: the WIDGET decoration overlay (always) and the hidden,
/// AT-visible accessibility mirror host (when `accessibilityMirror` is on).
///
/// Mirrors the `createWidgetOverlay` / `createDomMirrorHost` call sites of
/// `packages/print/src/editor-controller.ts`: the mirror's events dispatch the
/// SAME actions the textarea path does (`INSERT_TEXT`, `SET_SELECTION`,
/// `PASTE`, …) — the mirror never mutates the document — and every
/// controller update re-syncs the mirror tree + selection and re-places the
/// widgets.
library;

import 'package:web/web.dart' as web;

import '../accessibility/accessibility.dart';
import '../components/component_registry.dart';
import '../decorations/decorations.dart';
import '../editor/editor_action.dart';
import '../editor/extensions.dart';
import '../state/block_position.dart';
import '../state/extract_text.dart';
import '../state/ops/extract_fragment.dart';
import '../state/serialize/fragment_clip.dart';
import '../state/serialize/html_encode.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import 'decoration_overlay.dart';
import 'dom_mirror_host.dart';
import 'key_handler.dart';
import 'layout/page_box.dart';
import 'print_editor_controller.dart';

/// Attaches the widget overlay and (optionally) the accessibility mirror host
/// of a [PrintEditorController] inside [container].
class PrintEditorDomBinding {
  final PrintEditorController controller;
  final web.HTMLElement container;

  /// The suggestion view the mirror's accessibility tree is projected at. It
  /// MUST match the view [resolvedFields] were resolved at.
  final SuggestionView suggestionView;

  /// Page-valued field values (`globalFieldValues`) for the mirror's field
  /// runs; `null` / empty leaves their placeholders.
  final Map<String, String>? Function()? resolvedFields;

  /// The page indices currently visible (widgets are only placed there);
  /// `null` → every page.
  final Iterable<int>? Function()? visiblePages;

  /// Container-local top of a page's slot. Defaults to the controller's
  /// stacked slots ([PrintEditorController.pageSlotTop], TS `slot.top`).
  final double Function(int pageIndex)? pageSlotTop;

  /// Overrides of the default mirror event handling.
  final void Function(web.KeyboardEvent e)? onKeyDown;
  final void Function(web.ClipboardEvent e)? onCopy;
  final void Function(web.ClipboardEvent e)? onCut;
  final void Function(web.ClipboardEvent e)? onPaste;
  final void Function(web.FocusEvent e)? onFocus;
  final void Function(web.FocusEvent e)? onBlur;

  late final WidgetOverlay widgetOverlay;
  DomMirrorHost? _mirrorHost;
  void Function()? _unsubscribe;
  bool _isComposing = false;
  bool _destroyed = false;
  _WidgetSyncKey? _widgetSyncKey;

  PrintEditorDomBinding({
    required this.controller,
    required this.container,
    bool accessibilityMirror = false,
    this.suggestionView = SuggestionView.suggesting,
    this.resolvedFields,
    this.visiblePages,
    this.pageSlotTop,
    this.onKeyDown,
    this.onCopy,
    this.onCut,
    this.onPaste,
    this.onFocus,
    this.onBlur,
  }) {
    widgetOverlay = createWidgetOverlay(container);
    if (accessibilityMirror) {
      _mirrorHost = createDomMirrorHost(DomMirrorHostOptions(
        container: container,
        doc: container.ownerDocument,
        onKeyDown: onKeyDown ?? _handleKeyDown,
        onCopy: onCopy ?? (e) => _handleCopy(e, cut: false),
        onCut: onCut ?? (e) => _handleCopy(e, cut: true),
        onPaste: onPaste ?? _handlePaste,
        onFocus: onFocus,
        onBlur: onBlur,
        // The mirror's beforeinput already prevented the default and resolved
        // the text: dispatch the SAME INSERT_TEXT the textarea path does.
        onInsertText: (text) {
          if (text.isNotEmpty) {
            controller.dispatch(InsertTextAction(text, userInput: true));
          }
        },
        onCompositionStart: () => _isComposing = true,
        onCompositionEnd: (text) {
          _isComposing = false;
          if (text.isNotEmpty) {
            controller.dispatch(InsertTextAction(text, userInput: true));
          } else {
            // Apply what was deferred while composing (e.g. a peer change).
            syncMirror();
          }
        },
        // Idempotency loop-break: a selectionchange whose span equals the
        // current engine selection must NOT re-dispatch SET_SELECTION (the
        // selection placed by syncSelection re-fires selectionchange).
        onSelectionChange: (span) {
          if (span != controller.editor.selection) {
            controller.dispatch(SetSelectionAction(span));
          }
        },
      ));
    }
    _unsubscribe = controller.addListener(sync);
    sync();
    _mirrorHost?.focus();
  }

  /// The accessibility mirror host, when `accessibilityMirror` is on.
  DomMirrorHost? get mirrorHost => _mirrorHost;

  /// Re-sync every DOM surface from the controller (called on each
  /// controller update; call it after a scroll changes [visiblePages]).
  void sync() {
    if (_destroyed) return;
    syncMirror();
    syncWidgets();
  }

  /// Re-materialize the accessibility mirror from the current state +
  /// selection. A no-op without a mirror host and while an IME composition
  /// is active (rewriting the mirror under the IME would corrupt it).
  void syncMirror() {
    final host = _mirrorHost;
    if (_destroyed || host == null || _isComposing || host.isComposing) {
      return;
    }
    final editor = controller.editor;
    host.syncTree(
      buildAccessibilityTree(editor.document, suggestionView: suggestionView),
      resolvedFields?.call(),
    );
    host.syncSelection(editor.selection);
  }

  /// Position every widget overlay at its anchor's caret rect (skipped when
  /// nothing that affects placement changed).
  void syncWidgets() {
    if (_destroyed) return;
    final pages = visiblePages?.call()?.toList();
    final key = _WidgetSyncKey(
      controller.decorations.merged,
      controller.pages,
      controller.editor.document,
      pages?.join(','),
    );
    if (_widgetSyncKey == key) return;
    _widgetSyncKey = key;
    widgetOverlay.sync(controller.placeWidgets(
      pageIndices: pages,
      slotTop: pageSlotTop ?? controller.pageSlotTop,
    ));
  }

  /// Re-place the widgets even when the controller state is unchanged (call
  /// after a scroll / resize changes [visiblePages] or [pageSlotTop]).
  void refreshWidgets() {
    _widgetSyncKey = null;
    syncWidgets();
  }

  /// Viewport rects of every live instance of widget [id].
  List<web.DOMRect> widgetViewportRects(String id) => [
        for (final el in widgetOverlay.elements(id)) el.getBoundingClientRect(),
      ];

  /// The widget instance under a pointer [target], if any.
  WidgetHit? widgetAt(web.EventTarget? target) =>
      widgetOverlay.widgetAt(target);

  /// Focus the active host (the mirror on the mirror path).
  void focus() => _mirrorHost?.focus();

  void destroy() {
    if (_destroyed) return;
    _destroyed = true;
    _unsubscribe?.call();
    _unsubscribe = null;
    widgetOverlay.destroy();
    _mirrorHost?.destroy();
    _mirrorHost = null;
  }

  // ── Default mirror event handling (TS editor-controller handlers) ─────

  void _handleKeyDown(web.KeyboardEvent e) {
    if (_isComposing || e.isComposing) return;
    final editor = controller.editor;
    // Paste-without-formatting (Ctrl/Cmd+Shift+V) needs the async Clipboard
    // API; leave it to the browser / host.
    final focusBlock =
        getBlock(editor.document, editor.selection.focus.blockId);
    final result = mapKeyEvent(
      PrintKeyEvent(
        key: e.key,
        code: e.code,
        ctrlKey: e.ctrlKey,
        metaKey: e.metaKey,
        altKey: e.altKey,
        shiftKey: e.shiftKey,
        altGraph: e.getModifierState('AltGraph'),
      ),
      KeyContext(inListItem: focusBlock?.type == 'list-item'),
    );
    if (result == null) return;
    switch (result) {
      case ActionKeyResult(:final action):
        // Claim Escape only when it dismisses something.
        if (action is EscapeAction &&
            !escapeWouldChange(
                editor,
                editor.config.componentRegistry ??
                    createDefaultComponentRegistry())) {
          return;
        }
        e.preventDefault();
        controller.dispatch(action);
      case NavIntent():
        e.preventDefault();
        final nav = result.toNavKeyEvent();
        if (nav != null) controller.handleNavKey(nav);
    }
  }

  void _handleCopy(web.ClipboardEvent e, {required bool cut}) {
    final editor = controller.editor;
    final selection = editor.selection;
    if (isCollapsed(selection)) return;
    e.preventDefault();
    final doc = editor.document;
    final data = e.clipboardData;
    if (data != null) {
      final frag = extractFragment(doc, selection);
      data.setData(
          'text/plain', extractText(doc, selection, builtinEmbedSerializer));
      data.setData('text/html', encodeHtml(frag));
      data.setData(taleweaverClipMime, encodeFragmentClip(frag));
    }
    if (cut) controller.dispatch(const DeleteBackwardAction());
  }

  void _handlePaste(web.ClipboardEvent e) {
    // preventDefault UNCONDITIONALLY: the native paste must never land in the
    // mirror's contenteditable.
    e.preventDefault();
    final data = e.clipboardData;
    if (data == null) return;
    final text = _clipboardData(data, 'text/plain');
    final html = _clipboardData(data, 'text/html');
    final clip = _clipboardData(data, taleweaverClipMime);
    if (text.isEmpty && html.isEmpty && clip.isEmpty) return;
    controller.dispatch(PasteAction(
      text: text.isEmpty ? null : text,
      html: html.isEmpty ? null : html,
      clip: clip.isEmpty ? null : clip,
    ));
  }
}

String _clipboardData(web.DataTransfer data, String mime) {
  try {
    return data.getData(mime);
  } catch (_) {
    return '';
  }
}

class _WidgetSyncKey {
  final DecorationSet set;
  final List<PageBox> pages;
  final State doc;
  final String? visible;

  const _WidgetSyncKey(this.set, this.pages, this.doc, this.visible);

  @override
  bool operator ==(Object other) =>
      other is _WidgetSyncKey &&
      identical(other.set, set) &&
      identical(other.pages, pages) &&
      identical(other.doc, doc) &&
      other.visible == visible;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(set), identityHashCode(pages), visible);
}
