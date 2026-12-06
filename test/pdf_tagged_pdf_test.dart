// Port of `packages/pdf/src/tagged-pdf.test.ts` (#526 T5 — end-to-end tagged
// PDF: `/StructTreeRoot` + marked content).
//
// Drives a REAL editor document (heading + paragraphs + ordered list + 2×2
// table with a pinned header row + a labeled image + a decorative image + an
// HR + a page header), runs it through the REAL paginated layout, maps the
// core accessibility projection to the pdf structure model, emits via
// `emitPdf`, then `parsePdf`s the bytes and asserts the structure graph +
// BOTH correlation directions (page `/StructParents` → ParentTree →
// StructElem `/MCR` → page).
import 'package:taleweaver/src/core/accessibility/accessibility.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/pdf/index.dart';
import 'package:taleweaver/src/pdf/mock_image_provider.dart';
import 'package:test/test.dart';

import 'support/pdf_c2_fixtures.dart';

const _orderedDef = ListDef(levels: [
  ListLevelConfig(style: 'decimal', start: 1, restart: 'never'),
]);

// TS reads its flow-model document with an IMPLICIT empty paragraph after
// every block object (image / rule / table — invariant I). The Dart block
// model has no implicit paragraphs, so the fixture spells them out
// explicitly (`_para('')`) to reproduce the same effective document.
LeafBlockNode _para(String text) => LeafBlockNode(
      type: 'paragraph',
      inlineContent: InlineContent([TextItem(text: text)]),
    );

ContainerBlockNode _cell(String text) =>
    ContainerBlockNode(type: 'table-cell', children: [_para(text)]);

/// Build the e2e [EmitPdfInput] from a REAL editor document. Returns the
/// tagged input (with `structureTree`/`lang`) and the untagged control.
({
  EmitPdfInput taggedInput,
  EmitPdfInput untaggedInput,
  PdfStructureNode structureTree,
}) _buildTaggedInput() {
  final tree = ContainerBlockNode(type: 'document', children: [
    const LeafBlockNode(
      type: 'heading',
      attrs: {'level': 1},
      inlineContent: InlineContent([TextItem(text: 'Title')]),
    ),
    _para('Para one.'),
    _para('Para two.'),
    const LeafBlockNode(
      type: 'list-item',
      attrs: {'listId': 'L1', 'listLevel': 0},
      inlineContent: InlineContent([TextItem(text: 'Item')]),
    ),
    const LeafBlockNode(
      type: 'image',
      attrs: {'src': '/cat.png', 'width': 40, 'height': 30, 'alt': 'A cat'},
      inlineContent: InlineContent([]),
    ),
    _para(''),
    const LeafBlockNode(
      type: 'image',
      attrs: {'src': '/deco.png', 'width': 40, 'height': 30, 'alt': ''},
      inlineContent: InlineContent([]),
    ),
    _para(''),
    const LeafBlockNode(
      type: 'horizontal-line',
      inlineContent: InlineContent([]),
    ),
    _para(''),
    ContainerBlockNode(
      type: 'table',
      attrs: const {'headerRowCount': 1},
      children: [
        ContainerBlockNode(
            type: 'table-row', children: [_cell('H0'), _cell('H1')]),
        ContainerBlockNode(
            type: 'table-row', children: [_cell('C0'), _cell('C1')]),
      ],
    ),
    _para(''),
  ]);

  final document = buildDocumentFromTree(
    tree,
    const {'L1': _orderedDef},
    createTestAllocator('blk'),
  );

  final registry = createDefaultComponentRegistry();
  const containerWidth = 360.0;
  final config = EditorConfig(
    componentRegistry: registry,
    containerWidth: containerWidth,
  );

  // Insert a page header and type into it (a `banner` template body →
  // /Artifact, dropped from the structure tree), through the REAL editor so
  // the header materializes into each page's `headerSlot`.
  final editor = createEditor(config, document: document);
  editor.dispatch(const InsertHeaderAction());
  editor.dispatch(const InsertTextAction('Header'));

  final driver = createLayoutDriver(LayoutConfig(
    pageConfig: const PrintLayoutConfig(
      pageSize: PrintPageSize(containerWidth, 800),
      margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
      pageGap: 24,
    ),
    shaper: createMockShaper(8, 16),
    registry: registry,
  ));
  final pages = driver.layout(editor.document);

  final mapped = mapAccessibilityTree(buildAccessibilityTree(editor.document));
  if (mapped == null) {
    throw StateError('tagged-pdf test: structureTree mapped to null');
  }

  final imageProvider = createMockImageProvider(images: const {
    '/cat.png': MockImageSpec(w: 4, h: 4),
    '/deco.png': MockImageSpec(w: 4, h: 4),
  });

  EmitPdfInput input({PdfStructureNode? structureTree, String? lang}) =>
      EmitPdfInput(
        pageCount: pages.length,
        getPage: (i) => pages[i],
        imageProvider: imageProvider,
        structureTree: structureTree,
        lang: lang,
      );

  return (
    taggedInput: input(structureTree: mapped, lang: 'en'),
    untaggedInput: input(),
    structureTree: mapped,
  );
}

// ── Parse-back helpers ──────────────────────────────────────────────────────

/// Follow `/<Key> N 0 R` in [body] to the referenced object's body.
({int id, String body}) _followRef(ParsedPdf pdf, String body, String key) {
  final m = RegExp('/$key\\s+(\\d+)\\s+0\\s+R').firstMatch(body);
  if (m == null) throw StateError('dict missing /$key ref');
  final id = int.parse(m.group(1)!);
  return (id: id, body: pdf.object(id) ?? '');
}

/// The element role (`/S /<Role>`) of a StructElem body.
String _structRole(String body) {
  final m = RegExp(r'/S\s+/(\w+)').firstMatch(body);
  if (m == null) {
    throw StateError(
        'StructElem missing /S role: ${body.substring(0, body.length.clamp(0, 80))}');
  }
  return m.group(1)!;
}

/// Child StructElem ids referenced by `/K [ … ]` (indirect refs only).
List<int> _kidElemIds(String body) {
  final m = RegExp(r'/K\s+(\[[^\]]*\]|\d+\s+0\s+R)').firstMatch(body);
  if (m == null) return [];
  return RegExp(r'(\d+)\s+0\s+R')
      .allMatches(m.group(1)!)
      .map((mm) => int.parse(mm.group(1)!))
      .toList();
}

/// Resolve the `/K` of a StructElem into child StructElems, skipping MCRs.
List<({int id, String body, String role})> _childElems(
    ParsedPdf pdf, String body) {
  final out = <({int id, String body, String role})>[];
  for (final id in _kidElemIds(body)) {
    final childBody = pdf.object(id);
    if (childBody == null) continue;
    if (!RegExp(r'/Type\s*/StructElem').hasMatch(childBody)) continue;
    out.add((id: id, body: childBody, role: _structRole(childBody)));
  }
  return out;
}

/// Page object at page index [i] (via /Pages /Kids order).
({int id, String body}) _pageObjBodyAt(ParsedPdf pdf, int i) {
  final id = pageObjIdAt(pdf, i);
  return (id: id, body: pdf.object(id) ?? '');
}

/// Parse the ParentTree `/Nums [ k <arr 0 R> … ]` → key → elemId[].
Map<int, List<int>> _parentTreeNums(ParsedPdf pdf, String parentTreeBody) {
  final numsM = RegExp(r'/Nums\s+\[([\s\S]*)\]').firstMatch(parentTreeBody);
  if (numsM == null) throw StateError('ParentTree missing /Nums');
  final out = <int, List<int>>{};
  for (final mm
      in RegExp(r'(\d+)\s+(\d+)\s+0\s+R').allMatches(numsM.group(1)!)) {
    final key = int.parse(mm.group(1)!);
    final arrBody = pdf.object(int.parse(mm.group(2)!)) ?? '';
    out[key] = RegExp(r'(\d+)\s+0\s+R')
        .allMatches(arrBody)
        .map((x) => int.parse(x.group(1)!))
        .toList();
  }
  return out;
}

int _structParentsKey(String pageBody) {
  final m = RegExp(r'/StructParents\s+(\d+)').firstMatch(pageBody);
  if (m == null) throw StateError('page missing /StructParents');
  return int.parse(m.group(1)!);
}

void main() {
  group('emitPdf — tagged PDF (#526 T5)', () {
    test('wires the catalog: /MarkInfo, /StructTreeRoot, /Lang', () {
      final pdf = parsePdf(emitPdf(_buildTaggedInput().taggedInput));
      final cat = catalogBody(pdf);
      expect(cat, contains('/MarkInfo << /Marked true >>'));
      expect(cat, matches(RegExp(r'/StructTreeRoot\s+\d+\s+0\s+R')));
      expect(cat, contains('/Lang (en)'));
    });

    test(
        'emits a /StructTreeRoot with /K → Document, /ParentTree, /ParentTreeNextKey',
        () {
      final pdf = parsePdf(emitPdf(_buildTaggedInput().taggedInput));
      final root = _followRef(pdf, catalogBody(pdf), 'StructTreeRoot');
      expect(root.body, contains('/Type /StructTreeRoot'));
      expect(root.body, matches(RegExp(r'/ParentTree\s+\d+\s+0\s+R')));
      final pageCount = pdf.pageBodies().length;
      expect(root.body, contains('/ParentTreeNextKey $pageCount'));
      final doc = _followRef(pdf, root.body, 'K');
      expect(_structRole(doc.body), 'Document');
      expect(doc.body, contains('/P ${root.id} 0 R'));
    });

    test(
        'mirrors the document shape: Document → H1, P, P, L→LI→{Lbl,LBody}, Table→TR→TH/TD, Figure(/Alt); no banner/HR/decorative',
        () {
      final pdf = parsePdf(emitPdf(_buildTaggedInput().taggedInput));
      final root = _followRef(pdf, catalogBody(pdf), 'StructTreeRoot');
      final doc = _followRef(pdf, root.body, 'K');
      final top = _childElems(pdf, doc.body);
      final roles = top.map((c) => c.role).toList();

      // Each block object (both images, the rule, the table) is followed by
      // its mandatory empty paragraph (invariant I) — tagged P.
      expect(roles,
          equals(['H1', 'P', 'P', 'L', 'Figure', 'P', 'P', 'P', 'Table', 'P']));

      final allElems = [
        for (var i = 1; i <= pdf.objectCount; i++) pdf.object(i) ?? '',
      ]
          .where((b) => RegExp(r'/Type\s*/StructElem').hasMatch(b))
          .map(_structRole)
          .toList();
      expect(allElems, isNot(contains('banner')));
      expect(allElems, isNot(contains('Sect')));
      expect(allElems.where((r) => r == 'Figure'), hasLength(1));

      final figure = top.firstWhere((c) => c.role == 'Figure');
      expect(figure.body, matches(RegExp(r'/Alt\s*\(A cat\)')));

      final list = top.firstWhere((c) => c.role == 'L');
      final listItems = _childElems(pdf, list.body);
      expect(listItems.map((c) => c.role).toList(), equals(['LI']));
      final liKids = _childElems(pdf, nth(listItems, 0, 'LI').body);
      expect(liKids.map((c) => c.role).toList(), equals(['Lbl', 'LBody']));

      final table = top.firstWhere((c) => c.role == 'Table');
      final rows = _childElems(pdf, table.body);
      expect(rows.map((c) => c.role).toList(), equals(['TR', 'TR']));
      expect(
          _childElems(pdf, nth(rows, 0, 'row0').body)
              .map((c) => c.role)
              .toList(),
          equals(['TH', 'TH']));
      expect(
          _childElems(pdf, nth(rows, 1, 'row1').body)
              .map((c) => c.role)
              .toList(),
          equals(['TD', 'TD']));
    });

    test(
        'correlates BOTH directions: page /StructParents → ParentTree[mcid] → StructElem whose /MCR points back at (page, mcid)',
        () {
      final pdf = parsePdf(emitPdf(_buildTaggedInput().taggedInput));
      final root = _followRef(pdf, catalogBody(pdf), 'StructTreeRoot');
      final parentTree = _followRef(pdf, root.body, 'ParentTree');
      final nums = _parentTreeNums(pdf, parentTree.body);

      final page0 = _pageObjBodyAt(pdf, 0);
      final key = _structParentsKey(page0.body);
      final elemByMcid = nums[key];
      if (elemByMcid == null) {
        fail('ParentTree has no entry for key $key');
      }
      expect(elemByMcid.length, greaterThan(0));

      final elem0Body = pdf.object(nth(elemByMcid, 0, 'elem for mcid 0')) ?? '';
      final mcrRe = RegExp(
          '/Type\\s*/MCR[\\s\\S]*?/Pg\\s+${page0.id}\\s+0\\s+R[\\s\\S]*?/MCID\\s+0');
      final altRe = RegExp('/MCID\\s+0[\\s\\S]*?/Pg\\s+${page0.id}\\s+0\\s+R');
      expect(mcrRe.hasMatch(elem0Body) || altRe.hasMatch(elem0Body), isTrue);
    });

    test(
        'wraps the numbered-list MARKER in /Span <</MCID n>> whose mcid maps (via ParentTree) to the Lbl StructElem',
        () {
      final pdf = parsePdf(emitPdf(_buildTaggedInput().taggedInput));
      final root = _followRef(pdf, catalogBody(pdf), 'StructTreeRoot');
      final parentTree = _followRef(pdf, root.body, 'ParentTree');
      final nums = _parentTreeNums(pdf, parentTree.body);

      final doc = _followRef(pdf, root.body, 'K');
      final list = _childElems(pdf, doc.body).firstWhere((c) => c.role == 'L');
      final li = nth(_childElems(pdf, list.body), 0, 'LI');
      final lbl = _childElems(pdf, li.body).firstWhere((c) => c.role == 'Lbl');

      final mcrM = RegExp(r'/MCID\s+(\d+)').firstMatch(lbl.body);
      expect(mcrM, isNotNull);
      final markerMcid = int.parse(mcrM!.group(1)!);
      final page0 = _pageObjBodyAt(pdf, 0);
      final elems = nums[_structParentsKey(page0.body)] ?? const <int>[];
      expect(nth(elems, markerMcid, 'lbl by mcid'), lbl.id);

      final content = pageContent(pdf, page0.body);
      final bdc = content.indexOf('/Span <</MCID $markerMcid>> BDC');
      expect(bdc, greaterThanOrEqualTo(0));
      final emc = content.indexOf('EMC', bdc);
      expect(emc, greaterThan(bdc));
      expect(content.substring(bdc, emc), contains('Tj'));
    });

    test(
        'emits the header text inside /Artifact … EMC (excluded from the structure tree)',
        () {
      final pdf = parsePdf(emitPdf(_buildTaggedInput().taggedInput));
      final page0 = _pageObjBodyAt(pdf, 0);
      final content = pageContent(pdf, page0.body);
      expect(content, contains('/Artifact BDC'));
      var foundGlyphArtifact = false;
      var from = content.indexOf('/Artifact BDC');
      while (from >= 0) {
        final emc = content.indexOf('EMC', from);
        if (emc < 0) break;
        final slice = content.substring(from, emc);
        if (slice.contains('Tj') && slice.contains('<48>')) {
          foundGlyphArtifact = true;
        }
        if (slice.contains('Tj')) expect(slice, isNot(contains('/MCID')));
        from = content.indexOf('/Artifact BDC', emc);
      }
      expect(foundGlyphArtifact, isTrue);
    });

    test(
        'control: emitting the SAME input WITHOUT structureTree is untagged (no /StructTreeRoot, /MarkInfo, BDC)',
        () {
      final pdf = parsePdf(emitPdf(_buildTaggedInput().untaggedInput));
      final cat = catalogBody(pdf);
      expect(cat, isNot(contains('/StructTreeRoot')));
      expect(cat, isNot(contains('/MarkInfo')));
      expect(cat, isNot(contains('/Lang')));
      for (final body in pdf.pageBodies()) {
        expect(body, isNot(contains('/StructParents')));
        expect(pageContent(pdf, body), isNot(contains('BDC')));
      }
    });
  });
}
