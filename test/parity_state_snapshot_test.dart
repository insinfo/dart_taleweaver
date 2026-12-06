// Port of `packages/core/src/state/snapshot.test.ts`.
//
// Adaptations: the Dart cache layers' maps are private, so layer contents
// are observed through `peekSnapshot` (cache-only) and identity; the
// registry `get` spies become "mutate the store underneath, then read"
// (a cache hit cannot see the mutation, a re-snapshot does). Nested Y-type
// guards have no tw_doc counterpart. The A11 guard is exercised on the
// raw-list (legacy JSON) storage, the only Dart path that can hold an
// untyped embed.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_schema.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/snapshot.dart';
import 'package:taleweaver/src/core/state/tw_doc.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const _p1 = BlockId('p1');
const _p2 = BlockId('p2');
const _tmpl = BlockId('tmplP');

/// doc > p1 "hello", p2 "world"; template bodies tmplP > hp "header",
/// other > op "footer".
TwDoc _seedDoc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p2',
          inlineContent: inlineContent([text('hello')])),
      buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p1',
          inlineContent: inlineContent([text('world')])),
    ], templateContents: [
      buildBlock(
          id: 'tmplP',
          type: 'header-body',
          firstChildId: 'hp',
          lastChildId: 'hp'),
      buildBlock(
          id: 'hp',
          type: 'paragraph',
          parentId: 'tmplP',
          inlineContent: inlineContent([text('header')])),
      buildBlock(
          id: 'other',
          type: 'footer-body',
          firstChildId: 'op',
          lastChildId: 'op'),
      buildBlock(
          id: 'op',
          type: 'paragraph',
          parentId: 'other',
          inlineContent: inlineContent([text('footer')])),
    ]).doc;

/// Retype [id] directly in its store entry (a raw mutation).
void _retype(TwDoc doc, String id, String type) {
  final entry = doc.blocks[id] ?? doc.templateContents[id];
  if (entry == null) throw StateError('$id vanished');
  entry[BlockFields.type] = type;
}

void main() {
  group('getBlockSnapshot', () {
    test('returns a frozen Block-shaped view of a registry entry', () {
      final doc = _seedDoc();
      final cache = createSnapshotCache();
      final snap = getBlockSnapshot(doc, _p1, cache);
      expect(snap, isNotNull);
      expect(snap!.id, _p1);
      expect(snap.type, 'paragraph');
      expect(snap.parentId, const BlockId('doc'));
      expect(getBlockSnapshot(doc, const BlockId('doc'), cache)?.firstChildId,
          _p1);
      expect(() => (snap.attrs as Map)['x'] = 1, throwsUnsupportedError);
    });

    test('returns null for an unknown id', () {
      expect(
          getBlockSnapshot(
              TwDoc.create(), const BlockId('missing'), createSnapshotCache()),
          isNull);
    });

    test(
        'reuses the same snapshot reference when the underlying entry is unchanged',
        () {
      final doc = _seedDoc();
      final cache = createSnapshotCache();
      expect(
          identical(getBlockSnapshot(doc, _p1, cache),
              getBlockSnapshot(doc, _p1, cache)),
          isTrue);
    });

    test(
        'produces a fresh snapshot after invalidation (via the production overlay path)',
        () {
      final doc = _seedDoc();
      final base = createSnapshotCache();
      final a = getBlockSnapshot(doc, _p1, base);
      final overlay = createOverlayCache(base, {_p1});
      final b = getBlockSnapshot(doc, _p1, overlay);
      expect(identical(a, b), isFalse);
      expect(b!.id, _p1);
      expect(b.type, a!.type);
    });

    test('snapshot inlineContent reflects the underlying stored content', () {
      final doc = _seedDoc();
      final snap = getBlockSnapshot(doc, _p1, createSnapshotCache())!;
      expect(snap.inlineContent, isNotNull);
      expect(snap.inlineContent!.items, hasLength(1));
      final item = snap.inlineContent!.items.first;
      expect(item, isA<TextItem>());
      expect((item as TextItem).text, 'hello');
    });

    test('throws on snapshot when embed properties contains a nested Y.Map',
        () {},
        skip: 'Yjs shared types; tw_doc properties are plain values');
    test('throws on snapshot when embed properties contains a nested Y.Text',
        () {},
        skip: 'Yjs shared types; tw_doc properties are plain values');
  });

  group('inline storage guards (A11)', () {
    void storeRaw(TwDoc doc, List<Map<String, dynamic>> items) =>
        doc.blocks['p1']![BlockFields.inlineContent] = items;

    test('throws when an embed is missing embedType', () {
      final doc = _seedDoc();
      storeRaw(doc, [
        {'kind': 'embed', 'properties': <String, dynamic>{}},
        {'kind': 'text', 'text': 'hello'},
      ]);
      expect(() => getBlockSnapshot(doc, _p1, createSnapshotCache()),
          throwsA(predicate((e) => e.toString().contains('malformed embed'))));
    });

    test('accepts a well-formed text + embed inline content', () {
      final doc = _seedDoc();
      storeRaw(doc, [
        {
          'kind': 'embed',
          'embedType': 'image',
          'properties': <String, dynamic>{}
        },
        {'kind': 'text', 'text': 'hello'},
      ]);
      expect(() => getBlockSnapshot(doc, _p1, createSnapshotCache()),
          returnsNormally);
    });
  });

  group('overlay cache (S-A2)', () {
    test('reads fall through from overlay to base', () {
      final doc = _seedDoc();
      final base = createSnapshotCache();
      final baseSnap = getBlockSnapshot(doc, _p1, base);
      expect(baseSnap, isNotNull);
      final overlay = createOverlayCache(base, {});
      expect(identical(getBlockSnapshot(doc, _p1, overlay), baseSnap), isTrue);
    });

    test('read on overlay promotes the entry from base into the overlay layer',
        () {
      final doc = _seedDoc();
      final base = createSnapshotCache();
      final baseSnap = getBlockSnapshot(doc, _p1, base);
      final overlay = createOverlayCache(base, {});
      getBlockSnapshot(doc, _p1, overlay);
      // Promoted: survives flattening even with the base layer detached.
      final flat = compactCache(overlay, {});
      expect(identical(peekSnapshot(flat, _p1), baseSnap), isTrue);
    });

    test(
        'invalidated ids skip the base fall-through and re-snapshot from the doc',
        () {
      final doc = _seedDoc();
      final base = createSnapshotCache();
      final baseSnap = getBlockSnapshot(doc, _p1, base);
      _retype(doc, 'p1', 'heading');
      final overlay = createOverlayCache(base, {_p1});
      final overlaySnap = getBlockSnapshot(doc, _p1, overlay);
      expect(overlaySnap, isNotNull);
      expect(identical(overlaySnap, baseSnap), isFalse);
      expect(overlaySnap?.type, 'heading');
      expect(identical(peekSnapshot(base, _p1), baseSnap), isTrue);
    });

    test('base remains untouched when overlay is read and mutated', () {
      final doc = _seedDoc();
      final base = createSnapshotCache();
      final beforeP1 = getBlockSnapshot(doc, _p1, base);
      final overlay = createOverlayCache(base, {_p2});
      getBlockSnapshot(doc, _p1, overlay);
      getBlockSnapshot(doc, _p2, overlay);
      expect(identical(peekSnapshot(base, _p1), beforeP1), isTrue);
      expect(peekSnapshot(base, _p2), isNull);
    });

    test(
        'depth-3 chain fall-through promotes the entry into every visited layer',
        () {
      final doc = _seedDoc();
      final root = createSnapshotCache();
      final rootSnap = getBlockSnapshot(doc, _p1, root);
      expect(rootSnap, isNotNull);
      final l1 = createOverlayCache(root, {});
      final l2 = createOverlayCache(l1, {});
      expect(chainDepth(l2), 3);
      expect(identical(getBlockSnapshot(doc, _p1, l2), rootSnap), isTrue);
      expect(identical(peekSnapshot(l1, _p1), rootSnap), isTrue);
      expect(identical(peekSnapshot(l2, _p1), rootSnap), isTrue);
    });
  });

  group('getTemplateContentSnapshot', () {
    test(
        '(a) reuses the same snapshot reference when the underlying entry is unchanged',
        () {
      final doc = _seedDoc();
      final cache = createSnapshotCache();
      final a = getTemplateContentSnapshot(doc, _tmpl, cache);
      final b = getTemplateContentSnapshot(doc, _tmpl, cache);
      expect(a, isNotNull);
      expect(a!.id, _tmpl);
      expect(identical(a, b), isTrue);
    });

    test('returns null for an unknown template id', () {
      expect(
          getTemplateContentSnapshot(
              TwDoc.create(), const BlockId('missing'), createSnapshotCache()),
          isNull);
    });

    test(
        '(b) produces a fresh snapshot after invalidation reflecting a store mutation (via the production overlay path)',
        () {
      final doc = _seedDoc();
      final base = createSnapshotCache();
      final a = getTemplateContentSnapshot(doc, _tmpl, base);
      _retype(doc, 'tmplP', 'footer-body');
      final overlay = createOverlayCache(base, {_tmpl});
      final b = getTemplateContentSnapshot(doc, _tmpl, overlay);
      expect(identical(a, b), isFalse);
      expect(b!.id, _tmpl);
      expect(b.type, 'footer-body');
    });

    test(
        '(c) template snapshot survives compaction when its id is NOT in dirtyIds',
        () {
      final doc = _seedDoc();
      final overlay = createOverlayCache(createSnapshotCache(), {});
      final first = getTemplateContentSnapshot(doc, _tmpl, overlay);
      expect(first, isNotNull);
      _retype(doc, 'tmplP', 'footer-body'); // a store read would see this
      final compacted = compactCache(overlay, {const BlockId('other')});
      final second = getTemplateContentSnapshot(doc, _tmpl, compacted);
      expect(identical(second, first), isTrue);
      expect(second!.type, 'header-body');
    });

    test(
        '(d) compaction WITH the template id in dirtyIds re-snapshots on next read',
        () {
      final doc = _seedDoc();
      final overlay = createOverlayCache(createSnapshotCache(), {});
      final first = getTemplateContentSnapshot(doc, _tmpl, overlay);
      expect(first, isNotNull);
      final compacted = compactCache(overlay, {_tmpl});
      final second = getTemplateContentSnapshot(doc, _tmpl, compacted);
      expect(identical(second, first), isFalse);
      expect(second!.id, _tmpl);
    });
  });
}
