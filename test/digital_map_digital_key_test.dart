// Port of `packages/digital/src/editor-digital/map-digital-key.test.ts`.
//
// The Dart mapper takes the `KeyboardEvent` fields (`key`, `shiftKey`,
// `ctrlKey`, `metaKey`) and the TS `KeyContext` (`mac`, `inListItem`) as named
// arguments instead of a DOM event.
import 'package:taleweaver/src/core/digital/map_digital_key.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:test/test.dart';

typedef _KeyContext = ({bool mac, bool inListItem});

const _KeyContext _pc = (mac: false, inListItem: false);
const _KeyContext _macCtx = (mac: true, inListItem: false);

/// `key(name, init)` + `mapDigitalKey(event, ctx)`.
EditorAction? _map(
  String name,
  _KeyContext ctx, {
  bool shiftKey = false,
  bool ctrlKey = false,
  bool metaKey = false,
}) =>
    mapDigitalKey(
      key: name,
      shift: shiftKey,
      ctrl: ctrlKey,
      meta: metaKey,
      mac: ctx.mac,
      inListItem: ctx.inListItem,
    );

Matcher _toggleStyle(String style) =>
    isA<ToggleStyleAction>().having((a) => a.style, 'style', style);

void main() {
  group('mapDigitalKey — non-nav chords (2d / F4)', () {
    test('returns null for nav keys — the browser owns caret movement', () {
      for (final nav in [
        'ArrowLeft',
        'ArrowRight',
        'ArrowUp',
        'ArrowDown',
        'Home',
        'End',
        'PageUp',
        'PageDown',
      ]) {
        expect(_map(nav, _pc), isNull, reason: nav);
        expect(_map(nav, _pc, ctrlKey: true), isNull, reason: 'Ctrl+$nav');
        expect(_map(nav, _macCtx, metaKey: true), isNull, reason: 'Cmd+$nav');
        // Shift+nav (extend selection) is also the browser's job — must stay
        // null.
        expect(_map(nav, _pc, shiftKey: true), isNull, reason: 'Shift+$nav');
      }
    });

    test('returns null for Backspace/Delete/Enter — beforeinput owns them', () {
      expect(_map('Backspace', _pc), isNull);
      expect(_map('Delete', _pc), isNull);
      expect(_map('Enter', _pc), isNull);
    });

    test('returns null for a plain printable key', () {
      expect(_map('a', _pc), isNull);
      expect(_map('A', _pc), isNull);
      expect(_map('b', _pc), isNull);
      expect(_map('1', _pc), isNull);
    });

    test('Escape → ESCAPE (no modifier needed)', () {
      expect(_map('Escape', _pc), isA<EscapeAction>());
      expect(_map('Escape', _macCtx), isA<EscapeAction>());
    });

    test('Tab outside a list → INSERT_TAB (Google-Docs body-text default)', () {
      expect(_map('Tab', _pc), isA<InsertTabAction>());
      expect(_map('Tab', _macCtx), isA<InsertTabAction>());
    });

    test(
        'Shift+Tab outside a list → null (Google Docs has no body-text '
        'reverse-tab)', () {
      expect(_map('Tab', _pc, shiftKey: true), isNull);
      expect(_map('Tab', _macCtx, shiftKey: true), isNull);
    });

    test(
        'Tab in a list-item → LIST_INDENT (nest); Shift+Tab → LIST_OUTDENT '
        '(un-nest)', () {
      const _KeyContext inList = (mac: false, inListItem: true);
      expect(_map('Tab', inList), isA<ListIndentAction>());
      expect(_map('Tab', inList, shiftKey: true), isA<ListOutdentAction>());
    });

    test('Cmd+B on mac and Ctrl+B on PC → TOGGLE_STYLE bold', () {
      expect(_map('b', _macCtx, metaKey: true), _toggleStyle('bold'));
      expect(_map('b', _pc, ctrlKey: true), _toggleStyle('bold'));
    });

    test('Cmd+B on PC (wrong modifier for platform) → null', () {
      expect(_map('b', _pc, metaKey: true), isNull);
    });

    test('Ctrl+B on mac (wrong modifier for platform) → null', () {
      expect(_map('b', _macCtx, ctrlKey: true), isNull);
    });

    test('primary-chord I → italic, U → underline', () {
      expect(_map('i', _pc, ctrlKey: true), _toggleStyle('italic'));
      expect(_map('u', _pc, ctrlKey: true), _toggleStyle('underline'));
    });

    test(
        'Ctrl+Shift+X → strikethrough; Ctrl+X (no shift) → null (cut owned by '
        'beforeinput)', () {
      expect(_map('x', _pc, ctrlKey: true, shiftKey: true),
          _toggleStyle('strikethrough'));
      expect(_map('x', _pc, ctrlKey: true), isNull);
    });

    test(r'Ctrl+\ → CLEAR_FORMATTING', () {
      expect(_map(r'\', _pc, ctrlKey: true), isA<ClearFormattingAction>());
    });

    test('Ctrl+A → SELECT_ALL', () {
      expect(_map('a', _pc, ctrlKey: true), isA<SelectAllAction>());
    });

    test('Ctrl+Z → UNDO; Ctrl+Shift+Z → REDO; Ctrl+Y → REDO', () {
      expect(_map('z', _pc, ctrlKey: true), isA<UndoAction>());
      expect(_map('z', _pc, ctrlKey: true, shiftKey: true), isA<RedoAction>());
      expect(_map('y', _pc, ctrlKey: true), isA<RedoAction>());
    });

    test('chord casing is normalized (Cmd+Shift+Z with uppercase key Z → REDO)',
        () {
      expect(
          _map('Z', _macCtx, metaKey: true, shiftKey: true), isA<RedoAction>());
    });

    test('an unmapped primary-chord key → null (browser/native default)', () {
      expect(_map('k', _pc, ctrlKey: true), isNull);
    });
  });
}
