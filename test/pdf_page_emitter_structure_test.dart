// Port of packages/pdf/src/page-emitter-structure.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/pdf/index.dart';
import 'package:test/test.dart';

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
    const reason = 'The Dart print layout does not emit boundary-mark '
        'MarkerBoxes for suggested joins / section breaks (no '
        '`isBoundaryMark: true` producer in lib/src/core) and lacks the TS '
        '`boundaryMarkRectOf` / `BoundaryMarkPlacement` (section label + '
        'double dotted rule); the emitter skips boundary marks like the Dart '
        'canvas painter does.';
    test(
        'wraps the ¶ glyph and the section-break label (double rule + label) '
        'in /Artifact; the text spans exclude them',
        () {},
        skip: reason);
    test(
        'a ¶ hanging into the page margin is clipped by the page box '
        '(q … re W n … Q), also under a (pdf-ignored) block transform',
        () {},
        skip: reason);
  });
}
