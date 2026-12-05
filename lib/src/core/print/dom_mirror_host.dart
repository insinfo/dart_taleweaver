/// The print backend's hidden, AT-visible accessibility DOM mirror host: a
/// focusable `contenteditable` textbox that mirrors the accessibility tree,
/// owns focus / IME / clipboard on the mirror path, and maps the browser
/// Selection to and from the engine selection. The engine still owns every
/// edit: the host reports intents through its callbacks and never mutates
/// the document.
///
/// Port of `packages/print/src/dom-mirror-host.ts`.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../accessibility/accessibility.dart';
import '../accessibility/dom_mirror.dart';
import '../state/block_position.dart';
import 'dom_mirror_cache.dart';
import 'dom_mirror_selection.dart';

/// Visually hidden but AT-visible (clip technique; NOT `display:none` /
/// `aria-hidden`).
const String domMirrorHostCss =
    'position:absolute;width:1px;height:1px;overflow:hidden;'
    'clip:rect(0 0 0 0);clip-path:inset(50%);white-space:pre;'
    'caret-color:transparent;outline:none';

/// Configuration and callbacks of [createDomMirrorHost].
class DomMirrorHostOptions {
  final web.HTMLElement container;

  /// The document that creates the mirror and emits `selectionchange`
  /// (defaults to the container's owner document).
  final web.Document? doc;
  final void Function(Span selection)? onSelectionChange;
  final void Function(web.KeyboardEvent e)? onKeyDown;
  final void Function(String text)? onInsertText;
  final void Function()? onCompositionStart;

  /// Composition ended: the committed text, or `""` when it was cancelled.
  final void Function(String text)? onCompositionEnd;
  final void Function(web.ClipboardEvent e)? onCopy;
  final void Function(web.ClipboardEvent e)? onCut;
  final void Function(web.ClipboardEvent e)? onPaste;
  final void Function(web.FocusEvent e)? onFocus;
  final void Function(web.FocusEvent e)? onBlur;

  const DomMirrorHostOptions({
    required this.container,
    this.doc,
    this.onSelectionChange,
    this.onKeyDown,
    this.onInsertText,
    this.onCompositionStart,
    this.onCompositionEnd,
    this.onCopy,
    this.onCut,
    this.onPaste,
    this.onFocus,
    this.onBlur,
  });
}

/// A mounted accessibility mirror host (see [createDomMirrorHost]).
abstract interface class DomMirrorHost {
  web.HTMLElement get element;

  /// Incrementally reconcile the mirror to [tree] (its document root unwraps
  /// to [element]'s children). Page-valued field runs are resolved from
  /// [resolvedFields] first. A no-op while an IME composition is active.
  void syncTree(AccessibilityNode tree, [Map<String, String>? resolvedFields]);

  /// Place the engine [selection] into the browser Selection.
  void syncSelection(Selection selection);

  /// Abandon an IME composition (the controller halted mid-composition): the
  /// composed DOM text is dropped and the mirror is rebuilt from the last
  /// synced tree (its last good projection). The next `compositionend`
  /// reports nothing new.
  void abandonComposition();

  /// Whether an IME composition is in progress in the mirror.
  bool get isComposing;

  void focus();
  void destroy();
}

/// Create the mirror element inside `options.container` and wire its
/// listeners.
DomMirrorHost createDomMirrorHost(DomMirrorHostOptions options) =>
    _DomMirrorHost(options);

class _Listener {
  final web.EventTarget target;
  final String type;
  final JSFunction callback;
  const _Listener(this.target, this.type, this.callback);
}

class _DomMirrorHost implements DomMirrorHost {
  final DomMirrorHostOptions _options;
  final web.Document _doc;
  @override
  final web.HTMLElement element;
  final List<_Listener> _listeners = [];
  AccessibilityNode? _priorTree;
  NodeElMap? _priorMap;
  bool _isComposing = false;

  _DomMirrorHost(this._options)
      : _doc = _options.doc ?? _options.container.ownerDocument ?? web.document,
        element =
            (_options.doc ?? _options.container.ownerDocument ?? web.document)
                .createElement('div') as web.HTMLElement {
    element.setAttribute('data-taleweaver-a11y-mirror', 'true');
    element.setAttribute('contenteditable', 'true');
    element.setAttribute('role', 'textbox');
    element.setAttribute('aria-multiline', 'true');
    element.tabIndex = 0;
    element.style.cssText = domMirrorHostCss;
    _options.container.appendChild(element);

    _listen(_doc, 'selectionchange', _handleSelectionChange);
    _listen(element, 'keydown', _handleKeyDown);
    _listen(element, 'beforeinput', _handleBeforeInput);
    _listen(element, 'compositionstart', _handleCompositionStart);
    _listen(element, 'compositionend', _handleCompositionEnd);
    _listen(
        element, 'copy', (e) => _options.onCopy?.call(e as web.ClipboardEvent));
    _listen(
        element, 'cut', (e) => _options.onCut?.call(e as web.ClipboardEvent));
    _listen(element, 'paste',
        (e) => _options.onPaste?.call(e as web.ClipboardEvent));
    _listen(
        element, 'focus', (e) => _options.onFocus?.call(e as web.FocusEvent));
    _listen(element, 'blur', _handleBlur);
  }

  @override
  bool get isComposing => _isComposing;

  void _listen(
      web.EventTarget target, String type, void Function(web.Event) handler) {
    final callback = handler.toJS;
    target.addEventListener(type, callback);
    _listeners.add(_Listener(target, type, callback));
  }

  @override
  void syncTree(AccessibilityNode tree, [Map<String, String>? resolvedFields]) {
    // IME safety: do not mutate the mirror mid-composition; committed state
    // is unchanged until compositionend.
    if (_isComposing) return;
    // Resolve page-valued field runs' text BEFORE reconcile, so the
    // fingerprint sees the resolved value — a page-count change
    // re-fingerprints and rebuilds the reused node.
    final resolved = resolvedFields != null && resolvedFields.isNotEmpty
        ? resolveAccessibilityFields(tree, resolvedFields)
        : tree;
    _priorMap = reconcileMirror(
        element, _priorTree?.children, resolved.children, _priorMap, _doc);
    _priorTree = resolved;
  }

  @override
  void syncSelection(Selection selection) {
    final win = _doc.defaultView;
    if (win == null) return;
    placeMirrorSelection(element, selection, win);
  }

  void _handleSelectionChange(web.Event _) {
    final win = _doc.defaultView;
    final callback = _options.onSelectionChange;
    if (win == null || callback == null) return;
    // Only in-mirror selections map; loop prevention is the controller's
    // idempotency check, not a host-side flag.
    final span = readMirrorSelection(element, win);
    if (span != null) callback(span);
  }

  void _handleKeyDown(web.Event e) =>
      _options.onKeyDown?.call(e as web.KeyboardEvent);

  void _handleBeforeInput(web.Event event) {
    final e = event as web.InputEvent;
    final data = _stringProperty(e, 'data');
    if (e.inputType == 'insertText' && data != null && !_isComposing) {
      e.preventDefault();
      _options.onInsertText?.call(data);
      return;
    }
    e.preventDefault();
  }

  void _handleCompositionStart(web.Event _) {
    _isComposing = true;
    _options.onCompositionStart?.call();
  }

  void _handleCompositionEnd(web.Event e) {
    _isComposing = false;
    // Always reported — with "" for a cancelled composition — so the
    // controller can apply what it deferred while composing (`data` can be
    // null at runtime).
    _options.onCompositionEnd?.call(_stringProperty(e, 'data') ?? '');
  }

  void _handleBlur(web.Event e) {
    _isComposing = false;
    _options.onBlur?.call(e as web.FocusEvent);
  }

  @override
  void focus() => element.focus();

  @override
  void destroy() {
    for (final l in _listeners) {
      l.target.removeEventListener(l.type, l.callback);
    }
    _listeners.clear();
    _priorTree = null;
    _priorMap = null;
    element.remove();
  }

  @override
  void abandonComposition() {
    _isComposing = false;
    final prior = _priorTree;
    if (prior == null) return;
    while (element.firstChild != null) {
      element.removeChild(element.firstChild!);
    }
    _priorMap = reconcileMirror(element, null, prior.children, null, _doc);
  }
}

/// A string-valued JS property, or `null` when absent / not a string.
String? _stringProperty(web.Event e, String name) {
  final value = (e as JSObject).getProperty<JSAny?>(name.toJS);
  if (value == null || !value.isA<JSString>()) return null;
  return (value as JSString).toDart;
}
