/// Parity port of `packages/core/src/editor/actions/selection-guards.test.ts`.
library;

import 'package:taleweaver/src/core/editor/selection_guards.dart';
import 'package:taleweaver/src/core/state/block_compare.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/editor_actions_f1_helpers.dart';

const _bodyP1 = BlockId('p');
const _bodyP2 = BlockId('p2');
const _hdrP1 = BlockId('hdr-c1');

State _buildDocumentWithHeaderBody() => buildDocument(
      rootId: 'doc',
      blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p2'),
        buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p2',
          inlineContent: inlineContent([text('body text')]),
        ),
        buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p',
          inlineContent: inlineContent([text('more body')]),
        ),
      ],
      templateContents: [
        buildBlock(
          id: 'hdr-root',
          type: 'document',
          firstChildId: 'hdr-c1',
          lastChildId: 'hdr-c2',
        ),
        buildBlock(
          id: 'hdr-c1',
          type: 'paragraph',
          parentId: 'hdr-root',
          nextSiblingId: 'hdr-c2',
          inlineContent: inlineContent([text('alpha')]),
        ),
        buildBlock(
          id: 'hdr-c2',
          type: 'paragraph',
          parentId: 'hdr-root',
          prevSiblingId: 'hdr-c1',
          inlineContent: inlineContent([text('beta')]),
        ),
      ],
    );

State _buildDocumentWithTwoSections() => buildDocument(
      rootId: 'doc',
      blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 's1', lastChildId: 's2'),
        buildBlock(
          id: 's1',
          type: 'section',
          parentId: 'doc',
          nextSiblingId: 's2',
          firstChildId: 'a',
          lastChildId: 'a',
        ),
        buildBlock(
          id: 'a',
          type: 'paragraph',
          parentId: 's1',
          inlineContent: inlineContent([text('aaa')]),
        ),
        buildBlock(
          id: 's2',
          type: 'section',
          parentId: 'doc',
          prevSiblingId: 's1',
          firstChildId: 'b',
          lastChildId: 'b',
        ),
        buildBlock(
          id: 'b',
          type: 'paragraph',
          parentId: 's2',
          inlineContent: inlineContent([text('bbb')]),
        ),
      ],
    );

void main() {
  group('isCrossContextSelection', () {
    test('returns true for a main-body ↔ header-body span', () {
      final document = _buildDocumentWithHeaderBody();
      expect(isCrossContextSelection(document, span(_hdrP1, 2, _bodyP1, 3)),
          isTrue);
    });

    test('is order-independent (header focus, body anchor)', () {
      final document = _buildDocumentWithHeaderBody();
      expect(isCrossContextSelection(document, span(_bodyP1, 3, _hdrP1, 2)),
          isTrue);
    });

    test('returns false for a same-context cross-block main-body span', () {
      final document = _buildDocumentWithHeaderBody();
      expect(isCrossContextSelection(document, span(_bodyP1, 5, _bodyP2, 4)),
          isFalse);
    });

    test('returns false for a same-context span wholly within one block', () {
      final document = _buildDocumentWithHeaderBody();
      expect(isCrossContextSelection(document, span(_bodyP1, 1, _bodyP1, 4)),
          isFalse);
    });

    test(
        'returns false for a same-context cross-parent span (both in main '
        'context)', () {
      final document = _buildDocumentWithTwoSections();
      expect(
          isCrossContextSelection(
              document, span(const BlockId('a'), 1, const BlockId('b'), 1)),
          isFalse);
    });
  });

  group('expandedSpanCollapsePoint', () {
    test('returns spanStart for a same-block span', () {
      final document = _buildDocumentWithHeaderBody();
      final s = span(_bodyP1, 2, _bodyP1, 5);
      final result = expandedSpanCollapsePoint(document, s);
      expect(result, isNotNull);
      expect(result, spanStart(document, s));
    });

    test(
        'returns the delete seam for a same-parent cross-block span: (end '
        'block, start offset) — the end block survives', () {
      final document = _buildDocumentWithHeaderBody();
      expect(expandedSpanCollapsePoint(document, span(_bodyP1, 5, _bodyP2, 4)),
          createPosition(_bodyP2, 5));
    });

    test(
        'is independent of anchor/focus order (document order decides start '
        '/ end)', () {
      final document = _buildDocumentWithHeaderBody();
      expect(expandedSpanCollapsePoint(document, span(_bodyP2, 4, _bodyP1, 5)),
          createPosition(_bodyP2, 5));
    });

    test(
        'returns null for a cross-parent span (different parents → '
        'deleteRange would throw)', () {
      final document = _buildDocumentWithTwoSections();
      expect(
          expandedSpanCollapsePoint(
              document, span(const BlockId('a'), 1, const BlockId('b'), 1)),
          isNull);
    });

    test('returns null when a block does not resolve (anchor endpoint missing)',
        () {
      final document = _buildDocumentWithHeaderBody();
      expect(
          expandedSpanCollapsePoint(
              document, span(const BlockId('nonexistent'), 0, _bodyP1, 3)),
          isNull);
    });

    test('returns null when a block does not resolve (focus endpoint missing)',
        () {
      final document = _buildDocumentWithHeaderBody();
      expect(
          expandedSpanCollapsePoint(
              document, span(_bodyP1, 3, const BlockId('nonexistent'), 0)),
          isNull);
    });
  });

  group('INSERT_TEXT over a cross-parent span (across a section break)', () {
    test('is refused: a no-op, not a throw', () {
      final document = _buildDocumentWithTwoSections();
      final s = span(const BlockId('a'), 1, const BlockId('b'), 1);
      final editor = createEditor(config, document: document, selection: s);
      final before = editor.snapshot();
      editor.dispatch(const InsertTextAction('X'));
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection, s);
    });
  });
}
