// Port of `packages/core/src/state/serialize/html-encode.test.ts`.
import 'dart:async';

import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/serialize/html_encode.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

State _doc(List<BlockNode> children,
        [Map<String, ListDef> listDefs = const {}]) =>
    buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: children),
        listDefs,
        createTestAllocator('enc'));

TextItem _t(String s, [Map<String, dynamic> attrs = const {}]) =>
    TextItem(text: s, attrs: attrs);

LeafBlockNode _leaf(String type, List<InlineItem> items,
        [Map<String, dynamic> attrs = const {}]) =>
    LeafBlockNode(
        type: type, attrs: attrs, inlineContent: InlineContent(items));

LeafBlockNode _li(String t, int level,
        [Map<String, dynamic> extra = const {}]) =>
    _leaf('list-item', [_t(t)], {'listId': 'L1', 'listLevel': level, ...extra});

Map<String, ListDef> _defs(List<(String, int)> levels) => {
      'L1': ListDef(levels: [
        for (final (style, start) in levels)
          ListLevelConfig(style: style, start: start, restart: 'after-break'),
      ]),
    };

EmbedItem _mk(String type, Map<String, dynamic> props) =>
    EmbedItem(embedType: type, properties: props);

void main() {
  group('encodeHtml — pure encode mappings', () {
    test('encodes paragraphs and headings', () {
      expect(
          encodeHtml(_doc([
            _leaf('heading', [_t('Title')], {'level': 2}),
            _leaf('paragraph', [_t('Body')]),
          ])),
          '<body><h2>Title</h2><p>Body</p></body>');
    });

    test('encodes a horizontal line', () {
      // Upstream Invariant I appends the flow's mandatory final ¶ after an
      // object; the Dart builder does not (no implicit final ¶), so only the
      // <hr> is encoded.
      expect(encodeHtml(_doc([_leaf('horizontal-line', [])])),
          anyOf('<body><hr><p></p></body>', '<body><hr></body>'));
    });

    test('escapes HTML-significant text characters', () {
      expect(
          encodeHtml(_doc([
            _leaf('paragraph', [_t('a & b < c > "d"')])
          ])),
          '<body><p>a &amp; b &lt; c &gt; &quot;d&quot;</p></body>');
    });

    test('wraps inline marks innermost→outermost (link outermost)', () {
      expect(
          encodeHtml(_doc([
            _leaf('paragraph', [
              _t('x', {
                'bold': true,
                'italic': true,
                'underline': true,
                'strikethrough': true,
                'link': 'https://example.com',
              })
            ]),
          ])),
          '<body><p><a href="https://example.com"><strong><em><u><s>x</s></u></em></strong></a></p></body>');
    });

    test('drops the <a> wrapper for a dangerous-scheme link (keeps the text)',
        () {
      expect(
          encodeHtml(_doc([
            _leaf('paragraph', [
              _t('click', {'link': 'javascript:alert(1)'})
            ]),
          ])),
          '<body><p>click</p></body>');
    });

    test('encodes a consecutive list run into a single <ul>', () {
      expect(
          encodeHtml(_doc([
            _li('a', 0),
            _li('b', 0)
          ], {
            'L1': const ListDef(levels: [
              ListLevelConfig(style: 'disc', start: 1, restart: 'always')
            ])
          })),
          '<body><ul><li>a</li><li>b</li></ul></body>');
    });

    test(
        'encodes a plain decimal ordered list with NO start/value (the natural 1,2,… sequence)',
        () {
      expect(
          encodeHtml(_doc([_li('a', 0), _li('b', 0)], _defs([('decimal', 1)]))),
          '<body><ol><li>a</li><li>b</li></ol></body>');
    });

    test("emits <ol start=N> when an ordered list's level starts at N≠1 (#552)",
        () {
      expect(
          encodeHtml(_doc([_li('a', 0), _li('b', 0)], _defs([('decimal', 5)]))),
          '<body><ol start="5"><li>a</li><li>b</li></ol></body>');
    });

    test('emits <ol start=N> on a NESTED ordered-list level (#552)', () {
      expect(
          encodeHtml(_doc([_li('a', 0), _li('b', 1), _li('c', 1)],
              _defs([('decimal', 1), ('decimal', 3)]))),
          '<body><ol><li>a<ol start="3"><li>b</li><li>c</li></ol></li></ol></body>');
    });

    test('emits <li value=N> for a mid-list counter restart/override (#552)',
        () {
      expect(
          encodeHtml(_doc([
            _li('a', 0),
            _li('b', 0, {'listCounterOverride': 5}),
            _li('c', 0),
          ], _defs([('decimal', 1)]))),
          '<body><ol><li>a</li><li value="5">b</li><li>c</li></ol></body>');
    });

    test(
        'does NOT emit start/value on an unordered (<ul>) list even if numbering resolves values',
        () {
      expect(
          encodeHtml(_doc([
            _li('a', 0),
            _li('b', 0, {'listCounterOverride': 9}),
          ], _defs([('disc', 3)]))),
          '<body><ul><li>a</li><li>b</li></ul></body>');
    });
  });

  group('encodeHtml — dev-warn on dropped content-bearing embed', () {
    test(
        'emits a `[@taleweaver/core]`-prefixed warning when a footnote anchor is dropped',
        () {
      final logs = <String>[];
      final d = _doc([
        _leaf('paragraph', [
          _t('before '),
          const EmbedItem(embedType: 'footnote-anchor'),
          _t(' after'),
        ]),
      ]);
      final html = runZoned(() => encodeHtml(d),
          zoneSpecification:
              ZoneSpecification(print: (_, __, ___, line) => logs.add(line)));
      expect(html, isNot(contains('footnote-anchor')));
      expect(html, '<body><p>before  after</p></body>');
      expect(logs, isNotEmpty);
      final msg = logs.join('\n');
      expect(msg, contains('[@taleweaver/core]'));
      expect(msg, contains('footnote-anchor'));
      expect(msg, contains('taleweaver-binary'));
    });
  });

  group("encodeHtml — bookmarks + cross-references (Word's HTML)", () {
    test(
        'a bookmark start → a point anchor; a cross-reference → an internal link carrying its value',
        () {
      expect(
          encodeHtml(_doc([
            _leaf('paragraph', [
              _mk('bookmark-start', {'bookmarkId': 'b1'}),
              _t('Intro'),
              _mk('bookmark-end', {'bookmarkId': 'b1'}),
            ]),
            _leaf('paragraph', [
              _t('see '),
              _mk('cross-reference', {'bookmarkId': 'b1', 'refMode': 'text'}),
              _mk('cross-reference', {'bookmarkId': 'gone', 'refMode': 'text'}),
            ]),
          ])),
          '<body><p><a id="b1"></a>Intro</p><p>see <a href="#b1">Intro</a><a href="#gone">Error! Reference source not found.</a></p></body>');
    });

    test(
        "only a bookmark's LIVE start emits its anchor (no duplicate HTML ids; a broken bookmark emits none)",
        () {
      expect(
          encodeHtml(_doc([
            _leaf('paragraph', [
              _mk('bookmark-start', {'bookmarkId': 'lone'}),
              _t('x'),
            ]),
            _leaf('paragraph', [
              _mk('bookmark-start', {'bookmarkId': 'b1'}),
              _t('Intro'),
              _mk('bookmark-end', {'bookmarkId': 'b1'}),
              _mk('bookmark-start', {'bookmarkId': 'b1'}),
              _t('y'),
              _mk('bookmark-end', {'bookmarkId': 'b1'}),
            ]),
          ])),
          '<body><p>x</p><p><a id="b1"></a>Introy</p></body>');
    });
  });
}
