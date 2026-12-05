/// Active inline + block formatting query at a selection.
///
/// Port of `active-formatting.ts`.
library;

import 'attrs.dart';
import 'block.dart';
import 'block_position.dart';
import 'inline_content.dart';
import 'span_iteration.dart';
import 'state.dart';

/// Sentinel string returned when a property has multiple differing values
/// across a range selection.
const String mixedFormatting = 'mixed';

/// The active inline + block formatting at a selection.
///
/// Each field is either:
/// - a concrete value (uniform across the selection),
/// - [mixedFormatting] (`'mixed'`), or
/// - the unset sentinel (`false` for toggles, `null` for values).
class ActiveFormatting {
  final Object bold; // bool | 'mixed'
  final Object italic; // bool | 'mixed'
  final Object underline; // bool | 'mixed'
  final Object strikethrough; // bool | 'mixed'
  final Object? link; // String | null | 'mixed'
  final Object? color; // String | null | 'mixed'
  final Object? backgroundColor; // String | null | 'mixed'
  final Object? fontSize; // num | null | 'mixed'
  final Object? fontFamily; // String | null | 'mixed'
  final Object? textTransform; // String | null | 'mixed'
  final String blockType; // String | 'mixed'
  final Object? headingLevel; // int | num | null | 'mixed'
  final Object? textAlign; // 'start'|'center'|'end'|'justify' | null | 'mixed'
  final Object? lineHeight; // num | null | 'mixed'
  final Object? marginInlineStart; // num | null | 'mixed'
  final Object? marginBlockStart; // num | null | 'mixed'
  final Object? marginBlockEnd; // num | null | 'mixed'

  const ActiveFormatting({
    required this.bold,
    required this.italic,
    required this.underline,
    required this.strikethrough,
    required this.link,
    required this.color,
    required this.backgroundColor,
    required this.fontSize,
    required this.fontFamily,
    required this.textTransform,
    required this.blockType,
    required this.headingLevel,
    required this.textAlign,
    required this.lineHeight,
    required this.marginInlineStart,
    required this.marginBlockStart,
    required this.marginBlockEnd,
  });
}

final Object _unseen = Object();

/// Compute the active inline + block formatting at [selection] over [document].
///
/// When [storedAttrs] is provided at a collapsed caret, it supplies the inline
/// formatting (reflecting pending typing attrs).
ActiveFormatting getActiveFormatting(
  Document document,
  Span selection, {
  ReadonlyAttrs? storedAttrs,
}) {
  final collapsed = selection.anchor == selection.focus;

  final List<TextItem> inlineItems;
  if (collapsed) {
    inlineItems = storedAttrs != null
        ? [TextItem(text: '', attrs: storedAttrs)]
        : _cursorTextItem(document, selection);
  } else {
    inlineItems = _spanTextItems(document, selection);
  }

  final leafBlocks = collapsed
      ? _collapsedLeafBlocks(document, selection)
      : _rangeLeafBlocks(document, selection);

  return ActiveFormatting(
    bold: _toggleOf(inlineItems, 'bold'),
    italic: _toggleOf(inlineItems, 'italic'),
    underline: _toggleOf(inlineItems, 'underline'),
    strikethrough: _toggleOf(inlineItems, 'strikethrough'),
    link: _asStringOrNull(_inlineValueOf(inlineItems, 'link')),
    color: _asStringOrNull(_inlineValueOf(inlineItems, 'color')),
    backgroundColor:
        _asStringOrNull(_inlineValueOf(inlineItems, 'backgroundColor')),
    fontSize: _asNumberOrNull(_inlineValueOf(inlineItems, 'fontSize')),
    fontFamily: _asStringOrNull(_inlineValueOf(inlineItems, 'fontFamily')),
    textTransform:
        _asTextTransformOrNull(_inlineValueOf(inlineItems, 'textTransform')),
    blockType: _blockTypeOf(document, selection, leafBlocks),
    headingLevel: _asNumberOrNull(_blockAttrCommon(leafBlocks, 'level')),
    textAlign: _asTextAlignOrNull(_blockAttrCommon(leafBlocks, 'textAlign')),
    lineHeight: _asNumberOrNull(_blockAttrCommon(leafBlocks, 'lineHeight')),
    marginInlineStart:
        _asNumberOrNull(_blockAttrCommon(leafBlocks, 'marginInlineStart')),
    marginBlockStart:
        _asNumberOrNull(_blockAttrCommon(leafBlocks, 'marginBlockStart')),
    marginBlockEnd:
        _asNumberOrNull(_blockAttrCommon(leafBlocks, 'marginBlockEnd')),
  );
}

List<TextItem> _cursorTextItem(Document document, Span selection) {
  final block = resolveBlock(document, selection.focus.blockId)?.block;
  if (block == null || block.inlineContent == null) return const [];
  final offset = selection.focus.offset;
  var cursor = 0;
  for (final item in block.inlineContent!.items) {
    final len = item is TextItem ? item.text.length : 1;
    final itemEnd = cursor + len;
    if (offset == 0 && cursor == 0) {
      return item is TextItem ? [item] : const [];
    }
    if (offset > cursor && offset <= itemEnd) {
      return item is TextItem ? [item] : const [];
    }
    cursor = itemEnd;
  }
  return const [];
}

List<TextItem> _spanTextItems(Document document, Span selection) {
  final out = <TextItem>[];
  for (final seg in iterateSpan(document, selection)) {
    final content = seg.block.inlineContent;
    if (content == null) continue;
    var cursor = 0;
    for (final item in content.items) {
      final len = item is TextItem ? item.text.length : 1;
      final itemStart = cursor;
      final itemEnd = cursor + len;
      cursor = itemEnd;
      if (itemEnd <= seg.rangeStart) continue;
      if (itemStart >= seg.rangeEnd) break;
      if (item is TextItem) out.add(item);
    }
  }
  return out;
}

Object _toggleOf(List<TextItem> items, String attrKey) {
  if (items.isEmpty) return false;
  var sawTrue = false;
  var sawFalse = false;
  for (final item in items) {
    final v = item.attrs[attrKey];
    final truthy = v != null && v != false && v != 0 && v != '';
    if (truthy) {
      sawTrue = true;
    } else {
      sawFalse = true;
    }
    if (sawTrue && sawFalse) return mixedFormatting;
  }
  return sawTrue;
}

Object? _inlineValueOf(List<TextItem> items, String attrKey) {
  Object? common = _unseen;
  for (final item in items) {
    final value = item.attrs[attrKey];
    if (identical(common, _unseen)) {
      common = value;
    } else if (common != value) {
      return mixedFormatting;
    }
  }
  return identical(common, _unseen) ? null : common;
}

List<Block> _collapsedLeafBlocks(Document document, Span selection) {
  final block = resolveBlock(document, selection.focus.blockId)?.block;
  if (block == null || block.inlineContent == null) return const [];
  return [block];
}

List<Block> _rangeLeafBlocks(Document document, Span selection) {
  final out = <Block>[];
  for (final block in iterateBlocksInSpan(document, selection)) {
    if (block.inlineContent != null) out.add(block);
  }
  return out;
}

String _blockTypeOf(
  Document document,
  Span selection,
  List<Block> leafBlocks,
) {
  if (leafBlocks.isEmpty) {
    final focusBlock = resolveBlock(document, selection.focus.blockId)?.block;
    return focusBlock?.type ?? 'paragraph';
  }
  String? common;
  for (final block in leafBlocks) {
    if (common == null) {
      common = block.type;
    } else if (common != block.type) {
      return mixedFormatting;
    }
  }
  return common ?? 'paragraph';
}

Object? _blockAttrCommon(List<Block> leafBlocks, String attrKey) {
  Object? common = _unseen;
  for (final block in leafBlocks) {
    final value = block.attrs[attrKey];
    if (identical(common, _unseen)) {
      common = value;
    } else if (common != value) {
      return mixedFormatting;
    }
  }
  return identical(common, _unseen) ? null : common;
}

Object? _asNumberOrNull(Object? value) {
  if (value == mixedFormatting) return mixedFormatting;
  return value is num && value.isFinite ? value : null;
}

Object? _asStringOrNull(Object? value) {
  if (value == mixedFormatting) return mixedFormatting;
  return value is String ? value : null;
}

Object? _asTextTransformOrNull(Object? value) {
  if (value == mixedFormatting) return mixedFormatting;
  if (value == 'none' ||
      value == 'capitalize' ||
      value == 'uppercase' ||
      value == 'lowercase') {
    return value;
  }
  return null;
}

Object? _asTextAlignOrNull(Object? value) {
  if (value == mixedFormatting) return mixedFormatting;
  if (value == 'start' ||
      value == 'center' ||
      value == 'end' ||
      value == 'justify') {
    return value;
  }
  return null;
}
