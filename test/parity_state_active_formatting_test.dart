// Port of `packages/core/src/state/active-formatting.test.ts`.
import 'package:taleweaver/src/core/state/active_formatting.dart';
import 'package:taleweaver/src/core/state/attrs.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

/// A single leaf block (id "p") whose inline content is [items].
State doc(
  List<(String, ReadonlyAttrs?)> items, {
  String? type,
  Map<String, dynamic>? attrs,
}) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
        id: 'p',
        type: type ?? 'paragraph',
        parentId: 'doc',
        attrs: attrs,
        inlineContent: inlineContent([for (final (t, a) in items) text(t, a)]),
      ),
    ]);

Span caret(String blockId, int offset) {
  final p = createPosition(BlockId(blockId), offset);
  return createSpan(p, p);
}

Span range(String blockId, int start, int end) => createSpan(
    createPosition(BlockId(blockId), start),
    createPosition(BlockId(blockId), end));

State twoBlocks(String t1, Map<String, dynamic>? a1, String t2,
        Map<String, dynamic>? a2) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
      buildBlock(
        id: 'p1',
        type: t1,
        parentId: 'doc',
        nextSiblingId: 'p2',
        attrs: a1,
        inlineContent: inlineContent([text('aa')]),
      ),
      buildBlock(
        id: 'p2',
        type: t2,
        parentId: 'doc',
        prevSiblingId: 'p1',
        attrs: a2,
        inlineContent: inlineContent([text('bb')]),
      ),
    ]);

void main() {
  group('getActiveFormatting — inline toggles', () {
    test('collapsed cursor inside a bold run → bold true', () {
      final document = doc([
        ('abc', {'bold': true})
      ]);
      expect(getActiveFormatting(document, caret('p', 2)).bold, true);
    });

    test('collapsed cursor inside a plain run → bold false', () {
      final document = doc([('abc', null)]);
      expect(getActiveFormatting(document, caret('p', 2)).bold, false);
    });

    test('range fully covering bold text → bold true', () {
      final document = doc([
        ('abc', {'bold': true})
      ]);
      expect(getActiveFormatting(document, range('p', 0, 3)).bold, true);
    });

    test('range half bold / half plain → bold mixed', () {
      final document = doc([
        ('ab', {'bold': true}),
        ('cd', null)
      ]);
      expect(getActiveFormatting(document, range('p', 0, 4)).bold, 'mixed');
    });

    test('range over plain text only → bold false', () {
      final document = doc([('abcd', null)]);
      expect(getActiveFormatting(document, range('p', 0, 4)).bold, false);
    });

    test(
        '#393: a run carrying BOTH underline + strikethrough reports both '
        'active', () {
      final document = doc([
        ('abc', {'underline': true, 'strikethrough': true})
      ]);
      final fmt = getActiveFormatting(document, range('p', 0, 3));
      expect(fmt.underline, true);
      expect(fmt.strikethrough, true);
    });
  });

  group('getActiveFormatting — inline values', () {
    test('range where every item carries fontSize 24 → 24', () {
      final document = doc([
        ('ab', {'fontSize': 24}),
        ('cd', {'fontSize': 24})
      ]);
      expect(getActiveFormatting(document, range('p', 0, 4)).fontSize, 24);
    });

    test('range with differing fontSize → mixed', () {
      final document = doc([
        ('ab', {'fontSize': 24}),
        ('cd', {'fontSize': 18})
      ]);
      expect(getActiveFormatting(document, range('p', 0, 4)).fontSize, 'mixed');
    });

    test('range with no fontSize attr → null', () {
      final document = doc([('abcd', null)]);
      expect(getActiveFormatting(document, range('p', 0, 4)).fontSize, isNull);
    });

    test('string value (color) common across the span → that value', () {
      final document = doc([
        ('ab', {'color': '#ff0000'}),
        ('cd', {'color': '#ff0000'})
      ]);
      expect(getActiveFormatting(document, range('p', 0, 4)).color, '#ff0000');
    });

    test('collapsed cursor reads link from the left-of-cursor item', () {
      final document = doc([
        ('link', {'link': 'https://x.test'})
      ]);
      expect(
          getActiveFormatting(document, caret('p', 4)).link, 'https://x.test');
    });

    test('textTransform uniform across the span → that value', () {
      final document = doc([
        ('ab', {'textTransform': 'uppercase'}),
        ('cd', {'textTransform': 'uppercase'}),
      ]);
      expect(getActiveFormatting(document, range('p', 0, 4)).textTransform,
          'uppercase');
    });

    test('textTransform differing across the span → mixed', () {
      final document = doc([
        ('ab', {'textTransform': 'uppercase'}),
        ('cd', {'textTransform': 'lowercase'}),
      ]);
      expect(getActiveFormatting(document, range('p', 0, 4)).textTransform,
          'mixed');
    });

    test('range with no textTransform attr → null', () {
      final document = doc([('abcd', null)]);
      expect(getActiveFormatting(document, range('p', 0, 4)).textTransform,
          isNull);
    });
  });

  group('getActiveFormatting — block attrs', () {
    test('focus block textAlign center → center', () {
      final document = doc([('abc', null)], attrs: {'textAlign': 'center'});
      expect(getActiveFormatting(document, caret('p', 1)).textAlign, 'center');
    });

    test('textAlign differing across a multi-block range → mixed', () {
      final document = twoBlocks('paragraph', {'textAlign': 'center'},
          'paragraph', {'textAlign': 'end'});
      final sel = createSpan(createPosition(const BlockId('p1'), 0),
          createPosition(const BlockId('p2'), 2));
      expect(getActiveFormatting(document, sel).textAlign, 'mixed');
    });

    test('focus block with no textAlign attr → null', () {
      final document = doc([('abc', null)]);
      expect(getActiveFormatting(document, caret('p', 1)).textAlign, isNull);
    });

    test("paragraph block → blockType 'paragraph', headingLevel null", () {
      final document = doc([('abc', null)]);
      final fmt = getActiveFormatting(document, caret('p', 1));
      expect(fmt.blockType, 'paragraph');
      expect(fmt.headingLevel, isNull);
    });

    test("heading block → blockType 'heading', headingLevel from attrs.level",
        () {
      final document =
          doc([('Title', null)], type: 'heading', attrs: {'level': 2});
      final fmt = getActiveFormatting(document, caret('p', 1));
      expect(fmt.blockType, 'heading');
      expect(fmt.headingLevel, 2);
    });

    test('paragraph + heading multi-block range → blockType mixed', () {
      final document = twoBlocks('paragraph', null, 'heading', {'level': 1});
      final sel = createSpan(createPosition(const BlockId('p1'), 0),
          createPosition(const BlockId('p2'), 2));
      expect(getActiveFormatting(document, sel).blockType, 'mixed');
    });
  });

  group('getActiveFormatting — empty block', () {
    test(
        'collapsed cursor in an empty paragraph → toggles false, values null, '
        "blockType 'paragraph'", () {
      final document = doc([('', null)]);
      final fmt = getActiveFormatting(document, caret('p', 0));
      expect(fmt.bold, false);
      expect(fmt.italic, false);
      expect(fmt.underline, false);
      expect(fmt.strikethrough, false);
      expect(fmt.fontSize, isNull);
      expect(fmt.fontFamily, isNull);
      expect(fmt.color, isNull);
      expect(fmt.backgroundColor, isNull);
      expect(fmt.link, isNull);
      expect(fmt.textTransform, isNull);
      expect(fmt.blockType, 'paragraph');
      expect(fmt.headingLevel, isNull);
      expect(fmt.textAlign, isNull);
      expect(fmt.lineHeight, isNull);
      expect(fmt.marginInlineStart, isNull);
      expect(fmt.marginBlockStart, isNull);
      expect(fmt.marginBlockEnd, isNull);
    });
  });
}
