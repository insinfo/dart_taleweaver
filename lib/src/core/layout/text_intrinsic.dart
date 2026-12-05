library;

import '../styles/computed_style.dart';
import 'graphemes.dart';
import 'text_shaper.dart';

class IntrinsicTextSize {
  final double minContent;
  final double maxContent;
  const IntrinsicTextSize({required this.minContent, required this.maxContent});

  @override
  bool operator ==(Object other) =>
      other is IntrinsicTextSize &&
      other.minContent == minContent &&
      other.maxContent == maxContent;

  @override
  int get hashCode => Object.hash(minContent, maxContent);
}

/// Extended intrinsic contribution carried through the intrinsic-sizes pass
/// (CSS Text §8 + CSS Sizing §5).
///
/// Supersets [IntrinsicTextSize] with [firstCluster] and [restMin] so that
/// `text-indent` can be applied to a block's first formatted line.
/// [minContent] is always `max(firstCluster, restMin)`.
class IntrinsicContribution {
  final double minContent;
  final double maxContent;
  final double firstCluster;
  final double restMin;

  const IntrinsicContribution({
    required this.minContent,
    required this.maxContent,
    required this.firstCluster,
    required this.restMin,
  });

  @override
  bool operator ==(Object other) =>
      other is IntrinsicContribution &&
      other.minContent == minContent &&
      other.maxContent == maxContent &&
      other.firstCluster == firstCluster &&
      other.restMin == restMin;

  @override
  int get hashCode =>
      Object.hash(minContent, maxContent, firstCluster, restMin);
}

/// Per-render-node cache for [IntrinsicContribution], keyed by stable
/// render-node identity.
class IntrinsicSizesCache {
  final Map<String, IntrinsicContribution> _map = {};

  IntrinsicContribution? get(String renderNodeKey) => _map[renderNodeKey];

  void set(String renderNodeKey, IntrinsicContribution value) {
    _map[renderNodeKey] = value;
  }

  void invalidate(String renderNodeKey) {
    _map.remove(renderNodeKey);
  }

  void clear() {
    _map.clear();
  }
}

IntrinsicSizesCache createIntrinsicSizesCache() => IntrinsicSizesCache();

/// Computes extended intrinsic contribution (`firstCluster`, `restMin`,
/// `minContent`, `maxContent`) from the active shaper.
IntrinsicContribution measureIntrinsicContribution(
    String text, TextShaper shaper, ComputedStyle style) {
  if (text.isEmpty) {
    return const IntrinsicContribution(
      minContent: 0,
      maxContent: 0,
      firstCluster: 0,
      restMin: 0,
    );
  }
  var firstCluster = 0.0;
  var restMin = 0.0;
  var isFirst = true;
  for (final cluster in graphemeClusters(text)) {
    final width =
        shaper.shape(cluster, style, style.direction).unbreakableRunInlineSize;
    if (isFirst) {
      firstCluster = width;
      isFirst = false;
    } else if (width > restMin) {
      restMin = width;
    }
  }
  final minContent = firstCluster > restMin ? firstCluster : restMin;
  var maxContent = 0.0;
  for (final word in text.split(RegExp(r'\s+'))) {
    if (word.isEmpty) continue;
    final width =
        shaper.shape(word, style, style.direction).unbreakableRunInlineSize;
    if (width > maxContent) maxContent = width;
  }
  return IntrinsicContribution(
    minContent: minContent,
    maxContent: maxContent,
    firstCluster: firstCluster,
    restMin: restMin,
  );
}

/// Computes CSS-like min/max content widths from the active shaper. The
/// min-content width is the widest grapheme cluster; max-content is the
/// widest whitespace-delimited unbreakable run.
IntrinsicTextSize measureIntrinsicText(
    String text, TextShaper shaper, ComputedStyle style) {
  final c = measureIntrinsicContribution(text, shaper, style);
  return IntrinsicTextSize(minContent: c.minContent, maxContent: c.maxContent);
}
