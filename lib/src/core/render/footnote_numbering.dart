/// Deterministic footnote numbering derived from document-order anchors.
///
/// Delegates to Wave 1's `lib/src/core/footnotes/` (`collectFootnoteAnchors`,
/// `footnoteNumbers`, `formatCounter`) while preserving [buildFootnoteNumberIndex].
library;

import '../footnotes/collect_anchors.dart';
import '../footnotes/format_counter.dart' as fn_counter;
import '../footnotes/numbering.dart';
import '../footnotes/policy.dart';
import '../footnotes/types.dart';
import '../state/block_id.dart';
import '../state/state.dart';

export '../footnotes/collect_anchors.dart'
    show collectFootnoteAnchors, emptyFootnoteAnchors;
export '../footnotes/numbering.dart'
    show footnoteNumbers, footnoteRenumberedBlocks;
export '../footnotes/policy.dart'
    show
        defaultFootnoteNumberingPolicy,
        documentFootnotePolicy,
        isValidFootnoteFormat,
        isValidFootnoteReset;
export '../footnotes/types.dart'
    show
        CounterFormat,
        FootnoteAnchorRef,
        FootnoteNumber,
        FootnoteNumberingPolicy;

/// Format a 1-based footnote counter under [format] (including `'symbol'` cycle).
String formatFootnoteCounter(int value, CounterFormat format) =>
    fn_counter.formatCounter(value, format);

Map<BlockId, String> buildFootnoteNumberIndex(
  State state, {
  String? reset,
  String? format,
  Map<BlockId, int>? pageByBlock,
}) {
  final anchors = collectFootnoteAnchors(state);
  if (anchors.isEmpty) return const <BlockId, String>{};

  final docPolicy = documentFootnotePolicy(state);
  final effectiveReset = isValidFootnoteReset(reset) ? reset! : docPolicy.reset;
  final effectiveFormat =
      isValidFootnoteFormat(format) ? format! : docPolicy.format;

  // `restart-per-page` requires a per-contentBlockId page assignment. If the
  // caller did not provide `pageByBlock` (e.g. pre-pagination render), fall
  // back to `continuous` just like upstream `effectiveRenderPolicy`.
  final canRestartPerPage =
      effectiveReset == 'restart-per-page' && pageByBlock != null;
  final policy = FootnoteNumberingPolicy(
    reset: effectiveReset == 'restart-per-page' && !canRestartPerPage
        ? 'continuous'
        : effectiveReset,
    format: effectiveFormat,
  );

  Map<BlockId, int>? pageAssignment;
  if (canRestartPerPage) {
    pageAssignment = <BlockId, int>{
      for (final a in anchors) a.contentBlockId: pageByBlock[a.blockId] ?? 0,
    };
  }

  final numbered = footnoteNumbers(
    anchors,
    policy,
    pageAssignment: pageAssignment,
  );
  return <BlockId, String>{
    for (final entry in numbered.entries) entry.key: entry.value.formatted,
  };
}
