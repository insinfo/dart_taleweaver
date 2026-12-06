// Port of `packages/core/src/state/storage-shapes.test.ts`.
//
// The Dart store keeps no per-entry `shape` field or end-mark flow, so the
// registry-shape / `flowShape` assertions drop and the behavioural parts
// (moves into an empty host container, the setBlockType shape guard, the
// upgrade's unregistered-type report) are checked.
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/ops/reparent_children.dart';
import 'package:taleweaver/src/core/state/ops/set_block_type.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/upgrade.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

BlockId _id(String s) => BlockId(s);

ComponentRegistry _withAside() => registryWith([testContainer('aside')]);

void main() {
  group('storage shape from the component registry', () {
    test(
        'an EMPTY childless host container is a flow holder: a paragraph moves into it',
        () {
      final s0 = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'p',
            lastChildId: 'aside'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'aside',
            inlineContent: inlineContent([text('x')])),
        buildBlock(
            id: 'aside', type: 'aside', parentId: 'doc', prevSiblingId: 'p'),
      ]);
      final moved = reparentChildren(s0, [_id('p')], _id('aside')).state;
      expect(getBlock(moved, _id('p'))?.parentId, _id('aside'));
      expect(getBlock(moved, _id('aside'))?.firstChildId, _id('p'));
    });

    test('an unregistered type at a write boundary is an error', () {},
        skip: 'buildStateFromBlocks takes no resolver (fixtures are written '
            'raw); the guard lives in the editor-level ops');

    test(
        'setBlockType refuses a cross-storage-shape change within one kind (aside → table-cell)',
        () {
      final resolver = _withAside();
      final s0 = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'aside',
            lastChildId: 'aside'),
        buildBlock(
            id: 'aside',
            type: 'aside',
            parentId: 'doc',
            firstChildId: 'q',
            lastChildId: 'q'),
        buildBlock(
            id: 'q',
            type: 'paragraph',
            parentId: 'aside',
            inlineContent: inlineContent([text('q')])),
      ]);
      expect(() => setBlockType(s0, _id('aside'), 'table-cell', resolver),
          throwsA(predicate((e) => e.toString().contains('storage-shape'))));
    });
  });

  group('upgrade with a resolver', () {
    test(
        'infers the shape of a legacy type the host no longer registers and reports it',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([
              text('a', {'link': null})
            ])),
        buildBlock(
            id: 'p2',
            type: 'callout',
            parentId: 'doc',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([text('b')])),
      ]);
      final report = upgradeDocument(withTestAttrs(d),
          resolver: createDefaultComponentRegistry());
      expect(report.unregisteredTypes, ['callout']);
      final s = createState(rootId: _id('doc'), doc: d.doc);
      expect(getBlock(s, _id('p2'))?.type, 'callout');
      expect(getBlock(s, _id('p2'))?.inlineContent, isNotNull);
    });

    test(
        'a legacy clip is upgraded, then pastes its suggested break as a REAL break',
        () {},
        skip: 'the clip carries Yjs update bytes of a schema-1 doc; the Dart '
            'clip codec is JSON');
  });
}
