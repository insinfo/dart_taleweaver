// Port of `state/ops/set-block-attrs.test.ts`.
//
// Divergence: no implicit final section — `p`'s parent is the root itself.
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/ops/set_block_attrs.dart';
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
const _doc = BlockId('doc');

void main() {
  group('setBlockAttrs', () {
    State fixture() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
          buildBlock(
              id: 'p',
              type: 'paragraph',
              parentId: 'doc',
              attrs: {'textAlign': 'left'},
              inlineContent: inlineContent(const [])),
        ]);

    test("replaces the block's attrs and returns the updated block", () {
      final r = setBlockAttrs(
          fixture(), _p, {'textAlign': 'right', 'marginTop': '1em'});
      final updated = getBlock(r.document, _p)!;
      expect(updated.attrs, {'textAlign': 'right', 'marginTop': '1em'});
      expect(updated.id, _p);
      expect(updated.type, 'paragraph');
      expect(updated.parentId, _doc);
    });

    test('returns dirtyIds containing only the modified block', () {
      final r = setBlockAttrs(fixture(), _p, {'textAlign': 'right'});
      expect(r.dirtyIds.toList(), [_p]);
    });

    test('does not modify the original state (immutability)', () {
      final d = fixture();
      setBlockAttrs(d, _p, {'textAlign': 'right'});
      expect(getBlock(d, _p)!.attrs, {'textAlign': 'left'});
    });

    test('throws when the block does not exist', () {
      expect(() => setBlockAttrs(fixture(), const BlockId('missing'), {}),
          throwsA(predicate((e) => '$e'.contains('not found'))));
    });

    test(
        'no-op short-circuit: same-value write returns the input state unchanged (S-B1)',
        () {
      final d = fixture();
      final r = setBlockAttrs(d, _p, {'textAlign': 'left'});
      expect(identical(r.document, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test('a genuinely different bag still mutates and dirties the block (S-B1)',
        () {
      final d = fixture();
      final r = setBlockAttrs(d, _p, {'textAlign': 'right'});
      expect(identical(r.document, d), isFalse);
      expect(r.dirtyIds.toList(), [_p]);
    });
  });

  group('setBlockAttrsInTx (in-transaction primitive, C1)', () {
    State fixture() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              attrs: {'foo': 1},
              firstChildId: 'p',
              lastChildId: 'p'),
          buildBlock(
              id: 'p',
              type: 'paragraph',
              parentId: 'doc',
              attrs: {'textAlign': 'left'},
              inlineContent: inlineContent(const [])),
        ]);

    test(
        "writes a main-tree block's attrs inside an open transaction (round-trip)",
        () {
      final r = applyOperation(fixture(), (doc) {
        setBlockAttrsInTx(doc, _p, {'textAlign': 'center'});
      });
      expect(getBlock(r.document, _p)!.attrs, {'textAlign': 'center'});
      expect(r.dirtyIds.toList(), [_p]);
    });

    test(
        'composes multiple attr writes into ONE transaction (single dirty set)',
        () {
      final r = applyOperation(fixture(), (doc) {
        setBlockAttrsInTx(doc, _p, {'textAlign': 'right'});
        setBlockAttrsInTx(doc, _doc, {'foo': 2});
      });
      expect(getBlock(r.document, _p)!.attrs, {'textAlign': 'right'});
      expect(getBlock(r.document, _doc)!.attrs, {'foo': 2});
      expect(r.dirtyIds, {_p, _doc});
    });
  });

  group('setBlockAttrs — AttrRegistry custom equality (#263)', () {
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
              inlineContent: inlineContent(const [])),
        ]);

    test(
        'with registry: a same-id comment + different timestamp is a NO-OP (state ref preserved)',
        () {
      final d = withTestAttrs(fixtureWithComment(), commentRegistry);
      final r = setBlockAttrs(d, _p, {
        'comment': {'id': 'c1', 'timestamp': 2}
      });
      expect(identical(r.document, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test(
        'without registry: same-id + different timestamp mutates (default deep compare diverges)',
        () {
      final d = fixtureWithComment();
      final r = setBlockAttrs(d, _p, {
        'comment': {'id': 'c1', 'timestamp': 2}
      });
      expect(identical(r.document, d), isFalse);
      expect(r.dirtyIds.toList(), [_p]);
    });

    test(
        'with registry: a different-id comment still mutates (registry equality reports false)',
        () {
      final d = withTestAttrs(fixtureWithComment(), commentRegistry);
      final r = setBlockAttrs(d, _p, {
        'comment': {'id': 'c2', 'timestamp': 1}
      });
      expect(identical(r.document, d), isFalse);
      expect(r.dirtyIds.toList(), [_p]);
    });
  });
}
