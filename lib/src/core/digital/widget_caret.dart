/// Pure-Dart caret hopping helpers for zero-width widget decorations (VM-safe).
///
/// Port of the caret boundary logic from
/// `packages/digital/src/editor-digital/widget-caret.ts`.
library;

/// Direction of inline caret travel when checking for adjacent widget spans.
enum WidgetCaretDirection {
  forward,
  backward,
}

/// Advances [index] past any consecutive leading widget slots (`isWidget[i] == true`).
///
/// [index] is clamped to `[0, isWidget.length]`.
int pastLeadingWidgets(List<bool> isWidget, int index) {
  var i = index.clamp(0, isWidget.length);
  while (i < isWidget.length && isWidget[i]) {
    i++;
  }
  return i;
}

/// Retreats [index] before any consecutive trailing widget slots
/// (`isWidget[i - 1] == true`).
///
/// [index] is clamped to `[0, isWidget.length]`.
int beforeTrailingWidgets(List<bool> isWidget, int index) {
  var i = index.clamp(0, isWidget.length);
  while (i > 0 && isWidget[i - 1]) {
    i--;
  }
  return i;
}

/// Computes the target child boundary index when a caret at [index] moves in
/// [direction] and would otherwise land on a zero-width widget decoration.
///
/// Returns `null` when the immediately adjacent child in [direction] is not a
/// widget (so normal caret movement proceeds unchanged). Otherwise hops cleanly
/// past all consecutive widgets in [direction].
int? hopWidgetBoundary({
  required List<bool> isWidget,
  required int index,
  required WidgetCaretDirection direction,
}) {
  final clamped = index.clamp(0, isWidget.length);
  switch (direction) {
    case WidgetCaretDirection.forward:
      if (clamped >= isWidget.length || !isWidget[clamped]) return null;
      return pastLeadingWidgets(isWidget, clamped);
    case WidgetCaretDirection.backward:
      if (clamped <= 0 || !isWidget[clamped - 1]) return null;
      return beforeTrailingWidgets(isWidget, clamped);
  }
}
