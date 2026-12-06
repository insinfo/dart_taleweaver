// Parity port of `packages/core/src/render/footnote-policy-threading.test.ts`.
//
// The TS editor fixture (INSERT_TEXT / INSERT_FOOTNOTE / SECTION_BREAK) is
// built with state ops: two explicit sections, one footnote each.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/state/ops/merge_block_attrs.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/render_footnote_fixtures.dart';

final _reg = createDefaultComponentRegistry();
final _attrs = createDefaultAttrRegistry();

RenderOutput _full(State d) => renderState(d, _reg, attrs: _attrs);

OperationResult _setRootPolicy(State d, Map<String, dynamic> attrs) =>
    mergeBlockAttrs(d, d.rootId, attrs);

List<int> _values(RenderOutput out) =>
    out.footnoteNumbers.values.map((n) => n.value).toList()..sort();

void main() {
  group('FN-6.3 — render threads documentFootnotePolicy', () {
    test('defaults to continuous when the root has no policy attrs', () {
      expect(_values(_full(twoSectionDocWithFootnotes())), [1, 2]);
    });

    test('restart-per-section restarts numbering at the section boundary', () {
      final r = _setRootPolicy(twoSectionDocWithFootnotes(),
          {'footnoteNumberingReset': 'restart-per-section'});
      expect(_values(_full(r.state)), [1, 1]);
    });

    test('restart-per-page falls back to continuous in render WITHOUT throwing',
        () {
      final r = _setRootPolicy(twoSectionDocWithFootnotes(),
          {'footnoteNumberingReset': 'restart-per-page'});
      late RenderOutput out;
      expect(() => out = _full(r.state), returnsNormally);
      expect(_values(out), [1, 2]);
    });

    test('formats numbers using the document format attr', () {
      final r = _setRootPolicy(twoSectionDocWithFootnotes(),
          {'footnoteNumberingFormat': 'lower-roman'});
      final formatted = _full(r.state)
          .footnoteNumbers
          .values
          .map((n) => n.formatted)
          .toList()
        ..sort();
      expect(formatted, ['i', 'ii']);
    });
  });

  group('FN-6.3 — FN-8 cache invalidates on a policy change (root dirty)', () {
    test(
        'recomputes numbers when the root policy changes through an '
        'incremental cycle', () {
      final document = twoSectionDocWithFootnotes();
      final prev = _full(document);
      expect(_values(prev), [1, 2]);
      final r = _setRootPolicy(
          document, {'footnoteNumberingReset': 'restart-per-section'});
      final out = renderStateIncremental(r.state, _reg,
          prev: prev, dirtyIds: r.dirtyIds, attrs: _attrs);
      expect(_values(out), [1, 1]);
    });
  });
}
