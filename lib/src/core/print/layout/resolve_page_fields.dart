/// Post-pagination resolution of layout-field values and widths.
///
/// Port of `packages/print/src/layout/resolve-page-fields.ts`.
library;

import '../../layout/text_shaper.dart';
import '../../render/resolve_cross_reference.dart'
    show brokenCrossReferenceText;
import '../../styles/computed_style.dart';
import '../../styles/format_counter.dart';
import 'collect_page_fields.dart';
import 'page_of_field_target.dart';

/// Measures the inline width of [text] in [style] (TS `TextMeasurer`).
typedef FieldTextMeasurer = double Function(String text, ComputedStyle style);

/// A [FieldTextMeasurer] backed by [shaper]: the unbreakable run width of
/// [text] shaped in the style's own direction.
FieldTextMeasurer fieldMeasurerFromShaper(TextShaper shaper) =>
    (text, style) => text.isEmpty
        ? 0.0
        : shaper.shape(text, style, style.direction).unbreakableRunInlineSize;

class ResolvedPageFields {
  /// One value per document-global field, keyed by embed key: `page-count`
  /// (the total-pages value) and `cross-ref-page` (the target's formatted
  /// 1-based page, or the `''` broken-ref sentinel). `page-number` has NO
  /// entry (it resolves per page at materialize).
  final Map<String, String> globalFieldValues;

  /// Widest resolved display width per field (px) — the field-convergence
  /// loop's overflow signal (a true upper bound on every page's value width).
  final Map<String, double> maxValueWidthByKey;

  ResolvedPageFields(
      Map<String, String> globalFieldValues, Map<String, double> widths)
      : globalFieldValues = Map.unmodifiable(globalFieldValues),
        maxValueWidthByKey = Map.unmodifiable(widths);
}

/// Resolve every [fieldSpecs] entry against a paginated layout of
/// [totalPages] pages whose block spans [plan] indexes.
///
///  - `page-count`: one value (`formatCounter(totalPages)`) on every page.
///  - `page-number`: varies `1..totalPages`; width is non-monotonic (roman,
///    proportional fonts) so the max is taken over EVERY page's value.
///  - `cross-ref-page`: the target's page via [pageOfFieldTarget] (nested
///    targets walk [parentOf] to their nearest indexed ancestor); `-1` ->
///    the `''` sentinel, whose width covers [brokenCrossReferenceText].
ResolvedPageFields resolvePageFields({
  required PageSpanIndex plan,
  required int totalPages,
  required Iterable<FieldSpec> fieldSpecs,
  required FieldTextMeasurer measureWidth,
  BlockParentLookup? parentOf,
}) {
  final globals = <String, String>{};
  final widths = <String, double>{};
  for (final spec in fieldSpecs) {
    switch (spec.fieldType) {
      case 'page-count':
        final value = formatCounter(totalPages, spec.numberStyle);
        globals[spec.embedKey] = value;
        widths[spec.embedKey] = measureWidth(value, spec.computedStyle);
      case crossRefPageFieldType:
        final target = spec.targetId;
        final page =
            target == null ? -1 : pageOfFieldTarget(plan, target, parentOf);
        if (page < 0) {
          globals[spec.embedKey] = '';
          widths[spec.embedKey] =
              measureWidth(brokenCrossReferenceText, spec.computedStyle);
        } else {
          final value = formatCounter(page + 1, spec.numberStyle);
          globals[spec.embedKey] = value;
          widths[spec.embedKey] = measureWidth(value, spec.computedStyle);
        }
      default: // page-number
        var maxWidth = 0.0;
        for (var page = 1; page <= totalPages; page++) {
          final w = measureWidth(
              formatCounter(page, spec.numberStyle), spec.computedStyle);
          if (w > maxWidth) maxWidth = w;
        }
        widths[spec.embedKey] = maxWidth;
    }
  }
  return ResolvedPageFields(globals, widths);
}
