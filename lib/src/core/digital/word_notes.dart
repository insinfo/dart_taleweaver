/// Editable foot- and endnote areas of the embeddable Word shell.
///
/// A note body is an `embedContents` subtree (a `footnote-body` root named by
/// the `footnote-anchor` call marker in the text). Like the header/footer
/// surfaces, every visible note is a [DigitalEditorHost] of its own that
/// shares the document's [DigitalEditorController]: selection, typing, IME,
/// clipboard and undo go through the same reducer, and the main document DOM
/// is never asked to host foreign blocks.
///
/// The hosts live in one persistent layer outside the main contenteditable
/// surface (so a document re-render never destroys a caret inside a note).
/// In the paginated view the [WordPaginationController] reserves an inert box
/// of each note's height at the foot of the page holding its call marker (or
/// after the text, for endnotes) and the layer overlays each host on its box.
/// In the continuous view the layer simply flows after the document.
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../editor/editor_action.dart';
import '../editor/editor_state.dart';
import '../editor/page_layout_actions.dart' show collectNoteAnchors;
import '../footnotes/endnotes.dart';
import '../render/footnote_numbering.dart'
    show buildFootnoteNumberIndex, collectFootnoteAnchors;
import '../state/block.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/inline_content.dart';
import '../state/state.dart';
import 'digital_editor_host.dart';
import 'digital_editor_host_config.dart';
import 'editor_controller.dart';
import 'word_pagination.dart';

/// Builds the host configuration of one note surface.
typedef WordNoteHostConfigFactory = DigitalEditorHostConfig
    Function(BlockId bodyId, {required bool endnote});

/// One mounted note: its wrapper, number label and editing host.
class _NoteView {
  final String id;
  final web.HTMLElement wrapper;
  final web.HTMLElement number;
  final DigitalEditorHost host;
  bool endnote;
  bool placed = false;

  _NoteView({
    required this.id,
    required this.wrapper,
    required this.number,
    required this.host,
    required this.endnote,
  });
}

/// One note of the current document, in document order.
class _NoteEntry {
  final BlockId bodyId;
  final String number;
  final bool endnote;
  final String? sectionId;

  const _NoteEntry(this.bodyId, this.number, this.endnote, this.sectionId);
}

/// Owns the note layer and its editing hosts.
class WordNotesController {
  /// The persistent layer (inside the zoomed page element).
  final web.HTMLElement layer;
  final web.Document document;
  final DigitalEditorController controller;

  /// The main document surface: call markers are found there.
  final web.HTMLElement documentSurface;

  /// The editor root (focus is only moved between surfaces while it is
  /// inside the editor, never out of a dialog field).
  final web.Element editorRoot;
  final WordNoteHostConfigFactory hostConfig;

  /// CSS zoom applied to the page (DOM rectangles are visual pixels).
  final double Function() visualScale;

  /// Text width of the active page, used before a note has been placed.
  final double Function() contentWidth;

  /// A note's rendered height changed: the paginator must measure again.
  final void Function()? onLayoutChanged;

  /// Moves focus back to the main document host.
  final void Function() focusDocument;

  late final web.HTMLElement _footnoteList;
  late final web.HTMLElement _endnoteList;
  final Map<String, _NoteView> _views = <String, _NoteView>{};
  final List<_NoteEntry> _entries = <_NoteEntry>[];
  bool _endnotesPerSection = false;
  web.ResizeObserver? _resizeObserver;
  int? _revision;
  Object? _doc;
  String? _activeNoteId;
  String? _reveal;
  bool _paginated = true;
  bool _readOnly = false;
  bool _destroyed = false;
  JSFunction? _referenceDoubleClick;

  WordNotesController({
    required this.layer,
    required this.document,
    required this.controller,
    required this.documentSurface,
    required this.editorRoot,
    required this.hostConfig,
    required this.visualScale,
    required this.contentWidth,
    required this.focusDocument,
    this.onLayoutChanged,
    bool paginated = true,
    bool readOnly = false,
  })  : _paginated = paginated,
        _readOnly = readOnly {
    layer
      ..classList.add('tw-editor__notes')
      ..setAttribute('data-testid', 'tw-notes');
    _footnoteList = _element('div', 'tw-editor__notes-list')
      ..setAttribute('data-testid', 'tw-footnotes')
      ..setAttribute('aria-label', 'Notas de rodapé');
    _endnoteList = _element('div', 'tw-editor__notes-list')
      ..setAttribute('data-testid', 'tw-endnotes')
      ..setAttribute('aria-label', 'Notas de fim');
    layer
      ..appendChild(_footnoteList)
      ..appendChild(_endnoteList);
    _resizeObserver = web.ResizeObserver(
      ((JSArray<web.ResizeObserverEntry> entries, web.ResizeObserver _) {
        if (!_destroyed && _paginated && entries.length > 0) {
          onLayoutChanged?.call();
        }
      }).toJS,
    );
    // Word: double-clicking a reference mark in the text opens its note.
    _referenceDoubleClick = ((web.Event event) {
      final target = event.target;
      if (target is! web.Element) return;
      final reference = target.closest('[data-tw-note-ref]');
      final id = reference?.getAttribute('data-tw-note-ref');
      if (id == null || !_views.containsKey(id)) return;
      event.preventDefault();
      openNote(id);
    }).toJS;
    documentSurface.addEventListener('dblclick', _referenceDoubleClick);
    _applyPagination(notify: false);
  }

  /// Whether the browser focus is inside a note surface.
  bool get hasFocus {
    final active = document.activeElement;
    return active != null && layer.contains(active);
  }

  /// Focuses the host owning the model selection, when it is a note.
  /// Returns whether a note took the focus.
  bool focusSelection() {
    if (_destroyed) return false;
    final id = _noteOf(controller.editor.state, controller.editor.selection);
    final view = id == null ? null : _views[id];
    if (view == null) return false;
    _focusHost(view);
    return true;
  }

  /// Syncs the mounted notes with [state] and moves the focus between the
  /// document and a note when the selection crossed between them.
  void update(EditorState state) {
    if (_destroyed) return;
    final noteHadFocus = hasFocus;
    final revision = state.state.doc.revision;
    if (revision != _revision || !identical(state.state.doc, _doc)) {
      _revision = revision;
      _doc = state.state.doc;
      _syncEntries(state.state);
    }
    final active = _noteOf(state.state, state.selection);
    final previous = _activeNoteId;
    _activeNoteId = active;
    for (final view in _views.values) {
      view.wrapper.classList
          .toggle('tw-editor__note--active', view.id == active);
    }
    if (active == previous) return;
    if (active != null) {
      final view = _views[active];
      if (view != null && _mayMoveFocus()) {
        _focusHost(view);
        _reveal = active;
        _revealIfPlaced();
      }
    } else if (noteHadFocus || (previous != null && !_hasOutsideFocus())) {
      focusDocument();
    }
  }

  /// Puts the caret at the end of note [bodyId] and focuses it.
  void openNote(String bodyId) {
    final state = controller.editor.state;
    final end = _lastLeafEnd(state, BlockId(bodyId));
    if (end == null) return;
    controller.dispatch(SetSelectionAction(Selection(anchor: end, focus: end)));
    final view = _views[bodyId];
    if (view != null) {
      _focusHost(view);
      _reveal = bodyId;
      _revealIfPlaced();
    }
  }

  /// Puts the caret right after the call marker of note [bodyId] in the text
  /// (Word: double-click a note's number).
  void goToReference(String bodyId) {
    for (final anchor in collectNoteAnchors(controller.editor.state)) {
      if (anchor.contentBlockId.value != bodyId) continue;
      final at = Position(blockId: anchor.hostId, offset: anchor.offset + 1);
      controller.dispatch(SetSelectionAction(Selection(anchor: at, focus: at)));
      focusDocument();
      documentSurface
          .querySelector('[data-tw-note-ref="$bodyId"]')
          ?.scrollIntoView(web.ScrollIntoViewOptions(block: 'center'));
      return;
    }
  }

  /// The notes to reserve room for (heights in unzoomed CSS pixels).
  WordPaginationNotes paginationNotes() {
    if (_destroyed || _entries.isEmpty) return WordPaginationNotes.none;
    final anchors = <String, web.Element>{};
    final refs = documentSurface.querySelectorAll('[data-tw-note-ref]');
    for (var index = 0; index < refs.length; index++) {
      final element = refs.item(index);
      if (element is! web.Element) continue;
      anchors.putIfAbsent(
          element.getAttribute('data-tw-note-ref') ?? '', () => element);
    }
    final scale = _scale();
    final footnotes = <WordPaginationNote>[];
    final endnotes = <WordPaginationNote>[];
    for (final entry in _entries) {
      final view = _views[entry.bodyId.value];
      if (view == null) continue;
      final height = view.wrapper.getBoundingClientRect().height / scale;
      final note = WordPaginationNote(
        id: entry.bodyId.value,
        height: height.isFinite && height > 0 ? height : 0,
        anchor: anchors[entry.bodyId.value],
        sectionId: entry.sectionId,
      );
      (entry.endnote ? endnotes : footnotes).add(note);
    }
    return WordPaginationNotes(
      footnotes: footnotes,
      endnotes: endnotes,
      endnotesPerSection: _endnotesPerSection,
    );
  }

  /// Overlays every note host on the box the paginator reserved for it.
  void placeSlots(List<WordPaginationNoteSlot> slots) {
    if (_destroyed || !_paginated) return;
    final layerRect = layer.getBoundingClientRect();
    final scale = _scale();
    final seen = <String>{};
    for (final slot in slots) {
      final view = _views[slot.id];
      if (view == null || !seen.add(slot.id)) continue;
      final rect = slot.element.getBoundingClientRect();
      final left = (rect.left - layerRect.left) / scale;
      final top = (rect.top - layerRect.top) / scale;
      final width = rect.width / scale;
      if (!left.isFinite || !top.isFinite || !width.isFinite || width <= 0) {
        continue;
      }
      view.wrapper.style
        ..left = _px(left)
        ..top = _px(top)
        ..width = _px(width);
      view.wrapper
        ..setAttribute('data-page-number', '${slot.pageNumber}')
        ..removeAttribute('data-tw-note-pending');
      view.placed = true;
    }
    for (final view in _views.values) {
      if (seen.contains(view.id)) continue;
      view.placed = false;
      view.wrapper.setAttribute('data-tw-note-pending', '');
    }
    _revealIfPlaced();
  }

  /// Switches between the overlay (paginated) and flowing (continuous)
  /// presentations. The hosts are kept: a caret inside a note survives.
  void setPaginated(bool value) {
    if (_destroyed || _paginated == value) return;
    _paginated = value;
    _applyPagination();
  }

  void setReadOnly(bool value) {
    if (_destroyed || _readOnly == value) return;
    _readOnly = value;
    for (final view in _views.values) {
      view.host.setReadOnly(value);
    }
  }

  void destroy() {
    if (_destroyed) return;
    _destroyed = true;
    _resizeObserver?.disconnect();
    _resizeObserver = null;
    final listener = _referenceDoubleClick;
    if (listener != null) {
      documentSurface.removeEventListener('dblclick', listener);
    }
    for (final view in _views.values) {
      view.host.destroy();
      view.wrapper.remove();
    }
    _views.clear();
    _entries.clear();
    _footnoteList.remove();
    _endnoteList.remove();
  }

  // ── Internals ──────────────────────────────────────────────────────────

  void _syncEntries(State state) {
    _entries.clear();
    if (docHasFootnotes(state)) {
      final numbers = buildFootnoteNumberIndex(state);
      for (final anchor in collectFootnoteAnchors(state)) {
        if (getEmbedContent(state, anchor.contentBlockId) == null) continue;
        _entries.add(_NoteEntry(anchor.contentBlockId,
            numbers[anchor.contentBlockId] ?? '?', false, null));
      }
      for (final entry in endnoteEntries(state)) {
        _entries.add(_NoteEntry(
            entry.contentBlockId, entry.number, true, entry.sectionId?.value));
      }
    }
    _endnotesPerSection = endnotePlacement(state) == endnotePlacementSection;

    final wanted = <String>{for (final e in _entries) e.bodyId.value};
    for (final id in _views.keys.toList()) {
      if (wanted.contains(id)) continue;
      final view = _views.remove(id)!;
      _resizeObserver?.unobserve(view.wrapper);
      view.host.destroy();
      view.wrapper.remove();
    }
    for (final entry in _entries) {
      final id = entry.bodyId.value;
      final view = _views[id] ?? _mount(entry);
      view.endnote = entry.endnote;
      if (view.number.textContent != entry.number) {
        view.number.textContent = entry.number;
      }
      view.wrapper.setAttribute(
          'data-note-kind', entry.endnote ? 'endnote' : 'footnote');
      // Keep document order (appendChild moves an attached node; skip the
      // move when it is already in place so a focused host is undisturbed).
      final list = entry.endnote ? _endnoteList : _footnoteList;
      if (!identical(view.wrapper.parentNode, list) ||
          !identical(list.lastChild, view.wrapper)) {
        list.appendChild(view.wrapper);
      }
    }
    layer.classList.toggle('tw-editor__notes--empty', _entries.isEmpty);
    _footnoteList.classList.toggle(
        'tw-editor__notes-list--empty', !_entries.any((e) => !e.endnote));
    _endnoteList.classList.toggle(
        'tw-editor__notes-list--empty', !_entries.any((e) => e.endnote));
  }

  _NoteView _mount(_NoteEntry entry) {
    final id = entry.bodyId.value;
    final wrapper = _element('div', 'tw-editor__note')
      ..setAttribute('data-testid', 'tw-note')
      ..setAttribute('data-tw-note-id', id)
      ..setAttribute('data-tw-note-pending', '');
    if (_paginated) wrapper.style.width = _px(contentWidth());
    final number = _element('span', 'tw-editor__note-number')
      ..setAttribute('data-testid', 'tw-note-number')
      ..setAttribute('contenteditable', 'false')
      ..setAttribute('title', 'Clique duas vezes para ir para a referência');
    number.addEventListener(
        'dblclick',
        ((web.Event event) {
          event.preventDefault();
          goToReference(id);
        }).toJS);
    final body = _element('div', 'tw-editor__note-body');
    wrapper
      ..appendChild(number)
      ..appendChild(body);
    final host = DigitalEditorHost.mount(
      body,
      controller: controller,
      config: hostConfig(entry.bodyId, endnote: entry.endnote),
    );
    if (_readOnly) host.setReadOnly(true);
    final view = _NoteView(
      id: id,
      wrapper: wrapper,
      number: number,
      host: host,
      endnote: entry.endnote,
    );
    _views[id] = view;
    _resizeObserver?.observe(wrapper);
    return view;
  }

  void _applyPagination({bool notify = true}) {
    layer.classList.toggle('tw-editor__notes--paged', _paginated);
    for (final view in _views.values) {
      if (_paginated) {
        view.placed = false;
        view.wrapper.setAttribute('data-tw-note-pending', '');
        view.wrapper.style.width = _px(contentWidth());
      } else {
        for (final property in const ['left', 'top', 'width']) {
          view.wrapper.style.removeProperty(property);
        }
        view.wrapper.removeAttribute('data-tw-note-pending');
        view.wrapper.removeAttribute('data-page-number');
      }
    }
    if (_paginated && notify) onLayoutChanged?.call();
  }

  void _focusHost(_NoteView view) {
    if (view.host.isDestroyed) return;
    view.host.surface.focus(web.FocusOptions(preventScroll: true));
    view.host.restoreSelection();
  }

  void _revealIfPlaced() {
    final id = _reveal;
    if (id == null) return;
    final view = _views[id];
    if (view == null) {
      _reveal = null;
      return;
    }
    if (_paginated && !view.placed) return;
    _reveal = null;
    view.wrapper.scrollIntoView(web.ScrollIntoViewOptions(block: 'nearest'));
  }

  /// Focus may move between the document and a note only while it is on
  /// the document, a note, a ribbon button or nowhere — never out of a
  /// dialog's text field.
  bool _mayMoveFocus() {
    final active = document.activeElement;
    if (active == null || identical(active, document.body)) return true;
    if (!editorRoot.contains(active)) return false;
    final tag = active.localName;
    return tag != 'input' && tag != 'select' && tag != 'textarea';
  }

  /// Whether the focus is somewhere other than a document/note surface.
  bool _hasOutsideFocus() {
    final active = document.activeElement;
    if (active == null || identical(active, document.body)) return false;
    return !documentSurface.contains(active) && !layer.contains(active);
  }

  /// The note body root holding [selection]'s focus, if any.
  String? _noteOf(State state, Selection selection) {
    var block = getEmbedContent(state, selection.focus.blockId);
    var guard = 0;
    while (block != null && block.parentId != null && guard++ < 4096) {
      final parent = getEmbedContent(state, block.parentId!);
      if (parent == null) break;
      block = parent;
    }
    if (block == null) return null;
    return _views.containsKey(block.id.value) ? block.id.value : null;
  }

  static Position? _lastLeafEnd(State state, BlockId rootId) {
    Block? block = getEmbedContent(state, rootId);
    var guard = 0;
    while (block != null && block.inlineContent == null && guard++ < 4096) {
      final last = block.lastChildId;
      if (last == null) return null;
      block = getEmbedContent(state, last);
    }
    final content = block?.inlineContent;
    if (block == null || content == null) return null;
    return Position(blockId: block.id, offset: inlineContentLength(content));
  }

  double _scale() {
    final value = visualScale();
    return value.isFinite && value > 0 ? value : 1;
  }

  web.HTMLElement _element(String tag, String className) =>
      document.createElement(tag) as web.HTMLElement..className = className;

  static String _px(double value) => '${value.toStringAsFixed(2)}px';
}
