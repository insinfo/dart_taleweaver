// VM tests for the pure halves of the print accessibility mirror
// (`dom-mirror-cache.test.ts` keys + fingerprint) and the widget overlay
// (`decoration-overlay.ts`: reserved attrs, engine CSS, look equality), plus
// the controller's widget placement (`decorations.test.ts` widgets).
import 'package:taleweaver/src/core/accessibility/accessibility.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/builtin_attrs.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/cursor/hit_test.dart';
import 'package:taleweaver/src/core/print/decoration_overlay_model.dart';
import 'package:taleweaver/src/core/print/dom_mirror_fingerprint.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/print_editor_controller.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

BlockId bid(String s) => BlockId(s);

AccessibilityTextRun run(
  String text,
  int start, {
  List<String>? emphasis,
  String? link,
  String? suggestion,
  bool inComment = false,
  BlockId? noteref,
  String? fieldKind,
  String? fieldKey,
  String? imageAlt,
}) =>
    AccessibilityTextRun(
      text: text,
      sourceOffsetStart: start,
      sourceOffsetEnd: start + text.length,
      emphasis: emphasis,
      link: link,
      suggestion: suggestion,
      inComment: inComment,
      noteref: noteref,
      fieldKind: fieldKind,
      fieldKey: fieldKey,
      imageAlt: imageAlt,
    );

AccessibilityNode para(String id, List<AccessibilityTextRun> text) =>
    AccessibilityNode(
      role: AccessibilityRole.paragraph,
      sourceBlockId: bid(id),
      children: const [],
      text: text,
    );

AccessibilityNode heading(String id, int level, String text) =>
    AccessibilityNode(
      role: AccessibilityRole.heading,
      sourceBlockId: bid(id),
      level: level,
      children: const [],
      text: [run(text, 0)],
    );

AttrRegistry _registry() {
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  return reg;
}

void main() {
  group('dom-mirror-cache keys + fingerprint', () {
    test('keys a block node by its sourceBlockId', () {
      expect(reconcileKey(para('p1', [run('x', 0)]), {}), 'p1');
    });

    test('keys synthetic nodes by role + per-call ordinal', () {
      final ord = <String, int>{};
      const list = AccessibilityNode(
          role: AccessibilityRole.list, sourceBlockId: null, children: []);
      const footnote = AccessibilityNode(
          role: AccessibilityRole.footnote, sourceBlockId: null, children: []);
      expect(reconcileKey(list, ord), '#list:0');
      expect(reconcileKey(list, ord), '#list:1');
      expect(reconcileKey(footnote, ord), '#doc-footnote:0');
    });

    test('fingerprint differs when run text changes, same when unchanged', () {
      expect(selfFingerprint(para('p1', [run('hello', 0)])),
          selfFingerprint(para('p1', [run('hello', 0)])));
      expect(selfFingerprint(para('p1', [run('hello', 0)])),
          isNot(selfFingerprint(para('p1', [run('help', 0)]))));
    });

    test('fingerprint captures every rendered run field', () {
      final fps = [
        para('p1', [run('x', 0)]),
        para('p1', [
          run('x', 0, emphasis: ['bold'])
        ]),
        para('p1', [run('x', 0, link: 'https://a')]),
        para('p1', [run('x', 0, suggestion: 'insertion')]),
        para('p1', [run('x', 0, inComment: true)]),
        para('p1', [run('x', 0, noteref: bid('fn0'))]),
        para('p1', [run('x', 0, imageAlt: 'cat')]),
        para('p1', [run('x', 0, link: '')]),
      ].map(selfFingerprint).toList();
      expect(fps.toSet().length, fps.length); // all distinct

      // A page-field run: the fingerprint MUST change when the resolved text
      // changes ("" → "3") — how a page-count update re-syncs a reused node.
      final field = run('', 5, fieldKind: 'page-count', fieldKey: 'b/inline/1');
      final resolved =
          run('3', 5, fieldKind: 'page-count', fieldKey: 'b/inline/1');
      expect(selfFingerprint(para('p1', [run('Page ', 0), field])),
          isNot(selfFingerprint(para('p1', [run('Page ', 0), resolved]))));
    });

    test('fingerprint mirrors the DOM inComment handling (false ≡ absent)', () {
      final base = para('p1', [run('x', 0)]);
      final t = para('p1', [run('x', 0, inComment: true)]);
      final f = para('p1', [run('x', 0, inComment: false)]);
      expect(selfFingerprint(t), isNot(selfFingerprint(base)));
      expect(selfFingerprint(t), isNot(selfFingerprint(f)));
      expect(selfFingerprint(f), selfFingerprint(base));
    });

    test('fingerprint captures level + listOrdered + name + listOrdinal', () {
      expect(selfFingerprint(heading('h', 2, 'x')),
          isNot(selfFingerprint(heading('h', 3, 'x'))));
      const ol = AccessibilityNode(
          role: AccessibilityRole.list,
          sourceBlockId: null,
          listOrdered: true,
          children: []);
      const ul = AccessibilityNode(
          role: AccessibilityRole.list,
          sourceBlockId: null,
          listOrdered: false,
          children: []);
      expect(selfFingerprint(ol), isNot(selfFingerprint(ul)));
      final img1 = AccessibilityNode(
          role: AccessibilityRole.image,
          sourceBlockId: bid('i'),
          name: 'cat',
          children: const []);
      final img2 = AccessibilityNode(
          role: AccessibilityRole.image,
          sourceBlockId: bid('i'),
          name: 'dog',
          children: const []);
      expect(selfFingerprint(img1), isNot(selfFingerprint(img2)));
      final li5 = AccessibilityNode(
          role: AccessibilityRole.listitem,
          sourceBlockId: bid('li'),
          listOrdinal: 5,
          children: const []);
      final li3 = AccessibilityNode(
          role: AccessibilityRole.listitem,
          sourceBlockId: bid('li'),
          listOrdinal: 3,
          children: const []);
      expect(selfFingerprint(li5), isNot(selfFingerprint(li3)));
    });

    test('renderedTag follows the mirror builder vocabulary', () {
      expect(renderedTag(heading('h', 3, 'x')), 'h3');
      expect(renderedTag(heading('h', 9, 'x')), 'h1');
      expect(
          renderedTag(const AccessibilityNode(
              role: AccessibilityRole.list,
              sourceBlockId: null,
              listOrdered: true,
              children: [])),
          'ol');
      expect(
          renderedTag(const AccessibilityNode(
              role: AccessibilityRole.footnote,
              sourceBlockId: null,
              children: [])),
          'section');
    });
  });

  group('decoration overlay model', () {
    test('isReservedAttribute filters engine-owned names and handlers', () {
      for (final name in [
        'data-tw-deco',
        'DATA-TW-WIDGET',
        'data-block-id',
        'data-inline-embed',
        'contenteditable',
        'class',
        'style',
        'onclick',
        'OnMouseOver',
      ]) {
        expect(isReservedAttribute(name), isTrue, reason: name);
      }
      for (final name in ['data-x', 'title', 'aria-label', 'role']) {
        expect(isReservedAttribute(name), isFalse, reason: name);
      }
      expect(decoIdAttr, 'data-tw-deco');
      expect(widgetAttr, 'data-tw-widget');
    });

    test('decorationStyleCss mirrors digital', () {
      expect(decorationStyleCss(null), '');
      expect(decorationStyleCss(const DecorationStyle()), '');
      expect(
          decorationStyleCss(const DecorationStyle(backgroundColor: 'yellow')),
          'background-color: yellow');
      expect(
        decorationStyleCss(const DecorationStyle(
          backgroundColor: 'red',
          underline: DecorationUnderline(color: 'blue', style: 'wavy'),
        )),
        'background-color: red; text-decoration-line: underline; '
        'text-decoration-style: wavy; text-decoration-color: blue; '
        'text-decoration-skip-ink: none',
      );
      expect(
        decorationStyleCss(
            const DecorationStyle(underline: DecorationUnderline())),
        'text-decoration-line: underline; text-decoration-style: solid; '
        'text-decoration-skip-ink: none',
      );
    });

    test('sameWidgetLook compares the rendered look, not the position', () {
      final at = Position(blockId: bid('b'), offset: 1);
      final w = WidgetDecoration(
          id: 'w', at: at, text: '*', cssClass: 'a', attributes: {'x': '1'});
      expect(
          sameWidgetLook(
              w,
              WidgetDecoration(
                  id: 'w',
                  at: Position(blockId: bid('b'), offset: 4),
                  text: '*',
                  cssClass: 'a',
                  attributes: {'x': '1'})),
          isTrue);
      expect(
          sameWidgetLook(
              w, WidgetDecoration(id: 'w', at: at, text: '*', cssClass: 'b')),
          isFalse);
      expect(
          sameWidgetLook(
              w,
              WidgetDecoration(
                  id: 'w',
                  at: at,
                  text: '*',
                  cssClass: 'a',
                  attributes: {'x': '2'})),
          isFalse);
      expect(
          sameWidgetLook(
              w,
              WidgetDecoration(
                  id: 'w',
                  at: at,
                  text: '*',
                  cssClass: 'a',
                  side: Assoc.before,
                  attributes: {'x': '1'})),
          isFalse);
    });
  });

  group('PrintEditorController.placeWidgets', () {
    late Editor editor;
    late PrintEditorController controller;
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
        createTestAllocator('w'),
      );
      editor =
          createEditor(EditorConfig(attrRegistry: _registry()), document: doc);
      final first = getBlock(doc, doc.rootId)!.firstChildId!;
      second = getBlock(doc, first)!.nextSiblingId!;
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
    });

    tearDown(() => controller.dispose());

    test('places a widget at its anchor caret rect and follows edits', () {
      expect(controller.placeWidgets(), isEmpty);
      final at = Position(blockId: second, offset: 2);
      controller.setDecorations(
          [WidgetDecoration(id: 'ghost', at: at, text: 'GHOST')]);
      final placed = controller.placeWidgets();
      expect(placed, hasLength(1));
      final page = controller.pages.first;
      final caret = caretRectForPosition(page, at)!;
      expect(placed.single.key, 'ghost\u00000');
      expect(placed.single.widget.id, 'ghost');
      expect(
          placed.single.placement,
          WidgetPlacement(
              left: caret.x - page.x,
              top: caret.y - page.y,
              height: caret.height));

      // A slot offset shifts the instance down.
      final shifted = controller.placeWidgets(slotTop: (_) => 100).single;
      expect(shifted.placement.top, placed.single.placement.top + 100);

      // Typing before the anchor maps the widget and moves the overlay.
      editor.dispatch(SetSelectionAction(Span(
          anchor: Position(blockId: second, offset: 0),
          focus: Position(blockId: second, offset: 0))));
      editor.dispatch(const InsertTextAction('Z'));
      final moved = controller.placeWidgets().single;
      expect(moved.widget.at.offset, 3);
      expect(moved.placement.left, placed.single.placement.left + 8);

      // Pages outside the requested set are skipped.
      expect(controller.placeWidgets(pageIndices: const [5]), isEmpty);

      controller.setDecorations(const []);
      expect(controller.placeWidgets(), isEmpty);
    });
  });
}
