// Port of `packages/core/src/state/serialize/fragment-clip.test.ts`.
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/extract_fragment.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/utils.dart';
import 'package:taleweaver/src/core/state/serialize/fragment_clip.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

List<String> _types(State frag) =>
    [for (final id in topLevelBlockIds(frag)) getBlock(frag, id)?.type ?? '?'];

Iterable<InlineItem> _topItems(State frag) sync* {
  for (final id in topLevelBlockIds(frag)) {
    final b = getBlock(frag, id);
    if (b?.inlineContent != null) yield* b!.inlineContent!.items;
  }
}

List<SuggestionRecord> _records(State frag) {
  final ids = <SuggestionId>{
    for (final item in _topItems(frag)) ...suggestionIdsOnItem(item),
  };
  return [
    for (final id in ids)
      if (readSuggestionRecord(frag.doc, id) case final r?) r,
  ];
}

bool _hasEmbedContent(State frag) {
  for (final item in _topItems(frag)) {
    if (item is EmbedItem && item.properties['contentBlockId'] is String) {
      if (getEmbedContent(
              frag, BlockId(item.properties['contentBlockId'] as String)) !=
          null) {
        return true;
      }
    }
  }
  return false;
}

State _rich() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([
            text('Hello ', {insertionSuggestionAttr: 's1'}),
            embed('footnote-anchor', {'contentBlockId': 'fnbody'}),
            text(' World'),
          ])),
    ], embedContents: [
      buildBlock(
          id: 'fnbody',
          type: 'footnote-body',
          firstChildId: 'fnp',
          lastChildId: 'fnp'),
      buildBlock(
          id: 'fnp',
          type: 'paragraph',
          parentId: 'fnbody',
          inlineContent: inlineContent([text('Footnote text')])),
    ], suggestions: const [
      SuggestionRecord(
          id: SuggestionId('s1'),
          kind: 'insertion',
          author: 'Alice',
          createdAt: 0),
    ]);

Span _all() => createSpan(createPosition(const BlockId('p'), 0),
    createPosition(const BlockId('p'), 13));

void main() {
  group('fragment-clip codec', () {
    test('MIME constant is the agreed private type', () {
      expect(taleweaverClipMime, 'application/x-taleweaver-clip');
    });

    test(
        'round-trips a fragment Document losslessly (blocks + marks + footnotes + suggestions)',
        () {
      final frag = extractFragment(_rich(), _all());
      final clip = encodeFragmentClip(frag);
      expect(clip, isNotEmpty);
      final back = decodeFragmentClip(clip, attrRegistry: attrRegistry);
      expect(back, isNotNull);
      expect(_types(back!), _types(frag));
      final orig = _records(frag);
      final round = _records(back);
      expect(orig, isNotEmpty);
      expect(round.map((r) => r.id), orig.map((r) => r.id));
      expect(round.map((r) => r.kind), orig.map((r) => r.kind));
      expect(round.map((r) => r.author), orig.map((r) => r.author));
      expect(_hasEmbedContent(back), isTrue);
    });

    test('encodeFragmentClip returns a valid base64 string', () {
      final clip = encodeFragmentClip(extractFragment(_rich(), _all()));
      expect(RegExp(r'^[A-Za-z0-9+/]+=*$').hasMatch(clip), isTrue);
      expect(clip.length % 4, 0);
    });

    test('returns null on malformed clip — not base64', () {
      expect(decodeFragmentClip('@@@', attrRegistry: attrRegistry), isNull);
    });

    test(
        'returns null on malformed clip — valid base64 but not a valid document',
        () {
      expect(decodeFragmentClip('AAAA', attrRegistry: attrRegistry), isNull);
    });

    test('decodeFragmentClip never throws — always returns Document or null',
        () {
      for (final bad in ['', '!!!!', 'not-base64-at-all', 'AAAAAAAAAA==']) {
        expect(() => decodeFragmentClip(bad, attrRegistry: attrRegistry),
            returnsNormally);
      }
    });
  });
}
