// Port of `packages/core/src/state/serialize/serialize-document.test.ts`.
import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/comment_ops.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/serialize/binary_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/document_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/serialize_document.dart';
import 'package:taleweaver/src/core/state/serialize/serializer_registry.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

State _rich() => buildDocument(
      rootId: 'root',
      blocks: [
        buildBlock(
            id: 'root',
            type: 'document',
            attrs: {'lang': 'en'},
            firstChildId: 'p1',
            lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            attrs: {'textAlign': 'center'},
            parentId: 'root',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([
              text('Hello ', {'bold': true}),
              text('world', {'italic': true, 'color': '#f00'}),
              embed('image', {'src': 'img.png', 'width': 42, 'alt': 'an image'},
                  {'link': 'https://example.com'}),
              embed(inlineImageEmbedType,
                  {'src': 'x.png', 'width': 40, 'height': 30, 'alt': 'a'}),
            ])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'root',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([text('second paragraph')])),
      ],
      embedContents: [
        buildBlock(
            id: 'embed-root',
            type: 'footnote-body',
            firstChildId: 'embed-para',
            lastChildId: 'embed-para'),
        buildBlock(
            id: 'embed-para',
            type: 'paragraph',
            parentId: 'embed-root',
            inlineContent: inlineContent([text('footnote text')])),
      ],
      templateContents: [
        buildBlock(
            id: 'tmpl-root',
            type: 'template-body',
            attrs: {'region': 'header'},
            firstChildId: 'tmpl-para',
            lastChildId: 'tmpl-para'),
        buildBlock(
            id: 'tmpl-para',
            type: 'paragraph',
            parentId: 'tmpl-root',
            inlineContent: inlineContent([text('header text')])),
      ],
    );

dynamic _ic(InlineContent? c) => c == null
    ? null
    : [
        for (final i in c.items)
          i is TextItem
              ? ['t', i.text, i.attrs]
              : ['e', (i as EmbedItem).embedType, i.attrs, i.properties],
      ];

void _expectBlockEqual(Block? actual, Block expected) {
  expect(actual, isNotNull);
  if (actual == null) return;
  expect(actual.type, expected.type);
  expect(actual.attrs, expected.attrs);
  expect(actual.parentId, expected.parentId);
  expect(actual.prevSiblingId, expected.prevSiblingId);
  expect(actual.nextSiblingId, expected.nextSiblingId);
  expect(actual.firstChildId, expected.firstChildId);
  expect(actual.lastChildId, expected.lastChildId);
  expect(_ic(actual.inlineContent), _ic(expected.inlineContent));
}

State _roundTrip(State d) {
  final reg = createDefaultSerializerRegistry();
  final bytes = serializeDocument(d, binaryFormat, reg);
  expect(bytes, isA<Uint8List>());
  return deserializeDocument(bytes, binaryFormat, reg);
}

void main() {
  group('round-trip (binary, lossless)', () {
    test(
        'round-trips a non-trivial three-tree document (main + embedContents + templateContents)',
        () {
      final d = _rich();
      final orig = {
        for (final id in ['root', 'p1', 'p2']) id: getBlock(d, BlockId(id))!,
        for (final id in ['embed-root', 'embed-para'])
          id: getEmbedContent(d, BlockId(id))!,
        for (final id in ['tmpl-root', 'tmpl-para'])
          id: getTemplateContent(d, BlockId(id))!,
      };
      final d2 = _roundTrip(d);
      expect(d2.rootId, d.rootId);
      for (final id in ['root', 'p1', 'p2']) {
        _expectBlockEqual(getBlock(d2, BlockId(id)), orig[id]!);
      }
      final img = getBlock(d2, const BlockId('p1'))!
          .inlineContent!
          .items
          .whereType<EmbedItem>()
          .firstWhere((i) => i.embedType == inlineImageEmbedType);
      expect(img.properties,
          {'src': 'x.png', 'width': 40, 'height': 30, 'alt': 'a'});
      for (final id in ['embed-root', 'embed-para']) {
        _expectBlockEqual(getEmbedContent(d2, BlockId(id)), orig[id]!);
      }
      for (final id in ['tmpl-root', 'tmpl-para']) {
        _expectBlockEqual(getTemplateContent(d2, BlockId(id)), orig[id]!);
      }
    });

    test('round-trips listDefs losslessly', () {
      final d = buildDocument(rootId: 'ld-root', blocks: [
        buildBlock(
            id: 'ld-root',
            type: 'document',
            firstChildId: 'ld-para',
            lastChildId: 'ld-para'),
        buildBlock(
            id: 'ld-para',
            type: 'list-item',
            attrs: {'listId': 'list-1', 'listLevel': 0},
            parentId: 'ld-root',
            inlineContent: inlineContent([text('item')])),
      ], listDefs: {
        'list-1': const ListDef(levels: [
          ListLevelConfig(style: 'decimal', start: 1, restart: 'always'),
          ListLevelConfig(style: 'lower-alpha', start: 2, restart: 'never'),
        ]),
      });
      final d2 = _roundTrip(d);
      List<dynamic> flat(Map<String, ListDef> m) => [
            for (final e in m.entries)
              [
                e.key,
                [for (final l in e.value.levels) (l.style, l.start, l.restart)]
              ],
          ];
      expect(flat(getListDefsForState(d2)), flat(getListDefsForState(d)));
      expect(flat(getListDefsForState(d2)), [
        [
          'list-1',
          [('decimal', 1, 'always'), ('lower-alpha', 2, 'never')]
        ]
      ]);
    });

    test(
        'round-trips a comment losslessly (thread record + in-content markers)',
        () {
      final base = buildDocument(rootId: 'c-root', blocks: [
        buildBlock(
            id: 'c-root',
            type: 'document',
            firstChildId: 'c-para',
            lastChildId: 'c-para'),
        buildBlock(
            id: 'c-para',
            type: 'paragraph',
            parentId: 'c-root',
            inlineContent: inlineContent([text('hello world')])),
      ]);
      const para = BlockId('c-para');
      final d = addComment(
        base,
        createSpan(createPosition(para, 6), createPosition(para, 11)),
        const AddCommentInput(
            id: CommentId('cm-1'),
            author: 'alice',
            body: 'note',
            createdAt: 42),
      ).state;
      final orig = getComments(d);
      expect(orig.length, 1);
      final d2 = _roundTrip(d);
      final now = getComments(d2);
      expect(now.length, 1);
      final c = now.single;
      expect((c.author, c.body, c.createdAt, c.resolved),
          ('alice', 'note', 42, false));
      expect(c.replies, isEmpty);
      expect(c.range.orphaned, isFalse);
      expect((c.range.start, c.range.end, c.range.orphaned),
          (orig.single.range.start, orig.single.range.end, false));
      expect(buildCommentRangeIndex(d2)[const CommentId('cm-1')]?.orphaned,
          isFalse);
    });

    test(
        'round-trips a suggestion losslessly (record + tagged TextItem + break tag)',
        () {
      const record = SuggestionRecord(
          id: SuggestionId('sg-1'),
          kind: 'insertion',
          author: 'alice',
          createdAt: 99);
      const para = BlockId('s-para');
      final base = buildDocument(rootId: 's-root', blocks: [
        buildBlock(
            id: 's-root',
            type: 'document',
            firstChildId: 's-para',
            lastChildId: 's-para'),
        buildBlock(
            id: 's-para',
            type: 'paragraph',
            parentId: 's-root',
            inlineContent: inlineContent([
              text('kept '),
              text('added', {insertionSuggestionAttr: record.id.value}),
              text(' tail'),
            ])),
      ]);
      final withRecord = applyOperation(base, (doc) {
        writeSuggestionRecordInTx(doc, record);
      }).state;
      const splitInput = SuggestionMintInput(
          id: SuggestionId('sg-2'), author: 'bob', createdAt: 100);
      final split = splitWithSuggestion(withRecord, createPosition(para, 10),
          createTestAllocator('t'), splitInput);
      final d = split.state;
      final newBlockId = getBlock(d, para)!.prevSiblingId!;

      final d2 = _roundTrip(d);
      final sg1 = readSuggestionRecord(d2.doc, record.id)!;
      expect((sg1.id, sg1.kind, sg1.author, sg1.createdAt),
          (record.id, 'insertion', 'alice', 99));
      final sg2 = readSuggestionRecord(d2.doc, const SuggestionId('sg-2'))!;
      expect((sg2.id, sg2.kind, sg2.author, sg2.createdAt),
          (const SuggestionId('sg-2'), 'insertion', 'bob', 100));
      _expectBlockEqual(getBlock(d2, para), getBlock(d, para)!);
      _expectBlockEqual(getBlock(d2, newBlockId), getBlock(d, newBlockId)!);
      expect(getBlock(d2, newBlockId)?.breakSuggestion?.insertionId,
          const SuggestionId('sg-2'));
      expect(getBlock(d2, newBlockId)?.breakSuggestion?.deletionId, isNull);
    });

    test('round-trips an empty document (rootId + root block preserved)', () {
      final d = createEmptyDocument();
      final d2 = _roundTrip(d);
      expect(d2.rootId, d.rootId);
      expect(getBlock(d2, d.rootId)?.type, 'document');
    });
  });

  group('registry', () {
    test('createDefaultSerializerRegistry pre-registers the binary serializer',
        () {
      final reg = createDefaultSerializerRegistry();
      expect(reg.has(binaryFormat), isTrue);
      expect(reg.get(binaryFormat)?.format, binaryFormat);
    });
    test('createSerializerRegistry starts empty', () {
      final reg = createSerializerRegistry();
      expect(reg.has(binaryFormat), isFalse);
      expect(reg.get(binaryFormat), isNull);
    });
    test('register/get/has store by serializer.format', () {
      final reg = createSerializerRegistry();
      final fake = _Fake();
      expect(reg.has('fake-format'), isFalse);
      reg.register(fake);
      expect(reg.has('fake-format'), isTrue);
      expect(reg.get('fake-format'), same(fake));
    });
  });

  group('error paths', () {
    test(
        'serializeDocument throws UnknownSerializerFormatError for an unregistered format',
        () {
      expect(
          () => serializeDocument(createEmptyDocument(), 'no-such-format',
              createSerializerRegistry()),
          throwsA(isA<UnknownSerializerFormatError>()));
    });
    test(
        'deserializeDocument throws UnknownSerializerFormatError for an unregistered format',
        () {
      expect(
          () => deserializeDocument(
              Uint8List(0), 'no-such-format', createSerializerRegistry()),
          throwsA(isA<UnknownSerializerFormatError>()));
    });
    test(
        'binary decode throws MalformedDocumentError when the decoded doc has no rootId',
        () {
      final bare = Uint8List.fromList(utf8.encode(jsonEncode({})));
      expect(
          () => deserializeDocument(
              bare, binaryFormat, createDefaultSerializerRegistry()),
          throwsA(isA<MalformedDocumentError>()));
    });
  });

  group('binary serializer factory', () {
    test('exposes the stable BINARY_FORMAT id', () {
      expect(createBinaryDocumentSerializer().format, binaryFormat);
      expect(binaryFormat, 'taleweaver-binary');
    });
  });
}

class _Fake implements DocumentSerializer<String> {
  @override
  String get format => 'fake-format';
  @override
  String encode(State state) => 'fake';
  @override
  State decode(String source) => createEmptyDocument();
}
