// Word-style character formatting end to end on the VM: the cascade
// (superscript / subscript, small caps, hidden text), the digital CSS, the
// print IFC, the reducer (toggles, the Fonte dialog's batch action, an empty
// paragraph's mark, change case), DOCX and HTML.
import 'dart:convert';

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/character_attrs.dart';
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/cascade/flatten_lengths.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/digital/computed_style_to_css.dart';
import 'package:taleweaver/src/core/digital/html_parser.dart';
import 'package:taleweaver/src/core/editor/character_format.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/inline_format_keys.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/ifc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/serialize/docx_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/html_decode.dart';
import 'package:taleweaver/src/core/state/serialize/html_encode.dart';
import 'package:taleweaver/src/core/state/serialize/quill_delta_codec.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

import 'docx_test_support.dart';

final _registry = createDefaultAttrRegistry();
final _config = EditorConfig(
  componentRegistry: createDefaultComponentRegistry(),
  attrRegistry: _registry,
  containerWidth: 800,
);

EditorState _dispatch(EditorState editor, EditorAction action) =>
    reduceEditor(editor, action, _config);

/// An editor holding one paragraph with [text], everything selected.
EditorState _typed(String text, {bool selectAll = true}) {
  var editor = createInitialEditorState(config: _config);
  editor = _dispatch(editor, InsertTextAction(text));
  if (!selectAll) return editor;
  final id = editor.selection.focus.blockId;
  return _dispatch(
      editor,
      SetSelectionAction(
          createSpan(createPosition(id, 0), createPosition(id, text.length))));
}

List<TextItem> _items(EditorState editor) => [
      for (final block in iterateLeafBlocksInDocumentOrder(editor.state))
        ...?block.inlineContent?.items.whereType<TextItem>(),
    ];

String _text(EditorState editor) => _items(editor).map((i) => i.text).join();

EditorState _select(EditorState editor, int from, int to) {
  final id = editor.selection.focus.blockId;
  return _dispatch(
      editor,
      SetSelectionAction(
          createSpan(createPosition(id, from), createPosition(id, to))));
}

void main() {
  group('cascade', () {
    test('superscript / subscript raise or lower at a reduced size', () {
      // An inherited size stays unset here: the cascade scales the parent's.
      final sup = _registry.applyAll({'verticalAlign': 'super'});
      expect(sup.verticalAlign, VerticalAlign.superAlign);
      expect(sup.fontSize, isNull);
      final sub = _registry.applyAll({'verticalAlign': 'sub', 'fontSize': 20});
      expect(sub.verticalAlign, VerticalAlign.sub);
      expect(sub.fontSize, const Length.px(20 * scriptFontScale));
      // Key order does not matter: the size is scaled after every attr.
      final reversed =
          _registry.applyAll({'fontSize': 20, 'verticalAlign': 'sub'});
      expect(reversed.fontSize, sub.fontSize);
    });

    test('unknown script values and false flags contribute nothing', () {
      final none = _registry.applyAll(
          {'verticalAlign': 'middle', 'smallCaps': false, 'hidden': false});
      expect(none.verticalAlign, isNull);
      expect(none.fontSize, isNull);
      expect(none.fontFeatureSettings, isNull);
      expect(none.display, isNull);
    });

    test('small caps carry the smcp feature; hidden text is display:none', () {
      expect(_registry.applyAll({'smallCaps': true}).fontFeatureSettings,
          [smallCapsFeature]);
      expect(_registry.applyAll({'hidden': true}).display, Display.none);
    });

    test('the new keys are inclusive character formatting', () {
      for (final key in ['verticalAlign', 'smallCaps', 'hidden']) {
        expect(_registry.isInclusive(key), isTrue, reason: key);
        expect(inlineFormatAttrKeys, contains(key));
      }
      expect(inlineFormatAttrKeys, contains('letterSpacing'));
    });
  });

  group('digital CSS', () {
    /// The cascaded style of a run with [attrs] inside a paragraph whose
    /// font size is [paragraphSize].
    ComputedStyle cascaded(Map<String, dynamic> attrs,
        {double paragraphSize = 16}) {
      final tree = cascadePass(createElementBox(
          'p',
          Style(display: Display.block, fontSize: Length.px(paragraphSize)),
          [createTextBox('p/inline/0', _registry.applyAll(attrs), 'x')]));
      return ((tree as ElementBox).children.single as TextBox).computedStyle!;
    }

    test('a script run takes a share of its PARENT font size', () {
      expect(cascaded({'verticalAlign': 'super'}, paragraphSize: 30).fontSize,
          30 * scriptFontScale);
      expect(
          cascaded({'verticalAlign': 'sub', 'fontSize': 20}, paragraphSize: 30)
              .fontSize,
          20 * scriptFontScale);
      expect(cascaded({'bold': true}, paragraphSize: 30).fontSize, 30);
    });

    test('a run maps to vertical-align, small caps and display:none', () {
      final parent = initialComputedStyle;
      String css(Map<String, dynamic> attrs) =>
          computedStyleToInlineStyle(cascaded(attrs), parent);
      final sup = css({'verticalAlign': 'super'});
      expect(sup, contains('vertical-align: super'));
      expect(sup, contains('font-size: ${16 * scriptFontScale}px'));
      expect(
          css({'smallCaps': true}), contains('font-variant-caps: small-caps'));
      expect(css({'hidden': true}), contains('display: none'));
    });
  });

  group('print IFC', () {
    final shaper = createMockShaper(10, 20);
    List<TextRunBox> runs(List<StyledInlineSpan> spans) {
      final lines = layoutInlineSpans(
        spans: spans,
        ownerBlockId: const BlockId('p'),
        shaper: shaper,
        blockStyle: initialComputedStyle,
        maxInlineSize: 1000,
      );
      return [
        for (final line in lines) ...line.children.whereType<TextRunBox>(),
      ];
    }

    test('hidden text keeps its offsets but takes no space', () {
      final hidden = composeComputed(const Style(display: Display.none), null);
      final out = runs([
        StyledInlineSpan(text: 'ab', style: initialComputedStyle),
        StyledInlineSpan(text: 'SECRET', style: hidden),
        StyledInlineSpan(text: 'cd', style: initialComputedStyle),
      ]);
      expect(out.map((r) => r.text).join(), 'abcd');
      final total = out.fold<double>(0, (sum, r) => sum + r.width);
      expect(total, 40);
      final secret = out.firstWhere((r) => identical(r.computedStyle, hidden));
      expect(secret.width, 0);
      expect(secret.offsetLength, 6);
      expect(secret.logicalOffsetStart, 2);
    });

    test('small caps draw lowercase letters as reduced capitals', () {
      final base = flattenLengths(composeComputed(
          const Style(
              fontSize: Length.px(20), fontFeatureSettings: [smallCapsFeature]),
          null));
      final out = runs([StyledInlineSpan(text: 'Ab', style: base)]);
      expect(out.map((r) => r.text).toList(), ['A', 'B']);
      expect(identical(out[0].computedStyle, base), isTrue);
      final reduced = out[1].computedStyle! as dynamic;
      expect(reduced.fontSize, 20 * smallCapsFontScale);
      expect(smallCapsBaseFontSize(out[1].computedStyle as dynamic), 20);
      expect(out[1].offsetLength, 1);
    });
  });

  group('editor actions', () {
    test('ToggleVerticalAlignAction toggles and keeps the two exclusive', () {
      var editor = _typed('E=mc2');
      editor = _select(editor, 4, 5);
      editor = _dispatch(editor, const ToggleVerticalAlignAction('super'));
      expect(_items(editor).last.attrs, {'verticalAlign': 'super'});
      editor = _dispatch(editor, const ToggleVerticalAlignAction('sub'));
      expect(_items(editor).last.attrs, {'verticalAlign': 'sub'});
      editor = _dispatch(editor, const ToggleVerticalAlignAction('sub'));
      expect(_items(editor).every((i) => i.attrs.isEmpty), isTrue);
      expect(_text(editor), 'E=mc2');
    });

    test('a caret toggle sets the typing attrs for the next text', () {
      var editor = _typed('H', selectAll: false);
      editor = _dispatch(editor, const ToggleVerticalAlignAction('sub'));
      expect(editor.storedAttrs, {'verticalAlign': 'sub'});
      editor = _dispatch(editor, const InsertTextAction('2'));
      expect(_items(editor).last.text, '2');
      expect(_items(editor).last.attrs, {'verticalAlign': 'sub'});
    });

    test('SetCharacterFormatAction applies several attrs in one undo step', () {
      var editor = _typed('texto');
      editor = _dispatch(
          editor,
          const SetCharacterFormatAction({
            'smallCaps': true,
            'hidden': true,
            'letterSpacing': 2.0,
            'bold': true,
          }));
      expect(_items(editor).single.attrs, {
        'smallCaps': true,
        'hidden': true,
        'letterSpacing': 2.0,
        'bold': true,
      });
      editor = _dispatch(editor, const UndoAction());
      expect(_items(editor).single.attrs, isEmpty);
    });

    test('ClearFormattingAction removes the character effects', () {
      var editor = _typed('abc');
      editor = _dispatch(
          editor,
          const SetCharacterFormatAction({
            'verticalAlign': 'super',
            'smallCaps': true,
            'hidden': true,
            'letterSpacing': 1.0,
          }));
      editor = _dispatch(editor, const ClearFormattingAction());
      expect(_items(editor).single.attrs, isEmpty);
    });

    test("a caret command in an EMPTY paragraph formats its mark", () {
      var editor = createInitialEditorState(config: _config);
      final id = editor.selection.focus.blockId;
      editor = _dispatch(editor, const ToggleStyleAction('bold'));
      editor = _dispatch(editor, const SetFontSizeAction(20));
      expect(getBlock(editor.state, id)?.markAttrs,
          {'bold': true, 'fontSize': 20.0});
      expect(editor.storedAttrs, {'bold': true, 'fontSize': 20.0});
      // The typing attrs survive a selection round-trip through the mark.
      final caret = createSpan(createPosition(id, 0), createPosition(id, 0));
      editor = _dispatch(editor, SetSelectionAction(caret));
      editor = _dispatch(editor, const InsertTextAction('x'));
      expect(_items(editor).single.attrs, {'bold': true, 'fontSize': 20.0});
    });

    test('the empty-paragraph mark write is undoable', () {
      var editor = createInitialEditorState(config: _config);
      final id = editor.selection.focus.blockId;
      editor = _dispatch(editor, const ToggleStyleAction('italic'));
      expect(getBlock(editor.state, id)?.markAttrs, {'italic': true});
      editor = _dispatch(editor, const UndoAction());
      expect(getBlock(editor.state, id)?.markAttrs, isNull);
    });

    test('a caret command in a NON-empty paragraph leaves the document', () {
      final editor = _typed('hello', selectAll: false);
      final next = _dispatch(editor, const ToggleStyleAction('bold'));
      expect(identical(next.state, editor.state), isTrue);
      expect(next.storedAttrs, {'bold': true});
    });
  });

  group('change case', () {
    test('changeCaseInRange modes keep every unit in place', () {
      const text = 'olá MUNDO. segunda frase';
      String all(String mode) => changeCaseInRange(text, 0, text.length, mode);
      expect(all('upper'), 'OLÁ MUNDO. SEGUNDA FRASE');
      expect(all('lower'), 'olá mundo. segunda frase');
      expect(all('title'), 'Olá Mundo. Segunda Frase');
      expect(all('sentence'), 'Olá mundo. Segunda frase');
      expect(all('toggle'), 'OLÁ mundo. SEGUNDA FRASE');
      // ß would grow to SS: kept, so offsets never shift.
      expect(changeCaseInRange('straße', 0, 6, 'upper'), 'STRAßE');
      // Context outside the range decides word starts.
      expect(changeCaseInRange('abc def', 1, 7, 'title'), 'abc Def');
    });

    test('Shift+F3 cycles UPPER → lower → Title → UPPER', () {
      expect(nextCycleCaseMode('abc def'), 'title');
      expect(nextCycleCaseMode('Abc Def'), 'upper');
      expect(nextCycleCaseMode('ABC DEF'), 'lower');
    });

    test('ChangeCaseAction rewrites the selection keeping run formatting', () {
      var editor = _typed('hello world');
      editor = _select(editor, 0, 5);
      editor = _dispatch(editor, const ToggleStyleAction('bold'));
      editor = _select(editor, 0, 11);
      final selection = editor.selection;
      editor = _dispatch(editor, const ChangeCaseAction('upper'));
      expect(_text(editor), 'HELLO WORLD');
      expect(_items(editor).first.attrs, {'bold': true});
      expect(_items(editor).first.text, 'HELLO');
      expect(editor.selection, selection);
      editor = _dispatch(editor, const ChangeCaseAction('cycle'));
      expect(_text(editor), 'hello world');
      editor = _dispatch(editor, const UndoAction());
      expect(_text(editor), 'HELLO WORLD');
    });

    test('a caret targets the word around it', () {
      var editor = _typed('one two three', selectAll: false);
      editor = _select(editor, 5, 5);
      editor = _dispatch(editor, const ChangeCaseAction('upper'));
      expect(_text(editor), 'one TWO three');
    });

    test('a no-op while suggesting and when nothing changes', () {
      final editor = _typed('ABC');
      final upper = _dispatch(editor, const ChangeCaseAction('upper'));
      expect(identical(upper.state, editor.state), isTrue);
      final suggesting = reduceEditor(
          editor,
          const ChangeCaseAction('lower'),
          EditorConfig(
              componentRegistry: _config.componentRegistry,
              attrRegistry: _registry,
              suggestingAuthor: 'ana'));
      expect(identical(suggesting.state, editor.state), isTrue);
    });
  });

  group('DOCX', () {
    test('superscript, subscript, small caps and hidden text round-trip', () {
      final state = build(box('document', [
        p([
          tx('E=mc'),
          tx('2', {'verticalAlign': 'super'}),
          tx(' H'),
          tx('2', {'verticalAlign': 'sub'}),
          tx('O '),
          tx('versalete ', {'smallCaps': true}),
          tx('oculto', {'hidden': true}),
        ]),
      ]));
      final exported = encodeDocxWithReport(state);
      expect(validateDocxPackage(exported.bytes), isEmpty);
      final xml = utf8.decode(readZip(exported.bytes)['word/document.xml']!);
      expect(xml, contains('<w:vertAlign w:val="superscript"/>'));
      expect(xml, contains('<w:vertAlign w:val="subscript"/>'));
      expect(xml, contains('<w:smallCaps/>'));
      expect(xml, contains('<w:vanish/>'));
      final back = decodeDocxWithReport(exported.bytes,
          allocator: createTestAllocator('cf'));
      expect(back.report.unsupportedFeatures, isEmpty);
      expect(canonical(back.state)['tree'], canonical(state)['tree']);
    });

    test('w:vanish and w:smallCaps import as attrs, not warnings', () {
      final r = decodeDocxWithReport(fixture(
          '<w:p><w:r><w:rPr><w:vanish/></w:rPr><w:t>a</w:t></w:r>'
          '<w:r><w:rPr><w:smallCaps/><w:vertAlign w:val="subscript"/></w:rPr>'
          '<w:t>b</w:t></w:r></w:p>'));
      expect(r.report.unsupportedFeatures, isEmpty);
      final items = [
        for (final block in iterateLeafBlocksInDocumentOrder(r.state))
          ...?block.inlineContent?.items.whereType<TextItem>(),
      ];
      expect(items.map((i) => i.attrs), [
        {'hidden': true},
        {'smallCaps': true, 'verticalAlign': 'sub'},
      ]);
    });
  });

  group('HTML', () {
    test('<sup> / <sub> round-trip as verticalAlign', () {
      final state = build(box('document', [
        p([
          tx('x'),
          tx('2', {'verticalAlign': 'super'}),
          tx('y'),
          tx('i', {'verticalAlign': 'sub'}),
        ]),
      ]));
      final html = encodeHtml(state);
      expect(html, contains('<sup>2</sup>'));
      expect(html, contains('<sub>i</sub>'));
      final back = decodeHtml(html, createTestAllocator('h'), dartHtmlParser);
      final items = [
        for (final block in iterateLeafBlocksInDocumentOrder(back))
          ...?block.inlineContent?.items.whereType<TextItem>(),
      ];
      expect(items.map((i) => (i.text, i.attrs['verticalAlign'])), [
        ('x', null),
        ('2', 'super'),
        ('y', null),
        ('i', 'sub'),
      ]);
    });
  });
  group('Quill Delta', () {
    test('script round-trips as verticalAlign', () {
      final state = decodeQuillDelta({
        'ops': [
          {'insert': 'x'},
          {
            'insert': '2',
            'attributes': {'script': 'super'},
          },
          {
            'insert': 'i',
            'attributes': {'script': 'sub'},
          },
          {'insert': '\n'},
        ],
      });
      final items = iterateLeafBlocksInDocumentOrder(state)
          .single
          .inlineContent!
          .items
          .whereType<TextItem>()
          .toList();
      expect(items.map((i) => (i.text, i.attrs['verticalAlign'])), [
        ('x', null),
        ('2', 'super'),
        ('i', 'sub'),
      ]);
      final ops = encodeQuillDelta(state);
      expect(ops[1], {
        'insert': '2',
        'attributes': {'script': 'super'},
      });
      expect(ops[2], {
        'insert': 'i',
        'attributes': {'script': 'sub'},
      });
    });
  });
}
