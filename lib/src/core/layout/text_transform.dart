/// Port of `core/src/layout/text-transform.ts`.
library;

import '../styles/style.dart';

/// Result of [transformRun]: the case-mapped [display] string and, per
/// SOURCE UTF-16 code unit, the number of display code units it produced.
class TransformedRun {
  final String display;
  final List<int> sourceDisplayLengths;
  const TransformedRun(this.display, this.sourceDisplayLengths);
}

/// Unconditional full upper-case mappings of Unicode `SpecialCasing.txt`
/// that grow a code unit (JS `String.prototype.toUpperCase` applies them;
/// the Dart VM's `toUpperCase` does not — e.g. `'ß'.toUpperCase()` is `'ß'`
/// on the VM but `'SS'` in JS). Keeps VM and web layout identical to TS.
const Map<String, String> _specialUpper = {
  'ß': 'SS', // ß
  'ŉ': 'ʼN', // ŉ
  'ǰ': 'J̌', // ǰ
  'ΐ': 'Ϊ́', // ΐ
  'ΰ': 'Ϋ́', // ΰ
  'և': 'ԵՒ', // և
  'ẖ': 'H̱', // ẖ
  'ẗ': 'T̈', // ẗ
  'ẘ': 'W̊', // ẘ
  'ẙ': 'Y̊', // ẙ
  'ẚ': 'Aʾ', // ẚ
  'ὐ': 'Υ̓', // ὐ
  'ᾳ': 'ΑΙ', // ᾳ
  'ᾼ': 'ΑΙ', // ᾼ
  'ῃ': 'ΗΙ', // ῃ
  'ῌ': 'ΗΙ', // ῌ
  'ῖ': 'Ι͂', // ῖ
  'ῦ': 'Υ͂', // ῦ
  'ῳ': 'ΩΙ', // ῳ
  'ῼ': 'ΩΙ', // ῼ
  'ﬀ': 'FF', // ﬀ
  'ﬁ': 'FI', // ﬁ
  'ﬂ': 'FL', // ﬂ
  'ﬃ': 'FFI', // ﬃ
  'ﬄ': 'FFL', // ﬄ
  'ﬅ': 'ST', // ﬅ
  'ﬆ': 'ST', // ﬆ
  'ﬓ': 'ՄՆ', // ﬓ
  'ﬔ': 'ՄԵ', // ﬔ
  'ﬕ': 'ՄԻ', // ﬕ
  'ﬖ': 'ՎՆ', // ﬖ
  'ﬗ': 'ՄԽ', // ﬗ
};

/// Unconditional full lower-case mappings of `SpecialCasing.txt` (JS
/// `toLowerCase` parity): `İ` → `i̇`.
const Map<String, String> _specialLower = {
  'İ': 'i̇', // İ
};

String _toUpper(String ch) => _specialUpper[ch] ?? ch.toUpperCase();
String _toLower(String ch) => _specialLower[ch] ?? ch.toLowerCase();

/// Transform one run's text per [mode]. Returns the display string + per
/// SOURCE code unit (UTF-16 — index-aligned with state offsets) the count of
/// display code units it produced. [TextTransform.none] is the identity.
TransformedRun transformRun(String text, TextTransform mode) {
  if (mode == TextTransform.none) {
    return TransformedRun(text, List.filled(text.length, 1));
  }
  final lengths = <int>[];
  final output = StringBuffer();
  var atWordStart = true;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    String transformed;
    if (mode == TextTransform.uppercase) {
      transformed = _toUpper(char);
    } else if (mode == TextTransform.lowercase) {
      transformed = _toLower(char);
    } else {
      // capitalize: uppercase the first cased char after a boundary.
      final isSpace = char.trim().isEmpty;
      final isCased = char.toLowerCase() != char.toUpperCase() ||
          _specialUpper.containsKey(char);
      if (atWordStart && isCased) {
        transformed = _toUpper(char);
        atWordStart = false;
      } else {
        transformed = char;
        if (isSpace) atWordStart = true;
      }
    }
    output.write(transformed);
    lengths.add(transformed.length);
  }
  return TransformedRun(output.toString(), lengths);
}
