import 'dart:typed_data';

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_kinds.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/mark_attrs.dart';
import 'package:taleweaver/src/core/state/ops/extract_fragment.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart';
import 'package:taleweaver/src/core/state/ops/insert_fragment.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/insert.dart';
import 'package:taleweaver/src/core/state/serialize/base64.dart';
import 'package:taleweaver/src/core/state/serialize/fragment_clip.dart';
import 'package:taleweaver/src/core/state/serialize/html_decode.dart';
import 'package:taleweaver/src/core/state/serialize/html_encode.dart';
import 'package:taleweaver/src/core/state/serialize/html_node.dart';
import 'package:taleweaver/src/core/state/serialize/json_serializer.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

class _TestHtmlNode implements HtmlNode {
  @override
  final HtmlNodeKind kind;
  @override
  final String tagName;
  @override
  final String data;
  final Map<String, String> _attrs;
  @override
  final List<HtmlNode> childNodes;

  _TestHtmlNode.element(
    this.tagName, {
    Map<String, String> attrs = const {},
    this.childNodes = const [],
  })  : kind = HtmlNodeKind.element,
        data = '',
        _attrs = attrs;

  _TestHtmlNode.text(this.data)
      : kind = HtmlNodeKind.text,
        tagName = '',
        _attrs = const {},
        childNodes = const [];

  @override
  List<HtmlNode> get children =>
      childNodes.where((n) => n.kind == HtmlNodeKind.element).toList();

  @override
  String? getAttribute(String name) => _attrs[name];

  @override
  String? getStyleProperty(String name) => null;
}

class _TestKindResolver implements BlockKindResolver {
  @override
  Kind? getBlockKind(String type) {
    switch (type) {
      case 'document':
      case 'section':
      case 'footnote-body':
        return Kind.container;
      case 'paragraph':
      case 'heading':
      case 'list-item':
        return Kind.inlineBearingLeaf;
      case 'horizontal-line':
      case 'image':
        return Kind.atomicLeaf;
      default:
        return null;
    }
  }
}

void main() {
  group('base64 & fragment clip codec', () {
    test('round-trips bytes and rejects malformed base64', () {
      final bytes = Uint8List.fromList([0, 1, 2, 253, 254, 255]);
      final encoded = bytesToBase64(bytes);
      expect(base64ToBytes(encoded), bytes);
      expect(base64ToBytes('not!valid!base64'), isNull);
      expect(decodeFragmentClip('!!!'), isNull);
    });

    test(
        'extractFragment -> encodeFragmentClip -> decodeFragmentClip -> insertFragment',
        () {
      var src = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              TextItem(text: 'Hello '),
              TextItem(text: 'bold', attrs: {'bold': true}),
              TextItem(text: ' world'),
            ]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'Second line')]),
          ),
        ]),
        const {},
        createTestAllocator('src'),
      );
      final srcIds = topLevelBlockIds(src);
      // Add a tracked insertion and a footnote to verify re-keying and embed cloning.
      src = mintInsertion(
        src,
        Position(blockId: srcIds[0], offset: 10),
        '!',
        const {},
        const SuggestionMintInput(
          id: SuggestionId('s-orig'),
          author: 'alice',
          createdAt: 42,
          groupId: 'grp-1',
        ),
      ).document;
      final fn = insertFootnote(
        src,
        Position(blockId: srcIds[0], offset: 11),
        createTestAllocator('fn'),
      );
      src = freshDocument(src, fn.dirtyIds.map(BlockId.new).toSet());

      // Extract across both paragraphs.
      final frag = extractFragment(
        src,
        Span(
          anchor: Position(blockId: srcIds[0], offset: 6),
          focus: Position(blockId: srcIds[1], offset: 6),
        ),
        allocator: createTestAllocator('frag'),
      );
      expect(topLevelBlockIds(frag), hasLength(2));
      expect(getEmbedContentIds(frag), hasLength(1));
      expect(getSuggestions(frag), hasLength(1));

      // Lossless clip round-trip.
      final clip = encodeFragmentClip(frag);
      final decoded = decodeFragmentClip(clip);
      expect(decoded, isNotNull);
      expect(topLevelBlockIds(decoded!), hasLength(2));

      // Paste into a fresh destination document.
      var dest = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'Start End')]),
          ),
        ]),
        const {},
        createTestAllocator('dst'),
      );
      final dstP = topLevelBlockIds(dest).single;
      final pasted = insertFragment(
        dest,
        Span(
          anchor: Position(blockId: dstP, offset: 6),
          focus: Position(blockId: dstP, offset: 6),
        ),
        decoded,
        allocator: createTestAllocator('ins'),
      );
      dest = pasted.document;

      final destTops = topLevelBlockIds(dest);
      expect(destTops, hasLength(2));
      expect(getEmbedContentIds(dest), hasLength(1));
      // Suggestion was re-keyed to a fresh ID and fresh groupId!
      final destSugs = getSuggestions(dest);
      expect(destSugs, hasLength(1));
      expect(destSugs.single.id, isNot(const SuggestionId('s-orig')));
      expect(destSugs.single.groupId, isNot('grp-1'));
      expect(pasted.endPosition, Position(blockId: destTops[1], offset: 6));
    });

    test('copy: drop marks are stripped by extractFragment', () {
      final reg = createDefaultAttrRegistry();
      registerMark(reg, 'ephemeral', const MarkSpec(copy: 'drop'));
      final doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              TextItem(text: 'hi', attrs: {'bold': true, 'ephemeral': 'x'}),
            ]),
          ),
        ]),
        const {},
        createTestAllocator('cd'),
      );
      bindAttrRegistry(doc.doc, reg);
      final pId = topLevelBlockIds(doc).single;
      final frag = extractFragment(
        doc,
        Span(
          anchor: Position(blockId: pId, offset: 0),
          focus: Position(blockId: pId, offset: 2),
        ),
        allocator: createTestAllocator('cdf'),
      );
      final fp = topLevelBlockIds(frag).single;
      final item = getBlock(frag, fp)!.inlineContent!.items.single as TextItem;
      expect(item.attrs['bold'], isTrue);
      expect(item.attrs.containsKey('ephemeral'), isFalse);
    });
  });

  group('HTML & JSON serialization fixes', () {
    test(
        'html_encode walks sections, emits bookmark anchors & clean col widths',
        () {
      final doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          ContainerBlockNode(type: 'section', children: [
            LeafBlockNode(
              type: 'paragraph',
              inlineContent: const InlineContent([
                EmbedItem(
                  embedType: bookmarkStartEmbedType,
                  properties: {'bookmarkId': 'sec1'},
                ),
                TextItem(text: 'Intro'),
                EmbedItem(
                  embedType: bookmarkEndEmbedType,
                  properties: {'bookmarkId': 'sec1'},
                ),
              ]),
            ),
            ContainerBlockNode(
              type: 'table',
              attrs: const {
                'columnWidths': [0.5, 0.5]
              },
              children: [
                ContainerBlockNode(type: 'table-row', children: [
                  ContainerBlockNode(type: 'table-cell', children: [
                    LeafBlockNode(
                      type: 'paragraph',
                      inlineContent: const InlineContent([TextItem(text: 'A')]),
                    ),
                  ]),
                ]),
              ],
            ),
          ]),
        ]),
        const {},
        createTestAllocator('he'),
      );
      final html = encodeHtml(doc);
      expect(html, contains('<a id="sec1"></a>Intro'));
      expect(html, contains('<col style="width:50%">'));
    });

    test(
        'html_decode collapses whitespace, trims edges, and decodes <a id> bookmarks',
        () {
      final decoded = decodeHtml(
        '',
        createTestAllocator('hd'),
        (_) => _TestHtmlNode.element('BODY', childNodes: [
          _TestHtmlNode.element('P', childNodes: [
            _TestHtmlNode.text('   hello   \n\t  '),
            _TestHtmlNode.element('A',
                attrs: {'id': 'bm1'},
                childNodes: [_TestHtmlNode.text('world')]),
            _TestHtmlNode.text('   '),
          ]),
        ]),
      );
      final pId = topLevelBlockIds(decoded).single;
      final items = getBlock(decoded, pId)!.inlineContent!.items;
      expect(collectBookmarks(decoded).containsKey('bm1'), isTrue);
      expect(
          items.whereType<TextItem>().map((t) => t.text).join(), 'hello world');
    });

    test(
        'json_serializer round-trips breakSuggestion, markAttrs, suggestion metadata & normalizes legacy attrs',
        () {
      final doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            attrs: const {'textAlign': 'left'},
            inlineContent: const InlineContent([TextItem(text: 'Hello')]),
            breakSuggestion:
                const BreakSuggestion(deletionId: SuggestionId('s1')),
            markAttrs: const {'bold': true},
          ),
        ]),
        const {},
        createTestAllocator('js'),
      );
      final withSug = applyOperation(doc, (d) {
        writeSuggestionRecordInTx(
          d,
          const SuggestionRecord(
            id: SuggestionId('s1'),
            kind: 'deletion',
            author: 'alice',
            createdAt: 100,
            order: 7,
            groupId: 'g1',
            metadata: {'source': 'ai'},
          ),
        );
      }).document;

      final ser = createJsonDocumentSerializer(
        allocator: createTestAllocator('js2'),
        blockBlockKindResolver: _TestKindResolver(),
      );
      final encoded = ser.encode(withSug);
      final decoded = ser.decode(encoded);
      final pId = topLevelBlockIds(decoded).single;
      final block = getBlock(decoded, pId)!;
      expect(block.attrs['textAlign'], 'start'); // normalized from 'left'!
      expect(block.markAttrs, {'bold': true});
      expect(block.breakSuggestion?.deletionId, const SuggestionId('s1'));
      final rec = readSuggestionRecord(decoded.doc, const SuggestionId('s1'))!;
      expect(rec.order, 7);
      expect(rec.groupId, 'g1');
      expect(rec.metadata, {'source': 'ai'});
    });
  });
}
