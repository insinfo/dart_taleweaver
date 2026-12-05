/// Main-body layout-field convergence: page-mode cross-references (and TOC
/// page atoms) whose value — the target's page — depends on the pagination
/// that their own width feeds into.
///
/// Mirrors the main-body branch of TS `virtual-producer.ts`: collect the
/// field specs once, run [runFieldConvergence] where each pass lays the body
/// out with the grown reservations (TS `patchRootFieldWidths`), paginates,
/// and resolves every field ([resolvePageFields]); the values are then bound
/// late onto the converged pages ([substituteFieldRuns]).
library;

import '../../state/page_field.dart';
import 'collect_page_fields.dart';
import 'field_convergence.dart';
import 'page_of_field_target.dart';
import 'resolve_page_fields.dart';

/// One layout pass of a field-bearing producer.
class LayoutFieldPass<T> {
  /// The producer's paginated output (pages, page plans, ...).
  final T layout;
  final int pageCount;

  /// Block-to-page index over [layout].
  final PageSpanIndex index;

  const LayoutFieldPass(
      {required this.layout, required this.pageCount, required this.index});
}

/// One [runFieldConvergence] iteration carrying the producer's layout and
/// the resolved field values.
class LayoutFieldIteration<T> extends ConvergenceIteration {
  final LayoutFieldPass<T> pass;
  final Map<String, String> globalFieldValues;

  LayoutFieldIteration(this.pass, ResolvedPageFields resolved)
      : globalFieldValues = resolved.globalFieldValues,
        super(pass.pageCount, resolved.maxValueWidthByKey);
}

/// The converged reservation of each spec: the natural width of the
/// [pageFieldReservedGlyphs] placeholder in the atom's own style.
List<ConvergenceField> convergenceFieldsOf(
  Iterable<FieldSpec> specs,
  FieldTextMeasurer measureWidth,
) {
  final placeholder = '0' * pageFieldReservedGlyphs;
  return [
    for (final spec in specs)
      ConvergenceField(
          spec.embedKey, measureWidth(placeholder, spec.computedStyle)),
  ];
}

/// Run the bounded field-width convergence over [specs].
///
/// [layoutPass] receives the grown reservations by embed key (empty on the
/// first pass: an unpatched placeholder already measures at its reserved
/// width) and must lay out + paginate with those atom widths. Every pass is
/// resolved against its own pagination, so the returned iteration's
/// [LayoutFieldIteration.globalFieldValues] always describe its
/// [LayoutFieldIteration.pass].
FieldConvergenceOutcome<LayoutFieldIteration<T>> convergeLayoutFields<T>({
  required List<FieldSpec> specs,
  required FieldTextMeasurer measureWidth,
  required LayoutFieldPass<T> Function(Map<String, double> fieldWidths)
      layoutPass,
  BlockParentLookup? parentOf,
  int maxIterations = maxFieldConvergenceIterations,
}) {
  return runFieldConvergence<LayoutFieldIteration<T>>(
    convergenceFieldsOf(specs, measureWidth),
    (grownWidths) {
      final pass = layoutPass(grownWidths);
      final resolved = resolvePageFields(
        plan: pass.index,
        totalPages: pass.pageCount,
        fieldSpecs: specs,
        measureWidth: measureWidth,
        parentOf: parentOf,
      );
      return LayoutFieldIteration<T>(pass, resolved);
    },
    maxIterations: maxIterations,
  );
}

/// A [PageSpanIndex] built on first use (most layouts never query one).
class LazyPageSpanIndex implements PageSpanIndex {
  final PageSpanIndex Function() _build;
  PageSpanIndex? _index;

  LazyPageSpanIndex(this._build);

  @override
  ({int first, int last})? pageSpanOfBlock(String blockKey) =>
      (_index ??= _build()).pageSpanOfBlock(blockKey);
}
