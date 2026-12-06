// Port of `packages/digital/src/editor-digital/map-before-input.test.ts`.
//
// The Dart mapper is DOM-free: it takes a [DigitalInputEvent] (the projection
// of a `beforeinput` InputEvent plus the TS `MapBeforeInputCtx`) instead of a
// DOM `InputEvent`. `getTargetRanges()` arrives already mapped through the
// host's `domToPosition`, so this port keeps the TS fixture's fake
// `domToPosition` and applies it in [_fakeInput] — an unmappable first range
// yields no target range, exactly as TS `targetRangeSpan` returns null.
import 'package:taleweaver/src/core/digital/map_before_input.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:test/test.dart';

/// Stand-ins for the TS fixture's DOM text nodes.
enum _Node { a, b, outside }

/// A `StaticRange`-shaped record.
typedef _StaticRange = ({
  _Node startContainer,
  int startOffset,
  _Node endContainer,
  int endOffset,
});

Position? _domToPosition(_Node node, int off) => switch (node) {
      _Node.a => createPosition(asBlockId('b1'), off),
      _Node.b => createPosition(asBlockId('b1'), 5 + off),
      _Node.outside => null,
    };

final Selection _sel = createSpan(
  createPosition(asBlockId('b1'), 1),
  createPosition(asBlockId('b1'), 4),
);

_StaticRange _rangeFor(
        _Node startNode, int startOffset, _Node endNode, int endOffset) =>
    (
      startContainer: startNode,
      startOffset: startOffset,
      endContainer: endNode,
      endOffset: endOffset,
    );

/// TS `targetRangeSpan`: the FIRST range mapped to a span, or none when it is
/// absent / unmappable.
List<Selection> _targetRanges(List<_StaticRange> ranges) {
  if (ranges.isEmpty) return const [];
  final r = ranges.first;
  final start = _domToPosition(r.startContainer, r.startOffset);
  final end = _domToPosition(r.endContainer, r.endOffset);
  if (start == null || end == null) return const [];
  return [createSpan(start, end)];
}

/// `fakeInput(inputType, init)` + the TS `CTX` (live selection [_sel]).
/// [dataTransfer] is the `text/plain` flavor of the stub `DataTransfer`
/// (null = no `dataTransfer`, absent or `null` alike).
DigitalInputEvent _fakeInput(
  String inputType, {
  String? data,
  List<_StaticRange> targetRanges = const [],
  Map<String, String>? dataTransfer,
}) =>
    DigitalInputEvent(
      inputType: inputType,
      data: data,
      dataTransferText:
          dataTransfer == null ? null : (dataTransfer['text/plain'] ?? ''),
      selection: _sel,
      targetRanges: _targetRanges(targetRanges),
    );

EditorAction? _map(DigitalInputEvent e) => mapBeforeInput(e);

Matcher _insertText(String text) => isA<InsertTextAction>()
    .having((a) => a.text, 'text', text)
    .having((a) => a.userInput, 'userInput', isTrue);

Matcher _deleteRange(Selection span) =>
    isA<DeleteRangeAction>().having((a) => a.span, 'span', span);

Matcher _toggleStyle(String style) =>
    isA<ToggleStyleAction>().having((a) => a.style, 'style', style);

Matcher _deleteWord(String direction) =>
    isA<DeleteWordAction>().having((a) => a.direction, 'direction', direction);

void main() {
  group('mapBeforeInput — core table (2d)', () {
    test('insertText with data → INSERT_TEXT', () {
      expect(_map(_fakeInput('insertText', data: 'x')), _insertText('x'));
    });

    test('insertText with null data and no fallback → null', () {
      expect(_map(_fakeInput('insertText', data: null)), isNull);
    });

    test(
        'insertText with null data but dataTransfer text/plain fallback → '
        'INSERT_TEXT', () {
      final e = _fakeInput('insertText',
          data: null, dataTransfer: {'text/plain': 'fb'});
      expect(_map(e), _insertText('fb'));
    });

    test(
        'insertText with null data and an ABSENT (undefined) dataTransfer → '
        'null, no throw', () {
      // The Dart projection has no undefined/null distinction: an absent
      // `dataTransfer` is a null `dataTransferText`.
      const e = DigitalInputEvent(
          inputType: 'insertText', data: null, dataTransferText: null);
      expect(() => mapBeforeInput(e), returnsNormally);
      expect(mapBeforeInput(e), isNull);
    });

    test('insertCompositionText → null (compositionend handles it)', () {
      expect(_map(_fakeInput('insertCompositionText', data: 'あ')), isNull);
    });

    test(
        'insertLineBreak (Shift+Enter) → INSERT_LINE_BREAK, a soft break '
        'inside the paragraph', () {
      expect(_map(_fakeInput('insertLineBreak')), isA<InsertLineBreakAction>());
    });

    test('insertParagraph → SPLIT_NODE', () {
      expect(_map(_fakeInput('insertParagraph')), isA<SplitNodeAction>());
    });

    test(
        'insertFromPaste → null (the `paste` ClipboardEvent is the single '
        'paste source; C1)', () {
      // Even WITH usable text/plain, beforeinput must not map paste to an
      // action: the controller's `paste` handler already dispatches PASTE, so
      // mapping here too would insert the text twice.
      final e =
          _fakeInput('insertFromPaste', dataTransfer: {'text/plain': 'pasted'});
      expect(_map(e), isNull);
    });

    test(
        'insertFromDrop with text/plain → PASTE (drop has no ClipboardEvent '
        'peer; beforeinput owns it)', () {
      final e =
          _fakeInput('insertFromDrop', dataTransfer: {'text/plain': 'dropped'});
      expect(
          _map(e),
          isA<PasteAction>()
              .having((a) => a.text, 'text', 'dropped')
              .having((a) => a.html, 'html', isNull)
              .having((a) => a.clip, 'clip', isNull));
    });

    test('deleteContentBackward → DELETE_BACKWARD', () {
      expect(_map(_fakeInput('deleteContentBackward')),
          isA<DeleteBackwardAction>());
    });

    test('deleteContentForward → DELETE_FORWARD', () {
      expect(
          _map(_fakeInput('deleteContentForward')), isA<DeleteForwardAction>());
    });

    test('deleteByCut → DELETE_RANGE over the live selection', () {
      expect(_map(_fakeInput('deleteByCut')), _deleteRange(_sel));
    });

    test('deleteByDrag → DELETE_RANGE over the live selection', () {
      expect(_map(_fakeInput('deleteByDrag')), _deleteRange(_sel));
    });

    test('formatBold → TOGGLE_STYLE bold', () {
      expect(_map(_fakeInput('formatBold')), _toggleStyle('bold'));
    });

    test('formatItalic → TOGGLE_STYLE italic', () {
      expect(_map(_fakeInput('formatItalic')), _toggleStyle('italic'));
    });

    test('formatUnderline → TOGGLE_STYLE underline', () {
      expect(_map(_fakeInput('formatUnderline')), _toggleStyle('underline'));
    });

    test('formatStrikeThrough → TOGGLE_STYLE strikethrough', () {
      expect(_map(_fakeInput('formatStrikeThrough')),
          _toggleStyle('strikethrough'));
    });

    test('historyUndo → UNDO', () {
      expect(_map(_fakeInput('historyUndo')), isA<UndoAction>());
    });

    test('historyRedo → REDO', () {
      expect(_map(_fakeInput('historyRedo')), isA<RedoAction>());
    });

    test('unknown inputType → null', () {
      expect(_map(_fakeInput('insertFromYank')), isNull);
    });
  });

  group(
      'mapBeforeInput — target-range deletes (F10) and replacement/dictation '
      '(F9)', () {
    test(
        'deleteWordBackward with a target range → DELETE_RANGE over that range',
        () {
      final e = _fakeInput('deleteWordBackward',
          targetRanges: [_rangeFor(_Node.a, 0, _Node.a, 3)]);
      expect(
          _map(e),
          _deleteRange(createSpan(createPosition(asBlockId('b1'), 0),
              createPosition(asBlockId('b1'), 3))));
    });

    test(
        'deleteWordBackward with no target range → DELETE_WORD backward '
        'fallback', () {
      expect(_map(_fakeInput('deleteWordBackward')), _deleteWord('backward'));
    });

    test(
        'deleteWordForward with no target range → DELETE_WORD forward '
        'fallback', () {
      expect(_map(_fakeInput('deleteWordForward')), _deleteWord('forward'));
    });

    test(
        'deleteSoftLineBackward with an unmappable target range → '
        'DELETE_BACKWARD fallback', () {
      // OUTSIDE maps to null → targetRangeSpan returns null → fallback.
      final e = _fakeInput('deleteSoftLineBackward',
          targetRanges: [_rangeFor(_Node.outside, 0, _Node.outside, 2)]);
      expect(_map(e), isA<DeleteBackwardAction>());
    });

    test(
        'deleteHardLineForward with a target range → DELETE_RANGE over that '
        'range', () {
      final e = _fakeInput('deleteHardLineForward',
          targetRanges: [_rangeFor(_Node.b, 0, _Node.b, 5)]);
      expect(
          _map(e),
          _deleteRange(createSpan(createPosition(asBlockId('b1'), 5),
              createPosition(asBlockId('b1'), 10))));
    });

    test(
        'insertReplacementText → DELETE_RANGE over the target range; '
        'replacementInsertText exposes the insert', () {
      final e = _fakeInput('insertReplacementText',
          data: 'fixed', targetRanges: [_rangeFor(_Node.a, 0, _Node.a, 5)]);
      expect(
          _map(e),
          _deleteRange(createSpan(createPosition(asBlockId('b1'), 0),
              createPosition(asBlockId('b1'), 5))));
      expect(replacementInsertText(e), 'fixed');
    });

    test('insertReplacementText with no target range → null (no delete)', () {
      final e = _fakeInput('insertReplacementText', data: 'fixed');
      expect(_map(e), isNull);
    });

    test('replacementInsertText returns null for a non-replacement event', () {
      expect(
          replacementInsertText(_fakeInput('insertText', data: 'x')), isNull);
    });

    test(
        'replacementInsertText falls back to dataTransfer text/plain when '
        'e.data is null (D2)', () {
      // Some engines deliver the replacement payload only via dataTransfer
      // (e.data null). Without the fallback the mapped DELETE_RANGE runs but
      // the follow-on INSERT_TEXT is skipped → text vanishes.
      final e = _fakeInput('insertReplacementText',
          data: null, dataTransfer: {'text/plain': 'fixed'});
      expect(replacementInsertText(e), 'fixed');
    });

    test(
        'replacementInsertText returns null when e.data is null and '
        'dataTransfer is absent (D2)', () {
      final e =
          _fakeInput('insertReplacementText', data: null, dataTransfer: null);
      expect(replacementInsertText(e), isNull);
    });
  });
}
