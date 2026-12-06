// Port of packages/core/src/accessibility/build-accessibility-tree.test.ts.
//
// Dart idioms: role `img` is `AccessibilityRole.image`, `doc-footnote` is
// `AccessibilityRole.footnote`. Runs are compared through [_run], which drops
// the Dart-only `suggestionId` / `commentId` extensions.
//
// Accepted divergences (TS Yjs flow storage vs tw_doc):
// - TS storage always holds a paragraph after every block object and in an
//   empty document ("invariant I"); a Dart fixture is stored verbatim, so an
//   empty document has no children and consecutive objects are adjacent.
// - "is exported from the core barrel" — checked on the source of
//   lib/taleweaver_core.dart.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:taleweaver/src/core/accessibility/accessibility.dart';
import 'package:taleweaver/src/core/render/inline_render_key.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart'
    show crossReferenceEmbedType;
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart'
    show footnoteAnchorEmbedType;
import 'package:taleweaver/src/core/state/page_field.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

import 'support/document_builders.dart';

Map<String, Object?> _run(AccessibilityTextRun r) => {
      'text': r.text,
      'sourceOffsetStart': r.sourceOffsetStart,
      'sourceOffsetEnd': r.sourceOffsetEnd,
      if (r.emphasis != null) 'emphasis': r.emphasis,
      if (r.link != null) 'link': r.link,
      if (r.suggestion != null) 'suggestion': r.suggestion,
      if (r.inComment) 'inComment': true,
      if (r.noteref != null) 'noteref': r.noteref!.value,
      if (r.imageAlt != null) 'imageAlt': r.imageAlt,
      if (r.fieldKind != null) 'fieldKind': r.fieldKind,
      if (r.fieldKey != null) 'fieldKey': r.fieldKey,
    };

Map<String, Object?> _r(String text, int start, int end,
        [Map<String, Object?> extra = const {}]) =>
    {
      'text': text,
      'sourceOffsetStart': start,
      'sourceOffsetEnd': end,
      ...extra,
    };

List<Map<String, Object?>> _runs(AccessibilityNode n) =>
    [for (final r in n.text ?? const <AccessibilityTextRun>[]) _run(r)];

List<AccessibilityRole> _roles(List<AccessibilityNode> ns) =>
    [for (final n in ns) n.role];

const _ordered = ListDef(levels: [
  ListLevelConfig(style: 'decimal', start: 1, restart: 'after-break'),
]);

State _oneParagraph(List<InlineItem> items, {String id = 'p'}) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: id, lastChildId: id),
      buildBlock(
          id: id,
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent(items)),
    ]);

void main() {
  group('buildAccessibilityTree', () {
    test(
        'maps an empty document to a document-role root (divergence: no '
        'implicit empty paragraph)', () {
      final document = buildDocument(
          rootId: 'doc', blocks: [buildBlock(id: 'doc', type: 'document')]);
      final tree = buildAccessibilityTree(document);
      expect(tree.role, AccessibilityRole.document);
      expect(tree.sourceBlockId, const BlockId('doc'));
      expect(tree.children, isEmpty);
    });

    test(
        'renders a document with one paragraph as a paragraph node carrying '
        'its text run', () {
      final tree = buildAccessibilityTree(_oneParagraph([text('hello')]));
      expect(tree.children, hasLength(1));
      final p = tree.children[0];
      expect(p.role, AccessibilityRole.paragraph);
      expect(p.sourceBlockId, const BlockId('p'));
      expect(_runs(p), [_r('hello', 0, 5)]);
    });

    test(
        'maps heading blocks to role:heading with the level attr '
        '(out-of-range coerces to 1)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'h2', lastChildId: 'h9'),
        buildBlock(
            id: 'h2',
            type: 'heading',
            parentId: 'doc',
            attrs: {'level': 2},
            nextSiblingId: 'h9',
            inlineContent: inlineContent([text('Intro')])),
        buildBlock(
            id: 'h9',
            type: 'heading',
            parentId: 'doc',
            attrs: {'level': 9},
            prevSiblingId: 'h2',
            inlineContent: inlineContent([text('Bad')])),
      ]);
      final children = buildAccessibilityTree(document).children;
      expect(children, hasLength(2));
      expect(children[0].role, AccessibilityRole.heading);
      expect(children[0].level, 2);
      expect(children[0].sourceBlockId, const BlockId('h2'));
      expect(_runs(children[0]), [_r('Intro', 0, 5)]);
      expect(children[1].level, 1);
    });

    test(
        'uses LITERAL block offsets that span an embed even when it '
        'serializes to FEWER display chars', () {
      final runs = _runs(buildAccessibilityTree(
          _oneParagraph([text('ab'), embed('image'), text('cd')])).children[0]);
      expect(runs, hasLength(1));
      expect(runs[0]['text'], 'abcd');
      expect(runs[0]['sourceOffsetStart'], 0);
      expect(runs[0]['sourceOffsetEnd'], 5);
    });

    test('splits a link run out with its href and literal offsets', () {
      final runs = _runs(buildAccessibilityTree(_oneParagraph([
        text('see '),
        text('here', {'link': 'https://x.test'}),
        text('.'),
      ])).children[0]);
      expect(runs, [
        _r('see ', 0, 4),
        _r('here', 4, 8, {'link': 'https://x.test'}),
        _r('.', 8, 9),
      ]);
    });

    test(
        'emits a footnote-anchor as its own noteref run pointing at the body '
        'id (properties.contentBlockId)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              text('x'),
              embed(footnoteAnchorEmbedType, {'contentBlockId': 'fn1'}),
            ])),
      ], embedContents: [
        buildBlock(
            id: 'fn1',
            type: 'footnote-body',
            inlineContent: inlineContent([text('note')])),
      ]);
      final runs = _runs(buildAccessibilityTree(document).children[0]);
      expect(runs, anyElement(equals(_r('', 1, 2, {'noteref': 'fn1'}))));
      expect(runs[0], _r('x', 0, 1));
    });

    test(
        'emits one noteref run per footnote-anchor, including at offset 0 and '
        'back-to-back', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              embed(footnoteAnchorEmbedType, {'contentBlockId': 'fn1'}),
              embed(footnoteAnchorEmbedType, {'contentBlockId': 'fn2'}),
            ])),
      ], embedContents: [
        buildBlock(
            id: 'fn1',
            type: 'footnote-body',
            inlineContent: inlineContent([text('a')])),
        buildBlock(
            id: 'fn2',
            type: 'footnote-body',
            inlineContent: inlineContent([text('b')])),
      ]);
      expect(_runs(buildAccessibilityTree(document).children[0]), [
        _r('', 0, 1, {'noteref': 'fn1'}),
        _r('', 1, 2, {'noteref': 'fn2'}),
      ]);
    });

    test(
        'emits an inline-image as its own standalone imageAlt run with empty '
        'display text', () {
      expect(
          _runs(buildAccessibilityTree(_oneParagraph([
            text('see '),
            embed(inlineImageEmbedType, {'alt': 'a cat'}),
            text(' here'),
          ])).children[0]),
          [
            _r('see ', 0, 4),
            _r('', 4, 5, {'imageAlt': 'a cat'}),
            _r(' here', 5, 10),
          ]);
    });

    test(
        'defaults a missing inline-image alt to imageAlt: "" '
        '(decorative/unlabeled)', () {
      expect(
          _runs(buildAccessibilityTree(_oneParagraph([
            text('ab'),
            embed(inlineImageEmbedType, {}),
            text('cd'),
          ])).children[0]),
          [
            _r('ab', 0, 2),
            _r('', 2, 3, {'imageAlt': ''}),
            _r('cd', 3, 5),
          ]);
    });

    test("attaches emphasis from the text item's format attrs in fixed order",
        () {
      expect(
          _runs(buildAccessibilityTree(_oneParagraph([
            text('X', {'bold': true, 'italic': true})
          ])).children[0]),
          [
            _r('X', 0, 1, {
              'emphasis': ['bold', 'italic']
            })
          ]);
    });

    test(
        'tags insertion/deletion runs with provenance, and merges adjacent '
        'same-suggestion items', () {
      final runs = _runs(buildAccessibilityTree(_oneParagraph([
        text('keep '),
        text('added', {insertionSuggestionAttr: 's1'}),
        text('more', {insertionSuggestionAttr: 's1'}),
        text(' '),
        text('removed', {deletionSuggestionAttr: 's2'}),
      ])).children[0]);
      final ins = runs.where((r) => r['suggestion'] == 'insertion').toList();
      expect(ins, hasLength(1));
      expect(ins.single['text'], 'addedmore');
      final del = runs.firstWhere((r) => r['suggestion'] == 'deletion');
      expect(del['sourceOffsetStart'] as int, greaterThan(0));
    });

    test('flags runs between comment-start and comment-end as inComment', () {
      final runs = _runs(buildAccessibilityTree(_oneParagraph([
        text('a'),
        embed(commentStartEmbedType, {'commentId': 'c1'}),
        text('inside'),
        text('also-inserted', {insertionSuggestionAttr: 's3'}),
        embed(commentEndEmbedType, {'commentId': 'c1'}),
        text('b'),
      ])).children[0]);
      Map<String, Object?> find(String t) =>
          runs.firstWhere((r) => r['text'] == t);
      expect(find('inside')['inComment'], isTrue);
      expect(find('a')['inComment'], isNull);
      final joint = find('also-inserted');
      expect(joint['inComment'], isTrue);
      expect(joint['suggestion'], 'insertion');
    });

    test(
        'drops a deletion run entirely under view:final, keeping surviving '
        "runs' literal offsets", () {
      final runs = _runs(buildAccessibilityTree(
              _oneParagraph([
                text('keep'),
                text('gone', {deletionSuggestionAttr: 's2'}),
              ]),
              suggestionView: SuggestionView.finalView)
          .children[0]);
      expect(runs.firstWhere((r) => r['text'] == 'keep'), _r('keep', 0, 4));
      expect(runs.any((r) => r['suggestion'] == 'deletion'), isFalse);
      expect(runs.any((r) => r['text'] == 'gone'), isFalse);
    });

    test(
        'groups consecutive list-items sharing a listId into a synthetic list '
        'node', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'li1', lastChildId: 'p'),
        buildBlock(
            id: 'li1',
            type: 'list-item',
            parentId: 'doc',
            nextSiblingId: 'li2',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('one')])),
        buildBlock(
            id: 'li2',
            type: 'list-item',
            parentId: 'doc',
            prevSiblingId: 'li1',
            nextSiblingId: 'p',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('two')])),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'li2',
            inlineContent: inlineContent([text('after')])),
      ], listDefs: {
        'L1': _ordered
      });
      final children = buildAccessibilityTree(document).children;
      expect(_roles(children),
          [AccessibilityRole.list, AccessibilityRole.paragraph]);
      final list = children[0];
      expect(list.sourceBlockId, isNull);
      expect(list.listOrdered, isTrue);
      expect(_roles(list.children),
          [AccessibilityRole.listitem, AccessibilityRole.listitem]);
      final li0 = list.children[0];
      expect(li0.role, AccessibilityRole.listitem);
      expect(li0.level, 0);
      expect(li0.sourceBlockId, const BlockId('li1'));
      expect(_runs(li0), [_r('one', 0, 3)]);
    });

    test(
        'stamps the resolved ordinal on ORDERED listitems so AT numbers '
        'start-at/restart lists correctly (#555)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'li1',
            lastChildId: 'li2'),
        buildBlock(
            id: 'li1',
            type: 'list-item',
            parentId: 'doc',
            nextSiblingId: 'li2',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('one')])),
        buildBlock(
            id: 'li2',
            type: 'list-item',
            parentId: 'doc',
            prevSiblingId: 'li1',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('two')])),
      ], listDefs: const {
        'L1': ListDef(levels: [
          ListLevelConfig(style: 'decimal', start: 5, restart: 'after-break')
        ])
      });
      final list = buildAccessibilityTree(document).children[0];
      expect(list.children[0].listOrdinal, 5);
      expect(list.children[1].listOrdinal, 6);
    });

    test('does NOT stamp listOrdinal on UNORDERED (bullet) listitems (#555)',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'li1',
            lastChildId: 'li1'),
        buildBlock(
            id: 'li1',
            type: 'list-item',
            parentId: 'doc',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('b')])),
      ], listDefs: const {
        'L1': ListDef(levels: [
          ListLevelConfig(style: 'disc', start: 1, restart: 'after-break')
        ])
      });
      expect(
          buildAccessibilityTree(document).children[0].children[0].listOrdinal,
          isNull);
    });

    test('starts a new list when listId changes', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'a', lastChildId: 'b'),
        buildBlock(
            id: 'a',
            type: 'list-item',
            parentId: 'doc',
            nextSiblingId: 'b',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('a')])),
        buildBlock(
            id: 'b',
            type: 'list-item',
            parentId: 'doc',
            prevSiblingId: 'a',
            attrs: {'listId': 'L2', 'listLevel': 0},
            inlineContent: inlineContent([text('b')])),
      ]);
      expect(_roles(buildAccessibilityTree(document).children),
          [AccessibilityRole.list, AccessibilityRole.list]);
    });

    test(
        'nests a deeper-level list inside the preceding listitem (same '
        'listId)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'o', lastChildId: 'i'),
        buildBlock(
            id: 'o',
            type: 'list-item',
            parentId: 'doc',
            nextSiblingId: 'i',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('outer')])),
        buildBlock(
            id: 'i',
            type: 'list-item',
            parentId: 'doc',
            prevSiblingId: 'o',
            attrs: {'listId': 'L1', 'listLevel': 1},
            inlineContent: inlineContent([text('inner')])),
      ]);
      final top = buildAccessibilityTree(document).children;
      expect(_roles(top), [AccessibilityRole.list]);
      final outerList = top[0];
      expect(_roles(outerList.children), [AccessibilityRole.listitem]);
      final outerItem = outerList.children[0];
      expect(outerItem.sourceBlockId, const BlockId('o'));
      expect(_roles(outerItem.children), [AccessibilityRole.list]);
      final innerList = outerItem.children[0];
      expect(_roles(innerList.children), [AccessibilityRole.listitem]);
      expect(innerList.children[0].sourceBlockId, const BlockId('i'));
    });

    test(
        "maps table/row/cell and marks the first headerRowCount rows' cells "
        'as columnheader', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 't', lastChildId: 't'),
        buildBlock(
            id: 't',
            type: 'table',
            parentId: 'doc',
            attrs: {'headerRowCount': 1},
            firstChildId: 'r0',
            lastChildId: 'r1'),
        buildBlock(
            id: 'r0',
            type: 'table-row',
            parentId: 't',
            nextSiblingId: 'r1',
            firstChildId: 'c00',
            lastChildId: 'c00'),
        buildBlock(
            id: 'c00',
            type: 'table-cell',
            parentId: 'r0',
            firstChildId: 'c00p',
            lastChildId: 'c00p'),
        buildBlock(
            id: 'c00p',
            type: 'paragraph',
            parentId: 'c00',
            inlineContent: inlineContent([text('H')])),
        buildBlock(
            id: 'r1',
            type: 'table-row',
            parentId: 't',
            prevSiblingId: 'r0',
            firstChildId: 'c10',
            lastChildId: 'c10'),
        buildBlock(
            id: 'c10',
            type: 'table-cell',
            parentId: 'r1',
            firstChildId: 'c10p',
            lastChildId: 'c10p'),
        buildBlock(
            id: 'c10p',
            type: 'paragraph',
            parentId: 'c10',
            inlineContent: inlineContent([text('D')])),
      ]);
      final table = buildAccessibilityTree(document).children[0];
      expect(table.role, AccessibilityRole.table);
      expect(table.sourceBlockId, const BlockId('t'));
      final r0 = table.children[0], r1 = table.children[1];
      expect(r0.role, AccessibilityRole.row);
      expect(r1.role, AccessibilityRole.row);
      final r0c0 = r0.children[0];
      expect(r0c0.role, AccessibilityRole.columnheader);
      expect(r0c0.sourceBlockId, const BlockId('c00'));
      final r0c0p = r0c0.children[0];
      expect(r0c0p.role, AccessibilityRole.paragraph);
      expect(_runs(r0c0p), [_r('H', 0, 1)]);
      expect(r1.children[0].role, AccessibilityRole.cell);
    });

    test(
        'treats all cells as plain cells when headerRowCount is absent '
        '(default 0)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 't', lastChildId: 't'),
        buildBlock(
            id: 't',
            type: 'table',
            parentId: 'doc',
            firstChildId: 'r0',
            lastChildId: 'r0'),
        buildBlock(
            id: 'r0',
            type: 'table-row',
            parentId: 't',
            firstChildId: 'c00',
            lastChildId: 'c00'),
        buildBlock(
            id: 'c00',
            type: 'table-cell',
            parentId: 'r0',
            firstChildId: 'c00p',
            lastChildId: 'c00p'),
        buildBlock(
            id: 'c00p',
            type: 'paragraph',
            parentId: 'c00',
            inlineContent: inlineContent([text('x')])),
      ]);
      expect(
          buildAccessibilityTree(document)
              .children[0]
              .children[0]
              .children[0]
              .role,
          AccessibilityRole.cell);
    });

    test(
        'maps image (absent alt → name ""), horizontal-line, '
        'table-of-contents, and flattens section', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'img',
            lastChildId: 'sec'),
        buildBlock(
            id: 'img',
            type: 'image',
            parentId: 'doc',
            nextSiblingId: 'hr',
            attrs: {'src': 'x.png'}),
        buildBlock(
            id: 'hr',
            type: 'horizontal-line',
            parentId: 'doc',
            prevSiblingId: 'img',
            nextSiblingId: 'toc'),
        buildBlock(
            id: 'toc',
            type: 'table-of-contents',
            parentId: 'doc',
            prevSiblingId: 'hr',
            nextSiblingId: 'sec'),
        buildBlock(
            id: 'sec',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 'toc',
            firstChildId: 'sp',
            lastChildId: 'sp'),
        buildBlock(
            id: 'sp',
            type: 'paragraph',
            parentId: 'sec',
            inlineContent: inlineContent([text('in section')])),
      ]);
      final children = buildAccessibilityTree(document).children;
      // Divergence: no invariant-I paragraphs between the objects.
      expect(_roles(children), [
        AccessibilityRole.image,
        AccessibilityRole.separator,
        AccessibilityRole.navigation,
        AccessibilityRole.paragraph,
      ]);
      final img = children[0];
      expect(img.sourceBlockId, const BlockId('img'));
      expect(img.name, '');
      final hr = children[1];
      expect(hr.sourceBlockId, const BlockId('hr'));
      expect(hr.children, isEmpty);
      final toc = children[2];
      expect(toc.sourceBlockId, const BlockId('toc'));
      expect(toc.name, 'Table of contents');
      final para = children[3];
      expect(para.sourceBlockId, const BlockId('sp'));
      expect(_runs(para), [_r('in section', 0, 10)]);
    });

    test(
        "projects the image's model-backed alt attr as its accessible name "
        '(3 states)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'labeled',
            lastChildId: 'bare'),
        buildBlock(
            id: 'labeled',
            type: 'image',
            parentId: 'doc',
            nextSiblingId: 'deco',
            attrs: {'src': 'barn.png', 'alt': 'A red barn'}),
        buildBlock(
            id: 'deco',
            type: 'image',
            parentId: 'doc',
            prevSiblingId: 'labeled',
            nextSiblingId: 'bare',
            attrs: {'src': 'spacer.png', 'alt': ''}),
        buildBlock(
            id: 'bare',
            type: 'image',
            parentId: 'doc',
            prevSiblingId: 'deco',
            attrs: {'src': 'x.png'}),
      ]);
      final images = buildAccessibilityTree(document)
          .children
          .where((c) => c.role == AccessibilityRole.image)
          .toList();
      expect(images, hasLength(3));
      expect([
        for (final i in images) (i.sourceBlockId!.value, i.name)
      ], [
        ('labeled', 'A red barn'),
        ('deco', ''),
        ('bare', ''),
      ]);
    });

    test(
        'section is a list-grouping boundary: list-items across a section '
        'boundary are NOT merged', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 's1', lastChildId: 's3'),
        buildBlock(
            id: 's1',
            type: 'section',
            parentId: 'doc',
            nextSiblingId: 'sec',
            firstChildId: 'li1',
            lastChildId: 'li1'),
        buildBlock(
            id: 'li1',
            type: 'list-item',
            parentId: 's1',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('outer-1')])),
        buildBlock(
            id: 'sec',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 's1',
            nextSiblingId: 's3',
            firstChildId: 'li2',
            lastChildId: 'li2'),
        buildBlock(
            id: 'li2',
            type: 'list-item',
            parentId: 'sec',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('inner')])),
        buildBlock(
            id: 's3',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 'sec',
            firstChildId: 'li3',
            lastChildId: 'li3'),
        buildBlock(
            id: 'li3',
            type: 'list-item',
            parentId: 's3',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('outer-2')])),
      ]);
      final children = buildAccessibilityTree(document).children;
      expect(_roles(children), [
        AccessibilityRole.list,
        AccessibilityRole.list,
        AccessibilityRole.list,
      ]);
      expect([for (final c in children) c.children[0].sourceBlockId!.value],
          ['li1', 'li2', 'li3']);
    });

    test(
        'appends footnote bodies (doc-footnote) and template bodies '
        '(banner/contentinfo) after the main body', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            attrs: {'headerBlockId': 'hdr', 'footerBlockId': 'ftr'},
            firstChildId: 'p',
            lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('body')])),
      ], embedContents: [
        buildBlock(
            id: 'fn1',
            type: 'footnote-body',
            firstChildId: 'fp',
            lastChildId: 'fp'),
        buildBlock(
            id: 'fp',
            type: 'paragraph',
            parentId: 'fn1',
            inlineContent: inlineContent([text('note')])),
        buildBlock(
            id: 'fn2',
            type: 'footnote-body',
            firstChildId: 'fp2',
            lastChildId: 'fp2'),
        buildBlock(
            id: 'fp2',
            type: 'paragraph',
            parentId: 'fn2',
            inlineContent: inlineContent([text('note2')])),
      ], templateContents: [
        buildBlock(
            id: 'hdr',
            type: 'template-body',
            firstChildId: 'hp',
            lastChildId: 'hp'),
        buildBlock(
            id: 'hp',
            type: 'paragraph',
            parentId: 'hdr',
            inlineContent: inlineContent([text('Header')])),
        buildBlock(
            id: 'ftr',
            type: 'template-body',
            firstChildId: 'fpp',
            lastChildId: 'fpp'),
        buildBlock(
            id: 'fpp',
            type: 'paragraph',
            parentId: 'ftr',
            inlineContent: inlineContent([text('Footer')])),
      ]);
      final top = buildAccessibilityTree(document);
      expect(_roles(top.children), [
        AccessibilityRole.paragraph,
        AccessibilityRole.footnote,
        AccessibilityRole.footnote,
        AccessibilityRole.banner,
        AccessibilityRole.contentinfo,
      ]);
      final footnotes = top.children
          .where((c) => c.role == AccessibilityRole.footnote)
          .toList();
      expect(
          [for (final f in footnotes) f.sourceBlockId!.value], ['fn1', 'fn2']);
      expect(_runs(footnotes[0].children[0]), [_r('note', 0, 4)]);
      expect(_runs(footnotes[1].children[0]), [_r('note2', 0, 5)]);
      final banner =
          top.children.firstWhere((c) => c.role == AccessibilityRole.banner);
      expect(_runs(banner.children[0]), [_r('Header', 0, 6)]);
      final info = top.children
          .firstWhere((c) => c.role == AccessibilityRole.contentinfo);
      expect(_runs(info.children[0]), [_r('Footer', 0, 6)]);
    });

    test(
        'classifies a template-body as contentinfo when a block links it via '
        'footerBlockId', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', attrs: {'footerBlockId': 'ftr'}),
      ], templateContents: [
        buildBlock(
            id: 'ftr',
            type: 'template-body',
            firstChildId: 'fpp',
            lastChildId: 'fpp'),
        buildBlock(
            id: 'fpp',
            type: 'paragraph',
            parentId: 'ftr',
            inlineContent: inlineContent([text('Footer')])),
      ]);
      // Divergence: the childless doc has no implicit empty paragraph.
      expect(_roles(buildAccessibilityTree(document).children),
          [AccessibilityRole.contentinfo]);
    });

    test(
        'THROWS on an unmapped block type (a missing-from-AT node is an '
        'invisible regression)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'x', lastChildId: 'x'),
        buildBlock(
            id: 'x',
            type: 'totally-unknown-block',
            parentId: 'doc',
            inlineContent: inlineContent([text('?')])),
      ]);
      expect(
          () => buildAccessibilityTree(document),
          throwsA(predicate((e) =>
              RegExp('no accessibility role mapped', caseSensitive: false)
                  .hasMatch(e.toString()))));
    });

    test('is exported from the core barrel', () {
      // Checked on the barrel source: importing the whole barrel here would
      // couple this suite to every other subsystem's compile state.
      expect(File('lib/taleweaver_core.dart').readAsStringSync(),
          contains("export 'src/core/accessibility/accessibility.dart';"));
    });
  });

  group('collectRuns — page-valued field runs', () {
    State paragraphWith(List<InlineItem> items) =>
        _oneParagraph(items, id: 'b1');
    AccessibilityTextRun? fieldRun(State document,
            [SuggestionView view = SuggestionView.suggesting]) =>
        (buildAccessibilityTree(document, suggestionView: view)
                    .children[0]
                    .text ??
                const <AccessibilityTextRun>[])
            .where((r) => r.fieldKind != null)
            .firstOrNull;

    test(
        "emits a DISTINCT run with fieldKind + fieldKey + '' for a page-count "
        'field', () {
      final document = paragraphWith([
        text('Page '),
        embed(pageFieldEmbedType,
            {'fieldKind': 'page-count', 'numberStyle': 'decimal'}),
      ]);
      final run = fieldRun(document);
      expect(run, isNotNull);
      expect(run!.fieldKind, 'page-count');
      expect(run.text, '');
      expect(run.fieldKey, inlineRenderKey(const BlockId('b1'), 1));
      final runs = buildAccessibilityTree(document).children[0].text!;
      expect(
          runs.where((r) => r.fieldKind == null).any((r) => r.text == 'Page '),
          isTrue);
    });

    test(
        'emits fieldKind cross-ref-page for a cross-reference embed in page '
        'mode', () {
      final run = fieldRun(paragraphWith([
        embed(crossReferenceEmbedType, {'targetId': 'tgt', 'refMode': 'page'}),
      ]));
      expect(run?.fieldKind, 'cross-ref-page');
      expect(run?.text, '');
      expect(run?.fieldKey, inlineRenderKey(const BlockId('b1'), 0));
    });

    test('emits fieldKind page-number for a page-number field', () {
      final run = fieldRun(paragraphWith([
        embed(pageFieldEmbedType,
            {'fieldKind': 'page-number', 'numberStyle': 'decimal'}),
      ]));
      expect(run?.fieldKind, 'page-number');
      expect(run?.text, '');
      expect(run?.fieldKey, inlineRenderKey(const BlockId('b1'), 0));
    });

    test('does NOT mark a non-page-mode cross-reference as a field run', () {
      expect(
          fieldRun(paragraphWith([
            embed(crossReferenceEmbedType,
                {'targetId': 'tgt', 'refMode': 'label'}),
          ])),
          isNull);
    },
        skip: 'Deliberate Dart extension: every cross-reference mode is a '
            'field run carrying its resolved text (fieldKind '
            '"cross-ref-<mode>"; test/accessibility_test.dart), where TS '
            'merges a non-page cross-reference into the text run with an '
            'empty caption.');

    test(
        'fieldKey index counts an invisible suggestion-deletion item before '
        'the field', () {
      final run = fieldRun(
          paragraphWith([
            text('gone', {deletionSuggestionAttr: 's1'}),
            embed(pageFieldEmbedType,
                {'fieldKind': 'page-count', 'numberStyle': 'decimal'}),
          ]),
          SuggestionView.finalView);
      expect(run?.fieldKey, inlineRenderKey(const BlockId('b1'), 1));
    });

    test('fieldKey index counts a comment-start marker before the field', () {
      final run = fieldRun(paragraphWith([
        embed(commentStartEmbedType, {'commentId': 'c1'}),
        embed(pageFieldEmbedType,
            {'fieldKind': 'page-count', 'numberStyle': 'decimal'}),
      ]));
      expect(run?.fieldKey, inlineRenderKey(const BlockId('b1'), 1));
    });

    test('fieldKey index counts a footnote-anchor before the field', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'b1', lastChildId: 'b1'),
        buildBlock(
            id: 'b1',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              embed(footnoteAnchorEmbedType, {'contentBlockId': 'fn1'}),
              embed(pageFieldEmbedType,
                  {'fieldKind': 'page-count', 'numberStyle': 'decimal'}),
            ])),
      ], embedContents: [
        buildBlock(
            id: 'fn1',
            type: 'footnote-body',
            inlineContent: inlineContent([text('note')])),
      ]);
      expect(fieldRun(document)?.fieldKey,
          inlineRenderKey(const BlockId('b1'), 1));
    });
  });

  group('collectRuns — TOC guard (OQ1)', () {
    test(
        'a table-of-contents block emits a navigation landmark with NO field '
        'runs and does not crash', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'toc',
            lastChildId: 'toc'),
        buildBlock(id: 'toc', type: 'table-of-contents', parentId: 'doc'),
      ]);
      final nav = buildAccessibilityTree(document)
          .children
          .firstWhere((c) => c.role == AccessibilityRole.navigation);
      expect(nav.text ?? const <AccessibilityTextRun>[], isEmpty);
    });
  });
}
