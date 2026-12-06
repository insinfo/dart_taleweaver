/// Endnotes: footnote-anchor embeds tagged `noteKind: 'endnote'`.
///
/// An endnote shares the footnote storage model (an inline
/// `footnote-anchor` embed whose `contentBlockId` names a `footnote-body`
/// root in `embedContents`), so copy/paste, undo, HTML/JSON/binary
/// serialization and the call-marker rendering work unchanged. The
/// `noteKind` property moves the note out of the per-page footnote flow:
/// endnotes are numbered on their own (root `endnoteNumberingFormat`,
/// default `lower-roman`, like Word) and placed after the last block of the
/// document (or of each section with root `endnotePlacement:
/// 'section-end'`).
library;

import '../state/block.dart';
import '../state/block_id.dart';
import '../state/block_traversal.dart';
import '../state/inline_content.dart';
import '../state/ops/insert_footnote.dart' show footnoteAnchorEmbedType;
import '../state/state.dart';
import 'format_counter.dart';
import 'policy.dart' show isValidFootnoteFormat;
import 'types.dart';

/// `properties.noteKind` value of an endnote anchor.
const String endnoteNoteKind = 'endnote';

/// `endnotePlacement` values.
const String endnotePlacementDocument = 'document-end';
const String endnotePlacementSection = 'section-end';

/// Default endnote counter style (Word: i, ii, iii).
const String defaultEndnoteFormat = 'lower-roman';

/// Whether [item] is an endnote call marker.
bool isEndnoteAnchor(InlineItem item) =>
    item is EmbedItem &&
    item.embedType == footnoteAnchorEmbedType &&
    item.properties['noteKind'] == endnoteNoteKind;

/// Whether [item] is a (foot- or end-) note call marker.
bool isNoteAnchor(InlineItem item) =>
    item is EmbedItem && item.embedType == footnoteAnchorEmbedType;

/// The endnote counter style of [state] (root `endnoteNumberingFormat`).
String endnoteNumberingFormat(State state) {
  final raw = getBlock(state, state.rootId)?.attrs['endnoteNumberingFormat'];
  return isValidFootnoteFormat(raw) ? raw as String : defaultEndnoteFormat;
}

/// Where endnotes are collected (root `endnotePlacement`).
String endnotePlacement(State state) {
  final raw = getBlock(state, state.rootId)?.attrs['endnotePlacement'];
  return raw == endnotePlacementSection
      ? endnotePlacementSection
      : endnotePlacementDocument;
}

/// Every endnote anchor of the main document, in document order.
List<FootnoteAnchorRef> collectEndnoteAnchors(State state) {
  if (!docHasFootnotes(state)) return const [];
  final refs = <FootnoteAnchorRef>[];
  Block? current = getBlock(state, state.rootId);
  while (current != null) {
    final content = current.inlineContent;
    if (content != null) {
      for (final item in content.items) {
        if (!isEndnoteAnchor(item)) continue;
        final raw = (item as EmbedItem).properties['contentBlockId'];
        if (raw is! String) continue;
        refs.add(FootnoteAnchorRef(
          contentBlockId: BlockId(raw),
          blockId: current.id,
          sectionId: _sectionOf(state, current),
        ));
      }
    }
    current = nextBlockInDocOrder(state, current);
  }
  return refs;
}

BlockId? _sectionOf(State state, Block block) {
  for (final ancestor in ancestorChain(state, block)) {
    if (ancestor.type == 'section') return ancestor.id;
  }
  return null;
}

/// Endnote numbers keyed by body root (continuous through the document).
Map<BlockId, FootnoteNumber> endnoteNumbers(State state,
    [List<FootnoteAnchorRef>? anchors]) {
  final refs = anchors ?? collectEndnoteAnchors(state);
  if (refs.isEmpty) return const {};
  final format = endnoteNumberingFormat(state);
  final out = <BlockId, FootnoteNumber>{};
  var n = 0;
  for (final ref in refs) {
    n++;
    out[ref.contentBlockId] =
        FootnoteNumber(value: n, formatted: formatCounter(n, format));
  }
  return out;
}

/// One rendered endnote entry: its body root and display number.
class EndnoteEntry {
  final BlockId contentBlockId;
  final BlockId hostBlockId;
  final BlockId? sectionId;
  final String number;

  const EndnoteEntry({
    required this.contentBlockId,
    required this.hostBlockId,
    required this.sectionId,
    required this.number,
  });
}

/// The endnotes of [state] with their display numbers, in document order.
List<EndnoteEntry> endnoteEntries(State state) {
  final anchors = collectEndnoteAnchors(state);
  if (anchors.isEmpty) return const [];
  final numbers = endnoteNumbers(state, anchors);
  return [
    for (final a in anchors)
      if (getEmbedContent(state, a.contentBlockId) != null)
        EndnoteEntry(
          contentBlockId: a.contentBlockId,
          hostBlockId: a.blockId,
          sectionId: a.sectionId,
          number: numbers[a.contentBlockId]?.formatted ?? '?',
        ),
  ];
}
