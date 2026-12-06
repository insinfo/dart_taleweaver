library;

import 'dart:math' as math;
import '../../cascade/character_attrs.dart';

import '../../layout/hyphenator.dart';
import '../../layout/text_shaper.dart';
import '../../layout/text_tokenize.dart';
import '../../layout/text_transform.dart';
import '../../layout/uax14/break_opportunities.dart';
import '../../layout/uax9/bidi.dart';
import '../../layout/uax9/bidi_class.dart';
import '../../render/layout_metadata.dart';
import '../../state/block_id.dart';
import '../../styles/computed_style.dart';
import '../../styles/style.dart';
import '../../styles/tab_stops.dart';
import '../../styles/writing_mode.dart';
import 'float_context.dart';
import 'ifc_align.dart';
import 'layout_box.dart';
import '../../styles/line_height_rule.dart';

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
    for (final match
        in RegExp(r'[\p{L}\p{M}]+', unicode: true).allMatches(text)) {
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
      lineIndex,
      isBlockBoundaryLine: true));
  return lines;
}

double _widthForRange(List<Cluster> clusters, int start, int end) {
  var width = 0.0;
  for (var i = start; i < end; i++) width += clusters[i].inlineAdvance;
  return width;
}

LineBox _line(String text, BlockId owner, int start, int end, double width,
    double blockOffset, ComputedStyle style, FontMetrics metrics, int lineIndex,
    {bool endsWithHyphen = false, bool isBlockBoundaryLine = false}) {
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
      endsWithHyphen: endsWithHyphen,
      isBlockBoundaryLine: isBlockBoundaryLine);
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

  /// A hard line break (the `hard-break` embed, HTML `<br>`): a FORCED line
  /// break occupying ONE logical offset unit, owned by the line it ends —
  /// never an atomic token (TS `HARD_BREAK_EMBED_TYPE` handling).
  final bool isHardBreak;

  /// The inline-block's own block formatting context result, for an
  /// [isAtomic] span whose element has block-level children (TS lays every
  /// inline-block out with `layoutBlock`). Emitted as a line-relative
  /// [BlockBox] next to the atom's run so its nested lines are painted and
  /// collected; the run itself then carries no display text.
  final BlockBox? nestedBlock;

  /// Block-axis extent of an [isAtomic] span (TS `inlineBlock.blockSize`);
  /// the line grows to contain it. `null` keeps the font-metrics height.
  final double? atomicBlockSize;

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
    this.isHardBreak = false,
    this.nestedBlock,
    this.atomicBlockSize,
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

/// Whether every character of [text] is reset by UAX #9 L1 at a line end
/// (bidi class WS or an isolate format character).
bool _isL1Whitespace(String text) {
  if (text.isEmpty) return false;
  for (final rune in text.runes) {
    switch (bidiClass(rune)) {
      case BidiClass.ws ||
            BidiClass.lri ||
            BidiClass.rli ||
            BidiClass.fsi ||
            BidiClass.pdi ||
            BidiClass.s:
        continue;
      default:
        return false;
    }
  }
  return true;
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

/// One shaped piece of the paragraph's inline content (a grapheme cluster of
/// a text token, a whole space token, a forced break, a tab or an atomic
/// inline). Atoms are contiguous in LOGICAL (source) order and partition the
/// paragraph's state offsets: `atoms[i].logicalEnd == atoms[i + 1].logicalStart`.
class _InlineAtom {
  final int logicalStart;

  /// Exclusive end of the source span this atom OWNS. Larger than the display
  /// extent when the atom absorbed collapsed-away whitespace (TS token
  /// `sourceLength` look-ahead rule).
  int logicalEnd;

  /// DISPLAY text (painted, measured). May differ from the source under
  /// `text-transform` or whitespace collapsing.
  final String text;
  double advance;
  final ComputedStyle style;
  final FontMetrics metrics;
  final int bidiLevel;
  final bool isSoftHyphen;

  /// A forced line break (`\n` LINE_BREAK under a preserving / `pre-line`
  /// white-space, or a hard-break embed): zero advance, owned by the line it
  /// terminates.
  final bool isNewline;
  final bool isTab;
  final LeaderStyle? tabLeader;

  /// A rendered whitespace token (TS `token.isSpace`).
  final bool isSpace;
  final bool isAtomic;

  /// A leading / orphan space collapsed to zero width (collapsing
  /// white-space): it keeps its offsets but is its own zero-width leaf (TS
  /// emits one box per wrap unit), so a click at its x lands on the glyph
  /// after it.
  bool collapsedOrphan = false;

  /// Interior soft (UAX #14) break opportunity AFTER this atom, inside its
  /// token (TS `softBreaks`).
  bool breakAfter = false;

  /// Interior hyphenation opportunity AFTER this atom (TS `hyphenBreaks`).
  bool hyphenAfter = false;
  final LayoutBoxMetadata? metadata;
  final String? embedKey;
  final BlockBox? nestedBlock;
  final double? atomicBlockSize;

  /// Per-SOURCE-code-unit display lengths for an atom of a text-transform
  /// grow/shrink token (TS `sourceDisplayLengths`); `null` when 1:1.
  final List<int>? sourceDisplayLengths;

  _InlineAtom({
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
    this.isSpace = false,
    this.isAtomic = false,
    this.metadata,
    this.embedKey,
    this.nestedBlock,
    this.atomicBlockSize,
    this.sourceDisplayLengths,
  });
}

enum _TokKind { word, space, lineBreak, tab, atomic }

/// A TS IFC token over a contiguous atom range `[start, end)`.
class _Tok {
  final int start;
  final int end;
  final int spanIndex;
  final _TokKind kind;
  final WhiteSpace whiteSpace;

  /// Whether the wrap loop may break BEFORE this token (TS
  /// `breakableBefore`, default true).
  final bool breakableBefore;

  /// A text-transform grow/shrink token: interior soft / hyphen / emergency
  /// splits are disabled (TS clears them; display ≠ source offsets).
  final bool grown;

  const _Tok(this.start, this.end, this.spanIndex, this.kind, this.whiteSpace,
      {this.breakableBefore = true, this.grown = false});
}

/// A TS wrap unit over the contiguous atom range `[start, end)`: a head token
/// (word / atomic / tab) optionally followed by slurped trailing spaces of the
/// same source, a standalone space run, or a forced break. [wordEnd] is the
/// end of the head token (interior splits only happen inside it).
class _Unit {
  final int start;
  final int end;
  final int wordEnd;
  final _Tok head;
  final bool isSpaceUnit;
  final bool breakableBefore;

  const _Unit(this.start, this.end, this.wordEnd, this.head,
      {required this.isSpaceUnit, required this.breakableBefore});

  bool get isLineBreak => head.kind == _TokKind.lineBreak;
  bool get isTab => head.kind == _TokKind.tab;
}

/// A laid-out line as an atom range `[start, end)`.
class _RawLine {
  final int start;
  final int end;
  final bool hardEnded;
  final ComputedStyle? hyphenStyle;

  /// IFC-frame block offset of the line's top (lines pushed below a float
  /// leave a gap — TS `lineBlockOffset`).
  final double y;

  /// Logical inline-start cursor and available inline size of the line (TS
  /// `effectiveLineDims`).
  final double bandStart;
  final double bandSize;
  const _RawLine(this.start, this.end,
      {required this.hardEnded,
      this.hyphenStyle,
      required this.y,
      required this.bandStart,
      required this.bandSize});
  bool get endsWithHyphen => hyphenStyle != null;
}

final RegExp _wsChar = RegExp(r'\s');
final RegExp _allWs = RegExp(r'^\s+$');
bool _isWs(String ch) => _wsChar.hasMatch(ch);

/// TS `preservesWhitespace`: only `pre`/`pre-wrap`/`break-spaces` render
/// leading / orphan spaces; `normal`/`nowrap`/`pre-line` collapse them.
bool _preservesWhitespace(WhiteSpace ws) =>
    ws == WhiteSpace.pre ||
    ws == WhiteSpace.preWrap ||
    ws == WhiteSpace.breakSpaces;

/// CSS Text 3 §3: `nowrap`/`pre` disallow soft-wrap opportunities.
bool _wsWraps(WhiteSpace? ws) =>
    ws != WhiteSpace.nowrap && ws != WhiteSpace.pre;

/// Multi-span inline formatting context — port of the TS IFC
/// (`print/src/layout/ifc.ts` `collectInlineTokens` + `layoutInlineContent`)
/// over Dart's cluster atoms:
///
/// - **white-space** (`text-tokenize.ts`): `normal`/`nowrap`/`pre-line`
///   collapse inter-word whitespace to one rendered space whose atom OWNS the
///   collapsed-away source (so caret offsets stay state-aligned); leading /
///   orphan spaces collapse to zero width but keep their offsets. `pre`/
///   `pre-wrap`/`break-spaces` render every space. `nowrap`/`pre` never soft
///   wrap. `\n` is a forced break only under `pre`/`pre-wrap`/`pre-line`/
///   `break-spaces`.
/// - **text-transform** (`text-transform.ts`): each word token renders its
///   case-mapped display text; atoms keep their SOURCE span, so a grow
///   mapping (`ß`→`SS`) widens the cluster without changing offsets, and the
///   run carries [TextRunBox.sourceDisplayLengths].
/// - **forced breaks**: a hard-break span ([StyledInlineSpan.isHardBreak]) or
///   a preserved `\n` ends the line and is OWNED by it (one offset unit).
/// - **wrap units + trailing-space hang/clamp** (TS #338/#340): a space unit
///   never triggers its own wrap; a hung space's geometry is clamped to the
///   content edge so the caret / selection never run past it.
/// - UAX #14 break opportunities over the whole paragraph source (gated by
///   white-space), UAX #9 bidi reordering, `text-align` (incl. justify), tab
///   stops with leaders, soft hyphens / auto-hyphenation and
///   `overflow-wrap: break-word` emergency breaks.
///
/// Every returned line carries [LineBox.isBlockBoundaryLine] (only the last
/// is `true`).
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
  LineExclusions? exclusions,
}) {
  final effectiveTabStops = tabStops ?? blockStyle.tabStops;
  final rtl = blockStyle.direction == Direction.rtl;

  // TS `effectiveLineDims`: the line's logical inline-start cursor and
  // available inline size at IFC-frame block offset [y], narrowed by the
  // float exclusions active there (the full content box without floats).
  ({double start, double size}) bandAt(double y) {
    final insets = exclusions?.insetsAt(y) ?? FloatInsets.none;
    if (insets.isEmpty) return (start: 0.0, size: maxInlineSize);
    return (
      start: insets.inlineStartSize,
      size: maxInlineSize - insets.inlineStartSize - insets.inlineEndSize,
    );
  }

  // The PHYSICAL left edge of a band (LTR: the logical start; RTL: mirrored
  // inside the content box — TS `logicalToPhysical`).
  double bandX(({double start, double size}) band) =>
      rtl ? maxInlineSize - band.start - band.size : band.start;
  final defaultTabStop =
      blockStyle.defaultTabStop > 0 ? blockStyle.defaultTabStop : 36.0;
  final blockMetrics = shaper.measureFontMetrics(blockStyle);
  final paragraphLevel = blockStyle.direction == Direction.rtl ? 1 : 0;
  final canWrap = _wsWraps(blockStyle.whiteSpace);

  // ── 1. Assemble the paragraph SOURCE (TS `IfcSourceAssembly`). ──────────
  // `bidiText` feeds UAX #9 (a tab span stays `\t`, class S); `lbText`
  // feeds UAX #14 (every atomic / tab / hard-break span is one OBJECT
  // REPLACEMENT char, class CB). Both have the same length.
  final bidiBuf = StringBuffer();
  final lbBuf = StringBuffer();
  final spanBases = <int>[];
  final wsOf = <WhiteSpace>[];
  for (final span in spans) {
    spanBases.add(bidiBuf.length);
    final String bidiPart;
    final String lbPart;
    if (span.isAtomic || span.isHardBreak) {
      bidiPart = objectReplacementChar;
      lbPart = objectReplacementChar;
    } else if (span.isTab) {
      bidiPart = '\t';
      lbPart = objectReplacementChar;
    } else {
      bidiPart = span.text;
      lbPart = span.text;
    }
    bidiBuf.write(bidiPart);
    lbBuf.write(lbPart);
    for (var k = 0; k < bidiPart.length; k++) {
      wsOf.add(span.style.whiteSpace);
    }
  }
  final fullText = bidiBuf.toString();
  final lbText = lbBuf.toString();
  if (fullText.isEmpty) {
    // TS: the render strut sentinel (a lone empty text span) carries the
    // ¶'s character props, so an empty paragraph's line takes its font.
    final sentinel = spans.length == 1 &&
            !spans.first.isAtomic &&
            !spans.first.isTab &&
            !spans.first.isHardBreak
        ? spans.first
        : null;
    final strutMetrics = sentinel == null
        ? blockMetrics
        : shaper.measureFontMetrics(sentinel.style);
    final h = applyLineHeightRule(blockStyle.lineHeight,
        strutMetrics.ascent + strutMetrics.descent + strutMetrics.lineGap);
    // TS strut line: it spans the line's available inline size (the band
    // beside any float).
    final band = bandAt(0);
    final x = bandX(band);
    return [
      LineBox(
        key: '${ownerBlockId.value}-line-0',
        inlineOffset: x,
        blockOffset: blockOffset,
        inlineSize: band.size,
        blockSize: h,
        x: x,
        y: blockOffset,
        width: band.size,
        height: h,
        writingMode: blockStyle.writingMode,
        direction: blockStyle.direction,
        computedStyle: blockStyle,
        children: const [],
        baseline: strutMetrics.ascent,
        ownerBlockId: ownerBlockId,
        offsetStart: 0,
        isBlockBoundaryLine: true,
      ),
    ];
  }

  final levels = computeEmbeddingLevels(
    fullText,
    baseDirection: blockStyle.direction,
  );
  int levelAt(int offset) =>
      offset < levels.length ? levels[offset] : paragraphLevel;

  // ── 2. UAX #14 opportunities, white-space gated (TS annotateLineBreaks). ─
  final softAt = <int>{};
  final mandatoryAt = <int>{};
  for (final p in lineBreakOpportunities(lbText, cjBreakable: true)) {
    (p.mandatory ? mandatoryAt : softAt).add(p.index);
  }
  WhiteSpace? wsAt(int offset) =>
      offset >= 0 && offset < wsOf.length ? wsOf[offset] : null;
  bool softActiveAt(int k) {
    if (!softAt.contains(k)) return false;
    // The glyph-less soft break after U+00AD is always suppressed (it is
    // realized as a hyphen break instead).
    if (k > 0 && lbText.codeUnitAt(k - 1) == 0x00AD) return false;
    final before = wsAt(k - 1);
    final after = wsAt(k);
    if (before != null && after != null && before == after) {
      return _wsWraps(before);
    }
    return _wsWraps(before) || _wsWraps(after);
  }

  bool breakableAt(int k) => mandatoryAt.contains(k) || softActiveAt(k);

  // ── 3. Tokens → atoms (TS collectInlineTokens). ─────────────────────────
  final atoms = <_InlineAtom>[];
  final tokens = <_Tok>[];

  /// Atomic glue (Dart rule, kept from the atomic-inline port): an atomic
  /// inline never starts a line when it directly follows word content, so
  /// e.g. a footnote call marker stays with the word it annotates.
  bool gluedToPrevious() {
    if (atoms.isEmpty) return false;
    final prev = atoms.last;
    return !(prev.isSpace || prev.isNewline || prev.isTab || prev.isAtomic);
  }

  for (var si = 0; si < spans.length; si++) {
    final span = spans[si];
    final base = spanBases[si];
    final metrics = shaper.measureFontMetrics(span.style);
    if (span.isHardBreak) {
      // TS: a hard-break embed is a FORCED line break, structurally the `\n`
      // LINE_BREAK token — width 0, ONE offset unit, no atomic payload.
      final start = atoms.length;
      atoms.add(_InlineAtom(
        logicalStart: base,
        logicalEnd: base + 1,
        text: '',
        advance: 0,
        style: span.style,
        metrics: metrics,
        bidiLevel: paragraphLevel,
        isNewline: true,
      ));
      tokens.add(_Tok(
          start, atoms.length, si, _TokKind.lineBreak, span.style.whiteSpace));
      continue;
    }
    if (span.isAtomic) {
      // An atomic inline (inline-block / embed) is ONE token occupying ONE
      // logical offset unit (its OBJECT REPLACEMENT char), whatever its
      // display text — the TS one-token-per-inline-block rule.
      final glued = gluedToPrevious();
      final start = atoms.length;
      atoms.add(_InlineAtom(
        logicalStart: base,
        logicalEnd: base + objectReplacementChar.length,
        text: span.text,
        advance: span.atomicInlineSize ??
            (span.text.isEmpty
                ? 0.0
                : shaper
                    .shape(span.text, span.style, span.style.direction)
                    .unbreakableRunInlineSize),
        style: span.style,
        metrics: metrics,
        bidiLevel: levelAt(base),
        isAtomic: true,
        metadata: span.metadata,
        embedKey: span.embedKey,
        nestedBlock: span.nestedBlock,
        atomicBlockSize: span.atomicBlockSize,
      ));
      tokens.add(_Tok(
          start, atoms.length, si, _TokKind.atomic, span.style.whiteSpace,
          breakableBefore: !glued));
      continue;
    }
    if (span.isTab) {
      final start = atoms.length;
      atoms.add(_InlineAtom(
        logicalStart: base,
        logicalEnd: base + 1,
        text: '\t',
        advance: 0,
        style: span.style,
        metrics: metrics,
        bidiLevel: levelAt(base),
        isTab: true,
        tabLeader: span.tabLeader,
      ));
      tokens.add(
          _Tok(start, atoms.length, si, _TokKind.tab, span.style.whiteSpace));
      continue;
    }
    if (span.text.isEmpty) continue;
    if (isHiddenTextStyle(span.style)) {
      // DART (Word hidden text, `display: none` run): the run keeps its
      // offsets (one zero-width, glyph-less atom) but takes no space and
      // never grows the line.
      final start = atoms.length;
      atoms.add(_InlineAtom(
        logicalStart: base,
        logicalEnd: base + span.text.length,
        text: '',
        advance: 0,
        style: span.style,
        metrics: blockMetrics,
        bidiLevel: levelAt(base),
        sourceDisplayLengths: List<int>.filled(span.text.length, 0),
      ));
      tokens.add(_Tok(
          start, atoms.length, si, _TokKind.word, span.style.whiteSpace,
          breakableBefore: breakableAt(base)));
      continue;
    }
    _tokenizeTextSpan(
      span: span,
      spanIndex: si,
      base: base,
      shaper: shaper,
      metrics: metrics,
      hyphenator: hyphenator,
      atoms: atoms,
      tokens: tokens,
      levelAt: levelAt,
      paragraphLevel: paragraphLevel,
      softActiveAt: softActiveAt,
      mandatoryAt: mandatoryAt,
      breakableAt: breakableAt,
    );
  }

  // ── 4. Wrap units (TS grouper). ──────────────────────────────────────────
  final units = <_Unit>[];
  final inSpaceUnit = List<bool>.filled(atoms.length, false);
  for (var ti = 0; ti < tokens.length;) {
    final tok = tokens[ti];
    final isBreakSpaces = tok.whiteSpace == WhiteSpace.breakSpaces;
    if (tok.kind == _TokKind.lineBreak) {
      units.add(_Unit(tok.start, tok.end, tok.end, tok,
          isSpaceUnit: false, breakableBefore: true));
      ti++;
      continue;
    }
    if (tok.kind == _TokKind.space) {
      // Leading / orphan space (no preceding word of the same source slurped
      // it).
      if (_preservesWhitespace(tok.whiteSpace)) {
        var tj = ti + 1;
        if (!isBreakSpaces) {
          while (tj < tokens.length &&
              tokens[tj].kind == _TokKind.space &&
              tokens[tj].spanIndex == tok.spanIndex) {
            tj++;
          }
        }
        final end = tokens[tj - 1].end;
        units.add(_Unit(tok.start, end, end, tok,
            isSpaceUnit: true, breakableBefore: true));
        for (var a = tok.start; a < end; a++) {
          inSpaceUnit[a] = true;
        }
        ti = tj;
        continue;
      }
      // Collapsing white-space: an orphan space that directly follows
      // non-space content of ANOTHER source (an atomic inline such as a
      // page-number field, or a word of a sibling span) is the one
      // collapsible space CSS keeps — it renders and hangs like a slurped
      // trailing space. (Deliberate deviation from TS, which zero-widths every
      // orphan and renders `Page <field> end` as `Page 12end`.)
      final prevTok = ti == 0 ? null : tokens[ti - 1];
      if (prevTok != null &&
          (prevTok.kind == _TokKind.word || prevTok.kind == _TokKind.atomic)) {
        units.add(_Unit(tok.start, tok.end, tok.end, tok,
            isSpaceUnit: true, breakableBefore: false));
        for (var a = tok.start; a < tok.end; a++) {
          inSpaceUnit[a] = true;
        }
        ti++;
        continue;
      }
      // Otherwise (paragraph start, after a forced break or another space)
      // the orphan collapses VISUALLY (zero width) but still owns its source
      // offsets.
      for (var a = tok.start; a < tok.end; a++) {
        atoms[a]
          ..advance = 0
          ..collapsedOrphan = true;
        inSpaceUnit[a] = true;
      }
      units.add(_Unit(tok.start, tok.end, tok.end, tok,
          isSpaceUnit: true, breakableBefore: true));
      ti++;
      continue;
    }
    // Word / atomic / tab head: slurp the trailing spaces of the same source
    // (not under break-spaces, where every space is its own unit; tabs and
    // atomics never slurp).
    var tj = ti + 1;
    if (!isBreakSpaces && tok.kind == _TokKind.word) {
      while (tj < tokens.length &&
          tokens[tj].kind == _TokKind.space &&
          tokens[tj].spanIndex == tok.spanIndex) {
        tj++;
      }
    }
    units.add(_Unit(tok.start, tokens[tj - 1].end, tok.end, tok,
        isSpaceUnit: false, breakableBefore: tok.breakableBefore));
    ti = tj;
  }

  // ── 5. Greedy wrap over units (TS layoutInlineContent wrap loop). ───────
  // The current line's block offset and band (TS `lineBlockOffset` /
  // `effectiveLineDims`): a line beside a float is narrowed.
  var lineY = 0.0;
  var band = bandAt(0);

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
    // Measure following text up to next tab or forced break.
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

  final rawLines = <_RawLine>[];
  var lineStart = 0;
  var lineEnd = 0;
  var hasUnits = false;
  var currentWidth = 0.0;
  var lastWasForcedBreak = false;

  void flush({bool hard = false, ComputedStyle? hyphenStyle}) {
    rawLines.add(_RawLine(lineStart, lineEnd,
        hardEnded: hard,
        hyphenStyle: hyphenStyle,
        y: lineY,
        bandStart: band.start,
        bandSize: band.size));
    // Advance to the next line's top and re-query its band.
    lineY += _lineHeightOf(
        atoms, lineStart, lineEnd, blockMetrics, blockStyle.lineHeight);
    if (exclusions != null) band = bandAt(lineY);
    lineStart = lineEnd;
    hasUnits = false;
    currentWidth = 0;
  }

  double widthOf(int start, int end) {
    var w = 0.0;
    for (var k = start; k < end; k++) {
      w += atoms[k].isTab ? (resolvedTabAdvances[k] ?? 0) : atoms[k].advance;
    }
    return w;
  }

  void push(_Unit u) {
    lineEnd = u.end;
    hasUnits = true;
    currentWidth += widthOf(u.start, u.end);
    lastWasForcedBreak = false;
  }

  /// Last split point `k` (break AFTER atom k, strictly inside the head
  /// token) accepted by [accept] whose prefix (+ [extra]) fits [available].
  int bestSplit(_Unit u, double available, bool Function(_InlineAtom) accept,
      {double extra = 0, bool positive = false}) {
    var best = -1;
    var w = 0.0;
    for (var k = u.start; k < u.wordEnd - 1; k++) {
      w += atoms[k].advance;
      if (!accept(atoms[k])) continue;
      if (positive && w <= 0) continue;
      if (w + extra <= available) best = k;
    }
    return best;
  }

  bool splittable(_Unit u) => u.head.kind == _TokKind.word && !u.head.grown;

  int trySoft(_Unit u, double available) {
    if (!splittable(u) || available <= 0) return -1;
    return bestSplit(u, available, (a) => a.breakAfter, positive: true);
  }

  int tryHyphen(_Unit u, double available) {
    if (!splittable(u)) return -1;
    final style = atoms[u.start].style;
    final hyphenW =
        shaper.shape('-', style, style.direction).unbreakableRunInlineSize;
    return bestSplit(u, available, (a) => a.hyphenAfter, extra: hyphenW);
  }

  /// `overflow-wrap: break-word`/`anywhere` last-resort break at a cluster
  /// boundary (TS `tryEmergencyBreak`); places at least one cluster.
  int tryEmergency(_Unit u, double available) {
    if (!splittable(u)) return -1;
    if (atoms[u.start].style.overflowWrap == OverflowWrap.normal) return -1;
    if (u.wordEnd - u.start < 2) return -1;
    final best = bestSplit(u, available, (_) => true, positive: true);
    return best >= 0 ? best : u.start;
  }

  final queue = List<_Unit>.of(units);
  var uqi = 0;

  /// Splits [u] after atom [k]: pushes the prefix, flushes, and queues the
  /// suffix (breakable before — the split point is an opportunity).
  void splitAt(_Unit u, int k, {ComputedStyle? hyphenStyle}) {
    push(_Unit(u.start, k + 1, k + 1, u.head,
        isSpaceUnit: false, breakableBefore: u.breakableBefore));
    flush(hyphenStyle: hyphenStyle);
    queue.insert(
        uqi,
        _Unit(k + 1, u.end, u.wordEnd, u.head,
            isSpaceUnit: false, breakableBefore: true));
  }

  while (uqi < queue.length) {
    final unit = queue[uqi++];
    if (unit.isLineBreak) {
      lineEnd = unit.end;
      flush(hard: true);
      lastWasForcedBreak = true;
      continue;
    }
    if (unit.isTab) {
      final idx = unit.start;
      final stop = _nextTabStop(effectiveTabStops, currentWidth, maxInlineSize);
      final raw = resolveTabAdvance(idx, currentWidth);
      // TS: `min` guards a stop beyond the line edge, `max(0, …)` a full
      // line — a tab never overflows the line.
      resolvedTabAdvances[idx] =
          math.max(0.0, math.min(raw, band.size - currentWidth));
      resolvedTabLeaders[idx] = atoms[idx].tabLeader ?? stop?.leader;
    }
    final w = widthOf(unit.start, unit.end);

    // Trailing-space HANG: a space unit never triggers its own soft wrap.
    if (canWrap &&
        !unit.isSpaceUnit &&
        hasUnits &&
        currentWidth + w > band.size) {
      final available = band.size - currentWidth;
      final soft = trySoft(unit, available);
      if (soft >= 0) {
        splitAt(unit, soft);
        continue;
      }
      final hyph = tryHyphen(unit, available);
      if (hyph >= 0) {
        splitAt(unit, hyph, hyphenStyle: atoms[unit.start].style);
        continue;
      }
      if (unit.breakableBefore) {
        flush();
      } else {
        final emergency = tryEmergency(unit, available);
        if (emergency >= 0) {
          splitAt(unit, emergency);
          continue;
        }
      }
    }

    // Even an empty line can't fit the unit while floats squeeze it: move
    // the line below the next float bottom and retry (CSS 9.5 below-min-
    // content line push, TS ifc.ts), until it fits or no float narrows it.
    if (canWrap &&
        !hasUnits &&
        exclusions != null &&
        currentWidth + w > band.size &&
        band.size < maxInlineSize) {
      while (true) {
        final next = exclusions.nextFloatBottomBelow(lineY);
        if (next <= lineY) break;
        lineY = next;
        band = bandAt(lineY);
        if (band.size >= w) break;
        if (band.size >= maxInlineSize) break;
      }
    }

    // Alone on the line and still too wide: interior split, else
    // emergency break (break-word), else overflow.
    if (canWrap && !hasUnits && currentWidth + w > band.size) {
      final available = band.size - currentWidth;
      final soft = trySoft(unit, available);
      if (soft >= 0) {
        splitAt(unit, soft);
        continue;
      }
      final hyph = tryHyphen(unit, available);
      if (hyph >= 0) {
        splitAt(unit, hyph, hyphenStyle: atoms[unit.start].style);
        continue;
      }
      final emergency = tryEmergency(unit, available);
      if (emergency >= 0) {
        splitAt(unit, emergency);
        continue;
      }
    }

    push(unit);
  }
  if (hasUnits || lastWasForcedBreak) {
    // Final flush; a content that ENDS on a forced break opens an empty
    // trailing line the caret can land on.
    flush(hard: true);
  }
  if (rawLines.isEmpty) flush(hard: true);

  final alignMode = _resolveTextAlign(blockStyle, textAlignOverride);
  final blockFontSize = blockStyle.fontSize;
  final parentFontSize = blockFontSize is num ? blockFontSize.toDouble() : 16.0;

  // ── 6. Line boxes: bidi reordering, alignment, justify, clamp. ──────────
  final lines = <LineBox>[];

  for (var lineIdx = 0; lineIdx < rawLines.length; lineIdx++) {
    final raw = rawLines[lineIdx];
    final lineAtoms = atoms.sublist(raw.start, raw.end);
    final isLastLine = lineIdx == rawLines.length - 1 || raw.hardEnded;
    // The line's available inline size (TS `lineInlineSize`): the content
    // box, narrowed beside floats. Alignment, justification and the hung-
    // space clamp distribute within it.
    final lineInlineSize = raw.bandSize;
    final currentY = blockOffset + raw.y;

    var maxAscent = blockMetrics.ascent;
    for (final a in lineAtoms) {
      if (a.metrics.ascent > maxAscent) maxAscent = a.metrics.ascent;
    }
    final lineHeight = _lineHeightOf(
        atoms, raw.start, raw.end, blockMetrics, blockStyle.lineHeight);

    // Natural advances (tabs resolved at wrap time).
    final adv = <double>[
      for (var k = 0; k < lineAtoms.length; k++)
        lineAtoms[k].isTab
            ? (resolvedTabAdvances[raw.start + k] ?? 0.0)
            : lineAtoms[k].advance,
    ];
    final hyphenStyle = raw.hyphenStyle;
    final hyphenAdvance = hyphenStyle == null
        ? 0.0
        : shaper
            .shape('-', hyphenStyle, hyphenStyle.direction)
            .unbreakableRunInlineSize;
    var naturalWidth = hyphenAdvance;
    for (final v in adv) {
      naturalWidth += v;
    }

    // Trailing whitespace run (TS trailingSpaceWidthOf): excluded from the
    // content width alignment distributes; forced-break atoms are skipped.
    var trailingFrom = lineAtoms.length;
    var trailingWidth = 0.0;
    for (var k = lineAtoms.length - 1; k >= 0; k--) {
      final a = lineAtoms[k];
      if (a.isNewline) continue;
      if (!a.isSpace) break;
      trailingWidth += adv[k];
      trailingFrom = k;
    }
    final contentWidth = naturalWidth - trailingWidth;

    // JUSTIFY (CSS Text 3 §7.3): non-last, tab-free lines widen their
    // INTERIOR spaces (between the first and last content atom); trailing
    // spaces collapse to zero at the filled edge.
    final extra = List<double>.filled(lineAtoms.length, 0);
    var justified = false;
    if (alignMode == 'justify' &&
        !isLastLine &&
        !lineAtoms.any((a) => a.isTab)) {
      var first = -1;
      var last = -1;
      for (var k = 0; k < lineAtoms.length; k++) {
        final a = lineAtoms[k];
        if (a.isSpace || a.isNewline) continue;
        if (first < 0) first = k;
        last = k;
      }
      final interior = <int>[
        for (var k = first + 1; k < last; k++)
          if (lineAtoms[k].isSpace) k,
      ];
      final gap = lineInlineSize - contentWidth;
      if (first >= 0 && interior.isNotEmpty && gap > 0) {
        final expansions = computeJustifyExpansions(gap, interior.length);
        for (var m = 0; m < interior.length; m++) {
          extra[interior[m]] = expansions[m];
        }
        justified = true;
      }
    }

    final logicalOffset = justified
        ? 0.0
        : computeAlignmentOffset(
            lineInlineSize,
            contentWidth,
            _logicalTextAlign(alignMode, blockStyle.direction),
            blockStyle.direction,
          );

    // Effective (painted) advances in LOGICAL order: a hung space-unit atom
    // is CLAMPED to the content edge (TS #338 P2 / #340) — it may not draw,
    // place the caret or extend a selection past it. The running position
    // advances by the NATURAL width, so stacked past-edge spaces each pin to
    // the edge with width 0. Justified trailing spaces are zero-width.
    final eff = List<double>.filled(lineAtoms.length, 0);
    var logicalX = logicalOffset;
    for (var k = 0; k < lineAtoms.length; k++) {
      final natural = adv[k] + extra[k];
      var e = natural;
      if (justified && k >= trailingFrom) {
        e = 0;
      } else if (inSpaceUnit[raw.start + k]) {
        e = math.max(0.0, math.min(natural, lineInlineSize - logicalX));
      }
      eff[k] = e;
      logicalX += natural;
    }
    var totalWidth = hyphenAdvance;
    for (final v in eff) {
      totalWidth += v;
    }
    if (justified) totalWidth = math.max(totalWidth, lineInlineSize);

    // UAX #9 L1 rule iv is a LINE rule: the whitespace (and segment /
    // paragraph separators) ending THIS line resets to the paragraph level,
    // so a wrap point's trailing space hangs at the line end instead of
    // travelling with an embedded opposite-direction run (TS applies
    // `applyL1` per line). The paragraph-wide levels only reset the
    // paragraph's own tail.
    var l1ResetFrom = lineAtoms.length;
    for (var k = lineAtoms.length - 1; k >= 0; k--) {
      final a = lineAtoms[k];
      if (a.isNewline || a.isTab || (a.isSpace && _isL1Whitespace(a.text))) {
        l1ResetFrom = k;
        continue;
      }
      break;
    }

    // Group adjacent atoms with the same style & bidi level (tabs and atomic
    // inlines stay distinct).
    final logicalRuns = <_PendingRun>[];
    for (var k = 0; k < lineAtoms.length; k++) {
      final a = lineAtoms[k];
      final globalIdx = raw.start + k;
      final leader = a.isTab ? resolvedTabLeaders[globalIdx] : null;
      final displayText = a.isSoftHyphen || a.isNewline ? '' : a.text;
      final level =
          a.isNewline || k >= l1ResetFrom ? paragraphLevel : a.bidiLevel;

      if (logicalRuns.isNotEmpty &&
          !a.isTab &&
          !a.isAtomic &&
          !logicalRuns.last.isTab &&
          !logicalRuns.last.isAtomic &&
          logicalRuns.last.bidiLevel == level &&
          logicalRuns.last.collapsedOrphan == a.collapsedOrphan &&
          identical(logicalRuns.last.style, a.style)) {
        logicalRuns.last.append(a, displayText, eff[k]);
      } else {
        logicalRuns.add(_PendingRun(
          style: a.style,
          bidiLevel: level,
          isTab: a.isTab,
          isAtomic: a.isAtomic,
          tabLeader: leader,
          logicalStart: a.logicalStart,
          metadata: a.metadata,
          embedKey: a.embedKey,
          nestedBlock: a.nestedBlock,
          collapsedOrphan: a.collapsedOrphan,
        )..append(a, displayText, eff[k]));
      }
    }

    // UAX #9 L2 visual reordering.
    final visualRuns = reorderVisualRuns(logicalRuns, (r) => r.bidiLevel);

    // Line-relative placement (TS `buildLineWithFragments`): the LINE spans
    // its available band (physical x = the band's left edge, inline size =
    // the band size) and the alignment offset shifts its RUNS. LTR: the
    // logical alignment offset IS the physical start. RTL: logical
    // inline-start is the right edge, so the content's right edge lands at
    // `lineInlineSize - logicalOffset` and the (clamped) hung spaces sit
    // visually to its left.
    final startX = blockStyle.direction == Direction.rtl
        ? lineInlineSize - logicalOffset - totalWidth
        : logicalOffset;
    final lineX = bandX((start: raw.bandStart, size: lineInlineSize));

    var cursorX = startX;
    final lineChildren = <LayoutBox>[];
    final nestedBoxes = <LayoutBox>[];
    for (var rIdx = 0; rIdx < visualRuns.length; rIdx++) {
      final r = visualRuns[rIdx];
      final clusters = <Cluster>[];
      var localOff = 0;
      List<int>? sdl;
      if (r.pieces.any((p) => p.sourceDisplayLengths != null)) sdl = <int>[];
      for (final piece in r.pieces) {
        final pieceLen = piece.logicalEnd - piece.logicalStart;
        // A piece that OWNS more source than it displays (collapsed-away
        // whitespace) renders its glyph on the first unit(s); the absorbed
        // tail is a zero-width cluster, so a caret inside the collapsed run
        // sits at the run's right edge (TS leaf `sourceDisplayLengths` 0s).
        final shown = piece.text.length;
        final split =
            piece.sourceDisplayLengths == null && shown > 0 && shown < pieceLen;
        clusters.add(Cluster(
          start: localOff,
          end: localOff + (split ? shown : pieceLen),
          inlineAdvance: piece.advance,
          glyphs: const [],
          isLigature: false,
        ));
        if (split) {
          clusters.add(Cluster(
            start: localOff + shown,
            end: localOff + pieceLen,
            inlineAdvance: 0,
            glyphs: const [],
            isLigature: false,
          ));
        }
        localOff += pieceLen;
        if (sdl != null) {
          final own = piece.sourceDisplayLengths;
          for (var u = 0; u < pieceLen; u++) {
            if (own != null) {
              sdl.add(u < own.length ? own[u] : 0);
            } else {
              sdl.add(u < piece.text.length ? 1 : 0);
            }
          }
        }
      }

      // `vertical-align: super`/`sub` shift relative to the PARENT's
      // font-size (TS `applyVerticalAlign`).
      final shift = _verticalAlignShift(r.style, parentFontSize);
      final runX = cursorX;
      lineChildren.add(TextRunBox(
        key: '${ownerBlockId.value}-line-$lineIdx-run-$rIdx',
        // Run geometry is LINE-RELATIVE: the alignment offset is part of
        // the run's x (the LineBox spans the whole available band).
        inlineOffset: runX,
        blockOffset: shift,
        inlineSize: r.width,
        blockSize: lineHeight,
        x: runX,
        y: shift,
        width: r.width,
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
        sourceDisplayLengths: sdl,
      ));
      // An inline-block with block children carries its own BFC result:
      // emitted as a line-relative BlockBox at the atom's position so its
      // nested lines are painted and collected (TS InlineBlockBox children).
      final nested = r.nestedBlock;
      if (nested != null) {
        nestedBoxes.add(translateLayoutBox(nested, runX - nested.x, 0));
      }
      cursorX += r.width;
    }
    lineChildren.addAll(nestedBoxes);

    final lineOffsetStart = lineAtoms.isNotEmpty
        ? lineAtoms.first.logicalStart
        : (raw.start > 0 ? atoms[raw.start - 1].logicalEnd : 0);

    lines.add(LineBox(
      key: '${ownerBlockId.value}-line-$lineIdx',
      inlineOffset: lineX,
      blockOffset: currentY,
      inlineSize: lineInlineSize,
      blockSize: lineHeight,
      x: lineX,
      y: currentY,
      width: lineInlineSize,
      height: lineHeight,
      writingMode: blockStyle.writingMode,
      direction: blockStyle.direction,
      computedStyle: blockStyle,
      children: lineChildren,
      baseline: maxAscent,
      ownerBlockId: ownerBlockId,
      offsetStart: lineOffsetStart,
      endsWithHyphen: raw.endsWithHyphen,
      isBlockBoundaryLine: lineIdx == rawLines.length - 1,
    ));
  }

  return lines;
}

/// Block size of the line over atoms `[start, end)`: the tallest font
/// metrics (block font included) or atomic inline extent — then Word's
/// exact / at-least rule of the paragraph's [lineHeight], if it has one
/// ([applyLineHeightRule]).
double _lineHeightOf(List<_InlineAtom> atoms, int start, int end,
    FontMetrics blockMetrics, dynamic lineHeight) {
  var maxAscent = blockMetrics.ascent;
  var maxDescent = blockMetrics.descent;
  var maxGap = blockMetrics.lineGap;
  var atomicExtent = 0.0;
  for (var k = start; k < end; k++) {
    final a = atoms[k];
    if (a.metrics.ascent > maxAscent) maxAscent = a.metrics.ascent;
    if (a.metrics.descent > maxDescent) maxDescent = a.metrics.descent;
    if (a.metrics.lineGap > maxGap) maxGap = a.metrics.lineGap;
    final ib = a.atomicBlockSize;
    if (ib != null && ib > atomicExtent) atomicExtent = ib;
  }
  return applyLineHeightRule(
      lineHeight, math.max(maxAscent + maxDescent + maxGap, atomicExtent));
}

/// The block extent of [lines] from [origin]: the bottom of the lowest line
/// (lines pushed below a float leave gaps, so this can exceed the sum of
/// their block sizes).
double linesBlockExtent(List<LayoutBox> lines, [double origin = 0]) {
  var bottom = origin;
  for (final l in lines) {
    final b = l.blockOffset + l.blockSize;
    if (b > bottom) bottom = b;
  }
  return bottom - origin;
}

/// Tokenizes one text span per its `white-space` (TS `tokenize` +
/// `collectInlineTokens` text branch) and appends its atoms and tokens.
///
/// Each token's SOURCE span runs up to the next token's match start (the
/// last to the span end), so collapsed-away whitespace is owned by the token
/// before it. Under a preserving white-space a source `\t` stays a tab-stop
/// token (Dart extension: TS has no in-text tabs, it renders them as spaces).
void _tokenizeTextSpan({
  required StyledInlineSpan span,
  required int spanIndex,
  required int base,
  required TextShaper shaper,
  required FontMetrics metrics,
  required Hyphenator? hyphenator,
  required List<_InlineAtom> atoms,
  required List<_Tok> tokens,
  required int Function(int) levelAt,
  required int paragraphLevel,
  required bool Function(int) softActiveAt,
  required Set<int> mandatoryAt,
  required bool Function(int) breakableAt,
}) {
  final text = span.text;
  final style = span.style;
  final ws = style.whiteSpace;
  final shaped = shaper.shape(text, style, style.direction);
  final clusterAt = <int, Cluster>{
    for (final c in shaped.clusters) c.start: c,
  };

  // Hyphenation opportunities (span-relative suffix starts).
  final hyphenAt = <int>{
    for (final p in shaped.breakOpportunities)
      if (p.kind == 'hyphen') p.clusterIndex,
  };
  if (hyphenator != null &&
      style.hyphens == Hyphens.auto &&
      style.language.isNotEmpty) {
    final limits = style.hyphenateLimitChars;
    final minWord = limits.isNotEmpty ? limits[0] : 0;
    final minBefore = limits.length > 1 ? limits[1] : 0;
    final minAfter = limits.length > 2 ? limits[2] : 0;
    for (final match
        in RegExp(r'[\p{L}\p{M}]+', unicode: true).allMatches(text)) {
      final word = match.group(0)!;
      if (word.length < minWord) continue;
      for (final pt in hyphenator.hyphenate(word, style.language)) {
        if (pt <= 0 || pt >= word.length) continue;
        if (pt < minBefore || word.length - pt < minAfter) continue;
        hyphenAt.add(match.start + pt);
      }
    }
  }

  // Preserving modes keep `\t` as tab-stop tokens: tokenize the segments
  // between tabs independently.
  final preserve = _preservesWhitespace(ws);
  var segStart = 0;
  while (segStart <= text.length) {
    final tabAt = preserve ? text.indexOf('\t', segStart) : -1;
    final segEnd = tabAt < 0 ? text.length : tabAt;
    if (segEnd > segStart) {
      _tokenizeSegment(
        span: span,
        spanIndex: spanIndex,
        base: base,
        segStart: segStart,
        segEnd: segEnd,
        shaper: shaper,
        metrics: metrics,
        clusterAt: clusterAt,
        shaped: shaped,
        hyphenAt: hyphenAt,
        atoms: atoms,
        tokens: tokens,
        levelAt: levelAt,
        paragraphLevel: paragraphLevel,
        softActiveAt: softActiveAt,
        mandatoryAt: mandatoryAt,
        breakableAt: breakableAt,
      );
    }
    if (tabAt < 0) break;
    final start = atoms.length;
    atoms.add(_InlineAtom(
      logicalStart: base + tabAt,
      logicalEnd: base + tabAt + 1,
      text: '\t',
      advance: 0,
      style: style,
      metrics: metrics,
      bidiLevel: levelAt(base + tabAt),
      isTab: true,
      tabLeader: span.tabLeader,
    ));
    tokens.add(_Tok(start, atoms.length, spanIndex, _TokKind.tab, ws));
    segStart = tabAt + 1;
  }
}

final RegExp _mandatoryBreakRe = RegExp('\r\n|[\n\u000B\u000C\r\u0085  ]');

void _tokenizeSegment({
  required StyledInlineSpan span,
  required int spanIndex,
  required int base,
  required int segStart,
  required int segEnd,
  required TextShaper shaper,
  required FontMetrics metrics,
  required Map<int, Cluster> clusterAt,
  required ShapedRun shaped,
  required Set<int> hyphenAt,
  required List<_InlineAtom> atoms,
  required List<_Tok> tokens,
  required int Function(int) levelAt,
  required int paragraphLevel,
  required bool Function(int) softActiveAt,
  required Set<int> mandatoryAt,
  required bool Function(int) breakableAt,
}) {
  final style = span.style;
  final ws = style.whiteSpace;
  final full = span.text;
  final text = full.substring(segStart, segEnd);
  final parts = tokenize(text, ws);

  // Pass 1: source match starts (segment-relative).
  final entries = <({String part, int start, bool lb})>[];
  var cursor = 0;
  for (final part in parts) {
    if (part == lineBreak) {
      final lbStart = cursor;
      final m = _mandatoryBreakRe.matchAsPrefix(text, cursor);
      if (m != null) cursor = m.end;
      entries.add((part: part, start: lbStart, lb: true));
      continue;
    }
    int matchStart;
    if (part == ' ' && cursor < text.length && _isWs(text[cursor])) {
      matchStart = cursor;
    } else {
      matchStart = text.indexOf(part, cursor);
      if (matchStart < 0) matchStart = cursor;
    }
    entries.add((part: part, start: matchStart, lb: false));
    cursor = matchStart + part.length;
  }

  // Pass 2: each token owns the source up to the next token's start.
  for (var ei = 0; ei < entries.length; ei++) {
    final e = entries[ei];
    final nextStart =
        ei + 1 < entries.length ? entries[ei + 1].start : text.length;
    final srcStart = segStart + e.start; // span-relative
    final int srcEnd = segStart + (nextStart > e.start ? nextStart : e.start);
    final absStart = base + srcStart;
    final absEnd = base + srcEnd;

    if (e.lb) {
      final start = atoms.length;
      atoms.add(_InlineAtom(
        logicalStart: absStart,
        logicalEnd: absEnd > absStart ? absEnd : absStart + 1,
        text: '\n',
        advance: 0,
        style: style,
        metrics: metrics,
        bidiLevel: paragraphLevel,
        isNewline: true,
      ));
      tokens.add(_Tok(start, atoms.length, spanIndex, _TokKind.lineBreak, ws));
      continue;
    }
    final part = e.part;
    if (part.isEmpty || absEnd <= absStart) continue;
    final isSpaceToken = _allWs.hasMatch(part);
    if (isSpaceToken) {
      // One rendered space (the gap's first source char) owning the whole
      // collapsed gap.
      var w = 0.0;
      for (var k = srcStart; k < srcStart + part.length; k++) {
        w += clusterAt[k]?.inlineAdvance ?? 0;
      }
      final start = atoms.length;
      atoms.add(_InlineAtom(
        logicalStart: absStart,
        logicalEnd: absEnd,
        text: part,
        advance: w,
        style: style,
        metrics: metrics,
        bidiLevel: levelAt(absStart),
        isSpace: true,
      ));
      tokens.add(_Tok(start, atoms.length, spanIndex, _TokKind.space, ws));
      continue;
    }

    // Word token.
    final wordStart = atoms.length;
    final matchEnd = srcStart + part.length; // span-relative display end
    final smallCaps = isSmallCapsStyle(style);
    final mode = style.textTransform;
    final transformed = mode != TextTransform.none;
    TransformedRun? tr;
    List<Cluster>? dClusters;
    List<int>? dOffsets; // display offset of each source unit (prefix sums)
    var grown = false;
    if (transformed) {
      tr = transformRun(part, mode);
      dClusters = shaper.shape(tr.display, style, style.direction).clusters;
      grown = tr.display.length != part.length;
      dOffsets = List<int>.filled(part.length + 1, 0);
      for (var u = 0; u < part.length; u++) {
        dOffsets[u + 1] = dOffsets[u] + tr.sourceDisplayLengths[u];
      }
    }
    // Source cluster boundaries inside the token.
    final bounds = <int>[];
    for (final c in shaped.clusters) {
      if (c.start >= srcStart && c.start < matchEnd) bounds.add(c.start);
    }
    if (bounds.isEmpty || bounds.first != srcStart) bounds.insert(0, srcStart);
    for (var bi = 0; bi < bounds.length; bi++) {
      final cs = bounds[bi];
      final ce = bi + 1 < bounds.length ? bounds[bi + 1] : matchEnd;
      final source = full.substring(cs, ce);
      String display;
      double advance;
      List<int>? sdl;
      if (tr != null) {
        final ds = dOffsets![cs - srcStart];
        final de = dOffsets[ce - srcStart];
        display = tr.display.substring(ds, de);
        advance = 0;
        for (final dc in dClusters!) {
          if (dc.start >= ds && dc.start < de) advance += dc.inlineAdvance;
        }
        if (grown) {
          sdl = tr.sourceDisplayLengths.sublist(cs - srcStart, ce - srcStart);
        }
      } else {
        display = source;
        advance = clusterAt[cs]?.inlineAdvance ?? 0;
      }
      final isShy = source == '­';
      // DART (Word small caps): a lowercase cluster displays as a reduced
      // capital, drawn and measured in the run's small-capitals style.
      var atomStyle = style;
      if (smallCaps && !isShy && hasSmallCapsCandidates(display)) {
        atomStyle = smallCapsVariantOf(style);
        display = sameLengthUpperCase(display);
        advance = 0;
        for (final c
            in shaper.shape(display, atomStyle, style.direction).clusters) {
          advance += c.inlineAdvance;
        }
      }
      atoms.add(_InlineAtom(
        logicalStart: base + cs,
        logicalEnd: base + ce,
        text: display,
        advance: isShy ? 0 : advance,
        style: atomStyle,
        metrics: metrics,
        bidiLevel: levelAt(base + cs),
        isSoftHyphen: isShy,
        sourceDisplayLengths: sdl,
      ));
    }
    // The last atom owns any source the token absorbed past its display.
    if (absEnd > atoms.last.logicalEnd) atoms.last.logicalEnd = absEnd;

    // Interior break opportunities (never for grow/shrink tokens).
    if (!grown) {
      for (var k = wordStart; k < atoms.length - 1; k++) {
        final a = atoms[k];
        final at = a.logicalEnd;
        a.breakAfter = softActiveAt(at) || mandatoryAt.contains(at);
        final rel = at - base;
        a.hyphenAfter = hyphenAt.contains(rel) ||
            (a.isSoftHyphen && style.hyphens != Hyphens.none);
      }
    }
    tokens.add(_Tok(wordStart, atoms.length, spanIndex, _TokKind.word, ws,
        breakableBefore: !(absStart > 0 && !breakableAt(absStart)),
        grown: grown));
  }
}

class _PendingPiece {
  final int logicalStart;
  final int logicalEnd;
  final String text;
  final double advance;
  final List<int>? sourceDisplayLengths;

  const _PendingPiece(this.logicalStart, this.logicalEnd, this.text,
      this.advance, this.sourceDisplayLengths);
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
  final BlockBox? nestedBlock;
  final bool collapsedOrphan;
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
    this.nestedBlock,
    this.collapsedOrphan = false,
  }) : logicalEnd = logicalStart;

  String get text => _buf.toString();

  void append(_InlineAtom atom, String displayText, double adv) {
    _buf.write(displayText);
    width += adv;
    logicalEnd = atom.logicalEnd;
    pieces.add(_PendingPiece(atom.logicalStart, atom.logicalEnd, displayText,
        adv, atom.sourceDisplayLengths));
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
