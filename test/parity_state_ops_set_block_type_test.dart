// Port of `state/ops/set-block-type.test.ts`.
//
// Divergence: no implicit final section — a top-level block's parent is the
// root itself.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_kinds.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/set_block_type.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

class _MapResolver implements BlockKindResolver {
  final Map<String, Kind> kinds;
  const _MapResolver(this.kinds);
  @override
  Kind? getBlockKind(String type) => kinds[type];
}

const _resolver = _MapResolver({
  'document': Kind.container,
  'table': Kind.container,
  'table-row': Kind.container,
  'table-cell': Kind.container,
  'blockquote': Kind.container,
  'aside': Kind.container,
  'paragraph': Kind.inlineBearingLeaf,
  'heading': Kind.inlineBearingLeaf,
  'list-item': Kind.inlineBearingLeaf,
  'image': Kind.atomicLeaf,
  'horizontal-line': Kind.atomicLeaf,
});

Matcher _throwsMatching(String pattern) =>
    throwsA(predicate((e) => RegExp(pattern).hasMatch('$e')));

State _single(String id, String type, {bool inline = false}) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: id, lastChildId: id),
      buildBlock(
          id: id,
          type: type,
          parentId: 'doc',
          inlineContent: inline ? inlineContent(const []) : null),
    ]);

const _p = BlockId('p');

void main() {
  group('setBlockType', () {
    State fixture() => _single('p', 'paragraph', inline: true);

    test("replaces the block's type and preserves all other fields", () {
      final r = setBlockType(fixture(), _p, 'heading', _resolver);
      final updated = getBlock(r.document, _p)!;
      expect(updated.type, 'heading');
      expect(updated.id, _p);
      expect(updated.parentId, r.document.rootId);
      expect(updated.inlineContent?.items, isEmpty);
    });

    test('returns dirtyIds containing only the modified block', () {
      final r = setBlockType(fixture(), _p, 'heading', _resolver);
      expect(r.dirtyIds.toList(), [_p]);
    });

    test(
        'same-type call returns the literal input state and empty dirtyIds (no-op)',
        () {
      final d = fixture();
      final r = setBlockType(d, _p, 'paragraph', _resolver);
      expect(identical(r.document, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test('genuine cross-type change still mutates (new state ref + dirty id)',
        () {
      final d = fixture();
      final r = setBlockType(d, _p, 'heading', _resolver);
      expect(identical(r.document, d), isFalse);
      expect(r.dirtyIds.contains(_p), isTrue);
      expect(getBlock(r.document, _p)!.type, 'heading');
    });

    test(
        'same-type call on an UNREGISTERED type still throws (short-circuit must not swallow the guard)',
        () {
      final d = _single('x', 'no-such-type', inline: true);
      expect(
          () => setBlockType(d, const BlockId('x'), 'no-such-type', _resolver),
          _throwsMatching(
              'existing block\'s type "no-such-type" is not registered'));
    });

    test('throws when the block does not exist', () {
      expect(
          () => setBlockType(
              fixture(), const BlockId('missing'), 'heading', _resolver),
          _throwsMatching('not found'));
    });

    test('throws when the new type is not registered with the resolver', () {
      expect(() => setBlockType(fixture(), _p, 'unregistered-type', _resolver),
          _throwsMatching('new type "unregistered-type" is not registered'));
    });

    test(
        "throws when the existing block's type is not registered with the resolver",
        () {
      final d = _single('x', 'no-such-type', inline: true);
      expect(
          () => setBlockType(d, const BlockId('x'), 'paragraph', _resolver),
          _throwsMatching(
              'existing block\'s type "no-such-type" is not registered'));
    });

    test(
        'allows same-kind change: paragraph -> heading (both inline-bearing-leaf)',
        () {
      final r = setBlockType(fixture(), _p, 'heading', _resolver);
      expect(getBlock(r.document, _p)!.type, 'heading');
    });

    test(
        'allows same-kind change: paragraph -> list-item (both inline-bearing-leaf)',
        () {
      final r = setBlockType(fixture(), _p, 'list-item', _resolver);
      expect(getBlock(r.document, _p)!.type, 'list-item');
    });

    test(
        'allows same-kind change: list-item -> paragraph (both inline-bearing-leaf)',
        () {
      final d = _single('li', 'list-item', inline: true);
      final r = setBlockType(d, const BlockId('li'), 'paragraph', _resolver);
      expect(getBlock(r.document, const BlockId('li'))!.type, 'paragraph');
    });

    test(
        'allows same-kind, same-storage-shape change: blockquote -> aside (both plain containers)',
        () {
      final d = _single('bq', 'blockquote');
      final r = setBlockType(d, const BlockId('bq'), 'aside', _resolver);
      expect(getBlock(r.document, const BlockId('bq'))!.type, 'aside');
    });

    test('refuses a same-kind change across storage shapes: table -> table-row',
        () {
      final d = _single('tbl', 'table');
      expect(
          () => setBlockType(d, const BlockId('tbl'), 'table-row', _resolver),
          _throwsMatching('cross-storage-shape'));
    });

    test('allows same-kind change: image -> horizontal-line (both atomic-leaf)',
        () {
      final d = _single('img', 'image');
      final r =
          setBlockType(d, const BlockId('img'), 'horizontal-line', _resolver);
      expect(
          getBlock(r.document, const BlockId('img'))!.type, 'horizontal-line');
    });

    test(
        'refuses cross-kind change: paragraph -> table (inline-bearing-leaf -> container)',
        () {
      expect(
          () => setBlockType(fixture(), _p, 'table', _resolver),
          _throwsMatching(
              'cross-kind change refused.*inline-bearing-leaf.*container'));
    });

    test('refuses cross-kind change: image -> table (atomic-leaf -> container)',
        () {
      final d = _single('img', 'image');
      expect(() => setBlockType(d, const BlockId('img'), 'table', _resolver),
          _throwsMatching('cross-kind change refused.*atomic-leaf.*container'));
    });

    test(
        'refuses cross-kind change: table -> paragraph (container -> inline-bearing-leaf)',
        () {
      final d = _single('tbl', 'table');
      expect(
          () => setBlockType(d, const BlockId('tbl'), 'paragraph', _resolver),
          _throwsMatching(
              'cross-kind change refused.*container.*inline-bearing-leaf'));
    });
  });

  group('setBlockType — BlockKindResolver interface', () {
    test('accepts a minimal in-test resolver implementing BlockKindResolver',
        () {
      const testResolver = _MapResolver({
        'paragraph': Kind.inlineBearingLeaf,
        'heading': Kind.inlineBearingLeaf,
      });
      final d = _single('p', 'paragraph', inline: true);
      final r = setBlockType(d, _p, 'heading', testResolver);
      expect(getBlock(r.document, _p)!.type, 'heading');
      expect(getBlock(r.document, _p)!.inlineContent, isA<InlineContent>());
    });
  });
}
