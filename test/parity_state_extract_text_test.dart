// Port of `packages/core/src/state/extract-text.test.ts`.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/extract_text.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

State _one(List<InlineItem> items) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent(items)),
    ]);

State _two(String a, String b) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p2',
          inlineContent: inlineContent([text(a)])),
      buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p1',
          inlineContent: inlineContent([text(b)])),
    ]);

Position _pos(String id, int o) => createPosition(BlockId(id), o);
Span _span(String a, int ao, String b, int bo) =>
    createSpan(_pos(a, ao), _pos(b, bo));

void main() {
  group('extractText', () {
    test('extracts text from a single text item, full range', () {
      expect(
          extractText(_one([text('hello')]), _span('p', 0, 'p', 5)), 'hello');
    });

    test('extracts a partial range within a single text item', () {
      expect(extractText(_one([text('hello')]), _span('p', 1, 'p', 4)), 'ell');
    });

    test('concatenates multiple text items in the same block', () {
      expect(
          extractText(_one([text('hello'), text(' '), text('world')]),
              _span('p', 0, 'p', 11)),
          'hello world');
    });

    test(
        'represents embed items as a single Object Replacement Character (U+FFFC)',
        () {
      expect(
          extractText(_one([text('a'), embed('image'), text('b')]),
              _span('p', 0, 'p', 3)),
          'a￼b');
    });

    test('joins multi-block spans with newlines', () {
      expect(extractText(_two('hello', 'world'), _span('p1', 0, 'p2', 5)),
          'hello\nworld');
    });

    test('returns empty string for a collapsed span', () {
      expect(extractText(_one([text('hello')]), _span('p', 2, 'p', 2)), '');
    });

    test(
        'emits a trailing newline when a multi-block span ends at offset 0 of the focus block',
        () {
      expect(extractText(_two('hello', 'world'), _span('p1', 0, 'p2', 0)),
          'hello\n');
    });

    group('embed serializer (T17)', () {
      test(
          'default serializer maps a hard-break embed to U+FFFC (preserves legacy contract)',
          () {
        expect(
            extractText(_one([text('a'), embed('hard-break'), text('b')]),
                _span('p', 0, 'p', 3)),
            'a￼b');
      });

      test('builtin serializer maps a hard-break embed to \\n', () {
        expect(
            extractText(_one([text('a'), embed('hard-break'), text('b')]),
                _span('p', 0, 'p', 3), builtinEmbedSerializer),
            'a\nb');
      });

      test('builtin serializer maps a tab embed to \\t', () {
        expect(
            extractText(_one([text('a'), embed('tab'), text('b')]),
                _span('p', 0, 'p', 3), builtinEmbedSerializer),
            'a\tb');
      });

      test('builtin serializer falls back to U+FFFC for unknown embed types',
          () {
        expect(
            extractText(_one([text('a'), embed('image'), text('b')]),
                _span('p', 0, 'p', 3), builtinEmbedSerializer),
            'a￼b');
      });

      test('builtin serializer maps a page-field embed to ""', () {
        expect(
            extractText(
                _one([
                  text('a'),
                  embed('page-field',
                      {'fieldKind': 'page-number', 'numberStyle': 'decimal'}),
                  text('b'),
                ]),
                _span('p', 0, 'p', 3),
                builtinEmbedSerializer),
            'ab');
      });

      test(
          'caller-provided custom serializer is used in place of default and builtin',
          () {
        String custom(EmbedItem item) => '<${item.embedType}>';
        expect(
            extractText(
                _one([
                  text('a'),
                  embed('hard-break'),
                  embed('tab'),
                  embed('image'),
                  text('b'),
                ]),
                _span('p', 0, 'p', 5),
                custom),
            'a<hard-break><tab><image>b');
      });
    });
  });

  group('extractText — SuggestionView projection (slice 5c-ii)', () {
    State build() => _one([
          text('keep'),
          text('INS', {'insertionSuggestionId': 's-ins'}),
          text('DEL', {'deletionSuggestionId': 's-del'}),
          text('tail'),
        ]);
    final fullSpan = _span('p', 0, 'p', 14);

    test(
        '"suggesting" (default) extracts the literal text — both insertion and deletion shown',
        () {
      final d = build();
      expect(extractText(d, fullSpan), 'keepINSDELtail');
      expect(
          extractText(
              d, fullSpan, builtinEmbedSerializer, SuggestionView.suggesting),
          'keepINSDELtail');
    });

    test('"final" (accept all) keeps the insertion, drops the deletion text',
        () {
      expect(
          extractText(build(), fullSpan, builtinEmbedSerializer,
              SuggestionView.finalView),
          'keepINStail');
    });

    test('"original" (reject all) drops the insertion, keeps the deletion text',
        () {
      expect(
          extractText(build(), fullSpan, builtinEmbedSerializer,
              SuggestionView.originalView),
          'keepDELtail');
    });

    test(
        'a filtered-out run does not shift the offsets of later runs (span is literal-domain)',
        () {
      final d = build();
      final sub = _span('p', 8, 'p', 14);
      expect(
          extractText(d, sub, builtinEmbedSerializer, SuggestionView.finalView),
          'tail');
      expect(
          extractText(
              d, sub, builtinEmbedSerializer, SuggestionView.suggesting),
          'ELtail');
    });
  });

  group('extractText — 5c-structural block-boundary merge projection', () {
    const input = SuggestionMintInput(
        id: SuggestionId('s1'), author: 'alice', createdAt: 1);

    test(
        'accepted JOIN (final view): merges — the inter-block \\n is suppressed',
        () {
      final base = _two('Hello', 'World');
      final d =
          markParagraphMarkDeletion(base, const BlockId('p1'), input).state;
      final whole = _span('p1', 0, 'p2', 5);
      expect(
          extractText(
              d, whole, builtinEmbedSerializer, SuggestionView.finalView),
          'HelloWorld');
      expect(
          extractText(
              d, whole, builtinEmbedSerializer, SuggestionView.originalView),
          'Hello\nWorld');
      expect(
          extractText(
              d, whole, builtinEmbedSerializer, SuggestionView.suggesting),
          'Hello\nWorld');
    });

    test(
        'rejected SPLIT (original view): merges — the inter-block \\n is suppressed',
        () {
      final base = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p1'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('HelloWorld')])),
      ]);
      final r = splitWithSuggestion(
          base, _pos('p1', 5), createTestAllocator('n'), input);
      final d = r.state;
      final head = getBlock(d, const BlockId('p1'))!.prevSiblingId!;
      final whole = createSpan(createPosition(head, 0), _pos('p1', 5));
      expect(
          extractText(
              d, whole, builtinEmbedSerializer, SuggestionView.originalView),
          'HelloWorld');
      expect(
          extractText(
              d, whole, builtinEmbedSerializer, SuggestionView.finalView),
          'Hello\nWorld');
      expect(
          extractText(
              d, whole, builtinEmbedSerializer, SuggestionView.suggesting),
          'Hello\nWorld');
    });

    test('a plain (non-break) inter-block boundary keeps the \\n in every view',
        () {
      final d = _two('Hello', 'World');
      final span = _span('p1', 0, 'p2', 5);
      for (final view in SuggestionView.values) {
        expect(
            extractText(d, span, builtinEmbedSerializer, view), 'Hello\nWorld');
      }
    });
  });
}
