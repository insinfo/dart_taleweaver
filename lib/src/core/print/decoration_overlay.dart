/// DOM overlay for WIDGET decorations on the canvas backend.
///
/// A canvas cannot host DOM inline, so each widget is an absolutely-positioned
/// element in an overlay layer inside the controller's container, placed at
/// the caret rect of its position. Widgets occupy ZERO document offsets: they
/// are not in the document, the caret / hit-test never see them, and copy
/// never includes them (they are `user-select: none` and live outside the
/// focus host). They do NOT reflow text — a widget overlays the text after
/// its anchor.
///
/// Port of `packages/print/src/decoration-overlay.ts`; the pure half lives in
/// `decoration_overlay_model.dart` and is re-exported here.
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../decorations/decorations.dart';
import '../digital/decorate_dom.dart';
import 'decoration_overlay_model.dart';

export 'decoration_overlay_model.dart';

/// The widget instance under a pointer target ([WidgetOverlay.widgetAt]).
class WidgetHit {
  final WidgetDecoration widget;
  final web.HTMLElement el;
  const WidgetHit(this.widget, this.el);
}

/// The live widget layer of one controller container.
abstract interface class WidgetOverlay {
  /// The absolutely-positioned layer element holding every widget instance.
  web.HTMLElement get layer;

  /// Draw exactly [placed] (re-using each element whose look is unchanged) at
  /// its placement; instances not listed (anchor off-screen, widget removed)
  /// are removed.
  void sync(List<PlacedWidget> placed);

  /// The widget instance element containing [target], if any.
  WidgetHit? widgetAt(web.EventTarget? target);

  /// Every live element drawing widget [id] (one per visible instance).
  List<web.HTMLElement> elements(String id);

  void destroy();
}

/// Mount a widget layer into [container].
WidgetOverlay createWidgetOverlay(web.HTMLElement container) =>
    _WidgetOverlay(container);

class _LiveWidget {
  final WidgetDecoration widget;
  final web.HTMLElement el;
  const _LiveWidget(this.widget, this.el);
}

/// CSS length in px; integral values print without a fraction (`12px`).
String _px(double v) =>
    v == v.truncateToDouble() && v.isFinite ? '${v.toInt()}px' : '${v}px';

final RegExp _whitespace = RegExp(r'\s+');

web.HTMLElement _buildWidget(WidgetDecoration w, web.Document doc) {
  final el = doc.createElement('span') as web.HTMLElement;
  el.setAttribute(decoIdAttr, w.id);
  el.setAttribute(widgetAttr, '');
  el.setAttribute('contenteditable', 'false');
  final css = decorationStyleCss(w.style);
  el.setAttribute(
    'style',
    'position: absolute; white-space: pre; user-select: none; '
        'pointer-events: auto${css.isNotEmpty ? '; $css' : ''}',
  );
  final cssClass = w.cssClass;
  if (cssClass != null) {
    for (final c in cssClass.split(_whitespace)) {
      if (c.isNotEmpty) el.classList.add(c);
    }
  }
  // Reserved names are dropped (isReservedAttribute); syntactically invalid
  // names too, which `setAttribute` would otherwise throw on.
  final attributes = w.attributes;
  if (attributes != null) {
    for (final entry in attributes.entries) {
      if (isAllowedDecorationAttribute(entry.key)) {
        el.setAttribute(entry.key, entry.value);
      }
    }
  }
  final content = _toDomNode(w, doc);
  if (content != null) {
    el.appendChild(content);
  } else if (w.text != null) {
    el.appendChild(doc.createTextNode(w.text!));
  }
  return el;
}

/// The host's `toDom` result when it is a DOM node, else `null`.
web.Node? _toDomNode(WidgetDecoration w, web.Document doc) {
  final toDom = w.toDom;
  if (toDom == null) return null;
  final Object content = toDom(doc);
  try {
    final js = content as JSAny;
    if (js.isA<web.Node>()) return js as web.Node;
  } catch (_) {
    // A non-JS Dart object: not a node.
  }
  return null;
}

class _WidgetOverlay implements WidgetOverlay {
  final web.Document _doc;
  @override
  final web.HTMLElement layer;
  final Map<String, _LiveWidget> _live = {};

  _WidgetOverlay(web.HTMLElement container)
      : _doc = container.ownerDocument ?? web.document,
        layer = (container.ownerDocument ?? web.document).createElement('div')
            as web.HTMLElement {
    layer.setAttribute('data-tw-widget-layer', '');
    final s = layer.style;
    s.position = 'absolute';
    s.left = '0';
    s.top = '0';
    s.width = '0';
    s.height = '0';
    s.overflow = 'visible';
    s.pointerEvents = 'none';
    s.zIndex = '1';
    container.appendChild(layer);
  }

  @override
  void sync(List<PlacedWidget> placed) {
    final seen = <String>{};
    for (final p in placed) {
      seen.add(p.key);
      final w = p.widget;
      final prev = _live[p.key];
      final web.HTMLElement el;
      if (prev == null || !sameWidgetLook(prev.widget, w)) {
        el = _buildWidget(w, _doc);
        if (prev != null) {
          prev.el.replaceWith(el);
        } else {
          layer.appendChild(el);
        }
      } else {
        el = prev.el;
      }
      _live[p.key] = _LiveWidget(w, el);
      final s = el.style;
      s.left = _px(p.placement.left);
      s.top = _px(p.placement.top);
      s.height = _px(p.placement.height);
      s.lineHeight = _px(p.placement.height);
      // side before: the widget sits BEFORE its anchor — its end edge at the
      // caret.
      s.transform = widgetSitsBefore(w) ? 'translateX(-100%)' : '';
    }
    final stale = [
      for (final key in _live.keys)
        if (!seen.contains(key)) key,
    ];
    for (final key in stale) {
      _live.remove(key)!.el.remove();
    }
  }

  @override
  WidgetHit? widgetAt(web.EventTarget? target) {
    if (target == null) return null;
    web.Element? el;
    if (target.isA<web.Element>()) {
      el = target as web.Element;
    } else if (target.isA<web.Node>()) {
      el = (target as web.Node).parentElement;
    }
    while (el != null && el != layer) {
      if (el.hasAttribute(widgetAttr)) {
        for (final entry in _live.values) {
          if (entry.el == el && entry.el.isConnected) {
            return WidgetHit(entry.widget, entry.el);
          }
        }
      }
      el = el.parentElement;
    }
    return null;
  }

  @override
  List<web.HTMLElement> elements(String id) => [
        for (final entry in _live.values)
          if (entry.widget.id == id) entry.el,
      ];

  @override
  void destroy() {
    layer.remove();
    _live.clear();
  }
}
