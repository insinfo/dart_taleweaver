// Port of `packages/core/src/state/serialize/json-serializer.test.ts`.
//
// Divergences (accepted): no implicit final section and no Invariant-I
// normalization in the Dart model, so the wire shape has the root's blocks
// directly under `document`; the upstream "DERIVED ids" case relies on Yjs
// concurrent updates + implicit sections and is skipped.
import 'dart:convert';

import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_kinds.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/serialize/document_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/json_serializer.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const _kinds = <String, Kind>{
  'document': Kind.container,
  'list': Kind.container,
  'section': Kind.container,
  'container': Kind.container,
  'table': Kind.container,
  'table-row': Kind.container,
  'table-cell': Kind.container,
  'paragraph': Kind.inlineBearingLeaf,
  'heading': Kind.inlineBearingLeaf,
  'list-item': Kind.inlineBearingLeaf,
  'image': Kind.atomicLeaf,
  'horizontal-line': Kind.atomicLeaf,
  'table-of-contents': Kind.atomicLeaf,
};

class _Resolver implements BlockKindResolver {
  const _Resolver();
  @override
  Kind? getBlockKind(String type) => _kinds[type];
}

DocumentSerializer<String> _ser([String prefix = 'mint']) =>
    createJsonDocumentSerializer(
      allocator: createTestAllocator(prefix),
      blockBlockKindResolver: const _Resolver(),
    );

Map<String, Block> _treeBlocks(State d) => {
      for (final b in iterateBlocksInDocumentOrder(d))
        if (getBlock(d, b.id) case final fresh?) b.id.value: fresh,
    };

dynamic _ic(InlineContent? c) => c == null
    ? null
    : [
        for (final i in c.items)
          i is TextItem
              ? {'text': i.text, 'attrs': i.attrs}
              : {
                  'embed': (i as EmbedItem).embedType,
                  'attrs': i.attrs,
                  'props': i.properties
                },
      ];

void _assertSameDocument(State a, State b) {
  expect(b.rootId, a.rootId);
  final ab = _treeBlocks(a), bb = _treeBlocks(b);
  expect(bb.keys.toSet(), ab.keys.toSet());
  for (final e in ab.entries) {
    final x = bb[e.key]!;
    expect(x.type, e.value.type);
    expect(x.attrs, e.value.attrs);
    expect(_ic(x.inlineContent), _ic(e.value.inlineContent));
  }
}

State _rich() => buildDocument(
      rootId: 'doc',
      blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'h',
            lastChildId: 'empty-container'),
        buildBlock(
            id: 'h',
            type: 'heading',
            attrs: {'headingLevel': 1},
            parentId: 'doc',
            nextSiblingId: 'list',
            inlineContent: inlineContent([
              embed(commentStartEmbedType, {'commentId': 'cmt-1'}),
              text('Hello ', {'bold': true}),
              text('world', {
                'link': {'href': 'https://example.com'}
              }),
              embed(commentEndEmbedType, {'commentId': 'cmt-1'}),
            ])),
        buildBlock(
            id: 'list',
            type: 'list',
            parentId: 'doc',
            prevSiblingId: 'h',
            nextSiblingId: 'img',
            firstChildId: 'li',
            lastChildId: 'li'),
        buildBlock(
            id: 'li',
            type: 'list-item',
            attrs: {'listId': 'list-1', 'listLevel': 0},
            parentId: 'list',
            inlineContent: inlineContent([
              text('item', {'insertionSuggestionId': 'sug-1'}),
              embed('footnote-anchor', {
                'contentBlockId': 'fn-root',
                'config': {'numberStyle': 'decimal', 'restart': 'section'},
              }),
            ])),
        buildBlock(
            id: 'img',
            type: 'image',
            attrs: {'src': 'cat.png'},
            parentId: 'doc',
            prevSiblingId: 'list',
            nextSiblingId: 'empty-p'),
        buildBlock(
            id: 'empty-p',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'img',
            nextSiblingId: 'empty-container',
            inlineContent: inlineContent([])),
        buildBlock(
            id: 'empty-container',
            type: 'container',
            parentId: 'doc',
            prevSiblingId: 'empty-p'),
      ],
      embedContents: [
        buildBlock(
            id: 'fn-root',
            type: 'container',
            firstChildId: 'fn-inner',
            lastChildId: 'fn-inner'),
        buildBlock(
            id: 'fn-inner',
            type: 'container',
            parentId: 'fn-root',
            firstChildId: 'fn-p',
            lastChildId: 'fn-p'),
        buildBlock(
            id: 'fn-p',
            type: 'paragraph',
            parentId: 'fn-inner',
            inlineContent: inlineContent([text('footnote body')])),
      ],
      templateContents: [
        buildBlock(
            id: 'hdr-root',
            type: 'container',
            firstChildId: 'hdr-p',
            lastChildId: 'hdr-p'),
        buildBlock(
            id: 'hdr-p',
            type: 'paragraph',
            parentId: 'hdr-root',
            inlineContent: inlineContent([text('page header')])),
      ],
      listDefs: {
        'list-1': const ListDef(levels: [
          ListLevelConfig(style: 'decimal', start: 1, restart: 'never')
        ]),
      },
      comments: const [
        CommentRecord(
          id: CommentId('cmt-1'),
          author: 'alice',
          body: 'needs a citation',
          createdAt: 1000,
          replies: [
            CommentReply(
                id: 'r1', author: 'bob', body: 'agreed', createdAt: 2000)
          ],
          resolved: false,
        ),
      ],
      suggestions: const [
        SuggestionRecord(
            id: SuggestionId('sug-1'),
            kind: 'insertion',
            author: 'carol',
            createdAt: 3000),
      ],
    );

final _malformed = throwsA(isA<MalformedDocumentError>());

String _envelopeWith(Map<String, dynamic> side) => jsonEncode({
      'format': jsonFormat,
      'version': 1,
      'root': {'type': 'document', 'children': []},
      ...side,
    });

void main() {
  group('(a) lossless round-trip (ids preserved)', () {
    test(
        'decode(encode(state)) is document-model-identical across all trees + side-tables',
        () {
      final d = _rich();
      final ser = _ser();
      final back = ser.decode(ser.encode(d));
      _assertSameDocument(d, back);

      expect(
          getEmbedContent(back, const BlockId('fn-root'))?.type, 'container');
      expect(getEmbedContent(back, const BlockId('fn-inner'))?.parentId,
          const BlockId('fn-root'));
      expect(_ic(getEmbedContent(back, const BlockId('fn-p'))?.inlineContent), [
        {'text': 'footnote body', 'attrs': {}}
      ]);
      expect(getTemplateContent(back, const BlockId('hdr-root'))?.type,
          'container');
      expect(getTemplateContent(back, const BlockId('hdr-p'))?.parentId,
          const BlockId('hdr-root'));

      expect(getBlock(back, const BlockId('empty-container'))?.inlineContent,
          isNull);
      expect(getBlock(back, const BlockId('img'))?.inlineContent, isNull);
      expect(getBlock(back, const BlockId('empty-p'))?.inlineContent?.items,
          isEmpty);

      final heading = getBlock(back, const BlockId('h'))!.inlineContent!.items;
      final link =
          heading.whereType<TextItem>().firstWhere((i) => i.text == 'world');
      expect(link.attrs, {
        'link': {'href': 'https://example.com'}
      });

      final li = getBlock(back, const BlockId('li'))!.inlineContent!.items;
      final anchor = li
          .whereType<EmbedItem>()
          .firstWhere((i) => i.embedType == 'footnote-anchor');
      expect(anchor.properties, {
        'contentBlockId': 'fn-root',
        'config': {'numberStyle': 'decimal', 'restart': 'section'},
      });

      final def = getListDefsForState(back)['list-1']!;
      expect([for (final l in def.levels) (l.style, l.start, l.restart)],
          [('decimal', 1, 'never')]);

      final comments = getComments(back);
      expect(comments, hasLength(1));
      final c = comments.single;
      expect(c.id, const CommentId('cmt-1'));
      expect(
          (c.author, c.body, c.resolved), ('alice', 'needs a citation', false));
      expect([for (final r in c.replies) (r.id, r.author, r.body, r.createdAt)],
          [('r1', 'bob', 'agreed', 2000)]);
      expect(c.range.orphaned, isFalse);
      expect(c.range.start.blockId, const BlockId('h'));
      expect(c.range.end.blockId, const BlockId('h'));

      final s = getSuggestions(back);
      expect(s, hasLength(1));
      expect((s.single.id, s.single.kind, s.single.author, s.single.createdAt),
          (const SuggestionId('sug-1'), 'insertion', 'carol', 3000));
    });

    test(
        'does NOT serialize a `range` field on comments (range is reconstructed, not stored)',
        () {
      final parsed = jsonDecode(_ser().encode(_rich())) as Map<String, dynamic>;
      final c = (parsed['comments'] as Map)['cmt-1'] as Map;
      expect(c.containsKey('range'), isFalse);
      expect(c.containsKey('orphaned'), isFalse);
    });

    test(
        'round-trips DERIVED ids (an implicit `#i` run) and the final section; no leading `#s0` exists',
        () {},
        skip: 'Yjs concurrent peers + implicit final section / derived `#i` '
            'paragraphs have no tw_doc counterpart (accepted divergence)');

    test('¶ character props (markAttrs) round-trip', () {
      // The markAttrs half of the upstream DERIVED-ids case (applies to tw_doc).
      final marked = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([]),
            markAttrs: const {'bold': true}),
      ]);
      final ser = _ser();
      final back = ser.decode(ser.encode(marked));
      expect(getBlock(back, const BlockId('p'))?.markAttrs, {'bold': true});
      _assertSameDocument(marked, back);
    });
  });

  group('(b) authoring (ids omitted → minted)', () {
    final handAuthored = jsonEncode({
      'format': 'taleweaver-json',
      'version': 1,
      'root': {
        'type': 'document',
        'children': [
          {
            'type': 'heading',
            'attrs': {'headingLevel': 1},
            'content': [
              {'text': 'Title'}
            ],
          },
          {
            'type': 'paragraph',
            'content': [
              {
                'text': 'Body ',
                'attrs': {'bold': true}
              },
              {'text': 'text'},
            ],
          },
        ],
      },
    });

    test(
        'drops a stored null inline attr and re-keys a legacy formattingSuggestionId on decode (the upgrade normalization; JSON format unchanged)',
        () {
      final withNull = jsonEncode({
        'format': 'taleweaver-json',
        'version': 1,
        'root': {
          'type': 'document',
          'children': [
            {
              'type': 'paragraph',
              'content': [
                {
                  'text': 'x',
                  'attrs': {
                    'bold': true,
                    'link': null,
                    'formattingSuggestionId': 'f1'
                  }
                }
              ]
            },
          ],
        },
      });
      final d = _ser().decode(withNull);
      final para = iterateLeafBlocksInDocumentOrder(d).first;
      expect(_ic(para.inlineContent), [
        {
          'text': 'x',
          'attrs': {'bold': true, 'formattingSuggestionId:f1': true}
        }
      ]);
    });

    test(
        'decodes id-less JSON to a valid Document with minted ids + derived links',
        () {
      final d = _ser().decode(handAuthored);
      final root = getBlock(d, d.rootId)!;
      expect(root.type, 'document');
      // No implicit final section in the Dart model: the blocks sit directly
      // under the root.
      final headId = root.firstChildId!;
      final head = getBlock(d, headId)!;
      expect(head.type, 'heading');
      expect(head.parentId, root.id);
      expect(head.prevSiblingId, isNull);
      expect(head.attrs, {'headingLevel': 1});
      expect(_ic(head.inlineContent), [
        {'text': 'Title', 'attrs': {}}
      ]);
      final para = getBlock(d, head.nextSiblingId!)!;
      expect(para.type, 'paragraph');
      expect(para.prevSiblingId, headId);
      expect(para.nextSiblingId, isNull);
      expect(_ic(para.inlineContent), [
        {
          'text': 'Body ',
          'attrs': {'bold': true}
        },
        {'text': 'text', 'attrs': {}},
      ]);
    });

    test(
        'decoding the same id-less JSON twice yields distinct ids but identical structure',
        () {
      final s1 = _ser('a').decode(handAuthored);
      final s2 = _ser('b').decode(handAuthored);
      expect(s1.rootId, isNot(s2.rootId));
      List<dynamic> shape(State s) => [
            for (final b in iterateBlocksInDocumentOrder(s))
              [b.type, b.attrs, _ic(b.inlineContent)],
          ];
      expect(shape(s1), shape(s2));
    });
  });

  group('(c) wire-golden — kind-driven children/content rule', () {
    test(
        'container emits children (no content), inline-bearing-leaf emits content (even []), atomic-leaf emits neither',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'hr'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'hr',
            inlineContent: inlineContent([])),
        buildBlock(
            id: 'hr',
            type: 'horizontal-line',
            parentId: 'doc',
            prevSiblingId: 'p'),
      ]);
      final obj = jsonDecode(_ser().encode(d)) as Map<String, dynamic>;
      expect(obj['format'], 'taleweaver-json');
      expect(obj['version'], 1);
      // No implicit final section / Invariant-I trailing ¶ in the Dart model.
      expect(obj['root'], {
        'id': 'doc',
        'type': 'document',
        'children': [
          {'id': 'p', 'type': 'paragraph', 'content': []},
          {'id': 'hr', 'type': 'horizontal-line'},
        ],
      });
      for (final k in [
        'listDefs',
        'comments',
        'suggestions',
        'embedContents',
        'templateContents'
      ]) {
        expect(obj.containsKey(k), isFalse, reason: k);
      }
    });
  });

  group('(d) malformed decode', () {
    test('throws MalformedDocumentError for {}', () {
      expect(() => _ser().decode('{}'), _malformed);
    });
    test('throws MalformedDocumentError for wrong format', () {
      expect(
          () => _ser().decode(jsonEncode({
                'format': 'nope',
                'version': 1,
                'root': {'type': 'document'}
              })),
          _malformed);
    });
    test('throws MalformedDocumentError for missing/non-1 version', () {
      expect(
          () => _ser().decode(jsonEncode({
                'format': jsonFormat,
                'root': {'type': 'document'}
              })),
          _malformed);
      expect(
          () => _ser().decode(jsonEncode({
                'format': jsonFormat,
                'version': 2,
                'root': {'type': 'document'}
              })),
          _malformed);
    });
    test('throws MalformedDocumentError for missing root', () {
      expect(
          () => _ser().decode(jsonEncode({'format': jsonFormat, 'version': 1})),
          _malformed);
    });
    test(
        'throws MalformedDocumentError for a listDefs entry whose levels is not an array',
        () {
      expect(
          () => _ser().decode(_envelopeWith({
                'listDefs': {
                  'l1': {'levels': 'x'}
                }
              })),
          _malformed);
    });
    test(
        'throws MalformedDocumentError for a listDefs level missing a required field',
        () {
      expect(
          () => _ser().decode(_envelopeWith({
                'listDefs': {
                  'l1': {
                    'levels': [
                      {'style': 'decimal', 'start': 1}
                    ]
                  }
                }
              })),
          _malformed);
    });
    test(
        'throws MalformedDocumentError for a listDefs level with an invalid style',
        () {
      expect(
          () => _ser().decode(_envelopeWith({
                'listDefs': {
                  'l1': {
                    'levels': [
                      {'style': 'bogus', 'start': 1, 'restart': 'never'}
                    ]
                  }
                }
              })),
          _malformed);
    });
    test('throws MalformedDocumentError for a comment missing replies', () {
      expect(
          () => _ser().decode(_envelopeWith({
                'comments': {
                  'c1': {
                    'author': 'a',
                    'body': 'b',
                    'createdAt': 1,
                    'resolved': false
                  }
                }
              })),
          _malformed);
    });
    test(
        'throws MalformedDocumentError for a comment with non-boolean resolved',
        () {
      expect(
          () => _ser().decode(_envelopeWith({
                'comments': {
                  'c1': {
                    'author': 'a',
                    'body': 'b',
                    'createdAt': 1,
                    'replies': [],
                    'resolved': 'no'
                  }
                }
              })),
          _malformed);
    });
    test('throws MalformedDocumentError for a comment with a malformed reply',
        () {
      expect(
          () => _ser().decode(_envelopeWith({
                'comments': {
                  'c1': {
                    'author': 'a',
                    'body': 'b',
                    'createdAt': 1,
                    'replies': [
                      {'id': 'r1', 'author': 'x', 'body': 'y'}
                    ],
                    'resolved': false,
                  }
                }
              })),
          _malformed);
    });
    test(
        'throws MalformedDocumentError for a suggestion whose kind is not in the valid set',
        () {
      expect(
          () => _ser().decode(_envelopeWith({
                'suggestions': {
                  's1': {'kind': 'bogus', 'author': 'a', 'createdAt': 1}
                }
              })),
          _malformed);
    });
    test('throws MalformedDocumentError for a suggestion missing author', () {
      expect(
          () => _ser().decode(_envelopeWith({
                'suggestions': {
                  's1': {'kind': 'insertion', 'createdAt': 1}
                }
              })),
          _malformed);
    });
    // JSON cannot carry Infinity / NaN; `1e300` covers the unsafe-integer case.
    for (final order in <dynamic>['2', 1e300, -1, 1.5, null]) {
      test(
          'throws MalformedDocumentError for a suggestion whose order ($order) is not a non-negative safe integer',
          () {
        expect(
            () => _ser().decode(_envelopeWith({
                  'suggestions': {
                    's1': {
                      'kind': 'insertion',
                      'author': 'a',
                      'createdAt': 1,
                      'order': order
                    }
                  }
                })),
            _malformed);
      });
    }
    test(
        'throws MalformedDocumentError for a suggestion with a non-object proposedAttrs',
        () {
      expect(
          () => _ser().decode(_envelopeWith({
                'suggestions': {
                  's1': {
                    'kind': 'formatting',
                    'author': 'a',
                    'createdAt': 1,
                    'proposedAttrs': 'x'
                  }
                }
              })),
          _malformed);
    });
  });

  group('(e) tables deferred; table-of-contents is NOT a table', () {
    test(
        'encoding a state with a table block throws a clear error mentioning binary',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 't', lastChildId: 't'),
        buildBlock(id: 't', type: 'table', parentId: 'doc'),
      ]);
      expect(() => _ser().encode(d),
          throwsA(predicate((e) => '$e'.toLowerCase().contains('table'))));
      expect(() => _ser().encode(d),
          throwsA(predicate((e) => '$e'.toLowerCase().contains('binary'))));
    });
    test('decoding JSON with a table-typed node throws MalformedDocumentError',
        () {
      final wire = jsonEncode({
        'format': jsonFormat,
        'version': 1,
        'root': {
          'type': 'document',
          'children': [
            {'type': 'table', 'children': []}
          ],
        },
      });
      expect(() => _ser().decode(wire), _malformed);
    });
    test(
        'NEGATIVE control: a table-of-contents block round-trips successfully (atomic leaf, not a table)',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'toc',
            lastChildId: 'toc'),
        buildBlock(id: 'toc', type: 'table-of-contents', parentId: 'doc'),
      ]);
      final ser = _ser();
      final back = ser.decode(ser.encode(d));
      expect(getBlock(back, const BlockId('toc'))?.type, 'table-of-contents');
      expect(getBlock(back, const BlockId('toc'))?.inlineContent, isNull);
    });
  });
}
