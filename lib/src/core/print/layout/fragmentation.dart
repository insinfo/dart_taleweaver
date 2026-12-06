/// Break-token continuation model of the print fragmentation.
///
/// Port of `packages/print/src/layout/fragmentation.ts`.
///
/// When a fragmentation-aware layout stops early because content did not fit
/// the current fragment (page / column), it describes where to resume with a
/// [BreakToken]. Tokens are recursive: a [BlockBreakToken]'s
/// `resumeChildToken` carries the inner formatting context's break state when
/// a child was itself mid-fragment.
///
/// The Dart paginator (`pagination.dart`) slices an already laid-out flow and
/// threads the flat [FlowBreak] (top-level child + first line / row still to
/// place); [BreakToken] is the full TS model, kept for the reuse gates and
/// tests that reason about resume state ([breakTokensEqual]).
library;

import '../../state/block_id.dart';

/// A resume point in a fragmented flow (TS `BreakToken`).
sealed class BreakToken {
  const BreakToken();
}

/// Resume inside a block container (TS `BlockBreakToken`).
final class BlockBreakToken extends BreakToken {
  /// Index of the next child to lay out in the parent's children.
  final int resumeChildIndex;

  /// The break state of the child at [resumeChildIndex] when it was itself
  /// mid-fragment; `null` lays that child out fresh.
  final BreakToken? resumeChildToken;

  const BlockBreakToken({
    required this.resumeChildIndex,
    this.resumeChildToken,
  });
}

/// Resume inside an inline formatting context (TS `IFCBreakToken`).
final class IfcBreakToken extends BreakToken {
  /// 0-based line index in the paragraph at which to resume.
  final int resumeAtLine;

  /// Cumulative document-flow offset of the paragraph's FIRST line, carried
  /// across fragments so floats are queried at the line's true offset.
  final double paraFlowStart;

  const IfcBreakToken({required this.resumeAtLine, this.paraFlowStart = 0});
}

/// One `rowSpan > 1` cell whose origin is above a table break but whose
/// rectangle extends into the rows resuming on the next fragment (TS
/// `SpanningCellContinuation`).
class SpanningCellContinuation {
  final BlockId cellId;
  final int gridRow;
  final int gridCol;
  final int rowSpan;
  final int colSpan;

  /// The cell interior's break token; `null` for the "empty spanned tail"
  /// (the content fit, but the merged box still spans resumed rows).
  final BreakToken? interiorBreakToken;

  const SpanningCellContinuation({
    required this.cellId,
    required this.gridRow,
    required this.gridCol,
    required this.rowSpan,
    required this.colSpan,
    this.interiorBreakToken,
  });
}

/// Resume inside a table (TS `TableBreakToken`).
final class TableBreakToken extends BreakToken {
  /// 0-based ABSOLUTE row index at which to resume; repeated header rows do
  /// not advance it.
  final int resumeAtRow;

  /// Spanning cells straddling this break; `null` ≡ empty.
  final List<SpanningCellContinuation>? spanningCells;

  const TableBreakToken({required this.resumeAtRow, this.spanningCells});
}

/// Multi-column resume (TS `ColumnBreakToken`).
final class ColumnBreakToken extends BreakToken {
  /// 0-based column index at which to resume distribution.
  final int resumeColumnIndex;

  /// The inner BFC continuation of the column that was mid-fill.
  final BreakToken? resumeChildToken;

  const ColumnBreakToken({
    required this.resumeColumnIndex,
    this.resumeChildToken,
  });
}

/// Unwraps a page-level token to the INNER BFC token carrying its block-axis
/// bookkeeping: a multi-column page's [ColumnBreakToken] yields its
/// `resumeChildToken`; any other token is returned as is (TS
/// `innerBfcToken`).
BreakToken? innerBfcToken(BreakToken? token) =>
    token is ColumnBreakToken ? token.resumeChildToken : token;

/// Structural equality of two break tokens (TS `breakTokensEqual`): the
/// shared predicate the page-reuse gates use to decide whether a fragment's
/// resume state is unchanged. Recurses through block / column child tokens
/// and compares a table's `spanningCells` list (absent ≡ empty).
bool breakTokensEqual(BreakToken? a, BreakToken? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  return switch ((a, b)) {
    (BlockBreakToken a, BlockBreakToken b) =>
      a.resumeChildIndex == b.resumeChildIndex &&
          breakTokensEqual(a.resumeChildToken, b.resumeChildToken),
    (IfcBreakToken a, IfcBreakToken b) =>
      a.resumeAtLine == b.resumeAtLine && a.paraFlowStart == b.paraFlowStart,
    (TableBreakToken a, TableBreakToken b) => a.resumeAtRow == b.resumeAtRow &&
        _spanningCellsEqual(a.spanningCells, b.spanningCells),
    (ColumnBreakToken a, ColumnBreakToken b) =>
      a.resumeColumnIndex == b.resumeColumnIndex &&
          breakTokensEqual(a.resumeChildToken, b.resumeChildToken),
    _ => false,
  };
}

bool _spanningCellsEqual(
  List<SpanningCellContinuation>? a,
  List<SpanningCellContinuation>? b,
) {
  final aa = a ?? const <SpanningCellContinuation>[];
  final bb = b ?? const <SpanningCellContinuation>[];
  if (aa.length != bb.length) return false;
  for (var i = 0; i < aa.length; i++) {
    final ca = aa[i];
    final cb = bb[i];
    if (ca.cellId != cb.cellId ||
        ca.gridRow != cb.gridRow ||
        ca.gridCol != cb.gridCol ||
        ca.rowSpan != cb.rowSpan ||
        ca.colSpan != cb.colSpan ||
        !breakTokensEqual(ca.interiorBreakToken, cb.interiorBreakToken)) {
      return false;
    }
  }
  return true;
}

/// The three break values the block formatting context consumes.
enum NormalizedBreak { auto, page, avoid }

/// Normalizes a CSS `break-*` value (TS `normalizeBreakValue`): `page` /
/// `always` → [NormalizedBreak.page]; `avoid` / `avoid-page` →
/// [NormalizedBreak.avoid]; everything else (recto / verso / left / right /
/// column / region / avoid-column / avoid-region / garbage) →
/// [NormalizedBreak.auto] (no left/right page templates, no regions).
NormalizedBreak normalizeBreakValue(String raw) {
  if (raw == 'page' || raw == 'always') return NormalizedBreak.page;
  if (raw == 'avoid' || raw == 'avoid-page') return NormalizedBreak.avoid;
  return NormalizedBreak.auto;
}
