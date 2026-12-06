library;

import '../editor/editor_action.dart';
import '../state/block_position.dart';

/// The DOM-free projection of a `beforeinput` `InputEvent` plus the TS
/// `MapBeforeInputCtx`.
///
/// - [data] is `InputEvent.data`.
/// - [dataTransferText] is `dataTransfer.getData('text/plain')` (null when the
///   event has no `dataTransfer`).
/// - [selection] is the controller's live selection (`ctx.selection`); only
///   `deleteByCut` / `deleteByDrag` consume it.
/// - [targetRanges] is `getTargetRanges()` already mapped through
///   `ctx.domToPosition` (a range whose ends cannot be mapped must be
///   omitted by the host).
class DigitalInputEvent {
  final String inputType;
  final String? data;
  final String? dataTransferText;
  final Selection? selection;

  /// DOM `getTargetRanges()` projected into document positions. Browsers can
  /// provide multiple ranges for replacement/deletion; the editor contract
  /// consumes the first valid range when no explicit selection is supplied.
  final List<Selection> targetRanges;
  const DigitalInputEvent(
      {required this.inputType,
      this.data,
      this.dataTransferText,
      this.selection,
      this.targetRanges = const []});
}

/// The first target range (TS `targetRangeSpan`), or null when absent. Like
/// the TS mapper this never falls back to the live selection: word / line
/// deletes then use their caret-relative fallback action instead.
Selection? _effectiveSelection(DigitalInputEvent event) =>
    event.targetRanges.isEmpty ? null : event.targetRanges.first;

/// Text inserted via `dataTransfer` when `data` is null (Safari dictation /
/// replacement). An empty payload counts as absent.
String? _insertedTextFallback(DigitalInputEvent event) {
  final text = event.dataTransferText;
  return text == null || text.isEmpty ? null : text;
}

/// For `insertReplacementText`, the controller needs both the delete
/// (returned by [mapBeforeInput]) and the replacement insert: this exposes the
/// replacement text so the follow-on `INSERT_TEXT` can be dispatched. Returns
/// null when [event] is not a replacement event.
///
/// Falls back to the `dataTransfer` `text/plain` payload when `data` is null:
/// some engines deliver the replacement only there.
String? replacementInsertText(DigitalInputEvent event) {
  if (event.inputType != 'insertReplacementText') return null;
  if (event.data != null) return event.data;
  return _insertedTextFallback(event);
}

EditorAction? mapBeforeInput(DigitalInputEvent event) {
  switch (event.inputType) {
    case 'insertText':
      // User typing: input rules and triggers apply.
      if (event.data != null) {
        return InsertTextAction(event.data!, userInput: true);
      }
      final text = _insertedTextFallback(event);
      return text == null ? null : InsertTextAction(text, userInput: true);
    case 'insertFromPaste':
      // Native paste is handled by the ClipboardEvent listener; mapping it
      // here would dispatch the same insertion twice.
      return null;
    case 'insertLineBreak':
      // Shift+Enter: a soft break, never a new paragraph.
      return const InsertLineBreakAction();
    case 'insertParagraph':
      return const SplitNodeAction();
    case 'insertCompositionText':
      return null;
    case 'insertFromDrop':
      // Drop has no ClipboardEvent peer, so beforeinput owns it.
      final dropText = event.dataTransferText;
      return dropText == null || dropText.isEmpty
          ? null
          : PasteTextAction(dropText);
    case 'insertReplacementText':
      final selection = _effectiveSelection(event);
      return selection == null ? null : DeleteRangeAction(selection);
    case 'deleteContentBackward':
      return const DeleteBackwardAction();
    case 'deleteContentForward':
      return const DeleteForwardAction();
    case 'deleteWordBackward':
      final selection = _effectiveSelection(event);
      return selection == null
          ? const DeleteWordAction('backward')
          : DeleteRangeAction(selection);
    case 'deleteWordForward':
      final selection = _effectiveSelection(event);
      return selection == null
          ? const DeleteWordAction('forward')
          : DeleteRangeAction(selection);
    case 'deleteSoftLineBackward':
    case 'deleteHardLineBackward':
      final selection = _effectiveSelection(event);
      return selection == null
          ? const DeleteBackwardAction()
          : DeleteRangeAction(selection);
    case 'deleteSoftLineForward':
    case 'deleteHardLineForward':
      final selection = _effectiveSelection(event);
      return selection == null
          ? const DeleteForwardAction()
          : DeleteRangeAction(selection);
    case 'deleteByCut':
    case 'deleteByDrag':
      // Cut/drag are anchored to the controller's current selection. Unlike
      // word/line deletion, the TypeScript mapper deliberately ignores
      // targetRanges for these gestures.
      final selection = event.selection;
      return selection == null ? null : DeleteRangeAction(selection);
    case 'formatBold':
      return const ToggleStyleAction('bold');
    case 'formatItalic':
      return const ToggleStyleAction('italic');
    case 'formatUnderline':
      return const ToggleStyleAction('underline');
    case 'formatStrikeThrough':
      return const ToggleStyleAction('strikethrough');
    case 'historyUndo':
      return const UndoAction();
    case 'historyRedo':
      return const RedoAction();
    default:
      return null;
  }
}
