import 'package:test/test.dart';
import 'package:taleweaver/src/core/digital/html_parser.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/serialize/html_decode.dart';
import 'package:taleweaver/src/core/state/serialize/html_encode.dart';
import 'package:taleweaver/src/core/state/serialize/html_node.dart';

void main() {
  group('dartHtmlParser', () {
    test('returns BODY element node with uppercase tag names', () {
      final body = dartHtmlParser('<p>Hello <strong>world</strong></p>');
      expect(body.kind, HtmlNodeKind.element);
      expect(body.tagName, 'BODY');
      expect(body.children, hasLength(1));

      final p = body.children.first;
      expect(p.tagName, 'P');
      expect(p.children, hasLength(1));
      expect(p.children.first.tagName, 'STRONG');
      expect(p.childNodes, hasLength(2));
      expect(p.childNodes[0].kind, HtmlNodeKind.text);
      expect(p.childNodes[0].data, 'Hello ');
    });

    test('distinguishes element, text, and comment (other) nodes', () {
      final body = dartHtmlParser('<p>a</p><!-- note --><p>b</p>');
      expect(body.childNodes, hasLength(3));
      expect(body.childNodes[1].kind, HtmlNodeKind.other);
      expect(body.childNodes[1].tagName, '');
      expect(body.childNodes[1].data, '');
      expect(body.children, hasLength(2));
      expect(body.children.first.tagName, 'P');
    });

    test('parses inline style properties in camelCase and kebab-case', () {
      final body = dartHtmlParser(
        '<p style="text-align: left; text-align: center !important; width: 240px;">Hi</p>',
      );
      final p = body.children.single;
      expect(p.getStyleProperty('textAlign'), 'center');
      expect(p.getStyleProperty('text-align'), 'center');
      expect(p.getStyleProperty('width'), '240px');
      expect(p.getStyleProperty('color'), isNull);
    });

    test('reads attributes case-insensitively', () {
      final body =
          dartHtmlParser('<a href="https://example.com" id="bm1">Go</a>');
      final a = body.children.single;
      expect(a.getAttribute('href'), 'https://example.com');
      expect(a.getAttribute('HREF'), 'https://example.com');
      expect(a.getAttribute('id'), 'bm1');
      expect(a.getAttribute('missing'), isNull);
    });

    test('decodes rich HTML via decodeHtml and round-trips through encodeHtml',
        () {
      const inputHtml = '''
        <h2 style="text-align: center">Title</h2>
        <p>Hello <strong>bold</strong> and <em>italic</em> <a href="https://example.com">link</a></p>
        <ul><li>First</li><li>Second</li></ul>
      ''';

      final state =
          decodeHtml(inputHtml, createTestAllocator('h'), dartHtmlParser);
      final leaves = iterateLeafBlocksInDocumentOrder(state).toList();
      expect(leaves, hasLength(4));
      expect(leaves[0].type, 'heading');
      expect(leaves[0].attrs['level'], 2);
      expect(leaves[0].attrs['textAlign'], 'center');

      final pItems = leaves[1].inlineContent!.items;
      expect(
        pItems
            .whereType<TextItem>()
            .any((t) => t.text == 'bold' && t.attrs['bold'] == true),
        isTrue,
      );
      expect(
        pItems
            .whereType<TextItem>()
            .any((t) => t.text == 'italic' && t.attrs['italic'] == true),
        isTrue,
      );
      expect(
        pItems.whereType<TextItem>().any((t) =>
            t.text == 'link' && t.attrs['link'] == 'https://example.com'),
        isTrue,
      );

      expect(leaves[2].type, 'list-item');
      expect(leaves[3].type, 'list-item');

      final encoded = encodeHtml(state);
      expect(encoded, contains('<h2'));
      expect(encoded, contains('<strong>bold</strong>'));
      expect(encoded, contains('<em>italic</em>'));
      expect(encoded, contains('<a href='));
      expect(encoded, contains('>link</a>'));
      expect(encoded, contains('<ul>'));

      // Round-trip decode of encoded HTML preserves link URL.
      final roundTripped =
          decodeHtml(encoded, createTestAllocator('h2'), dartHtmlParser);
      final rtLeaves = iterateLeafBlocksInDocumentOrder(roundTripped).toList();
      expect(
        rtLeaves[1].inlineContent!.items.whereType<TextItem>().any((t) =>
            t.text == 'link' && t.attrs['link'] == 'https://example.com'),
        isTrue,
      );
    });
  });
}
