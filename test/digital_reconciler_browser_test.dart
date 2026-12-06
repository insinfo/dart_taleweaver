@TestOn('browser')
library;

// Port of `packages/digital/src/editor-digital/digital-reconciler.test.ts`.
//
// TS `createDigitalReconciler(components, attrs, document)` is
// `DigitalDomReconciler(host:, document:, components:, attrs:)` in Dart
// (lib/src/core/digital/dom_browser_reconciler.dart); `mount(container,
// snapshot)` / `reconcile(prev, next, isComposing)` are `mount(state)` /
// `reconcile(state, composing: node)`. The selection projection the TS
// reconciler does at the end of each cycle is the `DigitalEditorHost`'s job
// in Dart (it owns the one `BrowserSelectionBridge`), so the selection-only
// case runs through the host.
//
// Deliberate design difference, adapted in the assertions: the TS reconciler
// REPLACES a dirty leaf block's element with a fresh render, while the Dart
// reconciler PATCHES it in place (same element, only the changed nodes are
// rewritten — which also keeps the browser selection anchored). Both keep
// every untouched block's element by reference and leave its subtree
// unmutated; the Dart ports assert exactly that with a MutationObserver:
// every DOM mutation of the cycle lies inside the dirty block(s).

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_definition.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/components/paragraph.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host.dart';
import 'package:taleweaver/src/core/digital/dom_browser_reconciler.dart';
import 'package:taleweaver/src/core/digital/editor_controller.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/render/block_view.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/ops/set_block_attrs.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/style.dart';

class _Env {
  final DigitalEditorController controller;
  final ComponentRegistry components;
  final AttrRegistry attrs;
  _Env(this.controller, this.components, this.attrs);

  EditorState get st => controller.editor;
  void dispatch(EditorAction action) => controller.dispatch(action);
}

_Env _makeEditor({ComponentRegistry? components}) {
  final registry = components ?? createDefaultComponentRegistry();
  final attrs = createDefaultAttrRegistry();
  final controller = DigitalEditorController(
    config: EditorConfig(componentRegistry: registry, attrRegistry: attrs),
  );
  return _Env(controller, registry, attrs);
}

void _type(_Env env, String text) {
  for (final ch in text.split('')) {
    env.dispatch(InsertTextAction(ch));
  }
}

final List<web.Node> _mounted = [];

web.HTMLElement _container() {
  final container = web.document.createElement('div') as web.HTMLElement;
  web.document.body!.appendChild(container);
  _mounted.add(container);
  return container;
}

DigitalDomReconciler _reconciler(_Env env, web.HTMLElement container) {
  final r = DigitalDomReconciler(
    host: container,
    document: web.document,
    components: env.components,
    attrs: env.attrs,
  );
  addTearDown(r.destroy);
  return r;
}

/// The stamped DOM nests the document ROOT (itself a `data-block-id` block)
/// around the paragraph blocks, so a bare `[data-block-id]` query would also
/// count the root. The assertions below are about the BODY's paragraph
/// blocks: the block elements INSIDE the root that hold inline content (the
/// Dart renderer also stamps the section container).
List<web.HTMLElement> _paraBlocks(web.HTMLElement container, State doc) {
  final root = container.firstElementChild;
  if (root == null) return const [];
  final out = <web.HTMLElement>[];
  final nodes = root.querySelectorAll('[data-block-id]');
  for (var i = 0; i < nodes.length; i++) {
    final el = nodes.item(i)! as web.HTMLElement;
    final id = el.getAttribute('data-block-id')!;
    if (getBlock(doc, BlockId(id))?.inlineContent != null) out.add(el);
  }
  return out;
}

/// Records every DOM mutation below [target] from now on (read
/// synchronously with [_Mutations.take]).
class _Mutations {
  final web.MutationObserver _observer;
  _Mutations(web.Node target)
      : _observer = web.MutationObserver(
            ((JSArray<web.MutationRecord> _, web.MutationObserver __) {})
                .toJS) {
    _observer.observe(
        target,
        web.MutationObserverInit(
          subtree: true,
          childList: true,
          attributes: true,
          characterData: true,
        ));
    addTearDown(() => _observer.disconnect());
  }

  List<web.MutationRecord> take() => _observer.takeRecords().toDart;
}

bool _inside(web.Node node, List<web.Node> within) =>
    within.any((w) => w.isSameNode(node) || w.contains(node));

void main() {
  tearDown(() {
    for (final node in _mounted) {
      node.parentNode?.removeChild(node);
    }
    _mounted.clear();
    web.window.getSelection()?.removeAllRanges();
  });

  group('DigitalReconciler.mount (2c)', () {
    test(
        'full-renders the document and indexes block elements by data-block-id',
        () {
      final env = _makeEditor();
      _type(env, 'hi');
      final container = _container();
      final r = _reconciler(env, container);
      r.mount(env.st.state);
      final stamped = container.querySelectorAll('[data-block-id]');
      expect(stamped.length, greaterThanOrEqualTo(1));
      expect(container.textContent, contains('hi'));
    });
  });

  group('DigitalReconciler.reconcile — incremental keying (2c)', () {
    test(
        "replaces the dirty block's element and leaves untouched blocks' "
        'elements by reference', () {
      final env = _makeEditor();
      // Two paragraphs: "aa" <Enter> "bb".
      _type(env, 'aa');
      env.dispatch(const SplitNodeAction());
      _type(env, 'bb');
      final container = _container();
      final r = _reconciler(env, container);
      r.mount(env.st.state);

      final blocksBefore = _paraBlocks(container, env.st.state);
      expect(blocksBefore.length, 2);
      final firstElBefore = blocksBefore[0];
      final secondElBefore = blocksBefore[1];
      final firstTextBefore = firstElBefore.firstChild;

      // Edit ONLY the second paragraph (append "c").
      env.dispatch(const InsertTextAction('c'));
      expect(env.st.lastDirtyIds, isNotNull);
      final mutations = _Mutations(container);
      r.reconcile(env.st.state);

      final blocksAfter = _paraBlocks(container, env.st.state);
      // First paragraph element is the SAME reference (untouched), down to
      // its children.
      expect(blocksAfter[0].isSameNode(firstElBefore), isTrue);
      expect(blocksAfter[0].firstChild!.isSameNode(firstTextBefore), isTrue);
      // Second paragraph shows "bbc" (Dart: patched in place, see header).
      expect(blocksAfter[1].textContent, contains('bbc'));
      // Every mutation of the cycle is inside the dirty block.
      final records = mutations.take();
      expect(records, isNotEmpty);
      for (final m in records) {
        expect(_inside(m.target, [secondElBefore]), isTrue,
            reason: 'mutation outside the dirty block: ${m.type}');
        expect(_inside(m.target, [firstElBefore]), isFalse);
      }
    });

    test(
        'replaces BOTH sibling blocks when both are independently dirty '
        '(no ancestor over-skip)', () {
      // A cross-paragraph format toggle dirties both siblings, leaving the
      // root untouched: BOTH must be brought up to date (neither skipped).
      final env = _makeEditor();
      _type(env, 'aa');
      env.dispatch(const SplitNodeAction());
      _type(env, 'bb');
      final container = _container();
      final r = _reconciler(env, container);
      r.mount(env.st.state);

      final blocksBefore = _paraBlocks(container, env.st.state);
      expect(blocksBefore.length, 2);
      final id1 = BlockId(blocksBefore[0].getAttribute('data-block-id')!);
      final id2 = BlockId(blocksBefore[1].getAttribute('data-block-id')!);
      final rootId = container.firstElementChild?.getAttribute('data-block-id');

      // Select across BOTH paragraphs and toggle bold — dirties both blocks,
      // not the root.
      env.dispatch(SetSelectionAction(
          createSpan(createPosition(id1, 0), createPosition(id2, 1))));
      env.dispatch(const ToggleStyleAction('bold'));
      final dirty = env.st.lastDirtyIds;
      expect(dirty, isNotNull);
      expect(dirty!.contains(id1), isTrue);
      expect(dirty.contains(id2), isTrue);
      if (rootId != null) expect(dirty.contains(BlockId(rootId)), isFalse);

      final mutations = _Mutations(container);
      r.reconcile(env.st.state);

      final blocksAfter = _paraBlocks(container, env.st.state);
      expect(blocksAfter.length, 2);
      // BOTH siblings were rewritten (neither was skipped) …
      final records = mutations.take();
      expect(records.any((m) => _inside(m.target, [blocksAfter[0]])), isTrue);
      expect(records.any((m) => _inside(m.target, [blocksAfter[1]])), isTrue);
      // … and both now show the bold run.
      expect(blocksAfter[0].textContent, contains('aa'));
      expect(blocksAfter[1].textContent, contains('bb'));
      expect(blocksAfter[0].querySelector('strong')?.textContent, 'aa');
      expect(blocksAfter[1].querySelector('strong')?.textContent, 'b');
    });

    test('skips the actively-composed block while isComposing (IME guard)', () {
      final env = _makeEditor();
      _type(env, 'aa');
      final container = _container();
      final r = _reconciler(env, container);
      r.mount(env.st.state);
      // Target the PARAGRAPH block (the leaf that an INSERT_TEXT actually
      // dirties), not the root.
      final blockEl = _paraBlocks(container, env.st.state)[0];
      // Put the browser focus inside that block, then reconcile composing.
      final textNode = blockEl.firstChild ?? blockEl;
      web.window.getSelection()!.setBaseAndExtent(textNode, 0, textNode, 0);
      env.dispatch(const InsertTextAction('x'));
      // The composed paragraph IS in the dirty set; without the guard it
      // would be rewritten.
      final blockId = BlockId(blockEl.getAttribute('data-block-id')!);
      expect(env.st.lastDirtyIds?.contains(blockId), isTrue);
      r.reconcile(env.st.state,
          composing: web.window.getSelection()!.focusNode);
      // The composed block's element is NOT touched despite being dirty.
      expect(
          _paraBlocks(container, env.st.state)[0].isSameNode(blockEl), isTrue);
      expect(blockEl.textContent, 'aa');
      expect(r.hasPending, isTrue);
      // Sanity: WITHOUT the IME guard the same dirty block IS updated.
      r.reconcile(env.st.state);
      expect(_paraBlocks(container, env.st.state)[0].textContent, 'aax');
      expect(r.hasPending, isFalse);
    });
  });

  group('DigitalReconciler.reconcile — structural deltas (F3)', () {
    test(
        "an INSERT (Enter splitting a paragraph) adds the new block's DOM via "
        'the parent-replace', () {
      final env = _makeEditor();
      _type(env, 'aabb');
      final container = _container();
      final r = _reconciler(env, container);
      r.mount(env.st.state);
      expect(_paraBlocks(container, env.st.state).length, 1);

      // Split (Enter). This inserts a new block; its PARENT is dirty.
      env.dispatch(const SplitNodeAction());
      r.reconcile(env.st.state);
      expect(_paraBlocks(container, env.st.state).length, 2);
    });

    test('an UNDO that REMOVES a block drops its DOM via the parent-replace',
        () {
      final env = _makeEditor();
      _type(env, 'aa');
      env.dispatch(const SplitNodeAction()); // now 2 blocks
      _type(env, 'bb');
      final container = _container();
      final r = _reconciler(env, container);
      r.mount(env.st.state);
      expect(_paraBlocks(container, env.st.state).length, 2);

      // Undo the "bb" typing then undo the split → back to 1 block.
      env.dispatch(const UndoAction()); // undo bb
      r.reconcile(env.st.state);
      final afterFirstUndo = _paraBlocks(container, env.st.state).length;
      env.dispatch(const UndoAction()); // undo split → merge
      r.reconcile(env.st.state);
      expect(_paraBlocks(container, env.st.state).length,
          lessThanOrEqualTo(afterFirstUndo));
      expect(_paraBlocks(container, env.st.state).length, 1);
    });
  });

  group(
      'DigitalReconciler.reconcile — selection-only no-op (full-rebuild path)',
      () {
    test(
        'a SET_SELECTION (null dirty, same state) repositions DOM selection '
        'WITHOUT rebuilding the DOM', () {
      final container = _container();
      final host = DigitalEditorHost.mount(container);
      addTearDown(host.destroy);
      for (final ch in 'hi'.split('')) {
        host.dispatch(InsertTextAction(ch));
      }
      final rootBefore = host.renderRoot;
      final childCountBefore = host.surface.childNodes.length;
      final blockEl = _paraBlocks(host.surface, host.editorState.state)[0];
      final blockId = BlockId(blockEl.getAttribute('data-block-id')!);
      final docBefore = host.editorState.state;

      // Clear the live selection so we can prove the projection
      // re-establishes it.
      web.window.getSelection()!.removeAllRanges();
      final mutations = _Mutations(container);
      // Move the caret only: SET_SELECTION leaves the document unchanged.
      final caret = createPosition(blockId, 1);
      host.dispatch(SetSelectionAction(createSpan(caret, caret)));
      expect(identical(host.editorState.state, docBefore), isTrue);

      // No DOM rebuild: the root element and child set are the SAME, and
      // nothing below the surface was mutated.
      expect(host.renderRoot!.isSameNode(rootBefore), isTrue);
      expect(host.surface.childNodes.length, childCountBefore);
      expect(mutations.take(), isEmpty);
      // The projection ran: a selection range was re-established inside the
      // surface, at the caret.
      final sel = web.window.getSelection()!;
      expect(sel.rangeCount, greaterThan(0));
      expect(container.contains(sel.focusNode), isTrue);
      expect(host.selectionBridge.readDomSelection()?.focus, caret);
    });

    test('reconciling the same state performs no DOM mutation', () {
      final env = _makeEditor();
      _type(env, 'hi');
      final container = _container();
      final r = _reconciler(env, container);
      r.mount(env.st.state);
      final rootBefore = r.root;
      final mutations = _Mutations(container);
      r.reconcile(env.st.state);
      expect(r.root!.isSameNode(rootBefore), isTrue);
      expect(mutations.take(), isEmpty);
    });
  });

  group('DigitalReconciler.reconcile — host-hidden blocks', () {
    test(
        'a block a host component un-hides appears (the in-place fast path '
        'never skips a missing element)', () {
      // Host component: a paragraph with `attrs.hidden` renders display:none.
      final components = createDefaultComponentRegistry()
        ..register(const _HideableParagraph());
      final env = _makeEditor(components: components);
      _type(env, 'ab');
      env.dispatch(const SplitNodeAction());
      _type(env, 'cd');
      final second = env.st.selection.focus.blockId;
      final st = env.st.state;
      final hide = setBlockAttrs(
          st, second, {...getBlock(st, second)!.attrs, 'hidden': true});
      final container = _container();
      final r = _reconciler(env, container);
      r.mount(hide.state);
      expect(
          container.querySelector('[data-block-id="${second.value}"]'), isNull);
      final show = setBlockAttrs(hide.state, second,
          {...getBlock(hide.state, second)!.attrs, 'hidden': false});
      r.reconcile(show.state);
      expect(
          container
              .querySelector('[data-block-id="${second.value}"]')
              ?.textContent,
          'cd');
    });
  });
}

/// A paragraph that renders `display: none` while `attrs.hidden` is true.
class _HideableParagraph implements LeafComponentDefinition {
  const _HideableParagraph();

  @override
  String get type => paragraphComponent.type;
  @override
  String get kind => paragraphComponent.kind;
  @override
  String get leafShape => paragraphComponent.leafShape;
  @override
  String? get splitFollowOnType => paragraphComponent.splitFollowOnType;

  @override
  RenderNode render(LeafBlockView view, RenderContext context,
      List<RenderNode> inlineRenderNodes) {
    if (view.attrs['hidden'] == true) {
      return createElementBox(
          view.id.value, const Style(display: Display.none), const []);
    }
    return paragraphComponent.render(view, context, inlineRenderNodes);
  }
}
