/// Font-size units: the model stores CSS pixels, the Word UI speaks points.
///
/// ## Unit model
///
/// The `fontSize` run attr (and every `fontSize` inside a named style's
/// `runAttrs`) is a **CSS pixel** value at 96 dpi, exactly as in the TS
/// Taleweaver core (`fontSizeInterpreter`: "number → px shorthand"). The
/// cascade turns it into `Length.px`, the digital view emits it as CSS
/// `font-size: <n>px`, and the print shaper / PDF measure it as px at 96 dpi
/// (1pt = 4/3 px). Keeping the model in px keeps documents and Yjs updates
/// interchangeable with the TS editor.
///
/// Word, however, shows and accepts font sizes in **points** — the ribbon's
/// size box, Aumentar/Diminuir fonte, the Fonte dialog (Ctrl+D), the style
/// editor and the DOCX `w:sz` (half-points). Those edges convert with the
/// helpers below: `px = pt × 4/3` on the way in, `pt = px × 3/4` on the way
/// out. The editor's default (unformatted) size is the cascade's initial
/// 16px = **12pt**.
library;

/// CSS pixels per typographic point at 96 dpi.
const double pxPerPt = 96 / 72;

/// The editor's default font size in points (the cascade's initial 16px).
const double defaultFontSizePt = 12;

/// Word's font-size list (points) — the ribbon's size box and the
/// Ctrl+Shift+> / < (Aumentar/Diminuir fonte) ladder.
const List<double> wordFontSizesPt = [
  8,
  9,
  10,
  10.5,
  11,
  12,
  14,
  16,
  18,
  20,
  22,
  24,
  26,
  28,
  36,
  48,
  72,
];

/// Model value (px) for a size in points. Written as `pt × 4 / 3` (not
/// `pt × pxPerPt`) so whole-pixel results such as 12pt → 16px are exact.
double fontSizePtToPx(num pt) => pt * 4 / 3;

/// Size in points for a model value (px), rounded to hundredths so values
/// written through [fontSizePtToPx] read back exactly (`11pt → 14.67px →
/// 11pt`).
double fontSizePxToPt(num px) => (px * 3 / 4 * 100).roundToDouble() / 100;

/// Points of a raw model `fontSize` attr: a positive finite number (px), else
/// `null` (unset, `'mixed'` or a structured length the UI cannot show).
double? fontSizeAttrToPt(Object? value) =>
    value is num && value.isFinite && value > 0 ? fontSizePxToPt(value) : null;

/// A point size as the UI writes it: no trailing `.0`, at most two decimals
/// (`12`, `10.5`, `11.25`). Uses `.` — the value of form controls.
String formatFontSizePt(num pt) {
  final rounded = (pt * 100).roundToDouble() / 100;
  if (rounded == rounded.roundToDouble()) return rounded.toInt().toString();
  var text = rounded.toStringAsFixed(2);
  while (text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  return text;
}

/// [formatFontSizePt] with the pt-BR decimal comma (`10,5`), for labels.
String formatFontSizePtLabel(num pt) =>
    formatFontSizePt(pt).replaceAll('.', ',');

/// Parses a point size typed by the user (`10.5`, `10,5`, `11 pt`); `null`
/// when it is not a positive number.
double? parseFontSizePt(String text) {
  final cleaned = text
      .trim()
      .toLowerCase()
      .replaceAll('pt', '')
      .trim()
      .replaceAll(',', '.');
  final value = double.tryParse(cleaned);
  return value != null && value.isFinite && value > 0 ? value : null;
}

/// The next size on Word's ladder from [pt] ([grow] up or down). Past 72 the
/// ladder steps by 10; under 8 by 1 (never below 1). Mirrors Word's
/// Ctrl+Shift+> / Ctrl+Shift+< and the ribbon's Aumentar/Diminuir fonte.
double nextLadderFontSizePt(double pt, {required bool grow}) {
  if (grow) {
    for (final step in wordFontSizesPt) {
      if (step > pt) return step;
    }
    return ((pt / 10).floor() + 1) * 10.0;
  }
  for (final step in wordFontSizesPt.reversed) {
    if (step < pt) return step;
  }
  return pt - 1 < 1 ? 1 : pt - 1;
}
