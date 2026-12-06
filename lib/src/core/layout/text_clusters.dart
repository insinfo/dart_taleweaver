/// Shared grapheme-cluster segmentation for the canvas backend.
///
/// Port of `packages/print/src/text-clusters.ts`.
///
/// The canvas shaper and the canvas renderer MUST segment text identically:
/// the shaper sums per-cluster advances into layout / caret / hit-test
/// positions and paint draws each cluster at the SAME cumulative advance;
/// divergence reintroduces per-cluster paint drift. Routing both through
/// this helper (a thin wrapper of [graphemeClusters]) keeps them in lockstep,
/// and in lockstep with the mock shaper used in unit tests.
///
/// Segments by UAX #29 grapheme cluster (combining marks, surrogate pairs,
/// ZWJ sequences and regional-indicator flags each become ONE cluster).
library;

import 'graphemes.dart';
import 'text_spacing.dart';

/// [text] split into grapheme clusters.
List<String> segmentClusters(String text) => graphemeClusters(text);

/// U+00AD SOFT HYPHEN.
const String softHyphen = '­';

/// `true` for the zero-advance, never-painted soft hyphen cluster.
bool isSoftHyphen(String cluster) => cluster == softHyphen;

/// Inline advance of one cluster: its measured width ([measure], e.g. the
/// canvas `measureText(cluster).width`) plus CSS Text 3 §8 letter- / word-
/// spacing. U+00AD advances 0 (browser `measureText` often reports a
/// rendered-hyphen width for it), keeping word widths invariant to embedded
/// soft hyphens. The shaper and every paint loop sum this single rule, so
/// painted glyph origins equal the caret.
double clusterAdvance(
  double Function(String cluster) measure,
  String cluster,
  double letterPx,
  double wordPx,
) {
  if (isSoftHyphen(cluster)) return 0;
  return measure(cluster) + clusterSpacing(cluster, letterPx, wordPx);
}
