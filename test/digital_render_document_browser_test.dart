@TestOn('browser')
library;

// Port of `packages/digital/src/dom-view/render-document.test.ts`.
//
// Run with: dart test -p chrome test/digital_render_document_browser_test.dart

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/digital/render_to_dom.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

final _components = createDefaultComponentRegistry();
final _attrs = createDefaultAttrRegistry();

/// A document containing one paragraph whose text is "hello".
State _helloDoc() => buildDocumentFromTree(
      ContainerBlockNode(type: 'document', children: [
        LeafBlockNode(
          type: 'paragraph',
          inlineContent: InlineContent([TextItem(text: 'hello')]),
        ),
      ]),
      const {},
      productionAllocator,
    );

List<web.Element> _all(web.Element root, String selector) {
  final list = root.querySelectorAll(selector);
  return [
    for (var i = 0; i < list.length; i++) list.item(i)! as web.Element,
  ];
}

void main() {
  final config = EditorConfig(
    componentRegistry: _components,
    attrRegistry: _attrs,
    containerWidth: 800,
  );
  EditorState dispatch(EditorState editor, EditorAction action) =>
      reduceEditor(editor, action, config);

  group('renderDocumentToDom (end-to-end)', () {
    test('renders a paragraph through the full render+cascade+walk pipeline',
        () {
      final root =
          renderDocumentToDom(_helloDoc(), _components, _attrs, web.document);
      expect(root.nodeType, web.Node.ELEMENT_NODE);
      expect(root.textContent, contains('hello'));
    });

    test('emits NO geometry — only CSS styles, never left/top coordinates', () {
      final root =
          renderDocumentToDom(_helloDoc(), _components, _attrs, web.document);
      final geometry = RegExp(r'(^|;)\s*(left|top)\s*:');
      for (final elem in _all(root, '*')) {
        final style = elem.getAttribute('style') ?? '';
        expect(style, isNot(matches(geometry)));
      }
    });

    test('accepts a suggestionView option (final view renders cleanly)', () {
      final root = renderDocumentToDom(
          _helloDoc(), _components, _attrs, web.document,
          suggestionView: SuggestionView.finalView);
      expect(root.nodeType, web.Node.ELEMENT_NODE);
      expect(root.textContent, contains('hello'));
    });

    test(
        "an empty paragraph's line takes its ¶ character props (the render "
        'strut sentinel, `markAttrs`)', () {
      var editor = createInitialEditorState(config: config);
      editor = dispatch(editor, const InsertTextAction('a'));
      editor = dispatch(editor, const SplitNodeAction());
      editor = dispatch(editor, const SplitNodeAction());
      editor = dispatch(editor, const InsertTextAction('c'));
      final c = editor.selection.focus.blockId;
      final two = getBlock(editor.state, c)?.prevSiblingId;
      expect(two, isNotNull, reason: 'no empty paragraph');
      // DART: renderDocumentToDom always stamps block ids (TS passes
      // `{ stampBlockIds: true }`).
      final plain =
          renderDocumentToDom(editor.state, _components, _attrs, web.document);
      expect(
          plain
              .querySelector(
                  '[data-block-id="${two!.value}"] > br[data-tw-empty-line]')
              ?.hasAttribute('style'),
          isFalse);
      // Formatting over the empty paragraph's ¶ — (E, 0)–(C, 0) — writes its
      // markAttrs.
      editor = dispatch(
          editor,
          SetSelectionAction(
              createSpan(createPosition(two, 0), createPosition(c, 0))));
      editor = dispatch(editor, const SetFontSizeAction(40));
      expect(getBlock(editor.state, two)?.markAttrs, isNotNull);
      final root =
          renderDocumentToDom(editor.state, _components, _attrs, web.document);
      final br = root.querySelector(
          '[data-block-id="${two.value}"] > br[data-tw-empty-line]');
      expect(br?.getAttribute('style'), contains('font-size: 40px'));
    },
        skip: 'Needs a Dart editor/state change (out of the renderers): '
            'SetFontSizeAction over an empty paragraph\'s ¶, (E,0)–(C,0), '
            'does not write the block\'s `markAttrs`. The DOM half (filler '
            '<br> takes the strut run\'s character props) is covered by '
            'digital_render_to_dom_browser_test.dart.');

    test(
        "a list marker takes its ¶ character props (`list.markerStyle` from "
        "`markAttrs`; Word formats the number with the ¶'s rPr)", () {
      var editor = createInitialEditorState(config: config);
      editor = dispatch(editor, const InsertTextAction('one'));
      editor = dispatch(editor, const SplitNodeAction());
      editor = dispatch(editor, const ToggleStyleAction('bold'));
      editor = dispatch(editor, const InsertTextAction('two'));
      final two = editor.selection.focus.blockId;
      final one = getBlock(editor.state, two)?.prevSiblingId;
      expect(one, isNotNull, reason: 'no first item');
      editor = dispatch(
          editor,
          SetSelectionAction(
              createSpan(createPosition(one!, 0), createPosition(two, 3))));
      editor = dispatch(editor, const ToggleListAction('ordered'));
      final root =
          renderDocumentToDom(editor.state, _components, _attrs, web.document);
      final markers = [
        for (final m in _all(root, '[data-tw-marker]'))
          m.getAttribute('style') ?? '',
      ];
      expect(markers, hasLength(2));
      expect(markers[0], isNot(contains('font-weight')));
      expect(markers[1], contains('font-weight'));
    },
        skip: 'Needs a Dart editor/state change (out of the renderers): '
            'ToggleStyleAction at a collapsed caret does not record the ¶\'s '
            '`markAttrs` (TS stores the typing format on the paragraph mark). '
            'The render/DOM half (render stamps `list.markerStyle`, the '
            'marker appends its character CSS) is covered by the '
            '`markAttrs` test below.');

    test(
        'a list marker takes its ¶ character props from `markAttrs` (render '
        'stamps `list.markerStyle`; only what differs from the item)', () {
      const def = ListDef(levels: [
        ListLevelConfig(style: 'decimal', start: 1, restart: 'never'),
      ]);
      final state = buildDocumentFromTree(
        const ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'list-item',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: InlineContent([TextItem(text: 'one')]),
          ),
          LeafBlockNode(
            type: 'list-item',
            attrs: {'listId': 'L1', 'listLevel': 0},
            markAttrs: {'bold': true, 'color': '#ff0000'},
            inlineContent: InlineContent([TextItem(text: 'two')]),
          ),
        ]),
        const {'L1': def},
        productionAllocator,
      );
      final root =
          renderDocumentToDom(state, _components, _attrs, web.document);
      final markers = [
        for (final m in _all(root, '[data-tw-marker]'))
          m.getAttribute('style') ?? '',
      ];
      expect(markers, hasLength(2));
      expect(markers[0], isNot(contains('font-weight')));
      expect(markers[0], isNot(contains('color')));
      expect(markers[1], contains('font-weight: bold'));
      expect(markers[1], contains('color: #ff0000'));
      // The positioning prefix is kept.
      expect(markers[1], startsWith('position: absolute;'));
    });
  });
}
