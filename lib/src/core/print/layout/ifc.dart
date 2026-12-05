library;

import 'dart:math' as math;

import '../../layout/hyphenator.dart';
import '../../layout/text_shaper.dart';
import '../../layout/uax9/bidi.dart';
import '../../render/layout_metadata.dart';
import '../../state/block_id.dart';
import '../../styles/computed_style.dart';
import '../../styles/style.dart';
import '../../styles/tab_stops.dart';
import '../../styles/writing_mode.dart';
import 'ifc_align.dart';
import 'layout_box.dart';

List<LineBox> layoutInlineText(
    {required String text,
    required BlockId ownerBlockId,
    required TextShaper shaper,
    required ComputedStyle style,
    required double maxInlineSize,
    double blockOffset = 0,
    Hyphenator? hyphenator}) {
  final shaped = shaper.shape(text, style, style.direction);
  final metrics = shaper.measureFontMetrics(style);
  final hyphenAdvance = style.hyphens == Hyphens.auto
      ? shaper.shape('-', style, style.direction).unbreakableRunInlineSize
      : 0.0;
  final lines = <LineBox>[];
  var lineStart = 0;
  var lineStartCluster = 0;
  var lineWidth = 0.0;
  var lineIndex = 0;
  var lastSoftBreakCluster = -1;
  var lastBreakKind = 'soft';
  final breakKinds = <int, String>{
    for (final point in shaped.breakOpportunities)
      point.clusterIndex: point.kind,
  };
  if (hyphenator != null &&
      style.hyphens == Hyphens.auto &&
      style.language.isNotEmpty) {
    for (final match in RegExp(r'[A-Za-z]+').allMatches(text)) {
      final word = match.group(0)!;
      for (final point in hyphenator.hyphenate(word, style.language)) {
        final offset = match.start + point;
        if (offset > match.start && offset < match.end) {
          breakKinds[offset] = 'hyphen';
        }
      }
    }
  }
  for (var index = 0; index < shaped.clusters.length; index++) {
    final cluster = shaped.clusters[index];
    final breakKind = breakKinds[cluster.start];
    if (breakKind == 'soft' || breakKind == 'hyphen') {
      lastSoftBreakCluster = index;
      lastBreakKind = breakKind!;
    }
    if (breakKind == 'hard') {
      var hardOffset = cluster.start;
      var hardCluster = index;
      final newline = text.lastIndexOf('\n', cluster.start - 1);
      if (newline >= lineStart) {
        hardOffset = newline;
        for (var candidate = lineStartCluster; candidate < index; candidate++) {
          if (shaped.clusters[candidate].start == newline) {
            hardCluster = candidate;
            break;
          }
        }
      }
      lines.add(_line(
          text.substring(lineStart, hardOffset),
          ownerBlockId,
          lineStart,
          hardOffset,
          _widthForRange(shaped.clusters, lineStartCluster, hardCluster),
          blockOffset +
              lineIndex * (metrics.ascent + metrics.descent + metrics.lineGap),
          style,
          metrics,
          lineIndex));
      lineStart = cluster.start;
      lineStartCluster = index;
      lineWidth = 0;
      lineIndex++;
      lastSoftBreakCluster = -1;
      lastBreakKind = 'soft';
    }
    if (lineWidth > 0 && lineWidth + cluster.inlineAdvance > maxInlineSize) {
      if (lastSoftBreakCluster >= lineStartCluster) {
        final breakCluster = lastSoftBreakCluster;
        final breakOffset = shaped.clusters[breakCluster].start;
        // The normal path below recomputes the width from measured clusters;
        // only the source boundary is needed here because lineWidth already
        // contains the pre-break advances.
        final measuredWidth =
            _widthForRange(shaped.clusters, lineStartCluster, breakCluster);
        final endsWithHyphen = lastBreakKind == 'hyphen';
        lines.add(_line(
            text.substring(lineStart, breakOffset),
            ownerBlockId,
            lineStart,
            breakOffset,
            measuredWidth + (endsWithHyphen ? hyphenAdvance : 0),
            blockOffset +
                lineIndex *
                    (metrics.ascent + metrics.descent + metrics.lineGap),
            style,
            metrics,
            lineIndex,
            endsWithHyphen: endsWithHyphen));
        lineStart = breakOffset;
        lineStartCluster = breakCluster;
        // The new line carries the clusters after the break INCLUDING the
        // current one (skipping it here lost its advance from the width).
        lineWidth = _widthForRange(shaped.clusters, breakCluster, index + 1);
        lineIndex++;
        lastSoftBreakCluster = -1;
        lastBreakKind = 'soft';
        continue;
      }
      lines.add(_line(
          text.substring(lineStart, cluster.start),
          ownerBlockId,
          lineStart,
          cluster.start,
          lineWidth,
          blockOffset +
              lineIndex * (metrics.ascent + metrics.descent + metrics.lineGap),
          style,
          metrics,
          lineIndex));
      lineStart = cluster.start;
      lineStartCluster = index;
      lineWidth = 0;
      lineIndex++;
      lastSoftBreakCluster = -1;
      lastBreakKind = 'soft';
    }
    lineWidth += cluster.inlineAdvance;
  }
  lines.add(_line(
      text.substring(lineStart),
      ownerBlockId,
      lineStart,
      text.length,
      lineWidth,
      blockOffset +
          lineIndex * (metrics.ascent + metrics.descent + metrics.lineGap),
      style,
      metrics,
      lineIndex));
  return lines;
}

double _widthForRange(List<Cluster> clusters, int start, int end) {
  var width = 0.0;
  for (var i = start; i < end; i++) width += clusters[i].inlineAdvance;
  return width;
}

LineBox _line(String text, BlockId owner, int start, int end, double width,
    double blockOffset, ComputedStyle style, FontMetrics metrics, int lineIndex,
    {bool endsWithHyphen = false}) {
  final run = TextRunBox(
      key: '$owner-line-$lineIndex-text',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: width,
      blockSize: metrics.ascent + metrics.descent + metrics.lineGap,
      x: 0,
      y: 0,
      width: width,
      height: metrics.ascent + metrics.descent + metrics.lineGap,
      writingMode: style.writingMode,
      direction: style.direction,
      computedStyle: style,
      text: text,
      offsetLength: end - start);
  return LineBox(
      key: '$owner-line-$lineIndex',
      inlineOffset: 0,
      blockOffset: blockOffset,
      inlineSize: width,
      blockSize: run.height,
      x: 0,
      y: blockOffset,
      width: width,
      height: run.height,
      writingMode: style.writingMode,
      direction: style.direction,
      computedStyle: style,
      children: [run],
      baseline: metrics.ascent,
      ownerBlockId: owner,
      offsetStart: start,
      endsWithHyphen: endsWithHyphen);
}

/// Block-axis raise for `vertical-align: super`, as a fraction of the PARENT
/// (line/block) font-size (CSS Inline 3 baseline-shift). Port of the TS
/// `SUPERSCRIPT_RAISE_FRACTION` (`print/src/layout/ifc.ts`).
const double superscriptRaiseFraction = 0.34;

/// Block-axis drop for `vertical-align: sub`, as a fraction of the PARENT
/// font-size. Port of the TS `SUBSCRIPT_LOWER_FRACTION`.
const double subscriptLowerFraction = 0.2;

/// The single source character an atomic inline occupies in the paragraph's
/// logical text (U+FFFC OBJECT REPLACEMENT CHARACTER, UAX #14 class CB).
const String objectReplacementChar = '￼';

/// A styled inline span input to [layoutInlineSpans].
class StyledInlineSpan {
  /// The span's text. For an [isAtomic] span this is the DISPLAY text only
  /// (painted, measured); it never contributes to logical offsets.
  final String text;
  final ComputedStyle style;
  final bool isTab;
  final LeaderStyle? tabLeader;
  final String? link;

  /// An atomic inline (an `inline-block` / embed): exactly ONE logical offset
  /// unit regardless of [text] length, laid out as one unbreakable token —
  /// port of the TS IFC's one-token-per-inline-block rule.
  final bool isAtomic;

  /// Explicit inline advance for an [isAtomic] span (e.g. an inline image's
  /// width, a definite `inline-size`). When `null` the advance is the shaped
  /// width of [text] in [style].
  final double? atomicInlineSize;

  /// Render metadata of an [isAtomic] span's source element (e.g. a
  /// cross-reference field's `embedType`/`targetId`/`refMode`). Copied onto
  /// the resulting [TextRunBox.metadata].
  final LayoutBoxMetadata? metadata;

  /// Render key of an [isAtomic] span's source element. Copied onto the
  /// resulting [TextRunBox.embedKey].
  final String? embedKey;

  const StyledInlineSpan({
    required this.text,
    required this.style,
    this.isTab = false,
    this.tabLeader,
    this.link,
    this.isAtomic = false,
    this.atomicInlineSize,
    this.metadata,
    this.embedKey,
  });
}

/// Block-axis shift (negative = up) of an inline run for its
/// `vertical-align`, relative to the baseline-aligned position. Only
/// `super`/`sub` shift: runs span the whole line box, so `top`/`middle`/
/// `bottom` coincide with baseline alignment here.
double _verticalAlignShift(ComputedStyle style, double parentFontSize) {
  return switch (style.verticalAlign) {
    VerticalAlign.superAlign => -parentFontSize * superscriptRaiseFraction,
    VerticalAlign.sub => parentFontSize * subscriptLowerFraction,
    _ => 0.0,
  };
}

/// Compute per-UTF-16-code-unit UAX #9 embedding levels for [text].
List<int> computeEmbeddingLevels(
  String text, {
  Direction baseDirection = Direction.ltr,
}) {
  if (text.isEmpty) return const [];
  final bidi = resolveBidi(
    text,
    baseDirection: baseDirection == Direction.rtl ? 'rtl' : 'ltr',
  );
  final lineLevels = applyL1(bidi.levels, bidi.types, bidi.paragraphLevel);
  final out = List<int>.filled(text.length, bidi.paragraphLevel);
  var cpIndex = 0;
  var cuIndex = 0;
  for (final rune in text.runes) {
    final level =
        cpIndex < lineLevels.length ? lineLevels[cpIndex] : bidi.paragraphLevel;
    final units = rune > 0xFFFF ? 2 : 1;
    for (var u = 0; u < units && cuIndex + u < out.length; u++) {
      out[cuIndex + u] = level;
    }
    cuIndex += units;
    cpIndex++;
  }
  return out;
}

/// Reorder [runs] into visual order according to UAX #9 rule L2.
List<T> reorderVisualRuns<T>(List<T> runs, int Function(T) levelOf) {
  if (runs.length <= 1) return List<T>.of(runs);
  final result = List<T>.of(runs);
  var maxLevel = 0;
  var minOdd = 1 << 30;
  for (final run in result) {
    final lvl = levelOf(run);
    if (lvl > maxLevel) maxLevel = lvl;
    if (lvl.isOdd && lvl < minOdd) minOdd = lvl;
  }
  if (minOdd > maxLevel) return result;
  for (var level = maxLevel; level >= minOdd; level--) {
    var i = 0;
    while (i < result.length) {
      if (levelOf(result[i]) < level) {
        i++;
        continue;
      }
      var j = i + 1;
      while (j < result.length && levelOf(result[j]) >= level) {
        j++;
      }
      // Reverse slice [i, j)
      var lo = i;
      var hi = j - 1;
      while (lo < hi) {
        final tmp = result[lo];
        result[lo] = result[hi];
        result[hi] = tmp;
        lo++;
        hi--;
      }
      i = j;
    }
  }
  return result;
}

class _InlineAtom {
  final int logicalStart;
  final int logicalEnd;
  final String text;
  final double advance;
  final ComputedStyle style;
  final FontMetrics metrics;
  final int bidiLevel;
  final bool isSoftHyphen;
  final bool isNewline;
  final bool isTab;
  final LeaderStyle? tabLeader;
  final bool isBreakAfter;
  final bool isHyphenBreak;
  final bool isAtomic;
  final LayoutBoxMetadata? metadata;
  final String? embedKey;

  const _InlineAtom({
    required this.logicalStart,
    required this.logicalEnd,
    required this.text,
    required this.advance,
    required this.style,
    required this.metrics,
    required this.bidiLevel,
    this.isSoftHyphen = false,
    this.isNewline = false,
    this.isTab = false,
    this.tabLeader,
    this.isBreakAfter = false,
    this.isHyphenBreak = false,
    this.isAtomic = false,
    this.metadata,
    this.embedKey,
  });
}

/// Multi-span inline formatting context supporting styled spans, UAX #9 bidi
/// reordering, `text-align` (`left`/`right`/`center`/`justify`), tab stops
/// with optional leaders, and zero-width soft hyphens (`\u00AD`).
List<LineBox> layoutInlineSpans({
  required List<StyledInlineSpan> spans,
  required BlockId ownerBlockId,
  required TextShaper shaper,
  required ComputedStyle blockStyle,
  required double maxInlineSize,
  double blockOffset = 0,
  Hyphenator? hyphenator,
  List<TabStop>? tabStops,
  String? textAlignOverride,
}) {
  final effectiveTabStops = tabStops ?? blockStyle.tabStops;
  final defaultTabStop =
      blockStyle.defaultTabStop > 0 ? blockStyle.defaultTabStop : 36.0;
  final blockMetrics = shaper.measureFontMetrics(blockStyle);

  // Build concatenated logical text for UAX #9 bidi level resolution.
  final fullTextBuf = StringBuffer();
  for (final span in spans) {
    fullTextBuf.write(span.isAtomic
        ? objectReplacementChar
        : span.isTab
            ? '\t'
            : span.text);
  }
  final fullText = fullTextBuf.toString();
  if (fullText.isEmpty) {
    final h = blockMetrics.ascent + blockMetrics.descent + blockMetrics.lineGap;
    return [
      LineBox(
        key: '${ownerBlockId.value}-line-0',
        inlineOffset: 0,
        blockOffset: blockOffset,
        inlineSize: 0,
        blockSize: h,
        x: 0,
        y: blockOffset,
        width: 0,
        height: h,
        writingMode: blockStyle.writingMode,
        direction: blockStyle.direction,
        computedStyle: blockStyle,
        children: const [],
        baseline: blockMetrics.ascent,
        ownerBlockId: ownerBlockId,
        offsetStart: 0,
      ),
    ];
  }

  final levels = computeEmbeddingLevels(
    fullText,
    baseDirection: blockStyle.direction,
  );

  // Tokenize spans into shaped atoms with soft-hyphen, tab, and newline markers.
  final atoms = <_InlineAtom>[];
  var logicalCursor = 0;
  for (final span in spans) {
    if (span.isAtomic) {
      // An atomic inline (inline-block / embed) is ONE token occupying ONE
      // logical offset unit (its OBJECT REPLACEMENT char), whatever its
      // display text — the TS IFC's one-token-per-inline-block rule. Its
      // advance is the explicit size, else its text shaped in its own
      // cascaded style. Breakable after (UAX #14 CB); glued to the
      // preceding text so e.g. a footnote call marker never starts a line.
      final absStart = logicalCursor;
      atoms.add(_InlineAtom(
        logicalStart: absStart,
        logicalEnd: absStart + objectReplacementChar.length,
        text: span.text,
        advance: span.atomicInlineSize ??
            (span.text.isEmpty
                ? 0.0
                : shaper
                    .shape(span.text, span.style, span.style.direction)
                    .unbreakableRunInlineSize),
        style: span.style,
        metrics: shaper.measureFontMetrics(span.style),
        bidiLevel: absStart < levels.length
            ? levels[absStart]
            : (blockStyle.direction == Direction.rtl ? 1 : 0),
        isBreakAfter: true,
        isAtomic: true,
        metadata: span.metadata,
        embedKey: span.embedKey,
      ));
      logicalCursor += objectReplacementChar.length;
      continue;
    }
    final spanText = span.isTab ? '\t' : span.text;
    final metrics = shaper.measureFontMetrics(span.style);
    if (spanText.isEmpty) continue;

    final shaped = shaper.shape(spanText, span.style, span.style.direction);
    final breakKinds = <int, String>{
      for (final p in shaped.breakOpportunities) p.clusterIndex: p.kind,
    };

    if (hyphenator != null &&
        span.style.hyphens == Hyphens.auto &&
        span.style.language.isNotEmpty) {
      for (final match in RegExp(r'[A-Za-z]+').allMatches(spanText)) {
        final word = match.group(0)!;
        for (final pt in hyphenator.hyphenate(word, span.style.language)) {
          final off = match.start + pt;
          if (off > match.start && off < match.end) {
            breakKinds[off] = 'hyphen';
          }
        }
      }
    }

    for (final cluster in shaped.clusters) {
      final slice = spanText.substring(cluster.start, cluster.end);
      final absStart = logicalCursor + cluster.start;
      final absEnd = logicalCursor + cluster.end;
      final bidiLevel = absStart < levels.length
          ? levels[absStart]
          : (blockStyle.direction == Direction.rtl ? 1 : 0);

      if (slice == '\u00AD') {
        atoms.add(_InlineAtom(
          logicalStart: absStart,
          logicalEnd: absEnd,
          text: slice,
          advance: 0.0,
          style: span.style,
          metrics: metrics,
          bidiLevel: bidiLevel,
          isSoftHyphen: true,
          isBreakAfter: true,
          isHyphenBreak: true,
        ));
        continue;
      }
      if (slice == '\n') {
        atoms.add(_InlineAtom(
          logicalStart: absStart,
          logicalEnd: absEnd,
          text: slice,
          advance: 0.0,
          style: span.style,
          metrics: metrics,
          bidiLevel: bidiLevel,
          isNewline: true,
        ));
        continue;
      }
      if (slice == '\t' || span.isTab) {
        atoms.add(_InlineAtom(
          logicalStart: absStart,
          logicalEnd: absEnd,
          text: '\t',
          advance: 0.0,
          style: span.style,
          metrics: metrics,
          bidiLevel: bidiLevel,
          isTab: true,
          tabLeader: span.tabLeader,
        ));
        continue;
      }

      final nextBreak = breakKinds[cluster.end];
      final isSpace = slice.trim().isEmpty;
      atoms.add(_InlineAtom(
        logicalStart: absStart,
        logicalEnd: absEnd,
        text: slice,
        advance: cluster.inlineAdvance,
        style: span.style,
        metrics: metrics,
        bidiLevel: bidiLevel,
        isBreakAfter: isSpace || nextBreak == 'soft',
        isHyphenBreak: nextBreak == 'hyphen',
      ));
    }

    logicalCursor += spanText.length;
  }

  final hyphenAdvance = shaper
      .shape('-', blockStyle, blockStyle.direction)
      .unbreakableRunInlineSize;

  // Greedy line-breaking with soft-break, soft-hyphen, tab-stop, and newline support.
  final rawLines = <({
    List<_InlineAtom> atoms,
    bool hardEnded,
    bool endsWithHyphen,
  })>[];

  var lineStartIdx = 0;
  var lineWidth = 0.0;
  var lastBreakAfterIdx = -1;
  var lastBreakHyphen = false;

  double resolveTabAdvance(int atomIdx, double currentX) {
    final stop = _nextTabStop(effectiveTabStops, currentX, maxInlineSize);
    if (stop == null) {
      final nextMultiple =
          ((currentX / defaultTabStop).floor() + 1) * defaultTabStop;
      return math.max(0.0, nextMultiple - currentX);
    }
    final targetPos = stop.alignment == TabAlignment.contentEdge
        ? maxInlineSize
        : stop.position;
    if (stop.alignment == TabAlignment.left) {
      return math.max(0.0, targetPos - currentX);
    }
    // Measure following text up to next tab or newline.
    var trailing = 0.0;
    for (var k = atomIdx + 1; k < atoms.length; k++) {
      final next = atoms[k];
      if (next.isTab || next.isNewline) break;
      if (stop.alignment == TabAlignment.decimal && next.text == '.') break;
      trailing += next.advance;
    }
    if (stop.alignment == TabAlignment.center) {
      return math.max(0.0, targetPos - currentX - trailing / 2);
    }
    // right / contentEdge / decimal
    return math.max(0.0, targetPos - currentX - trailing);
  }

  final resolvedTabAdvances = <int, double>{};
  final resolvedTabLeaders = <int, LeaderStyle?>{};

  var i = 0;
  while (i < atoms.length) {
    final atom = atoms[i];
    if (atom.isNewline) {
      rawLines.add((
        atoms: atoms.sublist(lineStartIdx, i),
        hardEnded: true,
        endsWithHyphen: false,
      ));
      i++;
      lineStartIdx = i;
      lineWidth = 0.0;
      lastBreakAfterIdx = -1;
      lastBreakHyphen = false;
      continue;
    }

    double adv = atom.advance;
    if (atom.isTab) {
      final stop = _nextTabStop(effectiveTabStops, lineWidth, maxInlineSize);
      adv = resolveTabAdvance(i, lineWidth);
      resolvedTabAdvances[i] = adv;
      resolvedTabLeaders[i] = atom.tabLeader ?? stop?.leader;
    }

    if (lineWidth > 0 && lineWidth + adv > maxInlineSize) {
      if (lastBreakAfterIdx >= lineStartIdx) {
        final cut = lastBreakAfterIdx + 1;
        rawLines.add((
          atoms: atoms.sublist(lineStartIdx, cut),
          hardEnded: false,
          endsWithHyphen: lastBreakHyphen,
        ));
        lineStartIdx = cut;
        i = cut;
        lineWidth = 0.0;
        lastBreakAfterIdx = -1;
        lastBreakHyphen = false;
        continue;
      }
      // Emergency mid-word break.
      rawLines.add((
        atoms: atoms.sublist(lineStartIdx, i),
        hardEnded: false,
        endsWithHyphen: false,
      ));
      lineStartIdx = i;
      lineWidth = 0.0;
      lastBreakAfterIdx = -1;
      lastBreakHyphen = false;
      continue;
    }

    lineWidth += adv;
    if (atom.isBreakAfter || atom.isHyphenBreak) {
      lastBreakAfterIdx = i;
      lastBreakHyphen = atom.isHyphenBreak;
    }
    i++;
  }

  if (lineStartIdx <= atoms.length) {
    rawLines.add((
      atoms: atoms.sublist(lineStartIdx),
      hardEnded: true,
      endsWithHyphen: false,
    ));
  }

  final alignMode = _resolveTextAlign(blockStyle, textAlignOverride);
  final blockFontSize = blockStyle.fontSize;
  final parentFontSize = blockFontSize is num ? blockFontSize.toDouble() : 16.0;

  // Build final LineBoxes with bidi visual reordering and text-align.
  final lines = <LineBox>[];
  var currentY = blockOffset;
  var atomBaseIndex = 0;

  for (var lineIdx = 0; lineIdx < rawLines.length; lineIdx++) {
    final raw = rawLines[lineIdx];
    final lineAtoms = raw.atoms;
    final isLastLine = lineIdx == rawLines.length - 1 || raw.hardEnded;

    var maxAscent = blockMetrics.ascent;
    var maxDescent = blockMetrics.descent;
    var maxGap = blockMetrics.lineGap;
    for (final a in lineAtoms) {
      if (a.metrics.ascent > maxAscent) maxAscent = a.metrics.ascent;
      if (a.metrics.descent > maxDescent) maxDescent = a.metrics.descent;
      if (a.metrics.lineGap > maxGap) maxGap = a.metrics.lineGap;
    }
    final lineHeight = maxAscent + maxDescent + maxGap;

    // Group adjacent atoms with the same style & bidi level (tabs stay distinct).
    final logicalRuns = <_PendingRun>[];
    for (var k = 0; k < lineAtoms.length; k++) {
      final a = lineAtoms[k];
      final globalIdx = atomBaseIndex + k;
      final adv = a.isTab ? (resolvedTabAdvances[globalIdx] ?? 0.0) : a.advance;
      final leader = a.isTab ? resolvedTabLeaders[globalIdx] : null;
      final displayText = a.isSoftHyphen ? '' : a.text;

      // Tabs and atomic inlines are always their own run: an atomic run's
      // display text differs from its one-unit logical extent.
      if (logicalRuns.isNotEmpty &&
          !a.isTab &&
          !a.isAtomic &&
          !logicalRuns.last.isTab &&
          !logicalRuns.last.isAtomic &&
          logicalRuns.last.bidiLevel == a.bidiLevel &&
          identical(logicalRuns.last.style, a.style)) {
        logicalRuns.last.append(a, displayText, adv);
      } else {
        logicalRuns.add(_PendingRun(
          style: a.style,
          bidiLevel: a.bidiLevel,
          isTab: a.isTab,
          isAtomic: a.isAtomic,
          tabLeader: leader,
          logicalStart: a.logicalStart,
          metadata: a.metadata,
          embedKey: a.embedKey,
        )..append(a, displayText, adv));
      }
    }

    // Advance atomBaseIndex past lineAtoms (+1 if followed by a newline atom).
    atomBaseIndex += lineAtoms.length;
    if (atomBaseIndex < atoms.length && atoms[atomBaseIndex].isNewline) {
      atomBaseIndex++;
    }

    // UAX #9 L2 visual reordering.
    final visualRuns = reorderVisualRuns(logicalRuns, (r) => r.bidiLevel);

    var totalWidth = visualRuns.fold<double>(0.0, (s, r) => s + r.width);
    if (raw.endsWithHyphen) totalWidth += hyphenAdvance;

    // Compute alignment offset and per-space justification expansions.
    //
    // Justify (non-last lines only) widens INTERIOR inter-word spaces so the
    // last non-trailing glyph lands exactly on [maxInlineSize]: trailing
    // spaces (logical line end) are excluded from the content width, are not
    // stretched, and collapse to width 0 at the filled content edge. The gap
    // is split by [computeJustifyExpansions], whose per-space values sum
    // exactly to the gap (no float drift from a uniform `gap / N`). Interior
    // spaces receive expansions in logical order (leading spaces first).
    var startX = 0.0;
    var justified = false;
    final justifyExtra = <int, double>{};
    final trailingSpaceStarts = <int>{};

    if (alignMode == 'justify' && !isLastLine) {
      var trailingWidth = 0.0;
      var k = lineAtoms.length - 1;
      for (; k >= 0; k--) {
        final a = lineAtoms[k];
        if (a.isTab || a.isAtomic || a.text != ' ') break;
        trailingWidth += a.advance;
        trailingSpaceStarts.add(a.logicalStart);
      }
      final interiorSpaceStarts = <int>[
        for (var m = 0; m <= k; m++)
          if (!lineAtoms[m].isTab &&
              !lineAtoms[m].isAtomic &&
              lineAtoms[m].text == ' ')
            lineAtoms[m].logicalStart,
      ];
      final gap = maxInlineSize - (totalWidth - trailingWidth);
      if (interiorSpaceStarts.isNotEmpty && gap > 0) {
        final expansions =
            computeJustifyExpansions(gap, interiorSpaceStarts.length);
        for (var m = 0; m < interiorSpaceStarts.length; m++) {
          justifyExtra[interiorSpaceStarts[m]] = expansions[m];
        }
        justified = true;
      } else {
        trailingSpaceStarts.clear();
      }
    }

    if (!justified) {
      // Trailing spaces at the logical line end HANG (CSS Text 3 §4.1.3):
      // they are excluded from the content width that start/center/end
      // alignment distributes, so a centered or end-aligned soft-wrapped
      // line is placed by its last visible glyph, not its trailing space.
      var hangingWidth = 0.0;
      for (var k = lineAtoms.length - 1; k >= 0; k--) {
        final a = lineAtoms[k];
        if (a.isTab || a.isAtomic || a.text != ' ') break;
        hangingWidth += a.advance;
      }
      final contentWidth = totalWidth - hangingWidth;
      final logicalOffset = computeAlignmentOffset(
        maxInlineSize,
        contentWidth,
        _logicalTextAlign(alignMode, blockStyle.direction),
        blockStyle.direction,
      );
      // RTL: the logical start is the physical right edge, and the hanging
      // spaces sit visually LEFT of the content. Place the content's right
      // edge at `maxInlineSize - logicalOffset`; the hanging spaces may
      // overflow to the left of the line box.
      startX = blockStyle.direction == Direction.rtl
          ? math.max(0.0, maxInlineSize - contentWidth) -
              logicalOffset -
              hangingWidth
          : logicalOffset;
    }

    var cursorX = startX;
    final runBoxes = <TextRunBox>[];
    for (var rIdx = 0; rIdx < visualRuns.length; rIdx++) {
      final r = visualRuns[rIdx];
      var runWidth = r.width;
      final clusters = <Cluster>[];
      var localOff = 0;
      for (final piece in r.pieces) {
        var pieceAdv = piece.advance;
        if (justified && !r.isAtomic && piece.text == ' ') {
          final extra = justifyExtra[piece.logicalStart];
          if (extra != null) {
            pieceAdv += extra;
            runWidth += extra;
          } else if (trailingSpaceStarts.contains(piece.logicalStart)) {
            // Trailing space hangs at the filled edge with zero width.
            runWidth -= pieceAdv;
            pieceAdv = 0.0;
          }
        }
        final pieceLen = piece.logicalEnd - piece.logicalStart;
        clusters.add(Cluster(
          start: localOff,
          end: localOff + pieceLen,
          inlineAdvance: pieceAdv,
          glyphs: const [],
          isLigature: false,
        ));
        localOff += pieceLen;
      }

      // `vertical-align: super`/`sub` shift relative to the PARENT's
      // font-size (TS `applyVerticalAlign`).
      final shift = _verticalAlignShift(r.style, parentFontSize);
      runBoxes.add(TextRunBox(
        key: '${ownerBlockId.value}-line-$lineIdx-run-$rIdx',
        // Run geometry is LINE-RELATIVE: the alignment offset lives on the
        // LineBox (`x: startX`) only. Painters/hit-test accumulate
        // `line.x + run.x`, so baking startX into the run as well shifted
        // centered/end/RTL lines twice.
        inlineOffset: cursorX - startX,
        blockOffset: shift,
        inlineSize: runWidth,
        blockSize: lineHeight,
        x: cursorX - startX,
        y: shift,
        width: runWidth,
        height: lineHeight,
        writingMode: r.style.writingMode,
        direction: r.bidiLevel.isOdd ? Direction.rtl : Direction.ltr,
        computedStyle: r.style,
        text: r.text,
        offsetLength: r.logicalEnd - r.logicalStart,
        logicalOffsetStart: r.logicalStart,
        clusters: clusters,
        bidiLevel: r.bidiLevel,
        tabLeader: r.tabLeader,
        metadata: r.metadata,
        embedKey: r.embedKey,
      ));
      cursorX += runWidth;
    }

    final finalLineWidth = justified ? maxInlineSize : totalWidth;

    final lineOffsetStart =
        lineAtoms.isNotEmpty ? lineAtoms.first.logicalStart : 0;

    lines.add(LineBox(
      key: '${ownerBlockId.value}-line-$lineIdx',
      inlineOffset: startX,
      blockOffset: currentY,
      inlineSize: finalLineWidth,
      blockSize: lineHeight,
      x: startX,
      y: currentY,
      width: finalLineWidth,
      height: lineHeight,
      writingMode: blockStyle.writingMode,
      direction: blockStyle.direction,
      computedStyle: blockStyle,
      children: runBoxes,
      baseline: maxAscent,
      ownerBlockId: ownerBlockId,
      offsetStart: lineOffsetStart,
      endsWithHyphen: raw.endsWithHyphen,
    ));

    currentY += lineHeight;
  }

  return lines;
}

class _PendingPiece {
  final int logicalStart;
  final int logicalEnd;
  final String text;
  final double advance;

  const _PendingPiece(
      this.logicalStart, this.logicalEnd, this.text, this.advance);
}

class _PendingRun {
  final ComputedStyle style;
  final int bidiLevel;
  final bool isTab;
  final bool isAtomic;
  final LeaderStyle? tabLeader;
  final int logicalStart;
  final LayoutBoxMetadata? metadata;
  final String? embedKey;
  int logicalEnd;
  double width = 0.0;
  final StringBuffer _buf = StringBuffer();
  final List<_PendingPiece> pieces = [];

  _PendingRun({
    required this.style,
    required this.bidiLevel,
    required this.isTab,
    this.isAtomic = false,
    required this.tabLeader,
    required this.logicalStart,
    this.metadata,
    this.embedKey,
  }) : logicalEnd = logicalStart;

  String get text => _buf.toString();

  void append(_InlineAtom atom, String displayText, double adv) {
    _buf.write(displayText);
    width += adv;
    logicalEnd = atom.logicalEnd;
    pieces.add(
        _PendingPiece(atom.logicalStart, atom.logicalEnd, displayText, adv));
  }
}

TabStop? _nextTabStop(
  List<TabStop> stops,
  double currentX,
  double maxInlineSize,
) {
  TabStop? best;
  double bestPos = double.infinity;
  for (final stop in stops) {
    final pos = stop.alignment == TabAlignment.contentEdge
        ? maxInlineSize
        : stop.position;
    if (pos > currentX + 1e-6 && pos < bestPos) {
      best = stop;
      bestPos = pos;
    }
  }
  return best;
}

/// Maps the IFC's physical align mode (`left`/`right`/`center`/`justify`) to
/// the logical [TextAlign] consumed by [computeAlignmentOffset].
TextAlign _logicalTextAlign(String alignMode, Direction direction) {
  switch (alignMode) {
    case 'center':
      return TextAlign.center;
    case 'justify':
      return TextAlign.justify;
    case 'right':
      return direction == Direction.rtl ? TextAlign.start : TextAlign.end;
    default:
      return direction == Direction.rtl ? TextAlign.end : TextAlign.start;
  }
}

String _resolveTextAlign(ComputedStyle style, String? override) {
  final raw = override ?? style.textAlign.value;
  if (raw == 'left' || raw == 'right' || raw == 'center' || raw == 'justify') {
    return raw;
  }
  if (raw == 'end') {
    return style.direction == Direction.rtl ? 'left' : 'right';
  }
  return style.direction == Direction.rtl ? 'right' : 'left';
}
