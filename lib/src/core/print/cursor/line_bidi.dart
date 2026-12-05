/// Per-line bidi view: the VISUAL↔LOGICAL leaf correspondence of one line,
/// the intra-leaf caret coordinate / offset inverse, line-range selection
/// intervals and visual (ArrowLeft/ArrowRight) caret motion.
///
/// Port of `packages/print/src/cursor/line-bidi.ts`.
///
/// Measurement: TS measures display prefixes with a `TextMeasurer`. Dart
/// [TextRunBox]es carry their shaped grapheme clusters (in STATE units), so
/// prefix widths are read from the clusters; a run without clusters falls
/// back to an optional [TextShaper], then to proportional width.
library;

import '../../cursor/selection.dart';
import '../../layout/text_shaper.dart';
import '../../styles/computed_style.dart';
import '../../styles/writing_mode.dart';
import '../layout/layout_box.dart';
import 'line_flatten.dart';

/// Visual (physical) horizontal motion direction of an arrow key: `'left'`
/// or `'right'`.
typedef VisualDirection = String;

/// One grapheme step in STATE space (`'forward'` / `'backward'`) from a
/// block-relative offset; must clamp at the block ends.
typedef BidiGraphemeStepper = int Function(int offset, String direction);

/// Result of [moveVisually]: either an in-line caret (`offset` +
/// `caretAffinity`) or an exit across the line's visual edge.
class MoveVisuallyResult {
  final int? offset;
  final CaretAffinity? caretAffinity;

  /// Visual edge crossed (`'left'`/`'right'`) when the motion left the line.
  final VisualDirection? exit;

  /// STATE-space direction that continues past [exit].
  final String? exitLogicalDir;

  const MoveVisuallyResult.caret(
      int this.offset, CaretAffinity this.caretAffinity)
      : exit = null,
        exitLogicalDir = null;

  const MoveVisuallyResult.exit(
      VisualDirection this.exit, String this.exitLogicalDir)
      : offset = null,
        caretAffinity = null;

  bool get isExit => exit != null;

  @override
  String toString() => isExit
      ? 'MoveVisuallyResult.exit($exit, $exitLogicalDir)'
      : 'MoveVisuallyResult.caret($offset, $caretAffinity)';
}

/// One non-synthetic leaf with its LOGICAL state span and bidi level.
class BidiViewLeaf {
  final LineLeaf leaf;
  final int logStart;
  final int logEnd;
  final int level;

  const BidiViewLeaf({
    required this.leaf,
    required this.logStart,
    required this.logEnd,
    required this.level,
  });
}

/// The per-line bidi view (TS `LineBidiView`).
class LineBidiView {
  final List<BidiViewLeaf> visualLeaves;
  final List<BidiViewLeaf> logicalLeaves;
  final Direction paragraphDirection;
  final AxisMap axisMap;
  final bool isEmpty;

  const LineBidiView({
    required this.visualLeaves,
    required this.logicalLeaves,
    required this.paragraphDirection,
    required this.axisMap,
    required this.isEmpty,
  });
}

/// A synthetic run (empty-paragraph strut, synthetic hyphen) owns no state
/// offsets and has no logical start; it is not a caret target.
bool _isSyntheticLeaf(LineLeaf leaf) =>
    leaf.box.offsetLength == 0 && leaf.box.logicalOffsetStart == null;

/// Build the [LineBidiView] for one absolute line (TS `buildLineBidiView`).
///
/// Logical order is ascending `logicalOffsetStart` (Dart's `sourceStart`);
/// state spans are accumulated from the line's `inlineOffsetStart` in that
/// order; the level is the run's `bidiLevel` (falling back to its direction).
LineBidiView buildLineBidiView(AbsoluteLineBox alb) {
  final paragraphDirection = alb.line.direction;
  final axisMap = axisMapFor(alb.line.writingMode, paragraphDirection);
  final raw = collectLineLeaves(alb.line, alb.absoluteX, alb.absoluteY);
  final content = [
    for (final leaf in raw)
      if (!_isSyntheticLeaf(leaf)) leaf,
  ];
  if (content.isEmpty) {
    return LineBidiView(
      visualLeaves: const [],
      logicalLeaves: const [],
      paragraphDirection: paragraphDirection,
      axisMap: axisMap,
      isEmpty: true,
    );
  }
  final order = List<int>.generate(content.length, (i) => i);
  // Stable sort by source start (Dart's List.sort is not stable; break ties
  // by visual index to keep it deterministic).
  order.sort((a, b) {
    final cmp =
        _sourceStartOf(content[a]).compareTo(_sourceStartOf(content[b]));
    return cmp != 0 ? cmp : a.compareTo(b);
  });
  final byVisual = List<BidiViewLeaf?>.filled(content.length, null);
  var cursor = alb.line.inlineOffsetStart;
  for (final visualIndex in order) {
    final leaf = content[visualIndex];
    final logStart = cursor;
    final logEnd = logStart + leaf.offsetContribution;
    cursor = logEnd;
    byVisual[visualIndex] = BidiViewLeaf(
      leaf: leaf,
      logStart: logStart,
      logEnd: logEnd,
      level: _levelOf(leaf),
    );
  }
  final visualLeaves = [for (final v in byVisual) v!];
  final logicalLeaves = [for (final i in order) byVisual[i]!];
  return LineBidiView(
    visualLeaves: visualLeaves,
    logicalLeaves: logicalLeaves,
    paragraphDirection: paragraphDirection,
    axisMap: axisMap,
    isEmpty: false,
  );
}

int _sourceStartOf(LineLeaf leaf) => leaf.box.logicalOffsetStart ?? 0;

int _levelOf(LineLeaf leaf) {
  final level = leaf.box.bidiLevel;
  if (level != 0) return level;
  // Level 0 is the field default; a run marked RTL without an explicit level
  // (hand-built boxes) still reads as odd.
  if (leaf.box.direction == Direction.rtl) return 1;
  return 0;
}

int _clampInt(int value, int lo, int hi) =>
    value < lo ? lo : (value > hi ? hi : value);

double _clampDouble(double value, double lo, double hi) =>
    value < lo ? lo : (value > hi ? hi : value);

/// Width of the first [localState] state units of [run] (inline axis).
///
/// Reads the run's grapheme clusters when present (exact for the shaper
/// that laid it out); otherwise shapes the prefix with [shaper], otherwise
/// scales the run extent proportionally.
double runPrefixInlineSize(
  TextRunBox run,
  int localState,
  double extent, {
  TextShaper? shaper,
}) {
  if (localState <= 0) return 0;
  if (localState >= run.offsetLength) return extent;
  final clusters = run.clusters;
  if (clusters != null && clusters.isNotEmpty) {
    var acc = 0.0;
    for (final c in clusters) {
      if (localState <= c.start) break;
      if (localState < c.end) {
        acc += c.inlineAdvance * (localState - c.start) / (c.end - c.start);
        break;
      }
      acc += c.inlineAdvance;
    }
    return acc;
  }
  final style = run.computedStyle;
  if (shaper != null && style is ComputedStyle && run.text.isNotEmpty) {
    final n = localState < run.text.length ? localState : run.text.length;
    final shaped = shaper.shape(run.text.substring(0, n), style, run.direction);
    return shaped.clusters.fold<double>(0, (s, c) => s + c.inlineAdvance);
  }
  if (run.offsetLength == 0) return 0;
  return extent * localState / run.offsetLength;
}

/// The state-local caret stops of [run] with their prefix widths: cluster
/// boundaries when clusters are attached, every unit otherwise.
List<(int, double)> _caretStops(TextRunBox run, double extent,
    {TextShaper? shaper}) {
  final clusters = run.clusters;
  final stops = <(int, double)>[(0, 0)];
  if (clusters != null && clusters.isNotEmpty) {
    var acc = 0.0;
    for (final c in clusters) {
      acc += c.inlineAdvance;
      if (c.end > stops.last.$1) stops.add((c.end, acc));
    }
    if (stops.last.$1 < run.offsetLength) {
      stops.add((run.offsetLength, extent));
    }
    return stops;
  }
  for (var n = 1; n <= run.offsetLength; n++) {
    stops.add((n, runPrefixInlineSize(run, n, extent, shaper: shaper)));
  }
  return stops;
}

/// Caret INLINE-axis coordinate of [stateOffset] within leaf [v] (TS
/// `caretInlineCoordInLeaf`). Even levels grow toward the inline end, odd
/// levels from the far edge; an atom is its leading edge at `logStart`, its
/// trailing edge otherwise. [stateOffset] is clamped into the leaf span.
double caretInlineCoordInLeaf(
  BidiViewLeaf v,
  int stateOffset,
  AxisMap am, {
  TextShaper? shaper,
}) {
  final leaf = v.leaf;
  final localState = _clampInt(stateOffset, v.logStart, v.logEnd) - v.logStart;
  final base = coordOf(leaf, am.inline);
  final size = sizeAlong(leaf, am.inline);
  if (leaf.kind == LineLeafKind.inlineBlock) {
    return localState == 0 ? base : base + size;
  }
  final w = localState >= leaf.box.offsetLength
      ? size
      : runPrefixInlineSize(leaf.box, localState, size, shaper: shaper);
  if (v.level.isEven) return base + w;
  return base + size - w;
}

/// Inverse of [caretInlineCoordInLeaf]: the STATE offset for a leaf-local
/// inline offset (TS `offsetInLeaf`). Atoms split at their midpoint; text
/// runs snap to the nearest caret stop (midpoint rule, ties forward), odd
/// levels measured from the far edge.
int offsetInLeaf(
  BidiViewLeaf v,
  double localInline,
  AxisMap am, {
  TextShaper? shaper,
}) {
  final leaf = v.leaf;
  final size = sizeAlong(leaf, am.inline);
  if (leaf.kind == LineLeafKind.inlineBlock) {
    return localInline >= size / 2 ? v.logEnd : v.logStart;
  }
  final measured = v.level.isEven ? localInline : size - localInline;
  return v.logStart + _findStop(leaf.box, measured, size, shaper: shaper);
}

int _findStop(TextRunBox run, double localX, double extent,
    {TextShaper? shaper}) {
  if (localX <= 0 || run.offsetLength == 0) return 0;
  final stops = _caretStops(run, extent, shaper: shaper);
  for (var i = 1; i < stops.length; i++) {
    final mid = (stops[i - 1].$2 + stops[i].$2) / 2;
    if (localX < mid) return stops[i - 1].$1;
  }
  return stops.last.$1;
}

/// The dual-caret boundary tiebreak: `'before'` → the ENDING candidate,
/// otherwise the STARTING one; falls back to the other side when absent.
int _pickDualCaretSide(
    CaretAffinity? affinity, int endingIdx, int startingIdx) {
  if (affinity == 'before') return endingIdx >= 0 ? endingIdx : startingIdx;
  return startingIdx >= 0 ? startingIdx : endingIdx;
}

/// The leaf of [logicalLeaves] owning [stateOffset] (TS `findLeafOwner`). At
/// a leaf boundary the [affinity] picks the ending (`'before'`) or starting
/// leaf. [logicalLeaves] must be non-empty.
BidiViewLeaf findLeafOwner(
  List<BidiViewLeaf> logicalLeaves,
  int stateOffset, [
  CaretAffinity? affinity,
]) {
  for (var i = 0; i < logicalLeaves.length; i++) {
    final leaf = logicalLeaves[i];
    if (stateOffset < leaf.logEnd) return leaf;
    if (stateOffset == leaf.logEnd) {
      final startingIdx = i + 1 < logicalLeaves.length ? i + 1 : -1;
      return logicalLeaves[_pickDualCaretSide(affinity, i, startingIdx)];
    }
  }
  return logicalLeaves.last;
}

/// Visual inline-axis coordinate of `(offset, affinity)` on a line, clamped
/// to the owning leaf's box (TS `inlineCoordForOffset`). `0` for an empty
/// view.
double inlineCoordForOffset(
  LineBidiView view,
  int offset,
  CaretAffinity? affinity, {
  TextShaper? shaper,
}) {
  if (view.isEmpty) return 0;
  final am = view.axisMap;
  final owner = findLeafOwner(view.logicalLeaves, offset, affinity);
  final raw = caretInlineCoordInLeaf(owner, offset, am, shaper: shaper);
  final lo = coordOf(owner.leaf, am.inline);
  final hi = lo + sizeAlong(owner.leaf, am.inline);
  return _clampDouble(raw, lo, hi);
}

/// One visual highlight interval `[xLo, xHi]` along the inline axis.
class VisualInterval {
  double xLo;
  double xHi;
  final int level;

  VisualInterval({required this.xLo, required this.xHi, required this.level});

  @override
  String toString() => 'VisualInterval($xLo, $xHi, level $level)';
}

const double _xEpsilon = 1e-6;

/// Segment a logical range `[rangeStart, rangeEnd)` of one line into its
/// VISUAL highlight intervals (TS `selectionRectsForLineRange`). Each
/// overlapped leaf contributes one interval; physically adjacent
/// same-level intervals coalesce.
List<VisualInterval> selectionRectsForLineRange(
  LineBidiView view,
  int rangeStartOffset,
  int rangeEndOffset, {
  TextShaper? shaper,
}) {
  if (view.isEmpty || rangeEndOffset <= rangeStartOffset) return const [];
  final am = view.axisMap;
  final intervals = <VisualInterval>[];
  for (final v in view.logicalLeaves) {
    final a = rangeStartOffset > v.logStart ? rangeStartOffset : v.logStart;
    final b = rangeEndOffset < v.logEnd ? rangeEndOffset : v.logEnd;
    if (b <= a) continue;
    final ltr = v.level.isEven;
    final lo = coordOf(v.leaf, am.inline);
    final hi = lo + sizeAlong(v.leaf, am.inline);
    final xa =
        _clampDouble(caretInlineCoordInLeaf(v, a, am, shaper: shaper), lo, hi);
    final xb =
        _clampDouble(caretInlineCoordInLeaf(v, b, am, shaper: shaper), lo, hi);
    intervals.add(
        VisualInterval(xLo: ltr ? xa : xb, xHi: ltr ? xb : xa, level: v.level));
  }
  final merged = <VisualInterval>[];
  for (final cur in intervals) {
    final prev = merged.isEmpty ? null : merged.last;
    if (prev != null &&
        prev.level == cur.level &&
        (prev.xHi - cur.xLo).abs() <= _xEpsilon) {
      prev.xHi = cur.xHi;
    } else {
      merged.add(VisualInterval(xLo: cur.xLo, xHi: cur.xHi, level: cur.level));
    }
  }
  return merged;
}

/// Move the collapsed caret ONE visual step within a bidi line (TS
/// `moveVisually`, CodeMirror's algorithm restructured on the view).
MoveVisuallyResult moveVisually(
  LineBidiView view,
  int offset,
  CaretAffinity? caretAffinity,
  VisualDirection visualDir,
  BidiGraphemeStepper step,
) {
  if (view.isEmpty || view.visualLeaves.isEmpty) {
    final baseLtr = view.paragraphDirection == Direction.ltr;
    final exitLogicalDir =
        (visualDir == 'right') == baseLtr ? 'forward' : 'backward';
    return MoveVisuallyResult.exit(visualDir, exitLogicalDir);
  }
  final visualIndex =
      _findOwningVisualIndex(view.visualLeaves, offset, caretAffinity);
  final run = view.visualLeaves[visualIndex];
  final ltr = run.level.isEven;
  final forward = (visualDir == 'right') == ltr;
  final farEdge = forward ? run.logEnd : run.logStart;

  if (offset != farEdge) {
    final next = forward ? step(offset, 'forward') : step(offset, 'backward');
    final clamped = forward
        ? (next < run.logEnd ? next : run.logEnd)
        : (next > run.logStart ? next : run.logStart);
    return MoveVisuallyResult.caret(clamped, forward ? 'before' : 'after');
  }

  final nextVisualIndex =
      visualDir == 'right' ? visualIndex + 1 : visualIndex - 1;
  if (nextVisualIndex < 0 || nextVisualIndex >= view.visualLeaves.length) {
    return MoveVisuallyResult.exit(visualDir, forward ? 'forward' : 'backward');
  }
  final entered = view.visualLeaves[nextVisualIndex];
  final enteredLtr = entered.level.isEven;
  final enterAtVisualLeft = visualDir == 'right';
  final enteredOffset = enteredLtr
      ? (enterAtVisualLeft ? entered.logStart : entered.logEnd)
      : (enterAtVisualLeft ? entered.logEnd : entered.logStart);
  final CaretAffinity enteredAffinity = enteredLtr
      ? (enterAtVisualLeft ? 'after' : 'before')
      : (enterAtVisualLeft ? 'before' : 'after');

  if (enteredOffset == offset) {
    final enteredForward = (visualDir == 'right') == enteredLtr;
    final stepped = enteredForward
        ? _minInt(step(offset, 'forward'), entered.logEnd)
        : _maxInt(step(offset, 'backward'), entered.logStart);
    return MoveVisuallyResult.caret(stepped, enteredAffinity);
  }
  return MoveVisuallyResult.caret(enteredOffset, enteredAffinity);
}

int _minInt(int a, int b) => a < b ? a : b;
int _maxInt(int a, int b) => a > b ? a : b;

int _findOwningVisualIndex(
  List<BidiViewLeaf> visualLeaves,
  int offset,
  CaretAffinity? caretAffinity,
) {
  var endingHere = -1;
  var startingHere = -1;
  for (var i = 0; i < visualLeaves.length; i++) {
    final v = visualLeaves[i];
    if (offset > v.logStart && offset < v.logEnd) return i;
    if (offset == v.logEnd) endingHere = i;
    if (offset == v.logStart) startingHere = i;
  }
  final chosen = _pickDualCaretSide(caretAffinity, endingHere, startingHere);
  if (chosen >= 0) return chosen;
  if (offset <= visualLeaves.first.logStart) {
    var best = 0;
    for (var i = 1; i < visualLeaves.length; i++) {
      if (visualLeaves[i].logStart < visualLeaves[best].logStart) best = i;
    }
    return best;
  }
  var best = 0;
  for (var i = 1; i < visualLeaves.length; i++) {
    if (visualLeaves[i].logEnd > visualLeaves[best].logEnd) best = i;
  }
  return best;
}
