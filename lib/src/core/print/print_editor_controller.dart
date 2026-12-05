/// Headless print editor controller bridging mutable [Editor], incremental
/// [LayoutDriver] / [VirtualLayoutTree], [FindSession], [DecorationLayers],
/// [AnchorSet], [MappingLog], [PaintCache], keyboard navigation, and
/// end-to-end PDF 1.7 export.
library;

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
import 'cursor/hit_test.dart';
import 'decoration_overlay_model.dart';
import 'layout/layout_driver.dart';
import 'layout/page_box.dart';
import 'layout/pdf_outline.dart' as print_outline;
import 'layout/resolve_goto_destination.dart';
import 'layout/virtual_layout_tree.dart';
import 'nav/nav_intent.dart';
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
    }

    _notifyListeners();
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
  /// container-local top of the page's slot (default `0`).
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
        placed.add(PlacedWidget(
          key: '${w.id}\u0000$pageIndex',
          widget: w,
          placement: WidgetPlacement(
            left: caret.x - page.x,
            top: (slotTop?.call(pageIndex) ?? 0) + caret.y - page.y,
            height: caret.height,
          ),
        ));
      }
    }
    return placed;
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

    return pdf.emitPdf(
      pdf.EmitPdfInput(
        pageCount: exportPages.length,
        getPage: (i) => exportPages[i],
        fontProvider: fontProvider,
        imageProvider: imageProvider,
        resolveInternalDestination: resolveDest,
        outline: pdfOutline.isEmpty ? null : pdfOutline,
        structureTree: structureTree,
        lang: lang != null && lang.isNotEmpty ? lang : null,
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
