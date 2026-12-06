// Word paragraph formatting, named styles, format cascade and multilevel
// lists — model, actions, render cascade, serializers and print layout.
import 'dart:typed_data';

import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/components/paragraph_format_attrs.dart';
import 'package:taleweaver/src/core/digital/computed_style_to_css.dart';
import 'package:taleweaver/src/core/digital/paragraph_shortcuts.dart';
import 'package:taleweaver/src/core/editor/format_painter.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/numbering/multilevel_presets.dart';
import 'package:taleweaver/src/core/print/formatting_marks.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/pagination.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/named_styles.dart';
import 'package:taleweaver/src/core/state/serialize/binary_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/docx_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/json_serializer.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/line_height_rule.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

import 'support/editor_actions_f1_helpers.dart';

/// Three paragraphs "abc" / "def" / "ghi", caret at the end.
Editor _three() {
  final editor = createEditor(config);
  editor.dispatch(const InsertTextAction('abc'));
  editor.dispatch(const SplitNodeAction());
  editor.dispatch(const InsertTextAction('def'));
  editor.dispatch(const SplitNodeAction());
  editor.dispatch(const InsertTextAction('ghi'));
  return editor;
}

Selection _all(Editor e) {
  final ids = bodyBlockIds(e.document);
  return span(ids.first, 0, ids.last, blockEnd(e.document, ids.last));
}

/// The cascaded render node keyed [key] (a block id or an inline key).
RenderNode? _node(RenderNode root, String key) {
  if (root.key == key) return root;
  if (root is ElementBox) {
    for (final c in root.children) {
      final hit = _node(c, key);
      if (hit != null) return hit;
    }
  }
  return null;
}

ComputedStyle _computed(State state, String key) {
  final root = cascadePass(renderState(state, componentRegistry).root);
  return _node(root, key)!.computedStyle!;
}

void main() {
  group('paragraphFormatStyle', () {
    test('an unformatted paragraph contributes nothing', () {
      expect(identical(paragraphFormatStyle(const {}), const Style()), isTrue);
    });

    test('keep rules, widow control, shading and borders map to CSS props', () {
      final style = paragraphFormatStyle({
        'keepWithNext': true,
        'keepLinesTogether': true,
        'widowControl': false,
        'paragraphShading': '#ffeeaa',
        'paragraphBorders': {
          'top': {
            'style': 'dashed',
            'width': 2,
            'color': '#ff0000',
            'space': 3
          },
          'left': {'style': 'double', 'width': 1.5, 'color': '#00ff00'},
        },
        'lineHeight': {'unit': 'px', 'value': 18, 'rule': 'atLeast'},
      });
      expect(style.breakAfter, BreakAfter.avoid);
      expect(style.breakInside, BreakInside.avoid);
      expect(style.widows, 1);
      expect(style.orphans, 1);
      expect(style.backgroundColor, '#ffeeaa');
      expect(style.borderBlockStartStyle, BorderStyle.dashed);
      expect(style.borderBlockStartWidth, 2);
      expect(style.borderBlockStartColor, '#ff0000');
      expect(style.borderInlineStartStyle, BorderStyle.solid);
      expect(style.borderBlockEndStyle, isNull);
      expect(style.lineHeight, const LineHeightRule(18, atLeast: true));
    });

    test('malformed borders are ignored', () {
      expect(
          paragraphBordersFromAttr({
            'top': {'style': 'wavy'},
            'bottom': 'x',
          }),
          isEmpty);
    });
  });

  group('LineHeightRule', () {
    test('attr round trip and CSS', () {
      const exact = LineHeightRule(20);
      expect(LineHeightRule.fromAttr(exact.toAttr()), exact);
      expect(exact.toCss(), '20px');
      const atLeast = LineHeightRule(12.5, atLeast: true);
      expect(LineHeightRule.fromAttr(atLeast.toAttr()), atLeast);
      expect(atLeast.toCss(), 'max(12.5px, 1.2em)');
      expect(LineHeightRule.fromAttr(1.5), isNull);
      expect(exact.resolve(30), 20);
      expect(atLeast.resolve(10), 12.5);
      expect(atLeast.resolve(30), 30);
    });

    test('the print IFC honours exact and at-least spacing', () {
      final shaper = createMockShaper(8, 16);
      BlockBox lay(dynamic lineHeight) => layoutBlockText(
            key: 'p',
            text: ('word ' * 30).trim(),
            ownerBlockId: const BlockId('p'),
            shaper: shaper,
            style: composeComputed(
                Style(lineHeight: lineHeight), initialComputedStyle),
            inlineSize: 200,
          );
      final natural = lay(null);
      expect((natural.children.first as LineBox).blockSize, 16);
      final paged = layoutBlockTree(
        root: _paragraphNode(const LineHeightRule(30)),
        shaper: shaper,
        inlineSize: 200,
        fallbackStyle: initialComputedStyle,
      );
      final lines = _lines(paged);
      expect(lines, isNotEmpty);
      expect(lines.every((l) => l.blockSize == 30), isTrue);
      final min = _lines(layoutBlockTree(
        root: _paragraphNode(const LineHeightRule(10, atLeast: true)),
        shaper: shaper,
        inlineSize: 200,
        fallbackStyle: initialComputedStyle,
      ));
      expect(min.every((l) => l.blockSize == 16), isTrue);
    });

    test('the DOM bridge emits the absolute line height', () {
      final cs = composeComputed(
          const Style(lineHeight: LineHeightRule(18)), initialComputedStyle);
      expect(computedStyleToInlineStyle(cs), contains('line-height: 18px'));
    });
  });

  group('SetParagraphAttrsAction / AdjustHangingIndentAction', () {
    test('merges attrs into every selected text block, null removes', () {
      final editor = _three();
      editor.dispatch(SetSelectionAction(_all(editor)));
      editor.dispatch(const SetParagraphAttrsAction({
        'keepWithNext': true,
        'lineHeight': {'unit': 'px', 'value': 18},
      }));
      for (final id in bodyBlockIds(editor.document)) {
        final attrs = getBlock(editor.document, id)!.attrs;
        expect(attrs['keepWithNext'], true);
        expect(attrs['lineHeight'], {'unit': 'px', 'value': 18});
      }
      editor.dispatch(const SetParagraphAttrsAction({'keepWithNext': null}));
      expect(
          getBlock(editor.document, bodyBlockIds(editor.document).first)!
              .attrs
              .containsKey('keepWithNext'),
          isFalse);
      editor.dispatch(const UndoAction());
      expect(
          getBlock(editor.document, bodyBlockIds(editor.document).first)!
              .attrs['keepWithNext'],
          true);
    });

    test('Ctrl+T moves the left indent, the first line stays', () {
      final editor = stateWithText('hanging');
      final id = bodyBlockIds(editor.document).first;
      editor.dispatch(const AdjustHangingIndentAction());
      var attrs = getBlock(editor.document, id)!.attrs;
      expect(attrs['marginInlineStart'], 36);
      expect(attrs['textIndent'], -36);
      editor.dispatch(const AdjustHangingIndentAction());
      attrs = getBlock(editor.document, id)!.attrs;
      expect(attrs['marginInlineStart'], 72);
      expect(attrs['textIndent'], -72);
      editor.dispatch(const AdjustHangingIndentAction(increase: false));
      editor.dispatch(const AdjustHangingIndentAction(increase: false));
      attrs = getBlock(editor.document, id)!.attrs;
      expect(attrs.containsKey('marginInlineStart'), isFalse);
      expect(attrs.containsKey('textIndent'), isFalse);
    });
  });

  group('named styles', () {
    test('the built-in catalog and an empty document table', () {
      final editor = stateWithText('x');
      final styles = getNamedStyles(editor.document);
      expect(
          styles.keys, containsAll(['Normal', 'Heading1', 'Quote', 'Strong']));
      expect(styles['Heading2']!.headingLevel, 2);
      expect(styles['Emphasis']!.isCharacter, isTrue);
      expect(storedNamedStyles(editor.document.doc), isEmpty);
    });

    test('applying a heading style retypes; Normal reverts', () {
      final editor = stateWithText('Title');
      final id = bodyBlockIds(editor.document).first;
      editor.dispatch(const SetParagraphAttrsAction({'textAlign': 'center'}));
      editor.dispatch(const ApplyNamedStyleAction('Heading2'));
      var block = getBlock(editor.document, id)!;
      expect(block.type, 'heading');
      expect(block.attrs['level'], 2);
      // Direct paragraph formatting yields to the style.
      expect(block.attrs.containsKey('textAlign'), isFalse);
      editor.dispatch(const ApplyNamedStyleAction('Normal'));
      block = getBlock(editor.document, id)!;
      expect(block.type, 'paragraph');
      expect(block.attrs.containsKey('styleId'), isFalse);
    });

    test('a paragraph style cascades under direct formatting', () {
      final editor = stateWithText('cited');
      final id = bodyBlockIds(editor.document).first;
      editor.dispatch(const ApplyNamedStyleAction('Quote'));
      expect(getBlock(editor.document, id)!.attrs['styleId'], 'Quote');
      var cs = _computed(editor.document, id.value);
      expect(cs.textAlign, TextAlign.center);
      expect(cs.fontStyle, FontStyle.italic);
      final run = _computed(editor.document, '${id.value}/inline/0');
      expect(run.fontStyle, FontStyle.italic);
      expect(run.color, '#404040');
      // Direct formatting wins over the style.
      editor.dispatch(const SetParagraphAttrsAction({'textAlign': 'end'}));
      cs = _computed(editor.document, id.value);
      expect(cs.textAlign, TextAlign.end);
    });

    test('a character style marks runs and resolves through the table', () {
      final editor = stateWithText('strong words');
      final id = bodyBlockIds(editor.document).first;
      editor.dispatch(SetSelectionAction(span(id, 0, id, 6)));
      editor.dispatch(const ApplyNamedStyleAction('Strong'));
      final items = textItemsOf(editor.document, id);
      expect(items.first.attrs['charStyle'], 'Strong');
      expect(items.first.attrs.containsKey('bold'), isFalse);
      final run = _computed(editor.document, '${id.value}/inline/0');
      expect(run.fontWeight, FontWeight.bold);
      // Clear formatting removes the character style.
      editor.dispatch(const ClearFormattingAction());
      expect(textItemsOf(editor.document, id).first.attrs['charStyle'], isNull);
    });

    test('modify a style: every paragraph using it restyles; undo restores',
        () {
      final editor = _three();
      editor.dispatch(SetSelectionAction(_all(editor)));
      editor.dispatch(const ApplyNamedStyleAction('Quote'));
      final quote = getNamedStyle(editor.document, 'Quote')!;
      editor.dispatch(DefineNamedStyleAction(
          quote.copyWith(runAttrs: {...quote.runAttrs, 'color': '#aa0000'})));
      for (final id in bodyBlockIds(editor.document)) {
        expect(_computed(editor.document, '${id.value}/inline/0').color,
            '#aa0000');
      }
      expect(storedNamedStyles(editor.document.doc).keys, ['Quote']);
      editor.dispatch(const UndoAction());
      expect(storedNamedStyles(editor.document.doc), isEmpty);
      final first = bodyBlockIds(editor.document).first;
      expect(_computed(editor.document, '${first.value}/inline/0').color,
          '#404040');
    });

    test('create a custom style based on another and apply it', () {
      final editor = stateWithText('custom');
      final id = bodyBlockIds(editor.document).first;
      final styles = getNamedStyles(editor.document);
      final styleId = uniqueNamedStyleId(styles, 'Meu Estilo');
      expect(styleId, 'MeuEstilo');
      editor.dispatch(DefineNamedStyleAction(
        NamedStyle(
          id: styleId,
          name: 'Meu Estilo',
          basedOn: 'Quote',
          next: 'Normal',
          paragraphAttrs: const {'marginBlockEnd': 20},
          runAttrs: const {'bold': true},
        ),
        applyToSelection: true,
      ));
      expect(getBlock(editor.document, id)!.attrs['styleId'], styleId);
      final cs = _computed(editor.document, id.value);
      expect(cs.fontWeight, FontWeight.bold);
      expect(cs.fontStyle, FontStyle.italic); // inherited from Quote
      expect(cs.textAlign, TextAlign.center);
    });

    test('update a style to match the selection', () {
      final editor = stateWithText('match me');
      final id = bodyBlockIds(editor.document).first;
      editor.dispatch(const ApplyNamedStyleAction('Quote'));
      editor.dispatch(const SetParagraphAttrsAction({'textAlign': 'justify'}));
      editor.dispatch(SetSelectionAction(span(id, 0, id, 8)));
      editor.dispatch(const SetFontSizeAction(20));
      editor.dispatch(const UpdateNamedStyleFromSelectionAction('Quote'));
      final quote = getNamedStyle(editor.document, 'Quote')!;
      expect(quote.paragraphAttrs['textAlign'], 'justify');
      expect(quote.runAttrs['fontSize'], 20);
      expect(getBlock(editor.document, id)!.attrs.containsKey('textAlign'),
          isFalse);
      expect(_computed(editor.document, id.value).textAlign, TextAlign.justify);
    });

    test('the style table survives the JSON and binary serializers', () {
      final editor = stateWithText('persist');
      editor.dispatch(const ApplyNamedStyleAction('Quote'));
      final quote = getNamedStyle(editor.document, 'Quote')!;
      editor.dispatch(DefineNamedStyleAction(
          quote.copyWith(runAttrs: {'color': '#123456'})));
      final json = createJsonDocumentSerializer(
        allocator: productionAllocator,
        blockBlockKindResolver: createDefaultComponentRegistry(),
      );
      final back = json.decode(json.encode(editor.document));
      expect(getNamedStyle(back, 'Quote')!.runAttrs, {'color': '#123456'});
      final binary = createBinaryDocumentSerializer();
      final Uint8List bytes = binary.encode(editor.document);
      final back2 = binary.decode(bytes);
      expect(getNamedStyle(back2, 'Quote')!.runAttrs, {'color': '#123456'});
    });
  });

  group('format painter', () {
    test('copies paragraph style, paragraph and character formatting', () {
      final editor = _three();
      final ids = bodyBlockIds(editor.document);
      // Source: paragraph 1, a Quote with direct spacing and a bold red run.
      editor.dispatch(SetSelectionAction(span(ids[0], 0, ids[0], 3)));
      editor.dispatch(const ApplyNamedStyleAction('Quote'));
      editor.dispatch(const SetParagraphAttrsAction({'marginBlockEnd': 18}));
      editor.dispatch(
          const SetCharacterFormatAction({'bold': true, 'color': '#ff0000'}));
      editor.dispatch(SetSelectionAction(span(ids[0], 1, ids[0], 1)));
      final snapshot = captureFormat(editor.document, editor.selection);
      expect(snapshot.styleId, 'Quote');
      expect(snapshot.paragraph, {'marginBlockEnd': 18});
      expect(snapshot.run, {'bold': true, 'color': '#ff0000'});

      // Target: the whole of paragraph 3 (italic) → paragraph + characters.
      editor.dispatch(SetSelectionAction(span(ids[2], 0, ids[2], 3)));
      editor.dispatch(const ToggleStyleAction('italic'));
      editor.dispatch(
          applyFormatAction(snapshot, editor.document, editor.selection));
      final target = getBlock(editor.document, ids[2])!;
      expect(target.attrs['styleId'], 'Quote');
      expect(target.attrs['marginBlockEnd'], 18);
      final run = textItemsOf(editor.document, ids[2]).single.attrs;
      expect(run['bold'], true);
      expect(run['color'], '#ff0000');
      expect(run.containsKey('italic'), isFalse);
      // One undo step.
      editor.dispatch(const UndoAction());
      expect(getBlock(editor.document, ids[2])!.attrs['styleId'], isNull);
      expect(
          textItemsOf(editor.document, ids[2]).single.attrs, {'italic': true});
    });

    test('a partial selection inside a paragraph takes characters only', () {
      final editor = _three();
      final ids = bodyBlockIds(editor.document);
      editor.dispatch(SetSelectionAction(span(ids[0], 0, ids[0], 0)));
      editor.dispatch(const SetParagraphAttrsAction({'textAlign': 'center'}));
      final snapshot = captureFormat(editor.document, editor.selection);
      editor.dispatch(SetSelectionAction(span(ids[1], 0, ids[1], 1)));
      expect(formatPainterAppliesParagraph(editor.document, editor.selection),
          isFalse);
      editor.dispatch(
          applyFormatAction(snapshot, editor.document, editor.selection));
      expect(getBlock(editor.document, ids[1])!.attrs['textAlign'], isNull);
    });
  });

  group('paragraph shortcuts', () {
    String? cmd(String key,
            {String code = '', bool shift = false, bool alt = false}) =>
        paragraphShortcutCommand(
            key: key, code: code, ctrl: true, shift: shift, alt: alt);
    test('Word key map', () {
      expect(cmd('l', code: 'KeyL'), 'align-start');
      expect(cmd('e', code: 'KeyE'), 'align-center');
      expect(cmd('r', code: 'KeyR'), 'align-end');
      expect(cmd('j', code: 'KeyJ'), 'align-justify');
      expect(cmd('1', code: 'Digit1'), 'line-spacing-1');
      expect(cmd('2', code: 'Digit2'), 'line-spacing-2');
      expect(cmd('5', code: 'Digit5'), 'line-spacing-1.5');
      expect(cmd('0', code: 'Digit0'), 'space-before');
      expect(cmd('m', code: 'KeyM'), 'indent');
      expect(cmd('M', code: 'KeyM', shift: true), 'outdent');
      expect(cmd('t', code: 'KeyT'), 'hanging-indent');
      expect(cmd('T', code: 'KeyT', shift: true), 'hanging-outdent');
      expect(cmd('q', code: 'KeyQ'), 'clear-paragraph');
      expect(cmd('1', code: 'Digit1', alt: true), 'style-Heading1');
      expect(cmd('3', code: 'Digit3', alt: true), 'style-Heading3');
      expect(cmd('N', code: 'KeyN', shift: true), 'style-Normal');
      expect(cmd('S', code: 'KeyS', shift: true), 'apply-styles');
      expect(cmd('*', code: 'Digit8', shift: true), 'formatting-marks');
      expect(cmd('b', code: 'KeyB'), isNull);
      expect(paragraphShortcutCommand(key: 'l', code: 'KeyL', ctrl: false),
          isNull);
    });
  });

  group('DOCX', () {
    test('paragraph formatting and named styles round-trip', () {
      final editor = _three();
      final ids = bodyBlockIds(editor.document);
      // Paragraph 1: keep rules, widow control, borders, shading, exact
      // line spacing.
      editor.dispatch(SetSelectionAction(span(ids[0], 0, ids[0], 0)));
      editor.dispatch(const SetParagraphAttrsAction({
        'keepWithNext': true,
        'keepLinesTogether': true,
        'widowControl': false,
        'paragraphShading': '#ffeeaa',
        'lineHeight': {'unit': 'px', 'value': 18},
        'paragraphBorders': {
          'top': {
            'style': 'double',
            'width': 1.5,
            'color': '#ff0000',
            'space': 4
          },
          'bottom': {
            'style': 'dotted',
            'width': 0.5,
            'color': '#0000ff',
            'space': 1
          },
        },
      }));
      // Paragraph 2: a built-in style + at-least spacing; a character style.
      editor.dispatch(SetSelectionAction(span(ids[1], 0, ids[1], 0)));
      editor.dispatch(const ApplyNamedStyleAction('IntenseQuote'));
      editor.dispatch(const SetParagraphAttrsAction({
        'lineHeight': {'unit': 'px', 'value': 14, 'rule': 'atLeast'},
      }));
      editor.dispatch(SetSelectionAction(span(ids[1], 0, ids[1], 2)));
      editor.dispatch(const ApplyNamedStyleAction('Strong'));
      // Paragraph 3: a custom style based on a modified built-in.
      final quote = getNamedStyle(editor.document, 'Quote')!;
      editor.dispatch(DefineNamedStyleAction(
          quote.copyWith(runAttrs: {...quote.runAttrs, 'color': '#123456'})));
      editor.dispatch(SetSelectionAction(span(ids[2], 0, ids[2], 0)));
      editor.dispatch(const DefineNamedStyleAction(
        NamedStyle(
          id: 'Destaque',
          name: 'Destaque',
          basedOn: 'Quote',
          paragraphAttrs: {'marginBlockStart': 12, 'keepWithNext': true},
          runAttrs: {'bold': true},
        ),
        applyToSelection: true,
      ));

      final bytes = encodeDocx(editor.document);
      final result = decodeDocxWithReport(bytes,
          allocator: createTestAllocator('docx-styles'));
      final back = result.state;
      final report = result.report.unsupportedFeatures;
      expect(report, isNot(contains('exact-line-spacing')));
      expect(report, isNot(contains('paragraph-borders')));
      expect(report, isNot(contains('paragraph-shading')));
      final blocks =
          bodyBlockIds(back).map((id) => getBlock(back, id)!).toList();
      expect(blocks[0].attrs, {
        'keepWithNext': true,
        'keepLinesTogether': true,
        'widowControl': false,
        'paragraphShading': '#ffeeaa',
        'lineHeight': {'unit': 'px', 'value': 18.0},
        'paragraphBorders': {
          'top': {
            'style': 'double',
            'width': 1.5,
            'color': '#ff0000',
            'space': 4.0
          },
          'bottom': {
            'style': 'dotted',
            'width': 0.5,
            'color': '#0000ff',
            'space': 1.0
          },
        },
      });
      expect(blocks[1].attrs, {
        'styleId': 'IntenseQuote',
        'lineHeight': {'unit': 'px', 'value': 14.0, 'rule': 'atLeast'},
      });
      final items = blocks[1].inlineContent!.items.whereType<TextItem>();
      expect(items.first.attrs, {'charStyle': 'Strong'});
      expect(blocks[2].attrs, {'styleId': 'Destaque'});
      final styles = getNamedStyles(back);
      expect(styles['Destaque']!.basedOn, 'Quote');
      expect(styles['Destaque']!.runAttrs, {'bold': true});
      expect(styles['Destaque']!.paragraphAttrs,
          {'marginBlockStart': 12.0, 'keepWithNext': true});
      expect(styles['Quote']!.runAttrs['color'], '#123456');
      expect(styles['Quote']!.name, builtinNamedStyle('Quote')!.name);
      expect(
          resolvedNamedStyleAttrs(styles, 'IntenseQuote').paragraph,
          resolvedNamedStyleAttrs(
                  getNamedStyles(editor.document), 'IntenseQuote')
              .paragraph);
      expect(styles['Strong']!.runAttrs, {'bold': true});
    });
  });

  group('multilevel lists', () {
    test('the 1. / 1.1. / 1.1.1. preset composes every level', () {
      final editor = _three();
      editor.dispatch(SetSelectionAction(_all(editor)));
      final preset = multilevelListPreset('legal')!;
      editor.dispatch(ApplyMultilevelListAction(preset.levels));
      final ids = bodyBlockIds(editor.document);
      expect(ids.map((id) => getBlock(editor.document, id)!.type).toSet(),
          {'list-item'});
      // Demote the 2nd and 3rd items.
      editor.dispatch(SetSelectionAction(caret(ids[1], 0)));
      editor.dispatch(const ListIndentAction());
      editor.dispatch(SetSelectionAction(caret(ids[2], 0)));
      editor.dispatch(const ListIndentAction());
      editor.dispatch(const ListIndentAction());
      final root =
          cascadePass(renderState(editor.document, componentRegistry).root);
      String? marker(BlockId id) => (_node(root, id.value)!.style).markerText;
      expect(marker(ids[0]), '1.');
      expect(marker(ids[1]), '1.1.');
      expect(marker(ids[2]), '1.1.1.');
    });

    test('a new number format for one level', () {
      final editor = stateWithText('item');
      editor.dispatch(const ToggleListAction('ordered'));
      editor.dispatch(const SetListLevelFormatAction(
          0,
          ListLevelConfig(
              style: 'upper-roman',
              start: 1,
              restart: 'after-break',
              text: '%1)')));
      final id = bodyBlockIds(editor.document).first;
      final root =
          cascadePass(renderState(editor.document, componentRegistry).root);
      expect(_node(root, id.value)!.style.markerText, 'I)');
      final listId = getBlock(editor.document, id)!.attrs['listId'] as String;
      expect(getListDef(editor.document.doc, listId)!.levels.first.text, '%1)');
    });

    test('continue and restart numbering across an interruption', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('a'));
      editor.dispatch(const ToggleListAction('ordered'));
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTextAction('b'));
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTextAction('para'));
      editor.dispatch(const ToggleListAction('ordered')); // → paragraph
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTextAction('c'));
      editor.dispatch(const ToggleListAction('ordered'));
      final ids = bodyBlockIds(editor.document);
      expect(getBlock(editor.document, ids[2])!.type, 'paragraph');
      String? marker(BlockId id) => _node(
              cascadePass(renderState(editor.document, componentRegistry).root),
              id.value)!
          .style
          .markerText;
      expect(marker(ids[3]), '1.');
      editor.dispatch(SetSelectionAction(caret(ids[3], 0)));
      editor.dispatch(const ContinueNumberingAction());
      expect(marker(ids[3]), '3.');
      editor.dispatch(const RestartNumberingAction());
      expect(marker(ids[3]), '1.');
    });
  });

  group('pagination: keep with next', () {
    final shaper = createMockShaper(8, 16);
    const page = PrintLayoutConfig(
        pageSize: PrintPageSize(600, 200),
        margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
        pageGap: 24);

    BlockBox para(String key, int lines, [Style style = const Style()]) =>
        layoutBlockText(
            key: key,
            text: ('word ' * (lines * 15)).trim(),
            ownerBlockId: BlockId(key),
            shaper: shaper,
            style: composeComputed(style, initialComputedStyle),
            inlineSize: 600);

    List<String> owners(PageBox p) => [
          for (final c in p.children)
            if (c is BlockBox) c.ownerBlockId?.value ?? c.key,
        ];

    List<PageBox> paginate(List<BlockBox> children) {
      final placed = <LayoutBox>[];
      var y = 0.0;
      for (final c in children) {
        placed.add(translateLayoutBox(c, 0, y - c.y));
        y += c.blockSize;
      }
      return paginateBlock(
          block: BlockBox(
              key: 'doc',
              inlineOffset: 0,
              blockOffset: 0,
              inlineSize: 600,
              blockSize: y,
              x: 0,
              y: 0,
              width: 600,
              height: y,
              writingMode: WritingMode.horizontalTb,
              direction: Direction.ltr,
              computedStyle: initialComputedStyle,
              children: placed),
          config: page);
    }

    test('a heading at the page bottom moves with its paragraph', () {
      // 12 lines per page: 11 lines of body, a 1-line heading, a 4-line
      // paragraph. Without the rule the heading strands on page 1.
      final plain = paginate([para('a', 11), para('h', 1), para('b', 4)]);
      expect(owners(plain.first), contains('h'));
      final kept = paginate([
        para('a', 11),
        para('h', 1, const Style(breakAfter: BreakAfter.avoid)),
        para('b', 4),
      ]);
      expect(owners(kept.first), ['a']);
      expect(owners(kept[1]).first, 'h');
    });

    test('a chain first on the page never loops', () {
      final pages = paginate([
        para('h', 1, const Style(breakAfter: BreakAfter.avoid)),
        para('b', 30),
      ]);
      expect(owners(pages.first).first, 'h');
    });
    test('formatting marks: one ¶ per paragraph end, after the text', () {
      final pages = paginate([para('a', 3), para('b', 1)]);
      final marks = formattingMarksOf(pages.first);
      expect(marks.map((m) => m.line.ownerBlockId?.value), ['a', 'b']);
      for (final m in marks) {
        expect(m.glyph, '¶');
        expect(m.rtl, isFalse);
        expect(m.inlineOffset, greaterThan(0));
        expect(m.line.isBlockBoundaryLine, isTrue);
        final lastRun = m.line.children.whereType<TextRunBox>().last;
        expect(m.inlineOffset, lastRun.x + lastRun.width);
      }
      // The mark of `b` sits on b's own line, below a's three lines.
      expect(marks[1].y, greaterThan(marks[0].y));
    });
  });
}

/// A paragraph render node (cascaded) of 30 words with [lineHeight].
ElementBox _paragraphNode(dynamic lineHeight) {
  final node = ElementBox(
    key: 'p',
    style: Style(display: Display.block, lineHeight: lineHeight),
    children: [
      TextBox(
          key: 'p/inline/0', style: const Style(), text: ('word ' * 30).trim()),
    ],
  );
  return cascadePass(node) as ElementBox;
}

List<LineBox> _lines(LayoutBox box) => switch (box) {
      LineBox() => [box],
      BlockBox(:final children) => [for (final c in children) ..._lines(c)],
      _ => const [],
    };
