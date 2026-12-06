/// Headless print editor controller bridging mutable [Editor], incremental
/// [LayoutDriver] / [VirtualLayoutTree], [FindSession], [DecorationLayers],
/// [AnchorSet], [MappingLog], [PaintCache], keyboard navigation, and
/// end-to-end PDF 1.7 export.
library;

import 'layout/page_features.dart' show usesSectionLayout;
import 'dart:typed_data';

import '../../pdf/index.dart' as pdf;
import '../accessibility/accessibility.dart';
import '../decorations/builtin_highlights.dart';
import '../decorations/decoration_layers.dart';
import '../decorations/decorations.dart';
import '../editor/anchors.dart';
import '../editor/editor.dart';
import '../editor/editor_action.dart';
import '../editor/find_session.dart';
import '../editor/mapping_log.dart';
import '../editor/proposals.dart';
import '../state/block_position.dart';
import '../state/find_matches.dart';
import '../state/position_mapping.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import '../styles/computed_style.dart';
import '../styles/writing_mode.dart';
import 'cursor/cursor_position.dart';
import 'cursor/hit_test.dart';
import 'cursor/position_from_pixel.dart';
import 'decoration_overlay_model.dart';
import 'layout/layout_box.dart';
import 'layout/layout_driver.dart';
import 'layout/page_box.dart';
import 'layout/pdf_outline.dart' as print_outline;
import 'layout/resolve_goto_destination.dart';
import 'layout/virtual_layout_tree.dart';
import 'nav/nav_intent.dart';
import 'page_slots.dart';
import 'page_slots.dart' as slots;
import 'paint_cache.dart';

typedef PrintControllerListener = void Function();

/// Headless controller for print-paginated editing, decoration/anchor tracking,
/// find/replace, keyboard navigation, and PDF export.
class PrintEditorController {
  Editor _editor;
  final LayoutDriver _layoutDriver;
  late VirtualLayoutTree _virtualTree;
  final FindSession _findSession = createFindSession();
  final DecorationLayers _decorations = createDecorationLayers();
  final AnchorSet _anchors = createAnchorSet();
  final MappingLog _mappingLog = createMappingLog();
  final PaintCache _paintCache = createPaintCache();
  final Set<PrintControllerListener> _listeners = {};
  void Function()? _unsubscribe;
  List<PageBox> _pages = const [];
  List<PageBox>? _slotsFor;
  List<PageSlotGeometry> _slots = const [];

  PrintEditorController({
    required Editor editor,
    required LayoutDriver layoutDriver,
  })  : _editor = editor,
        _layoutDriver = layoutDriver {
    _attachEditor(editor);
  }

  Editor get editor => _editor;
  LayoutDriver get layoutDriver => _layoutDriver;
  VirtualLayoutTree get virtualTree => _virtualTree;
  List<PageBox> get pages => _pages;
  FindSession get findSession => _findSession;
  DecorationLayers get decorations => _decorations;
  AnchorSet get anchors => _anchors;
  MappingLog get mappingLog => _mappingLog;
  PaintCache get paintCache => _paintCache;

  void _attachEditor(Editor nextEditor) {
    _unsubscribe?.call();
    _editor = nextEditor;
    _mappingLog.reset(nextEditor.document);
    _paintCache.clear();
    _findSession.close();
    _layoutDriver.invalidateAll();
    _pages = _layoutDriver.layout(nextEditor.document);
    _virtualTree = VirtualLayoutTree(
      state: nextEditor.document,
      driver: _layoutDriver,
    );
    _useSectionPages(nextEditor.document);
    _unsubscribe = nextEditor.subscribe(_onEditorChange);
  }

  void _onEditorChange(EditorChange change) {
    final prevDoc = change.before.document;
    final nextDoc = _editor.document;

    if (!identical(prevDoc, nextDoc)) {
      final dirty = _editor.lastDirtyIds;
      final mapping = createPositionMapping(prevDoc, nextDoc, dirty);
      _mappingLog.record(prevDoc, nextDoc, mapping);
      _anchors.advance(prevDoc, nextDoc, mapping);
      _decorations.advance(prevDoc, nextDoc, dirty, mapping: mapping);

      if (_findSession.active) {
        final refresh = _findSession.refresh(nextDoc, mapping);
        if (refresh.changedBlocks != null &&
            refresh.changedBlocks!.isNotEmpty) {
          _decorations.patchFind(
            nextDoc,
            _findSession.matches(),
            _findSession.activeIndex(),
            refresh.changedBlocks!,
          );
        } else {
          _decorations.setFind(
            nextDoc,
            _findSession.matches(),
            _findSession.activeIndex(),
          );
        }
      }

      _pages = _layoutDriver.layout(nextDoc, dirtyIds: dirty);
      _virtualTree.updateState(nextDoc, dirtyIds: dirty);
      _useSectionPages(nextDoc);
    }

    _notifyListeners();
  }

  /// Documents using Word section features (explicit sections, first/even
  /// headers, page numbering, line numbers, watermark, page color,
  /// endnotes) are painted and exported from the section-aware page plan.
  void _useSectionPages(State document) {
    if (usesSectionLayout(document)) _pages = _virtualTree.allPages();
  }

  void _notifyListeners() {
    for (final listener in List<PrintControllerListener>.of(_listeners)) {
      listener();
    }
  }

  /// Subscribe to controller updates (document edits, selection moves,
  /// decoration/find changes, or editor swaps). Returns an unsubscribe callback.
  void Function() addListener(PrintControllerListener listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  void removeListener(PrintControllerListener listener) {
    _listeners.remove(listener);
  }

  /// Swap the underlying [Editor] instance, resetting logs/caches and
  /// rebuilding layout for the new document.
  void setEditor(Editor nextEditor) {
    if (identical(nextEditor, _editor)) return;
    _attachEditor(nextEditor);
    _notifyListeners();
  }

  /// Dispatch an [EditorAction] to the underlying [Editor].
  void dispatch(EditorAction action) {
    _editor.dispatch(action);
  }

  /// Look up and invoke a named extension command on `editor.config.extensions`.
  ///
  /// Returns `true` if the command existed and ran; `false` otherwise.
  bool runCommand(String name) {
    final cmd = _editor.config.extensions?.commands?[name];
    if (cmd == null) return false;
    return cmd(_editor, _editor.dispatch);
  }

  // ── Find & Replace ───────────────────────────────────────────────────────

  FindStatus findStart(String query, [FindMatchesOptions? options]) {
    final status = _findSession.start(
      _editor.document,
      _editor.selection.focus,
      query,
      options,
    );
    _decorations.setFind(
      _editor.document,
      _findSession.matches(),
      _findSession.activeIndex(),
    );
    _notifyListeners();
    return status;
  }

  FindStatus findNext() {
    final status = _findSession.next();
    _decorations.setFind(
      _editor.document,
      _findSession.matches(),
      _findSession.activeIndex(),
    );
    _notifyListeners();
    return status;
  }

  FindStatus findPrev() {
    final status = _findSession.prev();
    _decorations.setFind(
      _editor.document,
      _findSession.matches(),
      _findSession.activeIndex(),
    );
    _notifyListeners();
    return status;
  }

  void findClose() {
    _findSession.close();
    _decorations.setFind(_editor.document, const [], -1);
    _notifyListeners();
  }

  FindStatus findStatus() => _findSession.status();

  bool replaceActive(String replacement) {
    final action = _findSession.replaceActiveAction(replacement);
    if (action == null) return false;
    _editor.dispatch(action);
    return true;
  }

  bool replaceAll(String replacement) {
    final action = _findSession.replaceAllAction(replacement);
    if (action == null) return false;
    _editor.dispatch(action);
    return true;
  }

  // ── Decorations ──────────────────────────────────────────────────────────

  void setDecorations(List<Decoration> decorations) {
    _decorations.setHost(_editor.document, decorations);
    _notifyListeners();
  }

  void setFindHighlights(List<TextMatch> matches, int activeIndex) {
    _decorations.setFind(_editor.document, matches, activeIndex);
    _notifyListeners();
  }

  void setCommentHighlights(List<CommentHighlight>? highlights) {
    _decorations.setComments(_editor.document, highlights);
    _notifyListeners();
  }

  void setSuggestionHighlights(List<SuggestionHighlight>? highlights) {
    _decorations.setSuggestions(_editor.document, highlights);
    _notifyListeners();
  }

  /// Position every WIDGET decoration of the merged layers at its anchor's
  /// caret rect — the pure half of TS `syncWidgets`, fed to a
  /// `WidgetOverlay.sync` by a browser host.
  ///
  /// Only the pages in [pageIndices] (default: every laid-out page) are
  /// visited. A widget in the main flow gets ONE instance (the first visited
  /// page whose layout resolves its caret); a widget in a header/footer (or
  /// other embedded) body gets one instance per visited page showing it.
  /// Keys follow TS: `"<id>\u0000<page>"`. The placement is page-local
  /// (`x` / `y` relative to the page box) offset by [slotTop] — the
  /// container-local top of the page's slot (default `0`; a DOM host that
  /// stacks the pages per [pageSlots] passes [pageSlotTop]).
  List<PlacedWidget> placeWidgets({
    Iterable<int>? pageIndices,
    double Function(int pageIndex)? slotTop,
  }) {
    final set = _decorations.merged;
    if (set.isEmpty || _pages.isEmpty) return const [];
    final doc = _editor.document;
    final widgets = <WidgetDecoration>[];
    for (final blockId in set.blockIds()) {
      widgets.addAll(set.forBlock(blockId).widgets);
    }
    if (widgets.isEmpty) return const [];
    final placed = <PlacedWidget>[];
    final placedMain = <String>{};
    final indices = pageIndices ?? List.generate(_pages.length, (i) => i);
    for (final pageIndex in indices) {
      if (pageIndex < 0 || pageIndex >= _pages.length) continue;
      final page = _pages[pageIndex];
      for (final w in widgets) {
        final inMain = getBlock(doc, w.at.blockId) != null;
        if (inMain && placedMain.contains(w.id)) continue;
        final caret = caretRectForPosition(page, w.at);
        if (caret == null) continue;
        if (inMain) placedMain.add(w.id);
        // `caretRectForPosition` answers in the document strip; a vertical
        // caret's rect is logical (`x` = physical Y, `y` = physical X).
        final vertical = page.writingMode != WritingMode.horizontalTb;
        final left = vertical ? caret.y - page.x : caret.x - page.x;
        final top = vertical ? caret.x - page.y : caret.y - page.y;
        placed.add(PlacedWidget(
          key: '${w.id}\u0000$pageIndex',
          widget: w,
          placement: WidgetPlacement(
            left: left,
            top: (slotTop?.call(pageIndex) ?? 0) + top,
            height: caret.height,
          ),
        ));
      }
    }
    return placed;
  }

  // ── Page placement (TS editor-controller page slots) ────────────────────

  /// On-screen page slots of [pages], stacked top-to-bottom in page order
  /// (TS `syncPageDom`): one slot per page sized to its physical frame, the
  /// doc-wide `pageGap` between slots. A vertical document's pages — whose
  /// frames sit side by side along physical X in the layout tree — stack
  /// vertically too, exactly like TS; only their slot is the physical
  /// `pageBlockSize × pageInlineSize` (see `page_slots.dart`).
  List<PageSlotGeometry> get pageSlots {
    if (!identical(_slotsFor, _pages)) {
      _slotsFor = _pages;
      _slots = pageSlotsOfPages(_pages,
          pageGap: _layoutDriver.config.pageConfig.pageGap);
    }
    return _slots;
  }

  /// Container-local top of page [pageIndex]'s slot (`0` when out of range)
  /// — the `pageSlotTop` a DOM host feeds [placeWidgets].
  double pageSlotTop(int pageIndex) {
    final slots = pageSlots;
    return pageIndex >= 0 && pageIndex < slots.length
        ? slots[pageIndex].top
        : 0;
  }

  /// Total container height of the stacked page slots.
  double get pageSlotsExtent => slots.pageSlotsExtent(pageSlots);

  /// The pages whose slot intersects the container band `[viewTop,
  /// viewBottom)` — the pages a virtualizing host keeps painted.
  ({int first, int last})? visiblePageRange(
          double viewTop, double viewBottom) =>
      slots.visiblePageRange(pageSlots, viewTop, viewBottom);

  /// Container-local point → page + page-local point (TS mouse handler).
  PagePoint? pagePointAt(double x, double y) =>
      slots.pagePointAt(pageSlots, x, y);

  /// Hit-test a container-local point (TS `resolvePositionFromPixel` at the
  /// page-local point of [pagePointAt]). Works for every writing mode: the
  /// page-local frame is the page's physical frame.
  PixelHit? positionAtPoint(double x, double y,
      {bool objectSelection = false}) {
    final point = pagePointAt(x, y);
    if (point == null) return null;
    return resolvePositionFromPixel(_editor.document, _pages, point.x, point.y,
        pageIndex: point.pageIndex,
        shaper: _layoutDriver.config.shaper,
        objectSelection: objectSelection);
  }

  /// Container-local physical rect of the caret at [position] (default: the
  /// selection focus), or `null` when it resolves to no page.
  ///
  /// `resolvePixelPosition` answers in the line's LOGICAL frame (TS: in a
  /// vertical mode `x` is the inline coordinate = physical Y and `y` the
  /// line's block-start = physical X, `height` its block extent); the rect
  /// is mapped back to physical so a vertical caret is a horizontal bar.
  PageVisualRect? caretVisualRect([Position? position]) {
    if (_pages.isEmpty) return null;
    final pos = position ?? _editor.selection.focus;
    final pixel = resolvePixelPosition(
        _editor.document, pos, PageListSource(_pages),
        shaper: _layoutDriver.config.shaper,
        caretPageHint: _editor.caretPageHint);
    if (pixel == null) return null;
    final idx = pixel.pageIndex;
    if (idx < 0 || idx >= _pages.length) return null;
    final top = pageSlotTop(idx);
    final vertical = _pages[idx].writingMode != WritingMode.horizontalTb;
    return vertical
        ? PageVisualRect(idx, pixel.y, top + pixel.x, pixel.height, 0)
        : PageVisualRect(idx, pixel.x, top + pixel.y, 0, pixel.height);
  }

  /// TS `scrollCursorIntoView` / `scrollVisualIntoView`: the new scroll
  /// position that reveals the caret (see [caretVisualRect]) in a viewport
  /// of [viewportHeight] scrolled to [scrollTop], or `null` when it is
  /// already visible (or unresolvable). [containerOffset] is the page
  /// container's top inside the scroll content.
  double? scrollTopForCaret({
    required double scrollTop,
    required double viewportHeight,
    double containerOffset = 0,
    double padding = 64,
    Position? position,
  }) {
    final rect = caretVisualRect(position);
    if (rect == null) return null;
    return scrollTopToReveal(
        targetTop: rect.y,
        targetHeight: rect.height,
        scrollTop: scrollTop,
        viewportHeight: viewportHeight,
        containerOffset: containerOffset,
        padding: padding);
  }

  // ── Anchors & Position Mapping ───────────────────────────────────────────

  Anchor createAnchor(
    Position from, [
    Position? to,
    AnchorOptions options = const AnchorOptions(),
  ]) {
    return _anchors.create(_editor.document, from, to, options);
  }

  Anchor? createAnchorAt(
    Document version,
    Position from, [
    Position? to,
    AnchorOptions options = const AnchorOptions(),
  ]) {
    return _anchors.createAt(
      _mappingLog,
      _editor.document,
      version,
      from,
      to,
      options,
    );
  }

  MappedPosition? mapPosition(
    Document version,
    Position position, [
    Assoc assoc = Assoc.after,
  ]) {
    return mapPositionFrom(
      _mappingLog,
      _editor.document,
      version,
      position,
      assoc,
    );
  }

  // ── Proposals ────────────────────────────────────────────────────────────

  Future<ProposeResult> propose(Proposal proposal, {Document? basedOn}) {
    return _editor.propose(proposal, basedOn: basedOn);
  }

  // ── Keyboard Navigation ──────────────────────────────────────────────────

  /// Resolve [event] against the current layout pages and dispatch the
  /// resulting [EditorAction] if non-null. Returns `true` when handled.
  bool handleNavKey(NavKeyEvent event) {
    final action = resolveNavIntent(
      event,
      _editor,
      _pages,
      registry: _layoutDriver.config.registry,
    );
    if (action == null) return false;
    _editor.dispatch(action);
    return true;
  }

  // ── End-to-End PDF Export ────────────────────────────────────────────────

  /// Export the current document to a PDF 1.7 byte buffer with optional
  /// `/Outlines`, internal `/GoTo` link resolution, and Tagged PDF
  /// `/StructTreeRoot`.
  Uint8List exportPdf({
    pdf.PdfFontProvider? fontProvider,
    pdf.PdfImageProvider? imageProvider,
    String? title,
    String? author,
    String? lang,
    bool tagged = true,
    SuggestionView suggestionView = SuggestionView.finalView,
  }) {
    // Re-layout if empty so export always has materialized pages.
    final exportPages =
        _pages.isNotEmpty ? _pages : _layoutDriver.layout(_editor.document);

    final printOutline = print_outline.buildPdfOutline(
      _editor.document,
      exportPages,
      suggestionView: suggestionView,
    );
    final pdfOutline = _convertOutlineNodes(printOutline);

    final internalResolver = makeInternalDestinationResolver(
      _editor.document,
      exportPages,
    );
    pdf.PdfDestination? resolveDest(String targetId) {
      final dest = internalResolver(targetId);
      if (dest == null) return null;
      return pdf.PdfDestination(
        pageIndex: dest.pageIndex,
        yTopPx: dest.yTopPx,
        xLeftPx: dest.xLeftPx,
      );
    }

    final structureTree = tagged
        ? pdf.mapAccessibilityTree(
            buildAccessibilityTree(
              _editor.document,
              suggestionView: suggestionView,
            ),
          )
        : null;

    // Document /Lang ← an explicit [lang], else the first body text-run's
    // content language (TS `firstBodyLanguage`, #527). Empty ⇒ omit.
    final docLang = lang ??
        (exportPages.isEmpty ? null : _firstBodyLanguage(exportPages.first)) ??
        '';

    return pdf.emitPdf(
      pdf.EmitPdfInput(
        pageCount: exportPages.length,
        getPage: (i) => exportPages[i],
        fontProvider: fontProvider,
        imageProvider: imageProvider,
        resolveInternalDestination: resolveDest,
        outline: pdfOutline.isEmpty ? null : pdfOutline,
        structureTree: structureTree,
        lang: docLang.isNotEmpty ? docLang : null,
      ),
    );
  }

  /// Unsubscribe from the underlying [Editor] and clear all listeners.
  void dispose() {
    _unsubscribe?.call();
    _unsubscribe = null;
    _listeners.clear();
  }
}

List<pdf.PdfOutlineNode> _convertOutlineNodes(
  List<print_outline.PdfOutlineNode> nodes,
) {
  return [
    for (final node in nodes)
      pdf.PdfOutlineNode(
        title: node.title,
        dest: node.dest == null
            ? null
            : pdf.PdfDestination(
                pageIndex: node.dest!.pageIndex,
                yTopPx: node.dest!.yTopPx,
                xLeftPx: node.dest!.xLeftPx,
              ),
        children: _convertOutlineNodes(node.children),
      ),
  ];
}

/// The content language of the first body text run of [box] in document
/// order (TS `firstBodyLanguage`); `null` when no run carries one. A page's
/// header / footer / footnote slots are not body content and are skipped.
String? _firstBodyLanguage(LayoutBox box) {
  if (box is TextRunBox) {
    final cs = box.computedStyle;
    if (cs is ComputedStyle && cs.language.isNotEmpty) return cs.language;
    return null;
  }
  final children = switch (box) {
    PageBox(:final children) => children,
    BlockBox(:final children) => children,
    LineBox(:final children) => children,
    TableBox(:final children) => children,
    TableRowBox(:final children) => children,
    TableCellBox(:final children) => children,
    MultiColumnBox(:final columns) => columns,
    _ => const <LayoutBox>[],
  };
  for (final child in children) {
    final lang = _firstBodyLanguage(child);
    if (lang != null) return lang;
  }
  return null;
}
