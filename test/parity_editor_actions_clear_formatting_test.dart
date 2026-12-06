// Parity port of (packages/core/src/editor/actions/):
//   clear-formatting.test.ts, set-font-family.test.ts, set-font-size.test.ts,
//   set-highlight.test.ts, set-text-color.test.ts (incl. SET_TEXT_TRANSFORM).
//
// Divergence: no implicit final section — "the root's section's first child"
// is the root's first top-level block.
library;

// (core surface re-exported by the helpers)
import 'package:test/test.dart';

import 'support/editor_actions_f1_helpers.dart';

/// All text items of the doc's first paragraph.
List<TextItem> _textItems(Editor editor) =>
    textItemsOf(editor.document, firstChildId(editor.document)!);

/// First text item of the doc's first paragraph, or null.
TextItem? _first(Editor editor) {
  final p = getBlock(editor.document, firstChildId(editor.document)!);
  final items = p?.inlineContent?.items ?? const <InlineItem>[];
  if (items.isEmpty || items.first is! TextItem) return null;
  return items.first as TextItem;
}

Editor _selectAll(Editor editor, int length) {
  final pId = firstChildId(editor.document)!;
  editor.dispatch(SetSelectionAction(span(pId, 0, pId, length)));
  return editor;
}

Editor _typed(String text) {
  final editor = createEditor(makeConfig());
  editor.dispatch(InsertTextAction(text));
  return editor;
}

/// The shared "no-op / sets / clears / undo" contract of a single-attr setter.
void _attrSetterSuite({
  required String attr,
  required String text,
  required EditorAction Function(Object? v) action,
  required Object value,
  required List<(String, Object?)> clears,
}) {
  test('no-op on collapsed selection (same document reference)', () {
    final editor = _typed('hello');
    final before = editor.snapshot();
    editor.dispatch(action(value));
    expect(identical(editor.document, before.document), isTrue);
  });

  test('sets $attr attr on every text item in the selection', () {
    final editor = _selectAll(_typed(text), text.length);
    editor.dispatch(action(value));
    final item = _first(editor);
    expect(item, isNotNull);
    expect(item!.text, text);
    expect(item.attrs[attr], value);
  });

  for (final (label, clear) in clears) {
    test('clears $attr attr when given $label', () {
      final editor = _selectAll(_typed(text), text.length);
      editor.dispatch(action(value));
      expect(_first(editor)?.attrs[attr], value);
      editor.dispatch(action(clear));
      expect(_first(editor)?.attrs.containsKey(attr), isFalse);
    });
  }

  test('undo restores the pre-$attr state; redo re-applies', () {
    final editor = _selectAll(_typed(text), text.length);
    editor.dispatch(action(value));
    expect(_first(editor)?.attrs[attr], value);
    editor.dispatch(const UndoAction());
    expect(_first(editor)?.attrs.containsKey(attr), isFalse);
    editor.dispatch(const RedoAction());
    expect(_first(editor)?.attrs[attr], value);
  });
}

void main() {
  group('handleClearFormatting', () {
    Editor formatted() {
      final editor = _typed('format me');
      _selectAll(editor, 9).dispatch(const ToggleStyleAction('bold'));
      _selectAll(editor, 9).dispatch(const SetTextColorAction('#ff0000'));
      _selectAll(editor, 9).dispatch(const SetFontSizeAction(24));
      return editor;
    }

    test(
        'removes every inline-format attr from each text item in the '
        'selection', () {
      final editor = formatted();
      final before = _textItems(editor);
      expect(before, isNotEmpty);
      expect(before.any((i) => i.attrs['bold'] == true), isTrue);
      expect(before.any((i) => i.attrs['color'] == '#ff0000'), isTrue);
      expect(before.any((i) => i.attrs['fontSize'] == 24), isTrue);

      _selectAll(editor, 9).dispatch(const ClearFormattingAction());
      final after = _textItems(editor);
      expect(after.map((i) => i.text).join(), 'format me');
      for (final item in after) {
        for (final key in inlineFormatAttrKeys) {
          expect(item.attrs.containsKey(key), isFalse, reason: key);
        }
      }
    });

    test('no-ops on an already-clean selection (same document)', () {
      final editor = _selectAll(_typed('plain text'), 10);
      final before = editor.snapshot();
      editor.dispatch(const ClearFormattingAction());
      expect(identical(editor.document, before.document), isTrue);
    });

    test('no-ops on a collapsed selection (same state reference)', () {
      final editor = _typed('hello');
      final before = editor.snapshot();
      editor.dispatch(const ClearFormattingAction());
      expect(identical(editor.document, before.document), isTrue);
    });

    test('undo restores all the cleared formatting in one step', () {
      final editor = formatted();
      _selectAll(editor, 9).dispatch(const ClearFormattingAction());
      for (final item in _textItems(editor)) {
        for (final key in inlineFormatAttrKeys) {
          expect(item.attrs.containsKey(key), isFalse);
        }
      }
      editor.dispatch(const UndoAction());
      final restored = _textItems(editor);
      expect(restored.any((i) => i.attrs['bold'] == true), isTrue);
      expect(restored.any((i) => i.attrs['color'] == '#ff0000'), isTrue);
      expect(restored.any((i) => i.attrs['fontSize'] == 24), isTrue);
    });
  });

  group('handleSetFontFamily', () {
    _attrSetterSuite(
      attr: 'fontFamily',
      text: 'font me',
      action: (v) => SetFontFamilyAction(v as String?),
      value: 'Courier New',
      clears: [('null', null), ('empty string', '')],
    );
  });

  group('handleSetFontSize', () {
    _attrSetterSuite(
      attr: 'fontSize',
      text: 'size me',
      action: (v) => SetFontSizeAction((v as num?)?.toDouble()),
      value: 32,
      clears: [('null', null), ('0', 0), ('a negative size', -10)],
    );
  });

  // Accepted Dart divergence: SET_HIGHLIGHT stores the semantic `highlight`
  // key (TS: `backgroundColor`); HighlightInterpreter paints it the same way.
  group('handleSetHighlight', () {
    _attrSetterSuite(
      attr: 'highlight',
      text: 'mark me',
      action: (v) => SetHighlightAction(v as String?),
      value: '#ffff00',
      clears: [('null', null), ('empty string', '')],
    );
  });

  group('handleSetTextColor', () {
    _attrSetterSuite(
      attr: 'color',
      text: 'color me',
      action: (v) => SetTextColorAction(v as String?),
      value: '#ff0000',
      clears: [('null', null), ('empty string', '')],
    );
  });

  group('handleSetTextTransform', () {
    _attrSetterSuite(
      attr: 'textTransform',
      text: 'shout me',
      action: (v) => SetTextTransformAction(v as String?),
      value: 'uppercase',
      // "none" removes the attr entirely (it is the initial value).
      clears: [("'none' (REMOVES the attr)", 'none')],
    );

    test('CLEAR_FORMATTING removes textTransform', () {
      final editor = _selectAll(_typed('shout me'), 8);
      editor.dispatch(const SetTextTransformAction('uppercase'));
      expect(_first(editor)?.attrs['textTransform'], 'uppercase');
      editor.dispatch(const ClearFormattingAction());
      expect(_first(editor)?.attrs.containsKey('textTransform'), isFalse);
    });
  });
}
