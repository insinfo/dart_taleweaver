import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/builtin_attrs.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/extensions.dart';
import 'package:taleweaver/src/core/editor/proposals.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/mark_ranges.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

AttrRegistry _registry() {
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  return reg;
}

String _blockText(Editor editor) {
  final pId = editor.selection.focus.blockId;
  final items = getBlock(editor.document, pId)!.inlineContent!.items;
  return items.whereType<TextItem>().map((i) => i.text).join();
}

void main() {
  group('Transactions', () {
    test('multiple steps collapse into a single undo entry', () {
      final editor = createEditor(EditorConfig(attrRegistry: _registry()));
      editor.dispatch(
        TransactionAction((tx) {
          tx.dispatch(const InsertTextAction('Hello'));
          tx.dispatch(const InsertTextAction(' '));
          tx.dispatch(const InsertTextAction('world'));
        }),
      );
      expect(_blockText(editor), 'Hello world');

      editor.dispatch(const UndoAction());
      expect(_blockText(editor), '');
    });

    test('disallowed actions throw and roll back earlier steps', () {
      final editor = createEditor(EditorConfig(attrRegistry: _registry()));
      editor.dispatch(const InsertTextAction('Base'));

      expect(
        () => editor.dispatch(
          TransactionAction((tx) {
            tx.dispatch(const InsertTextAction(' + extra'));
            tx.dispatch(const UndoAction());
          }),
        ),
        throwsStateError,
      );
      expect(_blockText(editor), 'Base');

      expect(
        () => editor.dispatch(
          TransactionAction((tx) {
            tx.dispatch(
              ProposeAction(
                Proposal(
                  groupId: newSuggestionGroupId(),
                  author: 'bot',
                  edits: const [],
                ),
              ),
            );
          }),
        ),
        throwsStateError,
      );
    });
  });

  group('Input rules', () {
    test('text input rule replaces match on userInput', () {
      final editor = createEditor(
        EditorConfig(
          attrRegistry: _registry(),
          extensions: EditorExtensions(
            inputRules: [
              InputRule.text(pattern: RegExp(r'--$'), replace: '—'),
            ],
          ),
        ),
      );
      editor.dispatch(const InsertTextAction('a', userInput: true));
      editor.dispatch(const InsertTextAction('-', userInput: true));
      editor.dispatch(const InsertTextAction('-', userInput: true));
      expect(_blockText(editor), 'a—');
    });

    test('action input rule runs as its own undo entry', () {
      final editor = createEditor(
        EditorConfig(
          attrRegistry: _registry(),
          extensions: EditorExtensions(
            inputRules: [
              InputRule.actions(
                pattern: RegExp(r'--$'),
                replace: (_, range) => [
                  SetSelectionAction(
                    Span(anchor: range.from, focus: range.to),
                  ),
                  const ToggleStyleAction('bold'),
                ],
              ),
            ],
          ),
        ),
      );
      editor.dispatch(const InsertTextAction('a', userInput: true));
      editor.dispatch(const InsertTextAction('-', userInput: true));
      editor.dispatch(const InsertTextAction('-', userInput: true));
      final pId = editor.selection.focus.blockId;
      expect(getBlock(editor.document, pId)!.inlineContent!.items.length, 2);

      // One undo reverts just the input-rule transform back to plain "a--".
      editor.dispatch(const UndoAction());
      expect(_blockText(editor), 'a--');
      expect(getBlock(editor.document, pId)!.inlineContent!.items.length, 1);
    });

    test(
        'programmatic InsertTextAction (userInput: false) does not fire input rules',
        () {
      final editor = createEditor(
        EditorConfig(
          attrRegistry: _registry(),
          extensions: EditorExtensions(
            inputRules: [
              InputRule.text(pattern: RegExp(r'--$'), replace: '—'),
            ],
          ),
        ),
      );
      editor.dispatch(const InsertTextAction('--'));
      expect(_blockText(editor), '--');
    });
  });

  group('Triggers', () {
    test(
        'starts on user input, updates query, ends on space or Escape, and replaces with mark',
        () {
      final compReg = createDefaultComponentRegistry();
      final editor = createEditor(
        EditorConfig(
          attrRegistry: _registry(),
          componentRegistry: compReg,
          extensions: const EditorExtensions(
            triggers: [TriggerSpec(id: 'mention', text: '@')],
          ),
        ),
      );

      expect(escapeWouldChange(editor, compReg), isFalse);

      editor.dispatch(const InsertTextAction('hi ', userInput: true));
      expect(editor.activeTrigger, isNull);

      editor.dispatch(const InsertTextAction('@', userInput: true));
      final t1 = editor.activeTrigger;
      expect(t1, isNotNull);
      expect(t1!.id, 'mention');
      expect(t1.query, '');
      expect(escapeWouldChange(editor, compReg), isTrue);

      editor.dispatch(const InsertTextAction('an', userInput: true));
      final t2 = editor.activeTrigger;
      expect(t2, isNotNull);
      expect(t2!.query, 'an');
      expect(triggerChange(t1, t2), isA<TriggerUpdate>());

      // Replace trigger range with marked text + trailing space
      editor.dispatch(
        replaceRangeWithMarkedText(
          from: t2.from,
          to: t2.to,
          text: '@Anna',
          markKey: 'link',
          markValue: 'user:anna',
          suffix: ' ',
        ),
      );
      expect(editor.activeTrigger, isNull);
      expect(triggerChange(t2, editor.activeTrigger), isA<TriggerExit>());
      expect(_blockText(editor), 'hi @Anna ');
      final marks = getMarkRanges(editor.document, 'link');
      expect(marks.length, 1);
      expect(marks.single.value, 'user:anna');
    });

    test('startOfWord prevents triggering mid-word', () {
      final editor = createEditor(
        EditorConfig(
          attrRegistry: _registry(),
          extensions: const EditorExtensions(
            triggers: [
              TriggerSpec(id: 'mention', text: '@', startOfWord: true)
            ],
          ),
        ),
      );
      editor.dispatch(const InsertTextAction('a@', userInput: true));
      expect(editor.activeTrigger, isNull);
    });
  });

  group('Keymap', () {
    test(
        'parseKeyBinding, modConventionFor, explicit over Mod, and runKeyBinding',
        () {
      expect(modConventionFor('Mozilla/5.0 (Macintosh; Intel Mac OS X)'),
          ModConvention.meta);
      expect(modConventionFor('Mozilla/5.0 (X11; Linux x86_64)'),
          ModConvention.ctrl);

      final dash = parseKeyBinding('Mod--');
      expect(dash.mod, isTrue);
      expect(dash.key, '-');

      final calls = <String>[];
      final extensions = EditorExtensions(
        commands: {
          'shout': (ed, [dispatch]) {
            calls.add('shout');
            dispatch?.call(const InsertTextAction('!'));
            return true;
          },
          'explicit': (ed, [dispatch]) {
            calls.add('explicit');
            return true;
          },
        },
        keymap: const {
          'Mod-k': KeyBinding.named('shout'),
          'Meta-k': KeyBinding.named('explicit'),
          'Mod-b': null,
        },
      );

      final editor = createEditor(
        EditorConfig(attrRegistry: _registry(), extensions: extensions),
      );

      // On macOS, Meta-k is explicit and wins over Mod-k
      final resExplicit = runKeyBinding(
        extensions,
        const KeyEventLike(key: 'k', metaKey: true),
        ModConvention.meta,
        editor,
        editor.dispatch,
      );
      expect(resExplicit, KeyBindingResult.handled);
      expect(calls, ['explicit']);

      // On Linux, Ctrl+k hits Mod-k
      final resMod = runKeyBinding(
        extensions,
        const KeyEventLike(key: 'k', ctrlKey: true),
        ModConvention.ctrl,
        editor,
        editor.dispatch,
      );
      expect(resMod, KeyBindingResult.handled);
      expect(calls, ['explicit', 'shout']);
      expect(_blockText(editor), '!');

      // null binding blocks defaults
      final resBlocked = runKeyBinding(
        extensions,
        const KeyEventLike(key: 'b', ctrlKey: true),
        ModConvention.ctrl,
        editor,
        editor.dispatch,
      );
      expect(resBlocked, KeyBindingResult.blocked);

      // Unmatched key falls back
      final resFallback = runKeyBinding(
        extensions,
        const KeyEventLike(key: 'x', ctrlKey: true),
        ModConvention.ctrl,
        editor,
        editor.dispatch,
      );
      expect(resFallback, KeyBindingResult.fallback);
    });
  });
}
