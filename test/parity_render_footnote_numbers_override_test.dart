// Parity port of `packages/core/src/render/footnote-numbers-override.test.ts`.
//
// The TS editor dispatch fixture is built with state ops
// (`support/render_footnote_fixtures.dart`).
import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/footnotes/types.dart';
import 'package:taleweaver/src/core/render/render.dart';

import 'support/render_footnote_fixtures.dart';

final _reg = createDefaultComponentRegistry();
final _attrs = createDefaultAttrRegistry();
const _five = FootnoteNumber(value: 5, formatted: '5');

void main() {
  group('FN-6.4 — render footnoteNumbersOverride (call marker + body marker)',
      () {
    test('call marker uses the override number, not the policy-derived one',
        () {
      final f = docWithOneFootnote();
      final def = renderState(f.document, _reg, attrs: _attrs);
      expect(callMarkerText(def.root, f.contentBlockId), '1');
      final out = renderState(f.document, _reg,
          attrs: _attrs, footnoteNumbersOverride: {f.contentBlockId: _five});
      expect(callMarkerText(out.root, f.contentBlockId), '5');
    });

    test('body leading marker uses the override number too', () {
      final f = docWithOneFootnote();
      final def = renderState(f.document, _reg, attrs: _attrs);
      expect(bodyMarkerText(def, f.contentBlockId), '1.');
      final out = renderState(f.document, _reg,
          attrs: _attrs, footnoteNumbersOverride: {f.contentBlockId: _five});
      expect(bodyMarkerText(out, f.contentBlockId), '5.');
    });

    test('the override map is cached on RenderOutput.footnoteNumbers', () {
      final f = docWithOneFootnote();
      final out = renderState(f.document, _reg,
          attrs: _attrs, footnoteNumbersOverride: {f.contentBlockId: _five});
      expect(out.footnoteNumbers[f.contentBlockId]?.formatted, '5');
    });

    test(
        'override flows through the INCREMENTAL path and overrides the reused '
        'cache', () {
      final f = docWithOneFootnote();
      final prev = renderState(f.document, _reg, attrs: _attrs);
      expect(prev.footnoteNumbers[f.contentBlockId]?.formatted, '1');
      final out = renderStateIncremental(f.document, _reg,
          prev: prev,
          dirtyIds: {f.hostBlockId, f.contentBlockId},
          attrs: _attrs,
          footnoteNumbersOverride: {f.contentBlockId: _five});
      expect(out.footnoteNumbers[f.contentBlockId]?.formatted, '5');
      expect(callMarkerText(out.root, f.contentBlockId), '5');
      expect(bodyMarkerText(out, f.contentBlockId), '5.');
    });

    test('no override → behavior unchanged (continuous default)', () {
      final f = docWithOneFootnote();
      final out = renderState(f.document, _reg, attrs: _attrs);
      expect(out.footnoteNumbers[f.contentBlockId]?.formatted, '1');
      expect(callMarkerText(out.root, f.contentBlockId), '1');
    });
  });
}
