// Port of `packages/core/src/state/document.test.ts`.
//
// Accepted divergences: TwDoc instead of a Y.Doc (`DOCUMENT_INTERNAL` /
// `getMetaMap` read via `State.doc.meta`), no implicit final section and no
// implicit body paragraphs (block counts adjusted), and the snapshot-cache
// layer maps are private (S-A2 asserts the overlay shape via `base`,
// `invalidated` and `chainDepth` instead of per-tree map sizes).
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_schema.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/apply_attrs.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/replace_range.dart';
import 'package:taleweaver/src/core/state/snapshot.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const _b = BlockId.new;

/// A document `root` with one empty paragraph per id.
State docWith(List<String> ids) => buildDocument(rootId: 'root', blocks: [
      buildBlock(
          id: 'root',
          type: 'document',
          firstChildId: ids.isEmpty ? null : ids.first,
          lastChildId: ids.isEmpty ? null : ids.last),
      for (var k = 0; k < ids.length; k++)
        buildBlock(
          id: ids[k],
          type: 'paragraph',
          parentId: 'root',
          prevSiblingId: k > 0 ? ids[k - 1] : null,
          nextSiblingId: k + 1 < ids.length ? ids[k + 1] : null,
          inlineContent: inlineContent(const []),
        ),
    ]);

/// Retype block [id] in one operation.
OperationResult retype(State document, String id, String type) =>
    applyOperation(document,
        (doc) => updateBlockField(doc, _b(id), BlockFields.type, type));

State rootOnly({
  List<Block>? embedContents,
  List<Block>? templateContents,
}) =>
    buildDocument(
      rootId: 'root',
      blocks: [buildBlock(id: 'root', type: 'document')],
      embedContents: embedContents,
      templateContents: templateContents,
    );

Block leaf(String id, String type, String t) =>
    buildBlock(id: id, type: type, inlineContent: inlineContent([text(t)]));

void main() {
  group('state', () {
    test('createDocument produces a Document with a doc-backed root', () {
      expect(createDocument(rootId: _b('root')).rootId, 'root');
    });

    test('getBlock returns null for unknown ids', () {
      expect(
          getBlock(createDocument(rootId: _b('root')), _b('missing')), isNull);
    });

    test('getBlock returns a frozen Block snapshot for known ids', () {
      final snap = getBlock(docWith(['p1']), _b('root'));
      expect(snap, isNotNull);
      expect(snap!.type, 'document');
      expect(() => snap.attrs['x'] = 1, throwsUnsupportedError);
    });

    test('rootId is read from meta map', () {
      final document = createDocument(rootId: _b('root-99'));
      expect(document.doc.meta['rootId'], 'root-99');
    });
  });

  group('applyOperation', () {
    test('runs fn in a transaction and returns OperationResult with dirtyIds',
        () {
      final document = docWith(['p0']);
      final result = applyOperation(document, (doc) {
        writeBlock(doc, _b('p1'),
            type: 'paragraph',
            parentId: _b('root'),
            prevSiblingId: _b('p0'),
            inlineContent: const InlineContent([]));
        updateBlockField(doc, _b('p0'), BlockFields.nextSiblingId, 'p1');
        updateBlockField(doc, _b('root'), BlockFields.lastChildId, 'p1');
      });
      expect(result.dirtyIds.contains(_b('p1')), isTrue);
      expect(getBlock(result.document, _b('p1')), isNotNull);
    });

    test(
        'produces a Document with a fresh SnapshotCache (snapshots reflect '
        'post-mutation state)', () {
      final document = docWith(['p1']);
      getBlock(document, _b('p1'));
      final result = retype(document, 'p1', 'heading');
      expect(getBlock(result.document, _b('p1'))?.type, 'heading');
    });

    test(
        'freshDocumentFromDoc returns a Document referencing the same doc '
        'with a clean cache', () {
      final document = createDocument(rootId: _b('root'));
      final next = freshDocumentFromDoc(document);
      expect(identical(next.doc, document.doc), isTrue);
      expect(next.rootId, document.rootId);
      expect(identical(next.snapshotCache, document.snapshotCache), isFalse);
    });

    test(
        'returns the input state reference unchanged when the transaction is '
        'a no-op', () {
      final document = createDocument(rootId: _b('root'));
      final result = applyOperation(document, (_) {});
      expect(identical(result.document, document), isTrue);
      expect(result.dirtyIds, isEmpty);
    });

    test(
        'applyOperation creates an empty overlay layer instead of carrying '
        'forward N cached entries (S-A2)', () {
      const n = 100;
      final document = docWith([for (var i = 0; i < n; i++) 'b$i']);
      final warm = freshDocumentFromDoc(document);
      for (var i = 0; i < n; i++) {
        getBlock(warm, _b('b$i'));
      }
      final tiny = retype(warm, 'b0', 'heading');
      expect(tiny.dirtyIds.length, 1);
      final newCache = tiny.document.snapshotCache;
      expect(newCache.invalidated.contains('b0'), isTrue);
      expect(identical(newCache.base, warm.snapshotCache), isTrue);
      expect(getBlock(tiny.document, _b('b0'))?.type, 'heading');
      expect(getBlock(tiny.document, _b('b1'))?.type, 'paragraph');
    });

    test(
        'survives a 15K-deep cache chain without stack overflow (S-A2 '
        'iterative read)', () {
      var document = docWith(['cold', 'hot']);
      for (var i = 0; i < 15000; i++) {
        document = retype(document, 'hot', i.isEven ? 'heading' : 'paragraph')
            .document;
      }
      final snap = getBlock(document, _b('cold'));
      expect(snap, isNotNull);
      expect(snap!.type, 'paragraph');
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('freshDocument compacts deep chains so undo/redo runs stay bounded',
        () {
      var document = docWith(['p1']);
      for (var i = 0; i < 200; i++) {
        document = freshDocument(document, {_b('root')});
      }
      expect(chainDepth(document.snapshotCache), lessThanOrEqualTo(64));
      expect(getBlock(document, _b('root'))?.type, 'document');
    });

    test('freshDocument builds an overlay (no compaction) for a shallow chain',
        () {
      final document = docWith(['p1']);
      final before = chainDepth(document.snapshotCache);
      final next = freshDocument(document, {_b('root')});
      expect(next.snapshotCache.base, isNotNull);
      expect(chainDepth(next.snapshotCache), before + 1);
    });

    test(
        'preserves snapshot reference identity for unchanged blocks across '
        'applyOperation', () {
      final document = docWith(['p1']);
      final rootBefore = getBlock(document, _b('root'));
      final p1Before = getBlock(document, _b('p1'));
      final result = retype(document, 'p1', 'heading');
      expect(
          identical(getBlock(result.document, _b('root')), rootBefore), isTrue);
      expect(identical(getBlock(result.document, _b('p1')), p1Before), isFalse);
      expect(result.dirtyIds.contains(_b('p1')), isTrue);
    });
  });

  group('applyOperation no-op invariant across ops', () {
    State fixture() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
          buildBlock(
              id: 'p',
              type: 'paragraph',
              parentId: 'doc',
              inlineContent: inlineContent([text('hello world')])),
        ]);
    Span span(int a, int b) =>
        createSpan(createPosition(_b('p'), a), createPosition(_b('p'), b));

    test('insertText with empty text is a no-op (preserves state identity)',
        () {
      final document = fixture();
      final result = insertText(document, createPosition(_b('p'), 5), '', {});
      expect(identical(result.document, document), isTrue);
      expect(result.dirtyIds, isEmpty);
    });

    test(
        'applyAttrsToRange with empty attrs is a no-op (preserves state '
        'identity)', () {
      final document = fixture();
      final result = applyAttrsToRange(document, span(0, 5), {});
      expect(identical(result.document, document), isTrue);
      expect(result.dirtyIds, isEmpty);
    });

    test(
        'deleteRange with a collapsed span is a no-op (preserves state '
        'identity)', () {
      final document = fixture();
      final result = deleteRange(document, span(3, 3));
      expect(identical(result.document, document), isTrue);
      expect(result.dirtyIds, isEmpty);
    });

    test(
        'replaceRange with a collapsed span + empty text is a no-op '
        '(preserves state identity)', () {
      final document = fixture();
      final result = replaceRange(document, span(3, 3), '', {});
      expect(identical(result.document, document), isTrue);
      expect(result.dirtyIds, isEmpty);
    });
  });

  group('getEmbedContentIds', () {
    test(
        'yields ONLY the root id of a multi-level embed body (not its '
        'children)', () {
      final document = rootOnly(embedContents: [
        buildBlock(
            id: 'emb-root',
            type: 'body-container',
            firstChildId: 'c1',
            lastChildId: 'c2'),
        buildBlock(
            id: 'c1',
            type: 'paragraph',
            parentId: 'emb-root',
            nextSiblingId: 'c2',
            inlineContent: inlineContent([text('first')])),
        buildBlock(
            id: 'c2',
            type: 'paragraph',
            parentId: 'emb-root',
            prevSiblingId: 'c1',
            inlineContent: inlineContent([text('second')])),
      ]);
      expect(getEmbedContentIds(document).toList(), ['emb-root']);
    });

    test(
        'yields a single-level leaf body root (parentId === null, no children)',
        () {
      final document =
          rootOnly(embedContents: [leaf('fn-leaf', 'paragraph', 'leaf')]);
      expect(getEmbedContentIds(document).toList(), ['fn-leaf']);
    });

    test(
        'yields both roots when two sibling-root bodies exist (both parentId '
        'null)', () {
      final document = rootOnly(embedContents: [
        leaf('fn-1', 'paragraph', 'first'),
        leaf('fn-2', 'paragraph', 'second'),
      ]);
      expect(getEmbedContentIds(document).map((b) => b.value).toList()..sort(),
          ['fn-1', 'fn-2']);
    });

    test('yields nothing when no embed contents exist', () {
      expect(getEmbedContentIds(createEmptyDocument()), isEmpty);
    });
  });

  group('getTemplateContent', () {
    test('returns the body block from the templateContents map', () {
      final document = rootOnly(
          templateContents: [leaf('hdr-body-1', 'header-body', 'page header')]);
      expect(
          getTemplateContent(document, _b('hdr-body-1'))?.type, 'header-body');
    });

    test('returns null for unknown ids', () {
      expect(getTemplateContent(rootOnly(), _b('unknown')), isNull);
    });
  });

  group('getTemplateContentIds', () {
    test(
        'yields ONLY the root id of a multi-level template body (not its '
        'children)', () {
      final document = rootOnly(templateContents: [
        buildBlock(
            id: 'tpl-root',
            type: 'header-body',
            firstChildId: 'h1',
            lastChildId: 'h2'),
        buildBlock(
            id: 'h1',
            type: 'paragraph',
            parentId: 'tpl-root',
            nextSiblingId: 'h2',
            inlineContent: inlineContent([text('first')])),
        buildBlock(
            id: 'h2',
            type: 'paragraph',
            parentId: 'tpl-root',
            prevSiblingId: 'h1',
            inlineContent: inlineContent([text('second')])),
      ]);
      expect(getTemplateContentIds(document).toList(), ['tpl-root']);
    });

    test(
        'yields a single-level leaf body root (parentId === null, no children)',
        () {
      final document =
          rootOnly(templateContents: [leaf('tpl-leaf', 'header-body', 'leaf')]);
      expect(getTemplateContentIds(document).toList(), ['tpl-leaf']);
    });

    test(
        'yields both roots when two sibling-root bodies exist (both parentId '
        'null)', () {
      final document = rootOnly(templateContents: [
        leaf('tpl-1', 'paragraph', 'first'),
        leaf('tpl-2', 'paragraph', 'second'),
      ]);
      expect(
          getTemplateContentIds(document).map((b) => b.value).toList()..sort(),
          ['tpl-1', 'tpl-2']);
    });

    test('yields nothing when no template contents exist', () {
      expect(getTemplateContentIds(createEmptyDocument()), isEmpty);
    });
  });

  group('resolveBlock', () {
    State threeTree() => buildDocument(
          rootId: 'root',
          blocks: [
            buildBlock(id: 'root', type: 'document'),
            buildBlock(
                id: 'body-1',
                type: 'paragraph',
                parentId: 'root',
                inlineContent: inlineContent([text('body')])),
          ],
          embedContents: [leaf('embed-1', 'fn-body', 'footnote')],
          templateContents: [leaf('tpl-1', 'header-body', 'header')],
        );

    test("resolves a main-tree block with kind 'block'", () {
      final document = threeTree();
      final r = resolveBlock(document, _b('body-1'))!;
      expect(r.kind, ResolvedBlockKind.main);
      expect(identical(r.block, getBlock(document, _b('body-1'))), isTrue);
      expect(r.block.type, 'paragraph');
    });

    test("resolves an embed-content block with kind 'embedContent'", () {
      final document = threeTree();
      final r = resolveBlock(document, _b('embed-1'))!;
      expect(r.kind, ResolvedBlockKind.embed);
      expect(
          identical(r.block, getEmbedContent(document, _b('embed-1'))), isTrue);
      expect(r.block.type, 'fn-body');
    });

    test("resolves a template-content block with kind 'templateContent'", () {
      final document = threeTree();
      final r = resolveBlock(document, _b('tpl-1'))!;
      expect(r.kind, ResolvedBlockKind.template);
      expect(identical(r.block, getTemplateContent(document, _b('tpl-1'))),
          isTrue);
      expect(r.block.type, 'header-body');
    });

    test('returns null when the id is in no tree', () {
      expect(resolveBlock(threeTree(), _b('unknown')), isNull);
    });
  });

  group('blockCount', () {
    test('counts the blocks of an empty document', () {
      // A `document` container + one `paragraph` (upstream adds the final
      // section → 3).
      expect(blockCount(createEmptyDocument()), 2);
    });

    test('sums blocks across ALL THREE trees, not just the main map', () {
      final document = buildDocument(
        rootId: 'root',
        blocks: [
          buildBlock(
              id: 'root',
              type: 'document',
              firstChildId: 'p1',
              lastChildId: 'p1'),
          buildBlock(id: 'p1', type: 'paragraph', parentId: 'root'),
        ],
        embedContents: [buildBlock(id: 'fn', type: 'fn-body')],
        templateContents: [buildBlock(id: 'hdr', type: 'header-body')],
      );
      // 2 main + 1 embed + 1 template (upstream: + final section + each
      // childless body's implicit ¶ = 7).
      expect(blockCount(document), 4);
    });

    test('equals the all-tree count of the backing doc', () {
      final document =
          rootOnly(embedContents: [buildBlock(id: 'fn', type: 'fn-body')]);
      expect(
          blockCount(document),
          document.doc.blocks.length +
              document.doc.embedContents.length +
              document.doc.templateContents.length);
    });
  });
}
