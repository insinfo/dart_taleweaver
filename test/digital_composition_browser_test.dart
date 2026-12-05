@TestOn('browser')
library;

// IME composition and fine contenteditable reconciliation through
// `DigitalEditorHost` / `DigitalDomReconciler`.
//
// Ports the composition cases of the TS digital suites:
// - `digital-reconciler.test.ts` "skips the actively-composed block while
//   isComposing (IME guard)";
// - `decorations.test.ts` "structural changes that hit the composed block are
//   deferred, then fully applied" (skipped earlier in
//   `digital_host_decorations_browser_test.dart`);
// - `digital-controller.test.ts` "compositionend with null data dispatches
//   nothing (D1)", "compositionend with committed text dispatches INSERT_TEXT",
//   "a peer change during IME composition never writes the DOM selection;
//   compositionend re-projects it";
// - `halted.test.ts` "a halt mid-composition drops the composed DOM text and
//   restores the last good projection" (Dart: read-only mid-composition).
//
// Plus the Dart host's own contract: the commit lands where the composition
// started as one undo step, Android-style re-opened words are replaced (not
// duplicated), and native edits made outside `beforeinput` (spellcheck
// without target ranges, non-cancelable input) are read back from the DOM or
// repaired from the model. Composition / input events are synthesized; the
// DOM mutations a real IME / browser would make are applied by hand.

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host_config.dart';
import 'package:taleweaver/src/core/digital/dom_browser_reconciler.dart';
import 'package:taleweaver/src/core/digital/editor_controller.dart';
import 'package:taleweaver/src/core/digital/render_to_dom.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_schema.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';

Position _pos(BlockId b, int o) => Position(blockId: b, offset: o);

SetSelectionAction _caret(BlockId b, int o) =>
    SetSelectionAction(Selection(anchor: _pos(b, o), focus: _pos(b, o)));

List<BlockId> _leaves(State s) => [
      for (final b in iterateLeafBlocksInDocumentOrder(s))
        if (b.inlineContent != null) b.id,
    ];

String _text(State s, BlockId id) {
  final items = resolveBlock(s, id)?.block.inlineContent?.items ?? const [];
  return [for (final i in items) i is TextItem ? i.text : ''].join();
}

/// The first text node below [node] (depth first), or null.
web.Text? _firstText(web.Node node) {
  if (node.nodeType == web.Node.TEXT_NODE) return node as web.Text;
  for (var i = 0; i < node.childNodes.length; i++) {
    final found = _firstText(node.childNodes.item(i)!);
    if (found != null) return found;
  }
  return null;
}

void _caretAt(web.Node node, int offset) =>
    web.window.getSelection()!.setBaseAndExtent(node, offset, node, offset);

class _Env {
  final DigitalEditorHost host;
  final web.HTMLElement container;
  int changes = 0;
  _Env(this.host, this.container);

  web.HTMLElement get surface => host.surface;
  State get doc => host.editorState.state;
  Selection get selection => host.editorState.selection;

  web.HTMLElement el(BlockId id) {
    final e = container.querySelector('[data-block-id="${id.value}"]');
    if (e == null) throw StateError('no element for $id');
    return e as web.HTMLElement;
  }

  web.Text textOf(BlockId id) => _firstText(el(id))!;

  void compositionStart() => surface.dispatchEvent(web.CompositionEvent(
      'compositionstart', web.CompositionEventInit(bubbles: true)));

  void compositionUpdate(String data) =>
      surface.dispatchEvent(web.CompositionEvent('compositionupdate',
          web.CompositionEventInit(data: data, bubbles: true)));

  /// `compositionend`; a null [data] is a cancelled composition (the
  /// engine's `data` is null at runtime).
  void compositionEnd(String? data) {
    final event = web.CompositionEvent('compositionend',
        web.CompositionEventInit(data: data ?? '', bubbles: true));
    if (data == null) {
      (globalContext['Object'] as JSObject).callMethod<JSAny?>(
        'defineProperty'.toJS,
        event,
        'data'.toJS,
        <String, Object?>{'value': null, 'configurable': true}.jsify(),
      );
    }
    surface.dispatchEvent(event);
  }

  /// Dispatches a `beforeinput` (or, with [type], an `input`) event; returns
  /// whether the host cancelled it.
  bool input(
    String inputType, {
    String? data,
    bool cancelable = true,
    bool isComposing = false,
    List<web.StaticRange> targetRanges = const [],
    String type = 'beforeinput',
  }) {
    final event = web.InputEvent(
      type,
      web.InputEventInit(
        inputType: inputType,
        data: data,
        bubbles: true,
        cancelable: cancelable,
        isComposing: isComposing,
        targetRanges: targetRanges.toJS,
      ),
    );
    surface.dispatchEvent(event);
    return event.defaultPrevented;
  }

  bool keydown(String key, {bool isComposing = false}) {
    final event = web.KeyboardEvent(
      'keydown',
      web.KeyboardEventInit(
        key: key,
        isComposing: isComposing,
        bubbles: true,
        cancelable: true,
      ),
    );
    surface.dispatchEvent(event);
    return event.defaultPrevented;
  }

  /// The model position the live DOM selection focus maps to.
  Position? get domFocus {
    final sel = web.window.getSelection()!;
    return host.selectionBridge.domToPosition(sel.focusNode!, sel.focusOffset);
  }
}

_Env _setup([String? text]) {
  final container = web.document.createElement('div') as web.HTMLElement;
  web.document.body!.replaceChildren(container);
  late final _Env env;
  final host = DigitalEditorHost.mount(
    container,
    config: DigitalEditorHostConfig(onChange: (_) => env.changes++),
  );
  env = _Env(host, container);
  addTearDown(() {
    host.destroy();
    container.remove();
  });
  if (text != null) host.dispatch(InsertTextAction(text));
  env.changes = 0;
  return env;
}

/// "Anna met Rosa" / "in Berlin".
({_Env env, BlockId p1, BlockId p2}) _twoParas() {
  final env = _setup();
  env.host.dispatch(const InsertTextAction('Anna met Rosa'));
  env.host.dispatch(const SplitNodeAction());
  env.host.dispatch(const InsertTextAction('in Berlin'));
  env.changes = 0;
  final ids = _leaves(env.doc);
  return (env: env, p1: ids[0], p2: ids[1]);
}

/// A peer's edit: [id]'s text replaced in the shared document, then
/// reconciled as a foreign change (no local undo, selection kept).
void _peerSetText(_Env env, BlockId id, String text) {
  final remote = applyOperation(env.doc, (doc) {
    doc.getBlockMap(id.value)![BlockFields.inlineContent] =
        InlineContent([TextItem(text: text)]);
  }, origin: 'peer');
  env.host.controller.reconcileForeignChange(remote.dirtyIds);
}

/// A canonical serialization (sorted attributes, merged adjacent text, the
/// selection-only `tw-selected` look dropped) to compare a reconciled DOM with
/// a fresh full render.
String _canon(web.Node node) {
  if (node.nodeType == web.Node.TEXT_NODE) return 'T(${node.nodeValue})';
  if (node.nodeType != web.Node.ELEMENT_NODE) return '';
  final el = node as web.Element;
  if (el.classList.contains('tw-selected-mark')) return '';
  final attrs = <String>[];
  for (var i = 0; i < el.attributes.length; i++) {
    final a = el.attributes.item(i)!;
    var value = a.value;
    if (a.name == 'class') {
      final tokens = value.split(' ')
        ..removeWhere((t) => t.isEmpty || t == 'tw-selected')
        ..sort();
      value = tokens.join(' ');
      if (value.isEmpty) continue;
    }
    attrs.add('${a.name}="$value"');
  }
  attrs.sort();
  final kids = <String>[];
  var text = StringBuffer();
  var inText = false;
  for (var i = 0; i < el.childNodes.length; i++) {
    final c = el.childNodes.item(i)!;
    if (c.nodeType == web.Node.TEXT_NODE) {
      text.write(c.nodeValue);
      inText = true;
      continue;
    }
    if (inText) {
      if (text.isNotEmpty) kids.add('T($text)');
      text = StringBuffer();
      inText = false;
    }
    final s = _canon(c);
    if (s.isNotEmpty) kids.add(s);
  }
  if (inText && text.isNotEmpty) kids.add('T($text)');
  return '<${el.localName} ${attrs.join(' ')}>${kids.join()}</>';
}

void _expectMatchesFullRender(_Env env, [String reason = '']) {
  final expected = renderDocumentToDom(
    env.doc,
    createDefaultComponentRegistry(),
    createDefaultAttrRegistry(),
    web.document,
    decorations: env.host.mergedDecorations,
  );
  expect(_canon(env.host.renderRoot!), _canon(expected), reason: reason);
}

web.StaticRange _range(web.Node node, int start, int end) =>
    web.StaticRange(web.StaticRangeInit(
      startContainer: node,
      startOffset: start,
      endContainer: node,
      endOffset: end,
    ));

void main() {
  group('DigitalDomReconciler IME guard', () {
    test('skips the actively-composed block while composing', () {
      final controller = DigitalEditorController();
      controller.dispatch(const InsertTextAction('aa'));
      final container = web.document.createElement('div') as web.HTMLElement;
      web.document.body!.replaceChildren(container);
      addTearDown(() => container.remove());
      final reconciler = DigitalDomReconciler(
        host: container,
        document: web.document,
        components: createDefaultComponentRegistry(),
        attrs: createDefaultAttrRegistry(),
      );
      reconciler.mount(controller.editor.state);
      addTearDown(reconciler.destroy);
      final id = controller.editor.selection.focus.blockId;
      final blockEl = container.querySelector('[data-block-id="${id.value}"]')!;
      final text = _firstText(blockEl)!;
      _caretAt(text, 0);

      // The composed paragraph is dirty; without the guard it is patched.
      controller.dispatch(const InsertTextAction('x'));
      reconciler.reconcile(controller.editor.state, composing: text);
      expect(
          container
              .querySelector('[data-block-id="${id.value}"]')!
              .isSameNode(blockEl),
          isTrue);
      expect(text.parentNode, isNotNull);
      expect(blockEl.textContent, 'aa'); // composition DOM untouched
      expect(reconciler.hasPending, isTrue);

      // Without the guard the same dirty block is brought up to date.
      reconciler.reconcile(controller.editor.state);
      expect(
          container.querySelector('[data-block-id="${id.value}"]')!.textContent,
          'aax');
      expect(reconciler.hasPending, isFalse);
    });

    test('restore() re-materializes the last projection wholesale', () {
      final controller = DigitalEditorController();
      controller.dispatch(const InsertTextAction('hello'));
      final container = web.document.createElement('div') as web.HTMLElement;
      web.document.body!.replaceChildren(container);
      addTearDown(() => container.remove());
      final reconciler = DigitalDomReconciler(
        host: container,
        document: web.document,
        components: createDefaultComponentRegistry(),
        attrs: createDefaultAttrRegistry(),
      );
      reconciler.mount(controller.editor.state);
      addTearDown(reconciler.destroy);
      final shown = container.textContent;
      final id = controller.editor.selection.focus.blockId;
      container.querySelector('[data-block-id="${id.value}"]')!.appendChild(
          web.document.createTextNode('あ')); // an IME writes into the DOM
      reconciler.restore();
      expect(container.textContent, shown);
    });
  });

  group('digital host IME composition', () {
    test('compositionend with committed text dispatches INSERT_TEXT', () {
      final env = _setup();
      final before = env.doc;
      env.compositionEnd('あ');
      expect(identical(env.doc, before), isFalse);
      expect(env.container.textContent, contains('あ'));
    });

    test('compositionend with null data dispatches nothing (D1)', () {
      final env = _setup('abc');
      final before = env.doc;
      env.compositionStart();
      env.compositionEnd(null);
      expect(identical(env.doc, before), isTrue);
      expect(env.changes, 0);
      expect(env.host.isComposing, isFalse);
    });

    test(
        'intermediate composition input is never cancelled nor dispatched; '
        'the commit lands where the composition started, as one undo step', () {
      final env = _setup('ab');
      final id = env.selection.focus.blockId;
      final text = env.textOf(id);
      _caretAt(text, 1);
      env.compositionStart();
      expect(env.host.isComposing, isTrue);
      expect(env.selection.focus, _pos(id, 1)); // synced at compositionstart

      expect(
          env.input('insertCompositionText',
              data: 'x', cancelable: false, isComposing: true),
          isFalse);
      text.insertData(1, 'x'); // what the IME shows
      _caretAt(text, 2);
      env.compositionUpdate('x');
      expect(env.host.compositionText, 'x');
      // The IME owns keys while composing (Enter picks a candidate).
      expect(env.keydown('Enter', isComposing: true), isFalse);
      web.document.dispatchEvent(web.Event('selectionchange'));
      env.input('insertCompositionText',
          data: 'xy', cancelable: false, isComposing: true);
      text.insertData(2, 'y');
      _caretAt(text, 3);
      env.compositionUpdate('xy');
      expect(_text(env.doc, id), 'ab');
      expect(env.changes, 0);
      expect(env.selection.focus, _pos(id, 1)); // frozen while composing

      env.compositionEnd('xy');
      expect(_text(env.doc, id), 'axyb');
      expect(env.changes, 1); // ONE transaction
      expect(env.selection.focus, _pos(id, 3));
      expect(env.el(id).textContent, 'axyb');
      expect(env.domFocus, _pos(id, 3)); // selection restored after it
      _expectMatchesFullRender(env);

      env.host.dispatch(const UndoAction());
      expect(_text(env.doc, id), 'ab');
    });

    test('a commit over a selection replaces it', () {
      final env = _setup('hello world');
      final id = env.selection.focus.blockId;
      final text = env.textOf(id);
      web.window.getSelection()!.setBaseAndExtent(text, 6, text, 11);
      env.compositionStart();
      env.input('insertCompositionText',
          data: 'w', cancelable: false, isComposing: true);
      text.replaceData(6, 5, 'w');
      env.compositionEnd('世界');
      expect(_text(env.doc, id), 'hello 世界');
      _expectMatchesFullRender(env);
    });

    test(
        'Android: a word re-opened for composition is replaced, not '
        'duplicated', () {
      final env = _setup('hello world');
      final id = env.selection.focus.blockId;
      final text = env.textOf(id);
      _caretAt(text, 5);
      env.compositionStart();
      // The keyboard re-opens "hello": the first composition input targets it.
      env.input('insertCompositionText',
          data: 'hello',
          cancelable: false,
          isComposing: true,
          targetRanges: [_range(text, 0, 5)]);
      env.compositionUpdate('hello');
      // Backspace inside the composition: a non-cancelable delete, then the
      // shorter composition text.
      expect(
          env.input('deleteContentBackward',
              cancelable: false, isComposing: true),
          isFalse);
      env.input('insertCompositionText',
          data: 'hell', cancelable: false, isComposing: true);
      text.deleteData(4, 1);
      _caretAt(text, 4);
      env.compositionUpdate('hell');
      expect(_text(env.doc, id), 'hello world');

      env.compositionEnd('hell');
      expect(_text(env.doc, id), 'hell world');
      expect(env.selection.focus, _pos(id, 4));
      expect(env.changes, 1);
      _expectMatchesFullRender(env);
    });

    test('Android: emptying a re-opened word deletes it', () {
      final env = _setup('hello world');
      final id = env.selection.focus.blockId;
      final text = env.textOf(id);
      _caretAt(text, 5);
      env.compositionStart();
      env.input('insertCompositionText',
          data: 'hello',
          cancelable: false,
          isComposing: true,
          targetRanges: [_range(text, 0, 5)]);
      env.input('insertCompositionText',
          data: '', cancelable: false, isComposing: true);
      text.deleteData(0, 5);
      env.compositionEnd('');
      expect(_text(env.doc, id), ' world');
      expect(env.selection.focus, _pos(id, 0));
      _expectMatchesFullRender(env);
    });

    test(
        'a peer change elsewhere is drawn at once; the composed block and the '
        'DOM selection are untouched; compositionend re-projects it', () {
      final t = _twoParas();
      final env = t.env;
      final text = env.textOf(t.p1);
      _caretAt(text, 1);
      env.compositionStart();
      text.insertData(1, 'あ'); // the IME writes into the DOM
      _caretAt(text, 2);

      _peerSetText(env, t.p2, 'in Paris');
      expect(_text(env.doc, t.p2), 'in Paris');
      expect(env.el(t.p2).textContent, 'in Paris'); // drawn at once
      expect(text.parentNode, isNotNull);
      expect(env.el(t.p1).textContent, 'Aあnna met Rosa');
      final sel = web.window.getSelection()!;
      expect(sel.focusNode!.isSameNode(text), isTrue); // never written
      expect(sel.focusOffset, 2);

      env.compositionEnd(null); // cancelled
      expect(env.el(t.p1).textContent, 'Anna met Rosa'); // composed DOM dropped
      expect(env.domFocus, _pos(t.p1, 1)); // re-projected
      _expectMatchesFullRender(env);
    });

    test('a peer change to the composed block is deferred, then applied', () {
      final t = _twoParas();
      final env = t.env;
      final text = env.textOf(t.p1);
      _caretAt(text, 4);
      env.compositionStart();
      _peerSetText(env, t.p1, 'Anna met Rosa today');
      expect(text.parentNode, isNotNull);
      expect(env.el(t.p1).textContent, 'Anna met Rosa'); // deferred
      env.compositionEnd('');
      expect(env.el(t.p1).textContent, 'Anna met Rosa today');
      _expectMatchesFullRender(env);
    });

    test(
        'structural changes that hit the composed block are deferred, then '
        'fully applied', () {
      final t = _twoParas();
      final env = t.env;
      final text = env.textOf(t.p2);
      _caretAt(text, 1);
      env.compositionStart();
      // A host edit removes the composed paragraph (merges it into p1).
      env.host.dispatch(DeleteRangeAction(
          Selection(anchor: _pos(t.p1, 13), focus: _pos(t.p2, 0))));
      expect(env.container.contains(text), isTrue); // composition DOM kept
      env.compositionEnd('');
      _expectMatchesFullRender(env, 'after the merge');
      final merged = _leaves(env.doc).single;

      // A list run restructured around the composed item.
      env.host.dispatch(const SelectAllAction());
      env.host.dispatch(const ToggleListAction('unordered'));
      env.host.dispatch(_caret(merged, 0));
      env.host.dispatch(const SplitNodeAction());
      final items = env.container.querySelectorAll('li');
      expect(items.length, 2);
      final composedText = _firstText(items.item(1)!)!;
      _caretAt(composedText, 0);
      env.compositionStart();
      env.host.dispatch(_caret(_leaves(env.doc).first, 0));
      // The first item leaves the list.
      env.host.dispatch(const ToggleListAction('unordered'));
      expect(env.container.contains(composedText), isTrue);
      env.compositionEnd('');
      _expectMatchesFullRender(env, 'after the list toggle');
    });

    test(
        'a decoration change while composing draws other blocks now, the '
        'composed block after it ends', () {
      final t = _twoParas();
      final env = t.env;
      final p1El = env.el(t.p1);
      _caretAt(env.textOf(t.p1), 1);
      env.compositionStart();
      env.host.setDecorations([
        InlineDecoration(id: 'anna', from: _pos(t.p1, 0), to: _pos(t.p1, 4)),
        InlineDecoration(id: 'berlin', from: _pos(t.p2, 3), to: _pos(t.p2, 9)),
      ]);
      expect(env.el(t.p1).isSameNode(p1El), isTrue);
      expect(env.container.querySelector('[data-tw-deco="anna"]'), isNull);
      expect(
          env.container.querySelector('[data-tw-deco="berlin"]')?.textContent,
          'Berlin');
      env.compositionEnd('');
      expect(env.container.querySelector('[data-tw-deco="anna"]')?.textContent,
          'Anna');
      _expectMatchesFullRender(env);
    });

    test(
        'read-only mid-composition drops the composed DOM text and restores '
        'the last good projection', () {
      final env = _setup('hello');
      final id = env.selection.focus.blockId;
      final shown = env.container.textContent;
      _caretAt(env.textOf(id), 5);
      env.compositionStart();
      env.el(id).appendChild(
          web.document.createTextNode('あ')); // the IME writes into the DOM
      env.host.setReadOnly(true);
      expect(env.host.isComposing, isFalse);
      expect(env.container.textContent, shown);
      // The IME commits later: still dropped, nothing dispatched.
      env.el(id).appendChild(web.document.createTextNode('い'));
      env.compositionEnd('い');
      expect(env.container.textContent, shown);
      expect(_text(env.doc, id), 'hello');
      expect(env.changes, 0);
    });

    test('cancelComposition() commits nothing and drops the composed DOM', () {
      final env = _setup('hello');
      final id = env.selection.focus.blockId;
      final text = env.textOf(id);
      _caretAt(text, 5);
      env.compositionStart();
      text.appendData('ちは');
      env.host.cancelComposition();
      expect(env.host.isComposing, isFalse);
      expect(env.el(id).textContent, 'hello');
      expect(_text(env.doc, id), 'hello');
      // A late compositionend without a composition: a stray commit of
      // nothing.
      env.compositionEnd('');
      expect(_text(env.doc, id), 'hello');
    });
  });

  group('digital host fine contenteditable reconciliation', () {
    test(
        'a spellcheck replacement without target ranges is read back from '
        'the DOM as one replacement', () {
      final env = _setup('I recieve it');
      final id = env.selection.focus.blockId;
      final text = env.textOf(id);
      _caretAt(text, 5);
      // No target range: nothing to map, the browser replaces natively.
      expect(env.input('insertReplacementText', data: 'receive'), isFalse);
      text.replaceData(2, 7, 'receive');
      _caretAt(text, 9);
      env.input('insertReplacementText', data: 'receive', type: 'input');
      expect(_text(env.doc, id), 'I receive it');
      expect(env.changes, 1);
      expect(env.selection.focus, _pos(id, 9));
      _expectMatchesFullRender(env);
      env.host.dispatch(const UndoAction());
      expect(_text(env.doc, id), 'I recieve it');
    });

    test(
        'a non-cancelable deletion is not dispatched; the native edit is read '
        'back on input', () {
      final env = _setup('hello');
      final id = env.selection.focus.blockId;
      final text = env.textOf(id);
      _caretAt(text, 5);
      expect(env.input('deleteContentBackward', cancelable: false), isFalse);
      expect(_text(env.doc, id), 'hello'); // not applied twice
      text.deleteData(4, 1);
      _caretAt(text, 4);
      env.input('deleteContentBackward', type: 'input');
      expect(_text(env.doc, id), 'hell');
      expect(env.selection.focus, _pos(id, 4));
      _expectMatchesFullRender(env);
    });

    test('a read-back change with repeated text ends at the DOM caret', () {
      final env = _setup('aa');
      final id = env.selection.focus.blockId;
      final text = env.textOf(id);
      _caretAt(text, 0);
      env.input('insertText', data: 'a', cancelable: false);
      text.insertData(0, 'a');
      _caretAt(text, 1);
      env.input('insertText', data: 'a', type: 'input');
      expect(_text(env.doc, id), 'aaa');
      expect(env.selection.focus, _pos(id, 1));
    });

    test('a native mutation that changes no text is repaired from the model',
        () {
      final env = _setup('plain');
      final id = env.selection.focus.blockId;
      final text = env.textOf(id);
      _caretAt(text, 2);
      // An unmapped input type: the browser formats natively.
      expect(env.input('formatFontColor'), isFalse);
      final b = web.document.createElement('b');
      text.parentNode!.insertBefore(b, text);
      b.appendChild(text);
      env.input('formatFontColor', type: 'input');
      expect(env.container.querySelector('b'), isNull);
      expect(_text(env.doc, id), 'plain');
      expect(env.changes, 0);
      _expectMatchesFullRender(env);
    });

    test('composition input events are never read back', () {
      final env = _setup('ab');
      final id = env.selection.focus.blockId;
      final text = env.textOf(id);
      _caretAt(text, 2);
      env.compositionStart();
      text.appendData('c');
      env.input('insertCompositionText',
          data: 'c', isComposing: true, type: 'input');
      expect(_text(env.doc, id), 'ab');
      env.compositionEnd('c');
      // Firefox fires the composition's `input` after `compositionend`.
      env.input('insertCompositionText', data: 'c', type: 'input');
      expect(_text(env.doc, id), 'abc');
      expect(env.changes, 1);
    });
  });
}
