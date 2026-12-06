/// Word's "Pincel de formatação" (format painter): capture the paragraph and
/// character formatting at the selection, then apply it to another selection
/// as ONE undo step.
///
/// Pure model code (the word editor shell owns the click / double-click /
/// Esc interaction).
library;

import '../components/paragraph_format_attrs.dart';
import '../state/block.dart';
import '../state/block_position.dart';
import '../state/inline_content.dart';
import '../state/named_styles.dart';
import '../state/state.dart';
import 'editor_action.dart';
import 'paragraph_style_reducer.dart' show selectionFormatting;

/// The character attrs the painter copies (and clears when the source lacks
/// them).
const List<String> formatPainterRunKeys = [
  'bold',
  'italic',
  'underline',
  'strikethrough',
  'color',
  'backgroundColor',
  'highlight',
  'fontSize',
  'fontFamily',
  'textTransform',
  'verticalAlign',
  'smallCaps',
  'hidden',
  'letterSpacing',
  characterStyleAttr,
];

/// The captured formatting.
class FormatPainterSnapshot {
  /// The source paragraph's style (`Normal`, `Heading2`, `Quote`, …).
  final String styleId;

  /// Its direct paragraph attrs ([paragraphFormatKeys]).
  final Map<String, dynamic> paragraph;

  /// The source run's character attrs ([formatPainterRunKeys]).
  final Map<String, dynamic> run;

  const FormatPainterSnapshot({
    required this.styleId,
    this.paragraph = const {},
    this.run = const {},
  });
}

/// The formatting at [selection]'s start in [state].
FormatPainterSnapshot captureFormat(State state, Selection selection) {
  final format = selectionFormatting(state, selection);
  final start = isCollapsed(selection) ? selection.focus : _start(selection);
  final block = resolveBlock(state, start.blockId)?.block;
  final run = <String, dynamic>{
    for (final key in formatPainterRunKeys)
      if (format.run[key] != null) key: format.run[key],
  };
  // `selectionFormatting` skips the character style; read it directly.
  final charStyle = _charStyleAt(block, start.offset);
  if (charStyle != null) run[characterStyleAttr] = charStyle;
  return FormatPainterSnapshot(
    styleId: block == null ? normalStyleId : paragraphStyleIdOf(block),
    paragraph: format.paragraph,
    run: run,
  );
}

Position _start(Selection s) {
  final a = s.anchor;
  final f = s.focus;
  if (a.blockId == f.blockId) return a.offset <= f.offset ? a : f;
  return a; // Cross-block: the anchor side is good enough for the source.
}

String? _charStyleAt(Block? block, int offset) {
  final content = block?.inlineContent;
  if (content == null) return null;
  var pos = 0;
  TextItem? last;
  for (final item in content.items) {
    final len = item is TextItem ? item.text.length : 1;
    if (item is TextItem) {
      last = item;
      if (offset < pos + len) break;
    }
    pos += len;
  }
  final id = last?.attrs[characterStyleAttr];
  return id is String && id.isNotEmpty ? id : null;
}

/// Whether painting onto [target] carries the paragraph formatting: a caret
/// (Word paints the paragraph), a selection across paragraphs, or one
/// covering a whole paragraph.
bool formatPainterAppliesParagraph(State state, Selection target) {
  if (isCollapsed(target)) return true;
  if (target.anchor.blockId != target.focus.blockId) return true;
  final block = resolveBlock(state, target.focus.blockId)?.block;
  final content = block?.inlineContent;
  if (content == null) return true;
  final lo = target.anchor.offset < target.focus.offset
      ? target.anchor.offset
      : target.focus.offset;
  final hi = target.anchor.offset < target.focus.offset
      ? target.focus.offset
      : target.anchor.offset;
  return lo == 0 && hi >= inlineContentLength(content);
}

/// The action painting [snapshot] onto the current selection of [state]:
/// paragraph style + direct paragraph attrs (see
/// [formatPainterAppliesParagraph]) and the character attrs (a caret takes
/// them as typing attrs). One undo step.
EditorAction applyFormatAction(
    FormatPainterSnapshot snapshot, State state, Selection target) {
  final paragraph = formatPainterAppliesParagraph(state, target);
  return TransactionAction((tx) {
    if (paragraph) {
      tx.dispatch(ApplyNamedStyleAction(snapshot.styleId));
      final attrs = <String, dynamic>{
        for (final key in paragraphFormatKeys) key: snapshot.paragraph[key],
      };
      tx.dispatch(SetParagraphAttrsAction(attrs));
    }
    tx.dispatch(SetCharacterFormatAction({
      for (final key in formatPainterRunKeys) key: snapshot.run[key],
    }));
  });
}
