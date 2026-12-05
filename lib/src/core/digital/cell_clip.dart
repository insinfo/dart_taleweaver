/// Clips generated `¶` glyphs inside table cells at the cell's border box.
///
/// Port of `packages/digital/src/dom-view/cell-clip.ts`.
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:web/web.dart' as web;

import 'render_to_dom.dart' show endAnchorAttr;

/// Clips the generated `¶` glyphs (a tracked `¶` / "Section Break" label, the
/// selected-`¶` indicator) of a paragraph inside a table cell at the cell's
/// border box. The glyph hangs past the content like Word's `¶` and is
/// absolutely positioned, so nothing else stops it at the cell edge; its box is
/// shrunk instead — `max-inline-size: max(0, cellInlineEnd − anchorInlineStart)`
/// + `overflow: clip` — so hit-testing and the selected look see the clipped
/// box.
///
/// Measured only when layout is clean: in a `ResizeObserver` (border-box)
/// callback on each mounted block element hosting a glyph inside a `<td>`
/// (`observe` fires an initial callback; the cell edge also moves when a
/// sibling cell, the table or the viewport resizes), and after a web-font load
/// (`document.fonts` `loadingdone` re-observes them). The glyph is absolutely
/// positioned, so writing its size never resizes the block: no observer loop,
/// no forced synchronous layout on the edit path.
abstract interface class CellClip {
  /// Observes [blockEl] if it hosts a generated glyph inside a table cell.
  void watch(web.HTMLElement blockEl);

  /// Stops observing every element and detaches the font listener.
  void disconnect();
}

/// Creates a [CellClip] for [doc].
///
/// [isMounted] tells whether a block element is still the one mounted for its
/// block id; a stale element is dropped on its next observer callback. When the
/// document has no window or the window has no `ResizeObserver` (no layout),
/// the returned clip is a no-op.
CellClip createCellClip(
  web.Document doc,
  bool Function(web.HTMLElement blockEl) isMounted,
) {
  final win = doc.defaultView;
  if (win == null) return const _NoopCellClip();
  final ctor = (win as JSObject)['ResizeObserver'];
  if (ctor == null || ctor.isUndefinedOrNull || !ctor.isA<JSFunction>()) {
    return const _NoopCellClip();
  }
  return _ObserverCellClip(doc, win, ctor as JSFunction, isMounted);
}

class _NoopCellClip implements CellClip {
  const _NoopCellClip();

  @override
  void watch(web.HTMLElement blockEl) {}

  @override
  void disconnect() {}
}

class _ObserverCellClip implements CellClip {
  final web.Document _doc;
  final web.Window _win;
  final bool Function(web.HTMLElement blockEl) _isMounted;
  final List<web.HTMLElement> _observed = [];
  late final web.ResizeObserver _ro;
  late final JSFunction _remeasureJs;
  web.FontFaceSet? _fonts;

  _ObserverCellClip(
    this._doc,
    this._win,
    JSFunction ctor,
    this._isMounted,
  ) {
    _ro = ctor.callAsConstructor<web.ResizeObserver>(_onResize.toJS);
    _remeasureJs = ((web.Event _) => _remeasure()).toJS;
    if ((_doc as JSObject).has('fonts')) {
      final fonts = _doc.fonts;
      _fonts = fonts;
      fonts.addEventListener('loadingdone', _remeasureJs);
    }
  }

  void _onResize(
    JSArray<web.ResizeObserverEntry> entries,
    web.ResizeObserver _,
  ) {
    final list = entries.toDart;
    for (final entry in list) {
      final target = entry.target as web.HTMLElement;
      if (!_isMounted(target)) {
        _ro.unobserve(target);
        _removeObserved(target);
        continue;
      }
      for (final anchor in _anchorsOf(target)) {
        clipGlyph(anchor, _win);
      }
    }
  }

  void _remeasure() {
    for (final el in List<web.HTMLElement>.of(_observed)) {
      _ro.unobserve(el);
      _observe(el);
    }
  }

  void _observe(web.HTMLElement el) =>
      _ro.observe(el, web.ResizeObserverOptions(box: 'border-box'));

  int _indexOfObserved(web.HTMLElement el) {
    for (var i = 0; i < _observed.length; i++) {
      if (_observed[i].isSameNode(el)) return i;
    }
    return -1;
  }

  void _removeObserved(web.HTMLElement el) {
    final i = _indexOfObserved(el);
    if (i >= 0) _observed.removeAt(i);
  }

  @override
  void watch(web.HTMLElement blockEl) {
    if (blockEl.closest('td') == null || _anchorsOf(blockEl).isEmpty) return;
    if (_indexOfObserved(blockEl) < 0) {
      _observed.add(blockEl);
    } else {
      // Chrome ignores `observe` on a target already observed with the same
      // box: unobserve first, so a glyph (re)drawn on a watched block (a
      // selected-¶ indicator, a re-rendered tracked ¶) is measured again.
      _ro.unobserve(blockEl);
    }
    // (Re-)observing fires the measuring callback.
    _observe(blockEl);
  }

  @override
  void disconnect() {
    _ro.disconnect();
    _observed.clear();
    _fonts?.removeEventListener('loadingdone', _remeasureJs);
    _fonts = null;
  }
}

List<web.HTMLElement> _anchorsOf(web.HTMLElement blockEl) {
  final nodes = blockEl.querySelectorAll(':scope > [$endAnchorAttr]');
  final anchors = <web.HTMLElement>[];
  for (var i = 0; i < nodes.length; i++) {
    final node = nodes.item(i);
    if (node != null && node.nodeType == web.Node.ELEMENT_NODE) {
      anchors.add(node as web.HTMLElement);
    }
  }
  return anchors;
}

/// Writes the glyph's clip from the [anchor]'s and its cell's border-box rects
/// (layout must be clean).
void clipGlyph(web.HTMLElement anchor, web.Window win) {
  final glyphEl = anchor.firstElementChild;
  final cell = anchor.closest('td');
  if (glyphEl == null || cell == null) return;
  final glyph = glyphEl as web.HTMLElement;
  final a = anchor.getBoundingClientRect();
  final c = cell.getBoundingClientRect();
  final style = win.getComputedStyle(glyph);
  final vertical =
      style.getPropertyValue('writing-mode').startsWith('vertical');
  final rtl = style.getPropertyValue('direction') == 'rtl';
  // Along the glyph's inline axis: x (LTR rightwards, RTL leftwards) or y
  // (vertical: downwards, RTL upwards).
  final num room = vertical
      ? (rtl ? a.bottom - c.top : c.bottom - a.top)
      : (rtl ? a.right - c.left : c.right - a.left);
  glyph.style.setProperty('max-inline-size', _px(math.max(0, room)));
  glyph.style.setProperty('overflow', 'clip');
}

/// CSS pixel length, without a trailing `.0` on whole values (dart2wasm prints
/// doubles as `20.0`).
String _px(num v) {
  final d = v.toDouble();
  if (d == d.truncateToDouble() && d.abs() < 1e15) return '${d.toInt()}px';
  return '${d}px';
}
