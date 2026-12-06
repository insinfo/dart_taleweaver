// Port of `packages/core/src/state/build-document-from-blocks.test.ts` and
// `build-document-from-tree.test.ts`.
//
// Accepted divergences: TwDoc instead of a Y.Doc (the Yjs `registry` /
// `tree` entries are asserted via the TwDoc's per-tree maps) and no implicit
// final section (top-level blocks are the root's own children).
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const _b = BlockId.new;

Block block(
  String id,
  String type, {
  String? parentId,
  String? firstChildId,
  String? lastChildId,
}) =>
    buildBlock(
      id: id,
      type: type,
      parentId: parentId,
      firstChildId: firstChildId,
      lastChildId: lastChildId,
      inlineContent: type == 'document' ? null : inlineContent(const []),
    );

Block requireBlock(State d, BlockId id) {
  final b = getBlock(d, id);
  if (b == null) throw StateError('expected block $id to exist');
  return b;
}

/// The block that holds the document's top-level blocks — the root itself
/// here (upstream: the root's final section).
Block topOf(State d) => requireBlock(d, d.rootId);

Map<String, dynamic> _listDefShape(ListDef d) => {
      'levels': [
        for (final l in d.levels)
          {'style': l.style, 'start': l.start, 'restart': l.restart}
      ]
    };

void main() {
  group('buildDocumentFromBlocks', () {
    test('materializes main-tree blocks into the blocks map', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        block('doc', 'document', firstChildId: 'p', lastChildId: 'p'),
        block('p', 'paragraph', parentId: 'doc'),
      ]);
      expect(document.rootId, 'doc');
      final doc = getBlock(document, _b('doc'));
      final p = getBlock(document, _b('p'));
      expect(doc?.type, 'document');
      expect(p?.type, 'paragraph');
      // (No implicit final section: the root parents the top-level blocks.)
      expect(p?.parentId, 'doc');
      expect(doc?.firstChildId, 'p');
    });

    test('materializes embed-content blocks into the embedContents map', () {
      final document = buildDocument(
        rootId: 'doc',
        blocks: [block('doc', 'document')],
        embedContents: [block('fn-1', 'paragraph')],
      );
      expect(getEmbedContent(document, _b('fn-1'))?.type, 'paragraph');
      expect(getBlock(document, _b('fn-1')), isNull);
    });

    test('materializes template-content blocks into the templateContents map',
        () {
      final document = buildDocument(
        rootId: 'doc',
        blocks: [block('doc', 'document')],
        templateContents: [block('tmpl-1', 'paragraph')],
      );
      expect(getTemplateContent(document, _b('tmpl-1'))?.type, 'paragraph');
      expect(resolveBlock(document, _b('tmpl-1'))?.kind,
          ResolvedBlockKind.template);
      expect(getBlock(document, _b('tmpl-1')), isNull);
      expect(getEmbedContent(document, _b('tmpl-1')), isNull);
    });

    test('returns a state with no embedContents when none are passed', () {
      final document =
          buildDocument(rootId: 'doc', blocks: [block('doc', 'document')]);
      expect(getEmbedContent(document, _b('anything')), isNull);
    });

    test('returns a state with no templateContents when none are passed', () {
      final document =
          buildDocument(rootId: 'doc', blocks: [block('doc', 'document')]);
      expect(document.doc.templateContents, isEmpty);
    });

    test(
        'materializes listDefs, comments, and suggestions alongside all three '
        'block trees (whole-doc, id-preserving)', () {
      const listDef = ListDef(levels: [
        ListLevelConfig(style: 'decimal', start: 1, restart: 'never'),
      ]);
      const comment = CommentRecord(
        id: CommentId('comment-1'),
        author: 'alice',
        body: 'needs a citation',
        createdAt: 1000,
        replies: [
          CommentReply(id: 'r1', author: 'bob', body: 'agreed', createdAt: 2000)
        ],
        resolved: false,
      );
      const suggestion = SuggestionRecord(
        id: SuggestionId('sugg-1'),
        kind: 'insertion',
        author: 'carol',
        createdAt: 3000,
      );

      final document = buildDocument(
        rootId: 'doc',
        blocks: [
          block('doc', 'document', firstChildId: 'p', lastChildId: 'p'),
          block('p', 'paragraph', parentId: 'doc'),
        ],
        embedContents: [
          block('fn-root', 'container',
              firstChildId: 'fn-p', lastChildId: 'fn-p'),
          block('fn-p', 'paragraph', parentId: 'fn-root'),
        ],
        templateContents: [
          block('tmpl-root', 'container',
              firstChildId: 'tmpl-p', lastChildId: 'tmpl-p'),
          block('tmpl-p', 'paragraph', parentId: 'tmpl-root'),
        ],
        listDefs: {'list-1': listDef},
        comments: [comment],
        suggestions: [suggestion],
      );

      expect(getBlock(document, _b('p'))?.type, 'paragraph');
      expect(getEmbedContent(document, _b('fn-root'))?.type, 'container');
      expect(getEmbedContent(document, _b('fn-p'))?.parentId, 'fn-root');
      expect(getTemplateContent(document, _b('tmpl-root'))?.type, 'container');
      expect(getTemplateContent(document, _b('tmpl-p'))?.parentId, 'tmpl-root');

      expect(_listDefShape(getListDefsForDocument(document)['list-1']!),
          _listDefShape(listDef));

      final comments = getComments(document);
      expect(comments, hasLength(1));
      expect(comments[0].id, const CommentId('comment-1'));
      expect(comments[0].author, 'alice');
      expect(comments[0].body, 'needs a citation');
      expect(comments[0].resolved, isFalse);
      expect([
        for (final r in comments[0].replies) r.toJson()
      ], [
        {'id': 'r1', 'author': 'bob', 'body': 'agreed', 'createdAt': 2000}
      ]);

      final sugg =
          readSuggestionRecord(document.doc, const SuggestionId('sugg-1'));
      expect(sugg?.id, const SuggestionId('sugg-1'));
      expect(sugg?.kind, 'insertion');
      expect(sugg?.author, 'carol');
      expect(sugg?.createdAt, 3000);
    });
  });

  // ---- build-document-from-tree.test.ts ----
  group('buildDocumentFromTree', () {
    InlineContent empty() => const InlineContent([]);

    test('lowers a document with a single paragraph leaf, deriving links', () {
      final document = buildDocumentFromTree(
        const ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
              type: 'paragraph',
              inlineContent: InlineContent([TextItem(text: 'hello')])),
        ]),
        const {},
        createTestAllocator(),
      );
      final rootBlock = requireBlock(document, document.rootId);
      expect(rootBlock.type, 'document');
      expect(rootBlock.parentId, isNull);
      expect(rootBlock.prevSiblingId, isNull);
      expect(rootBlock.nextSiblingId, isNull);
      expect(rootBlock.inlineContent, isNull);
      expect(rootBlock.firstChildId, isNotNull);
      expect(rootBlock.firstChildId, rootBlock.lastChildId);

      final para = requireBlock(document, rootBlock.firstChildId!);
      expect(para.type, 'paragraph');
      expect(para.parentId, rootBlock.id);
      expect(para.prevSiblingId, isNull);
      expect(para.nextSiblingId, isNull);
      expect(para.firstChildId, isNull);
      expect(para.lastChildId, isNull);
      expect(para.inlineContent!.items.single, isA<TextItem>());
      expect((para.inlineContent!.items.single as TextItem).text, 'hello');
      expect(para.inlineContent!.items.single.attrs, isEmpty);
    });

    test('derives sibling links across multiple children', () {
      final document = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          for (var i = 0; i < 3; i++)
            LeafBlockNode(type: 'paragraph', inlineContent: empty()),
        ]),
        const {},
        createTestAllocator(),
      );
      final doc = topOf(document);
      final p1 = requireBlock(document, doc.firstChildId!);
      final p2 = requireBlock(document, p1.nextSiblingId!);
      final p3 = requireBlock(document, p2.nextSiblingId!);
      expect(p1.prevSiblingId, isNull);
      expect(p1.nextSiblingId, p2.id);
      expect(p2.prevSiblingId, p1.id);
      expect(p2.nextSiblingId, p3.id);
      expect(p3.prevSiblingId, p2.id);
      expect(p3.nextSiblingId, isNull);
      expect(doc.firstChildId, p1.id);
      expect(doc.lastChildId, p3.id);
    });

    test('derives links through a nested container (2 levels)', () {
      final document = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          ContainerBlockNode(type: 'section', children: [
            LeafBlockNode(type: 'paragraph', inlineContent: empty()),
          ]),
        ]),
        const {},
        createTestAllocator(),
      );
      final doc = requireBlock(document, document.rootId);
      final section = requireBlock(document, doc.firstChildId!);
      expect(section.type, 'section');
      expect(section.parentId, document.rootId);
      expect(section.inlineContent, isNull);
      final para = requireBlock(document, section.firstChildId!);
      expect(para.type, 'paragraph');
      expect(para.parentId, section.id);
      expect(section.firstChildId, para.id);
      expect(section.lastChildId, para.id);
      expect(doc.firstChildId, section.id);
      expect(doc.lastChildId, section.id);
      expect(section.prevSiblingId, isNull);
      expect(section.nextSiblingId, isNull);
    });

    test(
        'an empty container holds ONE empty paragraph (firstChild === '
        'lastChild)',
        () {},
        skip: 'Accepted divergence: the Dart creator does not write the '
            "childless flow's implicit paragraph (no implicit final section)");

    test('mints distinct ids from the allocator in deterministic order', () {
      final document = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(type: 'paragraph', inlineContent: empty()),
          LeafBlockNode(type: 'paragraph', inlineContent: empty()),
        ]),
        const {},
        createTestAllocator('blk'),
      );
      final doc = topOf(document);
      final all = [document.rootId, doc.firstChildId!, doc.lastChildId!];
      expect(all.toSet().length, all.length);
      expect(document.rootId, 'blk-0');
      expect(doc.firstChildId, 'blk-1');
      expect(doc.lastChildId, 'blk-2');
    });

    test("preserves a node's attrs, defaulting to {} when absent", () {
      final document = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
              type: 'heading',
              attrs: const {'level': 2},
              inlineContent: empty()),
          LeafBlockNode(type: 'paragraph', inlineContent: empty()),
        ]),
        const {},
        createTestAllocator(),
      );
      final doc = topOf(document);
      expect(requireBlock(document, doc.firstChildId!).attrs, {'level': 2});
      expect(requireBlock(document, doc.lastChildId!).attrs, isEmpty);
    });

    test('seeds listDefs and links a list-item leaf to its listId', () {
      const def = ListDef(levels: [
        ListLevelConfig(style: 'decimal', start: 1, restart: 'always'),
      ]);
      final document = buildDocumentFromTree(
        const ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'list-item',
            attrs: {'listId': 'list-1', 'listLevel': 0},
            inlineContent: InlineContent([TextItem(text: 'one')]),
          ),
        ]),
        {'list-1': def},
        createTestAllocator(),
      );
      expect(_listDefShape(getListDefsForDocument(document)['list-1']!),
          _listDefShape(def));
      final item = requireBlock(document, topOf(document).firstChildId!);
      expect(item.type, 'list-item');
      expect(item.attrs, {'listId': 'list-1', 'listLevel': 0});
    });

    test('preserves inlineContent items + attrs on leaves', () {
      final document = buildDocumentFromTree(
        const ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([
              TextItem(text: 'bold ', attrs: {'bold': true}),
              TextItem(text: 'plain'),
            ]),
          ),
        ]),
        const {},
        createTestAllocator(),
      );
      final para = requireBlock(document, topOf(document).firstChildId!);
      final items = para.inlineContent!.items.cast<TextItem>();
      expect([for (final i in items) i.text], ['bold ', 'plain']);
      expect([
        for (final i in items) i.attrs
      ], [
        {'bold': true},
        <String, dynamic>{}
      ]);
    });
  });
}
