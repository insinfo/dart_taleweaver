// Port of `state/ops/replace-range.test.ts` and
// `state/ops/replace-range-identity.test.ts`.
//
// Divergence: no implicit final section — the "final section" dirty id is
// the root. The T28 TOCTOU case installs a Yjs snapshot-cache hook upstream;
// here it runs the same cross-block replace (the Dart plan is computed
// before any write, so there is no cache dependency to defeat).
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/replace_range.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/state_ops_flow_helpers.dart';

List<Object?> _items(State s, String b) =>
    [for (final i in itemsOf(s, b) ?? const <InlineItem>[]) itemShape(i)];

Matcher _throwsMatching(String pattern) =>
    throwsA(predicate((e) => RegExp(pattern).hasMatch('$e')));

State _hello([Map<String, dynamic> attrs = const {}]) => paragraphsDoc([
      ('p', [text('hello world', attrs)])
    ]);

State _three() => paragraphsDoc([
      ('p1', [text('hello')]),
      ('p2', [text('middle')]),
      ('p3', [text('world')]),
    ]);

void main() {
  group('replaceRange — basic single-block replacement', () {
    test('deletes the range and inserts the replacement text at the seam', () {
      final r = replaceRange(_hello(), spanOf('p', 3, 'p', 7), 'FOO', const {});
      expect(_items(r.document, 'p'), [
        {'text': 'helFOOorld', 'attrs': {}}
      ]);
      expect(r.dirtyIds, {id('p')});
    });
  });

  group('replaceRange — same-block coverage', () {
    test(
        "replaces a range mid-text-item, inheriting the caller's attrs (NOT the deleted range's attrs)",
        () {
      final r = replaceRange(_hello({'bold': true}), spanOf('p', 3, 'p', 7),
          'FOO', {'italic': true});
      expect(_items(r.document, 'p'), [
        {
          'text': 'hel',
          'attrs': {'bold': true}
        },
        {
          'text': 'FOO',
          'attrs': {'italic': true}
        },
        {
          'text': 'orld',
          'attrs': {'bold': true}
        },
      ]);
    });

    test('replaces a range and run-merges with neighbors when attrs match', () {
      final r = replaceRange(_hello({'bold': true}), spanOf('p', 3, 'p', 7),
          'FOO', {'bold': true});
      expect(_items(r.document, 'p'), [
        {
          'text': 'helFOOorld',
          'attrs': {'bold': true}
        }
      ]);
    });

    test('replaces a range covering an embed item with text', () {
      final d = paragraphsDoc([
        ('p', [text('a'), embed('img'), text('b')])
      ]);
      final r = replaceRange(d, spanOf('p', 1, 'p', 2), 'X', const {});
      expect(_items(r.document, 'p'), [
        {'text': 'aXb', 'attrs': {}}
      ]);
    });

    test('replaces a range that spans multiple text items', () {
      final d = paragraphsDoc([
        ('p', [text('ab'), text('cd'), text('ef')])
      ]);
      final r = replaceRange(d, spanOf('p', 1, 'p', 5), 'Z', const {});
      expect(_items(r.document, 'p'), [
        {'text': 'aZf', 'attrs': {}}
      ]);
    });
  });

  group('replaceRange — cross-block coverage', () {
    test('replaces a cross-block (adjacent-pair) range with text', () {
      final d = paragraphsDoc([
        ('p1', [text('hello')]),
        ('p2', [text(' world')]),
      ]);
      final r = replaceRange(d, spanOf('p1', 2, 'p2', 3), 'FOO', const {});
      expect(_items(r.document, 'p2'), [
        {'text': 'heFOOrld', 'attrs': {}}
      ]);
      expect(getBlock(r.document, id('p1')), isNull);
      expect(r.dirtyIds, {id('p1'), id('p2'), id('doc')});
    });

    test('replaces a cross-block range with intervening leaves', () {
      final r = replaceRange(_three(), spanOf('p1', 2, 'p3', 2), 'Z', const {});
      expect(_items(r.document, 'p3'), [
        {'text': 'heZrld', 'attrs': {}}
      ]);
      expect(getBlock(r.document, id('p1')), isNull);
      expect(getBlock(r.document, id('p2')), isNull);
      expect(r.dirtyIds, {id('p1'), id('p2'), id('p3'), id('doc')});
    });

    test(
        "inserted text uses the caller's attrs (independent of the surviving anchor block's attrs)",
        () {
      final d = paragraphsDoc([
        (
          'p1',
          [
            text('hello', {'bold': true})
          ]
        ),
        (
          'p2',
          [
            text(' world', {'italic': true})
          ]
        ),
      ]);
      final r =
          replaceRange(d, spanOf('p1', 2, 'p2', 3), 'FOO', {'underline': true});
      expect(_items(r.document, 'p2'), [
        {
          'text': 'he',
          'attrs': {'bold': true}
        },
        {
          'text': 'FOO',
          'attrs': {'underline': true}
        },
        {
          'text': 'rld',
          'attrs': {'italic': true}
        },
      ]);
    });

    test(
        "succeeds when the focus block's snapshot is never cached during the call (T28 TOCTOU)",
        () {
      final r = replaceRange(_three(), spanOf('p1', 2, 'p3', 2), 'Z', const {});
      expect(_items(r.document, 'p3'), [
        {'text': 'heZrld', 'attrs': {}}
      ]);
      expect(getBlock(r.document, id('p1')), isNull);
      expect(getBlock(r.document, id('p2')), isNull);
    });

    test('nested: cross-block replacement inside a section container', () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'section',
            lastChildId: 'section'),
        buildBlock(
            id: 'section',
            type: 'section',
            parentId: 'doc',
            firstChildId: 'p1',
            lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'section',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('hello')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'section',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([text(' world')])),
      ]);
      final r = replaceRange(d, spanOf('p1', 2, 'p2', 3), 'X', const {});
      expect(textOf(r.document, 'p2'), 'heXrld');
      expect(getBlock(r.document, id('p1')), isNull);
      expect(getBlock(r.document, id('section'))!.firstChildId, id('p2'));
      expect(getBlock(r.document, id('doc'))!.firstChildId, id('section'));
    });
  });

  group('replaceRange — edge cases', () {
    test(
        'collapsed span + empty text is a pure no-op (returns same state, empty dirtyIds)',
        () {
      final d = paragraphsDoc([
        ('p', [text('hello')])
      ]);
      final r = replaceRange(d, caretSpan('p', 2), '', const {});
      expect(identical(r.document, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test('collapsed span + non-empty text equals insertText at that position',
        () {
      final d = paragraphsDoc([
        ('p', [text('hello')])
      ]);
      final r = replaceRange(d, caretSpan('p', 2), 'XY', const {});
      expect(_items(r.document, 'p'), [
        {'text': 'heXYllo', 'attrs': {}}
      ]);
      expect(r.dirtyIds, {id('p')});
    });

    test(
        'non-collapsed span + empty text equals deleteRange (delete only, no insert)',
        () {
      final r = replaceRange(_hello(), spanOf('p', 3, 'p', 7), '', const {});
      expect(textOf(r.document, 'p'), 'helorld');
      expect(itemsOf(r.document, 'p'), hasLength(1));
    });

    test('reverse-order span normalizes correctly', () {
      final r = replaceRange(_hello(), spanOf('p', 7, 'p', 3), 'FOO', const {});
      expect(textOf(r.document, 'p'), 'helFOOorld');
      expect(itemsOf(r.document, 'p'), hasLength(1));
    });
  });

  group('replaceRange — block-level invariants', () {
    test('preserves embed-referenced content blocks (no cascade-delete)', () {
      final d = paragraphsDoc([
        ('p1', [text('see')]),
        (
          'p2',
          [
            embed('footnote-anchor', {'contentBlockId': 'fn-body'})
          ]
        ),
      ], embedContents: [
        buildBlock(
            id: 'fn-body',
            type: 'footnote-body',
            inlineContent: inlineContent([text('footnote text')])),
      ]);
      final r = replaceRange(d, spanOf('p1', 0, 'p2', 0), 'X', const {});
      expect(getEmbedContent(r.document, id('fn-body')), isNotNull);
      expect(_items(r.document, 'p2'), [
        {'text': 'X', 'attrs': {}},
        {'embed': 'footnote-anchor'},
      ]);
    });

    test('preserves structural sharing for blocks NOT touched', () {
      final d = paragraphsDoc([
        ('p0', [text('zero')]),
        ('p1', [text('hello')]),
        ('p2', [text('world')]),
        ('p3', [text('end')]),
      ]);
      final beforeP3 = getBlock(d, id('p3'));
      final r = replaceRange(d, spanOf('p1', 2, 'p2', 2), 'Z', const {});
      expect(r.dirtyIds, {id('p0'), id('p1'), id('p2')});
      expect(identical(getBlock(r.document, id('p3')), beforeP3), isTrue);
    });

    test('does not mutate the original state', () {
      final d = paragraphsDoc([
        ('p', [text('hello')])
      ]);
      final r = replaceRange(d, spanOf('p', 1, 'p', 4), 'FOO', const {});
      expect(identical(r.document, d), isFalse);
      expect(textOf(d, 'p'), 'hello');
    });

    test('dirtyIds cover the deleted blocks and the survivor (full replace)',
        () {
      final r = replaceRange(_three(), spanOf('p1', 2, 'p3', 2), 'X', const {});
      expect(r.dirtyIds, {id('p1'), id('p2'), id('p3'), id('doc')});
    });
  });

  group('replaceRange — error propagation', () {
    test("propagates deleteRange's missing-anchor error (cross-block)", () {
      final d = paragraphsDoc([
        ('p', [text('hi')])
      ]);
      expect(() => replaceRange(d, spanOf('missing', 0, 'p', 1), 'X', const {}),
          _throwsMatching(r'anchor block ".+" not found'));
    });

    test("propagates deleteRange's container-endpoint error", () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 's', lastChildId: 'p'),
        buildBlock(
            id: 's',
            type: 'section',
            parentId: 'doc',
            nextSiblingId: 'p',
            firstChildId: 'inner',
            lastChildId: 'inner'),
        buildBlock(
            id: 'inner',
            type: 'paragraph',
            parentId: 's',
            inlineContent: inlineContent([text('inside')])),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 's',
            inlineContent: inlineContent([text('hi')])),
      ]);
      expect(() => replaceRange(d, spanOf('s', 0, 'p', 1), 'X', const {}),
          _throwsMatching(r'anchor block ".+" is a container'));
    });

    test("propagates deleteRange's cross-parent error", () {
      final d = buildFlowDoc(const [
        Sec('section1', [P('p_a', 'a')]),
        Sec('section2', [P('p_b', 'b')]),
      ]);
      expect(() => replaceRange(d, spanOf('p_a', 0, 'p_b', 1), 'X', const {}),
          _throwsMatching('cross-parent spans are not supported'));
    });

    test('propagates cross-context error (focus block in a different tree)',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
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
      expect(() => replaceRange(d, spanOf('p', 0, 'fnp', 1), 'X', const {}),
          _throwsMatching('have no common ancestor'));
    });

    test('propagates offset-out-of-range error', () {
      final d = paragraphsDoc([
        ('p', [text('hi')])
      ]);
      expect(() => replaceRange(d, spanOf('p', 0, 'p', 999), 'X', const {}),
          _throwsMatching('out of range'));
    });

    test(
        "propagates insertText's offset-out-of-range error for collapsed-span insert-only path",
        () {
      final d = paragraphsDoc([
        ('p', [text('hi')])
      ]);
      expect(() => replaceRange(d, caretSpan('p', 999), 'X', const {}),
          _throwsMatching('out of range'));
    });
  });

  group('replaceRange — atomicity (T12)', () {
    test(
        'non-collapsed span + non-empty text runs delete + insert in a single Y.Doc transaction',
        () {
      final d = _hello();
      expect(
          countTransactions(d,
              () => replaceRange(d, spanOf('p', 3, 'p', 7), 'FOO', const {})),
          1);
    });

    test(
        'non-collapsed cross-block span + non-empty text runs in a single Y.Doc transaction',
        () {
      final d = paragraphsDoc([
        ('p1', [text('hello')]),
        ('p2', [text(' world')]),
      ]);
      expect(
          countTransactions(d,
              () => replaceRange(d, spanOf('p1', 2, 'p2', 3), 'FOO', const {})),
          1);
    });
  });

  group('replaceRangeInTx — transaction guard', () {
    test('throws when called outside any Y.Doc transaction', () {
      final d = _hello();
      final plan = planReplaceRange(d, spanOf('p', 3, 'p', 7), 'FOO', const {});
      expect(plan, isNotNull);
      expect(
          () => replaceRangeInTx(d.doc, plan!),
          _throwsMatching(
              r'replaceRange: must be called inside Y\.Doc\.transact'));
    });
  });

  group('replaceRange — range endpoint inside a surrogate pair', () {
    test('inserts at the SNAPPED seam the delete used', () {
      final d = paragraphsDoc([
        ('p', [text('a😀bc')])
      ]);
      final r = replaceRange(d, spanOf('p', 2, 'p', 3), 'Z', const {});
      expect(textOf(r.document, 'p'), 'aZbc');
      expect(itemsOf(r.document, 'p'), hasLength(1));
    });
  });

  // ── replace-range-identity.test.ts ──────────────────────────────────────
  group('replaceRange — character identity', () {
    const reason = 'Yjs-internal: relative-position survival of CRDT '
        'characters (tw_doc replaces the Yjs-backed document)';
    test(
        'a same-block replace keeps the surviving prefix and suffix characters',
        () {},
        skip: reason);
  });
}
