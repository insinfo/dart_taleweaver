// Port of packages/pdf/src/page-emitter.test.ts.
//
// Dart adaptations: TS `clusterWidths` become shaped `TextRunBox.clusters`;
// TS `TextRunBox.link` is supplied through `PageEmitDeps.linkOf`; a TS
// `metadata.image` block is an `ImageBox`; a TS `"tab"` inline-block is a
// `TextRunBox` with a `tabLeader`; a TS cross-ref `InlineBlockBox.targetId`
// is a `TextRunBox` whose metadata is a `cross-reference` atom.
import 'dart:typed_data';

import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/tab_stops.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:taleweaver/src/pdf/index.dart';
import 'package:taleweaver/src/pdf/mock_image_provider.dart';
import 'package:test/test.dart';

import 'support/pdf_page_fixtures.dart';

String _decode(Uint8List b) => decodeLatin1Bytes(b);

/// A provider whose handles come from [resolve] and whose `encodeRun` yields
/// no clusters for [ghost] (TS inline `PdfFontProvider` literals).
class _SplitProvider implements PdfFontProvider {
  final PdfFontHandle Function(ComputedStyle used) resolve;
  final PdfFontHandle? ghost;
  _SplitProvider(this.resolve, {this.ghost});

  @override
  PdfFontHandle resolveFont(ComputedStyle used) => resolve(used);

  @override
  EncodedRun encodeRun(PdfFontHandle handle, String text) {
    if (ghost == null || identical(handle, ghost)) {
      return EncodedRun(clusters: const [], dropped: text.length);
    }
    return EncodedRun(
      clusters: [
        for (final ch in text.runes)
          EncodedCluster(
            bytes: Uint8List.fromList([ch & 0xff]),
            unicode: String.fromCharCode(ch),
            shown: true,
          ),
      ],
      dropped: 0,
    );
  }

  @override
  Map<PdfFontHandle, int> writeFontObjects(
          List<PdfFontHandle> usedHandles, PdfWriter writer) =>
      {};
}

void main() {
  group('emitPageContent', () {
    test('emits a single LTR run at its absolute baseline, per-cluster', () {
      final run = peRun(
        text: 'AB',
        x: 10,
        y: 20,
        width: 16,
        height: 16,
        fontSize: 12,
        clusterWidths: [8, 8],
      );
      final r = emitPageContent(pePage([run]), peDeps());
      final s = _decode(r.contentBytes);
      expect(s, contains('0 0 0 rg'));
      expect(s, contains('/F0 12 Tf\n7.5 49.5 Td\n<41> Tj'));
      expect(s, contains('/F0 12 Tf\n13.5 49.5 Td\n<42> Tj'));
      expect(r.usedHandles.map((h) => h.fontKey).toList(), ['Helvetica']);
    });

    test(
        'recurses through block/line containers, accumulating parent-relative '
        'coords', () {
      // run x:5 in a line x:0 in a block x:30,y:10 → absX=35, baseline
      // y = 10 + (16-12)/2 + 12 = 24 → pointYUp(35,24,100) = [26.25, 57].
      final run = peRun(
          text: 'X',
          x: 5,
          y: 0,
          width: 8,
          height: 16,
          fontSize: 12,
          clusterWidths: [8]);
      final line = peLine(x: 0, y: 0, width: 100, children: [run]);
      final block =
          peBlock(x: 30, y: 10, width: 100, height: 16, children: [line]);
      final r = emitPageContent(pePage([block]), peDeps());
      expect(_decode(r.contentBytes), contains('26.25 57 Td\n<58> Tj'));
    });

    test(
        "recurses into a multi-column section's `columns`, accumulating "
        'column offset', () {
      // absX = 0 + 0 + 20 + 0 = 20, baseline y = 0+2+12 = 14 → [15, 64.5].
      final run = peRun(
          text: 'Z',
          x: 0,
          y: 0,
          width: 8,
          height: 16,
          fontSize: 12,
          clusterWidths: [8]);
      final col = peBlock(x: 20, y: 0, width: 8, height: 16, children: [run]);
      final mc = MultiColumnBox(
        key: 'mc',
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 8,
        blockSize: 16,
        x: 0,
        y: 0,
        width: 8,
        height: 16,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        computedStyle: peStyle(),
        usedStyle: noBorderUsedStyle,
        columns: [col],
      );
      final r = emitPageContent(pePage([mc]), peDeps());
      expect(_decode(r.contentBytes), contains('15 64.5 Td\n<5a> Tj'));
    });

    test('falls back to an even split when clusterWidths is absent', () {
      final run =
          peRun(text: 'AB', x: 0, y: 0, width: 16, height: 16, fontSize: 12);
      final s = _decode(emitPageContent(pePage([run]), peDeps()).contentBytes);
      expect(s, contains('0 64.5 Td\n<41> Tj'));
      expect(s, contains('6 64.5 Td\n<42> Tj'));
    });

    test('skips an embedded soft hyphen but still emits a synthetic hyphen run',
        () {
      final deps = peDeps();
      final soft = peRun(
        text: 'A­B',
        x: 10,
        y: 20,
        width: 16,
        height: 16,
        fontSize: 12,
        clusterWidths: [8, 0, 8],
      );
      final s = _decode(emitPageContent(pePage([soft]), deps).contentBytes);
      expect(s, isNot(contains('<ad> Tj')));
      expect(s, contains('7.5 49.5 Td\n<41> Tj'));
      expect(s, contains('13.5 49.5 Td\n<42> Tj'));
      final hyphen = peRun(
          text: '-',
          x: 0,
          y: 0,
          width: 4,
          height: 16,
          fontSize: 12,
          clusterWidths: [4]);
      expect(_decode(emitPageContent(pePage([hyphen]), deps).contentBytes),
          contains('<2d> Tj'));
      // A run of ONLY soft hyphens shows nothing: no font registered, no text
      // object, and no tagged Span with an MCID.
      final onlySoft = peRun(
          text: '­',
          x: 0,
          y: 0,
          width: 0,
          height: 16,
          fontSize: 12,
          clusterWidths: [0]);
      final block = peBlock(
          key: 'b1', x: 0, y: 0, width: 0, height: 16, children: [onlySoft]);
      final r =
          emitPageContent(pePage([block]), peDeps(structureBlockIds: {'b1'}));
      final out = _decode(r.contentBytes);
      expect(out, isNot(contains('Tf')));
      expect(out, isNot(contains('BDC')));
      expect(out, isNot(contains('Tj')));
      expect(r.usedHandles, isEmpty);
      expect(r.structRefs, isEmpty);
    });

    test(
        'runs background then foreground: text emits exactly once across the '
        'two passes', () {
      final run = peRun(
          text: 'A',
          x: 0,
          y: 0,
          width: 8,
          height: 16,
          fontSize: 12,
          clusterWidths: [8]);
      final s = _decode(emitPageContent(pePage([run]), peDeps()).contentBytes);
      expect(countMatches(s, '<41> Tj'), 1);
    });

    test('fills a block background in the background phase', () {
      final block = peBlock(
          x: 10,
          y: 20,
          width: 100,
          height: 50,
          style: peStyle(backgroundColor: '#ff0000'));
      final s =
          _decode(emitPageContent(pePage([block]), peDeps()).contentBytes);
      // rectYUp(10,20,100,50,100) = [7.5, 22.5, 75, 37.5]; #f00 → 1 0 0.
      expect(s, contains('1 0 0 rg\n7.5 22.5 75 37.5 re\nf\n'));
    });

    test('emits NO fill for a transparent background', () {
      final block = peBlock(x: 10, y: 20, width: 100, height: 50);
      final s =
          _decode(emitPageContent(pePage([block]), peDeps()).contentBytes);
      expect(s, isNot(contains(' re\n')));
      expect(s, isNot(contains(' rg\n')));
    });

    test('does NOT register a handle that resolves but emits zero clusters',
        () {
      const ghost = PdfFontHandle(
          kind: PdfFontKind.standard14, baseFont: 'Ghost', fontKey: 'Ghost');
      final provider = _SplitProvider((_) => ghost);
      final run = peRun(
          text: '中',
          x: 0,
          y: 0,
          width: 8,
          height: 16,
          fontSize: 12,
          clusterWidths: [8]);
      final r = emitPageContent(pePage([run]), peDeps(provider: provider));
      expect(r.usedHandles, isEmpty);
      expect(_decode(r.contentBytes), isNot(contains('Tj')));
    });

    test(
        'excludes ONLY the zero-cluster handle, keeping a sibling that emits '
        'glyphs', () {
      const ghost = PdfFontHandle(
          kind: PdfFontKind.standard14, baseFont: 'Ghost', fontKey: 'Ghost');
      const real = PdfFontHandle(
          kind: PdfFontKind.standard14,
          baseFont: 'Helvetica',
          fontKey: 'Helvetica');
      final provider = _SplitProvider(
          (used) => used.color == '#ff0000' ? ghost : real,
          ghost: ghost);
      final ghostRun = peRun(
          text: 'X',
          x: 0,
          y: 0,
          width: 8,
          height: 16,
          fontSize: 12,
          color: '#ff0000',
          clusterWidths: [8]);
      final realRun = peRun(
          text: 'Y',
          x: 0,
          y: 20,
          width: 8,
          height: 16,
          fontSize: 12,
          clusterWidths: [8]);
      final r = emitPageContent(
          pePage([ghostRun, realRun]), peDeps(provider: provider));
      expect(r.usedHandles, [same(real)]);
    });

    test('emits per-side border rects', () {
      final block = peBlock(
        x: 0,
        y: 0,
        width: 100,
        height: 50,
        used: peUsed(
          blockStartWidth: 2,
          blockStartStyle: BorderStyle.solid,
          inlineStartWidth: 4,
          inlineStartStyle: BorderStyle.solid,
        ),
      );
      final s =
          _decode(emitPageContent(pePage([block]), peDeps()).contentBytes);
      // top: rectYUp(0,0,100,2,100) → [0, 73.5, 75, 1.5]
      expect(s, contains('0 0 0 rg\n0 73.5 75 1.5 re\nf\n'));
      // left: rectYUp(0,0,4,50,100) → [0, 37.5, 3, 37.5]
      expect(s, contains('0 0 0 rg\n0 37.5 3 37.5 re\nf\n'));
    });

    test('emits underline + line-through rects for a decorated text-run', () {
      final run = peRun(
        text: 'A',
        x: 0,
        y: 0,
        width: 8,
        height: 16,
        fontSize: 12,
        clusterWidths: [8],
        underline: true,
        lineThrough: true,
      );
      final s = _decode(emitPageContent(pePage([run]), peDeps()).contentBytes);
      // underline engine y = 0+2+12+1 = 15 → [0, 63, 6, 0.75]
      expect(s, contains('0 0 0 rg\n0 63 6 0.75 re\nf\n'));
      // line-through engine y = 0+2+6 = 8 → [0, 68.25, 6, 0.75]
      expect(s, contains('0 0 0 rg\n0 68.25 6 0.75 re\nf\n'));
    });

    test('emits a horizontal rule rect', () {
      final block = peBlock(
        x: 0,
        y: 0,
        width: 200,
        height: 20,
        metadata: const LayoutBoxMetadata(horizontalLine: true),
      );
      final s =
          _decode(emitPageContent(pePage([block]), peDeps()).contentBytes);
      // engine rect (8, 0+20/2-0.5=9.5, 200-16=184, 1) → rectYUp(8,9.5,184,1,100)
      //   = [6, 67.125, 138, 0.75]; #dadce0 → 0.8549 0.8627 0.8784.
      expect(s, contains('0.8549 0.8627 0.8784 rg\n6 67.125 138 0.75 re\nf\n'));
    });

    // The tab is a `TextRunBox` with `tabLeader` in Dart (TS: a `"tab"`
    // inline-block with `inlineMeta.leader`).
    TextRunBox tab(LeaderStyle leader) => peRun(
          text: '\t',
          x: 0,
          y: 0,
          width: 40,
          height: 16,
          fontSize: 12,
          tabLeader: leader,
        );

    test('emits a line tab-leader as a baseline rect', () {
      final s = _decode(
          emitPageContent(pePage([tab(LeaderStyle.line)]), peDeps())
              .contentBytes);
      // baseline 14; t = 0.72 → rectYUp(0,13.28,40,0.72,100) = [0,64.5,30,0.54]
      expect(s, contains('0 0 0 rg\n0 64.5 30 0.54 re\nf\n'));
    });

    test('emits a dash tab-leader with the exact dash count', () {
      final s = _decode(
          emitPageContent(pePage([tab(LeaderStyle.dash)]), peDeps())
              .contentBytes);
      // dashLen=3 (2.25pt), gap=4.5, stride=7.5 → dx=4.5,12,19.5,27,34.5.
      expect(countMatches(s, RegExp(r' 2\.25 0\.54 re\n')), 5);
    });

    test('emits a dot tab-leader with the exact dot count', () {
      final s = _decode(
          emitPageContent(pePage([tab(LeaderStyle.dot)]), peDeps())
              .contentBytes);
      // r=0.6, gap=4.2 → 8 dots; each = one moveto + four Béziers.
      expect(countMatches(s, ' m\n'), 8);
      expect(countMatches(s, ' c\n'), 32);
    });

    test('places a resolved image via q cm Do Q and records it in usedImages',
        () {
      final box = peImage('/a.png', 40, 40, 10, 10);
      final (xPt, yBottomPt, wPt, hPt) = rectYUp(10, 10, 40, 40, 100);
      final r = emitPageContent(
        pePage([box]),
        peDeps(
          imageProvider: createMockImageProvider(
              images: {'/a.png': const MockImageSpec(w: 4, h: 4)}),
        ),
      );
      expect(r.usedImages, hasLength(1));
      expect(r.usedImages[0].imageKey, '/a.png');
      final cm = [wPt, 0, 0, hPt, xPt, yBottomPt].map(pdfNum).join(' ');
      expect(cm, '30 0 0 30 7.5 37.5');
      expect(_decode(r.contentBytes), contains('q\n$cm cm\n/Im0 Do\nQ\n'));
    });

    test('collects a link rect for a text-run carrying a safe link', () {
      const x = 10.0, y = 20.0, w = 16.0, h = 16.0;
      final run = peRun(
          text: 'AB',
          x: x,
          y: y,
          width: w,
          height: h,
          fontSize: 12,
          clusterWidths: [8, 8]);
      final r = emitPageContent(
          pePage([run]), peDeps(linkOf: linkOfMap({run: 'https://x.com'})));
      expect(r.linkRects, hasLength(1));
      final lr = r.linkRects[0];
      expect(lr.url, 'https://x.com');
      final (rx, ry, rw, rh) = rectYUp(x, y, w, h, 100);
      expect(lr.rect, [rx, ry, rx + rw, ry + rh]);
    });

    test('does NOT collect a rect for an unsafe or relative link', () {
      final jsRun = peRun(
          text: 'A',
          x: 0,
          y: 0,
          width: 8,
          height: 16,
          fontSize: 12,
          clusterWidths: [8]);
      final relRun = peRun(
          text: 'B',
          x: 0,
          y: 20,
          width: 8,
          height: 16,
          fontSize: 12,
          clusterWidths: [8]);
      final r = emitPageContent(
        pePage([jsRun, relRun]),
        peDeps(
            linkOf:
                linkOfMap({jsRun: 'javascript:alert(1)', relRun: '/relative'})),
      );
      expect(r.linkRects, isEmpty);
    });

    test('collects no rects when no run has a link', () {
      final run = peRun(
          text: 'AB',
          x: 0,
          y: 0,
          width: 16,
          height: 16,
          fontSize: 12,
          clusterWidths: [8, 8]);
      expect(emitPageContent(pePage([run]), peDeps()).linkRects, isEmpty);
    });

    test('link rect uses accumulated abs coords (nested parent)', () {
      final run = peRun(
          text: 'A',
          x: 5,
          y: 0,
          width: 8,
          height: 16,
          fontSize: 12,
          clusterWidths: [8]);
      final block =
          peBlock(x: 30, y: 10, width: 100, height: 16, children: [run]);
      final r = emitPageContent(
          pePage([block]), peDeps(linkOf: linkOfMap({run: 'https://x.com'})));
      expect(r.linkRects, hasLength(1));
      final (rx, ry, rw, rh) = rectYUp(35, 10, 8, 16, 100);
      expect(r.linkRects[0].rect, [rx, ry, rx + rw, ry + rh]);
    });

    test('collects internal-link rects from a cross-ref atom', () {
      // (a) of the TS test: a standalone cross-ref atom targeting heading-A
      // → one internal-link rect (Dart: an atomic TextRunBox carrying
      // cross-reference metadata).
      final xrefAtom = peRun(
        text: '1',
        x: 0,
        y: 0,
        width: 20,
        height: 16,
        fontSize: 12,
        metadata: const LayoutBoxMetadata(
            embedType: 'cross-reference', targetId: 'heading-A'),
      );
      final r = emitPageContent(pePage([xrefAtom]), peDeps());
      expect(
          r.internalLinkRects.map((e) => e.targetId).toList(), ['heading-A']);
      expect(r.internalLinkRects.single.rect, hasLength(4));
    });

    test(
        'collects internal-link rects from a cross-ref atom and a TOC entry, '
        'de-duping the atom inside the TOC entry', () {
      // (a) A standalone cross-ref atom (`targetId: heading-A`) → one rect.
      // (b) A TOC entry BlockBox (`metadata.navTarget: heading-B`, whole-line
      //     click) that CONTAINS a nested cross-ref page atom (`targetId:
      //     heading-B`): the container's link wins; the inner atom is
      //     de-duped out → NOT a 3rd entry.
      const atomMeta = LayoutBoxMetadata(
          embedType: 'cross-reference', targetId: 'heading-A');
      final xrefAtom = peRun(
          text: '1',
          x: 0,
          y: 0,
          width: 20,
          height: 16,
          fontSize: 12,
          metadata: atomMeta);
      final innerAtom = peRun(
          text: '2',
          x: 0,
          y: 0,
          width: 12,
          height: 16,
          fontSize: 12,
          metadata: const LayoutBoxMetadata(
              embedType: 'cross-reference',
              refMode: 'page',
              targetId: 'heading-B'));
      final tocEntry = peBlock(
        x: 0,
        y: 20,
        width: 100,
        height: 16,
        children: [innerAtom],
        metadata: const LayoutBoxMetadata(
            tocEntry: true, navTarget: BlockId('heading-B')),
      );
      final r = emitPageContent(pePage([xrefAtom, tocEntry]), peDeps());
      expect(r.internalLinkRects.map((e) => e.targetId).toList()..sort(),
          ['heading-A', 'heading-B']);
      final a =
          r.internalLinkRects.firstWhere((e) => e.targetId == 'heading-A');
      expect(a.rect, hasLength(4));
      // The TOC entry's rect is the whole line: rectYUp(0, 20, 100, 16, 100).
      final b =
          r.internalLinkRects.firstWhere((e) => e.targetId == 'heading-B');
      expect(b.rect, [0, 48, 75, 60]);
    });

    test(
        'draws a grey #f0f0f0 placeholder (and no XObject) when no provider '
        'resolves the image', () {
      final box = peImage('/a.png', 40, 40, 10, 10);
      final r = emitPageContent(pePage([box]), peDeps());
      expect(r.usedImages, isEmpty);
      final s = _decode(r.contentBytes);
      expect(s, contains('0.9412 0.9412 0.9412 rg\n7.5 37.5 30 30 re\nf\n'));
      expect(s, isNot(contains(' Do\n')));
    });
  });

  group('emitPageContent — suggested-boundary ¶ mark (change tracking)', () {
    test(
        'draws the mark from the layout tree: the ¶ glyph and its join strike '
        'in the author colour, as an artifact', () {
      final registry = createDefaultComponentRegistry();
      final direct =
          EditorConfig(componentRegistry: registry, containerWidth: 200);
      final alice = EditorConfig(
          componentRegistry: registry,
          containerWidth: 200,
          suggestingAuthor: 'alice');
      final e = createEditor(direct);
      e.dispatch(const InsertTextAction('Anna'));
      final first = e.selection.focus.blockId;
      e.dispatch(const SplitNodeAction());
      e.dispatch(const InsertTextAction('Rosa'));
      final second = e.selection.focus.blockId;
      e.setConfig(alice);
      e.dispatch(SetSelectionAction(
          createSpan(createPosition(second, 0), createPosition(second, 0))));
      // A pending join, drawn at the end of "Anna".
      e.dispatch(const DeleteBackwardAction());
      final pages = createLayoutDriver(LayoutConfig(
        pageConfig: const PrintLayoutConfig(
          pageSize: PrintPageSize(200, 100),
          margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
          pageGap: 10,
        ),
        shaper: createMockShaper(8, 16),
        registry: registry,
      )).layout(e.document);
      final r = emitPageContent(
          pages.first, peDeps(structureBlockIds: {first.value, second.value}));
      final s = _decode(r.contentBytes);
      // "¶" is WinAnsi 0xB6, drawn (with its strike) inside an artifact.
      final m = RegExp(r'(\S+ \S+ \S+ rg)\n/Artifact BDC\nBT\n/F0 \S+ Tf\n'
              r'\S+ \S+ Td\n<b6> Tj\nET\n(\S+ \S+ \S+ rg)\n'
              r'\S+ \S+ \S+ \S+ re\nf\nEMC')
          .firstMatch(s);
      expect(m, isNotNull, reason: s);
      expect(m!.group(1), isNot('0 0 0 rg')); // the author colour
      expect(m.group(2), m.group(1));
      // The ¶ is not document content: no structure ref names it.
      expect(r.structRefs.where((ref) => ref.isMarker), isEmpty);
    });
  });

  // ── Dart-side extras (behaviour the TS fixtures parameterise but do not
  //    assert, plus the Dart-only `LineBox.endsWithHyphen`). ─────────────────

  group('emitPageContent — Dart extras', () {
    test('places RTL clusters from the run end (bidiLevel odd)', () {
      // "AB" width 16, clusters 8/8 at x:10. RTL: A occupies [18,26), B
      // [10,18) → A at 18*0.75=13.5, B at 7.5.
      final run = peRun(
        text: 'AB',
        x: 10,
        y: 20,
        width: 16,
        height: 16,
        fontSize: 12,
        clusterWidths: [8, 8],
        bidiLevel: 1,
      );
      final s = _decode(emitPageContent(pePage([run]), peDeps()).contentBytes);
      expect(s, contains('13.5 49.5 Td\n<41> Tj'));
      expect(s, contains('7.5 49.5 Td\n<42> Tj'));
    });

    test('folds shaped clusters per code point (uneven advances)', () {
      final run = peRun(
        text: 'AB',
        x: 0,
        y: 0,
        width: 16,
        height: 16,
        fontSize: 12,
        clusterWidths: [4, 12],
      );
      final s = _decode(emitPageContent(pePage([run]), peDeps()).contentBytes);
      expect(s, contains('0 64.5 Td\n<41> Tj'));
      expect(s, contains('3 64.5 Td\n<42> Tj'));
    });

    test('a tab with no leader shows nothing', () {
      final run = peRun(
          text: '\t',
          x: 0,
          y: 0,
          width: 40,
          height: 16,
          fontSize: 12,
          tabLeader: LeaderStyle.none);
      final r = emitPageContent(pePage([run]), peDeps());
      expect(_decode(r.contentBytes), isEmpty);
      expect(r.usedHandles, isEmpty);
    });

    test('a line ending at a hyphenation break draws the synthetic hyphen', () {
      // The line spans its band (width 100); the hyphen follows the content's
      // inline end (the run ends at 16) → 12pt.
      final run = peRun(
          text: 'hy',
          x: 0,
          y: 0,
          width: 16,
          height: 16,
          fontSize: 12,
          clusterWidths: [8, 8]);
      final line = peLine(
          x: 0,
          y: 0,
          width: 100,
          children: [run],
          ownerBlockId: 'p',
          endsWithHyphen: true);
      final r =
          emitPageContent(pePage([line]), peDeps(structureBlockIds: {'p'}));
      final s = _decode(r.contentBytes);
      expect(s, contains('12 64.5 Td\n<2d> Tj'));
      // Tagged as the line owner's content.
      expect(r.structRefs.map((e) => e.blockId).toList(), ['p', 'p']);
    });

    test('a MarkerBox keyed `<owner>-marker` is a marker of its owner', () {
      final marker =
          peMarker(key: 'fn1-marker', x: 0, y: 0, width: 8, text: '1');
      final block = peBlock(
          key: 'fn1', x: 0, y: 0, width: 100, height: 16, children: [marker]);
      final r =
          emitPageContent(pePage([block]), peDeps(structureBlockIds: {'fn1'}));
      expect(r.structRefs, hasLength(1));
      expect(r.structRefs.single.blockId, 'fn1');
      expect(r.structRefs.single.isMarker, isTrue);
    });
  });
}
