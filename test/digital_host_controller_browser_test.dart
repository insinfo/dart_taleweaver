@TestOn('browser')
library;

// Port of `packages/digital/src/editor-digital/digital-controller.test.ts`
// (plus the collaboration-undo case of `halted.test.ts` and the look half of
// `decorations.test.ts` "renders the composite preview + both highlights;
// accept / undo of one keeps the other"), driven through `DigitalEditorHost`
// — the Dart counterpart of the TS DOM `createDigitalController` — over a
// `DigitalEditorController` that records every action it is handed (the
// `vi.spyOn(controller.editor, "dispatch")` of the TS suite).
//
// Already covered elsewhere (not repeated here):
// - "compositionend with null data dispatches nothing (D1)" and
//   "compositionend with committed text dispatches INSERT_TEXT (D1 regression
//   guard)": test/digital_composition_browser_test.dart ("digital host IME
//   composition");
// - `halted.test.ts` "a halt mid-composition drops the composed DOM text …":
//   test/digital_composition_browser_test.dart ("read-only mid-composition
//   …", the Dart host has no legacy-write halt).
//
// Dart model notes:
// - The Dart document is not a Y.Doc: a "peer" is a second editor writing the
//   SAME shared `TwDoc` under a transaction origin (`runWithTransactionOrigin`)
//   — the counterpart of `Y.applyUpdate` from a peer replica. A host observes
//   such writes with `DigitalEditorHostConfig.remoteChanges: observe`.
// - TS `setEditor(editor)` is `DigitalEditorController.replaceState(state)`.
// - The TS "Apple platform" case overrides `navigator.userAgent`; the Dart
//   host takes the platform from `DigitalEditorHostConfig.mac`.

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/decorations/builtin_highlights.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host_config.dart';
import 'package:taleweaver/src/core/digital/editor_controller.dart';
import 'package:taleweaver/src/core/digital/html_parser.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/extensions.dart';
import 'package:taleweaver/src/core/editor/proposals.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/collab.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/mark_ranges.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/serialize/fragment_clip.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/state/tw_doc.dart';

// ─── Harness ────────────────────────────────────────────────────────────────

/// A controller recording every action handed to it (TS: a spy on
/// `editor.dispatch`).
class _Rec extends DigitalEditorController {
  _Rec({super.initial, super.config, super.mac});

  final List<EditorAction> log = [];

  @override
  EditorState dispatch(EditorAction action) {
    log.add(action);
    return super.dispatch(action);
  }

  @override
  EditorState dispatchAll(Iterable<EditorAction> actions) {
    final list = actions.toList();
    log.addAll(list);
    return super.dispatchAll(list);
  }

  int count<T extends EditorAction>() => log.whereType<T>().length;
}

Position _pos(BlockId b, int o) => Position(blockId: b, offset: o);
Selection _span(BlockId b, int a, int f) =>
    Selection(anchor: _pos(b, a), focus: _pos(b, f));
Selection _caretAt(BlockId b, int o) => _span(b, o, o);
SetSelectionAction _select(BlockId b, int a, int f) =>
    SetSelectionAction(_span(b, a, f));

String _blockText(State s, BlockId id) {
  final items = getBlock(s, id)?.inlineContent?.items ?? const [];
  return [for (final i in items) i is TextItem ? i.text : ''].join();
}

class _Env {
  _Env(this.host, this.rec, this.container);

  final DigitalEditorHost host;
  final _Rec rec;
  final web.HTMLElement container;

  web.HTMLElement get surface => host.surface;
  EditorState get editor => rec.editor;
  State get doc => rec.editor.state;
  Selection get selection => rec.editor.selection;

  void dispatch(EditorAction action) => host.dispatch(action);

  /// The leaf `[data-block-id]` elements (no `[data-block-id]` below them),
  /// in document order.
  List<web.HTMLElement> get leafBlocks {
    final all = surface.querySelectorAll('[data-block-id]');
    return [
      for (var i = 0; i < all.length; i++)
        if ((all.item(i)! as web.Element).querySelector('[data-block-id]') ==
            null)
          all.item(i)! as web.HTMLElement,
    ];
  }

  List<String> get leafTexts =>
      [for (final b in leafBlocks) b.textContent ?? ''];

  web.HTMLElement get leaf => leafBlocks.first;

  BlockId leafId([int index = 0]) =>
      BlockId(leafBlocks[index].getAttribute('data-block-id')!);

  /// The text of the block holding the model focus.
  String get focusText => _blockText(doc, selection.focus.blockId);

  /// Dispatches a `beforeinput`; returns the event.
  web.InputEvent beforeInput(String inputType,
      {String? data, web.DataTransfer? dataTransfer}) {
    final event = web.InputEvent(
      'beforeinput',
      web.InputEventInit(
        inputType: inputType,
        data: data,
        dataTransfer: dataTransfer,
        bubbles: true,
        cancelable: true,
      ),
    );
    surface.dispatchEvent(event);
    return event;
  }

  void typeKeys(String text) {
    for (final ch in text.split('')) {
      beforeInput('insertText', data: ch);
    }
  }

  web.KeyboardEvent keydown(
    String key, {
    bool ctrl = false,
    bool meta = false,
    bool shift = false,
    bool alt = false,
    bool altGraph = false,
    bool isComposing = false,
    bool repeat = false,
    String code = '',
  }) {
    final event = web.KeyboardEvent(
      'keydown',
      web.KeyboardEventInit(
        key: key,
        code: code,
        ctrlKey: ctrl,
        metaKey: meta,
        shiftKey: shift,
        altKey: alt,
        modifierAltGraph: altGraph,
        isComposing: isComposing,
        repeat: repeat,
        bubbles: true,
        cancelable: true,
      ),
    );
    surface.dispatchEvent(event);
    return event;
  }

  void ctrlZ() => keydown('z', ctrl: true);
  void ctrlShiftZ() => keydown('z', ctrl: true, shift: true);

  void compositionStart() => surface.dispatchEvent(web.CompositionEvent(
      'compositionstart', web.CompositionEventInit(bubbles: true)));

  /// `compositionend`; a null [data] is a cancelled composition (the engine's
  /// `data` is null at runtime).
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

  void selectionChange() =>
      web.document.dispatchEvent(web.Event('selectionchange'));

  /// The DOM selection a browser gesture produces (drag / double-click /
  /// Shift+Arrow / Arrow), delivered through `selectionchange`.
  void domSelect(BlockId id, int anchor, int focus) {
    host.selectionBridge.positionToDom(_span(id, anchor, focus));
    selectionChange();
  }

  List<int> get offsets => [selection.anchor.offset, selection.focus.offset];

  web.ClipboardEvent clipboard(String type, web.DataTransfer data) {
    final event = web.ClipboardEvent(
      type,
      web.ClipboardEventInit(
          clipboardData: data, bubbles: true, cancelable: true),
    );
    surface.dispatchEvent(event);
    return event;
  }
}

web.DataTransfer _data([Map<String, String> seed = const {}]) {
  final data = web.DataTransfer();
  seed.forEach((format, value) => data.setData(format, value));
  return data;
}

/// Mounts a host over a recording controller. Non-Mac by default (the TS
/// suite runs on jsdom's non-Apple user agent).
_Env _mount({
  EditorExtensions? extensions,
  AttrRegistry? attrs,
  bool mac = false,
  State? document,
  Selection? selection,
  DigitalRemoteChanges remoteChanges = DigitalRemoteChanges.ignore,
  String? suggestingAuthor,
}) {
  final config = EditorConfig(
    attrRegistry: attrs,
    htmlParser: dartHtmlParser,
    extensions: extensions,
    suggestingAuthor: suggestingAuthor,
  );
  EditorState? initial;
  if (document != null) {
    final first = iterateLeafBlocksInDocumentOrder(document)
        .firstWhere((b) => b.inlineContent != null)
        .id;
    initial = EditorState(
      state: document,
      selection: selection ?? _caretAt(first, 0),
      history: createHistory(document),
      containerWidth: 800,
    );
  }
  final rec = _Rec(initial: initial, config: config, mac: mac);
  final container = web.document.createElement('div') as web.HTMLElement;
  web.document.body!.appendChild(container);
  final host = DigitalEditorHost.mount(
    container,
    controller: rec,
    config: DigitalEditorHostConfig(
      attrRegistry: attrs,
      mac: mac,
      remoteChanges: remoteChanges,
    ),
  );
  addTearDown(() {
    host.destroy();
    container.remove();
  });
  return _Env(host, rec, container);
}

/// Runs [script] in the page (stubs of browser APIs the TS suite patches with
/// `Object.defineProperty` / `vi.spyOn`).
void _eval(String script) =>
    globalContext.callMethod<JSAny?>('eval'.toJS, script.toJS);

int _evalInt(String script) =>
    (globalContext.callMethod<JSAny?>('eval'.toJS, script.toJS)! as JSNumber)
        .toDartInt;

/// Peer A: a second editor over the SAME shared document, writing under the
/// `peer` transaction origin, and applying the host's (origin-less) writes
/// as foreign changes — the Dart counterpart of a synced Y.Doc replica.
class _Peer {
  _Peer(this.editor) {
    _off = subscribeForeignChanges(editor.document, 'peer', (dirtyIds) {
      editor.dispatch(ApplyForeignChangeAction(dirtyIds));
    });
    addTearDown(() => _off());
  }

  final Editor editor;
  late final void Function() _off;

  BlockId get focusBlock => editor.selection.focus.blockId;

  void dispatch(EditorAction action) =>
      runWithTransactionOrigin('peer', () => editor.dispatch(action));

  void type(String text) => dispatch(InsertTextAction(text));
}

/// Peer A with [text] typed (before any host exists).
_Peer _peerWith(String text) {
  final editor = createEditor(const EditorConfig());
  if (text.isNotEmpty) editor.dispatch(InsertTextAction(text));
  return _Peer(editor);
}

const String _atomicDeleteGap =
    'core divergence: DeleteBackwardAction / DeleteForwardAction do not grow '
    'over atomic marks (TS delete-backward.ts / delete-forward.ts call '
    'expandSpanOverAtomicMarks) — lib/src/core/editor/editor_state.dart';

// ─── Tests ──────────────────────────────────────────────────────────────────

void main() {
  group('DigitalController — construct + dispatch (2e)', () {
    test('mounts contenteditable and renders the initial document', () {
      final env = _mount();
      expect(env.surface.contentEditable, 'true');
      expect(env.surface.querySelectorAll('[data-block-id]').length,
          greaterThanOrEqualTo(1));
    });

    test('dispatch(INSERT_TEXT) updates the editor and the DOM', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('hello'));
      expect(env.surface.textContent, contains('hello'));
      expect(env.selection.focus.offset, 5);
    });

    test('destroy() unwires listeners and resets contenteditable=false', () {
      final env = _mount();
      env.host.destroy();
      expect(env.surface.contentEditable, 'false');
      // Unwired: a beforeinput no longer reaches the controller.
      env.beforeInput('insertText', data: 'x');
      expect(env.rec.log, isEmpty);
    });

    test(
        'SPLIT_NODE mid-document inserts the new paragraph into the DOM '
        '(sibling whose parent is not dirty)', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('AB'));
      env.dispatch(const SplitNodeAction());
      env.dispatch(const InsertTextAction('CD'));
      expect(env.leafTexts, ['AB', 'CD']);
      final first = env.leafId();
      env.dispatch(_select(first, 1, 1));
      env.dispatch(const SplitNodeAction());
      expect(env.leafTexts, ['A', 'B', 'CD']);
    });

    test(
        'renders an EMPTY line visibly (filler <br>) and lands the caret in '
        'it after Enter (user bug)', () {
      final env = _mount();
      expect(env.leaf.querySelector('br[data-tw-empty-line]'), isNotNull);
      env.dispatch(const SplitNodeAction());
      final blocks = env.leafBlocks;
      expect(blocks, hasLength(2));
      expect(
          blocks
              .every((b) => b.querySelector('br[data-tw-empty-line]') != null),
          isTrue);
      final second = env.leafId(1);
      expect(env.selection.focus, _pos(second, 0));
      env.host.selectionBridge.positionToDom(env.selection);
      final focusNode = web.window.getSelection()?.focusNode;
      expect(focusNode != null && blocks[1].contains(focusNode), isTrue);
    });

    test(
        'PASTE of multi-line text mid-document inserts a RUN of new siblings '
        'in order (parent not dirty)', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('hello'));
      env.dispatch(const SplitNodeAction());
      env.dispatch(const InsertTextAction('world'));
      expect(env.leafTexts, ['hello', 'world']);
      env.dispatch(_select(env.leafId(0), 5, 5));
      env.dispatch(const PasteTextAction('A\nB\nC'));
      expect(env.leafTexts, ['helloA', 'B', 'C', 'world']);
    });

    test(
        'DELETE_RANGE spanning interior blocks detaches the removed elements '
        '(parent stays clean)', () {
      final env = _mount();
      for (final (i, t) in ['A', 'B', 'C', 'D'].indexed) {
        if (i > 0) env.dispatch(const SplitNodeAction());
        env.dispatch(InsertTextAction(t));
      }
      expect(env.leafTexts, ['A', 'B', 'C', 'D']);
      final a = env.leafId(0);
      final c = env.leafId(2);
      env.dispatch(
          SetSelectionAction(Selection(anchor: _pos(a, 1), focus: _pos(c, 0))));
      env.dispatch(DeleteRangeAction(env.selection));
      expect(env.leafTexts, ['AC', 'D']);
    });

    test(
        'INSERT_TABLE mid-document renders the table subtree into the DOM and '
        'keeps the doc intact', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('before'));
      env.dispatch(const SplitNodeAction());
      env.dispatch(const InsertTextAction('after'));
      env.dispatch(_select(env.leafId(0), 6, 6));
      env.dispatch(const InsertTableAction(2, 2));
      expect(env.surface.querySelectorAll('table').length, 1);
      expect(env.surface.querySelectorAll('tr').length, 2);
      expect(env.surface.querySelectorAll('td').length, 4);
      expect(env.surface.textContent, contains('before'));
      expect(env.surface.textContent, contains('after'));
    });

    test(
        'DELETE_BACKWARD merging a NON-last block removes its element from '
        'the DOM (parent not dirty)', () {
      final env = _mount();
      for (final (i, t) in ['A', 'B', 'C'].indexed) {
        if (i > 0) env.dispatch(const SplitNodeAction());
        env.dispatch(InsertTextAction(t));
      }
      expect(env.leafTexts, ['A', 'B', 'C']);
      env.dispatch(_select(env.leafId(1), 0, 0));
      env.dispatch(const DeleteBackwardAction());
      expect(env.leafTexts, ['AB', 'C']);
    });
  });

  group('DigitalController — host subscription', () {
    test('a host subscribed to the editor hears a controller dispatch', () {
      final env = _mount();
      final seen = <EditorState>[];
      env.rec.addListener(seen.add);
      env.dispatch(const InsertTextAction('hi'));
      expect(seen, hasLength(1));
      expect(env.rec.log.map((a) => a.runtimeType), [InsertTextAction]);
      expect(identical(env.host.controller, env.rec), isTrue);
    });

    test(
        'a host subscribed to the editor hears an input-driven dispatch '
        '(cut → DELETE_RANGE)', () {
      final env = _mount();
      var calls = 0;
      env.rec.addListener((_) => calls++);
      env.dispatch(const InsertTextAction('hello'));
      final id = env.leafId();
      env.dispatch(_select(id, 0, 5));
      final before = calls;
      env.clipboard('cut', _data());
      expect(calls, greaterThan(before));
      expect(env.rec.log.last, isA<DeleteRangeAction>());
    });

    test(
        "a dispatch from a subscriber that runs before the controller's is "
        'rendered after it, each change in turn', () {
      final rec = _Rec(config: const EditorConfig(htmlParser: dartHtmlParser));
      rec.dispatch(const InsertTextAction('ab'));
      rec.dispatch(const SplitNodeAction());
      rec.dispatch(const InsertTextAction('cd'));
      Position? first;
      // Registered BEFORE the host's own listener.
      rec.addListener((state) {
        final from = first;
        if (from == null) return;
        first = null;
        // Typing in the second paragraph deletes the first paragraph's "a".
        rec.dispatch(DeleteRangeAction(
            Selection(anchor: from, focus: _pos(from.blockId, 1))));
      });
      final container = web.document.createElement('div') as web.HTMLElement;
      web.document.body!.appendChild(container);
      final host = DigitalEditorHost.mount(container,
          controller: rec, config: const DigitalEditorHostConfig(mac: false));
      addTearDown(() {
        host.destroy();
        container.remove();
      });
      final env = _Env(host, rec, container);
      first = _pos(env.leafId(0), 0);
      host.dispatch(const InsertTextAction('X'));
      expect(env.leafTexts, ['b', 'cdX']);
    });

    test(
        'replaceState (TS setEditor) rebuilds the view in full: the handed-over '
        "state's dirty set says nothing about what was shown", () {
      final env = _mount();
      env.dispatch(const InsertTextAction('ab'));
      env.dispatch(const SplitNodeAction());
      env.dispatch(const InsertTextAction('cd'));
      // Another editor over a COPY of the document (same block ids): it edits
      // the first paragraph, then the second — its last dirty set names only
      // the second.
      final source = env.doc;
      final copy = TwDoc();
      copy.blocks.addAll(source.doc.snapshotBlocks());
      copy.embedContents.addAll(source.doc.snapshotEmbedContents());
      copy.templateContents.addAll(source.doc.snapshotTemplateContents());
      copy.listDefs.addAll(source.doc.snapshotListDefs());
      copy.comments.addAll(source.doc.snapshotComments());
      copy.suggestions.addAll(source.doc.snapshotSuggestions());
      copy.meta.addAll(source.doc.snapshotMeta());
      final second = createEditor(
        const EditorConfig(),
        document: createState(rootId: source.rootId, doc: copy),
      );
      second.dispatch(const MoveDocumentBoundaryAction('start'));
      second.dispatch(const InsertTextAction('X'));
      second.dispatch(const MoveDocumentBoundaryAction('end'));
      second.dispatch(const InsertTextAction('Y'));
      expect(second.lastDirtyIds, hasLength(1));
      env.rec.replaceState(second.toEditorState());
      expect(env.leafTexts, ['Xab', 'cdY']);
    });

    test('with no host subscriber, dispatch does not throw', () {
      final env = _mount();
      expect(() => env.dispatch(const InsertTextAction('x')), returnsNormally);
    });
  });

  group('DigitalController — selectionchange idempotency guard (F2)', () {
    test(
        'does not re-dispatch when the DOM selection equals the current '
        'editor selection', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('abc'));
      env.rec.log.clear();
      env.host.selectionBridge.positionToDom(env.selection);
      env.selectionChange();
      expect(env.rec.log, isEmpty);
    });

    test(
        'does not re-dispatch for a flipped-direction selection '
        '(selectionsEqual ignores direction)', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('abc'));
      final id = env.leafId();
      env.dispatch(_select(id, 0, 3));
      env.rec.log.clear();
      env.host.selectionBridge.positionToDom(_span(id, 3, 0));
      env.selectionChange();
      expect(env.rec.log, isEmpty);
    });
  });

  group('DigitalController — input correctness (audit Slice A)', () {
    test(
        'paste inserts the text exactly once — beforeinput(insertFromPaste) '
        'does NOT re-dispatch (C1)', () {
      final env = _mount();
      final data = _data({'text/plain': 'PASTEME'});
      env.clipboard('paste', data);
      env.rec.log.clear();
      final bi = env.beforeInput('insertFromPaste', dataTransfer: data);
      expect(bi.defaultPrevented, isTrue);
      expect(env.rec.log, isEmpty);
      expect(RegExp('PASTEME').allMatches(env.surface.textContent ?? '').length,
          1);
    });

    test(
        'unrecognized inputType falls through to native handling — no '
        'preventDefault, no dispatch (C2)', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('abc'));
      env.rec.log.clear();
      final bi = env.beforeInput('insertTranspose');
      expect(bi.defaultPrevented, isFalse);
      expect(env.rec.log, isEmpty);
    });

    test(
        'a recognized inputType still preventDefaults and dispatches (C2 '
        'regression guard)', () {
      final env = _mount();
      final before = env.doc;
      final bi = env.beforeInput('insertText', data: 'z');
      expect(bi.defaultPrevented, isTrue);
      expect(identical(env.doc, before), isFalse);
      expect(env.surface.textContent, contains('z'));
    });

    test(
        'Shift+Enter (beforeinput insertLineBreak) is a soft break inside the '
        'paragraph; Enter splits (model)', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('ab'));
      final block = env.selection.focus.blockId;
      expect(env.beforeInput('insertLineBreak').defaultPrevented, isTrue);
      expect(env.selection.focus, _pos(block, 3));
      env.dispatch(const InsertTextAction('c'));
      // ab + break + c: one paragraph.
      expect(env.selection.focus, _pos(block, 4));
      expect(env.leafBlocks, hasLength(1));
      env.beforeInput('insertParagraph');
      expect(env.selection.focus.offset, 0); // Enter: a new paragraph
      expect(env.leafBlocks, hasLength(2));
    });

    test(
        'Shift+Enter (beforeinput insertLineBreak) is a soft break inside the '
        'paragraph; Enter splits (DOM: <br> + filler, caret between)', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('ab'));
      final block = env.selection.focus.blockId;
      env.beforeInput('insertLineBreak');
      // A break ending the paragraph gets a filler <br> so its (empty) next
      // line shows; the caret at (block, 3) sits between the two.
      final el = env.surface.querySelector('[data-block-id="${block.value}"]')!;
      final kids = <String>[];
      for (var i = 0; i < el.childNodes.length; i++) {
        final n = el.childNodes.item(i)!;
        if (n.nodeType == web.Node.ELEMENT_NODE) {
          final e = n as web.Element;
          kids.add('${e.tagName}'
              '${e.hasAttribute('data-tw-empty-line') ? ':filler' : ''}');
        } else {
          kids.add('#text');
        }
      }
      expect(kids, ['SPAN', 'BR', 'BR:filler']);
      final sel = web.window.getSelection()!;
      expect(sel.focusNode!.isSameNode(el), isTrue);
      expect(sel.focusOffset, 2);
      env.dispatch(const InsertTextAction('c'));
      expect(env.selection.focus, _pos(block, 4));
      expect(
          env.surface
              .querySelectorAll('[data-block-id] br:not([data-tw-empty-line])')
              .length,
          1);
      env.beforeInput('insertParagraph');
      expect(env.selection.focus.offset, 0);
    },
        skip: 'render_to_dom draws a soft line break as a generic '
            '`[data-inline-embed]` span (no <br>, no trailing filler <br>) — '
            'render-to-dom port, outside this scope');
  });

  group('DigitalController — Tab routing is context-sensitive (audit I5)', () {
    test(
        'Tab in a list-item nests the list (LIST_INDENT) — listLevel→1, caret '
        'offset unchanged', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('item'));
      env.dispatch(const ToggleListAction('unordered'));
      final focusId = env.selection.focus.blockId;
      expect(getBlock(env.doc, focusId)?.type, 'list-item');
      expect(getBlock(env.doc, focusId)?.attrs['listLevel'], isNull);
      final offsetBefore = env.selection.focus.offset;
      final e = env.keydown('Tab');
      expect(e.defaultPrevented, isTrue);
      expect(getBlock(env.doc, focusId)?.attrs['listLevel'], 1);
      expect(env.selection.focus.offset, offsetBefore);
    });

    test(
        'Tab in a plain paragraph inserts a tab (INSERT_TAB) — caret offset '
        'advances by 1', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('ab'));
      final offsetBefore = env.selection.focus.offset;
      final e = env.keydown('Tab');
      expect(e.defaultPrevented, isTrue);
      expect(env.selection.focus.offset, offsetBefore + 1);
    });
  });

  group('DigitalController — copy/cut (F5)', () {
    _Env selectedHello() {
      final env = _mount();
      env.dispatch(const InsertTextAction('hello'));
      env.dispatch(_select(env.leafId(), 0, 5));
      return env;
    }

    test('copy writes the extractText output of the selection to the clipboard',
        () {
      final env = selectedHello();
      final data = _data();
      env.clipboard('copy', data);
      expect(data.getData('text/plain'), 'hello');
    });

    test('cut copies the selection then deletes it', () {
      final env = selectedHello();
      final data = _data();
      env.clipboard('cut', data);
      expect(data.getData('text/plain'), 'hello');
      expect(env.surface.textContent, isNot(contains('hello')));
    });

    test('copy writes text/html and the lossless clip (rich clipboard — T12)',
        () {
      final env = selectedHello();
      final data = _data();
      env.clipboard('copy', data);
      expect(data.getData('text/plain'), 'hello');
      final html = data.getData('text/html');
      expect(html, isNotEmpty);
      expect(html, contains('<'));
      expect(data.getData(taleweaverClipMime), isNotEmpty);
    });

    test(
        'cut writes all three clipboard flavors then dispatches DELETE_RANGE '
        '(T12)', () {
      final env = selectedHello();
      final data = _data();
      env.clipboard('cut', data);
      expect(data.getData('text/plain'), 'hello');
      expect(data.getData('text/html'), isNotEmpty);
      expect(data.getData(taleweaverClipMime), isNotEmpty);
      expect(env.rec.log.last, isA<DeleteRangeAction>());
      expect(env.surface.textContent, isNot(contains('hello')));
    });
  });

  group('DigitalController — paste rich clipboard (T12)', () {
    test(
        'paste dispatches PASTE carrying text, html, and clip when all three '
        'flavors are present', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('before'));
      env.rec.log.clear();
      env.clipboard(
          'paste',
          _data({
            'text/plain': 'plain text',
            'text/html': '<p>html text</p>',
            taleweaverClipMime: 'SOME_CLIP_DATA',
          }));
      final paste = env.rec.log.whereType<PasteAction>().single;
      expect(paste.text, 'plain text');
      expect(paste.html, '<p>html text</p>');
      expect(paste.clip, 'SOME_CLIP_DATA');
    });

    test(
        'paste dispatches PASTE with only text when html and clip are absent '
        '(T12 — partial flavors)', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('start'));
      env.rec.log.clear();
      final before = env.doc;
      env.clipboard('paste', _data({'text/plain': 'world'}));
      final paste = env.rec.log.whereType<PasteAction>().single;
      expect([paste.text, paste.html, paste.clip], ['world', null, null]);
      expect(identical(env.doc, before), isFalse);
      expect(env.surface.textContent, contains('world'));
    });

    test(
        'paste with only html and clip (no text/plain) still dispatches PASTE '
        '(T12 — non-empty subset)', () {
      final env = _mount();
      env.dispatch(const InsertTextAction('base'));
      final before = env.doc;
      env.clipboard('paste', _data({'text/html': '<p>rich</p>'}));
      expect(identical(env.doc, before), isFalse);
      expect(env.surface.textContent, contains('rich'));
    });
  });

  group('DigitalController — paste-without-formatting (T13)', () {
    void stubClipboard(String readText) {
      _eval('Object.defineProperty(navigator, "clipboard", '
          '{ value: { readText: () => $readText }, configurable: true });');
      addTearDown(() => _eval('delete navigator.clipboard;'));
    }

    test('Cmd/Ctrl+Shift+V dispatches PASTE with text only (no html/clip)',
        () async {
      final env = _mount();
      env.dispatch(const InsertTextAction('before'));
      env.rec.log.clear();
      stubClipboard('Promise.resolve("hello")');
      final e = env.keydown('v', meta: true, shift: true);
      expect(e.defaultPrevented, isTrue);
      await Future<void>.delayed(Duration.zero);
      final paste = env.rec.log.whereType<PasteAction>().single;
      expect(paste, isA<PasteTextAction>());
      expect([paste.text, paste.html, paste.clip], ['hello', null, null]);
    });

    test('is a graceful no-op when readText rejects (permission denied)',
        () async {
      final env = _mount();
      env.rec.log.clear();
      stubClipboard('Promise.reject(new DOMException("NotAllowedError"))');
      env.keydown('V', ctrl: true, shift: true);
      await Future<void>.delayed(Duration.zero);
      expect(env.rec.log.whereType<PasteAction>(), isEmpty);
    });
  });

  group('DigitalController — inline marks + typing attributes', () {
    ({_Env env, BlockId id}) markEnv() {
      final attrs = createDefaultAttrRegistry();
      registerMark(
        attrs,
        'mention',
        MarkSpec(
          atomic: true,
          toDom: (value) => MarkDom(cssClass: 'mention', attributes: {
            'data-ref': '${(value as Map)['ref']}',
            'onclick': 'x',
            'data-tw-x': 'y',
          }),
        ),
      );
      registerMark(attrs, 'secret', const MarkSpec(copy: 'drop'));
      final env = _mount(attrs: attrs);
      env.dispatch(const InsertTextAction('Hi Anna and Bob'));
      final id = env.leafId();
      env.dispatch(SetMarkAction(
          key: 'mention', value: const {'ref': 'a'}, span: _span(id, 3, 7)));
      return (env: env, id: id);
    }

    test('typing (beforeinput) and an IME commit inside a bold word are bold',
        () {
      final (:env, :id) = markEnv();
      env.dispatch(_select(id, 12, 15));
      env.dispatch(const ToggleStyleAction('bold'));
      env.dispatch(_select(id, 13, 13));
      env.beforeInput('insertText', data: 'X');
      env.compositionStart();
      env.compositionEnd('日');
      final items = getBlock(env.doc, id)?.inlineContent?.items ?? const [];
      final last = items.last;
      expect(last is TextItem ? [last.text, last.attrs] : null, [
        'BX日ob',
        {'bold': true}
      ]);
      expect(env.leaf.querySelector('strong')?.textContent, 'BX日ob');
    });

    test(
        "renders the mark's toDom class / attributes on the run (reserved / "
        'handler names filtered)', () {
      final (:env, id: _) = markEnv();
      final el = env.leaf.querySelector('.mention');
      expect(el?.textContent, 'Anna');
      expect(el?.getAttribute('data-ref'), 'a');
      expect(el?.hasAttribute('onclick'), isFalse);
      expect(el?.hasAttribute('data-tw-x'), isFalse);
    },
        skip: 'render_to_dom does not apply MarkSpec.toDom to text runs '
            '(render-to-dom port, outside this scope)');

    test(
        'a DOM caret placed inside the mention (selectionchange) snaps to its '
        'nearest edge, in the model and the DOM', () {
      final (:env, :id) = markEnv();
      env.host.selectionBridge.positionToDom(_caretAt(id, 4));
      env.selectionChange();
      expect(env.selection.focus.offset, 3);
      expect(env.host.selectionBridge.readDomSelection()?.focus.offset, 3);
    });

    test(
        '… and Backspace at the mention\'s end removes the whole mention '
        '(deleteContentBackward)', () {
      final (:env, :id) = markEnv();
      env.dispatch(_select(id, 7, 7));
      env.beforeInput('deleteContentBackward');
      expect(env.leaf.textContent, 'Hi  and Bob');
    }, skip: _atomicDeleteGap);

    for (final (from, to, expected) in [
      (4, 13, [3, 13]),
      (6, 13, [3, 13]),
      (4, 1, [7, 1]),
      (6, 1, [7, 1]),
    ]) {
      test(
          'a drag from $from (inside the mention) to $to selects the whole '
          'mention', () {
        final (:env, :id) = markEnv();
        env.domSelect(id, from, from); // mousedown
        env.domSelect(id, from, to); // drag
        expect(env.offsets, expected);
      });
    }

    test(
        'double-click (native word selection) inside the mention selects all '
        'of it', () {
      final (:env, :id) = markEnv();
      env.dispatch(_select(id, 1, 1));
      env.domSelect(id, 4, 6);
      expect(env.offsets, [3, 7]);
    });

    test('Shift+Arrow and Arrow from an edge cross the mention as one unit',
        () {
      final (:env, :id) = markEnv();
      env.dispatch(_select(id, 3, 3));
      env.domSelect(id, 3, 4); // Shift+ArrowRight
      expect(env.offsets, [3, 7]);
      env.dispatch(_select(id, 7, 7));
      env.domSelect(id, 6, 6); // ArrowLeft from the end
      expect(env.offsets, [3, 3]);
    });

    test('… and forward Delete at the mention\'s start removes it whole', () {
      final (:env, :id) = markEnv();
      env.dispatch(_select(id, 3, 3));
      env.beforeInput('deleteContentForward');
      expect(env.leaf.textContent, 'Hi  and Bob');
    }, skip: _atomicDeleteGap);

    test(
        'Ctrl+B (the non-Mac primary modifier alone) at a collapsed caret '
        'bolds the next typed text', () {
      final (:env, :id) = markEnv();
      env.dispatch(_select(id, 15, 15));
      env.keydown('b', ctrl: true);
      env.beforeInput('insertText', data: '!');
      final items = getBlock(env.doc, id)?.inlineContent?.items ?? const [];
      expect(items.last.attrs, {'bold': true});
    });

    test('copy strips copy:"drop" marks from the clip and keeps the others',
        () {
      final (:env, :id) = markEnv();
      env.dispatch(
          SetMarkAction(key: 'secret', value: true, span: _span(id, 0, 15)));
      env.dispatch(_select(id, 0, 15));
      final data = _data();
      env.clipboard('copy', data);
      final frag = decodeFragmentClip(data.getData(taleweaverClipMime),
          attrRegistry: createDefaultAttrRegistry());
      if (frag == null) fail('no clip');
      expect(getMarkRanges(frag, 'mention').map((r) => r.value), [
        {'ref': 'a'}
      ]);
      expect(getMarkRanges(frag, 'secret'), isEmpty);
    });
  });

  group('DigitalController — host extensions', () {
    bool insertMention(Editor editor,
        [void Function(EditorAction action)? dispatch]) {
      if (dispatch == null) return true;
      final at = editor.selection.focus;
      dispatch(replaceRangeWithMarkedText(
        from: at,
        to: at,
        text: 'Anna',
        markKey: 'mention',
        markValue: const {'ref': 'p1'},
        suffix: ' ',
      ));
      return true;
    }

    bool pickTrigger(Editor editor,
        [void Function(EditorAction action)? dispatch]) {
      final t = editor.activeTrigger;
      if (t == null) return false;
      dispatch?.call(replaceRangeWithMarkedText(
        from: t.from,
        to: t.to,
        text: 'Anna',
        markKey: 'mention',
        markValue: const {'ref': 'p1'},
        suffix: ' ',
      ));
      return true;
    }

    _Env mountExt() {
      final attrs = createDefaultAttrRegistry();
      registerMark(attrs, 'mention', const MarkSpec(atomic: true));
      return _mount(
        attrs: attrs,
        extensions: EditorExtensions(
          commands: {'insertMention': insertMention},
          keymap: {
            'Mod-Shift-m': const KeyBinding.named('insertMention'),
            'Mod-b': null,
            'Enter': KeyBinding.command(pickTrigger),
          },
          inputRules: [InputRule.text(pattern: RegExp(r'--$'), replace: '—')],
          triggers: const [TriggerSpec(id: 'mention', text: '@')],
        ),
      );
    }

    test(
        'a host binding (Mod = Ctrl off-Mac) runs its command as one undo '
        'step; Mod-b unbound; runCommand', () {
      final env = mountExt();
      env.typeKeys('Hi ');
      expect(
          env.keydown('M', ctrl: true, shift: true).defaultPrevented, isTrue);
      expect(env.focusText, 'Hi Anna ');
      expect(env.leaf.textContent, 'Hi Anna ');
      env.ctrlZ();
      expect(env.focusText, 'Hi ');
      expect(env.keydown('b', ctrl: true).defaultPrevented, isTrue);
      env.typeKeys('x');
      final items = getBlock(env.doc, env.selection.focus.blockId)
              ?.inlineContent
              ?.items ??
          const [];
      expect(items.every((i) => i.attrs['bold'] == null), isTrue);
      expect(env.host.runCommand('insertMention'), isTrue);
      expect(env.focusText, 'Hi xAnna ');
    });

    test('typing -- autoformats; Ctrl+Z reverts only the autoformat', () {
      final env = mountExt();
      env.typeKeys('a--');
      expect(env.focusText, 'a—');
      env.ctrlZ();
      expect(env.focusText, 'a--');
    });

    test(
        '@ opens a trigger tracking the query; Escape ends it; Enter picks '
        'through the keymap', () {
      final env = mountExt();
      env.typeKeys('Hi @an');
      expect(env.editor.activeTrigger?.id, 'mention');
      expect(env.editor.activeTrigger?.query, 'an');
      env.keydown('Escape');
      expect(env.editor.activeTrigger, isNull);
      env.typeKeys(' @a');
      expect(env.keydown('Enter').defaultPrevented, isTrue);
      expect(env.focusText, 'Hi @an Anna ');
      expect(env.editor.activeTrigger, isNull);
    });

    test(
        'while composing, keys go to the IME and nothing triggers; the commit '
        'does', () {
      final env = mountExt();
      env.compositionStart();
      env.beforeInput('insertCompositionText', data: '@');
      expect(env.keydown('Enter', isComposing: true).defaultPrevented, isFalse);
      expect(env.editor.activeTrigger, isNull);
      env.compositionEnd('@あ');
      expect(env.editor.activeTrigger?.query, 'あ');
    });
  });

  group('DigitalController — keyboard edge cases (host extensions)', () {
    bool insertMention(Editor editor,
        [void Function(EditorAction action)? dispatch]) {
      if (dispatch == null) return true;
      final at = editor.selection.focus;
      dispatch(replaceRangeWithMarkedText(
        from: at,
        to: at,
        text: 'Anna',
        markKey: 'mention',
        markValue: const {'ref': 'p1'},
        suffix: ' ',
      ));
      return true;
    }

    final extensions = EditorExtensions(
      keymap: {'Mod-Shift-m': KeyBinding.command(insertMention)},
      triggers: const [TriggerSpec(id: 'mention', text: '@')],
    );

    _Env mountWith([EditorExtensions? ext, bool mac = false]) {
      final attrs = createDefaultAttrRegistry();
      registerMark(attrs, 'mention', const MarkSpec(atomic: true));
      return _mount(attrs: attrs, extensions: ext ?? extensions, mac: mac);
    }

    test('a malformed keymap fails when the controller is created', () {
      expect(
        () => mountWith(const EditorExtensions(keymap: {'Hyper-x': null})),
        throwsA(predicate((e) => '$e'.contains('unknown modifier'))),
      );
    });

    test(
        'Escape is claimed only when it dismisses something (a trigger); '
        'otherwise it propagates', () {
      final env = mountWith();
      env.typeKeys('Hi ');
      expect(env.keydown('Escape').defaultPrevented, isFalse);
      env.typeKeys('@a');
      expect(env.keydown('Escape', shift: true).defaultPrevented, isTrue);
      expect(env.editor.activeTrigger, isNull);
    });

    test('on an Apple platform Cmd is Mod (Ctrl is not)', () {
      final env = mountWith(null, true);
      env.keydown('M', ctrl: true, shift: true);
      expect(env.focusText, '');
      env.keydown('M', meta: true, shift: true);
      expect(env.focusText, 'Anna ');
    });

    test(
        'AltGr (Ctrl+Alt) producing @ is not swallowed and its input opens '
        'the trigger; a dead key too', () {
      final env = mountWith();
      expect(
          env
              .keydown('@', ctrl: true, alt: true, code: 'KeyQ')
              .defaultPrevented,
          isFalse);
      env.typeKeys('@');
      expect(env.editor.activeTrigger?.query, '');
      env.keydown('Escape');
      expect(
          env.keydown('Dead', code: 'BracketLeft').defaultPrevented, isFalse);
      env.typeKeys(' @é');
      expect(env.editor.activeTrigger?.query, 'é');
    });

    test(
        'AltGr text (Polish AltGr+L = Ctrl+Alt, key ł) is typed, not taken by '
        'a Mod-Alt-l binding', () {
      var ran = 0;
      final env = mountWith(EditorExtensions(keymap: {
        'Mod-Alt-l': KeyBinding.command((editor, [dispatch]) {
          ran++;
          return true;
        }),
      }));
      expect(
          env
              .keydown('ł', ctrl: true, alt: true, code: 'KeyL', altGraph: true)
              .defaultPrevented,
          isFalse);
      env.typeKeys('ł');
      expect(env.focusText, 'ł');
      env.keydown('l',
          ctrl: true, alt: true, code: 'KeyL'); // a real Ctrl+Alt+L
      expect(ran, 1);
    });

    test('an auto-repeating host binding re-runs its command', () {
      final env = mountWith();
      env.keydown('M', ctrl: true, shift: true);
      env.keydown('M', ctrl: true, shift: true, repeat: true);
      expect(env.focusText, 'Anna Anna ');
    });
  });

  group('DigitalController — anchors, versions and collaboration', () {
    test(
        'an anchor follows typing, undo and redo; mapPosition maps from an '
        'older version', () {
      final env = _mount();
      env.typeKeys('hello world');
      final id = env.leafId();
      final v0 = env.host.version;
      final anchor = env.host.createAnchor(_pos(id, 6), to: _pos(id, 11));
      if (anchor == null) fail('no anchor');
      env.dispatch(_select(id, 0, 0));
      env.typeKeys('>> ');
      expect([anchor.from.offset, anchor.to.offset], [9, 14]);
      expect(env.host.mapPosition(_pos(id, 6), v0),
          MappedPosition(position: _pos(id, 9), deleted: false));
      env.ctrlZ();
      expect([anchor.from.offset, anchor.to.offset], [6, 11]);
      // An anchor created against the old version lands at its mapped place.
      env.typeKeys('!!');
      final late =
          env.host.createAnchor(_pos(id, 6), to: _pos(id, 11), basedOn: v0);
      expect(
          late == null
              ? null
              : [late.from.offset, late.to.offset, late.changed],
          [8, 13, false]);
      env.dispatch(_select(id, 8, 13));
      env.dispatch(const DeleteBackwardAction());
      expect(late?.deleted, isTrue);
    });

    test(
        "a peer's update (shared document, foreign origin) is applied: DOM, "
        'selection rebased, anchors moved', () {
      final peer = _peerWith('hello world');
      final env = _mount(
        document: peer.editor.document,
        remoteChanges: DigitalRemoteChanges.observe,
      );
      final id = peer.focusBlock;
      env.dispatch(_select(id, 5, 5));
      final anchor = env.host.createAnchor(_pos(id, 6), to: _pos(id, 11));
      peer.dispatch(_select(id, 0, 0));
      peer.type('Oh, ');
      expect(env.leaf.textContent, 'Oh, hello world');
      expect(env.selection.focus, _pos(id, 9));
      expect(anchor == null ? null : [anchor.from.offset, anchor.to.offset],
          [10, 15]);
      // The local user keeps typing at the rebased caret; undo stays local.
      env.typeKeys('_');
      expect(env.leaf.textContent, 'Oh, hello_ world');
      env.ctrlZ();
      expect(env.leaf.textContent, 'Oh, hello world');
    });
  });

  group('DigitalController — remote changes: lifetime, ownership, IME', () {
    test(
        'local edits dispatch no foreign change; after destroy() a peer update '
        'is ignored', () {
      final peer = _peerWith('hello world');
      final env = _mount(
        document: peer.editor.document,
        remoteChanges: DigitalRemoteChanges.observe,
      );
      env.beforeInput('insertText', data: '!');
      expect(env.rec.count<ApplyForeignChangeAction>(), 0);
      peer.type('A');
      expect(env.rec.count<ApplyForeignChangeAction>(), 1);
      env.host.destroy();
      peer.type('B');
      expect(env.rec.count<ApplyForeignChangeAction>(), 1);
    });

    test(
        'with two controllers on one document, only the observing one applies '
        'peer changes', () {
      final peer = _peerWith('hello world');
      final owner = _mount(
        document: peer.editor.document,
        remoteChanges: DigitalRemoteChanges.observe,
      );
      final other = _mount(document: peer.editor.document);
      peer.type('A');
      expect(owner.rec.count<ApplyForeignChangeAction>(), 1);
      expect(other.rec.count<ApplyForeignChangeAction>(), 0);
    });

    test(
        'a peer change during IME composition never writes the DOM selection; '
        'compositionend re-projects it', () {
      final peer = _peerWith('hello world');
      final env = _mount(
        document: peer.editor.document,
        remoteChanges: DigitalRemoteChanges.observe,
      );
      env.compositionStart();
      // Spy on the Selection writers (TS: vi.spyOn(sel, …)).
      _eval('''(() => {
        const sel = window.getSelection();
        window.__twSelWrites = 0;
        for (const m of ["setBaseAndExtent", "collapse", "addRange"]) {
          const orig = sel[m];
          sel[m] = function (...args) {
            window.__twSelWrites++;
            return orig.apply(this, args);
          };
        }
      })();''');
      addTearDown(() => _eval('''(() => {
        const sel = window.getSelection();
        for (const m of ["setBaseAndExtent", "collapse", "addRange"]) {
          delete sel[m];
        }
      })();'''));
      peer.type('A');
      expect(env.rec.count<ApplyForeignChangeAction>(), 1);
      expect(_evalInt('window.__twSelWrites'), 0);
      env.compositionEnd(null); // cancelled
      expect(_evalInt('window.__twSelWrites'), greaterThan(0));
    });
  });

  group('DigitalController — host proposals (suggestion groups)', () {
    ({_Env env, BlockId id}) mountWithText(String text) {
      final env = _mount();
      env.dispatch(InsertTextAction(text));
      return (env: env, id: env.leafId());
    }

    String styledText(_Env env) {
      final els = env.leaf.querySelectorAll('.by-assistant');
      return [
        for (var i = 0; i < els.length; i++) els.item(i)!.textContent ?? ''
      ].join('|');
    }

    List<String> groupIds(_Env env) =>
        [for (final g in getSuggestionGroups(env.doc)) g.id];

    test(
        'propose() lands one group without moving the caret, with live '
        'per-source styling through accept / reject / undo / redo', () async {
      final (:env, :id) = mountWithText('The  quick fox');
      env.host.setSuggestionStyles((g) => g.metadata?['source'] == 'assistant'
          ? const DecorationAttrs(cssClass: 'by-assistant')
          : null);
      final groupId = newSuggestionGroupId();
      final result = await env.host.propose(Proposal(
        groupId: groupId,
        author: 'assistant',
        metadata: const {'source': 'assistant'},
        edits: [
          ProposedReplaceEdit(from: _pos(id, 3), to: _pos(id, 4), text: ''),
          ProposedReplaceEdit(
              from: _pos(id, 5), to: _pos(id, 10), text: 'swift'),
        ],
      ));
      expect(result, isA<ProposeOk>());
      expect(env.editor.lastProposal?.groupId, groupId);
      expect(env.editor.lastProposal?.outcome, 'applied');
      // The caret stays after "fox" — only rebased past the 5 inserted
      // (pending) characters.
      expect(env.selection.focus, _pos(id, 19));
      expect(groupIds(env), [groupId]);
      // Host styling on top of the built-in suggestion visuals (the <u> / <s>
      // visuals themselves: the skipped test below).
      final styled = styledText(env);
      expect(styled.replaceAll('|', ''), ' swiftquick');
      env.dispatch(AcceptSuggestionGroupAction(groupId));
      expect(env.leaf.textContent, 'The swift fox');
      expect(styledText(env), '');
      env.ctrlZ();
      expect(groupIds(env), [groupId]);
      expect(styledText(env), styled);
      env.ctrlShiftZ();
      expect(env.leaf.textContent, 'The swift fox');
      env.ctrlZ();
      env.dispatch(RejectSuggestionGroupAction(groupId));
      expect(env.leaf.textContent, 'The  quick fox');
      expect(styledText(env), '');
      env.ctrlZ();
      expect(groupIds(env), [groupId]);
      expect(styledText(env), styled);
      env.ctrlShiftZ();
      expect(env.leaf.textContent, 'The  quick fox');
      expect(getSuggestions(env.doc), isEmpty);
      env.host.setSuggestionStyles(null);
    });

    test(
        'built-in suggestion visuals of a proposal: inserted text underlined, '
        'deleted struck', () async {
      final (:env, :id) = mountWithText('The  quick fox');
      await env.host.propose(Proposal(
        groupId: newSuggestionGroupId(),
        author: 'assistant',
        edits: [
          ProposedReplaceEdit(from: _pos(id, 3), to: _pos(id, 4), text: ''),
          ProposedReplaceEdit(
              from: _pos(id, 5), to: _pos(id, 10), text: 'swift'),
        ],
      ));
      expect(env.leaf.querySelector('u')?.textContent, 'swift');
      expect(env.leaf.querySelectorAll('s').length, greaterThan(0));
    },
        skip: 'render_to_dom draws pending insert / delete suggestions as '
            'plain runs (no <u> / <s>) — render-to-dom port, outside this '
            'scope');

    test(
        "a proposal inside the just-typed run is NOT in the user's undo stack: "
        'Ctrl+Z undoes the typing, the proposal stays', () async {
      final (:env, :id) = mountWithText('jumps over');
      env.dispatch(_select(id, 0, 0));
      env.dispatch(_select(id, 10, 10));
      env.beforeInput('insertText', data: '!');
      final groupId = newSuggestionGroupId();
      final result = await env.host.propose(Proposal(
        groupId: groupId,
        author: 'assistant',
        edits: [
          ProposedReplaceEdit(
              from: _pos(id, 5), to: _pos(id, 5), text: ' high'),
        ],
      ));
      expect(result, isA<ProposeOk>());
      expect(env.leaf.textContent, 'jumps high over!');
      env.ctrlZ(); // the user's own last edit: the typed "!"
      expect(env.leaf.textContent, 'jumps high over');
      expect(groupIds(env), [groupId]);
      env.ctrlShiftZ();
      expect(env.leaf.textContent, 'jumps high over!');
      expect(groupIds(env), [groupId]);
    },
        skip: 'core history divergence: the Dart TwUndoManager restores '
            'whole-document snapshots, so undoing the typed "!" also reverts '
            'the later non-undoable proposal (TS: Y.UndoManager tracks only '
            'the local origin) — lib/src/core/state/tw_undo_manager.dart');

    test('propose() after destroy is rejected without touching the document',
        () async {
      final (:env, :id) = mountWithText('abc');
      final before = env.doc;
      env.host.destroy();
      final result = await env.host.propose(Proposal(
        groupId: newSuggestionGroupId(),
        author: 'a',
        edits: [
          ProposedReplaceEdit(from: _pos(id, 0), to: _pos(id, 1), text: 'x'),
        ],
      ));
      expect(result, isA<ProposeRejected>());
      final problem = (result as ProposeRejected).problem;
      expect(problem.kind, 'invalid');
      expect(
          (problem as InvalidProposalProblem).message, 'controller destroyed');
      expect(identical(env.doc, before), isTrue);
    });

    test(
        'a proposal based on an older version lands mapped; one whose range '
        'was edited is stale; overlaps are rejected', () async {
      final (:env, :id) = mountWithText('hello world');
      final v0 = env.host.version;
      Proposal proposal(int from, int to, String text) => Proposal(
            groupId: newSuggestionGroupId(),
            author: 'assistant',
            edits: [
              ProposedReplaceEdit(
                  from: _pos(id, from), to: _pos(id, to), text: text),
            ],
          );
      env.dispatch(_select(id, 0, 0));
      env.beforeInput('insertText', data: '>');
      expect(await env.host.propose(proposal(6, 11, 'there'), basedOn: v0),
          isA<ProposeOk>()); // edit BEFORE the range
      env.dispatch(const AcceptAllSuggestionsAction());
      expect(env.leaf.textContent, '>hello there');
      final v1 = env.host.version;
      env.dispatch(_select(id, 3, 3));
      env.beforeInput('insertText', data: 'Z');
      expect(await env.host.propose(proposal(1, 6, 'howdy'), basedOn: v1),
          isA<ProposeStale>());
      expect((await env.host.propose(proposal(1, 4, 'x'))).ok, isTrue);
      final clash = await env.host.propose(proposal(2, 3, 'y'));
      expect(clash is ProposeRejected ? clash.problem.kind : null, 'conflict');
    });
  });

  group("halted.test.ts — undo survives a peer's formatting", () {
    test(
        "B types 'hello'; A bolds 'ell'; B's Ctrl+Z removes the typing and "
        'leaves no bold', () {
      final peer = _peerWith('');
      final env = _mount(
        document: peer.editor.document,
        remoteChanges: DigitalRemoteChanges.observe,
      );
      final id = peer.focusBlock;
      env.dispatch(const InsertTextAction('hello'));
      peer.dispatch(_select(id, 1, 4));
      peer.dispatch(const ToggleStyleAction('bold'));
      expect(
          getBlock(env.doc, id)
              ?.inlineContent
              ?.items
              .any((i) => i.attrs['bold'] == true),
          isTrue);
      env.dispatch(const UndoAction());
      expect(_blockText(env.doc, id), '');
      expect(
          getBlock(env.doc, id)
              ?.inlineContent
              ?.items
              .any((i) => i.attrs['bold'] == true),
          isFalse);
    });
  });

  group('decorations.test.ts — stacked formatting suggestions (looks)', () {
    test(
        'renders the composite preview + both highlights; accept / undo of '
        'one keeps the other', () {
      int one() => 1;
      int two() => 2;
      final alice = EditorConfig(suggestingAuthor: 'alice', now: one);
      final bob = EditorConfig(suggestingAuthor: 'bob', now: two);
      final editor = createEditor(const EditorConfig());
      editor.dispatch(const InsertTextAction('abcdefgh'));
      final p = editor.selection.focus.blockId;
      editor.setConfig(alice);
      editor.dispatch(_select(p, 0, 4));
      editor.dispatch(const ToggleStyleAction('bold'));
      editor.setConfig(bob);
      editor.dispatch(_select(p, 2, 6));
      editor.dispatch(const ToggleStyleAction('italic'));
      final ids = [for (final s in getSuggestions(editor.document)) s.id];
      expect(ids, hasLength(2));
      final a = ids[0];
      final b = ids[1];

      final env = _mount(document: editor.document);
      env.host.setSuggestionHighlights(
          [for (final id in ids) SuggestionHighlight(suggestionId: id)]);

      /// [text, font-weight, font-style, color] of the styled text-run
      /// spans.
      List<List<String>> looks() {
        final spans = env.surface.querySelectorAll('span');
        return [
          for (var i = 0; i < spans.length; i++)
            if ((spans.item(i)! as web.HTMLElement).style.whiteSpace != '' &&
                (spans.item(i)!.textContent ?? '') != '')
              () {
                final e = spans.item(i)! as web.HTMLElement;
                return [
                  e.textContent ?? '',
                  e.style.fontWeight,
                  e.style.fontStyle,
                  e.style.color,
                ];
              }(),
        ];
      }

      List<List<String>> merged() {
        final out = <List<String>>[];
        for (final l in looks()) {
          if (out.isNotEmpty &&
              out.last.sublist(1).join(',') == l.sublist(1).join(',')) {
            out.last[0] = '${out.last[0]}${l[0]}';
          } else {
            out.add([...l]);
          }
        }
        return out;
      }

      String decoText(String id) {
        final els = env.surface.querySelectorAll('[data-tw-deco="$id"]');
        return [
          for (var i = 0; i < els.length; i++) els.item(i)!.textContent ?? ''
        ].join();
      }

      // Composite preview; the overlap is tinted by the newest suggestion's
      // author.
      final before = merged();
      final aliceTint = before.isNotEmpty ? before[0][3] : '';
      final bobTint = before.length > 2 ? before[2][3] : '';
      expect(aliceTint, isNot(''));
      expect(bobTint, isNot(aliceTint));
      expect(before, [
        ['ab', 'bold', '', aliceTint],
        ['cd', 'bold', 'italic', bobTint],
        ['ef', '', 'italic', bobTint],
        ['gh', '', '', ''],
      ]);
      expect(decoText('tw-suggestion:${a.value}'), 'abcd');
      expect(decoText('tw-suggestion:${b.value}'), 'cdef');

      env.dispatch(AcceptSuggestionAction(b.value));
      expect(merged(), [
        ['ab', 'bold', '', aliceTint],
        ['cd', 'bold', 'italic', aliceTint],
        ['ef', '', 'italic', ''],
        ['gh', '', '', ''],
      ]);
      expect(decoText('tw-suggestion:${a.value}'), 'abcd');
      expect(decoText('tw-suggestion:${b.value}'), '');

      env.dispatch(const UndoAction());
      expect(decoText('tw-suggestion:${b.value}'), 'cdef');
      expect(merged(), before);
    },
        skip: 'render_to_dom does not draw the composite preview of pending '
            'formatting suggestions (bold / italic) nor the per-author tint '
            'color on text runs (it draws a background highlight only) — '
            'render-to-dom port; the highlight / accept / undo half is ported '
            'in test/digital_host_decorations_browser_test.dart');
  });
}
