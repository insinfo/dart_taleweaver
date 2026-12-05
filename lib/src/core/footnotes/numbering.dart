/// Footnote numbering engine (port of `footnotes/numbering.ts`).
library;

import '../state/block_id.dart';
import 'format_counter.dart';
import 'types.dart';

/// Compute footnote numbers for [anchors] (document order) under [policy],
/// keyed by `contentBlockId`.
///
/// `restart-per-page` requires [pageAssignment] (contentBlockId → page index);
/// throws [StateError] if absent or if an anchor is missing from it.
Map<BlockId, FootnoteNumber> footnoteNumbers(
  List<FootnoteAnchorRef> anchors,
  FootnoteNumberingPolicy policy, {
  Map<BlockId, int>? pageAssignment,
}) {
  final result = <BlockId, FootnoteNumber>{};
  switch (policy.reset) {
    case 'restart-per-section':
      var counter = 0;
      var started = false;
      BlockId? scope;
      for (final a in anchors) {
        if (!started || a.sectionId != scope) {
          started = true;
          scope = a.sectionId;
          counter = 0;
        }
        counter++;
        result[a.contentBlockId] = _make(counter, policy);
      }
    case 'restart-per-page':
      if (pageAssignment == null) {
        throw StateError(
            'footnoteNumbers: restart-per-page requires pageAssignment');
      }
      var counter = 0;
      int? currentPage;
      for (final a in anchors) {
        final page = pageAssignment[a.contentBlockId];
        if (page == null) {
          throw StateError(
              'footnoteNumbers: restart-per-page anchor "${a.contentBlockId.value}" is missing from pageAssignment');
        }
        if (page != currentPage) {
          currentPage = page;
          counter = 0;
        }
        counter++;
        result[a.contentBlockId] = _make(counter, policy);
      }
    default:
      var counter = 0;
      for (final a in anchors) {
        counter++;
        result[a.contentBlockId] = _make(counter, policy);
      }
  }
  return result;
}

FootnoteNumber _make(int value, FootnoteNumberingPolicy policy) =>
    FootnoteNumber(
        value: value, formatted: formatCounter(value, policy.format));

/// Host blocks whose anchor's formatted number differs between the maps.
Set<BlockId> footnoteRenumberedBlocks(
  List<FootnoteAnchorRef> anchors,
  Map<BlockId, FootnoteNumber> fnNumbers,
  Map<BlockId, FootnoteNumber> prevFnNumbers,
) {
  final out = <BlockId>{};
  for (final a in anchors) {
    final now = fnNumbers[a.contentBlockId]?.formatted;
    final before = prevFnNumbers[a.contentBlockId]?.formatted;
    if (now != before) out.add(a.blockId);
  }
  return out;
}
