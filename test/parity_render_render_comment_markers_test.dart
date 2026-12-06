// Parity port of `packages/core/src/render/render-comment-markers.test.ts`.
//
// The IFC offset test lays out through the real Dart print pipeline
// (`layoutPages` from the cursor parity fixtures: one tall zero-margin page
// with `createMockShaper(8, 16)`), the counterpart of TS
// `positionTreeForTest(layoutTree(root, 800, shaper, widePage))`.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/style.dart';

import 'print_cursor_parity_helpers.dart' show layoutPages;
import 'support/document_builders.dart';

final _reg = createDefaultComponentRegistry();
final _attrReg = createDefaultAttrRegistry();

String _allText(RenderNode root) {
  final parts = StringBuffer();
  void walk(RenderNode node) {
    if (node is TextBox) {
      parts.write(node.text);
      return;
    }
    for (final c in (node as ElementBox).children) {
      walk(c);
    }
  }

  walk(root);
  return parts.toString();
}

List<ElementBox> _embedBoxesOf(RenderNode root, String embedType) {
  final found = <ElementBox>[];
  void walk(RenderNode node) {
    if (node is! ElementBox) return;
    if (node.metadata?.embedType == embedType) found.add(node);
    for (final c in node.children) {
      walk(c);
    }
  }

  walk(root);
  return found;
}

State _doc(List<InlineItem> items) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent(items)),
    ]);

void main() {
  group('render — comment-range markers are zero-width inline-block atoms', () {
    test(
        'emits one zero-width inline-block atom per marker (no glyph, no '
        'U+FFFC)', () {
      final document = _doc([
        text('hello '),
        embed(commentStartEmbedType, {'commentId': 'c1'}),
        text('world'),
        embed(commentEndEmbedType, {'commentId': 'c1'}),
      ]);
      final out = renderState(document, _reg, attrs: _attrReg);
      final startBoxes = _embedBoxesOf(out.root, commentStartEmbedType);
      final endBoxes = _embedBoxesOf(out.root, commentEndEmbedType);
      expect(startBoxes, hasLength(1));
      expect(endBoxes, hasLength(1));
      for (final box in [...startBoxes, ...endBoxes]) {
        expect(box.style.display, Display.inlineBlock);
        expect(box.style.inlineSize, const Length.px(0));
        expect(box.children, isEmpty);
      }
      expect(_allText(out.root), 'hello world');
      expect(_allText(out.root), isNot(contains('￼')));
    });

    test('a block containing ONLY comment markers contributes no visible glyph',
        () {
      final document = _doc([
        embed(commentStartEmbedType, {'commentId': 'c1'}),
        embed(commentEndEmbedType, {'commentId': 'c1'}),
      ]);
      final out = renderState(document, _reg, attrs: _attrReg);
      expect(_embedBoxesOf(out.root, commentStartEmbedType), hasLength(1));
      expect(_embedBoxesOf(out.root, commentEndEmbedType), hasLength(1));
      expect(_allText(out.root), '');
    });
  });

  group(
      'render — comment markers preserve the offset↔box 1:1 IFC invariant '
      '(#407)', () {
    test(
        "line.inlineOffsetEnd covers all text chars + markers ('hello ' + "
        "start + 'world' + end)", () {
      final document = _doc([
        text('hello '),
        embed(commentStartEmbedType, {'commentId': 'c1'}),
        text('world'),
        embed(commentEndEmbedType, {'commentId': 'c1'}),
      ]);
      final pages = layoutPages(document, inlineSize: 800);
      final lines =
          getPagesLineIndex(pages).byBlock[const BlockId('p')] ?? const [];
      expect(lines, hasLength(1));
      final line = lines[0].line;
      const stateLength = 'hello '.length + 1 + 'world'.length + 1;
      expect(stateLength, 13);
      expect(line.inlineOffsetStart, 0);
      expect(line.inlineOffsetEnd, stateLength);
    });
  });
}
