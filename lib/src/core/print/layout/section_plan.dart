/// Section-structure pre-pass partitioning document children into ordered
/// [SectionPlan]s with resolved per-section page geometry and column configs.
///
/// Port of `packages/print/src/layout/section-plan.ts`.
library;

import '../../state/block.dart';
import '../../state/block_id.dart';
import '../../state/page_config.dart';
import '../../state/state.dart';
import 'page_config.dart';
import 'section_column_config.dart';
import 'section_page_config.dart';

/// Ordered plan for one section of a document.
class SectionPlan {
  /// The `section` block's id, or `null` for an implicit (section-less) run.
  final BlockId? sectionId;

  /// Inclusive index of this section's first top-level flow block in the
  /// flattened document flow list.
  final int startIndex;

  /// Exclusive index past this section's last top-level flow block.
  final int endIndex;

  /// Ordered top-level flow block ids belonging to this section.
  final List<BlockId> blockIds;

  /// Effective page configuration for this section (resolved over doc-wide).
  final PrintLayoutConfig pageConfig;

  /// Effective column configuration for this section (resolved over default).
  final ColumnConfig columnConfig;

  /// Optional header template body id declared on this section.
  final BlockId? headerBlockId;

  /// Optional footer template body id declared on this section.
  final BlockId? footerBlockId;

  const SectionPlan({
    required this.sectionId,
    required this.startIndex,
    required this.endIndex,
    required this.blockIds,
    required this.pageConfig,
    required this.columnConfig,
    this.headerBlockId,
    this.footerBlockId,
  });

  bool get isMultiColumn => columnConfig.columnCount > 1;
}

BlockId? _coerceBlockId(Object? raw) {
  if (raw is BlockId) return raw;
  if (raw is String && raw.isNotEmpty) return BlockId(raw);
  return null;
}

/// Partition the children of [state]'s root into ordered [SectionPlan]s.
///
/// - Direct non-section children under root are grouped into implicit
///   sections (`sectionId == null`) inheriting [pageConfig] and
///   [defaultColumns].
/// - Explicit `section` container blocks open a new [SectionPlan] with their
///   own resolved [PrintLayoutConfig], [ColumnConfig], `headerBlockId`, and
///   `footerBlockId`.
/// - Always returns at least one [SectionPlan] (even for an empty document).
///
/// [pageConfig] may be either a [PrintLayoutConfig] or a state-level
/// [PageConfig].
List<SectionPlan> buildSectionPlans(
  State state,
  Object pageConfig, {
  ColumnConfig defaultColumns = defaultColumnConfig,
}) {
  final docWide = switch (pageConfig) {
    PrintLayoutConfig cfg => cfg,
    PageConfig cfg => printLayoutConfigFromPageConfig(cfg),
    _ => throw ArgumentError.value(
        pageConfig,
        'pageConfig',
        'Expected PrintLayoutConfig or PageConfig',
      ),
  };

  final root = getBlock(state, state.rootId);
  if (root == null) {
    return [
      SectionPlan(
        sectionId: null,
        startIndex: 0,
        endIndex: 0,
        blockIds: const [],
        pageConfig: docWide,
        columnConfig: defaultColumns,
      ),
    ];
  }

  final plans = <SectionPlan>[];
  var runningIndex = 0;
  var implicitIds = <BlockId>[];
  var implicitStart = 0;

  void flushImplicit() {
    if (implicitIds.isEmpty) return;
    plans.add(SectionPlan(
      sectionId: null,
      startIndex: implicitStart,
      endIndex: runningIndex,
      blockIds: List.unmodifiable(implicitIds),
      pageConfig: docWide,
      columnConfig: defaultColumns,
    ));
    implicitIds = <BlockId>[];
  }

  Iterable<Block> _directChildren(State state, Block parent) sync* {
    var curId = parent.firstChildId;
    while (curId != null) {
      final child = getBlock(state, curId);
      if (child == null) break;
      yield child;
      curId = child.nextSiblingId;
    }
  }

  for (final child in _directChildren(state, root)) {
    if (child.type == 'section') {
      flushImplicit();
      final sectionStart = runningIndex;
      final sectionBlockIds = <BlockId>[];
      for (final sectionChild in _directChildren(state, child)) {
        sectionBlockIds.add(sectionChild.id);
        runningIndex++;
      }
      final attrs = child.attrs;
      final resolvedPage = resolveSectionPageConfigFromAttrs(docWide, attrs);
      final resolvedCols = resolveColumnConfigFromAttrs(defaultColumns, attrs);
      plans.add(SectionPlan(
        sectionId: child.id,
        startIndex: sectionStart,
        endIndex: runningIndex,
        blockIds: List.unmodifiable(sectionBlockIds),
        pageConfig: resolvedPage,
        columnConfig: resolvedCols,
        headerBlockId: _coerceBlockId(attrs['headerBlockId']),
        footerBlockId: _coerceBlockId(attrs['footerBlockId']),
      ));
    } else {
      if (implicitIds.isEmpty) {
        implicitStart = runningIndex;
      }
      implicitIds.add(child.id);
      runningIndex++;
    }
  }

  flushImplicit();

  if (plans.isEmpty) {
    plans.add(SectionPlan(
      sectionId: null,
      startIndex: 0,
      endIndex: 0,
      blockIds: const [],
      pageConfig: docWide,
      columnConfig: defaultColumns,
    ));
  }

  return List.unmodifiable(plans);
}

/// Returns `true` if any section in [plans] has `columnCount > 1`.
bool hasMultiColumnSection(List<SectionPlan> plans) =>
    plans.any((p) => p.isMultiColumn);

/// Returns the [SectionPlan] owning [blockId] (either directly as a flow child
/// or as its [SectionPlan.sectionId]), or `null` if not found.
SectionPlan? sectionPlanForBlock(List<SectionPlan> plans, BlockId blockId) {
  for (final plan in plans) {
    if (plan.sectionId == blockId || plan.blockIds.contains(blockId)) {
      return plan;
    }
  }
  return null;
}

/// Returns the [SectionPlan] active at flattened flow child [index], or `null`
/// if [plans] is empty.
SectionPlan? sectionPlanAtIndex(List<SectionPlan> plans, int index) {
  if (plans.isEmpty) return null;
  for (final plan in plans) {
    if (index >= plan.startIndex && index < plan.endIndex) {
      return plan;
    }
  }
  return plans.last;
}
