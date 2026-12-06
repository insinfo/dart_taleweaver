/// Word's absolute line-spacing rules ("Exatamente" / "Pelo menos").
///
/// The CSS model only knows a multiplier or a length for `line-height`, and
/// the IFC measures a line from its tallest font. Word additionally offers:
///
/// * **Exatamente N pt** — every line is exactly N tall, whatever its fonts
///   (taller glyphs overlap the neighbouring lines);
/// * **Pelo menos N pt** — a line is N tall unless its content is taller.
///
/// A [LineHeightRule] travels as the specified / computed `lineHeight` value
/// (the field is dynamic for parity with the TS `number | Length` union), so
/// it inherits into the runs of the paragraph exactly like a multiplier does.
/// Only the print IFC ([applyLineHeightRule]) and the CSS bridge interpret it;
/// font metrics treat it as `normal`.
library;

/// An absolute line-spacing rule (value in the model's px units).
class LineHeightRule {
  /// The line pitch (exact) or minimum line pitch (at least), in px.
  final double value;

  /// `true` = "Pelo menos" (minimum), `false` = "Exatamente".
  final bool atLeast;

  const LineHeightRule(this.value, {this.atLeast = false});

  /// The model attr form: `{unit: 'px', value: N}` (+ `rule: 'atLeast'`).
  Map<String, dynamic> toAttr() => {
        'unit': 'px',
        'value': value,
        if (atLeast) 'rule': 'atLeast',
      };

  /// Parses the structured `lineHeight` attr written by [toAttr] (and by the
  /// DOCX importer for `w:lineRule="exact" | "atLeast"`). A plain number is a
  /// multiplier and yields `null`.
  static LineHeightRule? fromAttr(dynamic raw) {
    if (raw is! Map) return null;
    final unit = raw['unit'];
    final value = raw['value'];
    if (unit != 'px' || value is! num || !value.isFinite || value <= 0) {
      return null;
    }
    return LineHeightRule(value.toDouble(), atLeast: raw['rule'] == 'atLeast');
  }

  /// The CSS `line-height` declaration value. "At least" has no CSS keyword;
  /// `max()` against the paragraph's natural pitch is the closest equivalent
  /// (the computed length inherits into the runs like Word's paragraph rule).
  String toCss() {
    final px = _num(value);
    return atLeast ? 'max(${px}px, 1.2em)' : '${px}px';
  }

  /// The line pitch Word uses for a line whose content measures [natural].
  double resolve(double natural) =>
      atLeast ? (natural > value ? natural : value) : value;

  @override
  bool operator ==(Object other) =>
      other is LineHeightRule &&
      other.value == value &&
      other.atLeast == atLeast;

  @override
  int get hashCode => Object.hash(value, atLeast);

  @override
  String toString() =>
      'LineHeightRule(${atLeast ? 'atLeast' : 'exact'} $value)';
}

String _num(double value) => value == value.truncateToDouble()
    ? value.toInt().toString()
    : value.toString();

/// The line pitch of a line whose fonts measure [natural], under the
/// paragraph's computed `lineHeight` (only a [LineHeightRule] changes it).
double applyLineHeightRule(dynamic lineHeight, double natural) =>
    lineHeight is LineHeightRule ? lineHeight.resolve(natural) : natural;
