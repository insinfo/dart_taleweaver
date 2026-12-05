@TestOn('browser')
library;

// Port of `packages/digital/src/dom-view/cell-clip.test.ts`.
//
// The ¶ glyph / selected-¶ indicator inside a table cell is clipped at the
// cell's border box. Chrome has real layout, so the formula tests stub only
// the anchor / cell rects (as the TS test does) and the trigger tests drive a
// real ResizeObserver and a synthetic `loadingdone` on `document.fonts`.

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/digital/cell_clip.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host.dart';
import 'package:taleweaver/src/core/digital/render_to_dom.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/state.dart';

web.DOMRect _rect(num left, num top, num width, num height) =>
    web.DOMRect(left, top, width, height);

/// Shadows [el]'s `getBoundingClientRect` with a fixed [rect].
void _stubRect(web.Element el, web.DOMRect rect) {
  (el as JSObject)['getBoundingClientRect'] = (() => rect).toJS;
}

web.HTMLElement _glyphOf(web.HTMLElement anchor) =>
    anchor.firstElementChild! as web.HTMLElement;

String _maxInline(web.HTMLElement glyph) =>
    glyph.style.getPropertyValue('max-inline-size');

/// A `<td>` holding a block with an end anchor; the anchor / cell rects and
/// the glyph's writing mode stubbed.
web.HTMLElement _cellGlyph(
  web.DOMRect anchorRect,
  web.DOMRect cellRect,
  String writingMode,
  String direction,
) {
  final td = web.document.createElement('td');
  final block = web.document.createElement('div');
  final anchor = createEndAnchor(
      web.document, 'tw-break-mark', 'tw-break-mark-glyph', '¶', '');
  block.appendChild(anchor);
  td.appendChild(block);
  web.document.body!.replaceChildren(td);
  _stubRect(anchor, anchorRect);
  _stubRect(td, cellRect);
  final glyph = _glyphOf(anchor);
  glyph.style.setProperty('writing-mode', writingMode);
  glyph.style.setProperty('direction', direction);
  clipGlyph(anchor, web.window);
  return glyph;
}

Future<void> _frame() {
  final done = Completer<void>();
  web.window.requestAnimationFrame(((double _) => done.complete()).toJS);
  return done.future;
}

/// Waits until [condition] holds (ResizeObserver delivers after layout).
Future<void> _until(bool Function() condition, {int frames = 30}) async {
  for (var i = 0; i < frames && !condition(); i++) {
    await _frame();
  }
}

/// Lets several frames pass so any pending ResizeObserver callback runs.
Future<void> _settle() async {
  for (var i = 0; i < 3; i++) {
    await _frame();
  }
}

/// A real table cell holding a block with an end anchor; rects are stubbed so
/// the expected clip is exact.
({web.HTMLElement td, web.HTMLElement block, web.HTMLElement anchor})
    _mountedCell({bool inCell = true}) {
  final table = web.document.createElement('table');
  final tr = web.document.createElement('tr');
  final td = web.document.createElement('td') as web.HTMLElement;
  final block = web.document.createElement('div') as web.HTMLElement;
  block.setAttribute('data-block-id', 'b1');
  block.style.setProperty('width', '100px');
  block.appendChild(web.document.createTextNode('cell'));
  final anchor = createEndAnchor(
      web.document, 'tw-selected-mark', 'tw-selected-mark-glyph', '¶', '');
  block.appendChild(anchor);
  if (inCell) {
    td.appendChild(block);
    tr.appendChild(td);
    table.appendChild(tr);
    web.document.body!.replaceChildren(table);
  } else {
    web.document.body!.replaceChildren(block);
  }
  _stubRect(anchor, _rect(95, 0, 0, 16));
  _stubRect(td, _rect(0, 0, 100, 20));
  return (td: td, block: block, anchor: anchor);
}

void main() {
  tearDown(() => web.document.body!.textContent = '');

  group(
      'cell clip formula: max-inline-size = '
      'max(0, cell inline end − anchor inline start)', () {
    test("LTR: rightwards to the cell's right edge", () {
      final g = _cellGlyph(
          _rect(180, 10, 0, 16), _rect(0, 0, 200, 40), 'horizontal-tb', 'ltr');
      expect(_maxInline(g), '20px');
      expect(g.style.getPropertyValue('overflow'), 'clip');
    });

    test("RTL: leftwards to the cell's left edge", () {
      final g = _cellGlyph(
          _rect(14, 10, 0, 16), _rect(8, 0, 200, 40), 'horizontal-tb', 'rtl');
      expect(_maxInline(g), '6px');
    });

    test("vertical-rl: downwards to the cell's bottom edge; never negative",
        () {
      expect(
          _maxInline(_cellGlyph(_rect(50, 70, 16, 0), _rect(0, 0, 100, 90),
              'vertical-rl', 'ltr')),
          '20px');
      expect(
          _maxInline(_cellGlyph(_rect(50, 95, 16, 0), _rect(0, 0, 100, 90),
              'vertical-rl', 'ltr')),
          '0px');
    });

    test("vertical-rl + RTL: upwards to the cell's top edge; never negative",
        () {
      expect(
          _maxInline(_cellGlyph(_rect(50, 30, 16, 0), _rect(0, 10, 100, 90),
              'vertical-rl', 'rtl')),
          '20px');
      expect(
          _maxInline(_cellGlyph(_rect(50, 5, 16, 0), _rect(0, 10, 100, 90),
              'vertical-rl', 'rtl')),
          '0px');
    });

    test('fractional room is written as-is; outside a cell is a no-op', () {
      expect(
          _maxInline(_cellGlyph(_rect(180.5, 0, 0, 16), _rect(0, 0, 200, 40),
              'horizontal-tb', 'ltr')),
          '19.5px');
      final block = web.document.createElement('div');
      final anchor = createEndAnchor(web.document, 'a', 'g', '¶', '');
      block.appendChild(anchor);
      web.document.body!.replaceChildren(block);
      clipGlyph(anchor, web.window);
      expect(_maxInline(_glyphOf(anchor)), '');
    });

    test('real layout: the clip ends exactly at the cell border box', () {
      final table = web.document.createElement('table') as web.HTMLElement;
      table.setAttribute('style', 'border-spacing: 0');
      final tr = web.document.createElement('tr');
      final td = web.document.createElement('td') as web.HTMLElement;
      td.setAttribute('style', 'padding: 0 0 0 30px; width: 50px; border: 0');
      final block = web.document.createElement('div');
      final anchor = createEndAnchor(web.document, 'a', 'g', '¶¶¶¶¶¶¶¶', '');
      block.appendChild(anchor);
      td.appendChild(block);
      tr.appendChild(td);
      table.appendChild(tr);
      web.document.body!.replaceChildren(table);
      clipGlyph(anchor, web.window);
      final glyph = _glyphOf(anchor);
      final c = td.getBoundingClientRect();
      final a = anchor.getBoundingClientRect();
      expect(double.parse(_maxInline(glyph).replaceAll('px', '')),
          closeTo(c.right - a.left, 0.01));
      expect(glyph.getBoundingClientRect().right, closeTo(c.right, 0.5));
    });
  });

  group(
      'cell clip triggers (ResizeObserver on blocks hosting a glyph in a '
      '<td>, fonts loadingdone)', () {
    test(
        'a glyph in a cell is observed and measured; a font load re-observes; '
        'disconnect stops both', () async {
      final cell = _mountedCell();
      final clip = createCellClip(web.document, (_) => true);
      addTearDown(clip.disconnect);
      final glyph = _glyphOf(cell.anchor);
      clip.watch(cell.block);
      await _until(() => _maxInline(glyph).isNotEmpty);
      expect(_maxInline(glyph), '5px'); // the initial callback
      expect(glyph.style.getPropertyValue('overflow'), 'clip');

      glyph.style.removeProperty('max-inline-size');
      web.document.fonts.dispatchEvent(web.Event('loadingdone'));
      await _until(() => _maxInline(glyph).isNotEmpty);
      expect(_maxInline(glyph), '5px'); // re-observed → measured again

      // The cell edge moved: a block resize re-measures.
      _stubRect(cell.td, _rect(0, 0, 120, 20));
      cell.block.style.setProperty('width', '110px');
      await _until(() => _maxInline(glyph) == '25px');
      expect(_maxInline(glyph), '25px');

      clip.disconnect();
      glyph.style.removeProperty('max-inline-size');
      web.document.fonts.dispatchEvent(web.Event('loadingdone'));
      cell.block.style.setProperty('width', '90px');
      await _settle();
      expect(_maxInline(glyph), '');
    });

    test('a stale (no longer mounted) element is dropped, not measured',
        () async {
      final cell = _mountedCell();
      var mounted = true;
      final clip = createCellClip(web.document, (_) => mounted);
      addTearDown(clip.disconnect);
      final glyph = _glyphOf(cell.anchor);
      clip.watch(cell.block);
      await _until(() => _maxInline(glyph).isNotEmpty);
      expect(_maxInline(glyph), '5px');

      mounted = false;
      glyph.style.removeProperty('max-inline-size');
      cell.block.style.setProperty('width', '90px');
      await _settle();
      expect(_maxInline(glyph), '');

      // Unobserved: a later resize or font load never reaches it again even
      // if it would count as mounted.
      mounted = true;
      cell.block.style.setProperty('width', '80px');
      web.document.fonts.dispatchEvent(web.Event('loadingdone'));
      await _settle();
      expect(_maxInline(glyph), '');
    });

    test('blocks outside a cell or without an end anchor are not observed',
        () async {
      final outside = _mountedCell(inCell: false);
      final clip = createCellClip(web.document, (_) => true);
      addTearDown(clip.disconnect);
      clip.watch(outside.block);
      await _settle();
      expect(_maxInline(_glyphOf(outside.anchor)), '');

      final noAnchor = _mountedCell();
      final glyph = _glyphOf(noAnchor.anchor);
      noAnchor.anchor.removeAttribute(endAnchorAttr);
      clip.watch(noAnchor.block);
      await _settle();
      expect(_maxInline(glyph), '');
    });

    test('no ResizeObserver (no layout): a no-op clip', () async {
      final global = globalContext;
      final saved = global['ResizeObserver'];
      global.delete('ResizeObserver'.toJS);
      late final CellClip clip;
      try {
        expect(global.has('ResizeObserver'), isFalse);
        clip = createCellClip(web.document, (_) => true);
      } finally {
        global['ResizeObserver'] = saved;
      }
      final cell = _mountedCell();
      clip.watch(cell.block);
      web.document.fonts.dispatchEvent(web.Event('loadingdone'));
      await _settle();
      expect(_maxInline(_glyphOf(cell.anchor)), '');
      clip.disconnect();
    });

    test(
        'a selected ¶ in a cell is observed and measured through the host; a '
        're-render re-measures; a font load re-observes; destroy disconnects',
        () async {
      final container = web.document.createElement('div') as web.HTMLElement;
      web.document.body!.appendChild(container);
      final host = DigitalEditorHost.mount(container);
      var destroyed = false;
      addTearDown(() {
        if (!destroyed) host.destroy();
        container.remove();
      });
      host.dispatch(const InsertTableAction(1, 2));
      expect(container.querySelectorAll('td').length, 2);
      final state = host.editorState.state;
      final cells = [
        for (final b in iterateLeafBlocksInDocumentOrder(state))
          if (b.inlineContent != null &&
              b.parentId != null &&
              getBlock(state, b.parentId!)?.type == 'table-cell')
            b.id,
      ];
      expect(cells, hasLength(greaterThanOrEqualTo(2)));
      final c1 = cells[0], c2 = cells[1];
      web.HTMLElement el(BlockId id) =>
          container.querySelector('[data-block-id="${id.value}"]')!
              as web.HTMLElement;
      for (final id in [c1, c2]) {
        host.dispatch(SetSelectionAction(Selection(
          anchor: Position(blockId: id, offset: 0),
          focus: Position(blockId: id, offset: 0),
        )));
        host.dispatch(const InsertTextAction('cell'));
      }
      // No glyph in a cell yet.
      expect(container.querySelector('[$endAnchorAttr]'), isNull);

      host.dispatch(SetSelectionAction(Selection(
        anchor: Position(blockId: c1, offset: 0),
        focus: Position(blockId: c2, offset: 0),
      )));
      expect(host.selectedParagraphIds, {c1});
      web.HTMLElement anchor() =>
          el(c1).querySelector('.tw-selected-mark')! as web.HTMLElement;
      void stub() {
        _stubRect(anchor(), _rect(95, 0, 0, 16));
        _stubRect(el(c1).closest('td')!, _rect(0, 0, 100, 20));
      }

      stub();
      await _until(() => _maxInline(_glyphOf(anchor())).isNotEmpty);
      expect(_maxInline(_glyphOf(anchor())), '5px'); // the initial callback
      expect(_glyphOf(anchor()).style.getPropertyValue('overflow'), 'clip');

      // A font load re-observes the block: measured again.
      _glyphOf(anchor()).style.removeProperty('max-inline-size');
      web.document.fonts.dispatchEvent(web.Event('loadingdone'));
      await _until(() => _maxInline(_glyphOf(anchor())).isNotEmpty);
      expect(_maxInline(_glyphOf(anchor())), '5px');

      // A document change re-renders the cell paragraph: the redrawn
      // indicator is a fresh anchor, watched and measured again.
      final before = anchor();
      host.dispatch(const ToggleStyleAction('bold'));
      expect(el(c1).querySelector('strong'), isNotNull);
      expect(host.selectedParagraphIds, {c1});
      expect(anchor().isSameNode(before), isFalse);
      stub();
      await _until(() => _maxInline(_glyphOf(anchor())).isNotEmpty);
      expect(_maxInline(_glyphOf(anchor())), '5px');

      // Destroy disconnects: a later font load measures nothing.
      final glyph = _glyphOf(anchor());
      glyph.style.removeProperty('max-inline-size');
      host.destroy();
      destroyed = true;
      web.document.fonts.dispatchEvent(web.Event('loadingdone'));
      await _settle();
      expect(_maxInline(glyph), '');
      expect(host.isDestroyed, isTrue);
    });
  });
}
