// Port of `packages/core/src/state/span-iteration.test.ts`.
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/span_iteration.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

Position _p(String id, int o) => createPosition(BlockId(id), o);

/// doc > [ids...] flat paragraphs with the given texts.
State _flat(List<(String, String)> ps) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: ps.first.$1,
          lastChildId: ps.last.$1),
      for (var i = 0; i < ps.length; i++)
        buildBlock(
          id: ps[i].$1,
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: i > 0 ? ps[i - 1].$1 : null,
          nextSiblingId: i < ps.length - 1 ? ps[i + 1].$1 : null,
          inlineContent:
              inlineContent(ps[i].$2.isEmpty ? [] : [text(ps[i].$2)]),
        ),
    ]);

State _crossContext() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p1'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('hi')])),
    ], embedContents: [
      buildBlock(
          id: 'fn',
          type: 'footnote-body',
          firstChildId: 'fnp',
          lastChildId: 'fnp'),
      buildBlock(
          id: 'fnp',
          type: 'paragraph',
          parentId: 'fn',
          inlineContent: inlineContent([text('footnote')])),
    ]);

List<String> _ids(Iterable<Block> bs) => [for (final b in bs) b.id.value];

void main() {
  group('normalizeSpan', () {
    State fixture() => _flat([('p1', ''), ('p2', '')]);

    test(
        'returns the span unchanged when anchor is already before focus (same block)',
        () {
      final a = _p('p1', 0), b = _p('p1', 5);
      final r = normalizeSpan(fixture(), createSpan(a, b));
      expect(r.anchor, a);
      expect(r.focus, b);
    });
    test('swaps anchor and focus when focus is before anchor (same block)', () {
      final a = _p('p1', 5), b = _p('p1', 0);
      final r = normalizeSpan(fixture(), createSpan(a, b));
      expect(r.anchor, b);
      expect(r.focus, a);
    });
    test(
        'returns the span unchanged when anchor is in an earlier block than focus',
        () {
      final a = _p('p1', 0), b = _p('p2', 0);
      final r = normalizeSpan(fixture(), createSpan(a, b));
      expect(r.anchor, a);
      expect(r.focus, b);
    });
    test('swaps when focus is in an earlier block than anchor', () {
      final a = _p('p2', 0), b = _p('p1', 0);
      final r = normalizeSpan(fixture(), createSpan(a, b));
      expect(r.anchor, b);
      expect(r.focus, a);
    });
    test('returns the span unchanged when collapsed (anchor === focus)', () {
      final a = _p('p1', 5);
      final r = normalizeSpan(fixture(), createSpan(a, a));
      expect(r.anchor, a);
      expect(r.focus, a);
    });
  });

  group('iterateSpan', () {
    State fixture() => _flat([('p1', 'hello'), ('p2', 'world'), ('p3', '!')]);

    test('yields a single range when span is within one block', () {
      final rs =
          iterateSpan(fixture(), createSpan(_p('p1', 1), _p('p1', 4))).toList();
      expect(rs, hasLength(1));
      expect((rs[0].block.id.value, rs[0].rangeStart, rs[0].rangeEnd),
          ('p1', 1, 4));
    });
    test(
        'yields anchor block from anchor.offset to end, then focus block from 0 to focus.offset (two-block span)',
        () {
      final rs =
          iterateSpan(fixture(), createSpan(_p('p1', 2), _p('p2', 3))).toList();
      expect([for (final r in rs) (r.block.id.value, r.rangeStart, r.rangeEnd)],
          [('p1', 2, 5), ('p2', 0, 3)]);
    });
    test('yields anchor, all middle full ranges, then focus (three-block span)',
        () {
      final rs =
          iterateSpan(fixture(), createSpan(_p('p1', 1), _p('p3', 1))).toList();
      expect([for (final r in rs) (r.block.id.value, r.rangeStart, r.rangeEnd)],
          [('p1', 1, 5), ('p2', 0, 5), ('p3', 0, 1)]);
    });
    test('normalizes the span before iterating (anchor after focus)', () {
      final rs =
          iterateSpan(fixture(), createSpan(_p('p2', 3), _p('p1', 2))).toList();
      expect([for (final r in rs) r.block.id.value], ['p1', 'p2']);
    });
    test(
        'yields a single zero-width range for a collapsed span (anchor === focus)',
        () {
      final pos = _p('p1', 3);
      final rs = iterateSpan(fixture(), createSpan(pos, pos)).toList();
      expect(rs, hasLength(1));
      expect((rs[0].rangeStart, rs[0].rangeEnd), (3, 3));
    });
    test('throws when anchor or focus is on a container block (not a leaf)',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 's', lastChildId: 's'),
        buildBlock(
            id: 's',
            type: 'section',
            parentId: 'doc',
            firstChildId: 'p1',
            lastChildId: 'p1'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 's',
            inlineContent: inlineContent([text('hi')])),
      ]);
      expect(() => iterateSpan(d, createSpan(_p('s', 0), _p('p1', 1))).toList(),
          throwsA(predicate((e) => e.toString().contains('container'))));
    });
    test('throws when anchor and focus are in different selection contexts',
        () {
      expect(
          () => iterateSpan(
                  _crossContext(), createSpan(_p('p1', 0), _p('fnp', 1)))
              .toList(),
          throwsA(predicate(
              (e) => e.toString().contains('different selection contexts'))));
    });
  });

  group('iterateBlocksInSpan', () {
    State fixture() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 's1',
              lastChildId: 's2'),
          buildBlock(
              id: 's1',
              type: 'section',
              parentId: 'doc',
              nextSiblingId: 's2',
              firstChildId: 'p1',
              lastChildId: 'p2'),
          buildBlock(
              id: 'p1',
              type: 'paragraph',
              parentId: 's1',
              nextSiblingId: 'p2',
              inlineContent: inlineContent([text('a')])),
          buildBlock(
              id: 'p2',
              type: 'paragraph',
              parentId: 's1',
              prevSiblingId: 'p1',
              inlineContent: inlineContent([text('b')])),
          buildBlock(
              id: 's2',
              type: 'section',
              parentId: 'doc',
              prevSiblingId: 's1',
              firstChildId: 'p3',
              lastChildId: 'p3'),
          buildBlock(
              id: 'p3',
              type: 'paragraph',
              parentId: 's2',
              inlineContent: inlineContent([text('c')])),
        ]);

    test('yields just the block when span is within a single block', () {
      expect(
          _ids(iterateBlocksInSpan(
              fixture(), createSpan(_p('p1', 0), _p('p1', 1)))),
          ['p1']);
    });
    test('yields all blocks (leaves AND containers) overlapped by the span',
        () {
      expect(
          _ids(iterateBlocksInSpan(
              fixture(), createSpan(_p('p1', 0), _p('p3', 1)))),
          ['p1', 'p2', 's2', 'p3']);
    });
    test('normalizes the span before iterating', () {
      expect(
          _ids(iterateBlocksInSpan(
              fixture(), createSpan(_p('p3', 1), _p('p1', 0)))),
          ['p1', 'p2', 's2', 'p3']);
    });
    test('yields just the single block for a collapsed span', () {
      final pos = _p('p1', 0);
      expect(
          _ids(iterateBlocksInSpan(fixture(), createSpan(pos, pos))), ['p1']);
    });
    test(
        'supports container-block endpoints (anchor on a section, focus on a leaf)',
        () {
      expect(
          _ids(iterateBlocksInSpan(
              fixture(), createSpan(_p('s1', 0), _p('p3', 0)))),
          ['s1', 'p1', 'p2', 's2', 'p3']);
    });
    test('yields a deeply-nested cross-subtree range', () {
      // Divergence: Dart's buildStateFromBlocks does not normalize a section
      // ending in a container (no synthesized terminating ¶), so the walk is
      // exactly p1, p2, o2, s2, p3.
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'o1', lastChildId: 'o2'),
        buildBlock(
            id: 'o1',
            type: 'section',
            parentId: 'doc',
            nextSiblingId: 'o2',
            firstChildId: 's1',
            lastChildId: 's1'),
        buildBlock(
            id: 's1',
            type: 'blockquote',
            parentId: 'o1',
            firstChildId: 'p1',
            lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 's1',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('a')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 's1',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([text('b')])),
        buildBlock(
            id: 'o2',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 'o1',
            firstChildId: 's2',
            lastChildId: 's2'),
        buildBlock(
            id: 's2',
            type: 'blockquote',
            parentId: 'o2',
            firstChildId: 'p3',
            lastChildId: 'p3'),
        buildBlock(
            id: 'p3',
            type: 'paragraph',
            parentId: 's2',
            inlineContent: inlineContent([text('c')])),
      ]);
      expect(_ids(iterateBlocksInSpan(d, createSpan(_p('p1', 0), _p('p3', 1)))),
          ['p1', 'p2', 'o2', 's2', 'p3']);
    });
    test('throws when anchor and focus are in different selection contexts',
        () {
      expect(
          () => iterateBlocksInSpan(
                  _crossContext(), createSpan(_p('p1', 0), _p('fnp', 1)))
              .toList(),
          throwsA(predicate(
              (e) => e.toString().contains('different selection contexts'))));
    });
  });

  State five() =>
      _flat([('p1', 'a'), ('p2', 'b'), ('p3', 'c'), ('p4', 'd'), ('p5', 'e')]);

  group('iterateSpan — healthy traversal', () {
    test(
        'does not fire on healthy traversals (regression: outer guard must not false-positive)',
        () {
      final rs = iterateSpan(five(), createSpan(_p('p1', 0), _p('p5', 1)));
      expect([for (final r in rs) r.block.id.value],
          ['p1', 'p2', 'p3', 'p4', 'p5']);
    });
  });

  group('iterateBlocksInSpan — healthy traversal', () {
    test(
        'does not fire on healthy traversals (regression: outer guard must not false-positive)',
        () {
      expect(
          _ids(iterateBlocksInSpan(
              five(), createSpan(_p('p1', 0), _p('p5', 1)))),
          ['p1', 'p2', 'p3', 'p4', 'p5']);
    });
  });
}
