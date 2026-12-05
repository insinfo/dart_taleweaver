import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/builtin_attrs.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/find_session.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/find_matches.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

AttrRegistry _registry() {
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  return reg;
}

String _blockText(Editor editor) {
  final pId = editor.selection.focus.blockId;
  final items = getBlock(editor.document, pId)!.inlineContent!.items;
  return items.whereType<TextItem>().map((i) => i.text).join();
}

void main() {
  group('FindSession', () {
    test('start activates first match at/after caret and wraps with next/prev',
        () {
      final editor = createEditor(EditorConfig(attrRegistry: _registry()));
      editor.dispatch(const InsertTextAction('cat dog cat bird cat'));
      final pId = editor.selection.focus.blockId;

      final session = createFindSession();
      expect(session.active, isFalse);

      final s0 = session.start(
        editor.document,
        Position(blockId: pId, offset: 5),
        'cat',
      );
      expect(session.active, isTrue);
      expect(s0, const FindStatus(total: 3, activeIndex: 1));
      expect(session.matches().length, 3);

      expect(session.next(), const FindStatus(total: 3, activeIndex: 2));
      expect(session.next(), const FindStatus(total: 3, activeIndex: 0));
      expect(session.prev(), const FindStatus(total: 3, activeIndex: 2));

      session.close();
      expect(session.active, isFalse);
      expect(session.status(), const FindStatus(total: 0, activeIndex: -1));
    });

    test(
        'refresh tracks active match across edits and advances past self-containing replacement',
        () {
      final editor = createEditor(EditorConfig(attrRegistry: _registry()));
      editor.dispatch(const InsertTextAction('foo bar foo'));
      final pId = editor.selection.focus.blockId;

      final session = createFindSession();
      session.start(
        editor.document,
        Position(blockId: pId, offset: 0),
        'foo',
        const FindMatchesOptions(caseSensitive: true),
      );
      expect(session.activeIndex(), 0);

      // Replace active "foo" with "foobar" (contains "foo"!) -> must advance to match 1
      final before = editor.document;
      final action = session.replaceActiveAction('foobar')!;
      editor.dispatch(action);
      final mapping = createPositionMapping(
        before,
        editor.document,
        editor.lastDirtyIds,
      );
      final refreshed = session.refresh(editor.document, mapping);
      expect(_blockText(editor), 'foobar bar foo');
      expect(refreshed.status.total, 2);
      expect(refreshed.status.activeIndex, 1);

      // Replace all remaining matches in one action
      final allAction = session.replaceAllAction('baz')!;
      expect(allAction, isA<ReplaceAllAction>());
      editor.dispatch(allAction);
      final afterAll = session.refresh(editor.document);
      expect(_blockText(editor), 'bazbar bar baz');
      expect(afterAll.status, const FindStatus(total: 0, activeIndex: -1));
    });
  });
}
