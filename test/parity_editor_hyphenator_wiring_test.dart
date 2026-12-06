// Parity port of `editor/hyphenator-wiring.test.ts` (auto-hyphenation
// slice 2 wiring smoke test).
//
// TS builds the tree via `@taleweaver/print`'s `layoutTreeIncremental`; the
// Dart counterpart is the print `LayoutDriver`, whose `LayoutConfig` carries
// the hyphenator into the measure and page-layout passes.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/layout/hyphenator.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';

import 'support/editor_core_helpers.dart';

// Short page (block-size 64, no margins, char width 8 / line height 16).
const _pageConfig = PrintLayoutConfig(
  pageSize: PrintPageSize(800, 64),
  margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
  pageGap: 24,
);

List<PageBox> _layoutOf(Editor editor, [Hyphenator? hyphenator]) =>
    LayoutDriver(LayoutConfig(
      pageConfig: _pageConfig,
      shaper: createMockShaper(8, 16),
      registry: componentRegistry,
      hyphenator: hyphenator,
    )).layout(editor.document);

Editor _buildMultiPageDoc(int paragraphs) {
  final s = createEditor(configWith(containerWidth: 800));
  for (var i = 0; i < paragraphs; i++) {
    s.dispatch(InsertTextAction('paragraph $i'));
    if (i < paragraphs - 1) s.dispatch(const SplitNodeAction());
  }
  return s;
}

void main() {
  group('auto-hyphenation slice 2 — hyphenator layout wiring', () {
    test(
        'lays out a multi-page document through both passes with a '
        'hyphenator configured', () {
      final hyphenator = createMockHyphenator(every: 3, language: 'en');
      final pages = _layoutOf(_buildMultiPageDoc(12), hyphenator);
      expect(pages.length, greaterThan(1));
      for (final page in pages) {
        expect(page, isA<PageBox>());
      }
    });

    test(
        'produces an identical page count with and without a hyphenator '
        '(slice-2 no-op)', () {
      final hyphenator = createMockHyphenator(every: 3, language: 'en');
      final withTree = _layoutOf(_buildMultiPageDoc(12), hyphenator);
      final withoutTree = _layoutOf(_buildMultiPageDoc(12));
      expect(withTree.length, withoutTree.length);
    });
  });
}
