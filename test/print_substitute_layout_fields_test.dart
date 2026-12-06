// Port of packages/print/src/layout/substitute-layout-fields.test.ts and
// patch-field-widths.test.ts, plus the Dart layout-box late binding
// (substituteFieldRunsOnPage) and TextRunBox metadata propagation.
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_of_field_target.dart';
import 'package:taleweaver/src/core/print/layout/substitute_layout_fields.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/render/resolve_cross_reference.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

const _cw = 8.0;
final _shaper = createMockShaper(_cw, 16);

ElementBox _pageFieldAtom(String key, String fieldKind,
        {String numberStyle = 'decimal'}) =>
    createElementBox(
      key,
      const Style(display: Display.inlineBlock),
      [createTextBox('$key/0', const Style(), '00')],
      LayoutBoxMetadata(
          embedType: 'page-field',
          fieldKind: fieldKind,
          numberStyle: numberStyle),
    );

ElementBox _crossRefPageAtom(String key, {String? targetId = 'tgt'}) =>
    createElementBox(
      key,
      const Style(display: Display.inlineBlock),
      [createTextBox('$key/0', const Style(), '00')],
      LayoutBoxMetadata(
          embedType: 'cross-reference',
          refMode: 'page',
          targetId: targetId,
          numberStyle: 'decimal'),
    );

String _atomText(ElementBox body, String embedType) {
  final atom = body.children.whereType<ElementBox>().firstWhere(
      (c) => c.metadata?.embedType == embedType,
      orElse: () => throw StateError('no $embedType atom'));
  return (atom.children.single as TextBox).text;
}

/// Lay out a paragraph [node] with a cascaded [style] into a one-page box.
PageBox _page(ElementBox node,
    {ComputedStyle? style,
    int pageIndex = 0,
    double inlineSize = 400,
    Map<String, double>? fieldWidths}) {
  final s = style ?? initialComputedStyle;
  final block = layoutBlockInline(
    node: node,
    key: node.key,
    ownerBlockId: BlockId(node.key),
    shaper: _shaper,
    style: s,
    inlineSize: inlineSize,
    fieldWidths: fieldWidths,
  );
  return createPageBox(
    key: 'page-$pageIndex',
    inlineSize: inlineSize,
    blockSize: 500,
    blockOffset: 0,
    writingMode: WritingMode.horizontalTb,
    direction: Direction.ltr,
    containingInlineSize: inlineSize,
    children: [block],
    pageIndex: pageIndex,
  );
}

List<TextRunBox> _runs(PageBox page) => [
      for (final block in page.children.cast<BlockBox>())
        for (final line in block.children.cast<LineBox>())
          ...line.children.cast<TextRunBox>(),
    ];

LineBox _line(PageBox page) =>
    (page.children.single as BlockBox).children.single as LineBox;

FieldRunValue _resolver(
        {Map<String, ({int first, int last})> spans = const {},
        int totalPages = 1,
        Map<String, String> globals = const {}}) =>
    layoutFieldRunResolver(
      plan: MapPageSpanIndex(spans),
      totalPages: totalPages,
      globalFieldValues: globals,
    );

void main() {
  group('substituteLayoutFields (render tree, F-2)', () {
    test('replaces a page-number placeholder with the 1-based page index', () {
      final body = createElementBox('hdr', const Style(), [
        createTextBox('hdr/t', const Style(), 'Page '),
        _pageFieldAtom('hdr/inline/1', 'page-number'),
      ]);
      final out = substituteLayoutFields(body, 2, const {});
      expect(_atomText(out, 'page-field'), '3');
      expect(out, isNot(same(body)));
      expect(out.children.first, same(body.children.first));
      expect(_atomText(body, 'page-field'), '00'); // input untouched
    });

    test('substitutes a page-count placeholder from globalFieldValues', () {
      final body = createElementBox(
          'hdr', const Style(), [_pageFieldAtom('hdr/inline/0', 'page-count')]);
      final out = substituteLayoutFields(body, 0, {'hdr/inline/0': '12'});
      expect(_atomText(out, 'page-field'), '12');
    });

    test('returns the SAME body when it contains no layout-fields', () {
      final body = createElementBox(
          'hdr', const Style(), [createTextBox('hdr/t', const Style(), 'x')]);
      expect(substituteLayoutFields(body, 0, const {}), same(body));
    });

    test('leaves a page-count UNCHANGED when its global value is absent', () {
      final body = createElementBox(
          'hdr', const Style(), [_pageFieldAtom('hdr/inline/0', 'page-count')]);
      final out = substituteLayoutFields(body, 4, const {});
      expect(out, same(body));
      expect(_atomText(out, 'page-field'), '00');
    });

    test('substitutes a nested field and preserves sibling identity', () {
      final sibling = createElementBox(
          'p1', const Style(), [createTextBox('p1/t', const Style(), 'a')]);
      final para = createElementBox(
          'p2', const Style(), [_pageFieldAtom('p2/inline/0', 'page-number')]);
      final body = createElementBox('hdr', const Style(), [sibling, para]);
      final out = substituteLayoutFields(body, 0, const {});
      expect(out.children.first, same(sibling));
      expect(_atomText(out.children[1] as ElementBox, 'page-field'), '1');
    });

    test('leaves a malformed atom (two children) unchanged', () {
      final atom = createElementBox(
        'hdr/inline/0',
        const Style(display: Display.inlineBlock),
        [
          createTextBox('a', const Style(), '0'),
          createTextBox('b', const Style(), '0'),
        ],
        const LayoutBoxMetadata(
            embedType: 'page-field', fieldKind: 'page-number'),
      );
      final body = createElementBox('hdr', const Style(), [atom]);
      expect(substituteLayoutFields(body, 0, const {}), same(body));
    });

    test('substitutes a non-decimal page-number style', () {
      final body = createElementBox('hdr', const Style(), [
        _pageFieldAtom('hdr/inline/0', 'page-number',
            numberStyle: 'lower-roman'),
      ]);
      expect(_atomText(substituteLayoutFields(body, 3, const {}), 'page-field'),
          'iv');
    });

    test('stamps the resolved page into a cross-ref-page placeholder', () {
      final body = createElementBox(
          'p', const Style(), [_crossRefPageAtom('p/inline/0')]);
      final out = substituteLayoutFields(body, 0, {'p/inline/0': '7'});
      expect(_atomText(out, 'cross-reference'), '7');
    });

    test("maps the broken-ref sentinel '' to the broken text", () {
      final body = createElementBox(
          'p', const Style(), [_crossRefPageAtom('p/inline/0')]);
      final out = substituteLayoutFields(body, 0, {'p/inline/0': ''});
      expect(_atomText(out, 'cross-reference'), brokenCrossReferenceText);
    });

    test('leaves a cross-ref-page placeholder unchanged when absent', () {
      final body = createElementBox(
          'p', const Style(), [_crossRefPageAtom('p/inline/0')]);
      expect(substituteLayoutFields(body, 0, const {}), same(body));
    });
  });

  group('fieldWidths (TS patchFieldWidths / patchRootFieldWidths)', () {
    ElementBox para() => createElementBox('p', const Style(), [
          createTextBox('p/inline/0', const Style(), 'ab'),
          _crossRefPageAtom('p/inline/1'),
          createTextBox('p/inline/2', const Style(), 'cd'),
        ]);

    test('no override: the placeholder measures at its reserved width', () {
      final runs = _runs(_page(para()));
      expect(runs[1].width, 2 * _cw);
      expect(runs[1].embedKey, 'p/inline/1');
      expect(runs[1].metadata?.embedType, 'cross-reference');
    });

    test('a grown width overrides the cross-ref-page atom size', () {
      final runs = _runs(_page(para(), fieldWidths: {'p/inline/1': 40}));
      expect(runs[1].width, 40);
      expect(runs[2].x, runs[1].x + 40);
      expect(runs[0].width, 2 * _cw);
    });

    test('a key not in the map leaves the atom unchanged', () {
      final runs = _runs(_page(para(), fieldWidths: {'other/inline/0': 40}));
      expect(runs[1].width, 2 * _cw);
    });

    test('a non-field atom is NOT resized even if its key is present', () {
      final node = createElementBox('p', const Style(), [
        createElementBox(
          'p/inline/0',
          const Style(display: Display.inlineBlock),
          [createTextBox('p/inline/0/0', const Style(), '1')],
          const LayoutBoxMetadata(embedType: 'footnote-anchor'),
        ),
      ]);
      final runs = _runs(_page(node, fieldWidths: {'p/inline/0': 40}));
      expect(runs.single.width, _cw);
    });

    test('a grown width re-wraps the host line', () {
      // 6 glyphs + a 2-glyph atom fill 8 glyphs; growing the atom to 4 pushes
      // the trailing word onto a second line.
      final node = createElementBox('p', const Style(), [
        createTextBox('p/inline/0', const Style(), 'ab '),
        _crossRefPageAtom('p/inline/1'),
        createTextBox('p/inline/2', const Style(), ' cd'),
      ]);
      final narrow = _page(node, inlineSize: 8 * _cw);
      expect((narrow.children.single as BlockBox).children, hasLength(1));
      final grown = _page(node,
          inlineSize: 8 * _cw, fieldWidths: {'p/inline/1': 4 * _cw});
      expect((grown.children.single as BlockBox).children, hasLength(2));
    });
  });

  group('substituteFieldRunsOnPage (layout-box late binding)', () {
    ElementBox para() => createElementBox('p', const Style(), [
          createTextBox('p/inline/0', const Style(), 'see '),
          _crossRefPageAtom('p/inline/1'),
          createTextBox('p/inline/2', const Style(), ' end'),
        ]);

    test('a fitting value keeps the reserved geometry', () {
      final page = _page(para());
      final out = substituteFieldRunsOnPage(
          page, _resolver(spans: {'tgt': (first: 2, last: 2)}),
          shaper: _shaper);
      final before = _runs(page);
      final after = _runs(out);
      expect(after[1].text, '3');
      expect(after[1].width, before[1].width);
      expect(after[1].x, before[1].x);
      expect(after[1].metadata, same(before[1].metadata));
      expect(after[1].embedKey, 'p/inline/1');
      expect(after[0], same(before[0]));
      expect(after[2], same(before[2]));
    });

    test('globalFieldValues win over the plan lookup', () {
      final out = substituteFieldRunsOnPage(
          _page(para()),
          _resolver(
              spans: {'tgt': (first: 2, last: 2)},
              globals: {'p/inline/1': '9'}),
          shaper: _shaper);
      expect(_runs(out)[1].text, '9');
    });

    test('an unresolved target shows the broken text and grows its line', () {
      final page = _page(para());
      final out = substituteFieldRunsOnPage(page, _resolver(), shaper: _shaper);
      final before = _runs(page);
      final after = _runs(out);
      final grownWidth = brokenCrossReferenceText.length * _cw;
      final delta = grownWidth - before[1].width;
      expect(after[1].text, brokenCrossReferenceText);
      expect(after[1].width, grownWidth);
      expect(after[1].clusters!.single.inlineAdvance, grownWidth);
      expect(after[0].x, before[0].x);
      expect(after[2].x, before[2].x + delta);
      // The line spans its available band (TS): its geometry stays.
      expect(_line(out).width, _line(page).width);
    });

    test('a centered line re-aligns around the grown run', () {
      final centered =
          composeComputed(const Style(textAlign: TextAlign.center), null);
      final page = _page(para(), style: centered);
      final out = substituteFieldRunsOnPage(page, _resolver(), shaper: _shaper);
      final before = _runs(page);
      final after = _runs(out);
      final delta = after[1].width - before[1].width;
      // Runs are line-relative; absolute position = line.x + run.x. The line
      // spans its band (TS), so the re-alignment shifts the runs.
      final lineBefore = _line(page).x;
      final lineAfter = _line(out).x;
      expect(lineAfter, lineBefore);
      expect(lineAfter + after[0].x,
          closeTo(lineBefore + before[0].x - delta / 2, 1e-9));
      expect(lineAfter + after[2].x,
          closeTo(lineBefore + before[2].x + delta / 2, 1e-9));
    });

    test('page-number / page-count runs bind per page', () {
      final node = createElementBox('h', const Style(), [
        _pageFieldAtom('h/inline/0', 'page-number', numberStyle: 'upper-roman'),
        createTextBox('h/inline/1', const Style(), '/'),
        _pageFieldAtom('h/inline/2', 'page-count'),
      ]);
      final out = substituteFieldRunsOnPage(
          _page(node, pageIndex: 3), _resolver(totalPages: 12),
          shaper: _shaper);
      expect(_runs(out).map((r) => r.text), ['IV', '/', '12']);
    });

    test('returns the SAME page when it has no layout-field runs', () {
      final node = createElementBox(
          'p', const Style(), [createTextBox('p/t', const Style(), 'plain')]);
      final page = _page(node);
      expect(substituteFieldRunsOnPage(page, _resolver(), shaper: _shaper),
          same(page));
      expect(substituteFieldRuns([page], _resolver(), shaper: _shaper),
          hasLength(1));
    });
  });

  test('TextRunBox.copyWith preserves the atom identity', () {
    final run = _runs(_page(createElementBox(
        'p', const Style(), [_crossRefPageAtom('p/inline/0')])))[0];
    final moved =
        run.copyWith(x: run.x + 5, inlineOffset: run.inlineOffset + 5);
    expect(moved.metadata, same(run.metadata));
    expect(moved.embedKey, run.embedKey);
    expect(moved.x, run.x + 5);
    expect(moved.text, run.text);
    expect(moved.offsetLength, run.offsetLength);
  });
}
