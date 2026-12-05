/// Footnote counter formatting (port of `footnotes/format-counter.ts`).
library;

import '../styles/format_counter.dart' as bare;
import 'types.dart';

const List<String> _symbolCycle = ['*', '†', '‡', '§', '‖', '¶'];

/// Format a 1-based counter [value] under [format], bare (no suffix).
///
/// Throws [RangeError] if [value] < 1.
String formatCounter(int value, CounterFormat format) {
  if (value < 1) {
    throw RangeError.value(
        value, 'value', 'formatCounter: value must be a positive integer');
  }
  if (format == 'symbol') return _toSymbol(value);
  return bare.formatCounter(value, format);
}

String _toSymbol(int n) {
  final zero = n - 1;
  final glyph = _symbolCycle[zero % _symbolCycle.length];
  final repeats = zero ~/ _symbolCycle.length + 1;
  return glyph * repeats;
}
