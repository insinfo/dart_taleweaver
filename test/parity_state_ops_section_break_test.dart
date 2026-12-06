// Port of `state/ops/section-break.test.ts`.
//
// Divergence (no implicit final section): in a section-less document the
// break mints TWO sections — S′ (the head's) and a new final section holding
// the tail (TS: the implicit final section `F` keeps the tail). Expectations
// naming `F` use the minted final section instead. `assertInvariantI`
// (storage flow check) has no tree-model counterpart and is omitted.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/ops/section_break.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/state_ops_flow_helpers.dart';

State _four() => buildFlowDoc(const [
      P('p1', '1'),
      P('p2', '2'),
      P('p3', 'three'),
      P('p4', '4'),
    ]);

Position _pos(String b, int o) => Position(blockId: BlockId(b), offset: o);

void main() {
  group('applySectionBreak — a split whose new terminator is a section-end',
      () {
    test(
        'at (P, 0) of a section-less document: an empty head ends the new section; the final section keeps P onward',
        () {
      final r =
          applySectionBreak(_four(), _pos('p3', 0), createTestAllocator('s'));
      final d = r.result.document;
      expect(flowShape(d, 'doc'), 'p1:"1" p2:"2" s-0:""/s-1 p3:"three" p4:"4"');
      // Dart: the minted final section is s-2 (TS: the implicit F).
      expect(childIds(d, 'doc'), ['s-1', 's-2']);
      expect(childIds(d, 's-1'), ['p1', 'p2', 's-0']);
      expect(childIds(d, 's-2'), ['p3', 'p4']);
      expect(r.newCursorBlockId, id('p3'));
      expect(r.result.dirtyIds,
          containsAll([id('s-0'), id('s-1'), id('p3'), id('s-2'), id('doc')]));
    });

    test('mid-paragraph: the head [0, k) ends the new section', () {
      final r =
          applySectionBreak(_four(), _pos('p3', 2), createTestAllocator('s'));
      expect(flowShape(r.result.document, 'doc'),
          'p1:"1" p2:"2" s-0:"th"/s-1 p3:"ree" p4:"4"');
      expect(r.newCursorBlockId, id('p3'));
    });

    test(
        'at the first paragraph: the new section holds the empty head (never an empty section)',
        () {
      final r =
          applySectionBreak(_four(), _pos('p1', 0), createTestAllocator('s'));
      expect(flowShape(r.result.document, 'doc'),
          's-0:""/s-1 p1:"1" p2:"2" p3:"three" p4:"4"');
      expect(childIds(r.result.document, 's-1'), ['s-0']);
    });

    test(
        "S′ copies the CONTAINING section's attrs (explicit section, or the final one); H copies P's attrs",
        () {
      final document = buildFlowDoc(const [
        Sec('S', [
          P('p1', '1'),
          P('p2', '2', 'heading', {'level': 2}),
          P('p3', '3'),
        ], {
          'pageWidth': 50
        }),
        Sec('F', [P('p4', '4')], {'pageWidth': 100}),
      ]);
      final r =
          applySectionBreak(document, _pos('p2', 1), createTestAllocator('s'));
      final d = r.result.document;
      expect(flowShape(d, 'doc'), 'p1:"1" s-0:"2"/s-1 p2:"" p3:"3"/S p4:"4"');
      expect(childIds(d, 'doc'), ['s-1', 'S', 'F']);
      expect(getBlock(d, id('s-1'))!.attrs, {'pageWidth': 50});
      expect(getBlock(d, id('s-0'))!.type, 'heading');
      expect(getBlock(d, id('s-0'))!.attrs, {'level': 2});
      final inFinal =
          applySectionBreak(d, _pos('p4', 0), createTestAllocator('t'));
      expect(getBlock(inFinal.result.document, id('t-1'))!.attrs,
          {'pageWidth': 100});
      expect(
          childIds(inFinal.result.document, 'doc'), ['s-1', 'S', 't-1', 'F']);
    });

    test(
        'a caret in a table cell breaks before the table (a fresh empty paragraph ends the new section)',
        () {
      final document = buildFlowDoc(const [
        P('p1', '1'),
        Tbl('T', ['c1']),
        P('p2', '2'),
      ]);
      final r =
          applySectionBreak(document, _pos('c1', 0), createTestAllocator('s'));
      expect(flowShape(r.result.document, 'doc'),
          matches(RegExp(r'^p1:"1" \S+:""/s-0 \[T\] p2:"2"$')));
      expect(childIds(r.result.document, 'doc')[0], 's-0');
      expect(r.newCursorBlockId, id('c1'));
    });

    test('one transaction: one undo restores the section-less document', () {
      final document = _four();
      final history = createHistory(document);
      history.beginCapture();
      final r =
          applySectionBreak(document, _pos('p3', 2), createTestAllocator('s'));
      history.commit();
      expect(flowShape(r.result.document, 'doc'),
          'p1:"1" p2:"2" s-0:"th"/s-1 p3:"ree" p4:"4"');
      final undone = history.undo();
      expect(undone, isNotNull);
      expect(flowShape(freshState(document), 'doc'),
          'p1:"1" p2:"2" p3:"three" p4:"4"');
      expect(history.canUndo, isFalse);
    });

    test(
        '(guard) applySectionBreakInTx throws outside a transaction; a block not under the root throws',
        () {
      final document = _four();
      final plan = buildSectionBreakPlan(
          document, _pos('p2', 0), createTestAllocator('sec'));
      expect(
          () => applySectionBreakInTx(document.doc, plan),
          throwsA(predicate((e) => RegExp(
                  r'applySectionBreak: must be called inside Y\.Doc\.transact')
              .hasMatch('$e'))));
      final orphan = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p1'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent(const [])),
        buildBlock(
            id: 'orphan',
            type: 'paragraph',
            inlineContent: inlineContent(const [])),
      ]);
      expect(
          () => applySectionBreak(
              orphan, _pos('orphan', 0), createTestAllocator('sec')),
          throwsA(predicate((e) => '$e'.contains('not under document root'))));
    });
  });
}
