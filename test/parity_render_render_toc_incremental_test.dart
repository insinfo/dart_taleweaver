// Parity port of `packages/core/src/render/render-toc-incremental.test.ts`.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/merge_block_attrs.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

final _reg = createDefaultComponentRegistry();
final _attrReg = createDefaultAttrRegistry();

const _h1 = 'h1';
const _h2 = 'h2';
const _p = 'p';
const _toc = 'toc';

ElementBox _findToc(RenderNode root) {
  ElementBox? found;
  void walk(RenderNode node) {
    if (node is! ElementBox) return;
    if (node.metadata?.tableOfContents == true) found = node;
    for (final c in node.children) {
      walk(c);
    }
  }

  walk(root);
  if (found == null) throw StateError('no TOC box');
  return found!;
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

State _docWithToc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: _h1, lastChildId: _toc),
      buildBlock(
          id: _h1,
          type: 'heading',
          parentId: 'doc',
          nextSiblingId: _p,
          attrs: {'level': 1},
          inlineContent: inlineContent([text('Introduction')])),
      buildBlock(
          id: _p,
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: _h1,
          nextSiblingId: _h2,
          inlineContent: inlineContent([text('body')])),
      buildBlock(
          id: _h2,
          type: 'heading',
          parentId: 'doc',
          prevSiblingId: _p,
          nextSiblingId: _toc,
          attrs: {'level': 2},
          inlineContent: inlineContent([text('Details')])),
      buildBlock(
          id: _toc,
          type: 'table-of-contents',
          parentId: 'doc',
          prevSiblingId: _h2),
    ]);

State _docNoToc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: _h1, lastChildId: _h2),
      buildBlock(
          id: _h1,
          type: 'heading',
          parentId: 'doc',
          nextSiblingId: _h2,
          attrs: {'level': 1},
          inlineContent: inlineContent([text('Introduction')])),
      buildBlock(
          id: _h2,
          type: 'heading',
          parentId: 'doc',
          prevSiblingId: _h1,
          attrs: {'level': 2},
          inlineContent: inlineContent([text('Details')])),
    ]);

RenderOutput _full(State d) => renderState(d, _reg, attrs: _attrReg);
RenderOutput _inc(State d, RenderOutput prev, Set<BlockId> dirty) =>
    renderStateIncremental(d, _reg,
        prev: prev, dirtyIds: dirty, attrs: _attrReg);

void main() {
  group('render — TOC incremental outline-signature perf contract', () {
    test('populates RenderOutput.outlineSignature on the full path', () {
      final out = _full(_docWithToc());
      final sig = out.outlineSignature;
      expect(sig.signature.map((e) => e.blockId).toList(),
          [const BlockId(_h1), const BlockId(_h2)]);
      expect(sig.tocAnchorIds.toList(), [const BlockId(_toc)]);
      expect(sig.signature, hasLength(2));
      final first = sig.signature[0];
      expect((first.blockId, first.level, first.text),
          (const BlockId(_h1), 1, 'Introduction'));
    });

    test(
        'REUSES the TOC RenderNode by reference when a non-heading block '
        'edits (O(1))', () {
      final document = _docWithToc();
      final prev = _full(document);
      final prevToc = _findToc(prev.root);
      final r = insertText(document,
          createPosition(const BlockId(_p), 'body'.length), ' more', {});
      expect(r.dirtyIds.contains(const BlockId(_toc)), isFalse);
      final out = _inc(r.state, prev, r.dirtyIds);
      expect(identical(_findToc(out.root), prevToc), isTrue);
      expect(identical(out.outlineSignature, prev.outlineSignature), isTrue);
    });

    test(
        'force-rebuilds the TOC (new node + new entry text) when a heading '
        'edits', () {
      final document = _docWithToc();
      final prev = _full(document);
      final prevToc = _findToc(prev.root);
      expect(_firstTextOf(prevToc.children[0]), 'Introduction');
      final r = insertText(document,
          createPosition(const BlockId(_h1), 'Introduction'.length), '!', {});
      expect(r.dirtyIds.contains(const BlockId(_toc)), isFalse);
      final out = _inc(r.state, prev, r.dirtyIds);
      final nextToc = _findToc(out.root);
      expect(identical(nextToc, prevToc), isFalse);
      expect(_firstTextOf(nextToc.children[0]), 'Introduction!');
    });

    test(
        'REUSES the TOC when a heading edit does NOT change the outline '
        '(format-only change)', () {
      final document = _docWithToc();
      final prev = _full(document);
      final prevToc = _findToc(prev.root);
      final r = mergeBlockAttrs(
          document, const BlockId(_h1), {'textAlign': 'center'});
      expect(r.dirtyIds.contains(const BlockId(_h1)), isTrue);
      final out = _inc(r.state, prev, r.dirtyIds);
      expect(identical(_findToc(out.root), prevToc), isTrue);
    });

    test(
        'no-ops on a doc with no TOC: empty tocAnchorIds; a heading edit does '
        'not crash', () {
      final document = _docNoToc();
      final prev = _full(document);
      expect(prev.outlineSignature.tocAnchorIds, isEmpty);
      final r = insertText(document,
          createPosition(const BlockId(_h1), 'Introduction'.length), '!', {});
      final out = _inc(r.state, prev, r.dirtyIds);
      expect(out.outlineSignature.signature[0].text, 'Introduction!');
      expect(out.outlineSignature.tocAnchorIds, isEmpty);
    });
  });
}
