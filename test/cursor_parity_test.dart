// Parity port of `packages/core/src/cursor/*.test.ts` (cursor-ops,
// grapheme-utils, object-range, object-selection, paragraph-mark,
// selection). One Dart test per TS `it`, grouped by TS file.
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/cursor/cursor_ops.dart';
import 'package:taleweaver/src/core/cursor/grapheme_utils.dart';
import 'package:taleweaver/src/core/cursor/object_range.dart';
import 'package:taleweaver/src/core/cursor/object_selection.dart';
import 'package:taleweaver/src/core/cursor/paragraph_mark.dart';
import 'package:taleweaver/src/core/cursor/selection.dart' as cursor_sel;
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_kinds.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/build_state_from_blocks.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

Position at(String b, int o) => Position(blockId: BlockId(b), offset: o);
Span span(Position a, Position f) => Span(anchor: a, focus: f);

/// Spec for [doc]: `inline == null` means container / atomic leaf.
class _S {
  final String id;
  final String type;
  final String? parent;
  final InlineContent? inline;
  final Map<String, dynamic> attrs;
  const _S(this.id, this.type,
      {this.parent, this.inline, this.attrs = const {}});
}

List<Block> _lower(List<_S> specs) {
  final kids = <String, List<String>>{};
  for (final s in specs) {
    if (s.parent != null) (kids[s.parent!] ??= []).add(s.id);
  }
  return [
    for (final s in specs)
      () {
        final sib = s.parent == null ? null : kids[s.parent!]!;
        final i = sib?.indexOf(s.id) ?? -1;
        final own = kids[s.id] ?? const <String>[];
        return Block(
          id: BlockId(s.id),
          type: s.type,
          attrs: s.attrs,
          parentId: s.parent == null ? null : BlockId(s.parent!),
          prevSiblingId: i > 0 ? BlockId(sib![i - 1]) : null,
          nextSiblingId:
              sib != null && i < sib.length - 1 ? BlockId(sib[i + 1]) : null,
          firstChildId: own.isEmpty ? null : BlockId(own.first),
          lastChildId: own.isEmpty ? null : BlockId(own.last),
          inlineContent: s.inline,
        );
      }(),
  ];
}

/// TS `buildDocument` (sibling/child pointers derived from spec order).
State doc(List<_S> blocks, {List<_S> templateContents = const []}) =>
    buildStateFromBlocks(BuildStateFromBlocksArgs(
      rootId: BlockId(blocks.first.id),
      blocks: _lower(blocks),
      templateContents:
          templateContents.isEmpty ? null : _lower(templateContents),
    ));

InlineContent ic(List<InlineItem> items) => InlineContent(items);
TextItem t(String s) => TextItem(text: s);
EmbedItem embed(String type, Map<String, dynamic> props) =>
    EmbedItem(embedType: type, attrs: props);

State onePara(String text) => doc([
      const _S('doc', 'document'),
      _S('p', 'paragraph',
          parent: 'doc', inline: ic([if (text.isNotEmpty) t(text)])),
    ]);

State onePara2(List<InlineItem> items) => doc([
      const _S('doc', 'document'),
      _S('p', 'paragraph', parent: 'doc', inline: ic(items)),
    ]);

State twoParas(String a, String b) => doc([
      const _S('doc', 'document'),
      _S('p1', 'paragraph', parent: 'doc', inline: ic([t(a)])),
      _S('p2', 'paragraph', parent: 'doc', inline: ic([t(b)])),
    ]);

void main() {
  // ── cursor-ops.test.ts ───────────────────────────────────────────────────
  group('cursor-ops: moveByCharacter (new) — within text', () {
    test('advances forward by one ASCII grapheme', () {
      expect(
          moveByCharacter(onePara('hello'), at('p', 0), 'forward'), at('p', 1));
    });
    test('retreats backward by one ASCII grapheme', () {
      expect(moveByCharacter(onePara('hello'), at('p', 3), 'backward'),
          at('p', 2));
    });
    test('treats a flag emoji (4 UTF-16 code units) as one step', () {
      expect(moveByCharacter(onePara('🇺🇸hi'), at('p', 0), 'forward'),
          at('p', 4));
    });
    test('retreats across an emoji as one step', () {
      expect(moveByCharacter(onePara('🇺🇸hi'), at('p', 4), 'backward'),
          at('p', 0));
    });
  });

  group('cursor-ops: moveByCharacter (new) — embed handling', () {
    State withEmbed() => onePara2([
          t('ab'),
          embed('fn-anchor', {'contentBlockId': 'fn1'}),
          t('cd'),
        ]);
    test('advances past an embed by 1 offset unit', () {
      expect(moveByCharacter(withEmbed(), at('p', 2), 'forward'), at('p', 3));
    });
    test('retreats past an embed by 1 offset unit', () {
      expect(moveByCharacter(withEmbed(), at('p', 3), 'backward'), at('p', 2));
    });
  });

  group('cursor-ops: moveByCharacter (new) — cross-block', () {
    test('advances from end-of-block to offset 0 of next block', () {
      expect(moveByCharacter(twoParas('hi', 'yo'), at('p1', 2), 'forward'),
          at('p2', 0));
    });
    test('retreats from offset 0 to end-of-content of previous block', () {
      expect(moveByCharacter(twoParas('hi', 'yo'), at('p2', 0), 'backward'),
          at('p1', 2));
    });
    test('returns input unchanged at start-of-document (backward)', () {
      expect(
          moveByCharacter(onePara('hi'), at('p', 0), 'backward'), at('p', 0));
    });
    test('returns input unchanged at end-of-document (forward)', () {
      expect(moveByCharacter(onePara('hi'), at('p', 2), 'forward'), at('p', 2));
    });
    test('returns input unchanged for unknown blockId', () {
      final d = doc([const _S('doc', 'document')]);
      expect(moveByCharacter(d, at('missing', 0), 'forward'), at('missing', 0));
    });
  });

  group('cursor-ops: moveByWord (new)', () {
    test('advances forward to end of next word within a text item', () {
      expect(moveByWord(onePara('hello world'), at('p', 0), 'forward'),
          at('p', 5));
    });
    test(
        'retreats backward to start of current/previous word within a text item',
        () {
      expect(moveByWord(onePara('hello world'), at('p', 8), 'backward'),
          at('p', 6));
    });
    test('crosses block boundary to offset 0 when at end of last word in block',
        () {
      expect(moveByWord(twoParas('hello', 'world'), at('p1', 5), 'forward'),
          at('p2', 0));
    });
    test(
        'crosses block boundary backward from offset 0 to last word start of previous block',
        () {
      expect(
          moveByWord(twoParas('hello there', 'world'), at('p2', 0), 'backward'),
          at('p1', 6));
    });
    test('treats an embed as a word boundary (forward stops just before embed)',
        () {
      final d = onePara2([
        t('hello'),
        embed('fn-anchor', {'contentBlockId': 'x'}),
        t('world'),
      ]);
      expect(moveByWord(d, at('p', 0), 'forward'), at('p', 5));
    });
    test('returns input unchanged at document boundaries', () {
      final d = onePara('hi');
      expect(moveByWord(d, at('p', 0), 'backward'), at('p', 0));
      expect(moveByWord(d, at('p', 2), 'forward'), at('p', 2));
    });
  });

  group('cursor-ops: selectWord (new)', () {
    test('returns the span of the word at the position', () {
      final s = selectWord(onePara('hello world'), at('p', 3));
      expect(s.anchor, at('p', 0));
      expect(s.focus, at('p', 5));
    });
    test('falls back to preceding word when position is on whitespace', () {
      final s = selectWord(onePara('hello world'), at('p', 5));
      expect(s.anchor, at('p', 0));
      expect(s.focus, at('p', 5));
    });
    test('returns a collapsed span on an empty block', () {
      final s = selectWord(onePara(''), at('p', 0));
      expect(s.anchor, at('p', 0));
      expect(s.focus, at('p', 0));
    });
    test('returns a collapsed span when position falls on an embed', () {
      final d = onePara2([
        embed('fn-anchor', {'contentBlockId': 'x'})
      ]);
      final s = selectWord(d, at('p', 0));
      expect(s.anchor, at('p', 0));
      expect(s.focus, at('p', 0));
    });
    test(
        'uses the lastWord fallback when position is squarely inside whitespace',
        () {
      final s = selectWord(onePara('hello  world'), at('p', 6));
      expect(s.anchor, at('p', 0));
      expect(s.focus, at('p', 5));
    });
  });

  group('cursor-ops: expandSelection (new)', () {
    test('moves focus forward by one grapheme, anchor unchanged', () {
      final out = expandSelection(
          onePara('hello'), span(at('p', 2), at('p', 2)), 'forward');
      expect(out.anchor, at('p', 2));
      expect(out.focus, at('p', 3));
    });
    test('moves focus backward by one grapheme, anchor unchanged', () {
      final out = expandSelection(
          onePara('hello'), span(at('p', 0), at('p', 3)), 'backward');
      expect(out.anchor, at('p', 0));
      expect(out.focus, at('p', 2));
    });
    test('crosses block boundary when focus is at block end', () {
      final out = expandSelection(
          twoParas('hi', 'yo'), span(at('p1', 0), at('p1', 2)), 'forward');
      expect(out.anchor, at('p1', 0));
      expect(out.focus, at('p2', 0));
    });
  });

  // ── grapheme-utils.test.ts ───────────────────────────────────────────────
  group('grapheme-utils: nextGraphemeBoundary', () {
    test('advances by one code unit in ASCII text', () {
      expect(nextGraphemeBoundary('hello', 0), 1);
      expect(nextGraphemeBoundary('hello', 4), 5);
    });
    test('returns text.length at end', () {
      expect(nextGraphemeBoundary('hello', 5), 5);
      expect(nextGraphemeBoundary('hello', 99), 5);
    });
    test('treats a flag emoji (2 code points = 1 grapheme) as one step', () {
      const flag = '🇺🇸';
      expect(flag.length, 4);
      expect(nextGraphemeBoundary(flag, 0), 4);
    });
    test('returns text.length on empty string', () {
      expect(nextGraphemeBoundary('', 0), 0);
    });
  });

  group('grapheme-utils: prevGraphemeBoundary', () {
    test('retreats by one code unit in ASCII text', () {
      expect(prevGraphemeBoundary('hello', 5), 4);
      expect(prevGraphemeBoundary('hello', 1), 0);
    });
    test('returns 0 at start', () {
      expect(prevGraphemeBoundary('hello', 0), 0);
    });
    test('retreats across a multi-code-unit grapheme as one step', () {
      expect(prevGraphemeBoundary('🇺🇸', 4), 0);
    });
  });

  group('grapheme-utils: nextWordBoundary', () {
    test('lands at the end of a word', () {
      expect(nextWordBoundary('hello world', 0), 5);
    });
    test("skips whitespace to the next word's end", () {
      expect(nextWordBoundary('hello world', 5), 11);
    });
    test('returns text.length at end-of-text', () {
      expect(nextWordBoundary('hello', 5), 5);
    });
  });

  group('grapheme-utils: prevWordBoundary', () {
    test('lands at the start of the current word when inside it', () {
      expect(prevWordBoundary('hello world', 8), 6);
    });
    test("retreats to the previous word's start when at a word boundary", () {
      expect(prevWordBoundary('hello world', 11), 6);
    });
    test('returns 0 when inside a word starting at index 0', () {
      expect(prevWordBoundary('hello', 3), 0);
    });
    test('returns 0 at start', () {
      expect(prevWordBoundary('hello', 0), 0);
    });
  });

  group('grapheme-utils: iterateWordSegments', () {
    test(
        'yields contiguous { start, end, isWordLike } triples covering the input',
        () {
      const text = 'hello world';
      final segs = iterateWordSegments(text).toList();
      expect(segs.map((s) => text.substring(s.start, s.end)).join(), text);
      expect(segs.any((s) => s.isWordLike), isTrue);
      expect(segs.any((s) => !s.isWordLike), isTrue);
    });
    test('flags both word and non-word segments correctly', () {
      final segs = iterateWordSegments('a b').toList();
      expect(segs.where((s) => s.isWordLike).map((s) => s.start), [0, 2]);
    });
    test('returns an empty iterator on empty input', () {
      expect(iterateWordSegments('').toList(), isEmpty);
    });
  });

  // ── object-range.test.ts ─────────────────────────────────────────────────
  List<_S> table(String id, String parent) => [
        _S(id, 'table', parent: parent, attrs: const {
          'columnWidths': [1]
        }),
        _S('${id}r', 'table-row', parent: id),
        _S('${id}c', 'table-cell', parent: '${id}r'),
      ];
  _S para(String id, String parent, String text) => _S(id, 'paragraph',
      parent: parent, inline: ic([if (text.isNotEmpty) t(text)]));

  /// "abcd" | T[ "o" | U[ "i" ] | "o2" ] | "efgh" — U nested in T's cell.
  State nested() => doc([
        const _S('doc', 'document'),
        para('p0', 'doc', 'abcd'),
        ...table('T', 'doc'),
        para('o', 'Tc', 'o'),
        ...table('U', 'Tc'),
        para('i', 'Uc', 'i'),
        para('o2', 'Tc', ''),
        para('p1', 'doc', 'efgh'),
      ]);

  group(
      'object-range: normalizeSelectionForObjects — a range covers a table whole or not at all',
      () {
    test(
        'an endpoint inside a table, the other outside, lifts to the table (either direction)',
        () {
      final s = nested();
      expect(normalizeSelectionForObjects(s, span(at('o', 1), at('p1', 2))),
          span(at('T', 0), at('p1', 2)));
      expect(normalizeSelectionForObjects(s, span(at('p1', 2), at('o', 1))),
          span(at('p1', 2), at('T', 0)));
    });
    test(
        'nested tables lift to the OUTERMOST table not holding the other endpoint',
        () {
      final s = nested();
      expect(normalizeSelectionForObjects(s, span(at('p0', 1), at('i', 1))),
          span(at('p0', 1), at('T', 0)));
      expect(normalizeSelectionForObjects(s, span(at('o', 0), at('i', 1))),
          span(at('o', 0), at('U', 0)));
    });
    test(
        'leaves a range inside one table, a collapsed caret, a rule endpoint and a range across a section break as they are',
        () {
      final s = nested();
      final inTable = span(at('o', 0), at('o2', 0));
      expect(
          identical(normalizeSelectionForObjects(s, inTable), inTable), isTrue);
      final caret = span(at('i', 1), at('i', 1));
      expect(identical(normalizeSelectionForObjects(s, caret), caret), isTrue);

      final sections = doc([
        const _S('doc', 'document'),
        const _S('s1', 'section', parent: 'doc'),
        para('a', 's1', 'a'),
        const _S('hr', 'horizontal-line', parent: 's1'),
        const _S('s2', 'section', parent: 'doc'),
        para('b', 's2', 'b'),
      ]);
      final acrossBreak = span(at('a', 0), at('b', 1));
      expect(
          identical(
              normalizeSelectionForObjects(sections, acrossBreak), acrossBreak),
          isTrue);
      final toRule = span(at('a', 0), at('hr', 0));
      expect(identical(normalizeSelectionForObjects(sections, toRule), toRule),
          isTrue);
    });
    test(
        'a table endpoint whose table holds the other endpoint collapses to that endpoint',
        () {
      final s = nested();
      expect(normalizeSelectionForObjects(s, span(at('T', 0), at('o', 1))),
          span(at('o', 1), at('o', 1)));
      expect(normalizeSelectionForObjects(s, span(at('i', 1), at('U', 0))),
          span(at('i', 1), at('i', 1)));
    });
  });

  group(
      'object-range: stepOffObject — a focus extended off an object steps past it whole',
      () {
    test(
        "forward to the text after the object's subtree, backward to the end of the text before; undefined off objects",
        () {
      final s = nested();
      expect(stepOffObject(s, at('T', 0), 'forward').position, at('p1', 0));
      expect(stepOffObject(s, at('T', 0), 'backward').position, at('p0', 4));
      expect(stepOffObject(s, at('U', 0), 'forward').position, at('o2', 0));
      expect(stepOffObject(s, at('p0', 0), 'forward').isObject, isFalse);
    });
  });

  // ── object-selection.test.ts ─────────────────────────────────────────────
  final registry = createDefaultComponentRegistry();
  State docWithImage() => doc([
        const _S('doc', 'document'),
        _S('para', 'paragraph', parent: 'doc', inline: ic([t('above')])),
        const _S('image', 'image', parent: 'doc', attrs: {'src': 'img.png'}),
        _S('trailing', 'paragraph', parent: 'doc', inline: ic(const [])),
      ]);

  group('object-selection: isObjectSelection (#525)', () {
    test(
        "returns the image's blockId for a collapsed selection at offset 0 of the image",
        () {
      final d = docWithImage();
      expect(getBlock(d, const BlockId('image'))?.type, 'image');
      final pos = at('image', 0);
      expect(
          objectSelection(d, span(pos, pos), registry), const BlockId('image'));
    });
    test(
        'returns null for a collapsed selection on an inline-bearing (paragraph) block',
        () {
      final pos = at('para', 0);
      expect(objectSelection(docWithImage(), span(pos, pos), registry), isNull);
    });
    test('returns null for a non-collapsed range (paragraph → image)', () {
      expect(
          objectSelection(
              docWithImage(), span(at('para', 0), at('image', 0)), registry),
          isNull);
    });
    test(
        'returns null for a collapsed selection on a container block (document root)',
        () {
      final d = docWithImage();
      expect(getBlock(d, const BlockId('doc'))?.firstChildId, isNotNull);
      final pos = at('doc', 0);
      expect(objectSelection(d, span(pos, pos), registry), isNull);
    });
    test(
        'returns null (no throw) for a collapsed selection on a missing block id',
        () {
      final d = docWithImage();
      expect(getBlock(d, const BlockId('gone')), isNull);
      final pos = at('gone', 0);
      expect(objectSelection(d, span(pos, pos), registry), isNull);
    });
    test(
        'returns null for a collapsed selection on the atomic block at offset != 0',
        () {
      final pos = at('image', 1);
      expect(objectSelection(docWithImage(), span(pos, pos), registry), isNull);
    });
    test(
        'resolves an atomic-leaf in a CROSS-TREE body (header/template) — not just the main tree',
        () {
      final d = doc(
        [const _S('doc', 'document')],
        templateContents: const [
          _S('hdr', 'header'),
          _S('hdr-img', 'image', parent: 'hdr', attrs: {'src': 'hdr.png'}),
        ],
      );
      final pos = at('hdr-img', 0);
      expect(objectSelection(d, span(pos, pos), registry),
          const BlockId('hdr-img'));
    });
    test(
        'returns null when the resolver reports an unknown block type (getBlockKind → null)',
        () {
      final pos = at('image', 0);
      expect(objectSelection(docWithImage(), span(pos, pos), _UnknownKinds()),
          isNull);
    });
  });

  // ── paragraph-mark.test.ts ───────────────────────────────────────────────
  group('paragraph-mark: the ¶ as a text unit', () {
    // buildFlowDoc([{p:a,"one"},{p:b,"two"},{sec:S,[{p:c,"x"}]},{p:d,"end"}]).
    // TS stores the root as a section-break FLOW (`writeRoot`): the
    // section-less run before S and the trailing run sit in their own root
    // sections. Dart has no flow normalization, so the fixture spells out
    // that read-back structure: doc → [s0[a, b], S[c], sF[d]].
    final d = doc([
      const _S('doc', 'document'),
      const _S('s0', 'section', parent: 'doc'),
      _S('a', 'paragraph', parent: 's0', inline: ic([t('one')])),
      _S('b', 'paragraph', parent: 's0', inline: ic([t('two')])),
      const _S('S', 'section', parent: 'doc'),
      _S('c', 'paragraph', parent: 'S', inline: ic([t('x')])),
      const _S('sF', 'section', parent: 'doc'),
      _S('d', 'paragraph', parent: 'sF', inline: ic([t('end')])),
    ]);
    test('select-paragraph (triple-click) = (P, 0)–(N, 0): it includes ¶P', () {
      expect(selectParagraph(d, at('a', 1)), span(at('a', 0), at('b', 0)));
    });
    test(
        "…across a section break: N is the next section's first paragraph (¶P is the section end)",
        () {
      expect(selectParagraph(d, at('b', 2)), span(at('b', 0), at('c', 0)));
    });
    test(
        "…at a flow's last paragraph it is (P, 0)–(P, len): no Position after the final ¶",
        () {
      expect(selectParagraph(d, at('d', 1)), span(at('d', 0), at('d', 3)));
    });
    test(
        '(P, len) and (N, 0) are distinct carets: Arrow Right crosses the ¶, Arrow Left comes back',
        () {
      expect(moveByCharacter(d, at('a', 3), 'forward'), at('b', 0));
      expect(moveByCharacter(d, at('b', 0), 'backward'), at('a', 3));
    });
  });

  // ── selection.test.ts ────────────────────────────────────────────────────
  group('selection: selectionsEqual (digital idempotency guard — 2a-core)', () {
    test('true for identical spans', () {
      expect(
          cursor_sel.selectionsEqual(
              span(at('b1', 2), at('b1', 5)), span(at('b1', 2), at('b1', 5))),
          isTrue);
    });
    test('true for anchor↔focus-flipped spans (unordered compare)', () {
      expect(
          cursor_sel.selectionsEqual(
              span(at('b1', 2), at('b1', 5)), span(at('b1', 5), at('b1', 2))),
          isTrue);
    });
    test('false when an endpoint differs in offset', () {
      expect(
          cursor_sel.selectionsEqual(
              span(at('b1', 2), at('b1', 5)), span(at('b1', 2), at('b1', 6))),
          isFalse);
    });
    test('false when an endpoint differs in blockId', () {
      expect(
          cursor_sel.selectionsEqual(
              span(at('b1', 2), at('b1', 5)), span(at('b2', 2), at('b1', 5))),
          isFalse);
    });
    test('true for a collapsed caret compared to itself', () {
      expect(
          cursor_sel.selectionsEqual(
              span(at('b1', 3), at('b1', 3)), span(at('b1', 3), at('b1', 3))),
          isTrue);
    });
  });
}

class _UnknownKinds implements BlockKindResolver {
  @override
  Kind? getBlockKind(String type) => null;
}
