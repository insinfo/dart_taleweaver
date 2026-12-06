import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/serialize/docx_serializer.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'docx_test_support.dart';

State roundTrip(State state, {Set<String>? exportFeatures}) {
  final exported = encodeDocxWithReport(state);
  expect(validateDocxPackage(exported.bytes), isEmpty);
  exportFeatures?.addAll(exported.unsupportedFeatures);
  final result = decodeDocxWithReport(exported.bytes,
      allocator: createTestAllocator('rt'));
  return result.state;
}

void expectRoundTrip(State state) {
  const encoder = JsonEncoder.withIndent(' ');
  final before = encoder.convert(canonical(state));
  final after = encoder.convert(canonical(roundTrip(state)));
  expect(after, before, reason: _lineDiff(before, after));
}

/// First differing lines of two dumps, for readable failures.
String _lineDiff(String expected, String actual) {
  final a = expected.split('\n');
  final b = actual.split('\n');
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  String window(List<String> lines) =>
      lines.sublist(i, (i + 12).clamp(0, lines.length)).join('\n');
  return 'first difference at line $i\n--- expected\n${window(a)}'
      '\n+++ actual\n${window(b)}';
}

const _t0 = 1700000000000; // whole seconds

void main() {
  group('DOCX round trip', () {
    test('run formatting, links and language', () {
      expectRoundTrip(build(box('document', [
        p([
          tx('bold ', {'bold': true}),
          tx('italic ', {'italic': true}),
          tx('under ', {'underline': true}),
          tx('strike ', {'strikethrough': true}),
          tx('color ', {'color': '#336699'}),
          tx('named ', {'highlight': '#ffff00'}),
          tx('custom ', {'highlight': '#fff59d'}),
          tx('shade ', {'backgroundColor': '#eeeeee'}),
          // Model px of Word point sizes: 18pt = 24px, 10.5pt = 14px.
          tx('size ', {'fontSize': 24.0}),
          tx('half ', {'fontSize': 14.0}),
          tx('font ', {'fontFamily': 'Georgia'}),
          tx('caps ', {'textTransform': 'uppercase'}),
          tx('spaced ', {'letterSpacing': 1.5}),
          tx('lang ', {'lang': 'en-US'}),
          tx('link', {'link': 'https://example.com/a?b=1&c=2'}),
          tx(' mixed', {
            'bold': true,
            'italic': true,
            'link': 'mailto:a@b.c',
          }),
        ]),
      ])));
    });

    test('paragraph formatting, tabs, page breaks and paragraph marks', () {
      expectRoundTrip(build(box('document', [
        t('start'),
        p([tx('centered')], attrs: {'textAlign': 'center'}),
        p([tx('end')], attrs: {'textAlign': 'end'}),
        p([
          tx('justified')
        ], attrs: {
          'textAlign': 'justify',
          'marginInlineStart': 36.0,
          'marginInlineEnd': 18.0,
          'textIndent': -18.0,
          'marginBlockStart': 12.0,
          'marginBlockEnd': 3.0,
          'lineHeight': 1.5,
        }),
        p([tx('first line')], attrs: {'textIndent': 24.0}),
        p([tx('after break')], attrs: {'breakBefore': 'page'}),
        p([
          tx('a'),
          em('tab'),
          tx('b'),
          em('hard-break'),
          tx('c‑d'),
        ], attrs: {
          'tabStops': [
            {'position': 72.0, 'alignment': 'left', 'leader': 'none'},
            {'position': 144.0, 'alignment': 'center', 'leader': 'dot'},
            {'position': 216.0, 'alignment': 'right', 'leader': 'dash'},
            {'position': 288.0, 'alignment': 'decimal', 'leader': 'line'},
          ],
        }),
        p([tx('mark')], mark: {'bold': true, 'fontSize': 14.0}),
      ])));
    });

    test('headings and multi-level lists with restarts', () {
      expectRoundTrip(build(
        box('document', [
          for (var level = 1; level <= 6; level++)
            p([tx('Heading $level')], type: 'heading', attrs: {'level': level}),
          p([tx('one')], type: 'list-item', attrs: {'listId': 'L1'}),
          p([tx('one.a')],
              type: 'list-item', attrs: {'listId': 'L1', 'listLevel': 1}),
          p([tx('one.b')],
              type: 'list-item', attrs: {'listId': 'L1', 'listLevel': 1}),
          p([tx('two')], type: 'list-item', attrs: {'listId': 'L1'}),
          t('interruption'),
          p([tx('restarted')], type: 'list-item', attrs: {'listId': 'L1'}),
          p([tx('five')],
              type: 'list-item',
              attrs: {'listId': 'L1', 'listCounterOverride': 5}),
          p([tx('six')], type: 'list-item', attrs: {'listId': 'L1'}),
          p([tx('bullet')], type: 'list-item', attrs: {'listId': 'B1'}),
          p([tx('circle')],
              type: 'list-item', attrs: {'listId': 'B1', 'listLevel': 1}),
          p([tx('square')],
              type: 'list-item', attrs: {'listId': 'B1', 'listLevel': 2}),
        ]),
        listDefs: {
          'L1': const ListDef(levels: [
            ListLevelConfig(style: 'decimal', start: 1, restart: 'after-break'),
            ListLevelConfig(
                style: 'lower-alpha', start: 1, restart: 'after-break'),
            ListLevelConfig(style: 'upper-roman', start: 3, restart: 'never'),
          ]),
          'B1': const ListDef(levels: [
            ListLevelConfig(style: 'disc', start: 1, restart: 'after-break'),
            ListLevelConfig(style: 'circle', start: 1, restart: 'after-break'),
            ListLevelConfig(style: 'square', start: 1, restart: 'after-break'),
          ]),
        },
      ));
    });

    test('tables with spans, header rows, widths and nested tables', () {
      N cell(List<N> children, [Map<String, dynamic> attrs = const {}]) =>
          box('table-cell', children, attrs: attrs);
      final nested = box('table', [
        box('table-row', [
          cell([t('n1')]),
          cell([t('n2')]),
        ]),
      ], attrs: {
        'columnWidths': [0.5, 0.5]
      });
      expectRoundTrip(build(box('document', [
        box('table', [
          box('table-row', [
            cell([t('A')], {'colSpan': 2}),
            cell([t('C')], {'rowSpan': 2}),
          ]),
          box('table-row', [
            cell([t('D'), t('D2')]),
            cell([nested]),
          ]),
          box('table-row', [
            cell([t('G')]),
            cell([t('H')]),
            cell([t('I')]),
          ]),
        ], attrs: {
          'columnWidths': [0.25, 0.25, 0.5],
          'headerRowCount': 1,
        }),
        t('after'),
      ])));
    });

    test('images, text boxes, shapes, lines and table of contents', () {
      expectRoundTrip(build(box('document', [
        atom('image', {
          'src': pngDataUrl,
          'width': 120.0,
          'height': 80.0,
          'alt': 'Logo',
        }),
        atom('image', {
          'src': pngDataUrl,
          'width': 50.0,
          'height': 50.0,
          'wrap': 'left',
        }),
        t('wrapped text'),
        atom('image', {
          'src': pngDataUrl,
          'width': 60.0,
          'height': 40.0,
          'wrap': 'right',
        }),
        p([
          tx('inline '),
          em('inline-image', {
            'src': pngDataUrl,
            'width': 12.0,
            'height': 12.0,
            'alt': 'icon',
          }),
          tx(' image'),
        ]),
        p([
          em('inline-image', {
            'src': pngDataUrl,
            'width': 20.0,
            'height': 20.0,
            'alt': '',
          }),
        ]),
        p([tx('Inside the box')],
            type: 'text-box',
            attrs: {
              'width': 180.0,
              'height': 72.0,
              'alignment': 'center',
              'fill': '#ffffff',
              'outline': '#1f4e79',
              'outlineWidth': 1.0,
            }),
        p([],
            type: 'shape',
            attrs: {
              'width': 144.0,
              'height': 96.0,
              'alignment': 'inline-end',
              'fill': '#e7def7',
              'outline': '#5d3f8c',
              'outlineWidth': 1.0,
              'shapeKind': 'ellipse',
            }),
        atom('horizontal-line', {}),
        atom('table-of-contents', {
          'levels': [1, 2, 3],
          'showPageNumbers': false,
        }),
        p([tx('Title')], type: 'heading', attrs: {'level': 1}),
        atom('table-of-contents', {}),
      ])));
    });

    test('sections, page setup, columns and headers/footers', () {
      expectRoundTrip(build(
        box('document', [
          box('section', [
            t('portrait'),
          ], attrs: {
            'pageInlineSize': 595.3,
            'pageBlockSize': 841.9,
            'pageMargins': {
              'blockStart': 72.0,
              'inlineEnd': 54.0,
              'blockEnd': 72.0,
              'inlineStart': 54.0,
            },
            'headerBlockId': 'h1',
            'footerBlockId': 'f1',
          }),
          box('section', [
            t('landscape in two columns'),
            box('table', [
              box('table-row', [
                box('table-cell', [t('x')]),
              ]),
            ], attrs: {
              'columnWidths': [1.0]
            }),
          ], attrs: {
            'pageInlineSize': 841.9,
            'pageBlockSize': 595.3,
            'pageMargins': {
              'blockStart': 36.0,
              'inlineEnd': 36.0,
              'blockEnd': 36.0,
              'inlineStart': 36.0,
            },
            'columnCount': 2,
            'columnGap': 24.0,
            'columnRule': {'width': 1.0, 'style': 'solid', 'color': '#000000'},
            'headerBlockId': 'h2',
            'footerBlockId': 'f1',
          }),
        ]),
        templates: [
          box(
              'template-body',
              [
                p([
                  tx('Header one — page '),
                  em('page-field',
                      {'fieldKind': 'page-number', 'numberStyle': 'decimal'}),
                  tx(' of '),
                  em('page-field',
                      {'fieldKind': 'page-count', 'numberStyle': 'decimal'}),
                ]),
              ],
              id: 'h1'),
          box('template-body', [t('Header two')], id: 'h2'),
          box(
              'template-body',
              [
                p([
                  em('page-field', {
                    'fieldKind': 'page-number',
                    'numberStyle': 'lower-roman'
                  }),
                ], attrs: {
                  'textAlign': 'center'
                }),
              ],
              id: 'f1'),
        ],
      ));
    });

    test('a section without header after one with a header', () {
      expectRoundTrip(build(
        box('document', [
          box('section', [t('with header')], attrs: {'headerBlockId': 'h'}),
          // '' unlinks the section with no header (absent = linked).
          box('section', [t('without header')], attrs: {'headerBlockId': ''}),
          box('section', [t('linked to previous: no header either')]),
        ]),
        templates: [
          box('template-body', [t('Header')], id: 'h'),
        ],
      ));
    });

    test('single-section page setup and header on the root', () {
      expectRoundTrip(build(
        box('document', [
          t('body')
        ], attrs: {
          'pageInlineSize': 612.0,
          'pageBlockSize': 792.0,
          'pageMargins': {
            'blockStart': 72.0,
            'inlineEnd': 72.0,
            'blockEnd': 72.0,
            'inlineStart': 72.0,
          },
          'headerBlockId': 'hh',
          'footnoteNumberingFormat': 'lower-roman',
          'footnoteNumberingReset': 'restart-per-page',
        }),
        templates: [
          box('template-body', [t('Only header')], id: 'hh'),
        ],
      ));
    });

    test('footnotes', () {
      expectRoundTrip(build(
        box('document', [
          p([
            tx('Claim'),
            em('footnote-anchor', {'contentBlockId': 'fn1'}),
            tx(' and another'),
            em('footnote-anchor', {'contentBlockId': 'fn2'}, {'bold': true}),
            tx('.'),
          ]),
        ]),
        embeds: [
          box(
              'footnote-body',
              [
                p([
                  tx('Source: '),
                  tx('Book', {'italic': true}),
                ]),
              ],
              id: 'fn1'),
          box('footnote-body', [t('First'), t('Second paragraph')], id: 'fn2'),
        ],
      ));
    });

    test('comments with replies and resolution', () {
      expectRoundTrip(build(
        box('document', [
          p([
            tx('Before '),
            em('comment-start', {'commentId': 'c1'}),
            tx('commented'),
          ]),
          p([
            tx('still'),
            em('comment-end', {'commentId': 'c1'}),
            tx(' and '),
            em('comment-start', {'commentId': 'c2'}),
            tx('resolved'),
            em('comment-end', {'commentId': 'c2'}),
          ]),
        ]),
        comments: [
          CommentRecord(
            id: const CommentId('c1'),
            author: 'Ana Souza',
            body: 'Please check\nsecond line',
            createdAt: _t0,
            replies: const [
              CommentReply(
                  id: 'r1',
                  author: 'Bruno',
                  body: 'Done',
                  createdAt: _t0 + 60000),
              CommentReply(
                  id: 'r2',
                  author: 'Ana Souza',
                  body: 'Thanks',
                  createdAt: _t0 + 120000),
            ],
            resolved: false,
          ),
          const CommentRecord(
            id: CommentId('c2'),
            author: 'Carla',
            body: 'Ok',
            createdAt: _t0 + 1000,
            replies: [],
            resolved: true,
          ),
        ],
      ));
    });

    test('tracked changes: insertions, deletions, marks and formatting', () {
      SuggestionRecord record(String id, String kind,
              {Map<String, dynamic>? proposed, String author = 'Ana'}) =>
          SuggestionRecord(
            id: SuggestionId(id),
            kind: kind,
            author: author,
            createdAt: _t0,
            proposedAttrs: proposed,
          );
      expectRoundTrip(build(
        box('document', [
          p([
            tx('kept '),
            tx('inserted', {insertionSuggestionAttr: 's1'}),
            tx(' '),
            tx('deleted', {deletionSuggestionAttr: 's2'}),
            tx(' '),
            tx('both', {
              insertionSuggestionAttr: 's3',
              deletionSuggestionAttr: 's4',
            }),
            tx(' '),
            tx('linked', {
              insertionSuggestionAttr: 's5',
              'link': 'https://example.com',
            }),
            tx(' '),
            tx('reformatted', {
              'italic': true,
              formattingSuggestionKey(const SuggestionId('s6')): true,
            }),
          ]),
          p([tx('split here')],
              brk: const BreakSuggestion(insertionId: SuggestionId('s7'))),
          p([tx('joined')],
              brk: const BreakSuggestion(deletionId: SuggestionId('s8'))),
          t('end'),
        ]),
        suggestions: [
          record('s1', 'insertion'),
          record('s2', 'deletion', author: 'Bruno'),
          record('s3', 'insertion', author: 'Carla'),
          record('s4', 'deletion', author: 'Davi'),
          record('s5', 'insertion', author: 'Eva'),
          record('s6', 'formatting',
              proposed: {'bold': true, 'italic': null}, author: 'Fábio'),
          record('s7', 'insertion', author: 'Gil'),
          record('s8', 'deletion', author: 'Hana'),
        ],
      ));
    });

    test('bookmarks, cross-references and page fields', () {
      final uuid = '0f8fad5b-d9cb-469f-a165-70867728950e';
      expectRoundTrip(build(
        box('document', [
          p(
              [
                em('bookmark-start', {'bookmarkId': uuid}),
                tx('Target heading'),
                em('bookmark-end', {'bookmarkId': uuid}),
              ],
              type: 'heading',
              attrs: {'level': 2},
              id: 'hd'),
          p(
              [
                em('bookmark-start', {'bookmarkId': 'plainName'}),
                tx('item'),
                em('bookmark-end', {'bookmarkId': 'plainName'}),
              ],
              type: 'list-item',
              attrs: {'listId': 'L'},
              id: 'li'),
          p([
            tx('See '),
            em('cross-reference', {
              'targetId': 'hd',
              'bookmarkId': uuid,
              'refMode': 'text',
            }),
            tx(' on page '),
            em('cross-reference', {
              'targetId': 'hd',
              'bookmarkId': uuid,
              'refMode': 'page',
              'numberStyle': 'upper-roman',
            }),
            tx(', item '),
            em('cross-reference', {
              'targetId': 'li',
              'bookmarkId': 'plainName',
              'refMode': 'number',
            }),
            tx(', jump '),
            tx('here', {'link': '#$uuid'}),
          ]),
        ]),
        listDefs: {
          'L': const ListDef(levels: [
            ListLevelConfig(style: 'decimal', start: 1, restart: 'after-break'),
          ]),
        },
      ));
    });

    test('exports a structurally valid package with every part', () {
      final state = build(
        box('document', [
          p([
            tx('x'),
            em('footnote-anchor', {'contentBlockId': 'fn'}),
            em('comment-start', {'commentId': 'c'}),
            tx('y'),
            em('comment-end', {'commentId': 'c'}),
          ]),
          atom('image', {'src': pngDataUrl, 'width': 10.0, 'height': 10.0}),
        ], attrs: {
          'headerBlockId': 'h',
          'footerBlockId': 'f',
        }),
        embeds: [
          box('footnote-body', [t('note')], id: 'fn')
        ],
        templates: [
          box('template-body', [t('head')], id: 'h'),
          box(
              'template-body',
              [
                p([
                  em('inline-image',
                      {'src': pngDataUrl, 'width': 5, 'height': 5, 'alt': ''}),
                ]),
              ],
              id: 'f'),
        ],
        comments: [
          const CommentRecord(
            id: CommentId('c'),
            author: 'A',
            body: 'b',
            createdAt: 0,
            replies: [],
            resolved: false,
          ),
        ],
      );
      final bytes = encodeDocx(state);
      expect(validateDocxPackage(bytes), isEmpty);
      final parts = readZip(bytes);
      for (final name in [
        '[Content_Types].xml',
        '_rels/.rels',
        'word/document.xml',
        'word/_rels/document.xml.rels',
        'word/styles.xml',
        'word/settings.xml',
        'word/numbering.xml',
        'word/footnotes.xml',
        'word/comments.xml',
        'word/commentsExtended.xml',
        'word/header1.xml',
        'word/footer1.xml',
        'word/_rels/footer1.xml.rels',
        'word/media/image1.png',
      ]) {
        expect(parts.keys, contains(name));
      }
      // The same image is stored once.
      expect(
          parts.keys.where((k) => k.startsWith('word/media/')), hasLength(1));
      for (final entry in parts.entries) {
        if (entry.key.endsWith('.xml') || entry.key.endsWith('.rels')) {
          expect(isWellFormedXml(utf8.decode(entry.value)), isTrue,
              reason: entry.key);
        }
      }
      expect(base64Encode(parts['word/media/image1.png']!), pngBase64);
    });

    test('rejects bytes that are not a DOCX', () {
      expect(() => decodeDocx(Uint8List.fromList([1, 2, 3])),
          throwsA(isA<Error>()));
      expect(validateDocxPackage(Uint8List.fromList([1, 2, 3])), isNotEmpty);
    });
  });
}
