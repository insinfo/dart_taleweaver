// Port of `packages/core/src/state/upgrade.test.ts`.
//
// Adaptation: the Dart store has no schema-1 (Y.XmlText inline) storage to
// convert — its legacy fixture is schema-2 shaped (stored nulls, the single
// `formattingSuggestionId` key, `targetId`-only cross-references). Cases
// about Yjs bytes, peer updates and implicit sections are skipped.
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/extract_text.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/upgrade.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const _p1 = BlockId('p1');
const _root = 'doc';

Span _span(BlockId id, int a, int b) =>
    createSpan(createPosition(id, a), createPosition(id, b));

/// `legacyDoc(...paragraphs)`: doc > p1..pN, each holding [paras] items.
State _legacyDoc(List<List<InlineItem>> paras) {
  final ids = [for (var i = 0; i < paras.length; i++) 'p${i + 1}'];
  return buildDocument(rootId: _root, blocks: [
    buildBlock(
        id: _root,
        type: 'document',
        firstChildId: ids.first,
        lastChildId: ids.last),
    for (var i = 0; i < paras.length; i++)
      buildBlock(
        id: ids[i],
        type: 'paragraph',
        parentId: _root,
        prevSiblingId: i > 0 ? ids[i - 1] : null,
        nextSiblingId: i + 1 < ids.length ? ids[i + 1] : null,
        inlineContent: inlineContent(paras[i]),
      ),
  ]);
}

final _resolver = createDefaultComponentRegistry();

/// Structural view of inline items (`InlineItem` has no `==`).
List<Map<String, dynamic>>? _j(List<InlineItem>? items) =>
    items?.map((i) => i.toJson()).toList();

void main() {
  group('legacy detection + load refusal', () {
    test(
        'inspectDocument infers the legacy schema from shape (no marker) and lists the legacy blocks',
        () {
      final d = _legacyDoc([
        [
          text('hi', {'link': null})
        ],
        [text('yo')],
      ]);
      final r = inspectDocument(d);
      expect(r.schemaVersion, lessThan(currentSchemaVersion));
      expect(r.legacyBlocks.map((b) => b.value).toSet(), {'doc', 'p1', 'p2'});
    });

    test('a fresh doc inspects at the current schema', () {
      final d = createEmptyDocument(allocator: createTestAllocator('f'));
      final r = inspectDocument(d);
      expect(r.schemaVersion, currentSchemaVersion);
      expect(r.legacyBlocks, isEmpty);
    });

    test(
        'the load guard on a legacy doc throws LegacyDocumentError (and never writes the marker)',
        () {
      final d = _legacyDoc([
        [
          text('hi', {'formattingSuggestionId': 'f1'})
        ]
      ]);
      expect(
          () => assertNoLegacyStorage(d), throwsA(isA<LegacyDocumentError>()));
      expect(d.doc.meta[schemaVersionKey], isNull);
    });

    test('binary decode of a legacy document throws LegacyDocumentError', () {},
        skip: 'Yjs update bytes; the Dart store has no binary codec');
  });

  group('upgradeDocument', () {
    test(
        'converts every legacy block, drops stored nulls, re-keys the legacy formatting-suggestion attr, writes the marker; then edit + undo work',
        () {
      final d = _legacyDoc([
        [
          text('ab', {'bold': true, 'link': null}),
          embed('tab', {}, {'formattingSuggestionId': 'f1'}),
          text('cd'),
        ],
        [
          text('second', {'formattingSuggestionId': 'f2'})
        ],
      ]);
      final report = upgradeDocument(withTestAttrs(d), resolver: _resolver);
      expect(report.fromVersion, lessThan(currentSchemaVersion));
      expect(report.toVersion, currentSchemaVersion);
      expect(report.upgradedBlocks.map((b) => b.value).toSet(), {'p1', 'p2'});
      expect(report.orphanedBreakSuggestions, isEmpty);
      expect(report.unregisteredTypes, isEmpty);
      expect(report.crossReferences.rewritten, isEmpty);
      expect(report.crossReferences.broken, isEmpty);
      final after = inspectDocument(d);
      expect(after.schemaVersion, currentSchemaVersion);
      expect(after.legacyBlocks, isEmpty);
      expect(d.doc.meta[schemaVersionKey], currentSchemaVersion);

      final s0 = createState(rootId: const BlockId(_root), doc: d.doc);
      expect(
          _j(getBlock(s0, _p1)?.inlineContent?.items),
          _j([
            text('ab', {'bold': true}),
            embed('tab', {}, {'formattingSuggestionId:f1': true}),
            text('cd'),
          ]));
      expect(
          _j(getBlock(s0, const BlockId('p2'))?.inlineContent?.items),
          _j([
            text('second', {'formattingSuggestionId:f2': true})
          ]));

      final history = createHistory(s0);
      history.beginCoalescedCapture(
          selectionBefore: _span(_p1, 5, 5),
          coalesceKey: 'insert',
          timestampMs: 0);
      final typed = insertText(s0, createPosition(_p1, 5), '!', const {});
      history.commit(selectionAfter: _span(_p1, 6, 6));
      expect(extractText(typed.state, _span(_p1, 0, 6)), contains('cd!'));
      expect(history.undo(), isNotNull);
      final live = createState(rootId: const BlockId(_root), doc: d.doc);
      expect(extractText(live, _span(_p1, 0, 5)), isNot(contains('!')));
    });

    test('is idempotent and is not an undoable change', () {
      final d = _legacyDoc([
        [
          text('x', {'link': null})
        ]
      ]);
      upgradeDocument(withTestAttrs(d), resolver: _resolver);
      final s = createState(rootId: const BlockId(_root), doc: d.doc);
      final history = createHistory(s);
      expect(
          upgradeDocument(withTestAttrs(s), resolver: _resolver).upgradedBlocks,
          isEmpty);
      expect(history.canUndo, isFalse);
    });

    test("a section-less schema-2 root's page keys move onto the final section",
        () {},
        skip: 'no implicit final section in the Dart port (accepted '
            'divergence); upgradeDocument does not relocate root page keys');
    test(
        "a sectioned schema-2 root's page keys go onto every section lacking them and leave the root",
        () {},
        skip: 'root page-key relocation is not part of the Dart '
            'upgradeDocument (tied to the implicit-section model)');

    test(
        "rewrites each cross-reference targetId into a bookmark around the target's text (one per target); an unresolvable target -> broken",
        () {
      final d = _legacyDoc([
        [text('Title')],
        [
          embed('cross-reference', {'targetId': 'p1', 'refMode': 'text'}),
          embed('cross-reference', {'targetId': 'p1', 'refMode': 'number'}),
        ],
        [
          embed('cross-reference', {'targetId': 'gone', 'refMode': 'text'})
        ],
      ]);
      final report = upgradeDocument(withTestAttrs(d),
          resolver: _resolver, allocator: createTestAllocator('bm'));
      expect(
          report.crossReferences.rewritten.map((b) => b.value), ['p2', 'p2']);
      expect(report.crossReferences.broken.map((b) => b.value), ['p3']);
      final s = createState(rootId: const BlockId(_root), doc: d.doc);
      final fields =
          getBlock(s, const BlockId('p2'))?.inlineContent?.items ?? const [];
      final ids = [
        for (final f in fields)
          f is EmbedItem ? f.properties['bookmarkId'] : null
      ];
      final bid = ids.first;
      expect(bid, isA<String>());
      expect(ids, [bid, bid]);
      expect(
          fields.every(
              (f) => f is EmbedItem && !f.properties.containsKey('targetId')),
          isTrue);
      expect(
          _j(getBlock(s, _p1)?.inlineContent?.items),
          _j([
            embed('bookmark-start', {'bookmarkId': bid}),
            text('Title'),
            embed('bookmark-end', {'bookmarkId': bid}),
          ]));
      expect(
          _j(getBlock(s, const BlockId('p3'))?.inlineContent?.items),
          _j([
            embed('cross-reference', {'refMode': 'text'})
          ]));
    });

    test(
        'a legacy clip pastes correctly (decodeFragmentClip upgrades the private clip doc)',
        () {},
        skip: 'the clip carries Yjs update bytes; the Dart clip is JSON and '
            'has no schema-1 storage');
  });

  group('a peer update carrying legacy storage', () {
    const reason = 'Yjs peer updates / subscribeForeignChanges legacy guard '
        'have no tw_doc counterpart';
    test(
        'is reported to onIncompatible (with the touched block\'s legacy text), never as a foreign change',
        () {},
        skip: reason);
    test(
        'a legacy-write halt is STICKY: not even a self transaction resumes the subscription',
        () {},
        skip: reason);
    test(
        'startHalted inspects once at subscribe: an already-compatible document fires onCompatible on a microtask',
        () {},
        skip: reason);
    test(
        'startHalted on a not-yet-upgraded document reports nothing until upgradeDocument, then resumes',
        () {},
        skip: reason);
  });
}
