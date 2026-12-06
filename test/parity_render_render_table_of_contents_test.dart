// Parity port of `packages/core/src/render/render-table-of-contents.test.ts`.
//
// TS `collectPageFields(new Map(), [cascadedToc])` is Dart
// `collectFieldSpecs` (print/layout/collect_page_fields.dart).
import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/components/table_of_contents_attrs.dart';
import 'package:taleweaver/src/core/print/layout/collect_page_fields.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

final _reg = createDefaultComponentRegistry();
final _attrReg = createDefaultAttrRegistry();

final Map<String, dynamic> _defaultAttrsRecord = {
  'levels': defaultTocAttrs.levels,
  'leader': defaultTocAttrs.leader.value,
  'showPageNumbers': defaultTocAttrs.showPageNumbers,
  'indentStep': defaultTocAttrs.indentStep,
};

ElementBox? _findToc(RenderNode root) {
  ElementBox? found;
  void walk(RenderNode node) {
    if (node is! ElementBox) return;
    if (node.metadata?.tableOfContents == true) found = node;
    for (final c in node.children) {
      walk(c);
    }
  }

  walk(root);
  return found;
}

String _firstTextOf(RenderNode node) {
  String? out;
  void walk(RenderNode n) {
    if (out != null) return;
    if (n is TextBox) {
      out = n.text;
      return;
    }
    for (final c in (n as ElementBox).children) {
      walk(c);
    }
  }

  walk(node);
  if (out == null) throw StateError('no text descendant');
  return out!;
}

ElementBox? _findPageAtom(RenderNode entry, String tocId, int i) {
  ElementBox? found;
  void walk(RenderNode node) {
    if (node is! ElementBox) return;
    if (node.key == '$tocId/toc/$i') found = node;
    for (final c in node.children) {
      walk(c);
    }
  }

  walk(entry);
  return found;
}

const _tocId = 'toc1';
const _h1Id = 'h1';
const _h2Id = 'h2';

State _docWithToc(Map<String, dynamic> tocAttrs) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: _h1Id,
          lastChildId: _tocId),
      buildBlock(
          id: _h1Id,
          type: 'heading',
          parentId: 'doc',
          nextSiblingId: 'p',
          attrs: {'level': 1},
          inlineContent: inlineContent([text('Introduction')])),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: _h1Id,
          nextSiblingId: _h2Id,
          inlineContent: inlineContent([text('body')])),
      buildBlock(
          id: _h2Id,
          type: 'heading',
          parentId: 'doc',
          prevSiblingId: 'p',
          nextSiblingId: _tocId,
          attrs: {'level': 2},
          inlineContent: inlineContent([text('Details')])),
      buildBlock(
          id: _tocId,
          type: 'table-of-contents',
          parentId: 'doc',
          prevSiblingId: _h2Id,
          attrs: tocAttrs),
    ]);

void main() {
  group('render — table-of-contents entry-subtree wiring', () {
    test(
        'synthesizes one entry line per heading (text + page atom), not the '
        'zero-height stub', () {
      final out =
          renderState(_docWithToc(_defaultAttrsRecord), _reg, attrs: _attrReg);
      final toc = _findToc(out.root)!;
      expect(toc.children, hasLength(2));
      expect(_firstTextOf(toc.children[0]), 'Introduction');
      expect(_firstTextOf(toc.children[1]), 'Details');

      final atom = _findPageAtom(toc.children[0], _tocId, 0)!;
      expect(atom.key, '$_tocId/toc/0');
      expect(atom.metadata?.embedType, crossReferenceEmbedType);
      expect(atom.metadata?.refMode, 'page');
      expect(atom.metadata?.targetId, _h1Id);
      expect(atom.children, hasLength(1));
      final placeholder = atom.children[0];
      expect(placeholder, isA<TextBox>());
      expect((placeholder as TextBox).text, isNotEmpty);
    });

    test(
        'feeds the shipped field pipeline: collectPageFields emits a '
        'cross-ref-page spec per entry, host = TOC block', () {
      final out =
          renderState(_docWithToc(_defaultAttrsRecord), _reg, attrs: _attrReg);
      final toc = _findToc(out.root)!;
      final cascadedToc = cascadePass(toc);
      final specs = collectFieldSpecs(const {}, [cascadedToc]);
      final xrefSpecs = specs.where((s) => s.isCrossRefPage).toList();
      expect(xrefSpecs, hasLength(2));
      for (final spec in xrefSpecs) {
        expect(spec.hostBlockId, const BlockId(_tocId));
      }
      expect(xrefSpecs.map((s) => s.targetId).toList(),
          [const BlockId(_h1Id), const BlockId(_h2Id)]);
    });

    test(
        'defaults the TOC options off attrs `{}` via the validators (all '
        'levels, page numbers on)', () {
      final out = renderState(_docWithToc({}), _reg, attrs: _attrReg);
      final toc = _findToc(out.root)!;
      expect(toc.children, hasLength(2));
      expect(_findPageAtom(toc.children[0], _tocId, 0), isNotNull);
    });

    test('filters by `levels`: a level-[1] TOC emits only the level-1 heading',
        () {
      final out = renderState(
          _docWithToc({
            'levels': [1]
          }),
          _reg,
          attrs: _attrReg);
      final toc = _findToc(out.root)!;
      expect(toc.children, hasLength(1));
      expect(_firstTextOf(toc.children[0]), 'Introduction');
    });

    test(
        'emits a zero-children TOC box when the document has no headings (not '
        'the stub)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: _tocId,
            lastChildId: _tocId),
        buildBlock(
            id: _tocId,
            type: 'table-of-contents',
            parentId: 'doc',
            attrs: _defaultAttrsRecord),
      ]);
      final out = renderState(document, _reg, attrs: _attrReg);
      final toc = _findToc(out.root)!;
      expect(toc.children, isEmpty);
    });
  });
}
