// Parity port of `editor/marks.test.ts`.
//
// Divergences: no implicit final section (top-level paragraphs are the
// root's children); `MarkDom` carries `cssClass` (TS `class`).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/foreign_change.dart';
import 'package:taleweaver/src/core/editor/typing_attrs.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/active_formatting.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/mark_ranges.dart';
import 'package:taleweaver/src/core/state/ops/extract_fragment.dart';
import 'package:taleweaver/src/core/state/serialize/binary_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/fragment_clip.dart';
import 'package:taleweaver/src/core/state/serialize/json_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/serializer_registry.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/styles/style.dart';

EditorConfig _makeConfig({String? suggestingAuthor, AttrRegistry? attrs}) {
  final attrRegistry = attrs ?? _makeAttrs();
  return EditorConfig(
    componentRegistry: _components,
    attrRegistry: attrRegistry,
    containerWidth: 800,
    suggestingAuthor: suggestingAuthor,
  );
}

final ComponentRegistry _components = createDefaultComponentRegistry();

AttrRegistry _makeAttrs() {
  final r = createDefaultAttrRegistry();
  registerMark(
    r,
    'mention',
    MarkSpec(
      atomic: true,
      copy: 'keep',
      toDom: (value) => MarkDom(
        cssClass: 'mention',
        attributes: {'data-ref': '${(value as Map)['ref']}'},
      ),
    ),
    toStyle: (_, __) => const Style(backgroundColor: '#e8f0fe'),
  );
  registerMark(r, 'secret', const MarkSpec(copy: 'drop'));
  registerMark(r, 'tag', const MarkSpec(inclusive: true));
  registerMark(r, 'note', const MarkSpec(exclusive: false));
  return r;
}

/// The same registries under a suggesting author.
EditorConfig _suggesting(EditorConfig c, String author) => EditorConfig(
      componentRegistry: c.componentRegistry,
      attrRegistry: c.attrRegistry,
      containerWidth: c.containerWidth,
      suggestingAuthor: author,
    );

Editor _run(Editor editor, EditorConfig config, List<EditorAction> actions) {
  editor.setConfig(config);
  for (final a in actions) {
    editor.dispatch(a);
  }
  return editor;
}

BlockId _blockId(Editor e) => e.selection.focus.blockId;

List<InlineItem> _items(Editor e, [BlockId? id]) =>
    getBlock(e.document, id ?? _blockId(e))?.inlineContent?.items ??
    const <InlineItem>[];

/// Text + attrs of every run, for compact assertions.
List<List<Object>> _runs(Editor e, [BlockId? id]) => [
      for (final it in _items(e, id))
        [it is TextItem ? it.text : '￼', Map<String, dynamic>.of(it.attrs)]
    ];

Position _p(BlockId id, int o) => Position(blockId: id, offset: o);
EditorAction _caret(BlockId id, int o) =>
    SetSelectionAction(createSpan(_p(id, o), _p(id, o)));
EditorAction _select(BlockId id, int from, int to) =>
    SetSelectionAction(createSpan(_p(id, from), _p(id, to)));
Span _span(BlockId id, int from, int to) =>
    createSpan(_p(id, from), _p(id, to));

List<List<int>> _offsets(State s, String type) => [
      for (final r in getMarkRanges(s, type)) [r.from.offset, r.to.offset]
    ];

/// "Hi Anna and Bob" with "Anna" (3..7) a mention {ref:"a"}; caret at the end.
Editor _withMention(EditorConfig config) {
  final s = _run(createEditor(config), config,
      const [InsertTextAction('Hi Anna and Bob')]);
  final id = _blockId(s);
  return _run(s, config, [
    _select(id, 3, 7),
    const SetMarkAction(key: 'mention', value: {'ref': 'a'}),
    _caret(id, 15),
  ]);
}

List<BlockId> _rootChildren(State s) => [
      for (var c = getBlock(s, s.rootId)?.firstChildId;
          c != null;
          c = getBlock(s, c)?.nextSiblingId)
        c
    ];

void main() {
  group('typing attributes', () {
    test('text typed inside a bold link word takes bold + link', () {
      final config = _makeConfig();
      var s =
          _run(createEditor(config), config, const [InsertTextAction('word')]);
      final id = _blockId(s);
      s = _run(s, config, [
        _select(id, 0, 4),
        const ToggleStyleAction('bold'),
        const SetLinkAction('https://example.com'),
      ]);
      s = _run(s, config, [_caret(id, 2), const InsertTextAction('X')]);
      expect(_runs(s), [
        [
          'woXrd',
          {'bold': true, 'link': 'https://example.com'}
        ]
      ]);
      s = _run(s, config, [
        _caret(id, 5),
        const SelectAllAction(),
        const SetLinkAction(null),
        _caret(id, 5),
        const InsertTabAction(),
        const InsertTextAction('Y'),
      ]);
      expect(_runs(s).last, [
        'Y',
        {'bold': true}
      ]);
    });

    test(
        "at a link's END typing keeps bold but not the link; at its START too "
        '(non-inclusive)', () {
      final config = _makeConfig();
      var s =
          _run(createEditor(config), config, const [InsertTextAction('link')]);
      final id = _blockId(s);
      s = _run(s, config, [
        _select(id, 0, 4),
        const ToggleStyleAction('bold'),
        const SetLinkAction('u'),
      ]);
      s = _run(s, config, [
        _caret(id, 4),
        const InsertTextAction('!'),
        _caret(id, 0),
        const InsertTextAction('<'),
      ]);
      expect(_runs(s), [
        [
          '<',
          {'bold': true}
        ],
        [
          'link',
          {'bold': true, 'link': 'u'}
        ],
        [
          '!',
          {'bold': true}
        ],
      ]);
    });

    test(
        'an inclusive custom mark extends at its end; a non-inclusive one does not',
        () {
      final config = _makeConfig();
      var s =
          _run(createEditor(config), config, const [InsertTextAction('ab')]);
      final id = _blockId(s);
      s = _run(s, config, [
        _select(id, 0, 2),
        const SetMarkAction(key: 'tag', value: 't'),
        _caret(id, 2),
        const InsertTextAction('c'),
      ]);
      expect(_offsets(s.document, 'tag'), [
        [0, 3]
      ]);
      s = _run(s, config, [
        _select(id, 0, 3),
        const SetMarkAction(key: 'secret', value: 1),
        _caret(id, 3),
        const InsertTextAction('d'),
      ]);
      expect(_offsets(s.document, 'secret'), [
        [0, 3]
      ]);
    });

    test(
        'never inherits change-tracking provenance (direct typing inside a '
        'suggested insertion / formatting suggestion)', () {
      final direct = _makeConfig();
      final suggest = _suggesting(direct, 'A');
      var s =
          _run(createEditor(suggest), suggest, const [InsertTextAction('abc')]);
      expect((_runs(s)[0][1] as Map)[insertionSuggestionAttr], isNotNull);
      s = _run(
          s, direct, [_caret(_blockId(s), 1), const InsertTextAction('X')]);
      expect(_runs(s).firstWhere((r) => r[0] == 'X')[1], <String, dynamic>{});
      s = _run(s, suggest,
          [_select(_blockId(s), 0, 4), const ToggleStyleAction('italic')]);
      s = _run(
          s, direct, [_caret(_blockId(s), 2), const InsertTextAction('Y')]);
      expect((_runs(s).firstWhere((r) => r[0] == 'Y')[1] as Map).keys, isEmpty);
    });

    test(
        'collapsed TOGGLE_STYLE stores typing attrs: toolbar shows it, next '
        'keystroke uses it, a caret move drops it', () {
      final config = _makeConfig();
      var s =
          _run(createEditor(config), config, const [InsertTextAction('ab')]);
      final id = _blockId(s);
      final docBefore = s.document;
      s = _run(s, config, const [ToggleStyleAction('bold')]);
      expect(identical(s.document, docBefore), isTrue);
      expect(
          getActiveFormatting(s.document, s.selection,
                  storedAttrs: s.storedAttrs)
              .bold,
          isTrue);
      s = _run(s, config, [_caret(id, 2)]);
      expect(s.storedAttrs, {'bold': true});
      s = _run(s, config, const [InsertTextAction('C'), InsertTextAction('D')]);
      expect(_runs(s), [
        ['ab', <String, dynamic>{}],
        [
          'CD',
          {'bold': true}
        ]
      ]);
      expect(s.storedAttrs, isNull);
      s = _run(s, config, const [ToggleStyleAction('bold')]);
      expect(
          getActiveFormatting(s.document, s.selection,
                  storedAttrs: s.storedAttrs)
              .bold,
          isFalse);
      s = _run(s, config, [_caret(id, 3)]);
      expect(s.storedAttrs, isNull);
      s = _run(s, config, [
        _caret(id, 4),
        const ToggleStyleAction('bold'),
        const InsertTextAction('e'),
      ]);
      expect(_runs(s), [
        ['ab', <String, dynamic>{}],
        [
          'CD',
          {'bold': true}
        ],
        ['e', <String, dynamic>{}],
      ]);
    });

    test(
        'collapsed color / size / family / transform / clear-formatting / '
        'unlink apply to the next typed text', () {
      final config = _makeConfig();
      var s =
          _run(createEditor(config), config, const [InsertTextAction('go')]);
      final id = _blockId(s);
      s = _run(s, config, [
        _select(id, 0, 2),
        const SetLinkAction('u'),
        const ToggleStyleAction('italic'),
        _caret(id, 1),
      ]);
      s = _run(s, config, const [
        SetTextColorAction('#ff0000'),
        SetHighlightAction('#ffff00'),
        SetFontSizeAction(20),
        SetFontFamilyAction('Georgia'),
        SetTextTransformAction('uppercase'),
        SetLinkAction(null),
        InsertTextAction('X'),
      ]);
      expect(_runs(s)[1], [
        'X',
        {
          'italic': true,
          'color': '#ff0000',
          // Accepted Dart divergence: SET_HIGHLIGHT stores the semantic
          // `highlight` key (TS: `backgroundColor`).
          'highlight': '#ffff00',
          'fontSize': 20,
          'fontFamily': 'Georgia',
          'textTransform': 'uppercase',
        }
      ]);
      s = _run(
          s, config, const [ClearFormattingAction(), InsertTextAction('Y')]);
      expect(_runs(s)[2], ['Y', <String, dynamic>{}]);
    });

    test(
        "type-over takes the first selected character's attrs (atomic marks "
        'excluded)', () {
      final config = _makeConfig();
      var s = _withMention(config);
      final id = _blockId(s);
      s = _run(s, config, [
        _select(id, 3, 7),
        const ToggleStyleAction('bold'),
        const InsertTextAction('Z'),
      ]);
      expect(_runs(s), [
        ['Hi ', <String, dynamic>{}],
        [
          'Z',
          {'bold': true}
        ],
        [' and Bob', <String, dynamic>{}],
      ]);
    });

    test('plain-text paste (single and multi-line) takes the typing attrs', () {
      final config = _makeConfig();
      var s =
          _run(createEditor(config), config, const [InsertTextAction('ab')]);
      final id = _blockId(s);
      s = _run(s, config,
          [_select(id, 0, 2), const ToggleStyleAction('bold'), _caret(id, 1)]);
      s = _run(s, config, const [PasteAction(text: 'x\ny\nz')]);
      final ids = _rootChildren(s.document);
      expect([
        for (final b in ids) _runs(s, b)
      ], [
        [
          [
            'ax',
            {'bold': true}
          ]
        ],
        [
          [
            'y',
            {'bold': true}
          ]
        ],
        [
          [
            'zb',
            {'bold': true}
          ]
        ],
      ]);
    });

    test(
        'composition commit (INSERT_TEXT of the composed string) inherits like '
        'typing', () {
      final config = _makeConfig();
      var s =
          _run(createEditor(config), config, const [InsertTextAction('ab')]);
      final id = _blockId(s);
      s = _run(s, config, [
        _select(id, 0, 2),
        const ToggleStyleAction('underline'),
        _caret(id, 1),
        const InsertTextAction('日本'),
      ]);
      expect(_runs(s), [
        [
          'a日本b',
          {'underline': true}
        ]
      ]);
    });

    test(
        'deleting / splitting over a whole selected link carries bold but '
        'never the link', () {
      final config = _makeConfig();
      Editor linked() {
        final s = _run(
            createEditor(config), config, const [InsertTextAction('link')]);
        final id = _blockId(s);
        return _run(s, config, [
          _select(id, 0, 4),
          const SetLinkAction('u'),
          const ToggleStyleAction('bold'),
        ]);
      }

      final deleted = _run(linked(), config, const [
        SelectAllAction(),
        DeleteBackwardAction(),
        InsertTextAction('x'),
      ]);
      expect(_runs(deleted), [
        [
          'x',
          {'bold': true}
        ]
      ]);
      final split = _run(
          linked(), config, const [SplitNodeAction(), InsertTextAction('y')]);
      expect(_runs(split), [
        [
          'y',
          {'bold': true}
        ]
      ]);
    });

    test(
        "Enter at the end of bold text, or deleting a block's last bold char, "
        'keeps bold for the empty block', () {
      final config = _makeConfig();
      var s = _run(createEditor(config), config,
          const [ToggleStyleAction('bold'), InsertTextAction('B')]);
      s = _run(s, config, const [SplitNodeAction()]);
      expect(
          getActiveFormatting(s.document, s.selection,
                  storedAttrs: s.storedAttrs)
              .bold,
          isTrue);
      s = _run(
          s, config, const [InsertTextAction('c'), DeleteBackwardAction()]);
      expect(s.storedAttrs, {'bold': true});
      s = _run(s, config, const [InsertTextAction('d')]);
      expect(_runs(s), [
        [
          'd',
          {'bold': true}
        ]
      ]);
    });
  });

  group('mark semantics', () {
    test(
        "ranges, atomic units and REMOVE_MARK use the mark's custom equals (as "
        'run merging does)', () {
      final attrs = _makeAttrs();
      registerMark(attrs, 'person', const MarkSpec(atomic: true),
          equals: (a, b) => (a as Map)['ref'] == (b as Map)['ref']);
      final config = _makeConfig(attrs: attrs);
      var s = _run(
          createEditor(config), config, const [InsertTextAction('abcdef')]);
      final id = _blockId(s);
      s = _run(s, config, [
        SetMarkAction(
            key: 'person',
            value: {'ref': 'p', 'seen': 1},
            span: _span(id, 1, 3)),
        SetMarkAction(
            key: 'person',
            value: {'ref': 'p', 'seen': 2},
            span: _span(id, 3, 5)),
      ]);
      expect(_offsets(s.document, 'person'), [
        [1, 5]
      ]);
      expect(_run(s, config, [_caret(id, 2)]).selection.focus.offset, 1);
      s = _run(s, config, [
        RemoveMarkAction(
            key: 'person', value: {'ref': 'p'}, span: _span(id, 0, 6)),
      ]);
      expect(getMarkRanges(s.document, 'person'), isEmpty);
    });

    test(
        'overlapping atomic marks form one unit: a snapped caret never lands '
        'inside the other', () {
      final attrs = _makeAttrs();
      registerMark(
          attrs, 'chip', const MarkSpec(atomic: true, exclusive: false));
      final config = _makeConfig(attrs: attrs);
      Editor make() {
        final s = _run(createEditor(config), config,
            const [InsertTextAction('0123456789')]);
        final id = _blockId(s);
        return _run(s, config, [
          SetMarkAction(key: 'chip', value: 'A', span: _span(id, 0, 5)),
          SetMarkAction(key: 'chip', value: 'B', span: _span(id, 4, 9)),
        ]);
      }

      int probe(List<int> offsets) {
        final s = make();
        return _run(
                s, config, [for (final o in offsets) _caret(_blockId(s), o)])
            .selection
            .focus
            .offset;
      }

      expect(probe([2]), 0);
      expect(probe([6]), 9);
      expect(probe([0, 1]), 9);
      final s2 = make();
      expect(
          _runs(_run(s2, config,
              [_caret(_blockId(s2), 9), const DeleteBackwardAction()])),
          [
            ['9', <String, dynamic>{}]
          ]);
    });

    test(
        'SET_MARK replace swaps a non-exclusive instance in one undo step / '
        'one suggestion', () {
      final config = _makeConfig();
      Editor make() {
        final s = _run(
            createEditor(config), config, const [InsertTextAction('abcd')]);
        final id = _blockId(s);
        return _run(s, config, [
          SetMarkAction(key: 'note', value: {'id': 1}, span: _span(id, 0, 4)),
        ]);
      }

      var s = make();
      final id = _blockId(s);
      s = _run(s, config, [
        SetMarkAction(
            key: 'note',
            value: {'id': 2},
            replace: {'id': 1},
            span: _span(id, 0, 4)),
      ]);
      expect(getMarkRanges(s.document, 'note').map((r) => r.value).toList(), [
        {'id': 2}
      ]);
      s = _run(s, config, const [UndoAction()]);
      expect(getMarkRanges(s.document, 'note').map((r) => r.value).toList(), [
        {'id': 1}
      ]);

      final sug = _suggesting(config, 'A');
      var t = make();
      final tid = _blockId(t);
      t = _run(t, sug, [
        SetMarkAction(
            key: 'note',
            value: {'id': 2},
            replace: {'id': 1},
            span: _span(tid, 0, 4)),
      ]);
      final suggestions = getSuggestions(t.document);
      expect(suggestions, hasLength(1));
      t = _run(t, config, [AcceptSuggestionAction(suggestions.first.id.value)]);
      expect(getMarkRanges(t.document, 'note').map((r) => r.value).toList(), [
        {'id': 2}
      ]);
    });

    test(
        'a range endpoint inside an atomic mark covers it; only a focus '
        'arriving from an edge jumps', () {
      final config = _makeConfig();
      Selection fresh(List<EditorAction Function(BlockId)> actions) {
        final s = _withMention(config);
        return _run(s, config, [for (final a in actions) a(_blockId(s))])
            .selection;
      }

      Selection sel(int a, int f) =>
          fresh([(id) => _caret(id, 4), (id) => _select(id, a, f)]);
      expect([sel(4, 10).anchor.offset, sel(4, 10).focus.offset], [3, 10]);
      expect([sel(6, 1).anchor.offset, sel(6, 1).focus.offset], [7, 1]);
      expect([sel(6, 10).anchor.offset, sel(6, 10).focus.offset], [3, 10]);
      final back =
          fresh([(id) => _select(id, 1, 7), (id) => _select(id, 1, 6)]);
      expect([back.anchor.offset, back.focus.offset], [1, 3]);
    });

    test(
        "TOGGLE_STYLE / SET_MARK over a span covering ¶P write ¶P's inclusive "
        'markAttrs', () {
      final config = _makeConfig();
      var s =
          _run(createEditor(config), config, const [InsertTextAction('ab')]);
      s = _run(s, config, const [SplitNodeAction(), InsertTextAction('cd')]);
      final n = _blockId(s);
      final p = getBlock(s.document, n)!.prevSiblingId!;
      EditorAction sel(int from) =>
          SetSelectionAction(createSpan(_p(p, from), _p(n, 0)));
      s = _run(s, config, [sel(0), const ToggleStyleAction('bold')]);
      expect(getBlock(s.document, p)!.markAttrs, {'bold': true});
      s = _run(s, config, [
        sel(2),
        const SetMarkAction(key: 'tag', value: 't'),
        const SetMarkAction(key: 'secret', value: 1),
      ]);
      expect(getBlock(s.document, p)!.markAttrs, {'bold': true, 'tag': 't'});
      expect(getBlock(s.document, n)!.markAttrs, isNull);
    });

    test(
        'SET_MARK + getMarkRanges; adjacent runs with different values stay '
        'distinct', () {
      final config = _makeConfig();
      var s = _withMention(config);
      final id = _blockId(s);
      s = _run(s, config, [
        _select(id, 7, 8),
        const SetMarkAction(key: 'mention', value: {'ref': 'b'}),
      ]);
      final ranges = getMarkRanges(s.document, 'mention');
      expect([
        for (final r in ranges) [r.from, r.to, r.value]
      ], [
        [
          _p(id, 3),
          _p(id, 7),
          {'ref': 'a'}
        ],
        [
          _p(id, 7),
          _p(id, 8),
          {'ref': 'b'}
        ],
      ]);
    });

    test(
        'bold over part of a mention keeps the mention whole; CLEAR_FORMATTING '
        'never drops it', () {
      final config = _makeConfig();
      var s = _withMention(config);
      final id = _blockId(s);
      s = _run(s, config, [_select(id, 0, 5), const ToggleStyleAction('bold')]);
      expect(_offsets(s.document, 'mention'), [
        [3, 7]
      ]);
      s = _run(s, config, [_select(id, 0, 15), const ClearFormattingAction()]);
      expect(_runs(s), [
        ['Hi ', <String, dynamic>{}],
        [
          'Anna',
          {
            'mention': {'ref': 'a'}
          }
        ],
        [' and Bob', <String, dynamic>{}],
      ]);
    });

    test(
        'atomic: the caret never rests inside — clicks snap to the nearest '
        'edge, steps from an edge jump over', () {
      final config = _makeConfig();
      Selection fresh(List<EditorAction Function(BlockId)> actions) {
        final s = _withMention(config);
        return _run(s, config, [for (final a in actions) a(_blockId(s))])
            .selection;
      }

      expect(fresh([(id) => _caret(id, 4)]).focus.offset, 3);
      expect(fresh([(id) => _caret(id, 6)]).focus.offset, 7);
      expect(fresh([(id) => _caret(id, 3), (id) => _caret(id, 4)]).focus.offset,
          7);
      expect(fresh([(id) => _caret(id, 7), (id) => _caret(id, 6)]).focus.offset,
          3);
      final ext = fresh([(id) => _caret(id, 3), (id) => _select(id, 3, 4)]);
      expect([ext.anchor.offset, ext.focus.offset], [3, 7]);
      final drag = fresh([(id) => _select(id, 5, 1)]);
      expect([drag.anchor.offset, drag.focus.offset], [7, 1]);
    });

    test(
        'atomic: backspace / delete / a partial range delete remove the whole '
        'mention; typing at its edge does not extend it', () {
      final config = _makeConfig();
      Editor from(int offset, List<EditorAction> actions) {
        final base = _withMention(config);
        return _run(base, config, [_caret(_blockId(base), offset), ...actions]);
      }

      final back = from(7, const [DeleteBackwardAction()]);
      expect(_runs(back), [
        ['Hi  and Bob', <String, dynamic>{}]
      ]);
      expect(back.selection.focus.offset, 3);
      expect(_runs(from(3, const [DeleteForwardAction()])), [
        ['Hi  and Bob', <String, dynamic>{}]
      ]);
      expect(_runs(from(7, const [DeleteWordAction('backward')])), [
        ['Hi  and Bob', <String, dynamic>{}]
      ]);
      final base = _withMention(config);
      final b = _blockId(base);
      final range = _run(base, config, [DeleteRangeAction(_span(b, 5, 9))]);
      expect(_runs(range), [
        ['Hi nd Bob', <String, dynamic>{}]
      ]);
      var typed = from(7, const [InsertTextAction('!')]);
      typed = _run(typed, config,
          [_caret(_blockId(typed), 3), const InsertTextAction('@')]);
      expect(_offsets(typed.document, 'mention'), [
        [4, 8]
      ]);
    });

    test('atomic delete in suggesting mode suggests deleting the whole mention',
        () {
      final config = _makeConfig();
      final s = _withMention(config);
      final sug = _run(s, _suggesting(config, 'B'),
          [_caret(_blockId(s), 7), const DeleteBackwardAction()]);
      final deleted = [
        for (final r in _runs(sug))
          if ((r[1] as Map)['deletionSuggestionId'] != null) r[0]
      ];
      expect(deleted, ['Anna']);
    });

    test(
        'non-exclusive marks overlap as separate instances; REMOVE_MARK by '
        'value removes one', () {
      final config = _makeConfig();
      var s = _run(
          createEditor(config), config, const [InsertTextAction('abcdef')]);
      final id = _blockId(s);
      s = _run(s, config, [
        SetMarkAction(key: 'note', value: {'id': 1}, span: _span(id, 0, 4)),
        SetMarkAction(key: 'note', value: {'id': 2}, span: _span(id, 2, 6)),
      ]);
      expect([
        for (final r in getMarkRanges(s.document, 'note'))
          [r.from.offset, r.to.offset, r.value]
      ], [
        [
          0,
          4,
          {'id': 1}
        ],
        [
          2,
          6,
          {'id': 2}
        ],
      ]);
      s = _run(s, config, [
        RemoveMarkAction(key: 'note', value: {'id': 1}, span: _span(id, 0, 6)),
      ]);
      expect(_offsets(s.document, 'note'), [
        [2, 6]
      ]);
      s = _run(
          s, config, [RemoveMarkAction(key: 'note', span: _span(id, 0, 6))]);
      expect(getMarkRanges(s.document, 'note'), isEmpty);
    });

    test(
        'REMOVE_MARK with a value removes only the matching exclusive ranges; '
        'without, all', () {
      final config = _makeConfig();
      var s = _withMention(config);
      final id = _blockId(s);
      s = _run(s, config, [
        _select(id, 12, 15),
        const SetMarkAction(key: 'mention', value: {'ref': 'b'}),
        _select(id, 0, 15),
      ]);
      s = _run(s, config, const [
        RemoveMarkAction(key: 'mention', value: {'ref': 'b'})
      ]);
      expect(
          getMarkRanges(s.document, 'mention').map((r) => r.value).toList(), [
        {'ref': 'a'}
      ]);
      s = _run(s, config, const [RemoveMarkAction(key: 'mention')]);
      expect(getMarkRanges(s.document, 'mention'), isEmpty);
    });

    test(
        'REMOVE_MARK across paragraphs unmarks every paragraph in '
        'editor.document', () {
      final config = _makeConfig();
      final s = _run(createEditor(config), config, const [
        InsertTextAction('ab'),
        SplitNodeAction(),
        InsertTextAction('cd'),
        SelectAllAction(),
      ]);
      _run(s, config, const [SetMarkAction(key: 'tag', value: 1)]);
      expect(getMarkRanges(s.document, 'tag'), hasLength(2));
      _run(s, config, const [RemoveMarkAction(key: 'tag')]);
      expect(getMarkRanges(s.document, 'tag'), isEmpty);
    });

    test('survives undo / redo', () {
      final config = _makeConfig();
      final s = _withMention(config);
      final undone = _run(s, config, const [UndoAction()]);
      expect(getMarkRanges(undone.document, 'mention'), isEmpty);
      final redone = _run(undone, config, const [RedoAction()]);
      expect(_offsets(redone.document, 'mention'), [
        [3, 7]
      ]);
    });

    test(
        'survives block split and join (a non-atomic mark split mid-range, then '
        're-joined)', () {
      final config = _makeConfig();
      var s =
          _run(createEditor(config), config, const [InsertTextAction('abcd')]);
      final id = _blockId(s);
      s = _run(s, config, [
        _select(id, 0, 4),
        const SetMarkAction(key: 'tag', value: 't'),
        _caret(id, 2),
        const SplitNodeAction(),
      ]);
      expect(_offsets(s.document, 'tag'), [
        [0, 2],
        [0, 2]
      ]);
      s = _run(s, config, const [DeleteBackwardAction()]);
      final ranges = getMarkRanges(s.document, 'tag');
      expect([
        for (final r in ranges) [r.from, r.to, r.value]
      ], [
        [_p(id, 0), _p(id, 4), 't']
      ]);
    });

    test('survives JSON and binary serialization round trips', () {
      final config = _makeConfig();
      final m = _withMention(config);
      final s = _run(m, config, [
        SetMarkAction(
            key: 'note', value: {'id': 7}, span: _span(_blockId(m), 0, 5)),
      ]);
      final reg = createDefaultSerializerRegistry();
      reg.register(createJsonDocumentSerializer(
          allocator: productionAllocator,
          blockBlockKindResolver: config.componentRegistry!));
      for (final format in [jsonFormat, binaryFormat]) {
        final serializer = reg.get(format)!;
        final back = serializer.decode(serializer.encode(s.document));
        expect([
          for (final r in getMarkRanges(back, 'mention'))
            [r.from.offset, r.to.offset, r.value]
        ], [
          [
            3,
            7,
            {'ref': 'a'}
          ]
        ], reason: format);
        expect([
          for (final r in getMarkRanges(back, 'note'))
            [r.from.offset, r.to.offset, r.value]
        ], [
          [
            0,
            5,
            {'id': 7}
          ]
        ], reason: format);
      }
    });

    test(
        'copy: keep marks survive a clip paste; copy:"drop" marks are stripped',
        () {
      final config = _makeConfig();
      var s = _withMention(config);
      final id = _blockId(s);
      s = _run(s, config, [
        _select(id, 0, 15),
        const SetMarkAction(key: 'secret', value: true),
      ]);
      final frag = extractFragment(s.document, s.selection);
      expect(getMarkRanges(frag, 'secret'), isEmpty);
      expect(getMarkRanges(frag, 'mention').map((r) => r.value).toList(), [
        {'ref': 'a'}
      ]);
      final fresh = createEditor(config);
      final pasted = _run(fresh, config,
          [PasteAction(text: 'x', clip: encodeFragmentClip(frag))]);
      expect([
        for (final r in getMarkRanges(pasted.document, 'mention'))
          [r.from.offset, r.to.offset, r.value]
      ], [
        [
          3,
          7,
          {'ref': 'a'}
        ]
      ]);
      expect(getMarkRanges(pasted.document, 'secret'), isEmpty);
    });

    test(
        'SET_MARK in suggesting mode is a formatting suggestion; accepting '
        'applies it', () {
      final config = _makeConfig();
      var s = _run(
          createEditor(config), config, const [InsertTextAction('Hi Anna')]);
      final id = _blockId(s);
      s = _run(s, _suggesting(config, 'A'), [
        _select(id, 3, 7),
        const SetMarkAction(key: 'mention', value: {'ref': 'a'}),
      ]);
      expect(getMarkRanges(s.document, 'mention'), isEmpty);
      final suggestion = getSuggestions(s.document).first;
      expect(suggestion.kind, 'formatting');
      s = _run(s, config, [AcceptSuggestionAction(suggestion.id.value)]);
      expect(_offsets(s.document, 'mention'), [
        [3, 7]
      ]);
    });

    test('getTypingAttrs is public and mirrors what INSERT_TEXT uses', () {
      final config = _makeConfig();
      final s = _withMention(config);
      expect(getTypingAttrs(_run(s, config, [_caret(_blockId(s), 7)])),
          <String, dynamic>{});
    });

    test(
        "render carries mark DOM hints on the run (toDom) and the mark's "
        'toStyle', () {
      final config = _makeConfig();
      final s = _withMention(config);
      final root = renderState(s.document, config.componentRegistry!,
              attrs: config.attrRegistry)
          .root;
      final texts = <TextBox>[];
      void walk(RenderNode n) {
        if (n is TextBox) {
          texts.add(n);
        } else if (n is ElementBox) {
          n.children.forEach(walk);
        }
      }

      walk(root);
      final anna = texts.firstWhere((t) => t.text == 'Anna');
      expect(anna.marks, hasLength(1));
      expect(anna.marks!.single.cssClass, 'mention');
      expect(anna.marks!.single.attributes, {'data-ref': 'a'});
      expect(anna.style.backgroundColor, '#e8f0fe');
      final hi = texts.firstWhere((t) => t.text == 'Hi ');
      expect(hi.marks, isNull);
    });

    test('a state built from a document keeps marks editable (createEditor)',
        () {
      final config = _makeConfig();
      final s = _withMention(config);
      final fresh = createEditor(config,
          document: s.document,
          selection: initialSelectionForDocument(s.document));
      expect(
          _run(fresh, config, [_caret(_blockId(s), 4)]).selection.focus.offset,
          3);
    });
  });
}
