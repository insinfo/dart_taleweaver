// Port of `packages/core/src/state/outline.test.ts` and
// `packages/core/src/state/outline-signature.test.ts`.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/outline.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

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

typedef _C = ({String id, String type, Map<String, dynamic>? attrs, String? t});

State _buildDoc(List<_C> children) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: children.isEmpty ? null : children.first.id,
          lastChildId: children.isEmpty ? null : children.last.id),
      for (var i = 0; i < children.length; i++)
        buildBlock(
          id: children[i].id,
          type: children[i].type,
          parentId: 'doc',
          prevSiblingId: i > 0 ? children[i - 1].id : null,
          nextSiblingId: i < children.length - 1 ? children[i + 1].id : null,
          attrs: children[i].attrs,
          inlineContent: inlineContent(
              children[i].t != null && children[i].t!.isNotEmpty
                  ? [text(children[i].t!)]
                  : []),
        ),
    ]);

_C _c(String id, String type, [Map<String, dynamic>? attrs, String? t]) =>
    (id: id, type: type, attrs: attrs, t: t);

List<(String, int, String)> _o(List<OutlineEntry> es) =>
    [for (final e in es) (e.blockId.value, e.level, e.text)];

State _docWithHeadingsAndToc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'h1', lastChildId: 'toc'),
      buildBlock(
          id: 'h1',
          type: 'heading',
          parentId: 'doc',
          nextSiblingId: 'p',
          attrs: {'level': 1},
          inlineContent: inlineContent([text('Introduction')])),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'h1',
          nextSiblingId: 'h2',
          inlineContent: inlineContent([text('body')])),
      buildBlock(
          id: 'h2',
          type: 'heading',
          parentId: 'doc',
          prevSiblingId: 'p',
          nextSiblingId: 'toc',
          attrs: {'level': 2},
          inlineContent: inlineContent([text('Details')])),
      buildBlock(
          id: 'toc',
          type: 'table-of-contents',
          parentId: 'doc',
          prevSiblingId: 'h2'),
    ]);

void main() {
  group('getOutline', () {
    test('lists only heading blocks, in document order, with level + text', () {
      final d = _buildDoc([
        _c('h1', 'heading', {'level': 1}, 'Chapter One'),
        _c('p1', 'paragraph', null, 'body text'),
        _c('h2', 'heading', {'level': 2}, 'Section A'),
        _c('p2', 'paragraph', null, 'more body'),
        _c('h3', 'heading', {'level': 3}, 'Subsection'),
      ]);
      expect(_o(getOutline(d)), [
        ('h1', 1, 'Chapter One'),
        ('h2', 2, 'Section A'),
        ('h3', 3, 'Subsection'),
      ]);
    });
    test('extracts the heading text', () {
      expect(
          _o(getOutline(_buildDoc([
            _c('h', 'heading', {'level': 1}, 'Chapter One')
          ]))),
          [('h', 1, 'Chapter One')]);
    });
    test('lists an empty heading with text "" (still an entry)', () {
      expect(
          _o(getOutline(_buildDoc([
            _c('h', 'heading', {'level': 2})
          ]))),
          [('h', 2, '')]);
    });
    test('reads level from attrs.level when 1–6', () {
      expect(
          getOutline(_buildDoc([
            _c('h', 'heading', {'level': 3}, 'X')
          ])).first.level,
          3);
    });
    test('defaults level to 1 for a missing level attr', () {
      expect(getOutline(_buildDoc([_c('h', 'heading', null, 'X')])).first.level,
          1);
    });
    test('defaults level to 1 for an out-of-range level (0 or 9)', () {
      expect(
          getOutline(_buildDoc([
            _c('h', 'heading', {'level': 0}, 'X')
          ])).first.level,
          1);
      expect(
          getOutline(_buildDoc([
            _c('h', 'heading', {'level': 9}, 'X')
          ])).first.level,
          1);
    });
    test('returns [] for a document with no headings', () {
      expect(
          getOutline(_buildDoc([
            _c('p1', 'paragraph', null, 'a'),
            _c('p2', 'paragraph', null, 'b'),
          ])),
          isEmpty);
    });
    test('returns [] for an empty document (single empty paragraph)', () {
      expect(getOutline(_buildDoc([_c('p', 'paragraph')])), isEmpty);
    });
    test('restricts to and orders by the given blockIds', () {
      final d = _buildDoc([
        _c('h1', 'heading', {'level': 1}, 'One'),
        _c('p', 'paragraph', null, 'body'),
        _c('h2', 'heading', {'level': 2}, 'Two'),
      ]);
      expect(
          _o(getOutline(
              d,
              const OutlineOptions(
                  blockIds: [BlockId('h2'), BlockId('p'), BlockId('h1')]))),
          [('h2', 2, 'Two'), ('h1', 1, 'One')]);
    });
    test('skips blockIds without inline content (container/non-leaf)', () {
      final d = _buildDoc([
        _c('h', 'heading', {'level': 1}, 'One')
      ]);
      expect(
          _o(getOutline(d,
              const OutlineOptions(blockIds: [BlockId('doc'), BlockId('h')]))),
          [('h', 1, 'One')]);
    });
    test(
        'embeds in a heading become CLEAN caption text, not U+FFFC / \\t / \\n',
        () {
      final d = _headingDoc([
        text('Part'),
        embed('hard-break'),
        text('One'),
        embed('tab'),
        text('Two'),
        embed('footnote-anchor', {'footnoteId': 'f1'}),
      ]);
      expect(_o(getOutline(d)), [('h', 1, 'Part One Two')]);
    });
    test(
        'heading text resolves under the suggestionView option (XR-1 parallel)',
        () {
      final d = _headingDoc([
        text('Keep '),
        text('Added', {insertionSuggestionAttr: 's1'}),
      ]);
      expect(getOutline(d).first.text, 'Keep Added');
      expect(
          getOutline(
                  d,
                  const OutlineOptions(
                      suggestionView: SuggestionView.finalView))
              .first
              .text,
          'Keep Added');
      expect(
          getOutline(
                  d,
                  const OutlineOptions(
                      suggestionView: SuggestionView.originalView))
              .first
              .text,
          'Keep ');
    });
    test(
        'a pending DELETION in a heading is kept under original, dropped under final (XR-1 mirror)',
        () {
      final d = _headingDoc([
        text('Stay'),
        text('Cut', {deletionSuggestionAttr: 'd1'}),
      ]);
      expect(
          getOutline(
                  d,
                  const OutlineOptions(
                      suggestionView: SuggestionView.finalView))
              .first
              .text,
          'Stay');
      expect(
          getOutline(
                  d,
                  const OutlineOptions(
                      suggestionView: SuggestionView.originalView))
              .first
              .text,
          'StayCut');
    });
  });

  group('computeOutlineSignature', () {
    test(
        'collects heading ids, TOC anchor ids, and the ordered (id,level,text) signature',
        () {
      final sig = computeOutlineSignature(
          _docWithHeadingsAndToc(), SuggestionView.suggesting);
      expect(sig.signature.map((e) => e.blockId),
          [const BlockId('h1'), const BlockId('h2')]);
      expect(sig.tocAnchorIds.toList(), [const BlockId('toc')]);
      expect(sig.signature, hasLength(2));
      expect(
          (sig.signature[0].level, sig.signature[0].text), (1, 'Introduction'));
      expect((sig.signature[1].level, sig.signature[1].text), (2, 'Details'));
    });
    test('EMPTY_OUTLINE_SIGNATURE is empty (no headings, no TOC anchors)', () {
      expect(emptyOutlineSignature.tocAnchorIds, isEmpty);
      expect(emptyOutlineSignature.signature, isEmpty);
    });
  });

  group('outlineSignaturesEqual', () {
    test('is true for the same signature instance and for two equal signatures',
        () {
      final d = _docWithHeadingsAndToc();
      final a = computeOutlineSignature(d, SuggestionView.suggesting);
      final b = computeOutlineSignature(d, SuggestionView.suggesting);
      expect(outlineSignaturesEqual(a, a), isTrue);
      expect(outlineSignaturesEqual(a, b), isTrue);
    });
    test("is FALSE after a heading's display text changes", () {
      final d = _docWithHeadingsAndToc();
      final before = computeOutlineSignature(d, SuggestionView.suggesting);
      final next = insertText(
          d,
          createPosition(const BlockId('h1'), 'Introduction'.length),
          '!', {}).state;
      final after = computeOutlineSignature(next, SuggestionView.suggesting);
      expect(outlineSignaturesEqual(before, after), isFalse);
      expect(after.signature[0].text, 'Introduction!');
    });
    test('is TRUE after a NON-heading change (editing a paragraph)', () {
      final d = _docWithHeadingsAndToc();
      final before = computeOutlineSignature(d, SuggestionView.suggesting);
      final next = insertText(
              d, createPosition(const BlockId('p'), 'body'.length), ' more', {})
          .state;
      final after = computeOutlineSignature(next, SuggestionView.suggesting);
      expect(outlineSignaturesEqual(before, after), isTrue);
    });
  });
}
