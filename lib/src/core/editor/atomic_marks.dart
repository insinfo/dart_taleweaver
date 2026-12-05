/// Atomic mark selection normalization and delete-span expansion.
///
/// Port of `editor/atomic-marks.ts`.
library;

import 'dart:math' as math;

import '../cascade/attr_registry.dart';
import '../cascade/builtin_attrs.dart';
import '../state/block_compare.dart';
import '../state/block_position.dart';
import '../state/mark_attrs.dart';
import '../state/mark_ranges.dart';
import '../state/span_iteration.dart';
import '../state/state.dart';

AttrRegistry? _fallbackRegistry;

AttrRegistry _defaultAttrRegistry() {
  return _fallbackRegistry ??= (AttrRegistry()..apply(registerBuiltinAttrs));
}

extension on AttrRegistry {
  void apply(void Function(AttrRegistry) fn) => fn(this);
}

AttrRegistry _registryOf(Document document) =>
    attrRegistryOf(document.doc) ?? _defaultAttrRegistry();

/// The atomic UNIT [pos] lies strictly inside, or `null`: the connected
/// component of overlapping atomic ranges containing it (grown to a fixpoint).
({int start, int end})? _atomicUnitAround(
  Document document,
  Position pos,
  AttrRegistry registry,
) {
  final content = resolveBlock(document, pos.blockId)?.block.inlineContent;
  if (content == null) return null;
  final ranges = blockMarkRanges(
    content,
    (key) => registry.isAtomic(key),
    markEqualityOf(registry),
  );
  ({int start, int end})? unit;
  for (final r in ranges) {
    if (r.start < pos.offset && pos.offset < r.end) {
      unit = unit == null
          ? (start: r.start, end: r.end)
          : (
              start: math.min(unit.start, r.start),
              end: math.max(unit.end, r.end),
            );
    }
  }
  if (unit == null) return null;
  var grew = true;
  while (grew) {
    grew = false;
    for (final r in ranges) {
      if (r.start < unit!.end &&
          r.end > unit.start &&
          (r.start < unit.start || r.end > unit.end)) {
        unit = (
          start: math.min(unit.start, r.start),
          end: math.max(unit.end, r.end),
        );
        grew = true;
      }
    }
  }
  return unit;
}

Position _normalizeEndpoint(
  Document document,
  Position pos,
  Position prev,
  bool travels,
  bool collapsed,
  bool isStart,
  AttrRegistry registry,
) {
  final r = _atomicUnitAround(document, pos, registry);
  if (r == null) return pos;
  final fromEdge =
      travels && prev.blockId == pos.blockId && prev.offset != pos.offset;
  final int offset;
  if (fromEdge && prev.offset == r.start) {
    offset = r.end;
  } else if (fromEdge && prev.offset == r.end) {
    offset = r.start;
  } else if (!collapsed) {
    offset = isStart ? r.start : r.end;
  } else {
    offset = pos.offset - r.start < r.end - pos.offset ? r.start : r.end;
  }
  return Position(blockId: pos.blockId, offset: offset);
}

/// Keep [selection] out of atomic-mark interiors (the caret never rests inside
/// an atomic range; a range selection covers such a range whole or not at all).
Selection normalizeSelectionForAtomicMarks(
  Document document,
  Selection selection,
  Selection prev,
) {
  final registry = _registryOf(document);
  if (!registry.hasAtomicMarks()) return selection;
  final collapsed = selection.anchor == selection.focus;
  if (collapsed) {
    final focus = _normalizeEndpoint(
      document,
      selection.focus,
      prev.focus,
      true,
      true,
      false,
      registry,
    );
    return focus == selection.focus
        ? selection
        : Span(anchor: focus, focus: focus);
  }
  final focusFirst =
      comparePositions(document, selection.focus, selection.anchor) < 0;
  final anchor = _normalizeEndpoint(
    document,
    selection.anchor,
    prev.anchor,
    false,
    false,
    !focusFirst,
    registry,
  );
  final focus = _normalizeEndpoint(
    document,
    selection.focus,
    prev.focus,
    true,
    false,
    focusFirst,
    registry,
  );
  return anchor == selection.anchor && focus == selection.focus
      ? selection
      : Span(anchor: anchor, focus: focus);
}

/// [span] normalized to document order and grown so that no atomic mark is only
/// partly inside it.
Span expandSpanOverAtomicMarks(Document document, Span span) {
  final norm = normalizeSpan(document, span);
  final registry = _registryOf(document);
  if (!registry.hasAtomicMarks()) return norm;
  final s = _atomicUnitAround(document, norm.anchor, registry);
  final e = _atomicUnitAround(document, norm.focus, registry);
  if (s == null && e == null) return norm;
  return Span(
    anchor: s == null
        ? norm.anchor
        : Position(blockId: norm.anchor.blockId, offset: s.start),
    focus: e == null
        ? norm.focus
        : Position(blockId: norm.focus.blockId, offset: e.end),
  );
}
