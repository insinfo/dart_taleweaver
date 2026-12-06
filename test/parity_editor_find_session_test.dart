// Parity port of `packages/core/src/editor/find-session.test.ts`.
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:taleweaver/src/core/decorations/builtin_highlights.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/find_session.dart';
import 'package:taleweaver/src/core/editor/foreign_change.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_core_helpers.dart';

({Editor e, BlockId p}) _seeded(String text) {
  final e = createEditor(config);
  e.dispatch(InsertTextAction(text));
  return (e: e, p: e.selection.focus.blockId);
}

void main() {
  group('createFindSession', () {
    test('finds from the caret, wraps, and replaces through engine actions',
        () {
      final (:e, :p) = _seeded('cat dog cat dog cat');
      final s = createFindSession();
      expect(s.start(e.document, pos(p, 5), 'cat'),
          const FindStatus(total: 3, activeIndex: 1));
      expect(s.next(), const FindStatus(total: 3, activeIndex: 2));
      expect(s.next(), const FindStatus(total: 3, activeIndex: 0));
      expect(s.prev(), const FindStatus(total: 3, activeIndex: 2));
      final action = s.replaceActiveAction('cow');
      expect(action, isNotNull);
      e.dispatch(action!);
      // The replaced match is gone; the index clamps onto a survivor.
      expect(s.refresh(e.document).status,
          const FindStatus(total: 2, activeIndex: 1));
      final all = s.replaceAllAction('x');
      expect(all, isNotNull);
      e.dispatch(all!);
      expect(s.refresh(e.document).status,
          const FindStatus(total: 0, activeIndex: -1));
      expect(s.replaceActiveAction('y'), isNull);
      s.close();
      expect(s.active, isFalse);
    });

    test('replace advances past a replacement that contains the query', () {
      final (:e, :p) = _seeded('a b a b a');
      final s = createFindSession();
      s.start(e.document, pos(p, 0), 'a');
      final seen = <int>[];
      for (var i = 0; i < 3; i++) {
        final action = s.replaceActiveAction('aa');
        expect(action, isNotNull);
        final prev = e.snapshot();
        e.dispatch(action!);
        final r = s.refresh(e.document, transitionMapping(prev, e));
        final idx = r.status.activeIndex;
        final ms = s.matches();
        seen.add(idx >= 0 && idx < ms.length ? ms[idx].start : -1);
      }
      // Each replace moves on to the next original "a" (offsets after earlier
      // "aa" growth).
      expect(seen, [5, 10, 0]);
    });

    test(
        'an edit before the active match keeps the same occurrence active and '
        'redraws only edited blocks', () {
      final e = createEditor(config);
      e.dispatch(const InsertTextAction('x cat'));
      e.dispatch(const SplitNodeAction());
      e.dispatch(const InsertTextAction('cat cat'));
      final p2 = e.selection.focus.blockId;
      // The split's head "x cat" is the new block.
      final p1 = getBlock(e.document, p2)?.prevSiblingId ?? p2;
      final s = createFindSession();
      s.start(e.document, pos(p2, 4), 'cat'); // active = p2's second "cat"
      expect(s.activeIndex(), 2);
      e.dispatch(SetSelectionAction(caret(p1, 0)));
      final prev = e.snapshot();
      e.dispatch(
          const InsertTextAction('cat ')); // a new match BEFORE the active one
      final r = s.refresh(e.document, transitionMapping(prev, e));
      // Still p2's second "cat".
      expect(r.status, const FindStatus(total: 4, activeIndex: 3));
      expect(s.matches()[3].blockId, p2);
      expect(s.matches()[3].start, 4);
      expect(r.changedBlocks, {p1, p2});
      // Highlights outside the redrawn blocks must not carry a list index that
      // just went stale.
      final decos = findHighlightDecorations(s.matches(), s.activeIndex());
      expect(
          decos.every(
              (d) => jsonEncode(d.data) == jsonEncode(const {'kind': 'find'})),
          isTrue);
      expect(decos.map((d) => d.id).toList(),
          s.matches().map(findDecorationId).toList());
    });
  });
}
