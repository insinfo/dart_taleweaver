import 'package:test/test.dart';
import 'package:taleweaver/src/core/digital/rich_clipboard.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/serialize/html_node.dart';
import 'package:taleweaver/src/core/state/state.dart';

State _docWithParagraphs(List<List<InlineItem>> paragraphs, IdAllocator alloc) {
  return buildDocumentFromTree(
    ContainerBlockNode(
      type: 'document',
      attrs: const {},
      children: [
        for (final items in paragraphs)
          LeafBlockNode(
            type: 'paragraph',
            attrs: const {},
            inlineContent: InlineContent(items),
          ),
      ],
    ),
    const {},
    alloc,
  );
}

void main() {
  group('3-flavor rich clipboard', () {
    test('buildClipboardPayload produces text/plain, text/html, and clip', () {
      final alloc = createTestAllocator('cp');
      final state = _docWithParagraphs([
        const [
          TextItem(text: 'Hello '),
          TextItem(text: 'world', attrs: {'bold': true, 'fontSize': 18}),
        ],
      ], alloc);
      final p = iterateLeafBlocksInDocumentOrder(state).first;
      final selection = Selection(
        anchor: Position(blockId: p.id, offset: 0),
        focus: Position(blockId: p.id, offset: 11),
      );

      final payload = buildClipboardPayload(state, selection, allocator: alloc);
      expect(payload.plainText, 'Hello world');
      expect(payload.html, contains('<strong>world</strong>'));
      expect(payload.clip, isNotEmpty);
    });

    test('applyRichPaste prefers clip over html and plain text (lossless)', () {
      final alloc = createTestAllocator('clip');
      final source = _docWithParagraphs([
        const [
          TextItem(
            text: 'styled',
            attrs: {'bold': true, 'fontSize': 22, 'color': '#123456'},
          ),
        ],
      ], alloc);
      final srcBlock = iterateLeafBlocksInDocumentOrder(source).first;
      final payload = buildClipboardPayload(
        source,
        Selection(
          anchor: Position(blockId: srcBlock.id, offset: 0),
          focus: Position(blockId: srcBlock.id, offset: 6),
        ),
        allocator: alloc,
      );

      final target = _docWithParagraphs([
        const [TextItem(text: 'AB')],
      ], alloc);
      final targetBlock = iterateLeafBlocksInDocumentOrder(target).first;

      final res = applyRichPaste(
        target,
        Selection(
          anchor: Position(blockId: targetBlock.id, offset: 1),
          focus: Position(blockId: targetBlock.id, offset: 1),
        ),
        text: 'wrong plain',
        html: '<p><em>wrong html</em></p>',
        clip: payload.clip,
        allocator: alloc,
      );

      expect(res.source, RichPasteSource.clip);
      final updated = getBlock(res.state, targetBlock.id)!;
      final styledItem = updated.inlineContent!.items
          .whereType<TextItem>()
          .firstWhere((t) => t.text == 'styled');
      expect(styledItem.attrs['bold'], isTrue);
      expect(styledItem.attrs['fontSize'], 22);
      expect(styledItem.attrs['color'], '#123456');
      expect(res.selection.anchor, res.selection.focus);
      expect(res.selection.focus.offset, 7); // 'A' (1) + 'styled' (6)
    });

    test('applyRichPaste uses html when clip is absent or malformed', () {
      final alloc = createTestAllocator('html');
      final target = _docWithParagraphs([
        const [TextItem(text: 'Start ')],
      ], alloc);
      final targetBlock = iterateLeafBlocksInDocumentOrder(target).first;

      final res = applyRichPaste(
        target,
        Selection(
          anchor: Position(blockId: targetBlock.id, offset: 6),
          focus: Position(blockId: targetBlock.id, offset: 6),
        ),
        text: 'plain fallback',
        html: '<p><strong>rich</strong> text</p>',
        clip: '!!!not-valid-base64-clip!!!',
        allocator: alloc,
      );

      expect(res.source, RichPasteSource.html);
      final updated = getBlock(res.state, targetBlock.id)!;
      final texts = updated.inlineContent!.items.whereType<TextItem>().toList();
      expect(texts.any((t) => t.text == 'rich' && t.attrs['bold'] == true),
          isTrue);
      expect(texts.map((t) => t.text).join(), 'Start rich text');
    });

    test('applyRichPaste falls back to plain text when html parser throws', () {
      final alloc = createTestAllocator('fb');
      final target = _docWithParagraphs([
        const [TextItem(text: 'Hello ')],
      ], alloc);
      final targetBlock = iterateLeafBlocksInDocumentOrder(target).first;

      HtmlNode brokenParser(String _) => throw FormatException('bad html');

      final res = applyRichPaste(
        target,
        Selection(
          anchor: Position(blockId: targetBlock.id, offset: 6),
          focus: Position(blockId: targetBlock.id, offset: 6),
        ),
        text: 'line1\r\nline2',
        html: '<p>ignored</p>',
        clip: 'not-a-clip',
        allocator: alloc,
        htmlParser: brokenParser,
      );

      expect(res.source, RichPasteSource.plainText);
      final leaves = iterateLeafBlocksInDocumentOrder(res.state).toList();
      expect(leaves, hasLength(2));
      expect(
        leaves[0]
            .inlineContent!
            .items
            .whereType<TextItem>()
            .map((t) => t.text)
            .join(),
        'Hello line1',
      );
      expect(
        leaves[1]
            .inlineContent!
            .items
            .whereType<TextItem>()
            .map((t) => t.text)
            .join(),
        'line2',
      );
      expect(res.selection.focus.blockId, leaves[1].id);
      expect(res.selection.focus.offset, 5);
    });

    test('applyRichPaste replaces non-collapsed selection', () {
      final alloc = createTestAllocator('rep');
      final target = _docWithParagraphs([
        const [TextItem(text: 'Hello world')],
      ], alloc);
      final p = iterateLeafBlocksInDocumentOrder(target).first;

      final res = applyRichPaste(
        target,
        Selection(
          anchor: Position(blockId: p.id, offset: 6),
          focus: Position(blockId: p.id, offset: 11),
        ),
        html: '<p><em>Dart</em></p>',
        allocator: alloc,
      );

      expect(res.source, RichPasteSource.html);
      final updated = getBlock(res.state, p.id)!;
      expect(
        updated.inlineContent!.items
            .whereType<TextItem>()
            .map((t) => t.text)
            .join(),
        'Hello Dart',
      );
      expect(res.selection.focus.offset, 10);
    });

    test('applyRichPaste returns none when all flavors are empty', () {
      final alloc = createTestAllocator('empty');
      final target = _docWithParagraphs([
        const [TextItem(text: 'Keep')],
      ], alloc);
      final p = iterateLeafBlocksInDocumentOrder(target).first;
      final sel = Selection(
        anchor: Position(blockId: p.id, offset: 2),
        focus: Position(blockId: p.id, offset: 2),
      );

      final res = applyRichPaste(target, sel, text: '', html: '', clip: '');
      expect(res.source, RichPasteSource.none);
      expect(identical(res.state, target), isTrue);
      expect(res.selection, sel);
    });
  });
}
