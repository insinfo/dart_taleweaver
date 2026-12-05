/// Insert a soft line break (`hard-break` embed) at a position.
///
/// Port of `ops/insert-line-break.ts`.
library;

import '../block_id.dart';
import '../block_position.dart';
import '../block_schema.dart';
import '../inline_content.dart';
import '../state.dart';
import '../tw_doc.dart';

/// Insert a soft line break (`hard-break` embed) at [position].
OperationResult insertLineBreak(Document document, Position position) {
  final resolved = resolveBlock(document, position.blockId);
  if (resolved == null) {
    throw StateError('insertLineBreak: block "${position.blockId}" not found');
  }
  final block = resolved.block;
  if (block.inlineContent == null) {
    throw StateError(
        'insertLineBreak: block "${position.blockId}" is not a leaf');
  }
  final len = inlineContentLength(block.inlineContent!);
  if (position.offset < 0 || position.offset > len) {
    throw RangeError(
        'insertLineBreak: offset ${position.offset} out of range [0, $len]');
  }
  const embed = EmbedItem(
    embedType: hardBreakEmbedType,
    attrs: {},
    properties: {},
  );
  return applyOperation(document, (doc) {
    final map = _mapFor(doc, position.blockId, resolved.kind);
    if (map == null) return;
    final content =
        map[BlockFields.inlineContent] as InlineContent? ?? InlineContent.empty;
    final (left, right) = splitInlineContentAtOffset(content, position.offset);
    map[BlockFields.inlineContent] =
        InlineContent(mergeAdjacentTextItems([...left, embed, ...right]));
    doc.markDirty(position.blockId.value);
  });
}

Map<String, dynamic>? _mapFor(TwDoc doc, BlockId id, ResolvedBlockKind kind) {
  switch (kind) {
    case ResolvedBlockKind.main:
      return doc.getBlockMap(id.value);
    case ResolvedBlockKind.embed:
      return doc.getEmbedContentMap(id.value);
    case ResolvedBlockKind.template:
      return doc.getTemplateContentMap(id.value);
  }
}
