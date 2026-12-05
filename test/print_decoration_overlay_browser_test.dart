// Browser tests for the print WIDGET decoration overlay
// (`decoration-overlay.ts`, exercised in TS by `decorations.test.ts`
// "print decorations — widgets") and the controller DOM binding that wires
// the overlay + accessibility mirror host (`editor-controller.ts`).
@TestOn('browser')
library;

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/builtin_attrs.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/decoration_overlay.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/print_editor_controller.dart';
import 'package:taleweaver/src/core/print/print_editor_dom_binding.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

web.HTMLElement div() => web.document.createElement('div') as web.HTMLElement;

Position at(BlockId id, int offset) => Position(blockId: id, offset: offset);

PlacedWidget placed(WidgetDecoration w,
        {String? key, double left = 0, double top = 0, double height = 16}) =>
    PlacedWidget(
      key: key ?? w.id,
      widget: w,
      placement: WidgetPlacement(left: left, top: top, height: height),
    );

AttrRegistry _registry() {
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  return reg;
}

void main() {
  final anchor = at(BlockId('b'), 2);

  group('createWidgetOverlay', () {
    late web.HTMLElement container;
    late WidgetOverlay overlay;

    setUp(() {
      container = div();
      web.document.body!.appendChild(container);
      overlay = createWidgetOverlay(container);
    });

    tearDown(() {
      overlay.destroy();
      container.remove();
    });

    test('mounts a pointer-transparent absolute layer', () {
      final layer = container.querySelector('[data-tw-widget-layer]');
      expect(layer == overlay.layer, isTrue);
      expect(overlay.layer.style.position, 'absolute');
      expect(overlay.layer.style.pointerEvents, 'none');
      expect(overlay.layer.style.zIndex, '1');
    });

    test('renders a widget with filtered attrs at its placement', () {
      final w = WidgetDecoration(
        id: 'ghost',
        at: anchor,
        text: 'GHOST',
        cssClass: 'ghost-text  extra',
        style: const DecorationStyle(backgroundColor: 'yellow'),
        attributes: const {
          'data-x': '1',
          'onclick': 'alert(1)',
          'data-tw-deco': 'hijack',
          'style': 'color: red',
          'class': 'evil',
          'bad name': 'x',
        },
      );
      overlay.sync([placed(w, left: 12, top: 34.5, height: 16)]);
      final el =
          container.querySelector('[data-tw-widget][data-tw-deco="ghost"]')
              as web.HTMLElement?;
      expect(el, isNotNull);
      expect(el!.textContent, 'GHOST');
      expect(el.classList.contains('ghost-text'), isTrue);
      expect(el.classList.contains('extra'), isTrue);
      expect(el.classList.contains('evil'), isFalse);
      expect(el.getAttribute('data-x'), '1');
      expect(el.hasAttribute('onclick'), isFalse);
      expect(el.getAttribute('contenteditable'), 'false');
      expect(el.style.color, '');
      expect(el.style.backgroundColor, 'yellow');
      expect(el.style.position, 'absolute');
      expect(el.style.userSelect, 'none');
      expect(el.style.left, '12px');
      expect(el.style.top, '34.5px');
      expect(el.style.height, '16px');
      expect(el.style.lineHeight, '16px');
      expect(el.style.transform, '');
      expect(overlay.elements('ghost').single == el, isTrue);
    });

    test('re-uses an element whose look is unchanged; rebuilds on a new look',
        () {
      final w =
          WidgetDecoration(id: 'w', at: anchor, text: '*', cssClass: 'v1');
      overlay.sync([placed(w, left: 1)]);
      final first = overlay.elements('w').single;
      overlay.sync([
        placed(
            WidgetDecoration(
                id: 'w', at: at(BlockId('b'), 3), text: '*', cssClass: 'v1'),
            left: 9)
      ]);
      expect(overlay.elements('w').single == first, isTrue);
      expect(first.style.left, '9px');
      overlay.sync([
        placed(WidgetDecoration(id: 'w', at: anchor, text: '*', cssClass: 'v2'))
      ]);
      final rebuilt = overlay.elements('w').single;
      expect(rebuilt == first, isFalse);
      expect(first.isConnected, isFalse);
      expect(rebuilt.classList.contains('v2'), isTrue);
    });

    test('a side-before widget ends at the caret', () {
      overlay.sync([
        placed(WidgetDecoration(
            id: 'b', at: anchor, text: '<', side: Assoc.before))
      ]);
      expect(overlay.elements('b').single.style.transform, 'translateX(-100%)');
    });

    test('instances not listed are removed; one element per key', () {
      final w = WidgetDecoration(id: 'hw', at: anchor, text: '*');
      overlay.sync([
        placed(w, key: 'hw\u00000', top: 10),
        placed(w, key: 'hw\u00001', top: 410),
      ]);
      expect(overlay.elements('hw'), hasLength(2));
      expect(container.querySelectorAll('[data-tw-deco="hw"]').length, 2);
      overlay.sync([placed(w, key: 'hw\u00001', top: 410)]);
      expect(overlay.elements('hw'), hasLength(1));
      overlay.sync(const []);
      expect(container.querySelector('[data-tw-widget]'), isNull);
    });

    test('widgetAt resolves a target inside a widget instance', () {
      final w = WidgetDecoration(id: 'w', at: anchor, text: 'hit');
      overlay.sync([placed(w)]);
      final el = overlay.elements('w').single;
      expect(overlay.widgetAt(el)?.widget.id, 'w');
      expect(overlay.widgetAt(el.firstChild)?.el == el, isTrue);
      expect(overlay.widgetAt(container), isNull);
      expect(overlay.widgetAt(null), isNull);
    });

    test('a toDom node replaces the text', () {
      final w = WidgetDecoration(
        id: 'dom',
        at: anchor,
        text: 'fallback',
        toDom: (doc) {
          final b = (doc as web.Document).createElement('b');
          b.textContent = 'node';
          return b;
        },
      );
      overlay.sync([placed(w)]);
      final el = overlay.elements('dom').single;
      expect(el.querySelector('b')?.textContent, 'node');
      expect(el.textContent, 'node');
    });

    test('destroy removes the layer', () {
      overlay.sync([placed(WidgetDecoration(id: 'w', at: anchor, text: '*'))]);
      overlay.destroy();
      expect(container.querySelector('[data-tw-widget-layer]'), isNull);
      expect(overlay.elements('w'), isEmpty);
    });
  });

  group('PrintEditorDomBinding', () {
    late Editor editor;
    late PrintEditorController controller;
    late web.HTMLElement container;
    late BlockId first;
    late BlockId second;

    setUp(() {
      final doc = buildDocumentFromTree(
        const ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
              type: 'paragraph',
              inlineContent: InlineContent([TextItem(text: 'alpha')])),
          LeafBlockNode(
              type: 'paragraph',
              inlineContent: InlineContent([TextItem(text: 'bravo')])),
        ]),
        const <String, ListDef>{},
        createTestAllocator('d'),
      );
      first = getBlock(doc, doc.rootId)!.firstChildId!;
      second = getBlock(doc, first)!.nextSiblingId!;
      editor =
          createEditor(EditorConfig(attrRegistry: _registry()), document: doc);
      controller = PrintEditorController(
        editor: editor,
        layoutDriver: createLayoutDriver(LayoutConfig(
          pageConfig: const PrintLayoutConfig(
            pageSize: PrintPageSize(400, 300),
            margins: PrintPageMargins(top: 20, right: 20, bottom: 20, left: 20),
          ),
          shaper: createMockShaper(8, 16),
          registry: createDefaultComponentRegistry(),
        )),
      );
      container = div();
      web.document.body!.appendChild(container);
    });

    tearDown(() {
      controller.dispose();
      container.remove();
    });

    test('widgets follow the controller; the overlay is always mounted', () {
      final binding =
          PrintEditorDomBinding(controller: controller, container: container);
      expect(binding.mirrorHost, isNull);
      expect(container.querySelector('[data-taleweaver-a11y-mirror]'), isNull);
      controller.setDecorations([
        WidgetDecoration(
            id: 'ghost',
            at: at(second, 2),
            text: 'GHOST',
            attributes: const {'onclick': 'x'}),
      ]);
      final el =
          container.querySelector('[data-tw-deco="ghost"]') as web.HTMLElement?;
      expect(el, isNotNull);
      expect(el!.hasAttribute('onclick'), isFalse);
      final p0 = controller.placeWidgets().single.placement;
      expect(el.style.left, '${p0.left.toInt()}px');

      // Typing before the anchor moves the (re-used) overlay with the text.
      editor.dispatch(SetSelectionAction(
          Span(anchor: at(second, 0), focus: at(second, 0))));
      editor.dispatch(const InsertTextAction('Z'));
      expect(el.isConnected, isTrue);
      final p1 = controller.placeWidgets().single.placement;
      expect(p1.left, p0.left + 8);
      expect(el.style.left, '${p1.left.toInt()}px');
      expect(binding.widgetAt(el.firstChild)?.widget.id, 'ghost');
      expect(binding.widgetViewportRects('ghost'), hasLength(1));

      controller.setDecorations(const []);
      expect(container.querySelector('[data-tw-widget]'), isNull);
      binding.destroy();
      expect(container.querySelector('[data-tw-widget-layer]'), isNull);
    });

    test('the mirror projects the document + selection and routes input', () {
      final binding = PrintEditorDomBinding(
          controller: controller,
          container: container,
          accessibilityMirror: true);
      final mirror = binding.mirrorHost!.element;
      expect(web.document.activeElement == mirror, isTrue);
      expect(mirror.querySelector('[data-block-id="$second"]')?.textContent,
          'bravo');

      // Engine selection → browser selection.
      editor.dispatch(SetSelectionAction(
          Span(anchor: at(second, 1), focus: at(second, 4))));
      expect(web.window.getSelection().toString(), 'rav');

      // beforeinput insertText dispatches INSERT_TEXT; the mirror re-syncs and
      // keeps the edited block's element.
      final blockEl = mirror.querySelector('[data-block-id="$second"]');
      editor.dispatch(SetSelectionAction(
          Span(anchor: at(second, 5), focus: at(second, 5))));
      mirror.dispatchEvent(web.InputEvent(
          'beforeinput',
          web.InputEventInit(
              inputType: 'insertText',
              data: '!',
              bubbles: true,
              cancelable: true)));
      expect(_text(editor, second), 'bravo!');
      expect(
          mirror.querySelector('[data-block-id="$second"]') == blockEl, isTrue);
      expect(blockEl?.textContent, 'bravo!');

      // A browser selection inside the mirror becomes SET_SELECTION.
      final text = mirror
          .querySelector('[data-block-id="$first"] [data-offset-start]')!
          .firstChild!;
      final sel = web.window.getSelection()!;
      sel.removeAllRanges();
      sel.setBaseAndExtent(text, 1, text, 3);
      web.document.dispatchEvent(web.Event('selectionchange'));
      expect(editor.selection, Span(anchor: at(first, 1), focus: at(first, 3)));

      // Copy fills the clipboard from the engine selection.
      final dt = web.DataTransfer();
      final copy = web.ClipboardEvent(
          'copy',
          web.ClipboardEventInit(
              clipboardData: dt, bubbles: true, cancelable: true));
      mirror.dispatchEvent(copy);
      expect(copy.defaultPrevented, isTrue);
      expect(dt.getData('text/plain'), 'lp');

      // Keyboard: Ctrl+A selects all through the print keymap.
      final key = web.KeyboardEvent(
          'keydown',
          web.KeyboardEventInit(
              key: 'a', ctrlKey: true, bubbles: true, cancelable: true));
      mirror.dispatchEvent(key);
      expect(key.defaultPrevented, isTrue);
      expect(isCollapsed(editor.selection), isFalse);

      binding.destroy();
      expect(container.querySelector('[data-taleweaver-a11y-mirror]'), isNull);
    });

    test('mirror sync is deferred while composing', () {
      final binding = PrintEditorDomBinding(
          controller: controller,
          container: container,
          accessibilityMirror: true);
      final mirror = binding.mirrorHost!.element;
      mirror.dispatchEvent(web.CompositionEvent(
          'compositionstart', web.CompositionEventInit(bubbles: true)));
      editor.dispatch(
          SetSelectionAction(Span(anchor: at(first, 5), focus: at(first, 5))));
      editor.dispatch(const InsertTextAction('X'));
      expect(mirror.querySelector('[data-block-id="$first"]')?.textContent,
          'alpha');
      mirror.dispatchEvent(web.CompositionEvent('compositionend',
          web.CompositionEventInit(data: 'é', bubbles: true)));
      expect(_text(editor, first), 'alphaXé');
      expect(mirror.querySelector('[data-block-id="$first"]')?.textContent,
          'alphaXé');
      binding.destroy();
    });
  });
}

String _text(Editor editor, BlockId id) => getBlock(editor.document, id)!
    .inlineContent!
    .items
    .whereType<TextItem>()
    .map((i) => i.text)
    .join();
