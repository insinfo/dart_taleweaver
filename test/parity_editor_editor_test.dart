// Parity port of `packages/core/src/editor/editor.test.ts`.
//
// TS stubs `queueMicrotask` to capture the asynchronously reported errors; the
// Dart shell reports through `scheduleMicrotask`, so the errors are captured
// with a guarded zone instead.
library;

import 'dart:async';

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/proposals.dart';
import 'package:taleweaver/src/core/state/block_position.dart';

import 'support/editor_core_helpers.dart';

/// Runs [body] in a zone that collects the errors reported asynchronously,
/// and waits for the microtask queue to drain before returning them.
Future<List<Object>> _collectReported(FutureOr<void> Function() body) async {
  final reported = <Object>[];
  final done = Completer<void>();
  unawaited(runZonedGuarded(() async {
    await body();
    // Let the scheduled reports run.
    await Future<void>.delayed(Duration.zero);
    done.complete();
  }, (error, _) => reported.add(error)));
  await done.future;
  return reported;
}

String _textOf(InsertTextAction a) => a.text;

void main() {
  group('Editor.dispatch', () {
    test(
        'a dispatch from a subscriber runs after every subscriber heard the current change',
        () {
      final editor = stateWithText('a');
      final heard = <String>[];
      editor.subscribe((change) {
        final action = change.action;
        if (action is InsertTextAction && action.text == 'b') {
          editor.dispatch(const InsertTextAction('c'));
        }
      });
      editor.subscribe((change) {
        final action = change.action;
        heard.add(action is InsertTextAction
            ? _textOf(action)
            : action.runtimeType.toString());
      });
      editor.dispatch(const InsertTextAction('b'));
      expect(heard, ['b', 'c']);
    });

    test(
        'a throwing subscriber stops nothing: the others hear the change, '
        'queued actions run, the error is reported asynchronously', () async {
      final editor = stateWithText('a');
      final id = firstChildId(editor.document)!;
      final heard = <String>[];
      final reported = await _collectReported(() {
        var first = true;
        editor.subscribe((_) {
          if (!first) return;
          first = false;
          editor.dispatch(const InsertTextAction('c'));
          throw StateError('subscriber failed');
        });
        editor.subscribe((change) {
          final action = change.action;
          heard.add(action is InsertTextAction
              ? action.text
              : action.runtimeType.toString());
        });
        expect(() => editor.dispatch(const InsertTextAction('b')),
            returnsNormally);
        expect(heard, ['b', 'c']);
        expect(getTextOf(editor.document, id), 'abc');
      });
      expect(reported, hasLength(1));
      expect('${reported.single}', contains('subscriber failed'));
    });

    test(
        "a queued action that throws is rolled back and reported; the next "
        "queued action runs; the outermost one's error reaches its caller",
        () async {
      final editor = stateWithText('a');
      final id = firstChildId(editor.document)!;
      Never boom() => throw StateError('action failed');
      Future<ProposeResult>? proposed;
      final reported = await _collectReported(() async {
        late void Function() off;
        off = editor.subscribe((_) {
          off();
          editor.dispatch(TransactionAction((tx) {
            tx.dispatch(const InsertTextAction('X'));
            boom();
          }));
          editor.dispatch(const InsertTextAction('c'));
        });
        editor.dispatch(const InsertTextAction('b'));
        expect(getTextOf(editor.document, id), 'abc');
        // The outermost action's error escapes only after the queue drains:
        // what it dispatched before failing still runs.
        expect(
          () => editor.dispatch(TransactionAction((_) {
            editor.dispatch(const InsertTextAction('c'));
            proposed = dispatchProposal(
              editor,
              Proposal(
                groupId: newSuggestionGroupId(),
                author: 'a',
                edits: [
                  ProposedFormatEdit(
                    from: Position(blockId: id, offset: 0),
                    to: Position(blockId: id, offset: 1),
                    attrs: const {'bold': true},
                  ),
                ],
              ),
            );
            boom();
          })),
          throwsA(isA<StateError>()
              .having((e) => e.message, 'message', contains('action failed'))),
        );
        expect(getTextOf(editor.document, id), 'abcc');
        final verdict = await proposed!;
        expect(verdict.ok, isTrue);
      });
      expect(reported, hasLength(1));
      expect('${reported.single}', contains('action failed'));
    });
  });

  group('Editor.setConfig', () {
    test('refuses a config with other registries', () {
      final editor = stateWithText('a');
      final cfg = editor.config;
      expect(
        () => editor.setConfig(EditorConfig(
          componentRegistry: cfg.componentRegistry,
          attrRegistry: createDefaultAttrRegistry(),
          containerWidth: cfg.containerWidth,
        )),
        throwsA(isA<StateError>().having(
            (e) => e.message, 'message', contains('registries are fixed'))),
      );
      expect(identical(editor.config, cfg), isTrue);
    });
  });
}
