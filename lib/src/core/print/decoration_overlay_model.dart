/// Pure (VM-safe) model of the print backend's WIDGET decoration overlay:
/// placements, the reserved-attribute filter, and the engine-visual CSS.
///
/// Port of the pure half of `packages/print/src/decoration-overlay.ts`. The
/// DOM layer (`createWidgetOverlay`) lives in `decoration_overlay.dart`
/// (browser only). The attribute names `DECO_ID_ATTR` / `WIDGET_ATTR` are the
/// shared [decoIdAttr] / [widgetAttr] constants digital already uses.
library;

import '../decorations/decorations.dart';
import '../state/position_mapping.dart';

export '../digital/decorate_dom.dart' show decoIdAttr, widgetAttr;

/// Container-local placement of a widget: the caret rect of its anchor.
class WidgetPlacement {
  final double left;
  final double top;
  final double height;

  const WidgetPlacement({
    required this.left,
    required this.top,
    required this.height,
  });

  @override
  bool operator ==(Object other) =>
      other is WidgetPlacement &&
      other.left == left &&
      other.top == top &&
      other.height == height;

  @override
  int get hashCode => Object.hash(left, top, height);

  @override
  String toString() =>
      'WidgetPlacement(left: $left, top: $top, height: $height)';
}

/// One drawn instance of a widget. A widget in a header/footer body has one
/// instance per page showing that body, hence the separate [key].
class PlacedWidget {
  final String key;
  final WidgetDecoration widget;
  final WidgetPlacement placement;

  const PlacedWidget({
    required this.key,
    required this.widget,
    required this.placement,
  });

  @override
  String toString() => 'PlacedWidget($key, ${widget.id}, $placement)';
}

/// Host attributes are applied verbatim EXCEPT names the engine owns
/// (`data-tw-*` markers, block/embed stamps, editability, class/style) and
/// inline event handlers — the same reserved set digital's `decorate-dom`
/// filters.
bool isReservedAttribute(String name) {
  final n = name.toLowerCase();
  return n.startsWith('data-tw-') ||
      n == 'data-block-id' ||
      n == 'data-inline-embed' ||
      n == 'contenteditable' ||
      n == 'class' ||
      n == 'style' ||
      n.startsWith('on');
}

/// CSS for a decoration's engine visual ([DecorationStyle]) — mirrors digital.
/// Declarations are joined with `"; "` (no trailing separator); `""` when the
/// decoration draws no engine visual.
String decorationStyleCss(DecorationStyle? style) {
  final parts = <String>[];
  final bg = style?.backgroundColor;
  if (bg != null) parts.add('background-color: $bg');
  final u = style?.underline;
  if (u != null) {
    parts.add('text-decoration-line: underline');
    parts.add('text-decoration-style: ${u.style ?? 'solid'}');
    if (u.color != null) parts.add('text-decoration-color: ${u.color}');
    parts.add('text-decoration-skip-ink: none');
  }
  return parts.join('; ');
}

bool _recordEqual(Map<String, String>? a, Map<String, String>? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (b[entry.key] != entry.value) return false;
  }
  return true;
}

/// Whether two widgets render the same element (position is applied
/// separately), so the overlay can re-use the live element.
bool sameWidgetLook(WidgetDecoration a, WidgetDecoration b) {
  if (identical(a, b)) return true;
  final sa = a.style;
  final sb = b.style;
  return a.id == b.id &&
      a.text == b.text &&
      a.toDom == b.toDom &&
      a.cssClass == b.cssClass &&
      a.side == b.side &&
      sa?.backgroundColor == sb?.backgroundColor &&
      sa?.underline?.color == sb?.underline?.color &&
      sa?.underline?.style == sb?.underline?.style &&
      (sa?.underline == null) == (sb?.underline == null) &&
      _recordEqual(a.attributes, b.attributes);
}

/// Whether [widget] sits BEFORE its anchor (its end edge at the caret).
bool widgetSitsBefore(WidgetDecoration widget) => widget.side == Assoc.before;
