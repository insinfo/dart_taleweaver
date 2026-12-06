// Port of `editor/actions/object-range-edits.test.ts` — range edits touching
// an OBJECT block (a horizontal line / a 1×1 table).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/extract_fragment.dart';
import 'package:taleweaver/src/core/state/serialize/fragment_clip.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/state/table_context.dart';

import 'support/document_builders.dart';
import 'support/editor_actions_helpers.dart';

Position _at(String b, int o) => Position(blockId: BlockId(b), offset: o);
Selection _sel(Position a, Position f) => Selection(anchor: a, focus: f);

/// "abcd" | <objects> | "efgh".
State _doc(List<String> kinds) {
  final ids = [
    'p0',
    for (var i = 0; i < kinds.length; i++) i == 0 ? 'obj' : 'obj${i + 1}',
    'p1'
  ];
  String? prev(int i) => i - 1 >= 0 ? ids[i - 1] : null;
  String? next(int i) => i + 1 < ids.length ? ids[i + 1] : null;
  final objects = <Block>[];
  for (var k = 0; k < kinds.length; k++) {
    final oid = ids[k + 1];
    final suffix = k == 0 ? '' : '${k + 1}';
    if (kinds[k] == 'hr') {
      objects.add(buildBlock(
          id: oid,
          type: 'horizontal-line',
          parentId: 'doc',
          prevSiblingId: prev(k + 1),
          nextSiblingId: next(k + 1)));
      continue;
    }
    objects.addAll([
      buildBlock(
          id: oid,
          type: 'table',
          parentId: 'doc',
          prevSiblingId: prev(k + 1),
          nextSiblingId: next(k + 1),
          firstChildId: 'r$suffix',
          lastChildId: 'r$suffix',
          attrs: {
            'columnWidths': [1]
          }),
      buildBlock(
          id: 'r$suffix',
          type: 'table-row',
          parentId: oid,
          firstChildId: 'c$suffix',
          lastChildId: 'c$suffix'),
      buildBlock(
          id: 'c$suffix',
          type: 'table-cell',
          parentId: 'r$suffix',
          firstChildId: 'cp$suffix',
          lastChildId: 'cp$suffix'),
      buildBlock(
          id: 'cp$suffix',
          type: 'paragraph',
          parentId: 'c$suffix',
          inlineContent: inlineContent([text('xy')])),
    ]);
  }
  return buildDocument(rootId: 'doc', blocks: [
    buildBlock(
        id: 'doc', type: 'document', firstChildId: 'p0', lastChildId: 'p1'),
    buildBlock(
        id: 'p0',
        type: 'paragraph',
        parentId: 'doc',
        nextSiblingId: next(0),
        inlineContent: inlineContent([text('abcd')])),
    ...objects,
    buildBlock(
        id: 'p1',
        type: 'paragraph',
        parentId: 'doc',
        prevSiblingId: prev(ids.length - 1),
        inlineContent: inlineContent([text('efgh')])),
  ]);
}

/// A text block's runs: ~struck~, +inserted+, *bold* (^ = formatting suggestion).
String _runs(State document, BlockId blockId) {
  final items = getBlock(document, blockId)?.inlineContent?.items ?? const [];
  return items.map((it) {
    if (it is! TextItem) return '□';
    var t = it.text;
    if (it.attrs['bold'] == true) t = '*$t*';
    if (it.attrs.keys.any(isFormattingSuggestionKey)) t = '^$t';
    if (it.attrs[insertionSuggestionAttr] != null) t = '+$t+';
    if (it.attrs[deletionSuggestionAttr] != null) t = '~$t~';
    return t;
  }).join();
}

String _show(State document) => bodyBlockIds(document).map((b) {
      final block = getBlock(document, b);
      if (block?.inlineContent != null) return '"${_runs(document, b)}"';
      if (block?.type != 'table') return '[hr]';
      final cells = [
        for (final r in getChildIds(document, b))
          for (final c in getChildIds(document, r)) ...getChildIds(document, c)
      ];
      return '[table ${cells.map((p) => '"${_runs(document, p)}"').join(' ')}]';
    }).join(' | ');

String _caret(Editor editor) {
  final a = editor.selection.anchor;
  final f = editor.selection.focus;
  if (a.blockId != f.blockId || a.offset != f.offset) {
    return 'range ${a.blockId.value}:${a.offset}→${f.blockId.value}:${f.offset}';
  }
  final block = getBlock(editor.document, f.blockId);
  if (block?.inlineContent == null) {
    return 'INVALID ${f.blockId.value}:${f.offset}';
  }
  return '"${_runs(editor.document, f.blockId)}"@${f.offset}';
}

Selection _range(String kind, String where) {
  final inObj = kind == 'hr' ? _at('obj', 0) : _at('cp', 1);
  if (where == 'across') return _sel(_at('p0', 1), _at('p1', 2));
  return where == 'from'
      ? _sel(inObj, _at('p1', 2))
      : _sel(_at('p0', 1), inObj);
}

String _clipOf(String t) {
  final src = buildDocument(rootId: 'doc', blocks: [
    buildBlock(
        id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
    buildBlock(
        id: 'p',
        type: 'paragraph',
        parentId: 'doc',
        inlineContent: inlineContent([text(t)])),
  ]);
  return encodeFragmentClip(
      extractFragment(src, _sel(_at('p', 0), _at('p', t.length))));
}

final Map<String, EditorAction> _actions = {
  'DEL': const DeleteBackwardAction(),
  'TYPE': const InsertTextAction('X'),
  'PASTE': const PasteAction(text: 'X'),
  'ENTER': const SplitNodeAction(),
  'BOLD': const ToggleStyleAction('bold'),
  'RICH': PasteAction(clip: _clipOf('X')),
};

String _run(State document, Selection selection, String mode, String action) {
  final cfg = mode == 'direct' ? config : suggestingConfig();
  final start = createEditor(cfg,
      document: document, selection: _sel(_at('p0', 0), _at('p0', 0)));
  start.dispatch(SetSelectionAction(selection));
  start.dispatch(_actions[action]!);
  return '${_show(start.document)}  ${_caret(start)}';
}

const Map<String, String> _expected = {
  'hr direct across DEL': '"agh"  "agh"@1',
  'hr direct across TYPE': '"aXgh"  "aXgh"@2',
  'hr direct across PASTE': '"aXgh"  "aXgh"@2',
  'hr direct across ENTER': '"a" | "gh"  "gh"@0',
  'hr direct across BOLD': '"a*bcd*" | [hr] | "*ef*gh"  range p0:1→p1:2',
  'hr direct from DEL': '"abcd" | "gh"  "gh"@0',
  'hr direct from TYPE': '"abcd" | "Xgh"  "Xgh"@1',
  'hr direct from PASTE': '"abcd" | "Xgh"  "Xgh"@1',
  'hr direct from ENTER': '"abcd" | "" | "gh"  "gh"@0',
  'hr direct from BOLD': '"abcd" | [hr] | "*ef*gh"  range obj:0→p1:2',
  'hr direct to DEL': '"a" | "efgh"  "a"@1',
  'hr direct to TYPE': '"aX" | "efgh"  "aX"@2',
  'hr direct to PASTE': '"aX" | "efgh"  "aX"@2',
  'hr direct to ENTER': '"a" | "" | "efgh"  ""@0',
  'hr direct to BOLD': '"a*bcd*" | [hr] | "efgh"  range p0:1→obj:0',
  'hr suggest across DEL': '"a~bcd~" | [hr] | "~ef~gh"  "a~bcd~"@1',
  'hr suggest across TYPE': '"a+X+~bcd~" | [hr] | "~ef~gh"  "a+X+~bcd~"@2',
  'hr suggest across PASTE': '"a+X+~bcd~" | [hr] | "~ef~gh"  "a+X+~bcd~"@2',
  'hr suggest across ENTER': '"a~bcd~" | [hr] | "~ef~" | "gh"  "gh"@0',
  'hr suggest across BOLD': '"a^bcd" | [hr] | "^efgh"  range p0:1→p1:2',
  'hr suggest from DEL': '"abcd" | [hr] | "~ef~gh"  "~ef~gh"@0',
  'hr suggest from TYPE': '"abcd" | [hr] | "+X+~ef~gh"  "+X+~ef~gh"@1',
  'hr suggest from PASTE': '"abcd" | [hr] | "+X+~ef~gh"  "+X+~ef~gh"@1',
  'hr suggest from ENTER': '"abcd" | [hr] | "~ef~" | "gh"  "gh"@0',
  'hr suggest from BOLD': '"abcd" | [hr] | "^efgh"  range obj:0→p1:2',
  'hr suggest to DEL': '"a~bcd~" | [hr] | "efgh"  "a~bcd~"@1',
  'hr suggest to TYPE': '"a+X+~bcd~" | [hr] | "efgh"  "a+X+~bcd~"@2',
  'hr suggest to PASTE': '"a+X+~bcd~" | [hr] | "efgh"  "a+X+~bcd~"@2',
  'hr suggest to ENTER': '"a~bcd~" | "" | [hr] | "efgh"  ""@0',
  'hr suggest to BOLD': '"a^bcd" | [hr] | "efgh"  range p0:1→obj:0',
  'table direct across DEL': '"agh"  "agh"@1',
  'table direct across TYPE': '"aXgh"  "aXgh"@2',
  'table direct across PASTE': '"aXgh"  "aXgh"@2',
  'table direct across ENTER': '"a" | "gh"  "gh"@0',
  'table direct across BOLD':
      '"a*bcd*" | [table "*xy*"] | "*ef*gh"  range p0:1→p1:2',
  'table direct from DEL': '"abcd" | "gh"  "gh"@0',
  'table direct from TYPE': '"abcd" | "Xgh"  "Xgh"@1',
  'table direct from PASTE': '"abcd" | "Xgh"  "Xgh"@1',
  'table direct from ENTER': '"abcd" | "" | "gh"  "gh"@0',
  'table direct from BOLD':
      '"abcd" | [table "*xy*"] | "*ef*gh"  range obj:0→p1:2',
  'table direct to DEL': '"a" | "efgh"  "a"@1',
  'table direct to TYPE': '"aX" | "efgh"  "aX"@2',
  'table direct to PASTE': '"aX" | "efgh"  "aX"@2',
  'table direct to ENTER': '"a" | "" | "efgh"  ""@0',
  'table direct to BOLD':
      '"a*bcd*" | [table "*xy*"] | "efgh"  range p0:1→obj:0',
  'table suggest across DEL':
      '"a~bcd~" | [table "~xy~"] | "~ef~gh"  "a~bcd~"@1',
  'table suggest across TYPE':
      '"a+X+~bcd~" | [table "~xy~"] | "~ef~gh"  "a+X+~bcd~"@2',
  'table suggest across PASTE':
      '"a+X+~bcd~" | [table "~xy~"] | "~ef~gh"  "a+X+~bcd~"@2',
  'table suggest across ENTER':
      '"a~bcd~" | [table "~xy~"] | "~ef~" | "gh"  "gh"@0',
  'table suggest across BOLD':
      '"a^bcd" | [table "^xy"] | "^efgh"  range p0:1→p1:2',
  'table suggest from DEL': '"abcd" | [table "~xy~"] | "~ef~gh"  "~ef~gh"@0',
  'table suggest from TYPE':
      '"abcd" | [table "~xy~"] | "+X+~ef~gh"  "+X+~ef~gh"@1',
  'table suggest from PASTE':
      '"abcd" | [table "~xy~"] | "+X+~ef~gh"  "+X+~ef~gh"@1',
  'table suggest from ENTER': '"abcd" | [table "~xy~"] | "~ef~" | "gh"  "gh"@0',
  'table suggest from BOLD':
      '"abcd" | [table "^xy"] | "^efgh"  range obj:0→p1:2',
  'table suggest to DEL': '"a~bcd~" | [table "~xy~"] | "efgh"  "a~bcd~"@1',
  'table suggest to TYPE':
      '"a+X+~bcd~" | [table "~xy~"] | "efgh"  "a+X+~bcd~"@2',
  'table suggest to PASTE':
      '"a+X+~bcd~" | [table "~xy~"] | "efgh"  "a+X+~bcd~"@2',
  'table suggest to ENTER': '"a~bcd~" | "" | [table "~xy~"] | "efgh"  ""@0',
  'table suggest to BOLD': '"a^bcd" | [table "^xy"] | "efgh"  range p0:1→obj:0',
  'hr direct across RICH': '"aXgh"  "aXgh"@2',
  'hr direct from RICH': '"abcd" | "Xgh"  "Xgh"@1',
  'hr direct to RICH': '"aX" | "efgh"  "aX"@2',
  'hr suggest across RICH': '"a+X+~bcd~" | [hr] | "~ef~gh"  "a+X+~bcd~"@2',
  'hr suggest from RICH': '"abcd" | [hr] | "+X+~ef~gh"  "+X+~ef~gh"@1',
  'hr suggest to RICH': '"a+X+~bcd~" | [hr] | "efgh"  "a+X+~bcd~"@2',
  'table direct across RICH': '"aXgh"  "aXgh"@2',
  'table direct from RICH': '"abcd" | "Xgh"  "Xgh"@1',
  'table direct to RICH': '"aX" | "efgh"  "aX"@2',
  'table suggest across RICH':
      '"a+X+~bcd~" | [table "~xy~"] | "~ef~gh"  "a+X+~bcd~"@2',
  'table suggest from RICH':
      '"abcd" | [table "~xy~"] | "+X+~ef~gh"  "+X+~ef~gh"@1',
  'table suggest to RICH':
      '"a+X+~bcd~" | [table "~xy~"] | "efgh"  "a+X+~bcd~"@2',
};

void main() {
  group('range edits touching an object (horizontal line / table)', () {
    for (final kind in const ['hr', 'table']) {
      for (final mode in const ['direct', 'suggest']) {
        for (final where in const ['across', 'from', 'to']) {
          for (final action in _actions.keys) {
            final key = '$kind $mode $where $action';
            test(key, () {
              expect(_run(_doc([kind]), _range(kind, where), mode, action),
                  _expected[key]);
            });
          }
        }
      }
    }

    test(
        'a cross-block type-over / rich paste (no object) leaves the caret in the surviving block',
        () {
      expect(_run(_doc([]), _sel(_at('p0', 1), _at('p1', 2)), 'direct', 'TYPE'),
          '"aXgh"  "aXgh"@2');
      expect(_run(_doc([]), _sel(_at('p0', 1), _at('p1', 2)), 'direct', 'RICH'),
          '"aXgh"  "aXgh"@2');
    });

    test(
        'two object endpoints (in a table → on a rule): both go; the caret lands in the text after them',
        () {
      final sel = _sel(_at('cp', 1), _at('obj2', 0));
      expect(_run(_doc(['table', 'hr']), sel, 'direct', 'DEL'),
          '"abcd" | "efgh"  "efgh"@0');
      expect(_run(_doc(['table', 'hr']), sel, 'direct', 'TYPE'),
          '"abcd" | "Xefgh"  "Xefgh"@1');
      // Divergence (tw_doc storage): the TS read model synthesizes an
      // implicit empty ¶ between the table and the rule (invariant I), where
      // the caret lands; tw_doc stores none, so the caret lands in "efgh".
      expect(_run(_doc(['table', 'hr']), sel, 'suggest', 'DEL'),
          '"abcd" | [table "~xy~"] | [hr] | "efgh"  "efgh"@0');
    });

    test(
        "extending from a lifted anchor restarts from the user's own: back in the table selects from the original caret",
        () {
      final e = createEditor(config,
          document: _doc(['table']),
          selection: _sel(_at('cp', 1), _at('cp', 1)));
      e.dispatch(SetSelectionAction(_sel(e.selection.anchor, _at('p1', 2))));
      expect(e.selection, _sel(_at('obj', 0), _at('p1', 2)));
      e.dispatch(SetSelectionAction(_sel(e.selection.anchor, _at('cp', 2))));
      expect(e.selection, _sel(_at('cp', 1), _at('cp', 2)));
      e.dispatch(SetSelectionAction(_sel(e.selection.anchor, _at('p1', 2))));
      e.dispatch(const ToggleStyleAction('bold'));
      e.dispatch(SetSelectionAction(_sel(e.selection.anchor, _at('cp', 2))));
      expect(e.selection, _sel(_at('cp', 2), _at('cp', 2)));
    });
  });
}
