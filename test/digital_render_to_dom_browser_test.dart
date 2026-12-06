@TestOn('browser')
library;

// Port of `packages/digital/src/dom-view/render-to-dom.test.ts`.
//
// Run with: dart test -p chrome test/digital_render_to_dom_browser_test.dart

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/digital/render_to_dom.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';

/// The computed style of [style] cascaded on its own (parent = initial) — the
/// Dart analog of TS `{ ...INITIAL_COMPUTED_STYLE, ...overrides }`.
ComputedStyle _computed(Style style) =>
    cascadePass(createElementBox('_', style, const [])).computedStyle!;

TextBox _textBox(String text, {Style? style, String? link}) => TextBox(
      key: 't',
      style: const Style(),
      text: text,
      computedStyle: style == null ? initialComputedStyle : _computed(style),
      link: link,
    );

/// TS `el(...)`: every box is keyed "e"; [style] carries the display and the
/// computed-style overrides.
ElementBox _el(
  Style style, {
  LayoutBoxMetadata? metadata,
  List<RenderNode> children = const [],
}) =>
    ElementBox(
      key: 'e',
      style: const Style(),
      computedStyle: _computed(style),
      metadata: metadata,
      children: children,
    );

ElementBox _listItem(String text, ListMetadata list, [String? marker]) =>
    ElementBox(
      key: 'li-$text',
      style: const Style(),
      computedStyle:
          _computed(Style(display: Display.listItem, markerText: marker)),
      metadata: LayoutBoxMetadata(list: list),
      children: [
        TextBox(
          key: 't-$text',
          style: const Style(),
          text: text,
          computedStyle: initialComputedStyle,
        ),
      ],
    );

web.Node? _render(RenderNode node, {bool stamp = false}) =>
    renderNodeToDom(node, web.document, stampBlockIds: stamp);

web.Element _element(web.Node? node) {
  expect(node, isNotNull);
  expect(node!.nodeType, web.Node.ELEMENT_NODE, reason: 'expected element');
  return node as web.Element;
}

const _block = Style(display: Display.block);

void main() {
  group('renderNodeToDom — TextBox', () {
    test('emits a plain text node for an unstyled run', () {
      final node = _render(_textBox('hello'));
      expect(node?.textContent, 'hello');
    });

    test('HTML-escapes text content (no injection)', () {
      final host = web.document.createElement('div');
      final node = _render(_textBox('<b>x</b>'));
      if (node != null) host.appendChild(node);
      expect(host.innerHTML.toString(), isNot(contains('<b>')));
      expect(host.textContent, '<b>x</b>');
    });

    test('wraps bold in <strong>, italic in <em> (strong outermost)', () {
      final node = _element(_render(_textBox('hi',
          style: const Style(
              fontWeight: FontWeight.bold, fontStyle: FontStyle.italic))));
      expect(node.tagName, 'STRONG');
      expect(node.querySelector('em'), isNotNull);
      expect(node.textContent, 'hi');
    });

    test('wraps a link in <a href> and sanitizes a dangerous scheme', () {
      final ok = _render(_textBox('site', link: 'https://example.com'));
      expect(ok!.instanceOfString('HTMLAnchorElement'), isTrue);
      expect((ok as web.Element).getAttribute('href'), 'https://example.com');

      final bad = _render(_textBox('x', link: 'javascript:alert(1)'));
      expect(bad!.instanceOfString('HTMLAnchorElement'), isFalse);
      expect(bad.textContent, 'x');
    });
  });

  group('renderNodeToDom — ElementBox', () {
    test('maps headingLevel metadata to <h_>', () {
      final node = _element(_render(
          _el(_block, metadata: const LayoutBoxMetadata(headingLevel: 2))));
      expect(node.tagName, 'H2');
    });

    test('maps horizontalLine metadata to <hr>', () {
      final node = _element(_render(_el(_block,
          metadata: const LayoutBoxMetadata(horizontalLine: true))));
      expect(node.tagName, 'HR');
    });

    test('maps image metadata to <img src width height alt>', () {
      final node = _render(_el(_block,
          metadata: const LayoutBoxMetadata(
              image: ImageMetadata(
                  src: '/a.png', width: 10, height: 20, alt: 'cat'))));
      expect(node!.instanceOfString('HTMLImageElement'), isTrue);
      final img = node as web.Element;
      expect(img.getAttribute('src'), '/a.png');
      expect(img.getAttribute('alt'), 'cat');
      expect(img.getAttribute('width'), '10');
      expect(img.getAttribute('height'), '20');
    });

    test('unwraps a display:contents section (emits children only)', () {
      // DART DIVERGENCE: a `blockType: "section"` box is deliberately NOT
      // unwrapped by the Dart digital renderer — it becomes a keyed
      // `<section data-tw-section>` principal box (a browser page-break and
      // CSS-columns boundary the Word shell and section/break-mark tests rely
      // on). Its children are still emitted inside it unchanged.
      final child = _el(_block);
      final node = _render(_el(const Style(display: Display.contents),
          metadata: const LayoutBoxMetadata(blockType: 'section'),
          children: [child]));
      final host = web.document.createElement('main');
      if (node != null) host.appendChild(node);
      expect(host.children.length, 1);
      expect(host.children.item(0)?.tagName, 'SECTION');
      final section = host.children.item(0)!;
      expect(section.children.length, 1);
      expect(section.children.item(0)?.tagName, 'DIV');

      // The TS unwrap contract still holds for a plain display:contents box.
      final plain = _render(
          _el(const Style(display: Display.contents), children: [child]));
      final plainHost = web.document.createElement('main');
      if (plain != null) plainHost.appendChild(plain);
      expect(plainHost.children.length, 1);
      expect(plainHost.children.item(0)?.tagName, 'DIV');
    });

    test('maps a generic block to <div> with non-default inline style', () {
      final node = _element(
          _render(_el(const Style(display: Display.block, color: 'red'))));
      expect(node.tagName, 'DIV');
      expect(node.getAttribute('style'), contains('color: red'));
    });

    test('skips display:none', () {
      expect(_render(_el(const Style(display: Display.none))), isNull);
    });

    test('maps a bare list-item to <li> (grouping is a later task)', () {
      final node =
          _element(_render(_el(const Style(display: Display.listItem))));
      expect(node.tagName, 'LI');
    });

    test('recurses children (paragraph wrapping a text run)', () {
      final text = TextBox(
          key: 't',
          style: const Style(),
          text: 'hi',
          computedStyle: initialComputedStyle);
      final node = _render(_el(_block, children: [text]));
      expect(node?.textContent, 'hi');
    });

    test(
        'pads an EMPTY block (empty line) with a filler <br> so it has a '
        'visible line box', () {
      // An empty paragraph renders as <div></div>, which a browser gives no
      // line box → zero height → the blank line is invisible and the caret
      // can't land in it. A marked filler <br> restores the line box (the
      // digital analog of the canvas path's empty-line strut).
      final node = _element(_render(_el(_block)));
      final br = node.querySelector('br');
      expect(br, isNotNull, reason: 'expected filler <br>');
      expect(br!.hasAttribute('data-tw-empty-line'), isTrue);
    });

    test('pads an empty heading and an empty list-item too', () {
      final h = _element(_render(
          _el(_block, metadata: const LayoutBoxMetadata(headingLevel: 2))));
      expect(h.querySelector('br[data-tw-empty-line]'), isNotNull);
      final li = _element(_render(_el(const Style(display: Display.listItem))));
      expect(li.querySelector('br[data-tw-empty-line]'), isNotNull);
    });

    test(
        'does NOT pad a non-empty block, nor a structural container '
        '(table/row)', () {
      final text = TextBox(
          key: 't',
          style: const Style(),
          text: 'hi',
          computedStyle: initialComputedStyle);
      final filled = _element(_render(_el(_block, children: [text])));
      expect(filled.querySelector('br'), isNull);
      final table = _element(_render(_el(const Style(display: Display.table))));
      expect(table.querySelector('br'), isNull);
      final row =
          _element(_render(_el(const Style(display: Display.tableRow))));
      expect(row.querySelector('br'), isNull);
    });

    test(
        'pads a block whose only child is an EMPTY styled span (the real '
        'empty-paragraph render)', () {
      // An empty paragraph renders as <div><span style="…"></span></div> (the
      // span carries the cascaded white-space) — still no line box. The
      // filler replaces the empty span.
      final emptyStyledRun = TextBox(
        key: 't',
        style: const Style(),
        text: '',
        computedStyle:
            _computed(const Style(whiteSpace: WhiteSpace.breakSpaces)),
      );
      final node = _element(_render(_el(_block, children: [emptyStyledRun])));
      expect(node.querySelector('br[data-tw-empty-line]'), isNotNull);
      // The empty styled span was dropped.
      expect(node.querySelector('span'), isNull);
      // Exactly the filler → bridge "filler-only" check stays trivial.
      expect(node.childNodes.length, 1);
    });

    test(
        'does NOT pad (or wipe) a CONTAINER block that wraps a nested block '
        '(data-block-id child)', () {
      // A table-cell wrapping an empty paragraph: textContent is "" but it is
      // NOT an empty line — its real block child must survive (the inner
      // empty paragraph gets the filler instead).
      final innerEmptyPara = _el(_block); // an empty leaf paragraph
      final cell = _element(_render(
          _el(const Style(display: Display.tableCell),
              children: [innerEmptyPara]),
          stamp: true));
      // The nested block was NOT wiped.
      expect(cell.querySelector('[data-block-id]'), isNotNull);
      // The cell itself is not padded.
      expect(cell.querySelector(':scope > br'), isNull);
      // The inner para is.
      expect(cell.querySelector('[data-block-id] > br[data-tw-empty-line]'),
          isNotNull);
    });

    test(
        'does NOT pad a block whose only content is an inline embed '
        '(replaced box)', () {
      final embed = _el(const Style(display: Display.inlineBlock),
          metadata: const LayoutBoxMetadata(embedType: 'footnote-anchor'));
      final node =
          _element(_render(_el(_block, children: [embed]), stamp: true));
      expect(node.querySelector('br'), isNull);
    });

    // Dart-only addition (not in render-to-dom.test.ts): the DOM half of TS
    // render-document's "an empty paragraph's line takes its ¶ character
    // props" — the filler <br> takes the strut run's character declarations
    // that its block does not already carry (`characterCss`).
    test("the filler <br> takes the empty strut run's character props", () {
      final strut = TextBox(
        key: 't',
        style: const Style(),
        text: '',
        computedStyle: _computed(
            const Style(fontSize: Length.px(40), whiteSpace: WhiteSpace.pre)),
      );
      final node = _element(_render(_el(_block, children: [strut])));
      final br = node.querySelector('br[data-tw-empty-line]');
      expect(br?.getAttribute('style'), contains('font-size: 40px'));
      // Only character declarations: white-space is a block/line prop.
      expect(br?.getAttribute('style'), isNot(contains('white-space')));

      final plain = _element(_render(_el(_block)));
      expect(
          plain.querySelector('br[data-tw-empty-line]')?.hasAttribute('style'),
          isFalse);
    });
  });

  group('renderNodeToDom — list grouping', () {
    const l1Bullet = ListMetadata(level: 0, listId: 'L1', ordered: false);
    const l1Ordered = ListMetadata(level: 0, listId: 'L1', ordered: true);

    test('groups consecutive bullet items under one <ul>', () {
      final root = _el(_block, children: [
        _listItem('a', l1Bullet),
        _listItem('b', l1Bullet),
      ]);
      final node = _element(_render(root));
      final uls = node.querySelectorAll('ul');
      expect(uls.length, 1);
      expect((uls.item(0)! as web.Element).querySelectorAll('li').length, 2);
    });

    test('uses <ol> for ordered items', () {
      final root = _el(_block, children: [_listItem('1', l1Ordered)]);
      final node = _element(_render(root));
      expect(node.querySelector('ol'), isNotNull);
      expect(node.querySelector('ul'), isNull);
    });

    test(
        'renders the engine markerText (NOT a native <li value>); '
        'ordinal/format come from markerText', () {
      // The engine resolves the marker string (start-at/restart already baked
      // in, e.g. "5." / "6.") and digital renders it explicitly — it does NOT
      // lean on the browser's native <ol> numbering.
      final root = _el(_block, children: [
        _listItem('e', l1Ordered, '5.'),
        _listItem('f', l1Ordered, '6.'),
      ]);
      final node = _element(_render(root));
      final markers = node.querySelectorAll('li > [data-tw-marker]');
      expect(markers.item(0)?.textContent, '5.');
      expect(markers.item(1)?.textContent, '6.');
      // No reliance on native numbering — the <li> carries no `value`
      // attribute.
      expect(node.querySelector('li')?.hasAttribute('value'), isFalse);
    });

    test(
        "an EMPTY list-item's marker is pinned to the item top, not the "
        "filler's next line (user bug)", () {
      // Empty list-item: a <br data-tw-empty-line> filler is inserted, and the
      // absolutely-positioned marker is appended AFTER it (marker-last keeps
      // the marker glyph out of the emptiness check). Without an explicit
      // block-start the marker would fall to its STATIC position — the line
      // after the <br> — so the bullet showed on the next line until content
      // was typed. It must be pinned to the item's top.
      final root = _el(_block, children: [_listItem('', l1Bullet, '•')]);
      final node = _element(_render(root));
      final li = node.querySelector('li');
      // Filler still present.
      expect(li?.querySelector('br[data-tw-empty-line]'), isNotNull);
      final marker = li?.querySelector('[data-tw-marker]');
      expect(marker, isNotNull, reason: 'marker');
      expect(marker!.getAttribute('style'), contains('inset-block-start: 0'));
    });

    test(
        'renders the bullet glyph from markerText and resets native list '
        'furniture (the user bug)', () {
      final root = _el(_block, children: [_listItem('a', l1Bullet, '•')]);
      final node = _element(_render(root));
      final ul = node.querySelector('ul');
      // Native list furniture reset → engine owns the indent + marker; robust
      // to host CSS.
      expect(ul?.getAttribute('style'), contains('list-style: none'));
      expect(ul?.getAttribute('style'), contains('padding: 0'));
      final marker = node.querySelector('li > [data-tw-marker]');
      expect(marker?.textContent, '•');
      // The marker is generated content: not editable, so the caret/offset
      // machinery skips it.
      expect(marker?.getAttribute('contenteditable'), 'false');
    });

    test("nests a deeper level inside the current item's list", () {
      final root = _el(_block, children: [
        _listItem('a', l1Bullet),
        _listItem(
            'a.1', const ListMetadata(level: 1, listId: 'L1', ordered: false)),
        _listItem('b', l1Bullet),
      ]);
      final node = _element(_render(root));
      final topUl = node.querySelector('ul');
      expect(topUl?.querySelector('ul'), isNotNull);
      expect(node.querySelectorAll('li').length, 3);
    });

    test('starts a SEPARATE list when listId changes at the same level (#425)',
        () {
      final root = _el(_block, children: [
        _listItem('a', l1Ordered),
        _listItem(
            'b', const ListMetadata(level: 0, listId: 'L2', ordered: true)),
      ]);
      final node = _element(_render(root));
      expect(node.querySelectorAll('ol').length, 2);
    });

    test('ends the list run at a non-list child (plain block after a list)',
        () {
      final root = _el(_block, children: [
        _listItem('a', l1Bullet),
        _el(const Style(display: Display.block, color: 'red')),
        _listItem('b', l1Bullet),
      ]);
      final node = _element(_render(root));
      // Two separate <ul>s (the plain block breaks the run), one <div>
      // between.
      expect(node.querySelectorAll('ul').length, 2);
      expect(node.querySelectorAll(':scope > div').length, 1);
    });

    test(
        "applies the list-item's cascaded block style to its <li>, and "
        "renders the engine's lower-alpha marker", () {
      final t = TextBox(
          key: 't',
          style: const Style(),
          text: 'x',
          computedStyle: initialComputedStyle);
      final item = ElementBox(
        key: 'li-x',
        style: const Style(),
        // The numbering service resolved this item's marker to "c."
        // (lower-alpha, ordinal 3); the browser's native list-style-type is
        // irrelevant (suppressed by the `list-style: none` reset).
        computedStyle: _computed(const Style(
            display: Display.listItem,
            textAlign: TextAlign.center,
            markerText: 'c.')),
        metadata: const LayoutBoxMetadata(list: l1Ordered),
        children: [t],
      );
      final root = _el(_block, children: [item]);
      final node = _element(_render(root));
      final li = node.querySelector('li');
      expect(li, isNotNull, reason: 'li');
      expect(li!.getAttribute('style'), contains('text-align: center'));
      // The document's list FORMAT reaches the view through the
      // engine-rendered markerText, NOT the browser's native list-style-type
      // (which the reset suppresses).
      expect(li.querySelector('[data-tw-marker]')?.textContent, 'c.');
    });

    test(
        'nests a non-contiguous level jump under the deepest open item, not '
        'at root (Finding 2)', () {
      final root = _el(_block, children: [
        _listItem('a', l1Bullet),
        _listItem('a.deep',
            const ListMetadata(level: 2, listId: 'L1', ordered: false)),
      ]);
      final node = _element(_render(root));
      // The deeper list must be nested inside the top <ul> (not a second
      // root-level sibling).
      expect(node.querySelectorAll(':scope > ul').length, 1);
      final topUl = node.querySelector('ul');
      expect(topUl?.querySelector('ul'), isNotNull);
      expect(node.querySelectorAll('li').length, 2);
    });
  });

  group('renderNodeToDom — data-block-id stamping (digital, 2a)', () {
    test('stamps data-block-id on a block-level div when stamp=true', () {
      final node = _element(_render(_el(_block), stamp: true));
      // _el() keys every box "e".
      expect(node.getAttribute('data-block-id'), 'e');
    });

    test(
        'does NOT stamp data-block-id when stamp is omitted (read-only/print '
        'default)', () {
      final node = _element(_render(_el(_block)));
      expect(node.hasAttribute('data-block-id'), isFalse);
    });

    test('stamps a heading and a list-item block element', () {
      final h = _element(_render(
          _el(_block, metadata: const LayoutBoxMetadata(headingLevel: 2)),
          stamp: true));
      expect(h.getAttribute('data-block-id'), 'e');
      final liParent = _el(_block, children: [
        _el(const Style(display: Display.listItem),
            metadata: const LayoutBoxMetadata(
                list: ListMetadata(level: 0, listId: 'L1', ordered: false))),
      ]);
      final ul = _element(_render(liParent, stamp: true));
      final li = ul.querySelector('li');
      expect(li, isNotNull, reason: 'li');
      expect(li!.getAttribute('data-block-id'), 'e');
    });

    test(
        'does NOT stamp the inner display:block box of an inline-image embed '
        '(F6 — composite key)', () {
      // Mirror render-core's inline-image shape: an OUTER inline-block embed
      // box (embedType present) wrapping an INNER display:block image box
      // whose key is the COMPOSITE `${blockId}/inline/${i}/0`. A naive
      // display proxy would stamp data-block-id on the inner block box and
      // corrupt every offset in that block. With F6 option (a) (stamp forced
      // false under any inline ancestor), NEITHER the outer embed NOR the
      // inner image box gets data-block-id.
      final blockWithInlineImage = _el(_block, children: [
        _el(
          const Style(display: Display.inlineBlock),
          metadata: const LayoutBoxMetadata(embedType: 'inline-image'),
          children: [
            _el(_block,
                metadata: const LayoutBoxMetadata(
                    image:
                        ImageMetadata(src: 'x', width: 4, height: 4, alt: ''))),
          ],
        ),
      ]);
      final div = _element(_render(blockWithInlineImage, stamp: true));
      // The block itself is stamped…
      expect(div.getAttribute('data-block-id'), 'e');
      // …but NOTHING inside the inline-image embed is stamped with
      // data-block-id (querySelectorAll searches DESCENDANTS only).
      expect(div.querySelectorAll('[data-block-id]').length, 0);
      final img = div.querySelector('img');
      expect(img, isNotNull, reason: 'inner img');
      expect(img!.hasAttribute('data-block-id'), isFalse);
    });
  });

  group('renderNodeToDom — data-inline-embed stamping (digital, 2a)', () {
    test(
        'stamps data-inline-embed on an inline-embed box (embedType present) '
        'and NOT data-block-id', () {
      final embed = _el(const Style(display: Display.inlineBlock),
          metadata: const LayoutBoxMetadata(
              embedType: 'footnote-anchor', contentBlockId: 'fn1'));
      final node = _element(_render(embed, stamp: true));
      expect(node.hasAttribute('data-inline-embed'), isTrue);
      expect(node.hasAttribute('data-block-id'), isFalse);
    });

    test(
        'does NOT stamp data-inline-embed on a plain inline-block (no '
        'embedType)', () {
      final node = _element(
          _render(_el(const Style(display: Display.inlineBlock)), stamp: true));
      expect(node.hasAttribute('data-inline-embed'), isFalse);
    });
  });
}
