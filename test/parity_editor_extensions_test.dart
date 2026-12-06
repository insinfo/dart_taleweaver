// Parity port of `editor/extensions.test.ts`.
//
// Divergences: no implicit final section (top-level paragraphs are the
// root's children); the TS "default" key-binding outcome is
// `KeyBindingResult.fallback`; `replaceRangeWithMarkedText` takes named
// arguments.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/extensions.dart';
import 'package:taleweaver/src/core/editor/proposals.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/mark_ranges.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

import 'support/editor_core_helpers.dart' show caret, pos, span;

final _extensions = EditorExtensions(
  inputRules: [
    InputRule.text(pattern: RegExp(r'--$'), replace: '—'),
    InputRule.actions(
      pattern: RegExp(r'\(c\)$'),
      replace: (_, range) => [
        SetSelectionAction(Span(anchor: range.from, focus: range.to)),
        const InsertTextAction('©'),
      ],
    ),
  ],
  triggers: const [
    TriggerSpec(id: 'mention', text: '@'),
    TriggerSpec(id: 'link', text: '[[', allowSpaces: true),
  ],
);

// One editor's registries are fixed for its lifetime: every config shares them.
final AttrRegistry _attrRegistry = () {
  final r = createDefaultAttrRegistry();
  registerMark(r, 'mention', const MarkSpec(atomic: true));
  return r;
}();
final ComponentRegistry _componentRegistry = createDefaultComponentRegistry();

EditorConfig _makeConfig({
  String? suggestingAuthor,
  EditorExtensions? extensions,
}) =>
    EditorConfig(
      componentRegistry: _componentRegistry,
      attrRegistry: _attrRegistry,
      containerWidth: 800,
      extensions: extensions ?? _extensions,
      suggestingAuthor: suggestingAuthor,
    );

Editor _run(Editor editor, EditorConfig config, List<EditorAction> actions) {
  editor.setConfig(config);
  for (final a in actions) {
    editor.dispatch(a);
  }
  return editor;
}

/// Type [text] one user keystroke at a time.
Editor _type(Editor editor, String text) {
  for (final ch in text.runes) {
    editor.dispatch(InsertTextAction(String.fromCharCode(ch), userInput: true));
  }
  return editor;
}

String _textOf(Editor s, [BlockId? id]) =>
    (getBlock(s.document, id ?? s.selection.focus.blockId)
                ?.inlineContent
                ?.items ??
            const <InlineItem>[])
        .map((i) => i is TextItem ? i.text : '￼')
        .join();

EditorAction _caret(BlockId id, int o) => SetSelectionAction(caret(id, o));

KeyEventLike _ev(
  String key, {
  bool ctrlKey = false,
  bool metaKey = false,
  bool altKey = false,
  bool shiftKey = false,
  String? code,
  bool Function(String)? getModifierState,
}) =>
    KeyEventLike(
      key: key,
      code: code,
      ctrlKey: ctrlKey,
      metaKey: metaKey,
      altKey: altKey,
      shiftKey: shiftKey,
      getModifierState: getModifierState,
    );

void main() {
  group('TRANSACTION', () {
    test(
        'several steps are ONE undo entry; redo reapplies all; dirty ids are '
        'the union', () {
      final config = _makeConfig();
      var s = _run(createEditor(config), config, const [
        InsertTextAction('ab'),
        SplitNodeAction(),
        InsertTextAction('cd'),
      ]);
      final second = s.selection.focus.blockId;
      final first = getBlock(s.document, second)!.prevSiblingId!;
      s = _run(s, config, [
        TransactionAction((tx) {
          tx.dispatch(_caret(first, 2));
          tx.dispatch(const InsertTextAction('X'));
          tx.dispatch(_caret(second, 0));
          tx.dispatch(const InsertTextAction('Y'));
          tx.dispatch(SetSelectionAction(span(second, 0, second, 3)));
          tx.dispatch(const ToggleStyleAction('bold'));
        }),
      ]);
      expect([_textOf(s, first), _textOf(s, second)], ['abX', 'Ycd']);
      expect(s.lastDirtyIds, {first, second});
      final undone = _run(s, config, const [UndoAction()]);
      expect([_textOf(undone, first), _textOf(undone, second)], ['ab', 'cd']);
      expect(undone.selection.focus, pos(second, 2));
      final redone = _run(undone, config, const [RedoAction()]);
      expect([_textOf(redone, first), _textOf(redone, second)], ['abX', 'Ycd']);
      final after = _run(redone, config, [
        _caret(second, 3),
        const InsertTextAction('Z'),
        const UndoAction(),
      ]);
      expect(_textOf(after, second), 'Ycd');
    });

    test('in suggesting mode each step is tracked like the user edit', () {
      final config = _makeConfig(suggestingAuthor: 'A');
      final s = _run(createEditor(config), config, [
        TransactionAction((tx) {
          tx.dispatch(const InsertTextAction('hi'));
          tx.dispatch(const InsertTextAction('!'));
        }),
      ]);
      final items =
          getBlock(s.document, s.selection.focus.blockId)!.inlineContent!.items;
      expect(
          items.every((i) => i.attrs[insertionSuggestionAttr] != null), isTrue);
      expect(_textOf(_run(s, config, const [UndoAction()])), '');
    });
  });

  group('input rules', () {
    test("user-typed '--' becomes an em dash; one Undo restores the typed text",
        () {
      final config = _makeConfig();
      var s = _type(createEditor(config), 'a--');
      expect(_textOf(s), 'a—');
      expect(s.selection.focus.offset, 2);
      s = _run(s, config, const [UndoAction()]);
      expect(_textOf(s), 'a--');
      expect(_textOf(_run(s, config, const [UndoAction()])), '');
    });

    test(
        'a function rule runs its actions; programmatic inserts never fire rules',
        () {
      final config = _makeConfig();
      expect(_textOf(_type(createEditor(config), 'x(c)')), 'x©');
      expect(
          _textOf(_run(
              createEditor(config), config, const [InsertTextAction('a--')])),
          'a--');
    });

    test("an autoformat keeps the matched text's formatting", () {
      final config = _makeConfig();
      final s = _type(
          _run(createEditor(config), config, const [ToggleStyleAction('bold')]),
          'a--');
      final items =
          getBlock(s.document, s.selection.focus.blockId)!.inlineContent!.items;
      expect(
          items.map((i) => i is TextItem ? [i.text, i.attrs] : null).toList(), [
        [
          'a—',
          {'bold': true}
        ]
      ]);
    });
  });

  group('triggers', () {
    test(
        'typing @ starts a trigger; the query follows typing; space / Escape / '
        'caret-away end it', () {
      final config = _makeConfig();
      final s = _type(createEditor(config), 'hi @');
      final id = s.selection.focus.blockId;
      expect(
          s.activeTrigger,
          ActiveTrigger(
              id: 'mention', from: pos(id, 3), to: pos(id, 4), query: ''));
      final started = s.activeTrigger;
      _type(s, 'an');
      expect(s.activeTrigger?.query, 'an');
      final change = triggerChange(started, s.activeTrigger);
      expect(change, isA<TriggerUpdate>());
      expect(change!.trigger, s.activeTrigger);
      expect(triggerChange(createEditor(config).activeTrigger, started)?.type,
          'start');
      Editor typedAn() => _type(createEditor(config), 'hi @an');
      expect(_type(typedAn(), ' ').activeTrigger, isNull);
      final esc = typedAn();
      final beforeEsc = esc.activeTrigger;
      _run(esc, config, const [EscapeAction()]);
      expect(esc.activeTrigger, isNull);
      expect(triggerChange(beforeEsc, esc.activeTrigger)?.type, 'exit');
      expect(_type(esc, 'n').activeTrigger, isNull);
      final away = typedAn();
      expect(
          _run(away, config, [_caret(away.selection.focus.blockId, 1)])
              .activeTrigger,
          isNull);
      expect(
          _run(typedAn(), config, const [
            DeleteBackwardAction(),
            DeleteBackwardAction(),
          ]).activeTrigger?.query,
          '');
      expect(
          _run(typedAn(), config, const [
            DeleteBackwardAction(),
            DeleteBackwardAction(),
            DeleteBackwardAction(),
          ]).activeTrigger,
          isNull);
    });

    test(
        'only at a word start; multi-char triggers; programmatic text never '
        'starts one', () {
      final config = _makeConfig();
      expect(_type(createEditor(config), 'a@').activeTrigger, isNull);
      final link = _type(createEditor(config), 'see [[my page');
      expect(link.activeTrigger?.id, 'link');
      expect(link.activeTrigger?.query, 'my page');
      expect(
          _run(createEditor(config), config, const [InsertTextAction('@')])
              .activeTrigger,
          isNull);
    });

    test('the trigger start is mapped through edits elsewhere in the block',
        () {
      final config = _makeConfig();
      var s = _type(createEditor(config), 'x @b');
      final id = s.selection.focus.blockId;
      s = _run(s, config, [
        TransactionAction((tx) {
          tx.dispatch(_caret(id, 0));
          tx.dispatch(const InsertTextAction('12'));
          tx.dispatch(_caret(id, 6));
        }),
      ]);
      expect(s.activeTrigger?.from, pos(id, 4));
      expect(s.activeTrigger?.query, 'b');
    });

    test(
        'replaceRangeWithMarkedText swaps trigger + query for a mention in one '
        'undo step', () {
      final config = _makeConfig();
      var s = _type(createEditor(config), 'hi @an');
      final t = s.activeTrigger!;
      s = _run(s, config, [
        replaceRangeWithMarkedText(
          from: t.from,
          to: t.to,
          text: 'Anna',
          markKey: 'mention',
          markValue: {'ref': 'p1'},
          suffix: ' ',
        ),
      ]);
      expect(_textOf(s), 'hi Anna ');
      expect(
          getMarkRanges(s.document, 'mention')
              .map((r) => [r.from.offset, r.to.offset])
              .toList(),
          [
            [3, 7]
          ]);
      expect(s.activeTrigger, isNull);
      s = _run(s, config, const [UndoAction()]);
      expect(_textOf(s), 'hi @an');
    });
  });

  group('keymap', () {
    const n = NamedKeyBinding.new;
    final keymap = <String, KeyBinding?>{
      'Mod-Shift-m': n('mention'),
      'Ctrl-b': null,
      'Mod-b': n('bold'),
      '@': n('at'),
      'Alt-a': n('alt'),
    };

    test(
        'Mod follows the backend convention; explicit modifiers win; letters '
        'ignore case', () {
      expect(
          matchKeyBinding(keymap, _ev('M', metaKey: true, shiftKey: true),
                  ModConvention.meta)
              ?.name,
          'Mod-Shift-m');
      expect(
          matchKeyBinding(keymap, _ev('M', ctrlKey: true, shiftKey: true),
              ModConvention.meta),
          isNull);
      expect(
          matchKeyBinding(keymap, _ev('m', ctrlKey: true, shiftKey: true),
                  ModConvention.ctrl)
              ?.name,
          'Mod-Shift-m');
      expect(
          matchKeyBinding(keymap, _ev('m', ctrlKey: true), ModConvention.ctrl),
          isNull);
      expect(
          matchKeyBinding(keymap, _ev('b', ctrlKey: true), ModConvention.ctrl)
              ?.name,
          'Ctrl-b');
      expect(
          matchKeyBinding(keymap, _ev('b', metaKey: true), ModConvention.meta)
              ?.name,
          'Mod-b');
    });

    test(
        'a character key ignores the Shift that produced it; Alt falls back to '
        'the physical key', () {
      expect(
          matchKeyBinding(keymap, _ev('@', shiftKey: true), ModConvention.ctrl)
              ?.name,
          '@');
      expect(
          matchKeyBinding(keymap, _ev('å', altKey: true, code: 'KeyA'),
                  ModConvention.meta)
              ?.name,
          'Alt-a');
    });

    test(
        'runKeyBinding: a command that runs → handled; null → blocked; false / '
        'none → default', () {
      final config = _makeConfig();
      final editor = createEditor(config);
      final dispatched = <EditorAction>[];
      bool yes(Editor _, [void Function(EditorAction)? dispatch]) {
        dispatch?.call(const InsertTextAction('!'));
        return true;
      }

      bool no(Editor _, [void Function(EditorAction)? dispatch]) => false;
      final ext = EditorExtensions(
        commands: {'yes': yes, 'no': no},
        keymap: const {
          'Mod-y': NamedKeyBinding('yes'),
          'Mod-n': NamedKeyBinding('no'),
          'Mod-u': null,
        },
      );
      KeyBindingResult go(String key) => runKeyBinding(ext,
          _ev(key, ctrlKey: true), ModConvention.ctrl, editor, dispatched.add);
      expect(go('y'), KeyBindingResult.handled);
      expect(dispatched, hasLength(1));
      expect((dispatched.single as InsertTextAction).text, '!');
      expect(go('u'), KeyBindingResult.blocked);
      expect(go('n'), KeyBindingResult.fallback);
      expect(go('q'), KeyBindingResult.fallback);
    });
  });

  group('TRANSACTION rollback', () {
    test(
        'a throwing transaction rolls back every applied step and leaves '
        'history intact', () {
      final config = _makeConfig();
      var s =
          _run(createEditor(config), config, const [InsertTextAction('abc')]);
      final before = s.snapshot();
      expect(
          () => _run(s, config, [
                TransactionAction((tx) {
                  tx.dispatch(const InsertTextAction('X'));
                  tx.dispatch(const SplitNodeAction());
                  tx.dispatch(const ToggleStyleAction('bold'));
                  throw StateError('boom');
                }),
              ]),
          throwsA(predicate((e) => '$e'.contains('boom'))));
      expect(identical(s.document, before.document), isTrue);
      expect(identical(s.selection, before.selection), isTrue);
      expect(s.storedAttrs, isNull);
      expect(_textOf(s), 'abc');
      s = _run(s, config, const [InsertTextAction('!')]);
      expect(_textOf(s), 'abc!');
      // No implicit final section: the paragraphs are the root's children.
      final root = getBlock(s.document, s.document.rootId)!;
      expect(getBlock(s.document, root.firstChildId!)!.nextSiblingId, isNull);
      s = _run(s, config, const [UndoAction()]);
      expect(_textOf(s), 'abc');
      s = _run(s, config, const [RedoAction()]);
      expect(_textOf(s), 'abc!');
    });
  });

  group('review round 1', () {
    test(
        'a picked mention whose label spells the trigger never re-activates it '
        '(allowSpaces + suffix)', () {
      final config = _makeConfig(
          extensions: const EditorExtensions(triggers: [
        TriggerSpec(id: 'mention', text: '@', allowSpaces: true),
      ]));
      var s = _type(createEditor(config), 'hi @an');
      final t = s.activeTrigger!;
      s = _run(s, config, [
        replaceRangeWithMarkedText(
          from: t.from,
          to: t.to,
          text: '@Anna Lee',
          markKey: 'mention',
          markValue: {'ref': 'p1'},
          suffix: ' ',
        ),
      ]);
      expect(_textOf(s), 'hi @Anna Lee ');
      expect(s.activeTrigger, isNull);
      s = _type(s, 'x');
      expect(s.activeTrigger, isNull);
    });

    test(
        'a trigger never re-validates over text carrying an atomic mark (even '
        'without the explicit end)', () {
      final config = _makeConfig(
          extensions: const EditorExtensions(triggers: [
        TriggerSpec(id: 'mention', text: '@', allowSpaces: true),
      ]));
      var s = _type(createEditor(config), '@an');
      final id = s.selection.focus.blockId;
      s = _run(s, config, [
        TransactionAction((tx) {
          tx.dispatch(SetSelectionAction(span(id, 0, id, 3)));
          tx.dispatch(const InsertTextAction('@Anna'));
          tx.dispatch(SetMarkAction(
              key: 'mention', value: {'ref': 'p1'}, span: span(id, 0, id, 5)));
          tx.dispatch(_caret(id, 5));
        }),
      ]);
      expect(_textOf(s), '@Anna');
      expect(s.activeTrigger, isNull);
    });

    test('startOfWord accepts opening punctuation before the trigger', () {
      final config = _makeConfig();
      expect(_type(createEditor(config), '(@a').activeTrigger?.query, 'a');
      expect(_type(createEditor(config), '“@a').activeTrigger?.query, 'a');
      expect(_type(createEditor(config), 'x@a').activeTrigger, isNull);
    });

    test(
        'non-Latin layouts match the physical key; a malformed keymap fails '
        'when compiled — at editor creation and setConfig', () {
      final e = _ev('и', code: 'KeyB', ctrlKey: true);
      expect(
          matchKeyBinding(const {'Mod-b': null}, e, ModConvention.ctrl)?.name,
          'Mod-b');
      expect(
          matchKeyBinding(const {'Mod-1': null},
              _ev('&', code: 'Digit1', ctrlKey: true), ModConvention.ctrl),
          isNull);
      final unknownModifier =
          throwsA(predicate((e) => '$e'.contains('unknown modifier')));
      expect(() => compileKeymap(const {'Hyper-x': null}), unknownModifier);
      expect(
          () => createEditor(_makeConfig(
              extensions: const EditorExtensions(keymap: {'Hyper-x': null}))),
          unknownModifier);
      final live = createEditor(_makeConfig());
      final config = live.config;
      expect(
          () => live.setConfig(_makeConfig(
              extensions: const EditorExtensions(keymap: {'Hyper-x': null}))),
          unknownModifier);
      expect(identical(live.config, config), isTrue);
      final km = <String, KeyBinding?>{'Mod-b': null};
      expect(identical(compileKeymap(km), compileKeymap(km)), isTrue);
    });
  });

  group('TRANSACTION steps must be undoable', () {
    test(
        'dispatching UNDO / REDO / PROPOSE (not undoable here) throws before '
        'applying and rolls back earlier steps', () {
      final suggest = _makeConfig(suggestingAuthor: 'A');
      final config = _makeConfig();
      var s =
          _run(createEditor(suggest), suggest, const [InsertTextAction('abc')]);
      const proposal = ProposeAction(
          Proposal(groupId: 'g', author: 'B', edits: <ProposedEdit>[]));
      for (final bad in const <EditorAction>[
        UndoAction(),
        RedoAction(),
        proposal
      ]) {
        expect(
            () => _run(s, config, [
                  TransactionAction((tx) {
                    tx.dispatch(const InsertTextAction('X'));
                    tx.dispatch(bad);
                  }),
                ]),
            throwsA(predicate((e) => '$e'.contains('not undoable'))));
        expect(_textOf(s), 'abc');
      }
      s = _run(s, config, const [InsertTextAction('!')]);
      expect(_textOf(s), 'abc!');
      s = _run(s, config, const [UndoAction()]);
      expect(_textOf(s), 'abc');
      s = _run(s, config, const [UndoAction()]);
      expect(_textOf(s), '');
    });

    test(
        'suggestion accept / reject are ordinary undoable steps inside a '
        'transaction (one undo step for all)', () {
      final suggest = _makeConfig(suggestingAuthor: 'A');
      final config = _makeConfig();
      var s =
          _run(createEditor(suggest), suggest, const [InsertTextAction('abc')]);
      final suggestion = getSuggestions(s.document).first;
      s = _run(s, config, [
        TransactionAction((tx) {
          tx.dispatch(AcceptSuggestionAction(suggestion.id.value));
          tx.dispatch(const InsertTextAction('!'));
        }),
      ]);
      expect(getSuggestions(s.document), isEmpty);
      expect(_textOf(s), 'abc!');
      s = _run(s, config, const [UndoAction()]);
      expect(_textOf(s), 'abc');
      expect(getSuggestions(s.document), hasLength(1));
    });
  });

  group('round 2', () {
    test(
        'a swallowed nested-transaction failure rolls back the whole outer '
        'transaction and throws', () {
      final config = _makeConfig();
      var s =
          _run(createEditor(config), config, const [InsertTextAction('abc')]);
      final before = s.snapshot();
      expect(
          () => _run(s, config, [
                TransactionAction((tx) {
                  try {
                    tx.dispatch(TransactionAction((inner) {
                      inner.dispatch(const InsertTextAction('X'));
                      throw StateError('inner');
                    }));
                  } catch (_) {
                    // swallowed by the outer run
                  }
                  tx.dispatch(const InsertTextAction('Y'));
                }),
              ]),
          throwsA(
              predicate((e) => '$e'.contains('nested transaction failed'))));
      expect(identical(s.document, before.document), isTrue);
      expect(identical(s.selection, before.selection), isTrue);
      expect(s.storedAttrs, isNull);
      expect(_textOf(s), 'abc');
      s = _run(s, config, const [InsertTextAction('!')]);
      expect(_textOf(s), 'abc!');
      expect(s.selection.focus.offset, 4);
      expect(_textOf(_run(s, config, const [UndoAction()])), 'abc');
    });

    test(
        'AltGr text (Ctrl+Alt producing a character) never matches through '
        'the physical key', () {
      const km = <String, KeyBinding?>{'Mod-Alt-l': null};
      expect(
          matchKeyBinding(
              km,
              _ev('ł', code: 'KeyL', ctrlKey: true, altKey: true),
              ModConvention.ctrl),
          isNull);
      expect(
          matchKeyBinding(
              km,
              _ev('ł',
                  code: 'KeyL',
                  ctrlKey: true,
                  altKey: true,
                  getModifierState: (k) => k == 'AltGraph'),
              ModConvention.ctrl),
          isNull);
      expect(
          matchKeyBinding(
                  km,
                  _ev('l', code: 'KeyL', ctrlKey: true, altKey: true),
                  ModConvention.ctrl)
              ?.name,
          'Mod-Alt-l');
    });

    test(
        'AltGraph is trusted when reported: real Ctrl+Alt chords on any layout '
        '/ on a Mac still match', () {
      final cyr = _ev('и',
          code: 'KeyB',
          ctrlKey: true,
          altKey: true,
          getModifierState: (_) => false);
      expect(
          matchKeyBinding(const {'Ctrl-Alt-b': null}, cyr, ModConvention.ctrl)
              ?.name,
          'Ctrl-Alt-b');
      expect(
          matchKeyBinding(const {'Mod-Alt-b': null}, cyr, ModConvention.ctrl)
              ?.name,
          'Mod-Alt-b');
      final mac = _ev('∫', code: 'KeyB', ctrlKey: true, altKey: true);
      expect(
          matchKeyBinding(const {'Ctrl-Alt-b': null}, mac, ModConvention.meta)
              ?.name,
          'Ctrl-Alt-b');
      final ffMac = _ev('å',
          code: 'KeyA', altKey: true, getModifierState: (k) => k == 'AltGraph');
      expect(
          matchKeyBinding(const {'Alt-a': null}, ffMac, ModConvention.meta)
              ?.name,
          'Alt-a');
      final polish = _ev('ł',
          code: 'KeyL',
          ctrlKey: true,
          altKey: true,
          getModifierState: (k) => k == 'AltGraph');
      expect(
          matchKeyBinding(const {'Mod-Alt-l': null, 'Ctrl-Alt-l': null}, polish,
              ModConvention.ctrl),
          isNull);
    });
  });
}
