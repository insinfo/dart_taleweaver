/// Per-paragraph bidi resolution helper for the IFC.
///
/// Port of `packages/print/src/layout/ifc-bidi.ts`.
///
/// UAX #9 bidi is inherently per-PARAGRAPH: a run's resolved embedding level
/// depends on the surrounding text, so the engine must run on the FULL
/// paragraph source (assembled by the IFC in logical order); callers then
/// query "what level is the character at UTF-16 offset N".
///
/// [resolveBidi] indexes by CODE POINT, but layout offsets (cluster
/// start/end, token bases) are UTF-16 code-UNIT offsets. For astral
/// characters (emoji, Plane-1 scripts) the two differ, so a query MUST
/// convert through [ParagraphBidi.cpIndexAtUtf16], never assume 1:1.
library;

import '../../layout/uax9/bidi.dart';
import '../../layout/uax9/bidi_class.dart';
import '../../styles/writing_mode.dart';

/// A paragraph's resolved UAX #9 levels plus the UTF-16 → code-point map.
class ParagraphBidi {
  /// Per-code-point embedding levels (from [resolveBidi]).
  final List<int> levels;

  /// Per-code-point ORIGINAL bidi class (for L1 in the line reorder).
  final List<BidiClass> types;
  final int paragraphLevel;

  /// UTF-16 offset → code-point index. Length is `source.length + 1` (the
  /// final entry is the end sentinel = total code-point count). An offset on
  /// an astral character's low surrogate clamps to that code point's index.
  /// Use [bidiLevelAtSourceOffset], not this directly.
  final List<int> cpIndexAtUtf16;

  const ParagraphBidi({
    required this.levels,
    required this.types,
    required this.paragraphLevel,
    required this.cpIndexAtUtf16,
  });
}

/// Resolves [source] (one paragraph, logical order) under [base].
ParagraphBidi resolveParagraphBidi(String source, Direction base) {
  final r =
      resolveBidi(source, baseDirection: base == Direction.rtl ? 'rtl' : 'ltr');
  final map = List<int>.filled(source.length + 1, 0);
  var cp = 0;
  var u = 0;
  for (final rune in source.runes) {
    map[u] = cp;
    if (rune > 0xFFFF) {
      // The low surrogate offset clamps to this code point's start index.
      map[u + 1] = cp;
      u += 2;
    } else {
      u += 1;
    }
    cp += 1;
  }
  map[source.length] = cp;
  return ParagraphBidi(
    levels: r.levels,
    types: r.types,
    paragraphLevel: r.paragraphLevel,
    cpIndexAtUtf16: map,
  );
}

/// Embedding level of the character at UTF-16 [utf16Offset] of [pb]'s
/// source. Out-of-range offsets clamp to `[0, source.length]`; the end
/// sentinel (and an empty source) report the paragraph level.
int bidiLevelAtSourceOffset(ParagraphBidi pb, int utf16Offset) {
  final maxIndex = pb.cpIndexAtUtf16.length - 1;
  final clamped = utf16Offset < 0
      ? 0
      : utf16Offset > maxIndex
          ? maxIndex
          : utf16Offset;
  final cpIndex = pb.cpIndexAtUtf16[clamped];
  if (cpIndex >= pb.levels.length) return pb.paragraphLevel;
  return pb.levels[cpIndex];
}
