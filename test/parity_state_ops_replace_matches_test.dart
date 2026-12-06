// Port of `state/ops/replace-matches.test.ts`.
//
// Divergence: the Dart `BlockWrite` carries the block's final `items` (not
// upstream's descending offset `replacements`), so the "replacement attrs"
// assert reads the applied item instead of `replacements[0].attrs`.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/find_matches.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/replace_matches.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/state_ops_flow_helpers.dart';

State _oneParagraph(List<InlineItem> items) => paragraphsDoc([('p', items)]);

TextMatch _m(String b, int s, int e) => TextMatch(BlockId(b), s, e, '');

List<Object?>? _applied(State d, ReplaceAllPlan plan, [String b = 'p']) =>
    itemsOf(applyReplaceAllPlan(d, plan).document, b)?.map(itemShape).toList();

Object _t(String s, [Map<String, dynamic> attrs = const {}]) =>
    {'text': s, 'attrs': attrs};

State _withFootnote(List<InlineItem> items) => buildDocument(
      rootId: 'doc',
      blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent(items)),
      ],
      embedContents: [
        buildBlock(
            id: 'fnBody',
            type: 'footnote-body',
            inlineContent: inlineContent([text('note')])),
      ],
    );

EmbedItem _anchor() => embed('footnote-anchor', {'contentBlockId': 'fnBody'});

void main() {
  group('planReplaceMatches — pure planner', () {
    test('replaces a single match in one block', () {
      final d = _oneParagraph([text('hello world')]);
      final plan = planReplaceMatches(d, [_m('p', 6, 11)], 'earth');
      expect(plan.blockWrites, hasLength(1));
      expect(plan.blockWrites[0].blockId, id('p'));
      expect(plan.blockWrites[0].kind, ResolvedBlockKind.main);
      expect(_applied(d, plan), [_t('hello earth')]);
      expect(plan.embedContentIdsToDelete, isEmpty);
    });

    test(
        'LOAD-BEARING: replaces TWO matches in the SAME block (a naive left-to-right loop would clobber)',
        () {
      final d = _oneParagraph([text('ab cd ab')]);
      final plan =
          planReplaceMatches(d, [_m('p', 0, 2), _m('p', 6, 8)], 'XYZW');
      expect(plan.blockWrites, hasLength(1));
      expect(_applied(d, plan), [_t('XYZW cd XYZW')]);
    });

    test('replaces matches across multiple blocks (one blockWrite per block)',
        () {
      final d = paragraphsDoc([
        ('p1', [text('foo bar')]),
        ('p2', [text('bar baz')]),
      ]);
      final plan =
          planReplaceMatches(d, [_m('p1', 4, 7), _m('p2', 0, 3)], 'QUX');
      expect(plan.blockWrites, hasLength(2));
      // One apply, both blocks read (a TwDoc re-apply of identical items is a
      // diffed no-op, unlike upstream's offset re-write).
      final s = applyReplaceAllPlan(d, plan).document;
      expect(itemsOf(s, 'p1')!.map(itemShape), [_t('foo QUX')]);
      expect(itemsOf(s, 'p2')!.map(itemShape), [_t('QUX baz')]);
    });

    test('empty replacement deletes the matched range', () {
      final d = _oneParagraph([text('hello world')]);
      final plan = planReplaceMatches(d, [_m('p', 5, 11)], '');
      expect(_applied(d, plan), [_t('hello')]);
    });

    test(
        'replacement inherits the formatting of the run containing match.start',
        () {
      final d = _oneParagraph([
        text('foo ', {'bold': true}),
        text('bar', {'italic': true}),
      ]);
      final plan = planReplaceMatches(d, [_m('p', 4, 7)], 'qux');
      expect(_applied(d, plan), [
        _t('foo ', {'bold': true}),
        _t('qux', {'italic': true}),
      ]);
    });

    test(
        'replaces a match that spans a RUN BOUNDARY mid-word (delete + insert across the boundary)',
        () {
      final d = _oneParagraph([
        text('ab', {'bold': true}),
        text('cd', {'italic': true}),
      ]);
      final plan = planReplaceMatches(d, [_m('p', 1, 3)], 'XY');
      expect(_applied(d, plan), [
        _t('aXY', {'bold': true}),
        _t('d', {'italic': true}),
      ]);
    });

    test('normalization merges adjacent same-attrs runs after replace', () {
      final d = _oneParagraph([text('aXa')]);
      final plan = planReplaceMatches(d, [_m('p', 1, 2)], '');
      expect(_applied(d, plan), [_t('aa')]);
    });

    test(
        'collects embed-content subtree ids when a removed slice drops a contentBlockId embed',
        () {
      final d = _withFootnote([text('ab'), _anchor(), text('cd')]);
      final plan = planReplaceMatches(d, [_m('p', 1, 3)], '');
      expect(plan.embedContentIdsToDelete.contains(id('fnBody')), isTrue);
      expect(_applied(d, plan), [_t('acd')]);
    });

    test('attrs fall back to {} when the match starts exactly on an embed item',
        () {
      final d = _withFootnote([
        text('ab', {'bold': true}),
        _anchor(),
        text('cd', {'italic': true}),
      ]);
      final plan = planReplaceMatches(d, [_m('p', 2, 4)], 'Z');
      final items = itemsOf(applyReplaceAllPlan(d, plan).document, 'p')!;
      final z = items.whereType<TextItem>().firstWhere((i) => i.text == 'Z');
      expect(z.attrs, isEmpty);
    });

    test(
        "collects an embed in the EARLIER match's range when a LATER match is spliced first (right-to-left invariant)",
        () {
      final d = _withFootnote([text('ab'), _anchor(), text('cd ef')]);
      final plan = planReplaceMatches(d, [_m('p', 1, 3), _m('p', 6, 8)], '');
      expect(plan.embedContentIdsToDelete.contains(id('fnBody')), isTrue);
      expect(_applied(d, plan), [_t('acd ')]);
    });

    test('asserts matches within a block are ascending and non-overlapping',
        () {
      final d = _oneParagraph([text('aaaa')]);
      expect(() => planReplaceMatches(d, [_m('p', 2, 4), _m('p', 0, 3)], 'X'),
          throwsA(anything));
    });

    test('empty matches → empty plan', () {
      final d = _oneParagraph([text('hello')]);
      final plan = planReplaceMatches(d, const [], 'x');
      expect(plan.blockWrites, isEmpty);
      expect(plan.embedContentIdsToDelete, isEmpty);
    });
  });

  group('replaceAllMatches — applier (one transaction)', () {
    test('applies all blockWrites + cascade-deletes embeds in ONE operation',
        () {
      final d = _oneParagraph([text('ab cd ab')]);
      final r = replaceAllMatches(d, [_m('p', 0, 2), _m('p', 6, 8)], 'XYZW');
      expect(itemsOf(r.document, 'p')!.map(itemShape), [_t('XYZW cd XYZW')]);
      expect(r.dirtyIds, {id('p')});
    });

    test(
        'cascade-deletes the embed body when a match removes a footnote anchor',
        () {
      final d = _withFootnote([text('ab'), _anchor(), text('cd')]);
      final r = replaceAllMatches(d, [_m('p', 1, 3)], '');
      expect(getEmbedContent(r.document, id('fnBody')), isNull);
      expect(itemsOf(r.document, 'p')!.map(itemShape), [_t('acd')]);
    });

    test('empty matches → no-op (same state reference)', () {
      final d = _oneParagraph([text('hello')]);
      final r = replaceAllMatches(d, const [], 'x');
      expect(identical(r.document, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });
}
