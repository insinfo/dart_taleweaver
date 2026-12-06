part of taleweaver_word_editor;

/// Foot- and endnote surfaces of the shell (see `word_notes.dart`).
extension _TaleweaverEditorNotes on TaleweaverEditor {
  WordNotesController _createNotes() {
    final layer = _element('div');
    _page.appendChild(layer);
    return WordNotesController(
      layer: layer,
      document: _document,
      controller: _controller,
      documentSurface: _documentHost.surface,
      editorRoot: root,
      hostConfig: (bodyId, {required endnote}) => DigitalEditorHostConfig(
        componentRegistry: options.componentRegistry,
        attrRegistry: options.attrRegistry,
        editorConfig: _effectiveEditorConfig(),
        readOnly: _mode == TaleweaverEditorMode.viewer,
        suggestionView: options.suggestionView,
        embedBodyId: bodyId,
        surfaceClassName: 'tw-editor__note-surface',
        ariaLabel: endnote ? 'Nota de fim' : 'Nota de rodapé',
        surfaceAttributes: {
          'data-testid': 'tw-note-surface',
          'data-note-kind': endnote ? 'endnote' : 'footnote',
        },
      ),
      visualScale: () => _zoom,
      contentWidth: () {
        final metrics = _paginationMetrics(_pageConfigForState(editorState));
        return metrics.pageWidth - metrics.marginLeft - metrics.marginRight;
      },
      focusDocument: () => _documentHost.focus(),
      onLayoutChanged: () => _pagination.invalidateNotes(),
      paginated: _documentView == TaleweaverDocumentView.paginated,
      readOnly: _mode == TaleweaverEditorMode.viewer,
    );
  }
}
