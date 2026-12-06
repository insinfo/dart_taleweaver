// Port of `packages/core/src/state/serialize/html-decode.test.ts`.
//
// The upstream suite hand-rolls a DOM-free test parser; the Dart port uses the
// pure-Dart `dartHtmlParser` (package:html) behind the same `HtmlNode` seam.
import 'package:taleweaver/src/core/digital/html_parser.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/serialize/html_decode.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

String _plain(State d, BlockId id) =>
    (resolveBlock(d, id)?.block.inlineContent?.items ?? const <InlineItem>[])
        .map((i) => i is TextItem ? i.text : '')
        .join();

void main() {
  group('decodeHtml — CSS white-space:normal collapsing (G1)', () {
    test('collapses inter-tag whitespace/newlines from real-world HTML (G1)',
        () {
      final d = decodeHtml(
          '<body><p>Hello\n    world</p>\n  <p>  second  </p></body>',
          createTestAllocator('ws'),
          dartHtmlParser);
      final paras = topLevelBlockIds(d);
      expect(paras.length, 2);
      expect(_plain(d, paras[0]), 'Hello world');
      expect(_plain(d, paras[1]), 'second');
    });

    test('preserves a single significant space between inline marks', () {
      final d = decodeHtml(
          '<body><p><strong>bold</strong> <em>italic</em></p></body>',
          createTestAllocator('ws2'),
          dartHtmlParser);
      expect(_plain(d, topLevelBlockIds(d)[0]), 'bold italic');
    });
  });

  group("decodeHtml — bookmarks (Word's HTML import)", () {
    test(
        'an empty <a id|name> → an EMPTY bookmark (start + end adjacent); <a href="#x"> → a link to #x',
        () {
      final d = decodeHtml(
          '<body><p><a name="_Ref1"></a>Intro <a href="#_Ref1">here</a></p></body>',
          createTestAllocator('bm'),
          dartHtmlParser);
      final items =
          resolveBlock(d, topLevelBlockIds(d)[0])!.block.inlineContent!.items;
      expect(items, hasLength(4));
      expect(
          items[0],
          isA<EmbedItem>()
              .having((e) => e.embedType, 'type', 'bookmark-start')
              .having((e) => e.properties, 'props', {
            'bookmarkId': '_Ref1'
          }).having((e) => e.attrs, 'attrs', isEmpty));
      expect(
          items[1],
          isA<EmbedItem>()
              .having((e) => e.embedType, 'type', 'bookmark-end')
              .having((e) => e.properties, 'props', {'bookmarkId': '_Ref1'}));
      expect(
          items[2],
          isA<TextItem>()
              .having((t) => t.text, 'text', 'Intro ')
              .having((t) => t.attrs, 'attrs', isEmpty));
      expect(
          items[3],
          isA<TextItem>()
              .having((t) => t.text, 'text', 'here')
              .having((t) => t.attrs, 'attrs', {'link': '#_Ref1'}));
    });
  });
}
