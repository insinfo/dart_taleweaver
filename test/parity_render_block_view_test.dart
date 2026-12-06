// Parity port of `packages/core/src/render/{block-view,inline-render-key,
// render-node,render-page-field,resolve-cross-reference,
// toc-entry-subtree}.test.ts`.
//
// Divergences: `RenderContext.document` is `RenderContext.state` in Dart;
// TS `Object.isFrozen` checks map to Dart unmodifiable lists / const styles;
// `LayoutBoxMetadata` has no value equality, so `toEqual` on metadata
// compares the populated fields.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/components/table_of_contents_attrs.dart';
import 'package:taleweaver/src/core/numbering/types.dart';
import 'package:taleweaver/src/core/render/block_view.dart';
import 'package:taleweaver/src/core/render/inline_render_key.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/render/resolve_cross_reference.dart';
import 'package:taleweaver/src/core/render/toc_entry_subtree.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart'
    show crossReferenceEmbedType;
import 'package:taleweaver/src/core/state/ops/insert_page_field.dart';
import 'package:taleweaver/src/core/state/outline.dart';
import 'package:taleweaver/src/core/state/page_field.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/tab_stops.dart';

import 'support/document_builders.dart';

class _StubContext implements RenderContext {
  @override
  final State state;
  _StubContext(this.state);
  @override
  String? footnoteNumber(BlockId contentBlockId) => null;
  @override
  CounterValue? counterValue(String scopeKey, BlockId blockId) => null;
  @override
  SuggestionView get suggestionView => SuggestionView.suggesting;
}

Map<String, Object?> _meta(LayoutBoxMetadata? m) {
  if (m == null) return const {};
  final raw = <String, Object?>{
    'tocEntry': m.tocEntry,
    'navTarget': m.navTarget,
    'embedType': m.embedType,
    'refMode': m.refMode,
    'targetId': m.targetId,
    'numberStyle': m.numberStyle,
    'fieldKind': m.fieldKind,
  };
  raw.removeWhere((_, v) => v == null);
  return raw;
}

BookmarkRange _over(String id, int len) => BookmarkRange(
    start: createPosition(BlockId(id), 0),
    end: createPosition(BlockId(id), len));

State _xrefDoc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'li', lastChildId: 'c'),
      buildBlock(
          id: 'li',
          type: 'list-item',
          parentId: 'doc',
          nextSiblingId: 'h',
          attrs: {'listId': 'L1', 'listLevel': 0},
          inlineContent: inlineContent([text('first item')])),
      buildBlock(
          id: 'h',
          type: 'heading',
          parentId: 'doc',
          prevSiblingId: 'li',
          nextSiblingId: 'c',
          attrs: {'level': 1},
          inlineContent: inlineContent([text('Title')])),
      buildBlock(id: 'c', type: 'section', parentId: 'doc', prevSiblingId: 'h'),
    ]);

const _numbering = <BlockId, CounterValue>{
  BlockId('li'): CounterValue(value: 3, formatted: '3'),
};

State _headingDoc(List<InlineItem> items) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'h', lastChildId: 'h'),
      buildBlock(
          id: 'h',
          type: 'heading',
          parentId: 'doc',
          attrs: {'level': 1},
          inlineContent: inlineContent(items)),
    ]);

ElementBox? _findPageField(RenderNode root) {
  ElementBox? found;
  void walk(RenderNode n) {
    if (n is! ElementBox) return;
    if (n.metadata?.embedType == pageFieldEmbedType) found = n;
    for (final c in n.children) {
      walk(c);
    }
  }

  walk(root);
  return found;
}

State _docWithField(String kind, [String numberStyle = 'decimal']) {
  final d = buildDocument(rootId: 'doc', blocks: [
    buildBlock(
        id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
    buildBlock(
        id: 'p',
        type: 'paragraph',
        parentId: 'doc',
        inlineContent: inlineContent([text('ab')])),
  ]);
  return insertPageField(
          d, createPosition(const BlockId('p'), 1), kind, numberStyle)
      .state;
}

OutlineEntry _entry(String id, int level, String text) =>
    OutlineEntry(blockId: BlockId(id), level: level, text: text);

TocAttrs _toc({
  List<int>? levels,
  LeaderStyle? leader,
  bool? showPageNumbers,
  double? indentStep,
}) =>
    TocAttrs(
      levels: levels ?? defaultTocAttrs.levels,
      leader: leader ?? defaultTocAttrs.leader,
      showPageNumbers: showPageNumbers ?? defaultTocAttrs.showPageNumbers,
      indentStep: indentStep ?? defaultTocAttrs.indentStep,
    );

void main() {
  // ---------------------------------------------------------------------
  // block-view.test.ts
  // ---------------------------------------------------------------------
  group('block-view (types)', () {
    final cs = initialComputedStyle;
    test('ContainerBlockView has the documented shape', () {
      final view = ContainerBlockView(
          id: const BlockId('root'),
          type: 'document',
          attrs: const {},
          computedStyle: cs);
      expect(view.kind, 'container');
      expect(view.id, const BlockId('root'));
    });

    test("LeafBlockView has inlineContent and kind === 'leaf'", () {
      final view = LeafBlockView(
          id: const BlockId('p1'),
          type: 'paragraph',
          attrs: const {},
          computedStyle: cs,
          inlineContent: const InlineContent([]));
      expect(view.kind, 'leaf');
      expect(view.inlineContent.items, isEmpty);
    });

    test('BlockView is a discriminated union (kind narrows the shape)', () {
      final BlockView view = ContainerBlockView(
          id: const BlockId('root'),
          type: 'document',
          attrs: const {},
          computedStyle: cs);
      expect(view, isA<ContainerBlockView>());
      expect(view, isNot(isA<LeafBlockView>()));
    });

    test('RenderContext provides state + footnoteNumber accessor', () {
      final stub = _StubContext(buildFlowDoc(const [P('p')]));
      expect(stub.footnoteNumber(const BlockId('x')), isNull);
      expect(stub.state, isNotNull);
    });
  });

  // ---------------------------------------------------------------------
  // inline-render-key.test.ts
  // ---------------------------------------------------------------------
  group('inlineRenderKey', () {
    test(r'formats ${blockId}/inline/${i}', () {
      expect(inlineKeySeparator, '/inline/');
      expect(inlineRenderKey(const BlockId('blk'), 3), 'blk/inline/3');
      expect(inlineRenderKey(const BlockId('blk'), 0), 'blk/inline/0');
    });
  });

  // ---------------------------------------------------------------------
  // render-node.test.ts
  // ---------------------------------------------------------------------
  group('ElementBox', () {
    test('constructs with key, style, children', () {
      final box =
          createElementBox('k1', const Style(display: Display.block), []);
      expect(box.type, 'element');
      expect(box.key, 'k1');
      expect(box.style.display, Display.block);
      expect(box.children, isEmpty);
    });

    test('accepts metadata', () {
      final box = createElementBox(
          'k1',
          const Style(),
          [],
          const LayoutBoxMetadata(
              image: ImageMetadata(src: 'x.png', width: 10, height: 20)));
      expect(box.metadata!.image!.src, 'x.png');
      expect(box.metadata!.image!.width, 10);
      expect(box.metadata!.image!.height, 20);
    });

    test('freezes the result', () {
      final box = createElementBox('k1', const Style(), []);
      expect(() => box.children.add(createTextBox('t', const Style(), 'x')),
          throwsUnsupportedError);
    });
  });

  group('TextBox', () {
    test('constructs with key, style, text', () {
      final box = createTextBox('k1', const Style(), 'hello');
      expect(box.type, 'text');
      expect(box.text, 'hello');
    });
  });

  group('RenderNode union', () {
    test('can be narrowed by .type', () {
      final nodes = <RenderNode>[
        createElementBox('a', const Style(), []),
        createTextBox('b', const Style(), 'x'),
      ];
      expect(nodes.whereType<ElementBox>(), hasLength(1));
      expect(nodes.whereType<TextBox>(), hasLength(1));
      expect(nodes.where((n) => n.type == 'element'), hasLength(1));
      expect(nodes.where((n) => n.type == 'text'), hasLength(1));
    });
  });

  // ---------------------------------------------------------------------
  // render-page-field.test.ts
  // ---------------------------------------------------------------------
  group('render — page-field placeholder wiring', () {
    final reg = createDefaultComponentRegistry();
    final attrReg = createDefaultAttrRegistry();

    test(
        'renders a page-number field as an inline-block atom with reserved '
        'placeholder glyphs + metadata', () {
      final out =
          renderState(_docWithField('page-number'), reg, attrs: attrReg);
      final atom = _findPageField(out.root)!;
      expect(atom.style.display, Display.inlineBlock);
      expect(atom.children, hasLength(1));
      final child = atom.children.single;
      expect(child, isA<TextBox>());
      expect((child as TextBox).text, '00');
      expect(atom.metadata!.embedType, pageFieldEmbedType);
      expect(atom.metadata!.fieldKind, 'page-number');
      expect(atom.metadata!.numberStyle, 'decimal');
    });

    test('carries page-count + a non-default numberStyle in metadata', () {
      final out = renderState(_docWithField('page-count', 'lower-roman'), reg,
          attrs: attrReg);
      final atom = _findPageField(out.root)!;
      expect(atom.metadata!.fieldKind, 'page-count');
      expect(atom.metadata!.numberStyle, 'lower-roman');
    });
  });

  // ---------------------------------------------------------------------
  // resolve-cross-reference.test.ts
  // ---------------------------------------------------------------------
  group('resolveCrossReference', () {
    test(
        'number mode → the target\'s formatted counter from the numbering map '
        '(view-independent)', () {
      final target =
          CrossReferenceProps(range: _over('li', 10), refMode: 'number');
      expect(resolveCrossReference(_xrefDoc(), _numbering, target), '3');
      expect(
          resolveCrossReference(_xrefDoc(), _numbering, target,
              view: SuggestionView.finalView),
          '3');
      expect(
          resolveCrossReference(_xrefDoc(), _numbering, target,
              view: SuggestionView.originalView),
          '3');
    });

    test(
        "number mode, the bookmark start's paragraph is not numbered → "
        'broken-ref', () {
      expect(
          resolveCrossReference(_xrefDoc(), _numbering,
              CrossReferenceProps(range: _over('h', 5), refMode: 'number')),
          brokenCrossReferenceText);
    });

    test("text mode → the target block's full text", () {
      final d = _xrefDoc();
      expect(
          resolveCrossReference(d, _numbering,
              CrossReferenceProps(range: _over('h', 5), refMode: 'text')),
          'Title');
      expect(
          resolveCrossReference(d, _numbering,
              CrossReferenceProps(range: _over('li', 10), refMode: 'text')),
          'first item');
      expect(
          resolveCrossReference(
              d,
              _numbering,
              CrossReferenceProps(
                  range: BookmarkRange(
                      start: createPosition(const BlockId('li'), 6),
                      end: createPosition(const BlockId('li'), 10)),
                  refMode: 'text')),
          'item');
    });

    test('text mode, an empty bookmark → empty string (it EXISTS — not broken)',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([])),
      ]);
      expect(
          resolveCrossReference(d, _numbering,
              CrossReferenceProps(range: _over('p', 0), refMode: 'text')),
          '');
    });

    test(
        'text mode → embeds in the target contribute CLEAN caption text, not '
        r'U+FFFC / \t / \n (XR-2)', () {
      final d = _headingDoc([
        text('Part'),
        embed('hard-break'),
        text('One'),
        embed('tab'),
        text('Two'),
        embed('footnote-anchor', {'footnoteId': 'f1'}),
      ]);
      expect(
          resolveCrossReference(d, _numbering,
              CrossReferenceProps(range: _over('h', 14), refMode: 'text')),
          'Part One Two');
    });

    test(
        'text mode resolves under the render suggestionView — final/original '
        'preview (XR-1)', () {
      final d = _headingDoc([
        text('Keep '),
        text('Added', {insertionSuggestionAttr: 's1'}),
      ]);
      final target =
          CrossReferenceProps(range: _over('h', 10), refMode: 'text');
      expect(resolveCrossReference(d, _numbering, target), 'Keep Added');
      expect(
          resolveCrossReference(d, _numbering, target,
              view: SuggestionView.finalView),
          'Keep Added');
      expect(
          resolveCrossReference(d, _numbering, target,
              view: SuggestionView.originalView),
          'Keep ');
    });

    test(
        'text mode under original view, a pending DELETION in the target is '
        'KEPT (XR-1 mirror)', () {
      final d = _headingDoc([
        text('Stay'),
        text('Cut', {deletionSuggestionAttr: 'd1'}),
      ]);
      final target = CrossReferenceProps(range: _over('h', 7), refMode: 'text');
      expect(
          resolveCrossReference(d, _numbering, target,
              view: SuggestionView.finalView),
          'Stay');
      expect(
          resolveCrossReference(d, _numbering, target,
              view: SuggestionView.originalView),
          'StayCut');
    });
  });

  // ---------------------------------------------------------------------
  // toc-entry-subtree.test.ts
  // ---------------------------------------------------------------------
  group('buildTocEntrySubtree', () {
    const tocId = BlockId('toc1');

    test(
        'emits one entry-line block per outline entry whose level ∈ '
        'attrs.levels (dense indices)', () {
      final boxes = buildTocEntrySubtree([
        _entry('h1', 1, 'Intro'),
        _entry('h2', 3, 'Deep'),
        _entry('h3', 2, 'Body'),
      ], _toc(levels: [1, 2]), tocId);
      expect(boxes, hasLength(2));
      expect(boxes[0].key, 'toc1/entry/0');
      expect(boxes[1].key, 'toc1/entry/1');
      expect(boxes[1].metadata!.navTarget, const BlockId('h3'));
    });

    test(
        'entry-line block: block display, margin per level, content-edge tab '
        'stop, nav metadata', () {
      final boxes = buildTocEntrySubtree(
          [_entry('hA', 1, 'One'), _entry('hB', 3, 'Three')],
          _toc(levels: [1, 2, 3], indentStep: 18, leader: LeaderStyle.dot),
          tocId);
      final first = boxes[0];
      expect(first.style.display, Display.block);
      expect(first.style.marginInlineStart, const LengthValue(Length.px(0)));
      expect(first.style.tabStops, [
        const TabStop(
            position: 0,
            alignment: TabAlignment.contentEdge,
            leader: LeaderStyle.dot),
      ]);
      expect(_meta(first.metadata),
          {'tocEntry': true, 'navTarget': const BlockId('hA')});
      final second = boxes[1];
      expect(
          second.style.marginInlineStart, const LengthValue(Length.px(2 * 18)));
      expect(_meta(second.metadata),
          {'tocEntry': true, 'navTarget': const BlockId('hB')});
    });

    test(
        'children: text run, tab box, page atom (showPageNumbers default true)',
        () {
      final boxes =
          buildTocEntrySubtree([_entry('hA', 2, 'Chapter')], _toc(), tocId);
      final block = boxes[0];
      expect(block.children, hasLength(3));
      final textRun = block.children[0] as TextBox;
      expect(textRun.key, 'toc1/entry/0/text');
      expect(textRun.text, 'Chapter');
      final tabBox = block.children[1] as ElementBox;
      expect(tabBox.key, 'toc1/entry/0/tab');
      expect(tabBox.style.display, Display.inlineBlock);
      expect(tabBox.style.inlineSize, const Length.px(0));
      expect(tabBox.metadata!.embedType, 'tab');
      final pageAtom = block.children[2] as ElementBox;
      expect(pageAtom.key, 'toc1/toc/0');
      expect(pageAtom.style.display, Display.inlineBlock);
      expect(_meta(pageAtom.metadata), {
        'embedType': crossReferenceEmbedType,
        'refMode': 'page',
        'targetId': 'hA',
        'numberStyle': 'decimal',
      });
      expect(pageAtom.children, hasLength(1));
      final placeholder = pageAtom.children[0] as TextBox;
      expect(placeholder.key, 'toc1/toc/0/0');
      expect(placeholder.text, '0' * pageFieldReservedGlyphs);
    });

    test(
        'showPageNumbers:false → only the text run, no tab stops, nav '
        'metadata preserved', () {
      final boxes = buildTocEntrySubtree(
          [_entry('hA', 1, 'Solo')], _toc(showPageNumbers: false), tocId);
      final block = boxes[0];
      expect(block.children, hasLength(1));
      expect((block.children[0] as TextBox).text, 'Solo');
      expect(block.style.tabStops, isNull);
      expect(_meta(block.metadata),
          {'tocEntry': true, 'navTarget': const BlockId('hA')});
    });

    test('empty outline → []', () {
      expect(buildTocEntrySubtree(const [], defaultTocAttrs, tocId), isEmpty);
    });

    test('all entries filtered out → []', () {
      expect(
          buildTocEntrySubtree(
              [_entry('hA', 4, 'Deep')], _toc(levels: [1, 2]), tocId),
          isEmpty);
    });
  });
}
