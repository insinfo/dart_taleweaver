// Port of `editor/actions/set-footnote-policy-action.test.ts`
// (SET_FOOTNOTE_POLICY).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/footnotes/policy.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/state/block_position.dart';

import 'support/editor_actions_helpers.dart';

List<int> _numberValues(Editor e) => [
      for (final n
          in renderState(e.document, componentRegistry, attrs: testAttrRegistry)
              .footnoteNumbers
              .values)
        n.value
    ]..sort();

List<String> _numberFormats(Editor e) => [
      for (final n
          in renderState(e.document, componentRegistry, attrs: testAttrRegistry)
              .footnoteNumbers
              .values)
        n.formatted
    ]..sort();

/// Two sections, each paragraph carrying a footnote.
Editor _twoSectionDocWithFootnotes() {
  final editor = newEditor();
  editor.dispatch(const InsertTextAction('a'));
  final firstHost = editor.selection.focus.blockId;
  editor.dispatch(const InsertFootnoteAction());
  editor.dispatch(SetSelectionAction(caret(firstHost, 2)));
  editor.dispatch(const SplitNodeAction());
  editor.dispatch(const SectionBreakAction());
  editor.dispatch(const InsertTextAction('b'));
  editor.dispatch(const InsertFootnoteAction());
  return editor;
}

void main() {
  group('handleSetFootnotePolicy — SET_FOOTNOTE_POLICY', () {
    test(
        'reset: restart-per-section writes the policy AND restarts numbering at the section boundary',
        () {
      final editor = _twoSectionDocWithFootnotes();
      expect(documentFootnotePolicy(editor.document).reset, 'continuous');
      expect(_numberValues(editor), [1, 2]);
      final before = editor.snapshot();
      editor.dispatch(
          const SetFootnotePolicyAction(reset: 'restart-per-section'));
      expect(
          documentFootnotePolicy(editor.document).reset, 'restart-per-section');
      expect(_numberValues(editor), [1, 1]);
      expect(identical(editor.document, before.document), isFalse);
    });

    test('format: lower-roman changes only the format; numbers render i, ii',
        () {
      final editor = _twoSectionDocWithFootnotes();
      editor.dispatch(const SetFootnotePolicyAction(format: 'lower-roman'));
      expect(documentFootnotePolicy(editor.document).format, 'lower-roman');
      expect(documentFootnotePolicy(editor.document).reset, 'continuous');
      expect(_numberFormats(editor), ['i', 'ii']);
    });

    test('sets reset and format INDEPENDENTLY', () {
      final editor = _twoSectionDocWithFootnotes();
      editor.dispatch(
          const SetFootnotePolicyAction(reset: 'restart-per-section'));
      editor.dispatch(const SetFootnotePolicyAction(format: 'upper-alpha'));
      expect(
          documentFootnotePolicy(editor.document).reset, 'restart-per-section');
      expect(documentFootnotePolicy(editor.document).format, 'upper-alpha');
    });

    test('undo restores the prior policy AND the prior numbering', () {
      final editor = _twoSectionDocWithFootnotes();
      editor.dispatch(
          const SetFootnotePolicyAction(reset: 'restart-per-section'));
      expect(_numberValues(editor), [1, 1]);
      editor.dispatch(const UndoAction());
      expect(documentFootnotePolicy(editor.document).reset, 'continuous');
      expect(_numberValues(editor), [1, 2]);
    });

    test('an invalid reset value is ignored (no-op, editor unchanged)', () {
      final editor = _twoSectionDocWithFootnotes();
      final before = editor.snapshot();
      editor.dispatch(
          const SetFootnotePolicyAction(reset: 'restart-per-paragraph'));
      expect(identical(editor.document, before.document), isTrue);
      expect(documentFootnotePolicy(editor.document).reset, 'continuous');
    });

    test('setting the SAME value already on the root is a no-op', () {
      final editor = _twoSectionDocWithFootnotes();
      editor.dispatch(
          const SetFootnotePolicyAction(reset: 'restart-per-section'));
      final before = editor.snapshot();
      editor.dispatch(
          const SetFootnotePolicyAction(reset: 'restart-per-section'));
      expect(identical(editor.document, before.document), isTrue);
    });

    test('selection is unchanged across a policy change', () {
      final editor = _twoSectionDocWithFootnotes();
      final Selection before = editor.selection;
      editor.dispatch(const SetFootnotePolicyAction(format: 'upper-roman'));
      expect(editor.selection, before);
    });
  });
}
