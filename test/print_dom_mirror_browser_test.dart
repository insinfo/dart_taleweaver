// Browser ports of `dom-mirror-cache.test.ts`, `dom-mirror-selection.test.ts`
// and `dom-mirror-host.test.ts` (print package accessibility mirror).
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:taleweaver/src/core/accessibility/accessibility.dart';
import 'package:taleweaver/src/core/accessibility/dom_mirror.dart';
import 'package:taleweaver/src/core/accessibility/dom_mirror_reconciler.dart';
import 'package:taleweaver/src/core/print/dom_mirror_cache.dart';
import 'package:taleweaver/src/core/print/dom_mirror_host.dart';
import 'package:taleweaver/src/core/print/dom_mirror_selection.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

BlockId bid(String s) => BlockId(s);

AccessibilityTextRun run(String text, int start,
        {String? suggestion, String? fieldKind, String? fieldKey}) =>
    AccessibilityTextRun(
      text: text,
      sourceOffsetStart: start,
      sourceOffsetEnd: start + text.length,
      suggestion: suggestion,
      fieldKind: fieldKind,
      fieldKey: fieldKey,
    );

AccessibilityNode para(String id, String text) => AccessibilityNode(
      role: AccessibilityRole.paragraph,
      sourceBlockId: bid(id),
      children: const [],
      text: [run(text, 0)],
    );

AccessibilityNode heading(String id, int level, String text) =>
    AccessibilityNode(
      role: AccessibilityRole.heading,
      sourceBlockId: bid(id),
      level: level,
      children: const [],
      text: [run(text, 0)],
    );

AccessibilityNode node(
  AccessibilityRole role,
  String? id, {
  List<AccessibilityNode> children = const [],
  List<AccessibilityTextRun>? text,
  String? name,
  bool? listOrdered,
  int? listOrdinal,
}) =>
    AccessibilityNode(
      role: role,
      sourceBlockId: id == null ? null : bid(id),
      children: children,
      text: text,
      name: name,
      listOrdered: listOrdered,
      listOrdinal: listOrdinal,
    );

AccessibilityNode docTree(List<AccessibilityNode> children) =>
    AccessibilityNode(
        role: AccessibilityRole.document,
        sourceBlockId: null,
        children: children);

web.HTMLElement div() => web.document.createElement('div') as web.HTMLElement;

web.Element? q(web.Element root, String selector) =>
    root.querySelector(selector);

Position at(String blockId, int offset) =>
    Position(blockId: bid(blockId), offset: offset);

int mutationCount(web.MutationObserver obs) => obs.takeRecords().toDart.length;

web.MutationObserver observe(web.Node target) {
  final obs = web.MutationObserver(
      ((JSArray<web.MutationRecord> _, web.MutationObserver __) {}).toJS);
  obs.observe(
    target,
    web.MutationObserverInit(
        childList: true, subtree: true, characterData: true, attributes: true),
  );
  return obs;
}

void main() {
  group('dom-mirror-cache reconcile equivalence oracle', () {
    AccessibilityNode list(List<AccessibilityNode> items,
            {bool ordered = false}) =>
        node(AccessibilityRole.list, null,
            listOrdered: ordered, children: items);
    AccessibilityNode item(String id, String text,
            {List<AccessibilityNode> children = const [], int? ordinal}) =>
        node(AccessibilityRole.listitem, id,
            text: [run(text, 0)], children: children, listOrdinal: ordinal);

    final scenarios = <(String, AccessibilityNode, AccessibilityNode)>[
      (
        'type in a paragraph',
        docTree([para('a', 'hello'), para('b', 'world')]),
        docTree([para('a', 'hellp'), para('b', 'world')])
      ),
      (
        'insert a block',
        docTree([para('a', 'x')]),
        docTree([para('a', 'x'), para('c', 'new')])
      ),
      (
        'delete a block',
        docTree([para('a', 'x'), para('b', 'y')]),
        docTree([para('a', 'x')])
      ),
      (
        'reorder blocks',
        docTree([para('a', 'x'), para('b', 'y')]),
        docTree([para('b', 'y'), para('a', 'x')])
      ),
      (
        'adjacent swap',
        docTree([para('a', '1'), para('b', '2'), para('c', '3')]),
        docTree([para('a', '1'), para('c', '3'), para('b', '2')])
      ),
      (
        'split (Enter)',
        docTree([para('a', 'helloworld')]),
        docTree([para('a', 'hello'), para('a2', 'world')])
      ),
      (
        'merge (Backspace)',
        docTree([para('a', 'hello'), para('a2', 'world')]),
        docTree([para('a', 'helloworld')])
      ),
      (
        'heading level change (tag swap)',
        docTree([heading('h', 2, 'Title')]),
        docTree([heading('h', 3, 'Title')])
      ),
      (
        'role change in place (p->heading, same id)',
        docTree([para('a', 'T')]),
        docTree([heading('a', 1, 'T')])
      ),
      (
        'list regroup (add item)',
        docTree([
          list([item('li1', 'one')])
        ]),
        docTree([
          list([item('li1', 'one'), item('li2', 'two')])
        ])
      ),
      (
        'edit text of a list-item that also has a nested-list child',
        docTree([
          list([
            item('li1', 'item text', children: [
              list([item('li1a', 'nested')])
            ])
          ])
        ]),
        docTree([
          list([
            item('li1', 'item text edited', children: [
              list([item('li1a', 'nested')])
            ])
          ])
        ])
      ),
      (
        'suggestion insert',
        docTree([para('a', 'x')]),
        docTree([
          node(AccessibilityRole.paragraph, 'a',
              text: [run('x', 0, suggestion: 'insertion')])
        ])
      ),
      ('empty -> nonempty', docTree([]), docTree([para('a', 'x')])),
      ('nonempty -> empty', docTree([para('a', 'x')]), docTree([])),
      (
        'img alt-text (name) change in place',
        docTree([node(AccessibilityRole.image, 'i1', name: 'cat')]),
        docTree([node(AccessibilityRole.image, 'i1', name: 'dog')])
      ),
      (
        'navigation landmark name change in place',
        docTree([node(AccessibilityRole.navigation, 'nav1', name: 'Contents')]),
        docTree([
          node(AccessibilityRole.navigation, 'nav1', name: 'Table of contents')
        ])
      ),
      (
        'navigation landmark name removed in place',
        docTree([node(AccessibilityRole.navigation, 'nav1', name: 'Contents')]),
        docTree([node(AccessibilityRole.navigation, 'nav1')])
      ),
      (
        'listitem ordinal change in place (renumber)',
        docTree([
          list([item('li1', 'x', ordinal: 5)], ordered: true)
        ]),
        docTree([
          list([item('li1', 'x', ordinal: 3)], ordered: true)
        ])
      ),
      (
        'listitem ordinal removed in place',
        docTree([
          list([item('li1', 'x', ordinal: 5)], ordered: true)
        ]),
        docTree([
          list([item('li1', 'x')], ordered: true)
        ])
      ),
    ];

    void assertEquivalent(web.HTMLElement host, AccessibilityNode next) {
      final fresh = buildAccessibilityDomMirror(next, web.document);
      expect(host.innerHTML, (fresh as web.HTMLElement).innerHTML);
    }

    for (final (name, t0, t1) in scenarios) {
      test('reconciled DOM equals a fresh build: $name', () {
        final host = div();
        final map0 =
            reconcileMirror(host, null, t0.children, null, web.document);
        assertEquivalent(host, t0);
        reconcileMirror(host, t0.children, t1.children, map0, web.document);
        assertEquivalent(host, t1);
      });
    }

    test('role change in place builds a FRESH element (old <p> not reused)',
        () {
      final host = div();
      final t0 = docTree([para('a', 'T')]);
      final map0 = reconcileMirror(host, null, t0.children, null, web.document);
      final oldEl = q(host, '[data-block-id="a"]');
      expect(oldEl?.tagName.toLowerCase(), 'p');
      final t1 = docTree([heading('a', 1, 'T')]);
      reconcileMirror(host, t0.children, t1.children, map0, web.document);
      final newEl = q(host, '[data-block-id="a"]');
      expect(newEl?.tagName.toLowerCase(), 'h1');
      expect(newEl == oldEl, isFalse);
    });
  });

  group('dom-mirror-cache identity + perf properties', () {
    test('preserves the DOM element of a block that was typed in', () {
      final host = div();
      final t0 = docTree([para('a', 'hello'), para('b', 'world')]);
      final map0 = reconcileMirror(host, null, t0.children, null, web.document);
      final elA = q(host, '[data-block-id="a"]');
      final elB = q(host, '[data-block-id="b"]');
      final t1 = docTree([para('a', 'hellp'), para('b', 'world')]);
      reconcileMirror(host, t0.children, t1.children, map0, web.document);
      expect(q(host, '[data-block-id="a"]') == elA, isTrue);
      expect(q(host, '[data-block-id="b"]') == elB, isTrue);
    });

    test('does NOT mutate an untouched sibling block', () {
      final host = div();
      web.document.body!.appendChild(host);
      final t0 = docTree([para('a', 'hello'), para('b', 'world')]);
      final map0 = reconcileMirror(host, null, t0.children, null, web.document);
      final obs = observe(q(host, '[data-block-id="b"]')!);
      final t1 = docTree([para('a', 'hellp'), para('b', 'world')]);
      reconcileMirror(host, t0.children, t1.children, map0, web.document);
      expect(mutationCount(obs), 0);
      obs.disconnect();
      host.remove();
    });

    test('the browser Selection in block B survives an edit to block A', () {
      final host = div();
      web.document.body!.appendChild(host);
      final t0 = docTree([para('a', 'hello'), para('b', 'world')]);
      final map0 = reconcileMirror(host, null, t0.children, null, web.document);
      final bText = q(host, '[data-block-id="b"] [data-offset-start]')!
          .firstChild! as web.Text;
      final sel = web.window.getSelection()!;
      sel.removeAllRanges();
      final range = web.document.createRange();
      range.setStart(bText, 2);
      range.collapse(true);
      sel.addRange(range);
      final t1 = docTree([para('a', 'hellp'), para('b', 'world')]);
      reconcileMirror(host, t0.children, t1.children, map0, web.document);
      final after = web.window.getSelection()!;
      expect(after.anchorNode == bText, isTrue);
      expect(host.contains(after.anchorNode), isTrue);
      host.remove();
    });

    test('a single-block edit mutates O(changed), not O(document)', () {
      final host = div();
      web.document.body!.appendChild(host);
      final blocks0 = [for (var i = 0; i < 200; i++) para('p$i', 'line $i')];
      final t0 = docTree(blocks0);
      final map0 = reconcileMirror(host, null, t0.children, null, web.document);
      final obs = observe(host);
      final blocks1 = [
        for (var i = 0; i < 200; i++)
          i == 100 ? para('p100', 'edited') : blocks0[i],
      ];
      reconcileMirror(
          host, t0.children, docTree(blocks1).children, map0, web.document);
      expect(mutationCount(obs), lessThanOrEqualTo(4));
      obs.disconnect();
      host.remove();
    });
  });

  group('dom-mirror-selection node<->Position', () {
    const paraHtml = '<p data-block-id="p1">'
        '<span data-offset-start="0" data-offset-end="5">Hello</span>'
        '<span data-offset-start="5" data-offset-end="11"> world</span>'
        '</p>';

    web.HTMLElement mirror(String html) {
      final root = div();
      root.innerHTML = html.toJS;
      return root;
    }

    test('maps a text-node point to {blockId, offset}', () {
      final root = mirror(paraHtml);
      final secondRun = root.querySelectorAll('span').item(1)!;
      expect(positionFromMirrorNode(secondRun.firstChild!, 3), at('p1', 8));
    });

    test('returns null for a point outside any run', () {
      final root = mirror('<div>bare</div>');
      expect(positionFromMirrorNode(root.firstChild!, 0), isNull);
    });

    test('locates the text node + offset for a Position (inverse)', () {
      final root = mirror(paraHtml);
      final loc = locateOffsetInMirror(root, at('p1', 8))!;
      expect(loc.node.textContent, ' world');
      expect(loc.nodeOffset, 3);
      // Shared run boundary → the LATER run at its start.
      final boundary = locateOffsetInMirror(root, at('p1', 5))!;
      expect(boundary.node.textContent, ' world');
      expect(boundary.nodeOffset, 0);
      // Block end → end of the last run's text.
      final end = locateOffsetInMirror(root, at('p1', 11))!;
      expect(end.node.textContent, ' world');
      expect(end.nodeOffset, 6);
    });

    test('locates a position inside an emphasized (nested) run', () {
      final root = mirror('<p data-block-id="p1">'
          '<span data-offset-start="0" data-offset-end="5">'
          '<strong><em>Hello</em></strong></span></p>');
      final loc = locateOffsetInMirror(root, at('p1', 3))!;
      expect(loc.node.textContent, 'Hello');
      expect(loc.nodeOffset, 3);
      expect(positionFromMirrorNode(loc.node, loc.nodeOffset), at('p1', 3));
    });

    test('round-trips: locate then map returns the original Position', () {
      final root = mirror(paraHtml);
      final loc = locateOffsetInMirror(root, at('p1', 2))!;
      expect(positionFromMirrorNode(loc.node, loc.nodeOffset), at('p1', 2));
    });
  });

  group('dom-mirror-selection place/read (browser Selection)', () {
    const paraHtml = '<p data-block-id="p1">'
        '<span data-offset-start="0" data-offset-end="11">Hello world</span>'
        '</p>';

    web.HTMLElement mounted(String html) {
      final root = div();
      root.innerHTML = html.toJS;
      web.document.body!.appendChild(root);
      return root;
    }

    test('places a collapsed engine selection into the browser Selection', () {
      final root = mounted(paraHtml);
      final sel = Span(anchor: at('p1', 3), focus: at('p1', 3));
      placeMirrorSelection(root, sel, web.window);
      expect(web.window.getSelection()!.isCollapsed, isTrue);
      expect(readMirrorSelection(root, web.window), sel);
      root.remove();
    });

    test('round-trips a ranged selection', () {
      final root = mounted(paraHtml);
      final sel = Span(anchor: at('p1', 0), focus: at('p1', 5));
      placeMirrorSelection(root, sel, web.window);
      expect(readMirrorSelection(root, web.window), sel);
      root.remove();
    });

    test('covers a range object endpoint whole, either direction', () {
      final root = mounted('<p data-block-id="p1"><span data-offset-start="0" '
          'data-offset-end="4">abcd</span></p>'
          '<hr data-block-id="hr">'
          '<span role="img" data-block-id="img"></span>'
          '<table data-block-id="t"><tbody><tr data-block-id="r">'
          '<td data-block-id="c"><p data-block-id="cp">'
          '<span data-offset-start="0" data-offset-end="1">x</span></p>'
          '</td></tr></tbody></table>'
          '<p data-block-id="p2"></p>');
      final text = root.querySelector('span')!.firstChild;
      final p2 = root.lastElementChild;
      List<Object?> placed(Position anchor, Position focus) {
        placeMirrorSelection(
            root, Span(anchor: anchor, focus: focus), web.window);
        final b = web.window.getSelection()!;
        return [b.anchorNode, b.anchorOffset, b.focusNode, b.focusOffset];
      }

      void expectPoints(List<Object?> got, List<Object?> want) {
        expect(got[0] == want[0], isTrue, reason: 'anchor node');
        expect(got[1], want[1], reason: 'anchor offset');
        expect(got[2] == want[2], isTrue, reason: 'focus node');
        expect(got[3], want[3], reason: 'focus offset');
      }

      // Ending on an object: the boundary AFTER its element.
      expectPoints(placed(at('p1', 1), at('hr', 0)), [text, 1, root, 2]);
      expectPoints(placed(at('p1', 1), at('img', 0)), [text, 1, root, 3]);
      expectPoints(placed(at('p1', 1), at('t', 0)), [text, 1, root, 4]);
      // Starting on one (backward too): the boundary BEFORE it; an empty
      // paragraph at its start.
      expectPoints(placed(at('t', 0), at('p2', 0)), [root, 3, p2, 0]);
      expectPoints(placed(at('p2', 0), at('hr', 0)), [p2, 0, root, 1]);
      expectPoints(placed(at('hr', 0), at('t', 0)), [root, 1, root, 4]);
      root.remove();
    });
  });

  group('dom-mirror-host lifecycle', () {
    web.HTMLElement mountedContainer() {
      final c = div();
      web.document.body!.appendChild(c);
      return c;
    }

    test('mounts a focusable, AT-visible (not aria-hidden) mirror', () {
      final container = div();
      final host = createDomMirrorHost(
          DomMirrorHostOptions(container: container, doc: web.document));
      expect(container.contains(host.element), isTrue);
      expect(host.element.getAttribute('data-taleweaver-a11y-mirror'), 'true');
      expect(host.element.getAttribute('aria-hidden'), isNull);
      expect(host.element.getAttribute('contenteditable'), 'true');
      expect(host.element.getAttribute('role'), 'textbox');
      expect(host.element.tabIndex, 0);
      host.destroy();
    });

    test('syncTree rebuilds the mirror DOM from the tree', () {
      final container = div();
      final host =
          createDomMirrorHost(DomMirrorHostOptions(container: container));
      host.syncTree(docTree([para('p1', 'Hello')]));
      expect(q(host.element, '[data-block-id="p1"]')?.textContent, 'Hello');
      host.syncTree(docTree([para('p1', 'Goodbye')]));
      expect(q(host.element, '[data-block-id="p1"]')?.textContent, 'Goodbye');
      expect(host.element.querySelectorAll('[data-block-id="p1"]').length, 1);
      host.destroy();
    });

    test('focus() moves DOM focus to the mirror', () {
      final container = mountedContainer();
      final host =
          createDomMirrorHost(DomMirrorHostOptions(container: container));
      host.focus();
      expect(web.document.activeElement == host.element, isTrue);
      host.destroy();
      container.remove();
    });

    test('destroy() removes the mirror from the container', () {
      final container = div();
      final host =
          createDomMirrorHost(DomMirrorHostOptions(container: container));
      host.destroy();
      expect(q(container, '[data-taleweaver-a11y-mirror]'), isNull);
    });

    test('syncSelection places the engine selection into the browser', () {
      final container = mountedContainer();
      final host =
          createDomMirrorHost(DomMirrorHostOptions(container: container));
      host.syncTree(docTree([para('p1', 'Hello')]));
      host.syncSelection(Span(anchor: at('p1', 1), focus: at('p1', 4)));
      expect(web.window.getSelection().toString(), 'ell');
      host.destroy();
      container.remove();
    });

    test('fires onSelectionChange with the mapped span', () {
      final container = mountedContainer();
      final spans = <Span>[];
      final host = createDomMirrorHost(DomMirrorHostOptions(
          container: container, onSelectionChange: spans.add));
      host.syncTree(docTree([para('p1', 'Hello')]));
      host.syncSelection(Span(anchor: at('p1', 1), focus: at('p1', 4)));
      spans.clear(); // a native selectionchange may be queued; count ours.
      web.document.dispatchEvent(web.Event('selectionchange'));
      expect(spans, [Span(anchor: at('p1', 1), focus: at('p1', 4))]);
      host.destroy();
      container.remove();
    });

    test('stops firing onSelectionChange after destroy()', () {
      final container = mountedContainer();
      var fired = 0;
      final host = createDomMirrorHost(DomMirrorHostOptions(
          container: container, onSelectionChange: (_) => fired++));
      host.syncTree(docTree([para('p1', 'Hello')]));
      host.syncSelection(Span(anchor: at('p1', 1), focus: at('p1', 1)));
      fired = 0;
      host.destroy();
      web.document.dispatchEvent(web.Event('selectionchange'));
      expect(fired, 0);
      container.remove();
    });

    test('forwards keydown to onKeyDown', () {
      final keys = <String>[];
      final host = createDomMirrorHost(DomMirrorHostOptions(
          container: div(), onKeyDown: (e) => keys.add(e.key)));
      host.element.dispatchEvent(web.KeyboardEvent(
          'keydown', web.KeyboardEventInit(key: 'ArrowLeft', bubbles: true)));
      expect(keys, ['ArrowLeft']);
      host.destroy();
    });

    test('preventDefaults insertText beforeinput and forwards the text', () {
      final inserts = <String>[];
      final host = createDomMirrorHost(
          DomMirrorHostOptions(container: div(), onInsertText: inserts.add));
      final ev = web.InputEvent(
          'beforeinput',
          web.InputEventInit(
              inputType: 'insertText',
              data: 'x',
              bubbles: true,
              cancelable: true));
      host.element.dispatchEvent(ev);
      expect(inserts, ['x']);
      expect(ev.defaultPrevented, isTrue);
      host.destroy();
    });

    test('routes compositionend text and suppresses insertCompositionText', () {
      final inserts = <String>[];
      var composing = 0;
      final host = createDomMirrorHost(DomMirrorHostOptions(
        container: div(),
        onInsertText: inserts.add,
        onCompositionStart: () => composing++,
        onCompositionEnd: inserts.add,
      ));
      host.element.dispatchEvent(web.CompositionEvent(
          'compositionstart', web.CompositionEventInit(bubbles: true)));
      expect(host.isComposing, isTrue);
      host.element.dispatchEvent(web.InputEvent(
          'beforeinput',
          web.InputEventInit(
              inputType: 'insertCompositionText',
              data: 'あ',
              bubbles: true,
              cancelable: true)));
      host.element.dispatchEvent(web.CompositionEvent('compositionend',
          web.CompositionEventInit(data: 'あ', bubbles: true)));
      expect(composing, 1);
      expect(inserts, ['あ']);
      // A cancelled composition is reported too (with "").
      host.element.dispatchEvent(web.CompositionEvent(
          'compositionstart', web.CompositionEventInit(bubbles: true)));
      host.element.dispatchEvent(web.CompositionEvent(
          'compositionend', web.CompositionEventInit(data: '', bubbles: true)));
      expect(inserts, ['あ', '']);
      host.destroy();
    });

    test('forwards copy/cut/paste', () {
      final events = <String>[];
      final host = createDomMirrorHost(DomMirrorHostOptions(
        container: div(),
        onCopy: (_) => events.add('copy'),
        onCut: (_) => events.add('cut'),
        onPaste: (_) => events.add('paste'),
      ));
      for (final type in ['copy', 'cut', 'paste']) {
        host.element
            .dispatchEvent(web.Event(type, web.EventInit(bubbles: true)));
      }
      expect(events, ['copy', 'cut', 'paste']);
      host.destroy();
    });

    test('forwards focus/blur to the callbacks', () {
      final seq = <String>[];
      final host = createDomMirrorHost(DomMirrorHostOptions(
        container: div(),
        onFocus: (_) => seq.add('focus'),
        onBlur: (_) => seq.add('blur'),
      ));
      host.element.dispatchEvent(web.FocusEvent('focus'));
      host.element.dispatchEvent(web.FocusEvent('blur'));
      expect(seq, ['focus', 'blur']);
      host.destroy();
    });

    test('syncTree incrementally reconciles — unchanged blocks keep identity',
        () {
      final host = createDomMirrorHost(DomMirrorHostOptions(container: div()));
      host.syncTree(docTree([para('p1', 'Hello'), para('p2', 'World')]));
      final el1 = q(host.element, '[data-block-id="p1"]');
      final el2 = q(host.element, '[data-block-id="p2"]');
      host.syncTree(docTree([para('p1', 'Hellp'), para('p2', 'World')]));
      expect(q(host.element, '[data-block-id="p1"]') == el1, isTrue);
      expect(q(host.element, '[data-block-id="p2"]') == el2, isTrue);
      expect(q(host.element, '[data-block-id="p1"]')?.textContent, 'Hellp');
      host.destroy();
    });

    test('resets its own isComposing on blur', () {
      final inserts = <String>[];
      final host = createDomMirrorHost(
          DomMirrorHostOptions(container: div(), onInsertText: inserts.add));
      host.element.dispatchEvent(web.CompositionEvent(
          'compositionstart', web.CompositionEventInit(bubbles: true)));
      host.element.dispatchEvent(web.FocusEvent('blur'));
      host.element.dispatchEvent(web.InputEvent(
          'beforeinput',
          web.InputEventInit(
              inputType: 'insertText',
              data: 'z',
              bubbles: true,
              cancelable: true)));
      expect(inserts, ['z']);
      host.destroy();
    });

    AccessibilityNode fieldTree() => docTree([
          node(AccessibilityRole.paragraph, 'b', text: [
            run('Page ', 0),
            AccessibilityTextRun(
                text: '',
                sourceOffsetStart: 5,
                sourceOffsetEnd: 6,
                fieldKind: 'page-count',
                fieldKey: 'b/inline/1'),
          ]),
        ]);

    test('re-syncs a reused field run when the resolved page-count changes',
        () {
      final host = createDomMirrorHost(DomMirrorHostOptions(container: div()));
      final tree = fieldTree();
      host.syncTree(tree, {'b/inline/1': '2'});
      final paraEl = q(host.element, '[data-block-id="b"]');
      expect(q(host.element, '[data-offset-start="5"]')?.textContent, '2');
      host.syncTree(tree, {'b/inline/1': '3'});
      expect(q(host.element, '[data-offset-start="5"]')?.textContent, '3');
      expect(q(host.element, '[data-block-id="b"]') == paraEl, isTrue);
      host.destroy();
    });

    test('leaves a page-field run as its placeholder without resolved fields',
        () {
      final host = createDomMirrorHost(DomMirrorHostOptions(container: div()));
      final tree = fieldTree();
      host.syncTree(tree);
      expect(q(host.element, '[data-offset-start="5"]')?.textContent, '');
      host.syncTree(tree, const {});
      expect(q(host.element, '[data-offset-start="5"]')?.textContent, '');
      host.destroy();
    });

    test('syncTree is a no-op while composing, then reconciles after', () {
      final host = createDomMirrorHost(DomMirrorHostOptions(container: div()));
      host.syncTree(docTree([para('p1', 'Hello')]));
      final before = host.element.innerHTML;
      host.element.dispatchEvent(web.CompositionEvent(
          'compositionstart', web.CompositionEventInit(bubbles: true)));
      host.syncTree(docTree([para('p1', 'Hello world')]));
      expect(host.element.innerHTML, before);
      host.element.dispatchEvent(web.CompositionEvent('compositionend',
          web.CompositionEventInit(data: 'x', bubbles: true)));
      host.syncTree(docTree([para('p1', 'Hello world')]));
      expect(
          q(host.element, '[data-block-id="p1"]')?.textContent, 'Hello world');
      host.destroy();
    });

    test('abandonComposition drops composed DOM text and rebuilds', () {
      final host = createDomMirrorHost(DomMirrorHostOptions(container: div()));
      host.syncTree(docTree([para('p1', 'Hello')]));
      host.element.dispatchEvent(web.CompositionEvent(
          'compositionstart', web.CompositionEventInit(bubbles: true)));
      // The IME writes into the contenteditable.
      q(host.element, '[data-block-id="p1"]')!
          .appendChild(web.document.createTextNode('あ'));
      host.abandonComposition();
      expect(host.isComposing, isFalse);
      expect(q(host.element, '[data-block-id="p1"]')?.textContent, 'Hello');
      host.destroy();
    });
  });

  group('AccessibilityDomMirror (incremental adapter)', () {
    test('reconcile keeps unchanged block elements across edits', () {
      State doc(String a) => buildDocumentFromTree(
            ContainerBlockNode(type: 'document', children: [
              LeafBlockNode(
                  type: 'paragraph',
                  inlineContent: InlineContent([TextItem(text: a)])),
              const LeafBlockNode(
                  type: 'paragraph',
                  inlineContent: InlineContent([TextItem(text: 'two')])),
            ]),
            const <String, ListDef>{},
            createTestAllocator('m'),
          );
      final s0 = doc('one');
      final s1 = doc('onf'); // same deterministic ids
      final host = div();
      final mirror = AccessibilityDomMirror(host: host, document: web.document);
      mirror.mount(s0);
      final root = mirror.root;
      expect(root?.getAttribute('role'), 'document');
      final second = host.querySelectorAll('p').item(1);
      mirror.reconcile(s1);
      expect(mirror.root == root, isTrue);
      expect(host.querySelectorAll('p').item(1) == second, isTrue);
      expect(host.querySelectorAll('p').item(0)?.textContent, 'onf');
      mirror.destroy();
      expect(host.childNodes.length, 0);
    });
  });
}
