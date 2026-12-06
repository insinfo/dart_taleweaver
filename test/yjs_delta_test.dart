// Port of referencias/yjs-main/tests/delta.tests.js.
//
// lib0 deltas are represented by [YDeltaBuilder] (children ops) and by the
// `{key: {type: 'insert' | 'delete', ...}}` attribute change maps of
// [YMap.toDelta]; the unified v14 `Y.Type` (attributes and children on one
// type) and the lib0 schema library are not part of the Dart port.
import 'package:taleweaver/src/yjs/diff_renderer.dart';
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/renderer.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

void main() {
  /// Delta is a versatile format to describe changes: "hello world" =>
  /// "hello!" is `retain(5).delete(6).insert('!')`.
  test('testDeltaBasics', () {
    // the state of our text document
    final state = YDeltaBuilder()..insert('hello world');
    // describe changes: delete " world" & insert "!"
    final change = YDeltaBuilder()
      ..retain(5)
      ..delete(6)
      ..insert('!');
    // apply changes to state
    state.apply(change);
    // compare state to expected state
    expect(state.equals(YDeltaBuilder()..insert('hello!')), isTrue);
  });

  test('testDeltaBasicSchema', () {},
      skip: 'lib0/schema typed deltas (`delta.\$delta({...})`) are not part '
          'of the Dart port');

  /// Deltas describe changes on attributes and children.
  test('testDeltaValues', () {
    // attribute changes: `setAttr('a', 42).deleteAttr('b')`
    final attrChanges = <String, Map<String, dynamic>>{
      'a': {'type': 'insert', 'value': 42},
      'b': {'type': 'delete'},
    };
    // child changes: `retain(5).delete(6).insert('!').insert([{...}])`
    final change = YDeltaBuilder()
      ..retain(5)
      ..delete(6)
      ..insert('!')
      ..insert([
        {'my': 'custom object'}
      ]);
    final log = <String>[];
    for (final entry in attrChanges.entries) {
      if (entry.value['type'] == 'insert') {
        log.add('set ${entry.key} to ${entry.value['value']}');
      } else if (entry.value['type'] == 'delete') {
        log.add('delete ${entry.key}');
      }
    }
    for (final op in change.done()) {
      if (op.containsKey('retain')) {
        log.add('retain ${op['retain']} child items');
      } else if (op.containsKey('delete')) {
        log.add('delete ${op['delete']} child items');
      } else if (op['insert'] is List) {
        log.add('insert child items: ${op['insert']}');
      } else if (op['insert'] is String) {
        log.add('insert textual content ${op['insert']}');
      }
    }
    expect(log, [
      'set a to 42',
      'delete b',
      'retain 5 child items',
      'delete 6 child items',
      'insert textual content !',
      'insert child items: [{my: custom object}]',
    ]);
  });

  test('testBasics', () {},
      skip: 'applies one delta with attributes AND children to a single '
          'unified v14 Y.Type (`applyDelta` + `toDeltaDeep`), which the '
          'flat Dart YText/YArray/YMap port does not have');

  /// Attributions describe the differences between two documents: deleted
  /// content renders as `{ delete: [] }`, inserted content as
  /// `{ insert: [] }`.
  test('testAttributions', () {
    final ydocV1 = YDoc();
    final ytypeV1 = ydocV1.getText('txt');
    ytypeV1.applyDelta([
      {'insert': 'hello world'}
    ]);
    // create a new version with updated content
    final ydoc = YDoc();
    applyUpdate(ydoc, encodeStateAsUpdate(ydocV1));
    final ytype = ydoc.getText('txt');
    // delete " world" and insert exclamation mark "!"
    ytype.applyDelta([
      {'retain': 5},
      {'delete': 6},
      {'insert': '!'},
    ]);
    final renderer = createDiffRenderer(ydocV1, ydoc);
    // get the attributed differences
    final attributedContent = ytype.toDelta(renderer: renderer);
    expect(
        attributedContent,
        (YDeltaBuilder()
              ..insert('hello')
              ..insert(' world', null, {'delete': []})
              ..insert('!', null, {'insert': []}))
            .done());
    // editor bindings observe the attributed changes
    var called = false;
    ytype.observe((event) {
      final attributedChange = event.getDelta(renderer: renderer);
      expect(
          attributedChange,
          (YDeltaBuilder()
                ..retain(11)
                ..insert('!', null, {'insert': []}))
              .done());
      final unattributedChange = event.delta;
      expect(
          unattributedChange,
          (YDeltaBuilder()
                ..retain(5)
                ..insert('!'))
              .done());
      called = true;
    });
    // apply a change to the attributed content
    ytype.applyDelta([
      {'retain': 11},
      {'insert': '!'}
    ], renderer: renderer);
    expect(called, isTrue);
  });

  group('YDeltaBuilder (lib0 delta subset)', () {
    test('retain attribution is tri-state', () {
      final d = YDeltaBuilder()
        ..useAttribution({
          'format': {'bold': []}
        })
        ..retain(1)
        ..retain(1, null, null)
        ..retain(1, null, {'insert': null})
        ..useAttribution(null)
        ..retain(1, null, null)
        ..retain(2);
      expect(d.done(), [
        {
          'retain': 1,
          'attribution': {
            'format': {'bold': []}
          }
        },
        {'retain': 1, 'attribution': null},
        {
          'retain': 1,
          'attribution': {
            'format': {'bold': []},
            'insert': null
          }
        },
        {'retain': 1, 'attribution': null},
      ]);
    });

    test('apply merges formats and attributions', () {
      final state = YDeltaBuilder()
        ..insert('ab', {
          'bold': true
        }, {
          'insert': ['u'],
          'format': {
            'bold': ['u'],
            'em': ['v']
          }
        })
        ..insert('cd');
      state.apply(YDeltaBuilder()
        ..retain(1, {
          'bold': null,
          'em': true
        }, {
          'format': {'bold': null}
        })
        ..retain(1, null, null)
        ..delete(1)
        ..insert('X', {'em': null}, {'insert': []}));
      expect(state.done(), [
        {
          'insert': 'a',
          'attributes': {'em': true},
          'attribution': {
            'insert': ['u'],
            'format': {
              'em': ['v']
            }
          }
        },
        {
          'insert': 'b',
          'attributes': {'bold': true}
        },
        {
          'insert': 'X',
          'attribution': {'insert': []}
        },
        {'insert': 'd'},
      ]);
    });

    test('diff produces a change that applies', () {
      final a = YDeltaBuilder()
        ..insert('hello ', {'bold': true})
        ..insert('world')
        ..insertEmbed({'img': 1});
      final b = YDeltaBuilder()
        ..insert('hello ')
        ..insert('there', null, {'insert': []})
        ..insertEmbed({'img': 1}, {'bold': true});
      final change = YDeltaBuilder.diff(a, b);
      final applied = a.clone()..apply(change);
      expect(applied.done(), b.done());
      expect(YDeltaBuilder.diff(b, b).isEmpty, isTrue);
    });
  });
}
