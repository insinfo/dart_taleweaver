// Port of `state/ops/reparent-children.test.ts`.
//
// Divergence: tw_doc stores an empty container as-is (upstream's read model
// gives an empty container one implicit paragraph), so the "move into an
// EMPTY container" case appends the run as the container's only children.
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/ops/reparent_children.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/state_ops_flow_helpers.dart';

Map<String, String?> _pointers(State d, String bid) {
  final Block? b = getBlock(d, id(bid));
  if (b == null) throw StateError('block $bid not found');
  return {
    'parentId': b.parentId?.value,
    'prevSiblingId': b.prevSiblingId?.value,
    'nextSiblingId': b.nextSiblingId?.value,
    'firstChildId': b.firstChildId?.value,
    'lastChildId': b.lastChildId?.value,
  };
}

Block _p(String bid, String parent, {String? prev, String? next}) => buildBlock(
    id: bid,
    type: 'paragraph',
    parentId: parent,
    prevSiblingId: prev,
    nextSiblingId: next,
    inlineContent: inlineContent(const []));

Matcher _throwsMatching(String pattern, {bool caseSensitive = true}) =>
    throwsA(predicate(
        (e) => RegExp(pattern, caseSensitive: caseSensitive).hasMatch('$e')));

/// doc > [P > [a, b], Q > [x]] (sections).
State _validation() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'P', lastChildId: 'Q'),
      buildBlock(
          id: 'P',
          type: 'section',
          parentId: 'doc',
          nextSiblingId: 'Q',
          firstChildId: 'a',
          lastChildId: 'b'),
      buildBlock(
          id: 'Q',
          type: 'section',
          parentId: 'doc',
          prevSiblingId: 'P',
          firstChildId: 'x',
          lastChildId: 'x'),
      _p('a', 'P', next: 'b'),
      _p('b', 'P', prev: 'a'),
      _p('x', 'Q'),
    ]);

void main() {
  group('reparentChildren — move a single middle child P → Q (append)', () {
    State fixture() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'P', lastChildId: 'Q'),
          buildBlock(
              id: 'P',
              type: 'section',
              parentId: 'doc',
              nextSiblingId: 'Q',
              firstChildId: 'a',
              lastChildId: 'c'),
          buildBlock(
              id: 'Q',
              type: 'section',
              parentId: 'doc',
              prevSiblingId: 'P',
              firstChildId: 'x',
              lastChildId: 'x'),
          _p('a', 'P', next: 'b'),
          _p('b', 'P', prev: 'a', next: 'c'),
          _p('c', 'P', prev: 'b'),
          _p('x', 'Q'),
        ]);

    test('detaches b from P (relinks a↔c) and appends it into Q', () {
      final r = reparentChildren(fixture(), [id('b')], id('Q'));
      expect(_pointers(r.document, 'P'), {
        'parentId': 'doc',
        'prevSiblingId': null,
        'nextSiblingId': 'Q',
        'firstChildId': 'a',
        'lastChildId': 'c',
      });
      expect(getBlock(r.document, id('a'))!.nextSiblingId, id('c'));
      expect(getBlock(r.document, id('c'))!.prevSiblingId, id('a'));
      expect(_pointers(r.document, 'Q'), {
        'parentId': 'doc',
        'prevSiblingId': 'P',
        'nextSiblingId': null,
        'firstChildId': 'x',
        'lastChildId': 'b',
      });
      expect(getBlock(r.document, id('x'))!.nextSiblingId, id('b'));
      expect(_pointers(r.document, 'b'), {
        'parentId': 'Q',
        'prevSiblingId': 'x',
        'nextSiblingId': null,
        'firstChildId': null,
        'lastChildId': null,
      });
    });

    test('dirtyIds contains P, Q, the moved block, and re-linked siblings', () {
      final r = reparentChildren(fixture(), [id('b')], id('Q'));
      for (final k in ['b', 'Q', 'x', 'a', 'c']) {
        expect(r.dirtyIds.contains(id(k)), isTrue, reason: k);
      }
    });
  });

  group(
      'reparentChildren — move contiguous run [b2,b3] P → Q before existing child',
      () {
    State fixture() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'P', lastChildId: 'Q'),
          buildBlock(
              id: 'P',
              type: 'section',
              parentId: 'doc',
              nextSiblingId: 'Q',
              firstChildId: 'b1',
              lastChildId: 'b4'),
          buildBlock(
              id: 'Q',
              type: 'section',
              parentId: 'doc',
              prevSiblingId: 'P',
              firstChildId: 'y1',
              lastChildId: 'y2'),
          _p('b1', 'P', next: 'b2'),
          _p('b2', 'P', prev: 'b1', next: 'b3'),
          _p('b3', 'P', prev: 'b2', next: 'b4'),
          _p('b4', 'P', prev: 'b3'),
          _p('y1', 'Q', next: 'y2'),
          _p('y2', 'Q', prev: 'y1'),
        ]);

    test('moves the run, preserving its internal order, before y2', () {
      final r =
          reparentChildren(fixture(), [id('b2'), id('b3')], id('Q'), id('y2'));
      final d = r.document;
      expect(getBlock(d, id('P'))!.firstChildId, id('b1'));
      expect(getBlock(d, id('P'))!.lastChildId, id('b4'));
      expect(getBlock(d, id('b1'))!.nextSiblingId, id('b4'));
      expect(getBlock(d, id('b4'))!.prevSiblingId, id('b1'));
      expect(getBlock(d, id('Q'))!.firstChildId, id('y1'));
      expect(getBlock(d, id('Q'))!.lastChildId, id('y2'));
      expect(getBlock(d, id('y1'))!.nextSiblingId, id('b2'));
      expect(_pointers(d, 'b2'), {
        'parentId': 'Q',
        'prevSiblingId': 'y1',
        'nextSiblingId': 'b3',
        'firstChildId': null,
        'lastChildId': null,
      });
      expect(_pointers(d, 'b3'), {
        'parentId': 'Q',
        'prevSiblingId': 'b2',
        'nextSiblingId': 'y2',
        'firstChildId': null,
        'lastChildId': null,
      });
      expect(getBlock(d, id('y2'))!.prevSiblingId, id('b3'));
    });
  });

  group('reparentChildren — move the FIRST child of P (updates P.firstChildId)',
      () {
    test('updates P.firstChildId to b and clears b.prevSiblingId', () {
      final r = reparentChildren(_validation(), [id('a')], id('Q'));
      final d = r.document;
      expect(getBlock(d, id('P'))!.firstChildId, id('b'));
      expect(getBlock(d, id('P'))!.lastChildId, id('b'));
      expect(getBlock(d, id('b'))!.prevSiblingId, isNull);
      expect(_pointers(d, 'a'), {
        'parentId': 'Q',
        'prevSiblingId': 'x',
        'nextSiblingId': null,
        'firstChildId': null,
        'lastChildId': null,
      });
      expect(r.dirtyIds, containsAll([id('P'), id('Q'), id('a')]));
    });
  });

  group('reparentChildren — move the LAST child of P (updates P.lastChildId)',
      () {
    test('updates P.lastChildId to a and clears a.nextSiblingId', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'P', lastChildId: 'Q'),
        buildBlock(
            id: 'P',
            type: 'blockquote',
            parentId: 'doc',
            nextSiblingId: 'Q',
            firstChildId: 'a',
            lastChildId: 'b'),
        buildBlock(
            id: 'Q',
            type: 'blockquote',
            parentId: 'doc',
            prevSiblingId: 'P',
            firstChildId: 'x',
            lastChildId: 'x'),
        _p('a', 'P', next: 'b'),
        _p('b', 'P', prev: 'a'),
        _p('x', 'Q'),
      ]);
      final r = reparentChildren(document, [id('b')], id('Q'));
      final d = r.document;
      expect(getBlock(d, id('P'))!.firstChildId, id('a'));
      expect(getBlock(d, id('P'))!.lastChildId, id('a'));
      expect(getBlock(d, id('a'))!.nextSiblingId, isNull);
      expect(getBlock(d, id('Q'))!.firstChildId, id('x'));
      expect(getBlock(d, id('Q'))!.lastChildId, id('b'));
      expect(r.dirtyIds, containsAll([id('P'), id('Q'), id('b')]));
    });
  });

  group('reparentChildren — move into an EMPTY container Q', () {
    test(
        'an empty container takes the run as its children (Dart: no implicit ¶)',
        () {
      final built = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'P', lastChildId: 'Q'),
        buildBlock(
            id: 'P',
            type: 'blockquote',
            parentId: 'doc',
            nextSiblingId: 'Q',
            firstChildId: 'a',
            lastChildId: 'c'),
        buildBlock(
            id: 'Q', type: 'blockquote', parentId: 'doc', prevSiblingId: 'P'),
        _p('a', 'P', next: 'b'),
        _p('b', 'P', prev: 'a', next: 'c'),
        _p('c', 'P', prev: 'b'),
      ]);
      final next =
          reparentChildren(built, [id('a'), id('b')], id('Q')).document;
      expect(_pointers(next, 'Q'), containsPair('firstChildId', 'a'));
      expect(_pointers(next, 'Q'), containsPair('lastChildId', 'b'));
      expect(_pointers(next, 'a'), containsPair('parentId', 'Q'));
      expect(_pointers(next, 'a'), containsPair('prevSiblingId', null));
      expect(_pointers(next, 'a'), containsPair('nextSiblingId', 'b'));
      expect(_pointers(next, 'P'), containsPair('firstChildId', 'c'));
      expect(_pointers(next, 'P'), containsPair('lastChildId', 'c'));
    });
  });

  group('reparentChildren — validation', () {
    test('throws when a moved block does not exist', () {
      expect(() => reparentChildren(_validation(), [id('missing')], id('Q')),
          _throwsMatching('block "missing" not found'));
    });

    test('throws when newParent is a leaf (inlineContent !== null)', () {
      expect(() => reparentChildren(_validation(), [id('a')], id('x')),
          throwsA(anything));
    });

    test('throws when newParent does not exist', () {
      expect(() => reparentChildren(_validation(), [id('a')], id('missing')),
          throwsA(anything));
    });

    test('throws on a non-contiguous run', () {
      expect(
          () => reparentChildren(_validation(), [id('a'), id('x')], id('doc')),
          _throwsMatching('contiguous', caseSensitive: false));
    });

    test('throws when moved blocks span two parents', () {
      expect(() => reparentChildren(_validation(), [id('a'), id('x')], id('Q')),
          throwsA(anything));
    });

    test('throws on a cycle (reparent an ancestor under its descendant)', () {
      final cyclic = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'P', lastChildId: 'P'),
        buildBlock(
            id: 'P',
            type: 'blockquote',
            parentId: 'doc',
            firstChildId: 'child',
            lastChildId: 'child'),
        buildBlock(
            id: 'child',
            type: 'blockquote',
            parentId: 'P',
            firstChildId: 'grand',
            lastChildId: 'grand'),
        buildBlock(
            id: 'grand',
            type: 'blockquote',
            parentId: 'child',
            firstChildId: 'g',
            lastChildId: 'g'),
        _p('g', 'grand'),
      ]);
      expect(() => reparentChildren(cyclic, [id('P')], id('grand')),
          _throwsMatching('cannot reparent a block under its own descendant'));
    });

    test('throws when beforeSiblingId is not a child of newParent', () {
      expect(() => reparentChildren(_validation(), [id('b')], id('Q'), id('a')),
          _throwsMatching('is not a child of newParent'));
    });

    test('throws when beforeSiblingId is one of the moved blocks', () {
      expect(
          () => reparentChildren(
              _validation(), [id('a'), id('b')], id('P'), id('a')),
          _throwsMatching('beforeSiblingId cannot be one of the moved blocks'));
    });
  });

  group('reparentChildren — no-op (empty blockIds)', () {
    test('returns the same state reference and empty dirtyIds', () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'P', lastChildId: 'P'),
        buildBlock(id: 'P', type: 'section', parentId: 'doc'),
      ]);
      final r = reparentChildren(d, const [], id('P'));
      expect(identical(r.document, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });

  group('reparentChildren — self-move identity no-op', () {
    State fixture() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'P', lastChildId: 'P'),
          buildBlock(
              id: 'P',
              type: 'section',
              parentId: 'doc',
              firstChildId: 'a',
              lastChildId: 'c'),
          _p('a', 'P', next: 'b'),
          _p('b', 'P', prev: 'a', next: 'c'),
          _p('c', 'P', prev: 'b'),
        ]);

    test(
        'appending the run to the parent it already ends in is a no-op (same state ref)',
        () {
      final d = fixture();
      final r = reparentChildren(d, [id('c')], id('P'));
      expect(identical(r.document, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test('inserting the run before its current next sibling is a no-op', () {
      final d = fixture();
      final r = reparentChildren(d, [id('a')], id('P'), id('b'));
      expect(identical(r.document, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });

  group('reparentChildrenInTx — transaction guard', () {
    test('throws when called outside any Y.Doc transaction', () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'P', lastChildId: 'Q'),
        buildBlock(
            id: 'P',
            type: 'section',
            parentId: 'doc',
            nextSiblingId: 'Q',
            firstChildId: 'c1',
            lastChildId: 'c1'),
        buildBlock(
            id: 'Q',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 'P',
            firstChildId: 'x',
            lastChildId: 'x'),
        _p('c1', 'P'),
        _p('x', 'Q'),
      ]);
      final plan = planReparentChildren(d, [id('c1')], id('Q'));
      expect(plan.writes, isNotEmpty);
      expect(
          () => reparentChildrenInTx(d.doc, plan),
          _throwsMatching(
              r'reparentChildren: must be called inside Y\.Doc\.transact'));
    });
  });
}
