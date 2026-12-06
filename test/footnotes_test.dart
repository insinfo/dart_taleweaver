import 'package:test/test.dart';
import 'package:taleweaver/src/core/footnotes/index.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/section_break.dart';
import 'package:taleweaver/src/core/state/ops/set_block_attrs.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/state.dart';

void main() {
  group('formatCounter', () {
    test('formats decimal, roman, and alpha bare (no trailing dot)', () {
      expect(formatCounter(1, 'decimal'), '1');
      expect(formatCounter(42, 'decimal'), '42');
      expect(formatCounter(4, 'lower-roman'), 'iv');
      expect(formatCounter(9, 'upper-roman'), 'IX');
      expect(formatCounter(1, 'lower-alpha'), 'a');
      expect(formatCounter(27, 'lower-alpha'), 'aa');
      expect(formatCounter(26, 'upper-alpha'), 'Z');
    });

    test('formats symbol cycle and repeats after 6', () {
      expect(formatCounter(1, 'symbol'), '*');
      expect(formatCounter(2, 'symbol'), '†');
      expect(formatCounter(3, 'symbol'), '‡');
      expect(formatCounter(4, 'symbol'), '§');
      expect(formatCounter(5, 'symbol'), '‖');
      expect(formatCounter(6, 'symbol'), '¶');
      expect(formatCounter(7, 'symbol'), '**');
      expect(formatCounter(12, 'symbol'), '¶¶');
      expect(formatCounter(13, 'symbol'), '***');
    });

    test('throws RangeError for non-positive values', () {
      expect(() => formatCounter(0, 'decimal'), throwsRangeError);
      expect(() => formatCounter(-3, 'symbol'), throwsRangeError);
    });
  });

  group('policy', () {
    test('validates reset and format literals', () {
      expect(isValidFootnoteReset('continuous'), isTrue);
      expect(isValidFootnoteReset('restart-per-section'), isTrue);
      expect(isValidFootnoteReset('restart-per-page'), isTrue);
      expect(isValidFootnoteReset('per-chapter'), isFalse);
      expect(isValidFootnoteReset(123), isFalse);

      expect(isValidFootnoteFormat('decimal'), isTrue);
      expect(isValidFootnoteFormat('lower-roman'), isTrue);
      expect(isValidFootnoteFormat('upper-roman'), isTrue);
      expect(isValidFootnoteFormat('lower-alpha'), isTrue);
      expect(isValidFootnoteFormat('upper-alpha'), isTrue);
      expect(isValidFootnoteFormat('symbol'), isTrue);
      expect(isValidFootnoteFormat('disc'), isFalse);
      expect(isValidFootnoteFormat(null), isFalse);
    });

    test('reads root attrs with independent fallback to defaults', () {
      var state = createEmptyDocument();
      final def = documentFootnotePolicy(state);
      expect(def.reset, 'continuous');
      expect(def.format, 'decimal');

      state = setBlockAttrs(state, state.rootId, const {
        'footnoteNumberingReset': 'restart-per-section',
        'footnoteNumberingFormat': 'lower-roman',
      }).state;
      final custom = documentFootnotePolicy(state);
      expect(custom.reset, 'restart-per-section');
      expect(custom.format, 'lower-roman');

      // Invalid reset falls back while valid format is preserved
      state = setBlockAttrs(state, state.rootId, const {
        'footnoteNumberingReset': 'bogus',
        'footnoteNumberingFormat': 'symbol',
      }).state;
      final partial = documentFootnotePolicy(state);
      expect(partial.reset, 'continuous');
      expect(partial.format, 'symbol');
    });
  });

  group('collectFootnoteAnchors', () {
    test('returns empty list when document has no footnotes', () {
      final state = createEmptyDocument();
      expect(collectFootnoteAnchors(state), isEmpty);
      expect(emptyFootnoteAnchors, isEmpty);
    });

    test('collects anchors in document order with nearest sectionId', () {
      var state = createEmptyDocument();
      final p1 = getBlock(state, state.rootId)!.firstChildId!;
      state = insertText(
        state,
        Position(blockId: p1, offset: 0),
        'Hello world',
        const {},
      ).state;

      state = splitBlockAtPosition(
        state,
        Position(blockId: p1, offset: 5),
        productionAllocator,
      ).state;
      // The tail keeps the split block's id (the head is the new block).
      final p2 = p1;
      final brk = applySectionBreak(
        state,
        Position(blockId: p2, offset: 0),
        productionAllocator,
      );
      state = brk.result.state;

      final sections = <BlockId>[];
      var sid = getBlock(state, state.rootId)!.firstChildId;
      while (sid != null) {
        final b = getBlock(state, sid)!;
        if (b.type == sectionBlockType) sections.add(b.id);
        sid = b.nextSiblingId;
      }
      expect(sections.length, 2);

      final sec1Para = getBlock(state, sections[0])!.firstChildId!;
      final sec2Para = getBlock(state, sections[1])!.firstChildId!;

      final fn1 = insertFootnote(
        state,
        Position(blockId: sec1Para, offset: 1),
        productionAllocator,
      );
      state = createState(rootId: state.rootId, doc: state.doc);
      final fn2 = insertFootnote(
        state,
        Position(blockId: sec1Para, offset: 3),
        productionAllocator,
      );
      state = createState(rootId: state.rootId, doc: state.doc);
      final fn3 = insertFootnote(
        state,
        Position(blockId: sec2Para, offset: 0),
        productionAllocator,
      );
      state = createState(rootId: state.rootId, doc: state.doc);

      final anchors = collectFootnoteAnchors(state);
      expect(anchors.length, 3);
      expect(anchors[0].contentBlockId, fn1.bodyRootId);
      expect(anchors[0].blockId, sec1Para);
      expect(anchors[0].sectionId, sections[0]);
      expect(anchors[1].contentBlockId, fn2.bodyRootId);
      expect(anchors[1].blockId, sec1Para);
      expect(anchors[1].sectionId, sections[0]);
      expect(anchors[2].contentBlockId, fn3.bodyRootId);
      expect(anchors[2].blockId, sec2Para);
      expect(anchors[2].sectionId, sections[1]);
    });
  });

  group('footnoteNumbers and footnoteRenumberedBlocks', () {
    final anchors = [
      const FootnoteAnchorRef(
        contentBlockId: BlockId('fn1'),
        blockId: BlockId('p1'),
        sectionId: BlockId('s1'),
      ),
      const FootnoteAnchorRef(
        contentBlockId: BlockId('fn2'),
        blockId: BlockId('p2'),
        sectionId: BlockId('s1'),
      ),
      const FootnoteAnchorRef(
        contentBlockId: BlockId('fn3'),
        blockId: BlockId('p3'),
        sectionId: BlockId('s2'),
      ),
    ];

    test('continuous numbering increments across sections', () {
      final nums = footnoteNumbers(
        anchors,
        const FootnoteNumberingPolicy(reset: 'continuous', format: 'decimal'),
      );
      expect(nums[const BlockId('fn1')]?.formatted, '1');
      expect(nums[const BlockId('fn2')]?.formatted, '2');
      expect(nums[const BlockId('fn3')]?.formatted, '3');
      expect(nums[const BlockId('fn3')]?.value, 3);
    });

    test('restart-per-section resets counter when sectionId changes', () {
      final nums = footnoteNumbers(
        anchors,
        const FootnoteNumberingPolicy(
          reset: 'restart-per-section',
          format: 'lower-roman',
        ),
      );
      expect(nums[const BlockId('fn1')]?.formatted, 'i');
      expect(nums[const BlockId('fn2')]?.formatted, 'ii');
      expect(nums[const BlockId('fn3')]?.formatted, 'i');
    });

    test('restart-per-page resets counter per page and throws on misuse', () {
      const policy = FootnoteNumberingPolicy(
        reset: 'restart-per-page',
        format: 'symbol',
      );
      expect(() => footnoteNumbers(anchors, policy), throwsStateError);
      expect(
        () => footnoteNumbers(anchors, policy, pageAssignment: const {
          BlockId('fn1'): 0,
          BlockId('fn2'): 0,
        }),
        throwsStateError,
      );

      final nums = footnoteNumbers(anchors, policy, pageAssignment: const {
        BlockId('fn1'): 0,
        BlockId('fn2'): 1,
        BlockId('fn3'): 1,
      });
      expect(nums[const BlockId('fn1')]?.formatted, '*');
      expect(nums[const BlockId('fn2')]?.formatted, '*');
      expect(nums[const BlockId('fn3')]?.formatted, '†');
    });

    test('footnoteRenumberedBlocks returns host blocks whose label changed',
        () {
      final prev = footnoteNumbers(
        anchors,
        const FootnoteNumberingPolicy(reset: 'continuous', format: 'decimal'),
      );
      final next = footnoteNumbers(
        anchors,
        const FootnoteNumberingPolicy(
          reset: 'restart-per-section',
          format: 'decimal',
        ),
      );
      // fn1 ("1" -> "1"), fn2 ("2" -> "2"), fn3 ("3" -> "1")
      expect(
        footnoteRenumberedBlocks(anchors, next, prev),
        const {BlockId('p3')},
      );
    });
  });
}
