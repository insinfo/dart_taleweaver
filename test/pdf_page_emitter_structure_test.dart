// Port of packages/pdf/src/page-emitter-structure.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/components/paragraph.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/render/block_view.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/pdf/index.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/pdf_page_fixtures.dart';

String _decode(Uint8List b) => decodeLatin1Bytes(b);

const double _pageW = 200;
const double _pageH = 100;

/// A text-run box whose `text` is [s], 1:1 cluster widths of `w/len`.
LayoutBox _run(String s, double x, double y, double w) {
  final each = w / (s.isEmpty ? 1 : s.length);
  return peRun(
    key: 'run-$s',
    text: s,
    x: x,
    y: y,
    width: w,
    height: 16,
    fontSize: 12,
    clusterWidths: List<double>.filled(s.length, each),
  );
}

/// A LineBox owned by [blockId] wrapping [child].
LayoutBox _line(
        String blockId, LayoutBox child, double x, double y, double w) =>
    peLine(
      key: '$blockId-line',
      x: x,
      y: y,
      width: w,
      children: [child],
      ownerBlockId: blockId,
    );

/// The body fixture: a paragraph line + a list item (marker box THEN line).
List<LayoutBox> _bodyChildren() {
  final para = _line('para', _run('AB', 0, 0, 16), 0, 0, 100);
  final marker = peMarker(key: 'li-marker', x: 0, y: 0, width: 10, text: '1.');
  final liLine = _line('li', _run('XY', 12, 0, 16), 12, 0, 88);
  final li = peBlock(
      key: 'li',
      x: 0,
      y: 20,
      width: 100,
      height: 16,
      children: [marker, liLine]);
  return [para, li];
}

PageBox _bodyPage() => pePage(_bodyChildren(), width: _pageW, height: _pageH);

/// A page whose only content is a header slot wrapping a paragraph line.
PageBox _headerOnlyPage() {
  final headerLine = _line('hdr', _run('HH', 0, 0, 16), 0, 0, 100);
  final headerSlot = peBlock(
      key: 'hdr', x: 0, y: 0, width: 100, height: 16, children: [headerLine]);
  return pePage(const [],
      width: _pageW, height: _pageH, headerSlot: headerSlot);
}

void main() {
  group('emitPageContent — tagged-PDF structure', () {
    test('wraps the paragraph glyphs in /Span <</MCID 0>> BDC … EMC', () {
      final r = emitPageContent(
          _bodyPage(), peDeps(structureBlockIds: {'para', 'li'}));
      final s = _decode(r.contentBytes);
      final bdc = s.indexOf('/Span <</MCID 0>> BDC');
      expect(bdc, greaterThanOrEqualTo(0));
      final emc = s.indexOf('EMC', bdc);
      expect(emc, greaterThan(bdc));
      final between = s.substring(bdc, emc);
      expect(between, contains('<41> Tj'));
      expect(between, contains('<42> Tj'));
    });

    test(
        'wraps the list MARKER glyphs in their OWN distinct /Span <</MCID n>> '
        'BDC … EMC', () {
      final r = emitPageContent(
          _bodyPage(), peDeps(structureBlockIds: {'para', 'li'}));
      final markerRefs =
          r.structRefs.where((e) => e.blockId == 'li' && e.isMarker).toList();
      expect(markerRefs, isNotEmpty);
      final markerRef = markerRefs.first;
      final s = _decode(r.contentBytes);
      final bdc = s.indexOf('/Span <</MCID ${markerRef.mcid}>> BDC');
      expect(bdc, greaterThanOrEqualTo(0));
      final emc = s.indexOf('EMC', bdc);
      expect(emc, greaterThan(bdc));
      expect(s.substring(bdc, emc), contains('Tj'));
      expect(markerRef.mcid, isNot(0));
    });

    test(
        'returns structRefs for paragraph, marker, and list-item content '
        '(correct blockId/isMarker)', () {
      final r = emitPageContent(
          _bodyPage(), peDeps(structureBlockIds: {'para', 'li'}));
      final refs = r.structRefs;
      expect(refs.any((e) => e.blockId == 'para' && e.mcid == 0 && !e.isMarker),
          isTrue);
      expect(refs.any((e) => e.blockId == 'li' && e.isMarker), isTrue);
      expect(refs.any((e) => e.blockId == 'li' && !e.isMarker), isTrue);
      final mcids = refs.map((e) => e.mcid).toList();
      expect(mcids.toSet().length, mcids.length);
    });

    test(
        'byte-golden: with NO structureBlockIds the output has no BDC/EMC and '
        'structRefs is empty', () {
      final tagged = emitPageContent(
          _bodyPage(), peDeps(structureBlockIds: {'para', 'li'}));
      final untagged = emitPageContent(_bodyPage(), peDeps());
      final s = _decode(untagged.contentBytes);
      expect(s, isNot(contains('BDC')));
      expect(s, isNot(contains('EMC')));
      expect(untagged.structRefs, isEmpty);
      // Tagging only INSERTS BDC/EMC lines, nothing else.
      final taggedStripped = _decode(tagged.contentBytes)
          .split('\n')
          .where((ln) => !ln.endsWith('BDC') && ln != 'EMC')
          .join('\n');
      expect(taggedStripped, s);
    });

    test(
        'byte-golden: a header-bearing page with NO structureBlockIds emits no '
        'BDC/EMC/Artifact and empty structRefs', () {
      final untagged = emitPageContent(_headerOnlyPage(), peDeps());
      final s = _decode(untagged.contentBytes);
      expect(s, isNot(contains('BDC')));
      expect(s, isNot(contains('EMC')));
      expect(s, isNot(contains('Artifact')));
      expect(untagged.structRefs, isEmpty);
    });

    test(
        'wraps header-region text in /Artifact … EMC (no MCID) and emits no '
        'structRef', () {
      final r = emitPageContent(
          _headerOnlyPage(), peDeps(structureBlockIds: {'hdr'}));
      final s = _decode(r.contentBytes);
      expect(s, contains('/Artifact BDC'));
      expect(s, isNot(contains('/MCID')));
      expect(r.structRefs, isEmpty);
    });
  });

  group(
      'emitPageContent — change-tracking ¶ and section-break label are '
      'artifacts', () {
    final registry = createDefaultComponentRegistry();
    EditorConfig alice(ComponentRegistry reg) => EditorConfig(
        componentRegistry: reg,
        containerWidth: 300,
        suggestingAuthor: 'alice',
        now: () => 1);
    Selection at(String b, int o) => createSpan(
        createPosition(BlockId(b), o), createPosition(BlockId(b), o));
    State state(ComponentRegistry reg) {
      const ids = ['p0', 'p1', 'p2'];
      const texts = ['Anna', 'Rosa', 'Next'];
      final s = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p0', lastChildId: 'p2'),
        for (var i = 0; i < 3; i++)
          buildBlock(
            id: ids[i],
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: i > 0 ? ids[i - 1] : null,
            nextSiblingId: i < 2 ? ids[i + 1] : null,
            inlineContent: inlineContent([text(texts[i])]),
          ),
      ]);
      // A suggested join p0|p1 (¶ at the end of p0) and a suggested section
      // break before p2 (an empty ¶ ending the first section, drawn as the
      // section-break label).
      final e = createEditor(alice(reg), document: s, selection: at('p1', 0));
      e.dispatch(const DeleteBackwardAction());
      e.dispatch(SetSelectionAction(at('p2', 0)));
      e.dispatch(const SectionBreakAction());
      return e.document;
    }

    PageBox page0(ComponentRegistry reg, double width,
        {double marginInline = 0}) {
      final driver = createLayoutDriver(LayoutConfig(
        pageConfig: PrintLayoutConfig(
          pageSize: PrintPageSize(width, 400),
          margins: PrintPageMargins(
              top: 0, right: marginInline, bottom: 0, left: marginInline),
          pageGap: 0,
        ),
        shaper: createMockShaper(8, 16),
        registry: reg,
      ));
      return driver.layout(state(reg)).first;
    }

    test(
        'wraps the ¶ glyph and the section-break label (double rule + label) '
        'in /Artifact; the text spans exclude them', () {
      final s = _decode(emitPageContent(page0(registry, 300),
          peDeps(structureBlockIds: {'p0', 'p1', 'p2'})).contentBytes);
      final sections = s.split('EMC');
      final artifacts = [
        for (final x in sections)
          if (x.contains('/Artifact BDC'))
            x.substring(x.indexOf('/Artifact BDC')),
      ];
      final spans = [
        for (final x in sections)
          if (x.contains('/Span')) x.substring(x.indexOf('/Span')),
      ];
      // ¶ = WinAnsi 0xB6.
      expect(artifacts.any((x) => x.contains('<b6> Tj')), isTrue, reason: s);
      // The label "Section Break" and its double dotted rule (filled rects).
      expect(artifacts.any((x) => x.contains('<53> Tj')), isTrue);
      expect(
          artifacts.any((x) => RegExp(r' re\nf\n').allMatches(x).length > 10),
          isTrue);
      for (final span in spans) {
        expect(span, isNot(contains('<b6>')));
        expect(span, isNot(contains('<53> Tj')));
      }
    });

    test(
        'a ¶ hanging into the page margin is clipped by the page box '
        '(q … re W n … Q), also under a (pdf-ignored) block transform', () {
      // A transform on the paragraph; pdf paints the ¶ untransformed and
      // applies every clip flat.
      final shifted = createDefaultComponentRegistry()
        ..register(const _ShiftedParagraph());
      for (final reg in [registry, shifted]) {
        // "Anna" fills the 32-wide content box; the ¶ hangs into the 3px
        // margin.
        final s = _decode(
            emitPageContent(page0(reg, 38, marginInline: 3), peDeps())
                .contentBytes);
        final glyph = s.indexOf('<b6> Tj');
        expect(glyph, greaterThan(0), reason: s);
        final clip = s.lastIndexOf('q\n', glyph);
        // Clip rect: x = 35px (the content edge), width = 3px (to the page
        // edge), in pt (× 0.75).
        expect(s.substring(clip, glyph),
            matches(RegExp(r'q\n26\.25 \S+ 2\.25 \S+ re\nW\nn\n')));
        expect(s.indexOf('Q\n', glyph), greaterThan(glyph));
      }
    });
  });
}

/// The built-in paragraph with an (identity) `transform` — the page box
/// becomes an outer clip of its ¶ in the canvas; the pdf ignores transforms
/// on fragments and clips flat.
class _ShiftedParagraph extends ParagraphComponent {
  const _ShiftedParagraph();

  @override
  RenderNode render(covariant LeafBlockView view, RenderContext context,
      List<RenderNode> inlineRenderNodes) {
    final el = super.render(view, context, inlineRenderNodes);
    if (el is! ElementBox) return el;
    return ElementBox(
      key: el.key,
      style: el.style.overlay(
          const Style(transform: [TransformFn.translateX(Length.px(0))])),
      children: el.children,
      computedStyle: el.computedStyle,
      metadata: el.metadata,
    );
  }
}
