import 'dart:convert';
import 'dart:io' show ZLibEncoder;
import 'dart:math';
import 'dart:typed_data';

import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/named_styles.dart';
import 'package:taleweaver/src/core/state/serialize/docx/docx_zip.dart';
import 'package:taleweaver/src/core/state/serialize/docx_serializer.dart';
import 'package:taleweaver/src/core/styles/font_size_units.dart';
import 'package:test/test.dart';

import 'docx_test_support.dart';

const _rel =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships/';

/// Imports [bytes] and checks that the imported model survives an export /
/// re-import cycle unchanged.
DocxImportResult load(Uint8List bytes) {
  final result =
      decodeDocxWithReport(bytes, allocator: createTestAllocator('imp'));
  final exported = encodeDocx(result.state);
  expect(validateDocxPackage(exported), isEmpty);
  final again = decodeDocx(exported, allocator: createTestAllocator('again'));
  const encoder = JsonEncoder.withIndent(' ');
  expect(encoder.convert(canonical(again)),
      encoder.convert(canonical(result.state)),
      reason: 'export/re-import changed the imported model');
  return result;
}

Map<String, Object?> tree(DocxImportResult result) =>
    canonical(result.state)['tree'] as Map<String, Object?>;

List<Map<String, Object?>> children(Map<String, Object?> node) => [
      for (final c in node['children'] as List? ?? const [])
        c as Map<String, Object?>
    ];

List<Map<String, Object?>> items(Map<String, Object?> node) => [
      for (final c in node['items'] as List? ?? const [])
        c as Map<String, Object?>
    ];

String text(Map<String, Object?> node) =>
    items(node).map((i) => i['text'] ?? '').join();

const _styles = '''
<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri"/><w:sz w:val="24"/></w:rPr></w:rPrDefault>
<w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="288" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>
<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>
<w:style w:type="paragraph" w:styleId="Base"><w:name w:val="Base"/><w:basedOn w:val="Normal"/><w:pPr><w:jc w:val="center"/></w:pPr><w:rPr><w:color w:val="FF0000"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Derived"><w:name w:val="Derived"/><w:basedOn w:val="Base"/><w:rPr><w:b/><w:sz w:val="32"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Titulo1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:pPr><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="48"/></w:rPr></w:style>
<w:style w:type="character" w:styleId="Emph"><w:name w:val="Emph"/><w:rPr><w:i/><w:rFonts w:ascii="Georgia" w:hAnsi="Georgia"/></w:rPr></w:style>
''';

const _numbering = """
<w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:start w:val="3"/><w:numFmt w:val="upperRoman"/><w:lvlText w:val="%1."/></w:lvl>
<w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="lowerLetter"/><w:lvlText w:val="%2)"/></w:lvl></w:abstractNum>
<w:abstractNum w:abstractNumId="1"><w:lvl w:ilvl="0"><w:numFmt w:val="bullet"/><w:lvlText w:val="\u2022"/></w:lvl></w:abstractNum>
<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
<w:num w:numId="2"><w:abstractNumId w:val="0"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="10"/></w:lvlOverride></w:num>
<w:num w:numId="3"><w:abstractNumId w:val="1"/></w:num>
""";

String li(int num, int lvl, String text) =>
    '<w:p><w:pPr><w:numPr><w:ilvl w:val="$lvl"/><w:numId w:val="$num"/></w:numPr></w:pPr><w:r><w:t>$text</w:t></w:r></w:p>';

void main() {
  test('numbering', () {
    final r = load(fixture(
      li(1, 0, 'III') +
          li(1, 1, 'a') +
          li(1, 0, 'IV') +
          '<w:p><w:r><w:t>break</w:t></w:r></w:p>' +
          li(1, 0, 'V continues') +
          li(2, 0, 'X') +
          li(3, 0, 'dot'),
      parts: {'numbering.xml': part('numbering', _numbering)},
      rels: {'numbering.xml': 'numbering'},
    ));
    final list = children(tree(r));
    expect(
        list.map(text), ['III', 'a', 'IV', 'break', 'V continues', 'X', 'dot']);
    expect(list[1]['attrs'], {'listId': 'list#0', 'listLevel': 1});
    // Word keeps counting num 1 across the interruption; num 2 restarts at
    // its start override; both are reconciled with explicit counters.
    expect((list[4]['attrs'] as Map)['listCounterOverride'], 5);
    expect((list[5]['attrs'] as Map)['listCounterOverride'], 10);
    expect((list[6]['attrs'] as Map)['listId'], 'list#1');
    final lists = canonical(r.state)['lists'] as Map;
    expect(lists['list#0'], [
      {'style': 'upper-roman', 'start': 3, 'restart': 'after-break'},
      {'style': 'lower-alpha', 'start': 1, 'restart': 'after-break'},
    ]);
    expect((lists['list#1'] as List).first, containsPair('style', 'disc'));
    expect(r.report.hasWarnings, isFalse);
  });
  test('fields', () {
    final r = load(fixture(
      '<w:p><w:bookmarkStart w:id="0" w:name="_Ref1"/><w:r><w:t>Target</w:t></w:r><w:bookmarkEnd w:id="0"/></w:p>'
      '<w:p><w:r><w:t xml:space="preserve">Page </w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> PAGE \\* ROMAN </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>I</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>'
      '<w:r><w:t xml:space="preserve"> of </w:t></w:r><w:fldSimple w:instr=" NUMPAGES "><w:r><w:t>9</w:t></w:r></w:fldSimple>'
      '<w:r><w:t xml:space="preserve"> see </w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText> REF _Ref1 \\h </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>Target</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>'
      '<w:r><w:t xml:space="preserve"> p. </w:t></w:r><w:fldSimple w:instr="PAGEREF _Ref1 \\h"><w:r><w:t>1</w:t></w:r></w:fldSimple>'
      '<w:r><w:t xml:space="preserve"> </w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText> HYPERLINK "https://example.org" </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>site</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>'
      '<w:r><w:t xml:space="preserve"> </w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText> DATE </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1/1/2024</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>'
      '<w:hyperlink r:id="rId1"><w:r><w:t>rel link</w:t></w:r></w:hyperlink> <w:hyperlink w:anchor="_Ref1"><w:r><w:t>internal</w:t></w:r></w:hyperlink></w:p>'
      '<w:sdt><w:sdtPr><w:docPartObj><w:docPartGallery w:val="Table of Contents"/></w:docPartObj></w:sdtPr><w:sdtContent>'
      '<w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText> TOC \\o "1-2" \\h \\z \\u </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>Entry 1</w:t></w:r></w:p>'
      '<w:p><w:r><w:t>Entry 2</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>'
      '</w:sdtContent></w:sdt><w:p><w:r><w:t>after</w:t></w:r></w:p>',
      extraRels: {
        'rId1':
            '<Relationship Id="{id}" Type="${_rel}hyperlink" Target="https://rel.example/" TargetMode="External"/>'
      },
    ));
    final blocks = children(tree(r));
    expect(blocks.map((b) => b['type']),
        ['paragraph', 'paragraph', 'table-of-contents', 'paragraph']);
    final line = items(blocks[1]);
    Map<String, Object?> embed(String type, [int skip = 0]) =>
        line.where((i) => i['embed'] == type).elementAt(skip);
    expect(embed('page-field')['props'],
        {'fieldKind': 'page-number', 'numberStyle': 'upper-roman'});
    expect(embed('page-field', 1)['props'],
        {'fieldKind': 'page-count', 'numberStyle': 'decimal'});
    expect(embed('cross-reference')['props'],
        {'bookmark': 'bm#0', 'refMode': 'text', 'target': 'block#1'});
    expect(embed('cross-reference', 1)['props'], {
      'bookmark': 'bm#0',
      'numberStyle': 'decimal',
      'refMode': 'page',
      'target': 'block#1',
    });
    Map<String, Object?> run(String text) =>
        line.firstWhere((i) => i['text'] == text);
    expect(run('site')['attrs'], {'link': 'https://example.org'});
    expect(run('rel link')['attrs'], {'link': 'https://rel.example/'});
    expect(run('internal')['attrs'], {'link': '#_Ref1'});
    // Unknown fields keep their last result.
    expect(text(blocks[1]), contains('1/1/2024'));
    expect(blocks[2]['attrs'], {
      'levels': [1, 2]
    });
    expect(text(blocks[3]), 'after');
    expect(r.report.unsupportedFeatures, {'fields'});
  });
  test('tracked', () {
    final r = load(fixture(
      '<w:p><w:r><w:t xml:space="preserve">a </w:t></w:r><w:ins w:id="1" w:author="Ana" w:date="2024-01-02T03:04:05Z"><w:r><w:t>ins</w:t></w:r></w:ins>'
      '<w:del w:id="2" w:author="Bo" w:date="2024-01-02T03:04:05Z"><w:r><w:delText>del</w:delText></w:r></w:del>'
      '<w:r><w:rPr><w:b/><w:rPrChange w:id="3" w:author="Cy" w:date="2024-01-02T03:04:05Z"><w:rPr><w:i/></w:rPr></w:rPrChange></w:rPr><w:t>fmt</w:t></w:r></w:p>'
      '<w:p><w:pPr><w:rPr><w:ins w:id="4" w:author="Di" w:date="2024-01-02T03:04:05Z"/></w:rPr><w:pPrChange w:id="5" w:author="Di"><w:pPr/></w:pPrChange></w:pPr><w:r><w:t>new para</w:t></w:r></w:p>'
      '<w:p><w:r><w:t>end</w:t></w:r></w:p>',
    ));
    final blocks = children(tree(r));
    expect(items(blocks[0]).skip(1), [
      {
        'text': 'ins',
        'attrs': {'insertionSuggestionId': 'sug#0'}
      },
      {
        'text': 'del',
        'attrs': {'deletionSuggestionId': 'sug#1'}
      },
      {
        'text': 'fmt',
        'attrs': {'formatting:sug#2': true, 'italic': true}
      },
    ]);
    expect(blocks[1]['brk'], {'ins': 'sug#3'});
    final suggestions = canonical(r.state)['suggestions'] as Map;
    expect(suggestions['sug#0'],
        {'kind': 'insertion', 'author': 'Ana', 'createdAt': 1704164645});
    expect(suggestions['sug#1'], containsPair('kind', 'deletion'));
    expect(suggestions['sug#2'], {
      'kind': 'formatting',
      'author': 'Cy',
      'createdAt': 1704164645,
      'proposed': {'bold': true, 'italic': null},
    });
    expect(r.report.importedSuggestions, 4);
    expect(r.report.unsupportedFeatures, {'paragraph-format-change'});
  });
  test('images', () {
    final png = base64Decode(pngBase64);
    String inline(String rid, {String name = 'Picture 1'}) =>
        '<w:drawing><wp:inline><wp:extent cx="1270000" cy="635000"/><wp:docPr id="1" name="$name" descr="alt text"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:blipFill><a:blip r:embed="$rid"/></pic:blipFill><pic:spPr/></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing>';
    final r = load(fixture(
      '<w:p><w:r>${inline('rIdImg')}</w:r></w:p>'
      '<w:p><w:r><w:t>text </w:t></w:r><w:r>${inline('rIdImg')}</w:r></w:p>'
      '<w:p><w:r><w:drawing><wp:anchor behindDoc="0"><wp:positionH relativeFrom="column"><wp:align>right</wp:align></wp:positionH><wp:extent cx="635000" cy="635000"/><wp:wrapSquare wrapText="bothSides"/><wp:docPr id="2" name="Picture 2"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:blipFill><a:blip r:embed="rIdImg"/></pic:blipFill></pic:pic></a:graphicData></a:graphic></wp:anchor></w:drawing></w:r><w:r><w:t>wrapped</w:t></w:r></w:p>'
      '<w:p><w:r><w:pict><v:shape style="width:20pt;height:10pt"><v:imagedata r:id="rIdImg" o:title="vml"/></v:shape></w:pict></w:r></w:p>'
      '<w:p><w:r>${inline('rIdEmf')}</w:r></w:p>'
      '<w:p><w:r><w:drawing><wp:inline><wp:extent cx="1" cy="1"/><wp:docPr id="3" name="Chart"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart"/></a:graphic></wp:inline></w:drawing></w:r></w:p>',
      extraRels: {
        'rIdImg':
            '<Relationship Id="{id}" Type="${_rel}image" Target="media/a.png"/>',
        'rIdEmf':
            '<Relationship Id="{id}" Type="${_rel}image" Target="media/b.emf"/>',
      },
      media: {
        'media/a.png': png,
        'media/b.emf': Uint8List.fromList([1, 0, 0, 0])
      },
    ));
    final blocks = children(tree(r));
    expect(blocks.map((b) => b['type']), [
      'image',
      'paragraph',
      'image',
      'paragraph',
      'image',
      'paragraph',
      'paragraph',
    ]);
    expect(blocks[0]['attrs'], {
      'alt': 'alt text',
      'height': 50.0,
      'src': pngDataUrl,
      'width': 100.0,
    });
    expect(items(blocks[1]).last, {
      'embed': 'inline-image',
      'props': {
        'alt': 'alt text',
        'height': 50.0,
        'src': pngDataUrl,
        'width': 100.0,
      },
    });
    expect(blocks[2]['attrs'],
        {'height': 50.0, 'src': pngDataUrl, 'width': 50.0, 'wrap': 'right'});
    expect(text(blocks[3]), 'wrapped');
    expect(
        blocks[4]['attrs'], {'height': 10.0, 'src': pngDataUrl, 'width': 20.0});
    expect(r.report.unsupportedFeatures, {'image-format', 'charts'});
    expect(r.report.importedImages, 4);
  });

  test('comments', () {
    final r = load(fixture(
      '<w:p><w:commentRangeStart w:id="0"/><w:commentRangeStart w:id="1"/><w:r><w:t>hello</w:t></w:r><w:commentRangeEnd w:id="0"/><w:commentRangeEnd w:id="1"/><w:r><w:commentReference w:id="0"/></w:r><w:r><w:commentReference w:id="1"/></w:r>'
      '<w:r><w:t xml:space="preserve"> point</w:t></w:r><w:r><w:commentReference w:id="2"/></w:r></w:p>',
      parts: {
        'comments.xml': part(
            'comments',
            '<w:comment w:id="0" w:author="Ana" w:date="2024-05-06T07:08:09Z" w:initials="A"><w:p w14:paraId="00000001"><w:r><w:t>First</w:t></w:r></w:p><w:p w14:paraId="00000002"><w:r><w:t>line two</w:t></w:r></w:p></w:comment>'
                '<w:comment w:id="1" w:author="Bo" w:date="2024-05-06T08:00:00Z"><w:p w14:paraId="00000003"><w:r><w:t>Reply</w:t></w:r></w:p></w:comment>'
                '<w:comment w:id="2" w:author="Cy"><w:p w14:paraId="00000004"><w:r><w:t>Point</w:t></w:r></w:p></w:comment>'),
        'commentsExtended.xml':
            '<?xml version="1.0"?><w15:commentsEx $wNs><w15:commentEx w15:paraId="00000002" w15:done="1"/><w15:commentEx w15:paraId="00000003" w15:paraIdParent="00000002"/></w15:commentsEx>',
      },
      rels: {
        'comments.xml': 'comments',
        'commentsExtended.xml':
            'http://schemas.microsoft.com/office/2011/relationships/commentsExtended',
      },
    ));
    final line = items(children(tree(r)).single);
    expect(line.map((i) => i['embed'] ?? i['text']), [
      'comment-start',
      'hello',
      'comment-end',
      ' point',
      'comment-start',
      'comment-end',
    ]);
    final comments = canonical(r.state)['comments'] as Map;
    // Comment 1 is a reply (commentsExtended paraIdParent) of comment 0,
    // which is resolved (done="1").
    expect(comments, {
      'c#0': {
        'author': 'Ana',
        'body': 'First\nline two',
        'createdAt': 1714979289,
        'resolved': true,
        'replies': [
          {'author': 'Bo', 'body': 'Reply', 'createdAt': 1714982400},
        ],
      },
      'c#1': {
        'author': 'Cy',
        'body': 'Point',
        'createdAt': 0,
        'resolved': false,
        'replies': [],
      },
    });
    expect(r.report.hasWarnings, isFalse);
  });
  test('headers and notes', () {
    final r = load(fixture(
      '<w:p><w:r><w:t>body</w:t></w:r><w:r><w:rPr><w:rStyle w:val="FootnoteReference"/></w:rPr><w:footnoteReference w:id="1"/></w:r><w:r><w:endnoteReference w:id="1"/></w:r></w:p>'
      '<w:sectPr><w:headerReference w:type="default" r:id="rId1"/><w:headerReference w:type="first" r:id="rId2"/><w:footerReference w:type="even" r:id="rId3"/><w:titlePg/><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr>',
      parts: {
        'header1.xml':
            part('hdr', '<w:p><w:r><w:t>Default header</w:t></w:r></w:p>'),
        'header2.xml':
            part('hdr', '<w:p><w:r><w:t>First header</w:t></w:r></w:p>'),
        'footer1.xml':
            part('ftr', '<w:p><w:r><w:t>Even footer</w:t></w:r></w:p>'),
        'footnotes.xml': part('footnotes',
            '<w:footnote w:type="separator" w:id="-1"><w:p><w:r><w:separator/></w:r></w:p></w:footnote><w:footnote w:id="1"><w:p><w:r><w:rPr><w:rStyle w:val="FootnoteReference"/></w:rPr><w:footnoteRef/></w:r><w:r><w:t xml:space="preserve"> The note</w:t></w:r></w:p></w:footnote>'),
        'endnotes.xml': part('endnotes',
            '<w:endnote w:id="1"><w:p><w:r><w:t>End</w:t></w:r></w:p></w:endnote>'),
      },
      rels: {
        'header1.xml': 'header',
        'header2.xml': 'header',
        'footer1.xml': 'footer',
        'footnotes.xml': 'footnotes',
        'endnotes.xml': 'endnotes',
      },
    ));
    final root = tree(r);
    final attrs = root['attrs'] as Map;
    expect(
        text(children(attrs['headerBlockId'] as Map<String, Object?>).single),
        'Default header');
    expect(attrs.containsKey('footerBlockId'), isFalse);
    expect(
        text(children(attrs['firstHeaderBlockId'] as Map<String, Object?>)
            .single),
        'First header');
    expect(
        text(children(attrs['evenFooterBlockId'] as Map<String, Object?>)
            .single),
        'Even footer');
    expect(attrs['titlePage'], isTrue);
    expect(attrs['headerDistance'], 35.4);
    expect(attrs['footerDistance'], 35.4);
    expect(attrs['pageInlineSize'], 595.3);
    expect(attrs['pageMargins'], {
      'blockEnd': 72.0,
      'blockStart': 72.0,
      'inlineEnd': 72.0,
      'inlineStart': 72.0,
    });
    final line = items(children(root).single);
    expect(line.length, 3);
    final note = (line[1]['props'] as Map)['content'] as Map<String, Object?>;
    expect(note['type'], 'footnote-body');
    expect(text(children(note).single), 'The note');
    final endnote = line[2]['props'] as Map;
    expect(endnote['noteKind'], 'endnote');
    expect(text(children(endnote['content'] as Map<String, Object?>).single),
        'End');
    expect(r.report.unsupportedFeatures, isEmpty);
    expect(r.report.unsupportedParts, isEmpty);
    expect(r.report.importedFootnotes, 2);
    expect(r.report.importedHeadersFooters, 3);
  });
  test('breaks, tables and sections', () {
    final r = load(fixture(
      '<w:p><w:r><w:t>one</w:t><w:br w:type="page"/><w:t>two</w:t><w:br/><w:t>three</w:t><w:br w:type="column"/><w:t>four</w:t><w:tab/><w:t>x</w:t></w:r>'
      '<w:r><w:rPr><w:vertAlign w:val="superscript"/><w:smallCaps/></w:rPr><w:t>sup</w:t></w:r><m:oMath><m:r><m:t>x=1</m:t></m:r></m:oMath></w:p>'
      '<w:p><w:pPr><w:sectPr><w:pgSz w:w="12240" w:h="15840"/><w:type w:val="continuous"/></w:sectPr></w:pPr><w:r><w:t>end of s1</w:t></w:r></w:p>'
      '<w:tbl><w:tblGrid><w:gridCol w:w="1000"/><w:gridCol w:w="1000"/><w:gridCol w:w="2000"/></w:tblGrid>'
      '<w:tr><w:trPr><w:tblHeader/></w:trPr><w:tc><w:tcPr><w:gridSpan w:val="2"/></w:tcPr><w:p><w:r><w:t>AB</w:t></w:r></w:p></w:tc><w:tc><w:tcPr><w:vMerge w:val="restart"/></w:tcPr><w:p><w:r><w:t>C</w:t></w:r></w:p></w:tc></w:tr>'
      '<w:tr><w:tc><w:p><w:r><w:t>D</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>E</w:t></w:r></w:p></w:tc><w:tc><w:tcPr><w:vMerge/></w:tcPr><w:p/></w:tc></w:tr>'
      '</w:tbl>'
      '<w:sectPr><w:pgSz w:w="16838" w:h="11906" w:orient="landscape"/><w:cols w:num="2" w:space="720" w:sep="1"/></w:sectPr>',
    ));
    final sections = children(tree(r));
    expect(sections.map((s) => s['type']), ['section', 'section']);
    expect(sections[0]['attrs'], {
      'pageBlockSize': 792.0,
      'pageInlineSize': 612.0,
      'sectionBreakType': 'continuous',
    });
    final first = children(sections[0]);
    expect(first.map(text), ['one', 'twothree', 'fourxsupx=1', 'end of s1']);
    expect(first[1]['attrs'], {'breakBefore': 'page'});
    expect(first[2]['attrs'], {'breakBefore': 'column'});
    expect(
        items(first[1]).where((i) => i['embed'] != null).map((i) => i['embed']),
        ['hard-break']);
    expect(
        items(first[2]).where((i) => i['embed'] != null).map((i) => i['embed']),
        ['tab']);
    expect(sections[1]['attrs'], {
      'columnCount': 2,
      'columnGap': 36.0,
      'columnRule': {'color': '#000000', 'style': 'solid', 'width': 1.0},
      'pageBlockSize': 595.3,
      'pageInlineSize': 841.9,
    });
    final table = children(sections[1]).single;
    expect(table['attrs'], {
      'columnWidths': [0.25, 0.25, 0.5],
      'headerRowCount': 1,
    });
    final rows = children(table);
    expect(children(rows[0]).map((c) => c['attrs']), [
      {'colSpan': 2},
      {'rowSpan': 2},
    ]);
    expect(children(rows[1]).map((c) => text(children(c).single)), ['D', 'E']);
    // Superscript and small caps are modeled run attrs now.
    final sup = items(first[2]).firstWhere((i) => i['text'] == 'sup');
    expect(sup['attrs'], {'verticalAlign': 'super', 'smallCaps': true});
    expect(r.report.unsupportedFeatures, {'equations'});
  });

  test('styles resolve basedOn chains, docDefaults and character styles', () {
    final r = load(fixture(
      '<w:p><w:pPr><w:pStyle w:val="Derived"/></w:pPr><w:r><w:t>derived</w:t></w:r></w:p>'
      '<w:p><w:pPr><w:pStyle w:val="Titulo1"/></w:pPr><w:r><w:t>Heading</w:t></w:r></w:p>'
      '<w:p><w:r><w:rPr><w:rStyle w:val="Emph"/></w:rPr><w:t>emph</w:t></w:r>'
      '<w:r><w:rPr><w:rStyle w:val="Emph"/><w:i w:val="0"/></w:rPr><w:t>not</w:t></w:r></w:p>',
      parts: {'styles.xml': part('styles', _styles)},
      rels: {'styles.xml': 'styles'},
    ));
    final blocks = children(tree(r));
    // A plain paragraph style stays a named style of the document table
    // (with its basedOn chain); its formatting is not copied into the runs.
    expect(blocks[0], {
      'type': 'paragraph',
      'attrs': {'styleId': 'Derived'},
      'items': [
        {'text': 'derived'},
      ],
    });
    final styles = storedNamedStyles(r.state.doc);
    expect(styles['Derived']!.basedOn, 'Base');
    // w:sz="32" = 16pt → the model's px (16 × 4/3).
    expect(styles['Derived']!.runAttrs,
        {'bold': true, 'fontSize': fontSizePtToPx(16)});
    expect(styles['Base']!.paragraphAttrs, {'textAlign': 'center'});
    expect(styles['Base']!.runAttrs, {'color': '#ff0000'});
    final derived = resolvedNamedStyleAttrs(getNamedStyles(r.state), 'Derived');
    expect(derived.paragraph, {'textAlign': 'center'});
    expect(derived.run,
        {'color': '#ff0000', 'bold': true, 'fontSize': fontSizePtToPx(16)});
    // The table survives an export / re-import cycle.
    final again = decodeDocx(encodeDocx(r.state),
        allocator: createTestAllocator('styles-again'));
    expect(storedNamedStyles(again.doc), styles);
    // A localized style id is still recognised as a heading by its name;
    // values equal to the editor's heading look are not materialized.
    expect(blocks[1], {
      'type': 'heading',
      'attrs': {'level': 1},
      'items': [
        {'text': 'Heading'}
      ],
    });
    // A character style is referenced by the runs; a direct "off" toggle
    // still beats it.
    expect(items(blocks[2]), [
      {
        'text': 'emph',
        'attrs': {'charStyle': 'Emph'}
      },
      {
        'text': 'not',
        'attrs': {'charStyle': 'Emph', 'italic': false}
      },
    ]);
    expect(styles['Emph']!.type, NamedStyleType.character);
    expect(styles['Emph']!.runAttrs, {'italic': true, 'fontFamily': 'Georgia'});
  });

  test('text boxes and shapes from DrawingML with VML fallback', () {
    const wpsUri =
        'http://schemas.microsoft.com/office/word/2010/wordprocessingShape';
    final r = load(fixture(
      '<w:p><w:r><mc:AlternateContent><mc:Choice Requires="wps"><w:drawing>'
      '<wp:anchor><wp:positionH relativeFrom="column"><wp:align>center</wp:align></wp:positionH>'
      '<wp:extent cx="2286000" cy="914400"/><wp:wrapTopAndBottom/><wp:docPr id="1" name="Text Box 1"/>'
      '<a:graphic><a:graphicData uri="$wpsUri"><wps:wsp><wps:spPr><a:prstGeom prst="rect"/>'
      '<a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill><a:ln w="12700"><a:solidFill><a:srgbClr val="1F4E79"/></a:solidFill></a:ln></wps:spPr>'
      '<wps:txbx><w:txbxContent><w:p><w:r><w:t>Boxed</w:t></w:r></w:p></w:txbxContent></wps:txbx><wps:bodyPr/></wps:wsp>'
      '</a:graphicData></a:graphic></wp:anchor></w:drawing></mc:Choice>'
      '<mc:Fallback><w:pict><v:rect><v:textbox><w:txbxContent><w:p><w:r><w:t>VML</w:t></w:r></w:p></w:txbxContent></v:textbox></v:rect></w:pict></mc:Fallback>'
      '</mc:AlternateContent></w:r></w:p>'
      '<w:p><w:r><w:drawing><wp:inline><wp:extent cx="1270000" cy="1270000"/><wp:docPr id="2" name="Oval"/>'
      '<a:graphic><a:graphicData uri="$wpsUri"><wps:wsp><wps:spPr><a:prstGeom prst="ellipse"/>'
      '<a:solidFill><a:srgbClr val="E7DEF7"/></a:solidFill></wps:spPr><wps:bodyPr/></wps:wsp>'
      '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>',
    ));
    final blocks = children(tree(r));
    expect(blocks.map((b) => b['type']), ['text-box', 'shape']);
    expect(text(blocks[0]), 'Boxed');
    expect(blocks[0]['attrs'], containsPair('width', 180.0));
    expect(blocks[0]['attrs'], containsPair('alignment', 'center'));
    expect(blocks[0]['attrs'], containsPair('outline', '#1f4e79'));
    expect(blocks[1]['attrs'], containsPair('shapeKind', 'ellipse'));
    expect(blocks[1]['attrs'], containsPair('fill', '#e7def7'));
  });

  test('ISO/IEC 29500 Strict namespaces are accepted', () {
    const strictW = 'http://purl.oclc.org/ooxml/wordprocessingml/main';
    final bytes = writeZip([
      ZipEntry(
          '[Content_Types].xml',
          utf8.encode('<Types xmlns="http://schemas.openxmlformats.org/'
              'package/2006/content-types"><Default Extension="xml" '
              'ContentType="application/xml"/></Types>')),
      ZipEntry(
          '_rels/.rels',
          utf8.encode('<Relationships xmlns="http://schemas.openxmlformats.org/'
              'package/2006/relationships"><Relationship Id="rId1" '
              'Type="http://purl.oclc.org/ooxml/officeDocument/relationships/'
              'officeDocument" Target="word/document.xml"/></Relationships>')),
      ZipEntry(
          'word/document.xml',
          utf8.encode('<w:document xmlns:w="$strictW"><w:body><w:p><w:r>'
              '<w:rPr><w:b/></w:rPr><w:t>strict</w:t></w:r></w:p>'
              '</w:body></w:document>')),
    ]);
    final r = load(bytes);
    expect(items(children(tree(r)).single), [
      {
        'text': 'strict',
        'attrs': {'bold': true}
      },
    ]);
  });

  test('rejects packages without a main document', () {
    final bytes = writeZip([ZipEntry('readme.txt', utf8.encode('hi'))]);
    expect(() => load(bytes), throwsA(isA<UnsupportedDocxError>()));
  });

  group('ZIP container', () {
    test('deflate output inflates back and stored entries survive', () {
      final random = Random(7);
      final text = utf8.encode(List.generate(
          4000,
          (i) => [
                'lorem',
                'ipsum',
                'dolor',
                '${random.nextInt(99)}'
              ][random.nextInt(4)]).join(' '));
      final noise =
          Uint8List.fromList(List.generate(5000, (_) => random.nextInt(256)));
      final zip = writeZip([
        ZipEntry('a.txt', Uint8List.fromList(text)),
        ZipEntry('b.bin', noise),
        ZipEntry('c.bin', noise, compress: false),
        ZipEntry('empty', Uint8List(0)),
      ]);
      final parts = readZip(zip);
      expect(parts['a.txt'], text);
      expect(parts['b.bin'], noise);
      expect(parts['c.bin'], noise);
      expect(parts['empty'], isEmpty);
      expect(zip.length, lessThan(text.length + 2 * noise.length));
    });

    test('inflates dynamic-Huffman streams produced by zlib', () {
      final data = utf8.encode(List.generate(
          3000, (i) => 'paragraph $i <w:t>${'x' * (i % 17)}</w:t>').join());
      final compressed = ZLibEncoder(raw: true, level: 9).convert(data);
      expect(inflateRaw(Uint8List.fromList(compressed)), data);
      expect(inflateRaw(deflateRaw(Uint8List.fromList(data))), data);
    });
  });
}
