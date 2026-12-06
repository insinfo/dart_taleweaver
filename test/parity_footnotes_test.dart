// Port of packages/core/src/footnotes/*.test.ts: collect-anchors,
// doc-has-footnotes, format-counter, numbering, policy.
//
// Accepted divergence (no implicit final section): a section-less block — and
// loose content before the first section — has `sectionId == null` in Dart
// (an implicit section-less run, as the print section plan treats it); TS
// migrates it into the final / following section.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/footnotes/index.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart';
import 'package:taleweaver/src/core/state/ops/merge_block_attrs.dart';
import 'package:taleweaver/src/core/state/ops/remove_block.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

EmbedItem _fn(String body) =>
    embed(footnoteAnchorEmbedType, {'contentBlockId': body});

FootnoteAnchorRef _ref(String contentBlockId, String? sectionId) =>
    FootnoteAnchorRef(
      contentBlockId: BlockId(contentBlockId),
      blockId: const BlockId('blk'),
      sectionId: sectionId == null ? null : BlockId(sectionId),
    );

(int, String)? _num(Map<BlockId, FootnoteNumber> map, String id) {
  final n = map[BlockId(id)];
  return n == null ? null : (n.value, n.formatted);
}

(String, String, String?) _anchor(FootnoteAnchorRef a) =>
    (a.contentBlockId.value, a.blockId.value, a.sectionId?.value);

State _baseDocument() => createEditor(const EditorConfig()).document;

void main() {
  // -------------------------------------------------------------------------
  // collect-anchors.test.ts
  // -------------------------------------------------------------------------
  group('collectFootnoteAnchors — no anchors', () {
    test('returns empty for a doc with no footnote embeds', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('hello world')])),
      ]);
      expect(collectFootnoteAnchors(document), isEmpty);
    });
  });

  group('collectFootnoteAnchors — document order across blocks', () {
    test('emits anchors in document order across multiple paragraphs', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p3'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('a'), _fn('fb1')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            nextSiblingId: 'p3',
            inlineContent: inlineContent([text('no anchor here')])),
        buildBlock(
            id: 'p3',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p2',
            inlineContent: inlineContent([text('b'), _fn('fb2')])),
      ], embedContents: [
        buildBlock(id: 'fb1', type: 'footnote-body'),
        buildBlock(id: 'fb2', type: 'footnote-body'),
      ]);
      final anchors = collectFootnoteAnchors(document);
      expect(anchors.map((a) => a.contentBlockId.value), ['fb1', 'fb2']);
      // Divergence: no implicit final section → sectionId null.
      expect(_anchor(anchors[0]), ('fb1', 'p1', null));
      expect(_anchor(anchors[1]), ('fb2', 'p3', null));
    });
  });

  group('collectFootnoteAnchors — multiple anchors in one block', () {
    test('emits in inlineContent order within a single block', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              text('x'),
              _fn('fbA'),
              text('y'),
              _fn('fbB'),
              text('z'),
            ])),
      ], embedContents: [
        buildBlock(id: 'fbA', type: 'footnote-body'),
        buildBlock(id: 'fbB', type: 'footnote-body'),
      ]);
      final anchors = collectFootnoteAnchors(document);
      expect(anchors.map((a) => a.contentBlockId.value), ['fbA', 'fbB']);
      expect(anchors.every((a) => a.blockId == const BlockId('p')), isTrue);
    });
  });

  group('collectFootnoteAnchors — sections', () {
    test('tags each anchor with its enclosing section id', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p0', lastChildId: 's2'),
        buildBlock(
            id: 'p0',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 's1',
            inlineContent: inlineContent([text('root '), _fn('fb0')])),
        buildBlock(
            id: 's1',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 'p0',
            nextSiblingId: 's2',
            firstChildId: 'p1',
            lastChildId: 'p1'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 's1',
            inlineContent: inlineContent([text('sec1 '), _fn('fb1')])),
        buildBlock(
            id: 's2',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 's1',
            firstChildId: 'p2',
            lastChildId: 'p2'),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 's2',
            inlineContent: inlineContent([text('sec2 '), _fn('fb2')])),
      ], embedContents: [
        buildBlock(id: 'fb0', type: 'footnote-body'),
        buildBlock(id: 'fb1', type: 'footnote-body'),
        buildBlock(id: 'fb2', type: 'footnote-body'),
      ]);
      expect(collectFootnoteAnchors(document).map(_anchor).toList(), [
        // Divergence: TS migrates the loose p0 into s1 (sectionId "s1").
        ('fb0', 'p0', null),
        ('fb1', 'p1', 's1'),
        ('fb2', 'p2', 's2'),
      ]);
    });
  });

  group('collectFootnoteAnchors — ignores non-footnote / malformed embeds', () {
    test(
        'skips embeds of other types and footnote anchors without a '
        'contentBlockId', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              embed('image', {'src': 'x.png'}),
              _fn('fbReal'),
              embed(footnoteAnchorEmbedType, {}),
              embed(footnoteAnchorEmbedType, {'contentBlockId': 42}),
            ])),
      ], embedContents: [
        buildBlock(id: 'fbReal', type: 'footnote-body'),
      ]);
      expect(
          collectFootnoteAnchors(document).map((a) => a.contentBlockId.value),
          ['fbReal']);
    });
  });

  // -------------------------------------------------------------------------
  // doc-has-footnotes.test.ts
  // -------------------------------------------------------------------------
  group('docHasFootnotes', () {
    State footnoteFree() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
          buildBlock(
              id: 'p',
              type: 'paragraph',
              parentId: 'doc',
              inlineContent: inlineContent([text('hello world')])),
        ]);

    test('is false for a freshly-built footnote-free document', () {
      expect(docHasFootnotes(footnoteFree()), isFalse);
    });

    test('is true after inserting a footnote', () {
      final r = insertFootnote(
          footnoteFree(),
          const Position(blockId: BlockId('p'), offset: 5),
          createTestAllocator('fn'));
      expect(docHasFootnotes(r.document), isTrue);
    });

    test('returns to false after deleting the only footnote', () {
      final inserted = insertFootnote(
          footnoteFree(),
          const Position(blockId: BlockId('p'), offset: 5),
          createTestAllocator('fn'));
      expect(docHasFootnotes(inserted.document), isTrue);
      final removed = removeBlock(inserted.document, const BlockId('p'));
      expect(docHasFootnotes(removed.state), isFalse);
    });

    test(
        'stays true while at least one footnote remains (two footnotes, '
        'delete one)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('first')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([text('second')])),
      ]);
      final first = insertFootnote(
          document,
          const Position(blockId: BlockId('p1'), offset: 5),
          createTestAllocator('fn1'));
      final second = insertFootnote(
          first.document,
          const Position(blockId: BlockId('p2'), offset: 6),
          createTestAllocator('fn2'));
      expect(docHasFootnotes(second.document), isTrue);
      final removed = removeBlock(second.document, const BlockId('p1'));
      expect(docHasFootnotes(removed.state), isTrue);
    });
  });

  // -------------------------------------------------------------------------
  // format-counter.test.ts
  // -------------------------------------------------------------------------
  group('formatCounter — decimal', () {
    test('formats 1-based integers verbatim', () {
      for (final n in [1, 2, 3, 10, 42, 1000]) {
        expect(formatCounter(n, 'decimal'), '$n');
      }
    });
  });

  group('formatCounter — lower-roman', () {
    test('formats the i..xii sequence', () {
      const expected = [
        'i', 'ii', 'iii', 'iv', 'v', 'vi', //
        'vii', 'viii', 'ix', 'x', 'xi', 'xii',
      ];
      for (var i = 0; i < expected.length; i++) {
        expect(formatCounter(i + 1, 'lower-roman'), expected[i]);
      }
    });

    test(
        'formats subtractive boundaries at all magnitudes (ix, xl, xc, cd, '
        'cm, 3888)', () {
      expect(formatCounter(9, 'lower-roman'), 'ix');
      expect(formatCounter(40, 'lower-roman'), 'xl');
      expect(formatCounter(49, 'lower-roman'), 'xlix');
      expect(formatCounter(90, 'lower-roman'), 'xc');
      expect(formatCounter(400, 'lower-roman'), 'cd');
      expect(formatCounter(900, 'lower-roman'), 'cm');
      expect(formatCounter(2024, 'lower-roman'), 'mmxxiv');
      expect(formatCounter(3888, 'lower-roman'), 'mmmdccclxxxviii');
    });

    test('upper-roman subtractive boundaries (CD, CM)', () {
      expect(formatCounter(400, 'upper-roman'), 'CD');
      expect(formatCounter(900, 'upper-roman'), 'CM');
      expect(formatCounter(3888, 'upper-roman'), 'MMMDCCCLXXXVIII');
    });

    test('base case n=1 is i', () {
      expect(formatCounter(1, 'lower-roman'), 'i');
    });
  });

  group('formatCounter — upper-roman', () {
    test('formats the I..XII sequence', () {
      const expected = [
        'I', 'II', 'III', 'IV', 'V', 'VI', //
        'VII', 'VIII', 'IX', 'X', 'XI', 'XII',
      ];
      for (var i = 0; i < expected.length; i++) {
        expect(formatCounter(i + 1, 'upper-roman'), expected[i]);
      }
    });

    test('formats subtractive boundaries (IX, XL)', () {
      expect(formatCounter(9, 'upper-roman'), 'IX');
      expect(formatCounter(40, 'upper-roman'), 'XL');
    });
  });

  group('formatCounter — lower-alpha (bijective base-26)', () {
    test('formats a..z', () {
      const letters = 'abcdefghijklmnopqrstuvwxyz';
      for (var i = 0; i < letters.length; i++) {
        expect(formatCounter(i + 1, 'lower-alpha'), letters[i]);
      }
    });

    test('rolls over to aa, ab, az, ba past z', () {
      expect(formatCounter(27, 'lower-alpha'), 'aa');
      expect(formatCounter(28, 'lower-alpha'), 'ab');
      expect(formatCounter(52, 'lower-alpha'), 'az');
      expect(formatCounter(53, 'lower-alpha'), 'ba');
      expect(formatCounter(702, 'lower-alpha'), 'zz');
      expect(formatCounter(703, 'lower-alpha'), 'aaa');
    });

    test('base case n=1 is a', () {
      expect(formatCounter(1, 'lower-alpha'), 'a');
    });
  });

  group('formatCounter — upper-alpha (bijective base-26)', () {
    test('formats A..Z then AA', () {
      expect(formatCounter(1, 'upper-alpha'), 'A');
      expect(formatCounter(26, 'upper-alpha'), 'Z');
      expect(formatCounter(27, 'upper-alpha'), 'AA');
      expect(formatCounter(28, 'upper-alpha'), 'AB');
      expect(formatCounter(53, 'upper-alpha'), 'BA');
    });
  });

  group('formatCounter — symbol', () {
    test('uses the traditional typographic cycle *, †, ‡, §, ‖, ¶', () {
      expect([for (var i = 1; i <= 6; i++) formatCounter(i, 'symbol')],
          ['*', '†', '‡', '§', '‖', '¶']);
    });

    test('doubles the glyph for the second cycle', () {
      expect(formatCounter(7, 'symbol'), '**');
      expect(formatCounter(8, 'symbol'), '††');
      expect(formatCounter(12, 'symbol'), '¶¶');
    });

    test('triples the glyph for the third cycle', () {
      expect(formatCounter(13, 'symbol'), '***');
      expect(formatCounter(14, 'symbol'), '†††');
      expect(formatCounter(18, 'symbol'), '¶¶¶');
    });

    test('base case n=1 is a single asterisk', () {
      expect(formatCounter(1, 'symbol'), '*');
    });
  });

  group('formatCounter — invalid input', () {
    test('throws on non-positive values', () {
      expect(() => formatCounter(0, 'decimal'), throwsA(anything));
      expect(() => formatCounter(-1, 'lower-roman'), throwsA(anything));
    });
    // "throws on non-integer values": statically impossible in Dart (`int`).
  });

  // -------------------------------------------------------------------------
  // numbering.test.ts
  // -------------------------------------------------------------------------
  group('footnoteNumbers — continuous', () {
    test('numbers 1..N in document order, never resetting across sections', () {
      final map = footnoteNumbers([
        _ref('fb0', null),
        _ref('fb1', 's1'),
        _ref('fb2', 's1'),
        _ref('fb3', 's2'),
      ], const FootnoteNumberingPolicy(reset: 'continuous', format: 'decimal'));
      expect(_num(map, 'fb0'), (1, '1'));
      expect(_num(map, 'fb1'), (2, '2'));
      expect(_num(map, 'fb2'), (3, '3'));
      expect(_num(map, 'fb3'), (4, '4'));
    });

    test('returns an empty map for no anchors', () {
      expect(
          footnoteNumbers(
              const [],
              const FootnoteNumberingPolicy(
                  reset: 'continuous', format: 'decimal')),
          isEmpty);
    });

    test('applies the format to the raw value', () {
      final map = footnoteNumbers(
          [_ref('a', null), _ref('b', null), _ref('c', null)],
          const FootnoteNumberingPolicy(
              reset: 'continuous', format: 'lower-roman'));
      expect(_num(map, 'a'), (1, 'i'));
      expect(_num(map, 'b'), (2, 'ii'));
      expect(_num(map, 'c'), (3, 'iii'));
    });
  });

  group('footnoteNumbers — restart-per-section', () {
    test('resets the counter to 1 at each section boundary', () {
      final map = footnoteNumbers(
          [
            _ref('fb0', null),
            _ref('fb1', 's1'),
            _ref('fb2', 's1'),
            _ref('fb3', 's2'),
            _ref('fb4', 's2'),
          ],
          const FootnoteNumberingPolicy(
              reset: 'restart-per-section', format: 'decimal'));
      expect([
        for (final id in ['fb0', 'fb1', 'fb2', 'fb3', 'fb4']) _num(map, id)!.$1
      ], [
        1,
        1,
        2,
        1,
        2
      ]);
    });

    test('two sections each restart at 1 (formatted)', () {
      final map = footnoteNumbers(
          [
            _ref('a1', 's1'),
            _ref('a2', 's1'),
            _ref('b1', 's2'),
          ],
          const FootnoteNumberingPolicy(
              reset: 'restart-per-section', format: 'lower-alpha'));
      expect(_num(map, 'a1'), (1, 'a'));
      expect(_num(map, 'a2'), (2, 'b'));
      expect(_num(map, 'b1'), (1, 'a'));
    });

    test('treats the implicit root section (null) as its own reset scope', () {
      final map = footnoteNumbers(
          [
            _ref('r1', null),
            _ref('r2', null),
            _ref('s', 's1'),
          ],
          const FootnoteNumberingPolicy(
              reset: 'restart-per-section', format: 'decimal'));
      expect(_num(map, 'r1')!.$1, 1);
      expect(_num(map, 'r2')!.$1, 2);
      expect(_num(map, 's')!.$1, 1);
    });
  });

  group('footnoteNumbers — restart-per-page (FN-6)', () {
    const perPage =
        FootnoteNumberingPolicy(reset: 'restart-per-page', format: 'decimal');

    test('throws a clear error when no pageAssignment is given', () {
      expect(
          () => footnoteNumbers([_ref('a', null)], perPage),
          throwsA(predicate((e) => RegExp(
                  'restart-per-page requires pageAssignment',
                  caseSensitive: false)
              .hasMatch(e.toString()))));
    });

    test('numbers anchors all on page 0 as a single 1..N sequence', () {
      final map = footnoteNumbers(
          [_ref('cb1', null), _ref('cb2', null), _ref('cb3', null)], perPage,
          pageAssignment: const {
            BlockId('cb1'): 0,
            BlockId('cb2'): 0,
            BlockId('cb3'): 0,
          });
      expect(_num(map, 'cb1'), (1, '1'));
      expect(_num(map, 'cb2'), (2, '2'));
      expect(_num(map, 'cb3'), (3, '3'));
    });

    test('resets the counter to 1 at each page boundary', () {
      final map = footnoteNumbers(
          [
            for (final id in ['cb1', 'cb2', 'cb3', 'cb4', 'cb5']) _ref(id, null)
          ],
          perPage,
          pageAssignment: const {
            BlockId('cb1'): 0,
            BlockId('cb2'): 0,
            BlockId('cb3'): 1,
            BlockId('cb4'): 2,
            BlockId('cb5'): 2,
          });
      expect(_num(map, 'cb1'), (1, '1'));
      expect(_num(map, 'cb2'), (2, '2'));
      expect(_num(map, 'cb3'), (1, '1'));
      expect(_num(map, 'cb4'), (1, '1'));
      expect(_num(map, 'cb5'), (2, '2'));
    });

    test(
        'numbers a single anchor on a non-zero page as 1 (reset fires on '
        'first anchor)', () {
      final map = footnoteNumbers([_ref('cb1', null)], perPage,
          pageAssignment: const {BlockId('cb1'): 3});
      expect(_num(map, 'cb1'), (1, '1'));
    });

    test('applies the format to per-page counters (lower-roman)', () {
      final map = footnoteNumbers(
          [
            for (final id in ['cb1', 'cb2', 'cb3', 'cb4']) _ref(id, null)
          ],
          const FootnoteNumberingPolicy(
              reset: 'restart-per-page', format: 'lower-roman'),
          pageAssignment: const {
            BlockId('cb1'): 0,
            BlockId('cb2'): 0,
            BlockId('cb3'): 1,
            BlockId('cb4'): 1,
          });
      expect(_num(map, 'cb1'), (1, 'i'));
      expect(_num(map, 'cb2'), (2, 'ii'));
      expect(_num(map, 'cb3'), (1, 'i'));
      expect(_num(map, 'cb4'), (2, 'ii'));
    });

    test(
        'throws naming the contentBlockId when an anchor is absent from '
        'pageAssignment', () {
      expect(
          () => footnoteNumbers([_ref('cb1', null), _ref('cb2', null)], perPage,
              pageAssignment: const {BlockId('cb1'): 0}),
          throwsA(predicate((e) => e.toString().contains('cb2'))));
    });
  });

  // -------------------------------------------------------------------------
  // policy.test.ts
  // -------------------------------------------------------------------------
  group('documentFootnotePolicy', () {
    State withRoot(Map<String, dynamic> attrs) {
      final document = _baseDocument();
      return mergeBlockAttrs(document, document.rootId, attrs).state;
    }

    test('defaults to continuous/decimal when the root has no policy attrs',
        () {
      final p = documentFootnotePolicy(_baseDocument());
      expect((p.reset, p.format), ('continuous', 'decimal'));
    });

    test('reads a valid reset + format from the root attrs', () {
      final p = documentFootnotePolicy(withRoot(const {
        'footnoteNumberingReset': 'restart-per-section',
        'footnoteNumberingFormat': 'lower-roman',
      }));
      expect((p.reset, p.format), ('restart-per-section', 'lower-roman'));
    });

    test('reads restart-per-page as a valid reset', () {
      expect(
          documentFootnotePolicy(withRoot(
              const {'footnoteNumberingReset': 'restart-per-page'})).reset,
          'restart-per-page');
    });

    test('falls back to continuous when reset is invalid', () {
      expect(
          documentFootnotePolicy(
              withRoot(const {'footnoteNumberingReset': 'nonsense'})).reset,
          'continuous');
    });

    test('falls back to decimal when format is invalid', () {
      expect(
          documentFootnotePolicy(
              withRoot(const {'footnoteNumberingFormat': 'klingon'})).format,
          'decimal');
    });

    test('falls back per-field independently (valid reset, invalid format)',
        () {
      final p = documentFootnotePolicy(withRoot(const {
        'footnoteNumberingReset': 'restart-per-section',
        'footnoteNumberingFormat': 42,
      }));
      expect((p.reset, p.format), ('restart-per-section', 'decimal'));
    });

    test('accepts every valid CounterFormat', () {
      for (final format in [
        'decimal',
        'lower-roman',
        'upper-roman',
        'lower-alpha',
        'upper-alpha',
        'symbol',
      ]) {
        expect(
            documentFootnotePolicy(
                withRoot({'footnoteNumberingFormat': format})).format,
            format);
      }
    });
  });
}
