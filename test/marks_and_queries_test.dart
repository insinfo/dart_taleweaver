import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/state/active_formatting.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/mark_attrs.dart';
import 'package:taleweaver/src/core/state/mark_ranges.dart';
import 'package:taleweaver/src/core/state/one_shot_attrs.dart';
import 'package:taleweaver/src/core/state/ops/apply_attrs.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/paragraph_neighbour.dart';
import 'package:taleweaver/src/core/state/snapshot.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/state/word_count.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

void main() {
  group('marks', () {
    test('markInstanceKey is canonical and typed', () {
      expect(markInstanceKey('mention', {'b': 1, 'a': 2}),
          markInstanceKey('mention', {'a': 2, 'b': 1}));
      expect(markInstanceKey('mention', 'x'), 'mention#"x"');
      expect(markTypeOf('mention#"x"'), 'mention');
      expect(markTypeOf('bold'), 'bold');
    });

    test('built-ins inclusive, link not', () {
      final r = createDefaultAttrRegistry();
      expect(r.isInclusive('bold'), isTrue);
      expect(r.isInclusive('link'), isFalse);
      expect(r.isInclusive('unknown'), isFalse);
      expect(r.isAtomic('bold'), isFalse);
    });

    test('registerMark: atomic, drop, instance keys, markDom', () {
      final r = AttrRegistry();
      registerMark(
        r,
        'mention',
        MarkSpec(
          inclusive: true,
          exclusive: false,
          atomic: true,
          copy: 'drop',
          toDom: (v) => MarkDom(cssClass: 'm', attributes: {'data-id': '$v'}),
        ),
        toStyle: (v, _) => const Style(color: '#00f'),
      );
      expect(r.hasAtomicMarks(), isTrue);
      expect(r.hasCopyDropMarks(), isTrue);
      final key = markInstanceKey('mention', 'u1');
      expect(r.has(key), isTrue);
      expect(r.isAtomic(key), isTrue);
      expect(r.isInclusive(key), isFalse); // atomic never inclusive
      expect(r.dropsOnCopy(key), isTrue);
      expect(r.markDom({key: 'u1'})!.single.attributes, {'data-id': 'u1'});
      expect(r.applyAll({key: 'u1'}).color, '#00f');
      expect(
          () => registerMark(r, 'a#b', const MarkSpec()), throwsArgumentError);
      registerMark(r, 'mention', const MarkSpec());
      expect(r.hasAtomicMarks(), isFalse);
      expect(r.hasCopyDropMarks(), isFalse);
    });

    test('exclusive mark: instance key does not resolve', () {
      final r = AttrRegistry();
      registerMark(r, 'tag', const MarkSpec());
      expect(r.has(markInstanceKey('tag', 1)), isFalse);
    });
  });

  group('overlay snapshot cache & foundation', () {
    test('applyOperation preserves prev snapshot and compacts at depth 64', () {
      var doc = createEmptyDocument(allocator: createTestAllocator('ov'));
      final pId = getBlock(doc, doc.rootId)!.firstChildId!;
      final before = getBlock(doc, pId)!;
      expect(before.inlineContent!.items, isEmpty);

      final res =
          insertText(doc, Position(blockId: pId, offset: 0), 'hi', const {});
      // Superseded doc still sees pre-mutation snapshot via getBlock and peekBlock.
      expect(getBlock(doc, pId)!.inlineContent!.items, isEmpty);
      expect(peekBlock(doc, pId)!.inlineContent!.items, isEmpty);
      expect(
        (getBlock(res.document, pId)!.inlineContent!.items.single as TextItem)
            .text,
        'hi',
      );

      // Push 70 layers to verify depth-64 compaction.
      doc = res.document;
      for (var i = 0; i < 70; i++) {
        doc = insertText(doc, Position(blockId: pId, offset: 0), 'a', const {})
            .document;
      }
      expect(chainDepth(doc.snapshotCache), lessThan(65));
    });

    test('markAttrs & oneShotAttrs & applyAttrsToRange', () {
      var doc = createEmptyDocument(allocator: createTestAllocator('ma'));
      final reg = createDefaultAttrRegistry();
      bindAttrRegistry(doc.doc, reg);
      final pId = getBlock(doc, doc.rootId)!.firstChildId!;
      doc =
          insertText(doc, Position(blockId: pId, offset: 0), 'hello', const {})
              .document;
      doc = applyAttrsToRange(
        doc,
        Span(
          anchor: Position(blockId: pId, offset: 0),
          focus: Position(blockId: pId, offset: 5),
        ),
        {'bold': true, 'link': 'https://example.com'},
      ).document;
      final block = getBlock(doc, pId)!;
      expect(block.markAttrs, {'bold': true}); // link is non-inclusive!
      expect(
        withoutOneShotAttrs(
            {'listCounterOverride': 5, 'textAlign': 'center'}, doc.doc),
        {'textAlign': 'center'},
      );
    });

    test('paragraphNeighbour crosses section boundaries and topLevelBlockIds',
        () {
      final doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          ContainerBlockNode(type: 'section', children: [
            LeafBlockNode(
              type: 'paragraph',
              inlineContent: const InlineContent([TextItem(text: 'A')]),
            ),
          ]),
          ContainerBlockNode(type: 'section', children: [
            LeafBlockNode(
              type: 'paragraph',
              inlineContent: const InlineContent([TextItem(text: 'B')]),
            ),
          ]),
        ]),
        const {},
        createTestAllocator('sec'),
      );
      final tops = topLevelBlockIds(doc);
      expect(tops, hasLength(2));
      final a = getBlock(doc, tops[0])!;
      final b = getBlock(doc, tops[1])!;
      final afterA = blockAfter(doc, a)!;
      expect(afterA.block.id, b.id);
      expect(afterA.sectionBreak, isNotNull);
      final beforeB = blockBefore(doc, b)!;
      expect(beforeB.block.id, a.id);
      expect(beforeB.sectionBreak, afterA.sectionBreak);
    });
  });

  group('queries: mark_ranges, active_formatting, word_count', () {
    test('getMarkRanges groups adjacent items and spans non-exclusive keys',
        () {
      final k1 = markInstanceKey('tag', 'a');
      final doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([
              TextItem(text: 'he', attrs: {'bold': true, k1: 'a'}),
              const EmbedItem(
                  embedType: 'comment-start', properties: {'commentId': 'c1'}),
              TextItem(
                  text: 'llo', attrs: {'bold': true, 'italic': true, k1: 'a'}),
              const TextItem(text: ' world'),
            ]),
          ),
        ]),
        const {},
        createTestAllocator('mr'),
      );
      final boldRanges = getMarkRanges(doc, 'bold');
      expect(boldRanges, hasLength(1));
      expect(boldRanges.single.from.offset, 0);
      expect(boldRanges.single.to.offset, 6); // 2 + 1 marker + 3
      final tagRanges = getMarkRanges(doc, 'tag');
      expect(tagRanges, hasLength(1));
      expect(tagRanges.single.value, 'a');
    });

    test('getActiveFormatting collapsed, storedAttrs, and mixed ranges', () {
      final doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'heading',
            attrs: const {'level': 2, 'textAlign': 'center'},
            inlineContent: const InlineContent([
              TextItem(text: 'ab', attrs: {'bold': true, 'color': '#111'}),
              TextItem(text: 'cd', attrs: {'color': '#222'}),
            ]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'ef')]),
          ),
        ]),
        const {},
        createTestAllocator('af'),
      );
      final ids = topLevelBlockIds(doc);
      final collapsed = getActiveFormatting(
        doc,
        Span(
          anchor: Position(blockId: ids[0], offset: 1),
          focus: Position(blockId: ids[0], offset: 1),
        ),
      );
      expect(collapsed.bold, isTrue);
      expect(collapsed.color, '#111');
      expect(collapsed.blockType, 'heading');
      expect(collapsed.headingLevel, 2);
      expect(collapsed.textAlign, 'center');

      final withStored = getActiveFormatting(
        doc,
        Span(
          anchor: Position(blockId: ids[0], offset: 1),
          focus: Position(blockId: ids[0], offset: 1),
        ),
        storedAttrs: const {'italic': true},
      );
      expect(withStored.bold, isFalse);
      expect(withStored.italic, isTrue);

      final range = getActiveFormatting(
        doc,
        Span(
          anchor: Position(blockId: ids[0], offset: 0),
          focus: Position(blockId: ids[1], offset: 2),
        ),
      );
      expect(range.bold, mixedFormatting);
      expect(range.color, mixedFormatting);
      expect(range.blockType, mixedFormatting);
    });

    test('getWordCount and getSelectionWordCount with suggestionView', () {
      final doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              TextItem(text: 'hello '),
              TextItem(
                text: 'old',
                attrs: {deletionSuggestionAttr: 's1'},
              ),
              TextItem(
                text: 'new',
                attrs: {insertionSuggestionAttr: 's2'},
              ),
            ]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'world')]),
          ),
        ]),
        const {},
        createTestAllocator('wc'),
      );
      final total = getWordCount(doc);
      expect(total.words, 3); // "hello", "oldnew", "world"
      final finalView = getWordCount(
        doc,
        const WordCountOptions(suggestionView: SuggestionView.finalView),
      );
      expect(finalView.words, 3); // "hello", "new", "world"
      expect(finalView.characters, 14); // "hello new" (9) + "world" (5)

      final ids = topLevelBlockIds(doc);
      final selCount = getSelectionWordCount(
        doc,
        Span(
          anchor: Position(blockId: ids[0], offset: 0),
          focus: Position(blockId: ids[1], offset: 5),
        ),
        SuggestionView.originalView,
      );
      expect(selCount.words, 3); // "hello", "old", "world"
      expect(selCount.characters, 15); // "hello old\nworld"
    });
  });
}
