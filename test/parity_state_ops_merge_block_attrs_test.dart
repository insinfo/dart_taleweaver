// Port of `state/ops/merge-block-attrs.test.ts`.
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/ops/merge_block_attrs.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

class _CommentAttr extends AttrInterpreter {
  @override
  String get attrKey => 'comment';
  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => const Style();
  @override
  bool equals(dynamic a, dynamic b) => (a as Map)['id'] == (b as Map)['id'];
}

const _p = BlockId('p');

void main() {
  group('mergeBlockAttrs', () {
    State fixture([Map<String, dynamic> existingAttrs = const {}]) =>
        buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
          buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            attrs: existingAttrs,
            inlineContent: inlineContent(const []),
          ),
        ]);

    test('merges incoming attrs into an empty existing bag', () {
      final r = mergeBlockAttrs(fixture(), _p, {'bold': true});
      expect(getBlock(r.document, _p)!.attrs, {'bold': true});
    });

    test('preserves existing keys not present in incoming (union)', () {
      final r = mergeBlockAttrs(fixture({'bold': true}), _p, {'italic': true});
      expect(getBlock(r.document, _p)!.attrs, {'bold': true, 'italic': true});
    });

    test('overwrites a key when present in both existing and incoming', () {
      final r = mergeBlockAttrs(fixture({'bold': true}), _p, {'bold': false});
      expect(getBlock(r.document, _p)!.attrs, {'bold': false});
    });

    test('removes a key when incoming value is undefined', () {
      final r = mergeBlockAttrs(fixture({'bold': true}), _p, {'bold': null});
      expect(getBlock(r.document, _p)!.attrs, isEmpty);
    });

    test('preserves other keys when removing one via undefined', () {
      final r = mergeBlockAttrs(
          fixture({'bold': true, 'italic': true}), _p, {'bold': null});
      expect(getBlock(r.document, _p)!.attrs, {'italic': true});
    });

    test(
        'is a no-op when incoming is empty (state reference identity preserved)',
        () {
      final d = fixture({'bold': true});
      final r = mergeBlockAttrs(d, _p, {});
      expect(identical(r.document, d), isTrue);
      expect(r.dirtyIds, isEmpty);
      expect(getBlock(r.document, _p)!.attrs, {'bold': true});
    });

    test(
        'is a no-op when incoming merges to the same bag (state reference identity preserved)',
        () {
      final d = fixture({'bold': true});
      final r = mergeBlockAttrs(d, _p, {'bold': true});
      expect(identical(r.document, d), isTrue);
      expect(r.dirtyIds, isEmpty);
      expect(getBlock(r.document, _p)!.attrs, {'bold': true});
    });

    test('returns dirtyIds containing the modified block when attrs changed',
        () {
      final r = mergeBlockAttrs(fixture(), _p, {'bold': true});
      expect(r.dirtyIds.toList(), [_p]);
    });

    test(
        'does not modify the original state (immutability of the input handle)',
        () {
      final d = fixture({'bold': true});
      mergeBlockAttrs(d, _p, {'italic': true});
      expect(getBlock(d, _p)!.attrs, {'bold': true});
    });

    test('throws when the block does not exist', () {
      expect(
        () => mergeBlockAttrs(
            fixture(), const BlockId('missing'), {'bold': true}),
        throwsA(predicate((e) => '$e'.contains('not found'))),
      );
    });
  });

  group('mergeBlockAttrs — AttrRegistry custom equality (#263)', () {
    final commentRegistry = AttrRegistry()..register(_CommentAttr());
    State fixtureWithComment() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
          buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            attrs: {
              'comment': {'id': 'c1', 'timestamp': 1}
            },
            inlineContent: inlineContent(const []),
          ),
        ]);

    test(
        'with registry: same-id comment + different timestamp is a NO-OP (state ref preserved)',
        () {
      final d = withTestAttrs(fixtureWithComment(), commentRegistry);
      final r = mergeBlockAttrs(d, _p, {
        'comment': {'id': 'c1', 'timestamp': 2}
      });
      expect(identical(r.document, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test(
        'without registry: same-id + different timestamp mutates (deep compare diverges)',
        () {
      final d = fixtureWithComment();
      final r = mergeBlockAttrs(d, _p, {
        'comment': {'id': 'c1', 'timestamp': 2}
      });
      expect(identical(r.document, d), isFalse);
      expect(r.dirtyIds.toList(), [_p]);
    });
  });
}
