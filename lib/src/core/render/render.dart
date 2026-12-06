library;

import '../cascade/attr_registry.dart';
import '../components/component_definition.dart';
import '../components/component_registry.dart';
import '../components/table_of_contents_attrs.dart';
import '../footnotes/collect_anchors.dart';
import '../footnotes/numbering.dart';
import '../footnotes/policy.dart';
import '../footnotes/types.dart';
import '../numbering/list_collector.dart';
import '../numbering/types.dart';
import '../state/attrs.dart';
import '../state/block.dart';
import '../state/block_id.dart';
import '../state/bookmarks.dart';
import '../state/break_suggestions.dart';
import '../state/comments.dart' show commentStartEmbedType, commentEndEmbedType;
import '../state/inline_content.dart';
import '../state/list_defs.dart';
import '../state/ops/insert_cross_reference.dart' hide brokenCrossReferenceText;
import '../state/ops/insert_footnote.dart' show footnoteAnchorEmbedType;
import '../footnotes/endnotes.dart' show collectEndnoteAnchors, endnoteNumbers;
import '../state/outline.dart';
import '../state/page_field.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import '../styles/author_color.dart';
import '../styles/color.dart';
import '../styles/format_counter.dart';
import '../styles/property_meta.dart';
import '../styles/style.dart';
import 'block_view.dart';
import 'collect_cross_references.dart';
import 'cross_reference_atom.dart';
import 'footnote_marker.dart';
import 'inline_render_key.dart';
import 'layout_metadata.dart';
import 'render_node.dart';
import 'resolve_cross_reference.dart';
import 'paragraph_style_render.dart';
import '../numbering/level_text.dart';
import '../state/named_styles.dart' show namedStylesOfDoc;
import 'toc_entry_subtree.dart';

class RenderOutput {
  final RenderNode root;
  final Map<BlockId, RenderNode> embedContents;
  final Map<BlockId, RenderNode> templateContents;
  final List<FootnoteAnchorRef> footnoteAnchors;
  final Map<BlockId, FootnoteNumber> footnoteNumbers;
  final OutlineSignature outlineSignature;
  final SuggestionView suggestionView;

  /// This cycle's list-item numbering (TS `RenderOutput.listCounters`): the
  /// next incremental cycle diffs against it to re-render renumbered items.
  final Map<BlockId, CounterValue> listCounters;

  const RenderOutput(
    this.root, {
    this.embedContents = const <BlockId, RenderNode>{},
    this.templateContents = const <BlockId, RenderNode>{},
    this.footnoteAnchors = emptyFootnoteAnchors,
    this.footnoteNumbers = const <BlockId, FootnoteNumber>{},
    this.outlineSignature = emptyOutlineSignature,
    this.suggestionView = SuggestionView.suggesting,
    this.listCounters = const <BlockId, CounterValue>{},
  });
}

class _RenderContext implements RenderContext {
  @override
  final State state;
  @override
  final SuggestionView suggestionView;
  final Map<BlockId, CounterValue> _counters;
  final List<FootnoteAnchorRef> _footnoteAnchors;
  final Map<BlockId, FootnoteNumber> _footnoteNumbers;
  final Map<String, BookmarkRange> _bookmarks;
  final Map<BlockId, int>? pageNumbers;
  final int? pageNumber;
  final int? pageCount;

  /// The owning section's page-number counter style: a `page-number` field
  /// without an explicit style (or the default `decimal`) renders with it.
  final String? pageNumberFormat;
  List<OutlineEntry>? _outlineCache;

  /// Endnote anchors (footnote-anchor embeds tagged `noteKind: endnote`):
  /// numbered on their own and merged into [_footnoteNumbers].
  late final List<FootnoteAnchorRef> _endnoteAnchors =
      collectEndnoteAnchors(state);

  /// Foot- and endnote anchors (the renumber checks walk both).
  List<FootnoteAnchorRef> get _noteAnchors => _endnoteAnchors.isEmpty
      ? _footnoteAnchors
      : [..._footnoteAnchors, ..._endnoteAnchors];

  /// [reusedFootnotes] — the previous cycle's anchor list + numbering map,
  /// reused verbatim when no edit could have changed them
  /// ([_footnoteAnchorsUnchanged]); otherwise the anchors are collected
  /// (one walk) and numbered.
  factory _RenderContext(
    State state,
    SuggestionView suggestionView,
    Map<BlockId, int>? pageNumbers, {
    int? pageNumber,
    int? pageCount,
    String? pageNumberFormat,
    Map<BlockId, FootnoteNumber>? footnoteNumbersOverride,
    RenderOutput? reusedFootnotes,
  }) {
    // FN-8: a footnote-free document skips the O(N_blocks) anchor walk and
    // shares the empty constants (TS `EMPTY_FOOTNOTE_ANCHORS` / `_NUMBERS`),
    // so consecutive footnote-free cycles hand out the same arrays.
    final anchors = reusedFootnotes?.footnoteAnchors ??
        (docHasFootnotes(state)
            ? List<FootnoteAnchorRef>.unmodifiable(
                collectFootnoteAnchors(state))
            : emptyFootnoteAnchors);
    final baseNumbers = footnoteNumbersOverride ??
        reusedFootnotes?.footnoteNumbers ??
        (anchors.isEmpty
            ? const <BlockId, FootnoteNumber>{}
            : Map<BlockId, FootnoteNumber>.unmodifiable(
                _computeFootnoteNumbers(state, anchors, pageNumbers)));
    // Reused numbers already carry the endnotes of the previous cycle.
    final numbers = reusedFootnotes != null
        ? baseNumbers
        : _withEndnoteNumbers(state, baseNumbers);
    return _RenderContext._(
      state,
      suggestionView,
      pageNumbers,
      anchors,
      numbers,
      pageNumber: pageNumber,
      pageCount: pageCount,
      pageNumberFormat: pageNumberFormat,
    );
  }

  _RenderContext._(
    this.state,
    this.suggestionView,
    this.pageNumbers,
    this._footnoteAnchors,
    this._footnoteNumbers, {
    this.pageNumber,
    this.pageCount,
    this.pageNumberFormat,
  })  : _counters = _buildCounters(state),
        _bookmarks = collectBookmarks(state);

  List<OutlineEntry> get outline => _outlineCache ??=
      getOutline(state, OutlineOptions(suggestionView: suggestionView));

  String? _footnoteBodySuffixCache;

  /// The list-style suffix of a footnote BODY marker: `"."` for every counter
  /// format except `symbol` (symbols are never dotted).
  String get _footnoteBodySuffix => _footnoteBodySuffixCache ??=
      documentFootnotePolicy(state).format == 'symbol' ? '' : '.';

  /// The bare formatted number (e.g. `"1"`) of the footnote whose body root is
  /// [contentBlockId] — what the inline superscript CALL marker displays.
  String? footnoteCallNumber(BlockId contentBlockId) =>
      _footnoteNumbers[contentBlockId]?.formatted;

  /// The footnote BODY marker text: the call marker's bare number plus the
  /// list-style suffix (`"1."`; symbol format stays bare, e.g. `"*"`).
  @override
  String? footnoteNumber(dynamic contentBlockId) {
    final id =
        contentBlockId is BlockId ? contentBlockId : BlockId('$contentBlockId');
    final formatted = footnoteCallNumber(id);
    return formatted == null ? null : '$formatted$_footnoteBodySuffix';
  }

  @override
  CounterValue? counterValue(String scopeKey, BlockId blockId) =>
      _counters[blockId];
}

/// [base] plus the endnote numbers of [state] (keyed by body root too).
Map<BlockId, FootnoteNumber> _withEndnoteNumbers(
    State state, Map<BlockId, FootnoteNumber> base) {
  if (!docHasFootnotes(state)) return base;
  final endnotes = endnoteNumbers(state);
  if (endnotes.isEmpty) return base;
  return Map<BlockId, FootnoteNumber>.unmodifiable({...base, ...endnotes});
}

Map<BlockId, FootnoteNumber> _computeFootnoteNumbers(
  State state,
  List<FootnoteAnchorRef> anchors,
  Map<BlockId, int>? pageByBlock,
) {
  if (anchors.isEmpty) return const <BlockId, FootnoteNumber>{};
  final docPolicy = documentFootnotePolicy(state);
  final canRestartPerPage =
      docPolicy.reset == 'restart-per-page' && pageByBlock != null;
  final policy = FootnoteNumberingPolicy(
    reset: docPolicy.reset == 'restart-per-page' && !canRestartPerPage
        ? 'continuous'
        : docPolicy.reset,
    format: docPolicy.format,
  );
  Map<BlockId, int>? pageAssignment;
  if (canRestartPerPage) {
    pageAssignment = <BlockId, int>{
      for (final a in anchors) a.contentBlockId: pageByBlock[a.blockId] ?? 0,
    };
  }
  return footnoteNumbers(anchors, policy, pageAssignment: pageAssignment);
}

Map<BlockId, CounterValue> _buildCounters(State state) {
  final defs = getListDefsForState(state);
  final counters = <String, List<int>>{};
  final result = <BlockId, CounterValue>{};
  for (final event in collectListEvents(state)) {
    final levels = counters.putIfAbsent(event.scopeKey, () => <int>[]);
    while (levels.length <= event.level) {
      levels.add(0);
    }
    if (event.breakBefore) {
      for (var i = event.level; i < levels.length; i++) {
        levels[i] = 0;
      }
    }
    final value = event.override ?? (levels[event.level] + 1);
    levels[event.level] = value;
    for (var i = event.level + 1; i < levels.length; i++) {
      levels[i] = 0;
    }
    final def = defs[event.scopeKey];
    final style = def != null && event.level < def.levels.length
        ? def.levels[event.level].style
        : 'decimal';
    // DART: a multilevel template (`1.1.`, `a)`) composes every level.
    final template = def != null && event.level < def.levels.length
        ? def.levels[event.level].text
        : null;
    result[event.blockId] = CounterValue(
      value: value,
      formatted: template != null
          ? formatListLevelText(template, levels, def!)
          : formatCounter(value, style),
      templated: template != null,
    );
  }
  return result;
}

RenderOutput renderState(
  State state,
  ComponentRegistry registry, {
  SuggestionView suggestionView = SuggestionView.suggesting,
  Map<BlockId, int>? pageNumbers,
  AttrRegistry? attrs,
  Map<BlockId, FootnoteNumber>? footnoteNumbersOverride,
}) {
  final resolvedAttrs = attrs ?? attrRegistry;
  final context = _RenderContext(
    state,
    suggestionView,
    pageNumbers,
    footnoteNumbersOverride: footnoteNumbersOverride,
  );
  final root =
      _renderBlock(state, state.rootId, registry, context, resolvedAttrs);

  final embedContents = <BlockId, RenderNode>{};
  for (final id in getEmbedContentIds(state)) {
    final block = getEmbedContent(state, id);
    if (block == null) continue;
    embedContents[id] = _renderTreeBlock(
      state,
      id,
      registry,
      context,
      getEmbedContent,
      resolvedAttrs,
    );
  }

  final templateContents = <BlockId, RenderNode>{};
  for (final id in getTemplateContentIds(state)) {
    final block = getTemplateContent(state, id);
    if (block == null) continue;
    templateContents[id] = _renderTreeBlock(
      state,
      id,
      registry,
      context,
      getTemplateContent,
      resolvedAttrs,
    );
  }

  final outlineSignature = computeOutlineSignature(state, suggestionView);

  return RenderOutput(
    root,
    embedContents: Map.unmodifiable(embedContents),
    templateContents: Map.unmodifiable(templateContents),
    footnoteAnchors: context._footnoteAnchors,
    footnoteNumbers: context._footnoteNumbers,
    outlineSignature: outlineSignature,
    suggestionView: suggestionView,
    listCounters: context._counters,
  );
}

/// Incremental render that reuses unchanged [RenderNode] subtrees from
/// [prevRoot] for every block not in the expanded invalidation set
/// (`dirtyIds ∪ ancestors(dirtyIds) ∪ descendants(dirtyIds)` plus affected TOC
/// and cross-reference host blocks).
///
/// [prev] — the previous cycle's full [RenderOutput] (its `root` is the
/// default [prevRoot]). With it, a footnote-bearing document REUSES the cached
/// footnote anchors + numbers (FN-8) when no dirty block can have changed the
/// anchor list, skipping the O(N_blocks) anchor walk and the renumber diff.
RenderOutput renderStateIncremental(
  State state,
  ComponentRegistry registry, {
  RenderNode? prevRoot,
  RenderOutput? prev,
  required Set<BlockId> dirtyIds,
  SuggestionView suggestionView = SuggestionView.suggesting,
  Map<BlockId, int>? pageNumbers,
  AttrRegistry? attrs,
  Map<BlockId, FootnoteNumber>? footnoteNumbersOverride,
}) {
  prevRoot ??= prev?.root;
  if (prevRoot == null) {
    return renderState(
      state,
      registry,
      suggestionView: suggestionView,
      pageNumbers: pageNumbers,
      attrs: attrs,
      footnoteNumbersOverride: footnoteNumbersOverride,
    );
  }

  final resolvedAttrs = attrs ?? attrRegistry;
  // Page-dependent numbering (restart-per-page with a page map) can shift
  // without any anchor change, so it is never reused.
  final reuseFootnotes = prev != null &&
      pageNumbers == null &&
      _footnoteAnchorsUnchanged(state, dirtyIds, prev);
  final context = _RenderContext(
    state,
    suggestionView,
    pageNumbers,
    footnoteNumbersOverride: footnoteNumbersOverride,
    reusedFootnotes: reuseFootnotes ? prev : null,
  );

  final prevByKey = <String, RenderNode>{};
  _indexRenderNodesByKey(prevRoot, prevByKey);
  // Side-tree bodies are reused from [prev] (TS `render-incremental.ts`) only
  // when it was built under the same view; a dirty body re-renders reusing
  // its unchanged children, so its prev trees join the key index too (a
  // body ROOT never clobbers an in-body occurrence of the same key).
  final prevBodies =
      prev != null && prev.suggestionView == suggestionView ? prev : null;
  if (prevBodies != null) {
    for (final body in prevBodies.embedContents.values) {
      _indexBodyRenderNodesByKey(body, prevByKey);
    }
    for (final body in prevBodies.templateContents.values) {
      _indexBodyRenderNodesByKey(body, prevByKey);
    }
  }
  // TOC outline (TS `outlineMightHaveChanged`): reuse the cached signature
  // unless a dirty block is (now) or was (in prev's outline) a heading, or no
  // longer resolves. Without a comparable prev signature, recompute.
  final prevOutline = prevBodies?.outlineSignature;
  final prevOutlineIds = {
    for (final e in prevOutline?.signature ?? const <OutlineSigEntry>[])
      e.blockId
  };
  final outlineChanged = prevOutline == null ||
      dirtyIds.any((id) {
        if (prevOutlineIds.contains(id)) return true;
        final block = getBlock(state, id);
        return block == null || block.type == 'heading';
      });
  final outlineSignature = outlineChanged
      ? computeOutlineSignature(state, suggestionView)
      : prevOutline;
  final invalidated = _expandInvalidatedBlocks(state, dirtyIds, suggestionView,
      outlineSignature: outlineSignature,
      prevOutlineSignature: prevOutline,
      outlineChanged: outlineChanged,
      context: context,
      prevByKey: prevByKey,
      // Reused anchors (and no override) ⇒ identical numbers ⇒ no call
      // marker can be stale: the renumber diff is skipped.
      checkFootnoteRenumber: !reuseFootnotes || footnoteNumbersOverride != null,
      prevListCounters: prev?.listCounters);

  final root = _renderTreeBlockIncremental(
    state,
    state.rootId,
    registry,
    context,
    getBlock,
    resolvedAttrs,
    invalidated,
    prevByKey,
  );

  // A footnote BODY root bakes its number as a leading marker: invalidate
  // every body whose number changed (TS adds `anchor.contentBlockId` in the
  // renumber pass). A dirty root (document-level policy) re-renders them all.
  if (prevBodies != null) {
    final rootDirty = dirtyIds.contains(state.rootId);
    for (final anchor in context._noteAnchors) {
      final id = anchor.contentBlockId;
      if (rootDirty ||
          prevBodies.footnoteNumbers[id]?.formatted !=
              context.footnoteCallNumber(id)) {
        invalidated.add(id);
      }
    }
  }

  // Embed / template contents: reuse prev's RenderNode unless the body root
  // is invalidated or the body is new (no prev entry).
  RenderNode renderBody(BlockId id, Block? Function(State, BlockId) readBlock) {
    if (prevBodies == null) {
      return _renderTreeBlock(
          state, id, registry, context, readBlock, resolvedAttrs);
    }
    return _renderTreeBlockIncremental(state, id, registry, context, readBlock,
        resolvedAttrs, invalidated, prevByKey);
  }

  final embedContents = <BlockId, RenderNode>{};
  for (final id in getEmbedContentIds(state)) {
    final cached = prevBodies?.embedContents[id];
    if (cached != null && !invalidated.contains(id)) {
      embedContents[id] = cached;
      continue;
    }
    final block = getEmbedContent(state, id);
    if (block == null) continue;
    embedContents[id] = renderBody(id, getEmbedContent);
  }

  final templateContents = <BlockId, RenderNode>{};
  for (final id in getTemplateContentIds(state)) {
    final cached = prevBodies?.templateContents[id];
    if (cached != null && !invalidated.contains(id)) {
      templateContents[id] = cached;
      continue;
    }
    final block = getTemplateContent(state, id);
    if (block == null) continue;
    templateContents[id] = renderBody(id, getTemplateContent);
  }

  return RenderOutput(
    root,
    embedContents: Map.unmodifiable(embedContents),
    templateContents: Map.unmodifiable(templateContents),
    footnoteAnchors: context._footnoteAnchors,
    footnoteNumbers: context._footnoteNumbers,
    outlineSignature: outlineSignature,
    suggestionView: suggestionView,
    listCounters: context._counters,
  );
}

/// Whether the previous cycle's cached footnote anchors (and so its
/// numbering) are still exact for this incremental cycle (port of
/// `footnoteAnchorsUnchanged`, `render-footnotes.ts`).
///
/// Reuse requires that [prev] cached anchors, that the policy-bearing root is
/// not dirty, and that no dirty block carries a footnote anchor in the new
/// state OR carried one in the previous cycle (its host is in
/// `prev.footnoteAnchors`), nor is a `section` (a section change can rescope
/// an anchor). The Dart incremental render has no previous document, so a
/// dirty main-tree id that no longer resolves (a removed block) conservatively
/// forces a re-walk.
bool _footnoteAnchorsUnchanged(
    State state, Set<BlockId> dirtyIds, RenderOutput prev) {
  if (prev.footnoteAnchors.isEmpty || !docHasFootnotes(state)) return false;
  if (dirtyIds.contains(state.rootId)) return false;
  final prevHosts = {for (final a in prev.footnoteAnchors) a.blockId};
  for (final id in dirtyIds) {
    if (prevHosts.contains(id)) return false;
    final resolved = resolveBlock(state, id);
    if (resolved == null) return false;
    if (resolved.kind != ResolvedBlockKind.main) continue;
    final block = resolved.block;
    if (block.type == 'section' || _blockHasFootnoteAnchor(block)) {
      return false;
    }
  }
  return true;
}

/// True if [block] carries a footnote-anchor embed.
bool _blockHasFootnoteAnchor(Block block) {
  final content = block.inlineContent;
  if (content == null) return false;
  for (final item in content.items) {
    if (item is EmbedItem && item.embedType == footnoteAnchorEmbedType) {
      return true;
    }
  }
  return false;
}

Set<BlockId> _expandInvalidatedBlocks(
  State state,
  Set<BlockId> dirtyIds,
  SuggestionView suggestionView, {
  required OutlineSignature outlineSignature,
  OutlineSignature? prevOutlineSignature,
  required bool outlineChanged,
  _RenderContext? context,
  Map<String, RenderNode>? prevByKey,
  bool checkFootnoteRenumber = true,
  Map<BlockId, CounterValue>? prevListCounters,
}) {
  final invalidated = <BlockId>{};

  void addWithAncestors(BlockId id) {
    if (!invalidated.add(id)) return;
    var cursor = id;
    while (true) {
      final resolved = resolveBlock(state, cursor);
      final parentId = resolved?.block.parentId;
      if (parentId == null || !invalidated.add(parentId)) break;
      cursor = parentId;
    }
  }

  void addDescendants(BlockId id) {
    final block = resolveBlock(state, id)?.block;
    if (block == null) return;
    var childId = block.firstChildId;
    while (childId != null) {
      if (invalidated.add(childId)) {
        addDescendants(childId);
      }
      childId = resolveBlock(state, childId)?.block.nextSiblingId;
    }
  }

  for (final id in dirtyIds) {
    addWithAncestors(id);
    addDescendants(id);
  }

  // TOC outline invalidation (TS `render-incremental.ts`): a TOC derives its
  // entries from headings it does not own, so when the outline actually
  // changed (not merely a format-only heading edit) every TOC re-derives.
  if (outlineChanged &&
      outlineSignature.tocAnchorIds.isNotEmpty &&
      (prevOutlineSignature == null ||
          !outlineSignaturesEqual(outlineSignature, prevOutlineSignature))) {
    for (final tocId in outlineSignature.tocAnchorIds) {
      addWithAncestors(tocId);
    }
  }

  // List renumber diff (TS `listCounterRenumberedBlocks`): an edit that
  // shifts a FOLLOWING item's number (insert / delete / reorder / restart)
  // leaves that item out of dirtyIds, so it would be reused with a stale
  // marker. Diff this cycle's counters against the previous cycle's. Runs
  // before the cross-reference expansion so a number-mode field whose target
  // renumbered re-renders too.
  if (context != null && prevListCounters != null) {
    final now = context._counters;
    for (final e in now.entries) {
      final p = prevListCounters[e.key];
      if (p == null ||
          p.value != e.value.value ||
          p.formatted != e.value.formatted) {
        addWithAncestors(e.key);
      }
    }
    for (final id in prevListCounters.keys) {
      if (!now.containsKey(id)) addWithAncestors(id);
    }
  }

  // Invalidate cross-reference host blocks whose target/bookmark was dirty.
  final xrefIndex = buildCrossReferenceIndex(state);
  if (xrefIndex.isNotEmpty) {
    for (final id in List<BlockId>.of(invalidated)) {
      final hosts = xrefIndex[id];
      if (hosts == null) continue;
      for (final host in hosts) {
        addWithAncestors(host);
      }
    }
  }

  // A bookmark's PAIRING changes when a block holding one of its markers is
  // edited or moved (e.g. its end moved before its start breaks it): every
  // field naming that bookmark is stale although neither the host nor a
  // covered block need be dirty (TS `updateCrossReferenceIndex` stale hosts).
  // Without a previous document, a dirty block that no longer resolves (a
  // removal) may have carried a marker: conservatively refresh every field.
  final bookmarkHosts = buildBookmarkCrossReferenceIndex(state).hosts;
  if (bookmarkHosts.isNotEmpty) {
    final stale = <String>{};
    var refreshAll = false;
    for (final id in dirtyIds) {
      if (resolveBlock(state, id) == null) refreshAll = true;
    }
    for (final id in List<BlockId>.of(invalidated)) {
      final content = resolveBlock(state, id)?.block.inlineContent;
      if (content == null) continue;
      for (final item in content.items) {
        if (item is EmbedItem &&
            (item.embedType == bookmarkStartEmbedType ||
                item.embedType == bookmarkEndEmbedType)) {
          final bid = item.properties['bookmarkId'];
          if (bid is String) stale.add(bid);
        }
      }
    }
    for (final e in bookmarkHosts.entries) {
      if (!refreshAll && !stale.contains(e.key)) continue;
      for (final host in e.value) {
        addWithAncestors(host);
      }
    }
  }

  // The index above is built from the CURRENT state, so it no longer maps a
  // host whose bookmark was just destroyed (e.g. the bookmarked text was
  // deleted) — that host would keep its stale cached text instead of turning
  // into the broken-reference text. The previous render's atoms still carry
  // the target they resolved against (`metadata.targetId`), so invalidate the
  // host of every cached atom whose old target is invalidated (TS gets the
  // same effect from `updateCrossReferenceIndex`'s stale hosts).
  if (prevByKey != null) {
    for (final node in prevByKey.values) {
      if (node is! ElementBox) continue;
      final metadata = node.metadata;
      if (metadata?.embedType != crossReferenceEmbedType) continue;
      final target = metadata!.targetId;
      if (target == null || !invalidated.contains(BlockId(target))) continue;
      final sep = node.key.lastIndexOf(inlineKeySeparator);
      if (sep <= 0) continue; // e.g. TOC page atoms (`<toc>/toc/<i>`)
      addWithAncestors(BlockId(node.key.substring(0, sep)));
    }
  }

  // Invalidate footnote-anchor host blocks whose call-marker number changed
  // (e.g. a footnote inserted BEFORE them renumbers every downstream anchor,
  // but the op only dirties the edited block). Without this the cached
  // marker RenderNode would show a stale number. The previous number is read
  // back from the cached marker itself, so no previous numbering map is
  // needed; footnote-free documents skip the check entirely.
  if (checkFootnoteRenumber && context != null && prevByKey != null) {
    for (final anchor in context._noteAnchors) {
      if (invalidated.contains(anchor.blockId)) continue;
      final host = prevByKey[anchor.blockId.value];
      final before =
          host == null ? null : _cachedFootnoteMarkerText(host, anchor);
      final now = context.footnoteCallNumber(anchor.contentBlockId) ??
          footnoteMarkerMissingText;
      if (before != now) addWithAncestors(anchor.blockId);
    }
  }

  return invalidated;
}

/// The marker text of the footnote call marker for [anchor] inside the cached
/// host-block render [host], or `null` when no such marker exists.
String? _cachedFootnoteMarkerText(RenderNode host, FootnoteAnchorRef anchor) {
  if (host is! ElementBox) return null;
  final metadata = host.metadata;
  if (metadata?.embedType == footnoteAnchorEmbedType &&
      metadata?.contentBlockId == anchor.contentBlockId.value) {
    for (final text in host.children) {
      if (text is TextBox) return text.text;
    }
    return null;
  }
  for (final child in host.children) {
    final found = _cachedFootnoteMarkerText(child, anchor);
    if (found != null) return found;
  }
  return null;
}

/// Index a prev side-tree body: its ROOT only fills an absent key (it must
/// not clobber an in-body occurrence indexed from another tree), its
/// descendants always overwrite (TS `indexRenderNodesByKey`).
void _indexBodyRenderNodesByKey(RenderNode body, Map<String, RenderNode> out) {
  out.putIfAbsent(body.key, () => body);
  if (body is ElementBox) {
    for (final child in body.children) {
      _indexRenderNodesByKey(child, out);
    }
  }
}

void _indexRenderNodesByKey(RenderNode node, Map<String, RenderNode> out) {
  out[node.key] = node;
  if (node is ElementBox) {
    for (final child in node.children) {
      _indexRenderNodesByKey(child, out);
    }
  }
}

/// Render a footnote body rooted in `embedContents`.
///
/// Footnote bodies are intentionally outside the main document traversal, so
/// callers that lay out footnotes can render them with the same component and
/// style context without accidentally including other embed trees.
RenderOutput renderFootnoteBody(
    State state, BlockId bodyRootId, ComponentRegistry registry,
    {SuggestionView suggestionView = SuggestionView.suggesting,
    AttrRegistry? attrs}) {
  final context = _RenderContext(state, suggestionView, null);
  return RenderOutput(
    _renderTreeBlock(state, bodyRootId, registry, context, getEmbedContent,
        attrs ?? attrRegistry),
    suggestionView: suggestionView,
  );
}

/// Render a header/footer body rooted in `templateContents`.
///
/// The layout producer can reuse this output for either named PageBox slot;
/// keeping the tree traversal separate prevents template blocks from leaking
/// into the main document body.
RenderOutput renderTemplateBody(
    State state, BlockId bodyRootId, ComponentRegistry registry,
    {SuggestionView suggestionView = SuggestionView.suggesting,
    Map<BlockId, int>? pageNumbers,
    int? pageNumber,
    int? pageCount,
    String? pageNumberFormat,
    AttrRegistry? attrs}) {
  final context = _RenderContext(state, suggestionView, pageNumbers,
      pageNumber: pageNumber,
      pageCount: pageCount,
      pageNumberFormat: pageNumberFormat);
  return RenderOutput(
    _renderTreeBlock(state, bodyRootId, registry, context, getTemplateContent,
        attrs ?? attrRegistry),
    suggestionView: suggestionView,
  );
}

/// Renders one embed-content body (a foot/endnote `footnote-body` root from
/// `State.embedContents`) as a standalone tree — the editable note surfaces
/// of the digital Word shell. Mirrors [renderTemplateBody].
RenderOutput renderEmbedBody(
    State state, BlockId bodyRootId, ComponentRegistry registry,
    {SuggestionView suggestionView = SuggestionView.suggesting,
    AttrRegistry? attrs}) {
  final context = _RenderContext(state, suggestionView, null);
  return RenderOutput(
    _renderTreeBlock(state, bodyRootId, registry, context, getEmbedContent,
        attrs ?? attrRegistry),
    suggestionView: suggestionView,
  );
}

RenderNode _renderBlock(State state, dynamic id, ComponentRegistry registry,
    _RenderContext context, AttrRegistry attrs) {
  return _renderTreeBlock(state, id, registry, context, getBlock, attrs);
}

RenderNode _renderTreeBlock(
    State state,
    dynamic id,
    ComponentRegistry registry,
    _RenderContext context,
    Block? Function(State, BlockId) readBlock,
    AttrRegistry attrs) {
  return _renderTreeBlockImpl(
      state, id as BlockId, registry, context, readBlock, attrs, null, null);
}

RenderNode _renderTreeBlockIncremental(
    State state,
    BlockId id,
    ComponentRegistry registry,
    _RenderContext context,
    Block? Function(State, BlockId) readBlock,
    AttrRegistry attrs,
    Set<BlockId> invalidated,
    Map<String, RenderNode> prevByKey) {
  return _renderTreeBlockImpl(
      state, id, registry, context, readBlock, attrs, invalidated, prevByKey);
}

RenderNode _renderTreeBlockImpl(
    State state,
    BlockId id,
    ComponentRegistry registry,
    _RenderContext context,
    Block? Function(State, BlockId) readBlock,
    AttrRegistry attrs,
    Set<BlockId>? invalidated,
    Map<String, RenderNode>? prevByKey) {
  if (invalidated != null && prevByKey != null && !invalidated.contains(id)) {
    final cached = prevByKey[id.value];
    if (cached != null) return cached;
  }

  final block = readBlock(state, id);
  if (block == null) throw StateError('render: block "$id" not found');
  // Named styles (paragraph / character) cascade under direct formatting.
  final namedStyles = namedStylesOfDoc(state.doc);
  final viewAttrs = paragraphViewAttrs(namedStyles, block);
  final definition = registry.get(block.type);
  if (definition == null) {
    throw StateError('render: unknown block type "${block.type}"');
  }
  final children = <RenderNode>[];
  if (block.firstChildId != null) {
    var child = readBlock(state, block.firstChildId!);
    while (child != null) {
      children.add(_renderTreeBlockImpl(state, child.id, registry, context,
          readBlock, attrs, invalidated, prevByKey));
      child = child.nextSiblingId == null
          ? null
          : readBlock(state, child.nextSiblingId!);
    }
  }
  if (block.inlineContent != null) {
    for (var index = 0; index < block.inlineContent!.items.length; index++) {
      final item = block.inlineContent!.items[index];
      if (!itemVisibleInView(item, context.suggestionView)) continue;
      final itemStyle = _resolveSuggestionStyle(
          item.attrs,
          attrs.applyAll(runViewAttrs(namedStyles, item.attrs)),
          state,
          attrs,
          context.suggestionView);
      if (item is TextItem) {
        final rawLink = item.attrs['link'];
        final marks = _collectMarkDom(item.attrs, attrs);
        children.add(createTextBox(
          '${block.id.value}/inline/$index',
          itemStyle,
          item.text,
          rawLink is String ? rawLink : null,
          marks,
        ));
      } else if (item is EmbedItem &&
          item.embedType == footnoteAnchorEmbedType) {
        // A footnote-anchor embed renders as the superscript call marker (a
        // small, raised number). Its number comes from the numbering map,
        // keyed by the anchor's `properties.contentBlockId`. The marker is
        // still ONE inline-block = exactly one cursor stop, so the
        // state-model offset accounting is unchanged from a plain embed.
        final contentBlockId = item.properties['contentBlockId'];
        children.add(buildFootnoteMarker(
          '${block.id.value}/inline/$index',
          itemStyle,
          contentBlockId is String
              ? context.footnoteCallNumber(BlockId(contentBlockId))
              : null,
          LayoutBoxMetadata(
              embedType: item.embedType, contentBlockId: contentBlockId),
        ));
      } else if (item is EmbedItem &&
          item.embedType == crossReferenceEmbedType) {
        // A cross-reference field renders its RESOLVED string as ONE
        // inline-block atom (one IFC token = one cursor stop), never as a
        // bare multi-character TextBox — see [buildCrossReferenceAtom].
        children.add(context.crossReferenceAtom(
            '${block.id.value}/inline/$index', itemStyle, item));
      } else if (item is EmbedItem &&
          (item.embedType == commentStartEmbedType ||
              item.embedType == commentEndEmbedType)) {
        // A comment-range marker is a ZERO-WIDTH inline-block atom: one IFC
        // token (its 1-unit state offset), no glyph (TS `expandInlineItems`).
        children.add(buildCommentMarkerAtom('${block.id.value}/inline/$index',
            itemStyle, LayoutBoxMetadata(embedType: item.embedType)));
      } else if (item is EmbedItem && item.embedType == pageFieldEmbedType) {
        // A page-number / page-count field is ONE inline-block atom (one IFC
        // token = one cursor stop), like the cross-reference — never a bare
        // multi-character TextBox. See [_RenderContext.pageFieldAtom].
        children.add(context.pageFieldAtom(
            '${block.id.value}/inline/$index', itemStyle, item));
      } else if (item is EmbedItem) {
        children.add(createElementBox(
            '${block.id.value}/inline/$index',
            itemStyle,
            const [],
            LayoutBoxMetadata(
                image: _inlineImageMetadata(item),
                embedType: item.embedType,
                fieldKind: item.properties['fieldKind'] as String?,
                numberStyle: item.properties['numberStyle'] as String?,
                refMode: item.properties['refMode'] as String?,
                targetId: item.properties['targetId'] as String?,
                bookmarkId: item.properties['bookmarkId'] as String?)));
      }
    }
  }
  // DART: the TS empty-paragraph strut sentinel, emitted only when the ¶
  // carries character props (`markAttrs`): Word / GDocs lay an empty
  // paragraph's line out with the paragraph mark's formatting.
  final strutMarkAttrs = block.markAttrs;
  if (children.isEmpty &&
      block.inlineContent != null &&
      block.inlineContent!.items.isEmpty &&
      strutMarkAttrs != null &&
      strutMarkAttrs.isNotEmpty) {
    children.add(createTextBox(
        inlineRenderKey(block.id, 0), attrs.applyAll(strutMarkAttrs), ''));
  }
  final viewStyle = initialComputedStyle;
  RenderNode rendered;
  if (definition is ContainerComponentDefinition) {
    rendered = definition.render(
        ContainerBlockView(
            id: block.id,
            type: block.type,
            attrs: block.attrs,
            computedStyle: viewStyle),
        context,
        children);
  } else if (definition is LeafComponentDefinition) {
    rendered = definition.render(
        LeafBlockView(
            id: block.id,
            type: block.type,
            attrs: viewAttrs,
            computedStyle: viewStyle,
            inlineContent: block.inlineContent ?? InlineContent.empty),
        context,
        children);
  } else {
    throw StateError('render: unsupported component definition');
  }
  rendered =
      withParagraphFormatting(rendered, namedStyles, block, viewAttrs, attrs);

  // The list marker's character style comes from the ¶'s `markAttrs` (Word
  // formats the number with the paragraph mark's rPr — TS `withMarkerStyle`).
  final markAttrs = block.markAttrs;
  if (rendered is ElementBox &&
      markAttrs != null &&
      markAttrs.isNotEmpty &&
      rendered.metadata?.list != null) {
    final list = rendered.metadata!.list!;
    rendered = ElementBox(
      key: rendered.key,
      style: rendered.style,
      children: rendered.children,
      computedStyle: rendered.computedStyle,
      metadata: rendered.metadata!.withList(ListMetadata(
        level: list.level,
        listId: list.listId,
        ordered: list.ordered,
        markerStyle: attrs.applyAll(
            markAttrs, CascadeContext(parentStyle: rendered.style)),
      )),
    );
  }

  // A tracked ¶ rides on the text block's own box as `endMark` metadata (no
  // IFC token, no offset) — only in the literal "suggesting" view (TS
  // `withBoundaryMetadata`).
  if (rendered is ElementBox &&
      context.suggestionView == SuggestionView.suggesting &&
      definition is LeafComponentDefinition &&
      definition.leafShape != 'atomic') {
    final endMark = _boundaryMarkMetadata(state, block.id);
    if (endMark != null) {
      rendered = ElementBox(
        key: rendered.key,
        style: rendered.style,
        children: rendered.children,
        computedStyle: rendered.computedStyle,
        metadata: (rendered.metadata ?? const LayoutBoxMetadata())
            .withEndMark(endMark),
      );
    }
  }

  // Synthesize live TOC entries for table-of-contents blocks.
  if (block.type == 'table-of-contents' ||
      (rendered is ElementBox && rendered.metadata?.tableOfContents == true)) {
    final tocAttrs = TocAttrs(
      levels: tocLevelsFromAttrs(block.attrs['levels']),
      leader: tocLeaderFromAttrs(block.attrs['leader']),
      showPageNumbers:
          tocShowPageNumbersFromAttrs(block.attrs['showPageNumbers']),
      indentStep: tocIndentStepFromAttrs(block.attrs['indentStep']),
    );
    final entries = buildTocEntrySubtree(context.outline, tocAttrs, block.id);
    return createElementBox(
      block.id.value,
      const Style(display: Display.block),
      entries,
      const LayoutBoxMetadata(tableOfContents: true),
    );
  }

  return rendered;
}

List<MarkDom>? _collectMarkDom(
  Map<String, dynamic> itemAttrs,
  AttrRegistry registry,
) {
  if (itemAttrs.isEmpty) return null;
  List<MarkDom>? out;
  for (final entry in itemAttrs.entries) {
    final toDom = registry.get(entry.key)?.mark?.toDom;
    if (toDom == null) continue;
    (out ??= <MarkDom>[]).add(toDom(entry.value));
  }
  return out;
}

ImageMetadata? _inlineImageMetadata(EmbedItem item) {
  if (item.embedType != inlineImageEmbedType) return null;
  final src = item.properties['src'];
  final width = item.properties['width'];
  final height = item.properties['height'];
  if (src is! String || width is! num || height is! num) return null;
  final alt = item.properties['alt'];
  return ImageMetadata(
      src: src,
      width: width.toDouble(),
      height: height.toDouble(),
      alt: alt is String ? alt : null);
}

extension on _RenderContext {
  /// The page-field atom for [item] (TS `expandInlineItems`'
  /// `PAGE_FIELD_EMBED_TYPE` branch): one `display: inline-block`
  /// [ElementBox] holding one [TextBox], with `embedType`/`fieldKind`/
  /// `numberStyle` metadata for the layout field passes.
  ///
  /// The page's value depends on pagination. Without a concrete
  /// [pageNumber]/[pageCount] (the TS shape) the atom shows the
  /// [pageFieldReservedGlyphs] `0` placeholder, bound late after pagination
  /// (`substituteLayoutFields` / `substituteFieldRuns`). With both (a
  /// per-page template render) the value is resolved right away — the same
  /// early binding the digital pipeline uses for page-mode cross-references.
  /// A malformed `fieldKind` falls back to `page-number`, a malformed
  /// `numberStyle` to `decimal`.
  ElementBox pageFieldAtom(String key, Style itemStyle, EmbedItem item) {
    final rawKind = item.properties['fieldKind'];
    final fieldKind =
        isPageFieldKind(rawKind) ? rawKind as String : 'page-number';
    final rawStyle = item.properties['numberStyle'];
    var numberStyle =
        isPageFieldNumberStyle(rawStyle) ? rawStyle as String : 'decimal';
    // Word: a PAGE field without a format switch follows the section's
    // page-number format (`pageNumberFormat`).
    final sectionFormat = pageNumberFormat;
    if (fieldKind == 'page-number' &&
        numberStyle == 'decimal' &&
        sectionFormat != null &&
        isPageFieldNumberStyle(sectionFormat)) {
      numberStyle = sectionFormat;
    }
    final text = pageNumber == null || pageCount == null
        ? '0' * pageFieldReservedGlyphs
        : resolvePageFieldText(
            fieldKind: fieldKind,
            pageNumber: pageNumber!,
            pageCount: pageCount!,
            numberStyle: numberStyle);
    return buildCrossReferenceAtom(
      key,
      itemStyle,
      text,
      LayoutBoxMetadata(
        embedType: pageFieldEmbedType,
        fieldKind: fieldKind,
        numberStyle: numberStyle,
      ),
    );
  }

  /// The cross-reference field atom for [item] (TS `expandInlineItems`'
  /// `CROSS_REFERENCE_EMBED_TYPE` branch).
  ///
  /// The field targets a bookmark: `targetId` stamped on the atom is the
  /// paragraph holding the bookmark START (falling back to the legacy
  /// `properties.targetId` exactly when [resolveCrossReference] does), `null`
  /// when the reference is broken.
  ///
  /// - `"page"` mode is LAYOUT-dependent. Without a [pageNumbers] map (the
  ///   print pipeline) it renders the page-field PLACEHOLDER of
  ///   [pageFieldReservedGlyphs] `0`s and carries `refMode`/`targetId`/
  ///   `numberStyle` metadata for late binding at materialize. With a
  ///   [pageNumbers] map (the digital pipeline's early binding) it resolves
  ///   the page right away, formatted with the field's `numberStyle`.
  /// - `"number"`/`"text"` resolve at render time; any other / missing mode,
  ///   or a reference with no resolvable target, renders
  ///   [brokenCrossReferenceText].
  ElementBox crossReferenceAtom(String key, Style itemStyle, EmbedItem item) {
    final props = item.properties;
    final mode = props['refMode'];
    final rawBookmarkId = props['bookmarkId'];
    final rawTargetId = props['targetId'];
    final bookmarkId = rawBookmarkId is String ? rawBookmarkId : null;
    final legacyTarget = rawTargetId is String ? BlockId(rawTargetId) : null;
    final range = bookmarkId == null ? null : _bookmarks[bookmarkId];
    // TS: a field targets a bookmark — once the bookmark is gone the
    // reference is broken. The legacy `targetId` is honoured only for a
    // field that carries no `bookmarkId` (a pre-bookmark field).
    final targetId = bookmarkId != null ? range?.start.blockId : legacyTarget;

    String resolve(String refMode, [String numberStyle = 'decimal']) {
      if (targetId == null) return brokenCrossReferenceText;
      return resolveCrossReference(
        state,
        _counters,
        CrossReferenceProps(
          bookmarkId: bookmarkId,
          targetId: bookmarkId == null ? legacyTarget : null,
          range: range,
          refMode: refMode,
          numberStyle: numberStyle,
        ),
        view: suggestionView,
        pageNumbers: pageNumbers,
        bookmarks: _bookmarks,
      );
    }

    if (mode == 'page') {
      final rawStyle = props['numberStyle'];
      final numberStyle =
          isPageFieldNumberStyle(rawStyle) ? rawStyle as String : 'decimal';
      return buildCrossReferenceAtom(
        key,
        itemStyle,
        pageNumbers == null
            ? '0' * pageFieldReservedGlyphs
            : resolve('page', numberStyle),
        LayoutBoxMetadata(
          embedType: item.embedType,
          refMode: 'page',
          targetId: targetId?.value,
          bookmarkId: bookmarkId,
          numberStyle: numberStyle,
        ),
      );
    }
    return buildCrossReferenceAtom(
      key,
      itemStyle,
      mode == 'number' || mode == 'text'
          ? resolve(mode as String)
          : brokenCrossReferenceText,
      LayoutBoxMetadata(
        embedType: item.embedType,
        targetId: targetId?.value,
        bookmarkId: bookmarkId,
      ),
    );
  }
}

/// Change-tracking: the final style of a text run (or visible embed) carrying
/// suggestion tags (TS `resolveSuggestionStyle`, `render-core.ts`). A run with
/// no suggestion dimension returns [baseStyle] unchanged. Otherwise:
/// insertion → author color + underline; deletion → author color +
/// lineThrough; formatting → the pending proposals composited over the live
/// attrs plus the newest author's color + underline indicator. Preview views
/// drop the decoration; `finalView` applies the proposals for real.
Style _resolveSuggestionStyle(
  ReadonlyAttrs attrs,
  Style baseStyle,
  State state,
  AttrRegistry registry,
  SuggestionView view,
) {
  final insertionId = attrs[insertionSuggestionAttr];
  final deletionId = attrs[deletionSuggestionAttr];
  SuggestionRecord? read(SuggestionId id) =>
      readSuggestionRecord(state.doc, id);
  final pending = pendingFormattingSuggestions(attrs, read);
  if (insertionId is! String && deletionId is! String && pending.isEmpty) {
    return baseStyle;
  }

  Style composite() {
    if (pending.isEmpty) return baseStyle;
    final byId = {for (final p in pending) p.record.id: p.record};
    final finalAttrs = resolveFormattingSuggestionTags(
        attrs, (_) => 'accept', (id) => byId[id]);
    return registry.applyAll(finalAttrs);
  }

  if (view != SuggestionView.suggesting) {
    return view == SuggestionView.finalView ? composite() : baseStyle;
  }

  // Author tint preference: insertion → deletion → newest formatting.
  Color? authorColor;
  for (final id in [insertionId, deletionId]) {
    if (id is! String) continue;
    final record = read(SuggestionId(id));
    if (record != null) {
      authorColor = authorColorOf(record.author);
      break;
    }
  }
  if (authorColor == null && pending.isNotEmpty) {
    authorColor = authorColorOf(pending.last.record.author);
  }
  final wantUnderline = insertionId is String || pending.isNotEmpty;
  final wantLineThrough = deletionId is String;
  return composite().overlay(Style(
    color: authorColor,
    underline: wantUnderline ? true : null,
    lineThrough: wantLineThrough ? true : null,
  ));
}

/// The tracked ¶ metadata of text block [blockId] — kind, the author color of
/// its first suggestion (null when that record is gone) and its suggestion ids
/// — or null when it has no live tracked ¶ (TS `markMetadata(endMarkOf(...))`).
BoundaryMarkMetadata? _boundaryMarkMetadata(State state, BlockId blockId) {
  final mark = endMarkOf(state, blockId);
  if (mark == null) return null;
  final first = mark.suggestionIds.isEmpty ? null : mark.suggestionIds.first;
  final record = first == null ? null : readSuggestionRecord(state.doc, first);
  return BoundaryMarkMetadata(
    kind: switch (mark.kind) {
      BoundaryMarkKind.split => 'split',
      BoundaryMarkKind.join => 'join',
      BoundaryMarkKind.splitAndJoin => 'split+join',
      BoundaryMarkKind.sectionJoin => 'section-join',
      BoundaryMarkKind.sectionInsert => 'section-insert',
      BoundaryMarkKind.sectionInsertAndSectionJoin =>
        'section-insert+section-join',
    },
    color: record == null ? null : authorColorOf(record.author),
    suggestionIds:
        List<String>.unmodifiable(mark.suggestionIds.map((id) => id.value)),
  );
}
