library;

import '../cascade/cascade_pass.dart';
import '../components/component_registry.dart';
import '../state/block_id.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import 'render.dart';
import 'render_node.dart';

RenderNode renderCascadedState(State state, ComponentRegistry registry,
    {SuggestionView suggestionView = SuggestionView.suggesting,
    Map<BlockId, int>? pageNumbers}) {
  return cascadePass(renderState(state, registry,
          suggestionView: suggestionView, pageNumbers: pageNumbers)
      .root);
}

/// Cascade a header/footer template body without traversing the main tree.
RenderNode renderCascadedTemplateBody(
    State state, BlockId bodyRootId, ComponentRegistry registry,
    {SuggestionView suggestionView = SuggestionView.suggesting,
    Map<BlockId, int>? pageNumbers,
    int? pageNumber,
    int? pageCount,
    String? pageNumberFormat}) {
  return cascadePass(renderTemplateBody(
    state,
    bodyRootId,
    registry,
    suggestionView: suggestionView,
    pageNumbers: pageNumbers,
    pageNumber: pageNumber,
    pageCount: pageCount,
    pageNumberFormat: pageNumberFormat,
  ).root);
}

/// Incremental render + cascade of the main tree. [prev] — the previous
/// cycle's full [RenderOutput] (whose `root` is [oldRender]) — lets a
/// footnote-bearing document reuse its cached anchors + numbers (FN-8).
RenderNode renderCascadedIncremental(
    {required State state,
    required ComponentRegistry registry,
    required RenderNode? oldRender,
    required RenderNode? oldCascaded,
    RenderOutput? prev,
    Set<BlockId>? dirtyIds,
    SuggestionView suggestionView = SuggestionView.suggesting,
    Map<BlockId, int>? pageNumbers}) {
  if (dirtyIds != null && dirtyIds.isEmpty && oldCascaded != null) {
    return oldCascaded;
  }
  final next = dirtyIds != null && oldRender != null
      ? renderStateIncremental(
          state,
          registry,
          prevRoot: oldRender,
          prev: prev,
          dirtyIds: dirtyIds,
          suggestionView: suggestionView,
          pageNumbers: pageNumbers,
        ).root
      : renderState(state, registry,
              suggestionView: suggestionView, pageNumbers: pageNumbers)
          .root;
  return cascadePassIncremental(next, oldRender, oldCascaded);
}

/// One render cycle: the full [RenderOutput] (main tree, embed / template
/// bodies, footnote anchors + numbers) and its cascaded main tree.
class CascadedRenderCycle {
  final RenderOutput output;
  final RenderNode cascaded;
  const CascadedRenderCycle(this.output, this.cascaded);
}

/// Render + cascade [state] once, incrementally against the previous cycle
/// when [prev] and [dirtyIds] are known (TS layout-driver `render(document,
/// …, {prev, dirtyIds})`): unchanged subtrees are reused, the cascade reuses
/// [prevCascaded], and a footnote-bearing document reuses [prev]'s anchor
/// list + numbering when no dirty block can have changed them (FN-8 — the
/// O(N) `collectFootnoteAnchors` walk is skipped).
///
/// Falls back to a full render without [prev] / [dirtyIds], or when the
/// suggestion view changed.
CascadedRenderCycle renderCascadedCycle({
  required State state,
  required ComponentRegistry registry,
  RenderOutput? prev,
  RenderNode? prevCascaded,
  Set<BlockId>? dirtyIds,
  SuggestionView suggestionView = SuggestionView.suggesting,
  Map<BlockId, int>? pageNumbers,
}) {
  final incremental =
      prev != null && dirtyIds != null && prev.suggestionView == suggestionView;
  if (!incremental) {
    final output = renderState(state, registry,
        suggestionView: suggestionView, pageNumbers: pageNumbers);
    return CascadedRenderCycle(
        output, cascadePassIncremental(output.root, null, null));
  }
  final output = renderStateIncremental(
    state,
    registry,
    prev: prev,
    dirtyIds: dirtyIds,
    suggestionView: suggestionView,
    pageNumbers: pageNumbers,
  );
  return CascadedRenderCycle(
      output, cascadePassIncremental(output.root, prev.root, prevCascaded));
}
