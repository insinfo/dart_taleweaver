@TestOn('browser')
library;

// Port of `packages/digital/src/editor-digital/digital-selection-bridge.test.ts`.
//
// The TS `createDigitalSelectionBridge(root, window, lookup?, stateOf?)` is
// `BrowserSelectionBridge(root, window:, blockElementLookup:, stateOf:)` in
// Dart (lib/src/core/digital/browser_selection_bridge.dart). The object-block
// cases run through the real controller + reconciler — in Dart the
// `DigitalEditorHost`, which owns one bridge wired to its block-element map.

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/digital/browser_selection_bridge.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/state.dart';

const _b1 = BlockId('b1');

Position _p(BlockId id, int offset) => createPosition(id, offset);

final List<web.Node> _mounted = [];

T _attach<T extends web.Node>(T node) {
  web.document.body!.appendChild(node);
  _mounted.add(node);
  return node;
}

web.HTMLElement _div() => web.document.createElement('div') as web.HTMLElement;

web.Text _text(String data) => web.document.createTextNode(data);

/// A contenteditable root with one block `<div data-block-id>` holding the
/// children [build] appends.
web.HTMLElement _rootWith(
    String blockId, void Function(web.HTMLElement) build) {
  final root = _div();
  final block = _div()..setAttribute('data-block-id', blockId);
  build(block);
  root.appendChild(block);
  return _attach(root);
}

web.HTMLElement _embed(String glyph) {
  final embed = web.document.createElement('span') as web.HTMLElement;
  embed.setAttribute('data-inline-embed', '');
  embed.appendChild(_text(glyph));
  return embed;
}

BrowserSelectionBridge _bridge(web.HTMLElement root,
        {BlockElementLookup? lookup}) =>
    BrowserSelectionBridge(root,
        window: web.window, blockElementLookup: lookup);

web.HTMLElement _blockOf(web.HTMLElement root) =>
    root.querySelector('[data-block-id]')! as web.HTMLElement;

void main() {
  tearDown(() {
    for (final node in _mounted) {
      node.parentNode?.removeChild(node);
    }
    _mounted.clear();
    web.window.getSelection()?.removeAllRanges();
  });

  group('DigitalSelectionBridge.domToPosition — plain text run (2b)', () {
    test('maps a caret inside a single text node to {blockId, offset}', () {
      final root =
          _rootWith('b1', (block) => block.appendChild(_text('hello')));
      final bridge = _bridge(root);
      final textNode = _blockOf(root).firstChild!;
      expect(bridge.domToPosition(textNode, 3), _p(_b1, 3));
    });

    test(
        'maps a caret across two text nodes (run-wrapper split) accumulating lengths',
        () {
      final root = _rootWith('b1', (block) {
        block.appendChild(_text('ab'));
        final strong = web.document.createElement('strong');
        strong.appendChild(_text('cd'));
        block.appendChild(strong);
      });
      final bridge = _bridge(root);
      final strongText = root.querySelector('strong')!.firstChild!;
      // caret at offset 1 inside "cd" → block offset 2 (ab) + 1 = 3
      expect(bridge.domToPosition(strongText, 1), _p(_b1, 3));
    });

    test('returns null for a node outside any data-block-id', () {
      final root = _div();
      final orphan = _text('x');
      root.appendChild(orphan);
      final bridge = _bridge(root);
      expect(bridge.domToPosition(orphan, 0), isNull);
    });
  });

  group(
      'DigitalSelectionBridge.domToPosition — across an inline embed (F1, highest-risk)',
      () {
    // Block content: "ab" + <embed (footnote "12")> + "cd". Model offsets:
    //   a=0 b=1 [embed]=2 (1 unit) c=3 d=4 → length 5. The embed's inner
    //   glyph "12" must NOT add 2 units; it counts as 1.
    web.HTMLElement buildEmbedBlock() => _rootWith('b1', (block) {
          block.appendChild(_text('ab'));
          block.appendChild(_embed('12')); // multi-char inner glyph
          block.appendChild(_text('cd'));
        });

    test('offset just BEFORE the embed', () {
      final root = buildEmbedBlock();
      final bridge = _bridge(root);
      final firstText = _blockOf(root).firstChild!;
      expect(bridge.domToPosition(firstText, 2), _p(_b1, 2));
    });

    test('offset AFTER the embed does NOT drift (embed = 1 unit, not 2)', () {
      final root = buildEmbedBlock();
      final bridge = _bridge(root);
      final lastText = _blockOf(root).lastChild!;
      // caret at offset 1 inside "cd" → 2 (ab) + 1 (embed) + 1 = 4
      expect(bridge.domToPosition(lastText, 1), _p(_b1, 4));
    });

    test(
        'a caret addressed AT the embed element (parent, childIndex) lands on its boundary',
        () {
      final root = buildEmbedBlock();
      final bridge = _bridge(root);
      final block = _blockOf(root);
      // block childNodes: [text "ab", embed, text "cd"]. childIndex 1 =
      // before the embed = offset 2.
      expect(bridge.domToPosition(block, 1), _p(_b1, 2));
      // childIndex 2 = after the embed = offset 3.
      expect(bridge.domToPosition(block, 2), _p(_b1, 3));
    });

    test('two embeds in sequence — each counts as 1, not inner glyph length',
        () {
      // Block: "a" + <embed "12"> + <embed "34"> + "b";
      // model offsets a=0, embed1=1, embed2=2, b=3
      final root = _rootWith('b1', (block) {
        block.appendChild(_text('a'));
        block.appendChild(_embed('12'));
        block.appendChild(_embed('34'));
        block.appendChild(_text('b'));
      });
      final bridge = _bridge(root);
      final lastText = _blockOf(root).lastChild!;
      // caret at start of "b" → 1(a)+1(embed1)+1(embed2) = 3, NOT 1+2+2=5
      expect(bridge.domToPosition(lastText, 0), _p(_b1, 3));
    });

    test('embed at block start — text after it maps correctly', () {
      // Block: <embed "12"> + "ab"; model offsets embed=0, a=1, b=2
      final root = _rootWith('b1', (block) {
        block.appendChild(_embed('12'));
        block.appendChild(_text('ab'));
      });
      final bridge = _bridge(root);
      final textNode = _blockOf(root).lastChild!;
      // caret at offset 0 in "ab" → 1(embed)+0 = 1, NOT 0
      expect(bridge.domToPosition(textNode, 0), _p(_b1, 1));
    });
  });

  group('DigitalSelectionBridge.positionToDom (model → browser Selection, 2b)',
      () {
    test('round-trips a collapsed caret in a text run', () {
      final root =
          _rootWith('b1', (block) => block.appendChild(_text('hello')));
      final bridge = _bridge(root);
      final pos = _p(_b1, 3);
      bridge.positionToDom(createSpan(pos, pos));
      final back = bridge.readDomSelection();
      expect(back?.anchor, pos);
      expect(back?.focus, pos);
    });

    test('round-trips an offset just after an inline embed', () {
      final root = _rootWith('b1', (block) {
        block.appendChild(_text('ab'));
        block.appendChild(_embed('12'));
        block.appendChild(_text('cd'));
      });
      final bridge = _bridge(root);
      final pos = _p(_b1, 3); // just after the embed
      bridge.positionToDom(createSpan(pos, pos));
      expect(bridge.readDomSelection()?.focus, pos);
    });

    test('skips a generated list marker (data-tw-marker) in offset accounting',
        () {
      // A list item renders as <li>{content}<span data-tw-marker>1.</span></li>
      // (marker LAST). The marker carries text "1." but contributes ZERO
      // content offsets — the caret/offset machinery must skip it, else every
      // offset in the item shifts by the marker's length.
      final root = _div();
      final li = web.document.createElement('li') as web.HTMLElement;
      li.setAttribute('data-block-id', 'b1');
      li.appendChild(_text('ab'));
      final marker = web.document.createElement('span');
      marker.setAttribute('data-tw-marker', '');
      marker.appendChild(_text('1.')); // 2 chars that must NOT count
      li.appendChild(marker);
      root.appendChild(li);
      _attach(root);
      final bridge = _bridge(root);
      // Caret after "ab" → model offset 2 (the marker's "1." is not counted).
      final pos = _p(_b1, 2);
      bridge.positionToDom(createSpan(pos, pos));
      expect(bridge.readDomSelection()?.focus, pos);
      // And a DOM caret inside the content text maps back ignoring the marker.
      expect(bridge.domToPosition(li.firstChild!, 1), _p(_b1, 1));
    });

    test(
        "pins the caret BEFORE an empty block's filler <br> (offset 0, not a phantom 2nd line)",
        () {
      final root = _rootWith('b1', (block) {
        final br = web.document.createElement('br');
        br.setAttribute('data-tw-empty-line', ''); // the renderer's filler
        block.appendChild(br);
      });
      final block = _blockOf(root);
      final bridge = _bridge(root);
      final pos = _p(_b1, 0);
      bridge.positionToDom(createSpan(pos, pos));
      final sel = web.window.getSelection()!;
      // The DOM caret must be BEFORE the filler <br> — (block, 0), not
      // (block, 1).
      expect(sel.focusNode!.isSameNode(block), isTrue);
      expect(sel.focusOffset, 0);
      // And it round-trips back to model offset 0 (the filler contributes
      // zero content units).
      expect(bridge.readDomSelection()?.focus, pos);
    });

    test('places an anchor→focus ranged selection in document direction', () {
      final root =
          _rootWith('b1', (block) => block.appendChild(_text('hello')));
      final bridge = _bridge(root);
      bridge.positionToDom(createSpan(_p(_b1, 1), _p(_b1, 4)));
      final back = bridge.readDomSelection();
      expect(back?.anchor, _p(_b1, 1));
      expect(back?.focus, _p(_b1, 4));
    });
  });

  group(
      'DigitalSelectionBridge — injected blockElementLookup (I1: O(1) positionToDom)',
      () {
    test('resolves the block via the lookup instead of scanning root', () {
      // `root` is EMPTY (no `[data-block-id]` descendants), so the scan
      // fallback would resolve nothing and positionToDom would no-op. The
      // block lives elsewhere in the document and is reachable ONLY through
      // the injected lookup. If the selection lands on the block's text, the
      // lookup (not a root scan) resolved it.
      final root = _attach(_div());
      final block = _div()..setAttribute('data-block-id', 'b1');
      block.appendChild(_text('hello'));
      _attach(block);

      var lookupCalls = 0;
      web.HTMLElement? lookup(BlockId blockId) {
        lookupCalls++;
        return blockId == _b1 ? block : null;
      }

      final bridge = _bridge(root, lookup: lookup);
      final pos = _p(_b1, 3);
      bridge.positionToDom(createSpan(pos, pos));

      expect(lookupCalls, greaterThan(0));
      final sel = web.window.getSelection()!;
      expect(sel.focusNode!.isSameNode(block.firstChild), isTrue);
      expect(sel.focusOffset, 3);
    });

    test(
        'falls back to the root scan when no lookup is injected (standalone bridge)',
        () {
      final root =
          _rootWith('b1', (block) => block.appendChild(_text('hello')));
      final bridge = _bridge(root); // no lookup
      final pos = _p(_b1, 2);
      bridge.positionToDom(createSpan(pos, pos));
      expect(bridge.readDomSelection()?.focus, pos);
    });
  });

  // A range covers an OBJECT block (rule / image / table — core
  // `isObjectBlock`) whole; an endpoint on one is `(objectId, 0)`. Through the
  // real controller + reconciler on "abcd" | object | "" (fresh document per
  // case).
  group('DigitalSelectionBridge — range endpoints on object blocks', () {
    final objects = <String, EditorAction>{
      'rule': const InsertHorizontalLineAction(),
      'image': const InsertImageAction('data:image/png;base64,AA==',
          width: 4, height: 4),
      'table': const InsertTableAction(1, 1),
    };

    _ObjectFixture mount(EditorAction object) {
      final container = _attach(_div());
      final host = DigitalEditorHost.mount(container);
      host.dispatch(const InsertTextAction('abcd'));
      host.dispatch(object);
      final st = host.editorState.state;
      final first = firstLeafBlock(st, getBlock(st, st.rootId)!);
      final section = first.parentId;
      final ids = <BlockId>[];
      for (var id =
              section == null ? null : getBlock(st, section)?.firstChildId;
          id != null;
          id = getBlock(st, id)?.nextSiblingId) {
        ids.add(id);
      }
      expect(ids.length, greaterThanOrEqualTo(3), reason: 'fixture');
      web.HTMLElement? el(BlockId id) =>
          container.querySelector('[data-block-id="${id.value}"]')
              as web.HTMLElement?;
      final objEl = el(ids[1])!;
      final textNode = _firstText(el(ids[0])!)!;
      final parent = objEl.parentNode!;
      return _ObjectFixture(
        container: container,
        host: host,
        text: ids[0],
        obj: ids[1],
        after: ids[2],
        objEl: objEl,
        textNode: textNode,
        parent: parent,
        index: _indexOf(parent, objEl),
        afterEl: el(ids[2])!,
      );
    }

    for (final entry in objects.entries) {
      test(
          '${entry.key}: a model range ending / starting on it covers its '
          'element whole, and reads back unchanged', () {
        final m = mount(entry.value);
        // Ending on it (forward and backward): the boundary AFTER the element.
        m.host.dispatch(
            SetSelectionAction(createSpan(_p(m.text, 1), _p(m.obj, 0))));
        _expectDomSel(m.textNode, 1, m.parent, m.index + 1);
        // Starting on it, backward: the anchor sits BEFORE the element.
        m.host.dispatch(
            SetSelectionAction(createSpan(_p(m.after, 0), _p(m.obj, 0))));
        _expectDomSel(m.afterEl, 0, m.parent, m.index);
        // The DOM selection reads back as the same model selection (no
        // re-dispatch loop).
        _selectionChange();
        expect(m.host.editorState.selection,
            createSpan(_p(m.after, 0), _p(m.obj, 0)));
        m.host.destroy();
      });
    }

    test(
        'a native drag from text into a table cell becomes a selection of the whole table',
        () {
      final m = mount(objects['table']!);
      final cellBlock = m.objEl.querySelector('td [data-block-id]');
      expect(cellBlock, isNotNull, reason: 'no cell paragraph');
      web.window.getSelection()!.setBaseAndExtent(m.textNode, 1, cellBlock!, 0);
      _selectionChange();
      expect(m.host.editorState.selection,
          createSpan(_p(m.text, 1), _p(m.obj, 0)));
      // …and the DOM selection is re-projected to cover the table.
      _expectDomSel(m.textNode, 1, m.parent, m.index + 1);
      m.host.destroy();
    });

    test(
        'a native selection ending at the boundary around an image or between '
        'blocks maps to blocks, never a container', () {
      final m = mount(objects['image']!);
      final sel = web.window.getSelection()!;
      // Text → just after the image (the parent boundary the browser reports
      // on an image).
      sel.setBaseAndExtent(m.textNode, 1, m.parent, m.index + 1);
      _selectionChange();
      expect(m.host.editorState.selection,
          createSpan(_p(m.text, 1), _p(m.obj, 0)));
      // Backward (anchor after the image = the range's end): anchored on the
      // image.
      m.host.dispatch(
          SetSelectionAction(createSpan(_p(m.text, 0), _p(m.text, 0))));
      sel.setBaseAndExtent(m.parent, m.index + 1, m.textNode, 1);
      _selectionChange();
      expect(m.host.editorState.selection,
          createSpan(_p(m.obj, 0), _p(m.text, 1)));
      // The gap after the image as a START: the next block's start.
      sel.setBaseAndExtent(m.parent, m.index + 1, m.afterEl, 0);
      _selectionChange();
      expect(m.host.editorState.selection,
          createSpan(_p(m.after, 0), _p(m.after, 0)));
      // A container boundary before the image as an end: the text block's
      // end.
      sel.setBaseAndExtent(m.textNode, 1, m.parent, m.index);
      _selectionChange();
      expect(m.host.editorState.selection,
          createSpan(_p(m.text, 1), _p(m.text, 4)));
      m.host.destroy();
    });
  });
}

class _ObjectFixture {
  final web.HTMLElement container;
  final DigitalEditorHost host;
  final BlockId text;
  final BlockId obj;
  final BlockId after;
  final web.HTMLElement objEl;
  final web.Text textNode;
  final web.Node parent;
  final int index;
  final web.HTMLElement afterEl;

  _ObjectFixture({
    required this.container,
    required this.host,
    required this.text,
    required this.obj,
    required this.after,
    required this.objEl,
    required this.textNode,
    required this.parent,
    required this.index,
    required this.afterEl,
  });
}

void _selectionChange() =>
    web.document.dispatchEvent(web.Event('selectionchange'));

/// `[anchorNode, anchorOffset, focusNode, focusOffset]` of the live DOM
/// selection equals the given points (node identity, not equality).
void _expectDomSel(web.Node anchorNode, int anchorOffset, web.Node focusNode,
    int focusOffset) {
  final s = web.window.getSelection()!;
  expect(
    [
      s.anchorNode!.isSameNode(anchorNode),
      s.anchorOffset,
      s.focusNode!.isSameNode(focusNode),
      s.focusOffset,
    ],
    [true, anchorOffset, true, focusOffset],
  );
}

int _indexOf(web.Node parent, web.Node child) {
  for (var i = 0; i < parent.childNodes.length; i++) {
    if (parent.childNodes.item(i)!.isSameNode(child)) return i;
  }
  return -1;
}

/// The first text node below [node] (depth first, skipping generated
/// content), or null.
web.Text? _firstText(web.Node node) {
  if (node.nodeType == web.Node.TEXT_NODE) return node as web.Text;
  if (node.nodeType == web.Node.ELEMENT_NODE) {
    final el = node as web.Element;
    if (el.hasAttribute('data-tw-marker') ||
        el.hasAttribute('data-tw-generated') ||
        el.hasAttribute('data-tw-widget')) {
      return null;
    }
  }
  for (var i = 0; i < node.childNodes.length; i++) {
    final found = _firstText(node.childNodes.item(i)!);
    if (found != null) return found;
  }
  return null;
}
