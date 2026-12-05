/// DOM-free text diff used to read back native contenteditable edits.
///
/// When the browser changes a block's text outside the `beforeinput` pipeline
/// (spellcheck / autocorrect replacement without target ranges, a
/// non-cancelable input, an unmapped input type), the host reads the block's
/// DOM text back and turns the difference into ONE model replacement.
library;

/// One replacement turning `before` into `after`: the UTF-16 range
/// `[start, end)` of `before` is replaced by [text].
class DomTextChange {
  /// Start offset (in both strings).
  final int start;

  /// End offset in the old (model) text.
  final int end;

  /// The replacement text (empty for a pure deletion).
  final String text;

  const DomTextChange({
    required this.start,
    required this.end,
    required this.text,
  });

  /// True when the change only deletes text.
  bool get isDeletion => text.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is DomTextChange &&
      other.start == start &&
      other.end == end &&
      other.text == text;

  @override
  int get hashCode => Object.hash(start, end, text);

  @override
  String toString() => 'DomTextChange($start, $end, "$text")';
}

/// The smallest replacement turning [before] (the model text) into [after]
/// (the text the DOM now shows), or null when they are equal.
///
/// The common prefix wins by default. A repeated character makes the change
/// ambiguous ("aa" → "aaa" may have inserted at 0, 1 or 2): when [caret] (the
/// DOM caret offset in [after], after the edit) lies before the changed
/// region, the region slides left while the text allows, so the change ends
/// at the caret — where the user actually typed. A change never splits a
/// UTF-16 surrogate pair.
DomTextChange? diffDomText(String before, String after, {int? caret}) {
  if (before == after) return null;
  final minLength = before.length < after.length ? before.length : after.length;
  var start = 0;
  while (start < minLength &&
      before.codeUnitAt(start) == after.codeUnitAt(start)) {
    start++;
  }
  var endBefore = before.length;
  var endAfter = after.length;
  while (endBefore > start &&
      endAfter > start &&
      before.codeUnitAt(endBefore - 1) == after.codeUnitAt(endAfter - 1)) {
    endBefore--;
    endAfter--;
  }
  if (caret != null) {
    while (endAfter > caret &&
        start > 0 &&
        before.codeUnitAt(endBefore - 1) == after.codeUnitAt(endAfter - 1)) {
      start--;
      endBefore--;
      endAfter--;
    }
  }
  // Never cut a surrogate pair: widen to whole code points.
  if (start > 0 && _isLowSurrogate(before, start)) {
    start--;
  }
  if (endBefore < before.length &&
      endAfter < after.length &&
      _isLowSurrogate(before, endBefore) &&
      _isLowSurrogate(after, endAfter)) {
    endBefore++;
    endAfter++;
  }
  return DomTextChange(
    start: start,
    end: endBefore,
    text: after.substring(start, endAfter),
  );
}

bool _isLowSurrogate(String s, int index) {
  if (index < 0 || index >= s.length) return false;
  final unit = s.codeUnitAt(index);
  return unit >= 0xDC00 && unit <= 0xDFFF;
}
