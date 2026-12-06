part of taleweaver_word_editor;

/// Word **Arquivo** (backstage) commands: Novo, Salvar / Salvar como
/// (Ctrl+S, Ctrl+Shift+S, F12), Exportar PDF, Imprimir (Ctrl+P),
/// Propriedades do documento and autosave with "Recuperar documento".

const String _autosavePrefix = 'taleweaver.word.autosave:';
const Duration _autosaveDelay = Duration(seconds: 2);

/// Public Word-shell file tools, usable by host applications.
extension TaleweaverEditorFileTools on TaleweaverEditor {
  /// Lays the document out with the print engine and returns PDF bytes.
  Uint8List exportPdfBytes() {
    _assertAlive();
    return _exportPdfBytes();
  }

  /// The document's core properties (título, autor, assunto, palavras-chave).
  DocumentProperties get documentProperties =>
      documentPropertiesOf(editorState.state);

  /// Replaces the document properties as one undoable change.
  void setDocumentProperties(DocumentProperties properties) {
    _assertAlive();
    final selection = editorState.selection;
    dispatch(ApplyOperationAction(
      (state) => _setDocumentPropertiesOp(state, properties),
      selectionAfter: (_) => selection,
    ));
  }

  /// Writes the autosave snapshot immediately (normally debounced).
  void saveAutosaveNow() {
    _assertAlive();
    _writeAutosave();
  }

  /// Removes this document's autosave snapshot.
  void clearAutosave() {
    _assertAlive();
    _clearAutosave();
  }

  /// The localStorage key of this editor's autosave snapshot.
  String get autosaveKey => _autosaveKey;

  /// Starts a blank document (asking first when there are unsaved changes,
  /// unless [force]).
  void newDocument({bool force = false}) {
    _assertAlive();
    _newDocument(force: force);
  }

  /// Opens the "Recuperar documento" offer when a newer autosave exists.
  bool offerAutosaveRecovery() {
    _assertAlive();
    return _offerAutosaveRecovery();
  }
}

/// The op shares the extension method's name; this alias reaches it.
OperationResult _setDocumentPropertiesOp(
        State state, DocumentProperties properties) =>
    setDocumentProperties(state, properties);

extension _TaleweaverEditorBackstage on TaleweaverEditor {
  List<web.HTMLElement> _backstageGroups() => [
        _group('Novo', [
          _commandCallback(
              'new-document', 'Novo documento', () => _newDocument(),
              large: true),
        ]),
        _group('Exportar', [
          _commandCallback('export-pdf', 'Exportar PDF', _exportPdf,
              large: true),
          _commandCallback('print', 'Imprimir', _printDocument, large: true),
        ]),
        _group('Informações', [
          _commandCallback(
              'document-properties', 'Propriedades', _openPropertiesDialog,
              large: true),
        ]),
      ];

  // ── Save ───────────────────────────────────────────────────────────────

  void _saveDocument() {
    if (_destroyed) return;
    _updateDateFields();
    final onSave = options.onSave;
    if (onSave != null) {
      onSave(editorState);
      _dirty = false;
      _setSaveState('Salvo');
    } else {
      _saveDocx();
      _dirty = false;
    }
    _clearAutosave();
  }

  void _saveDocumentAs() {
    if (_destroyed) return;
    _updateDateFields();
    _saveDocx();
    _dirty = false;
    _clearAutosave();
  }

  // ── New ────────────────────────────────────────────────────────────────

  void _newDocument({bool force = false}) {
    if (_destroyed) return;
    if (!force && _dirty) {
      final save = _dialogButton('Salvar')
        ..setAttribute('data-testid', 'tw-new-save');
      final discard = _dialogButton('Não salvar', secondary: true)
        ..setAttribute('data-testid', 'tw-new-discard');
      save.addEventListener(
          'click',
          ((web.Event _) {
            _closeDialog();
            _saveDocument();
            _newDocument(force: true);
          }).toJS);
      discard.addEventListener(
          'click',
          ((web.Event _) {
            _closeDialog();
            _newDocument(force: true);
          }).toJS);
      final dialog = _showSimpleDialog(
        id: 'new-confirm',
        title: 'Novo documento',
        hint:
            'Deseja salvar as alterações em "${documentTitle.trim().isEmpty ? 'Documento' : documentTitle}"?',
        fields: const [],
        applyLabel: 'Cancelar',
        onApply: () => true,
        extraButtons: [save, discard],
      );
      dialog.querySelector('[data-testid="tw-new-confirm-cancel"]')?.remove();
      return;
    }
    _clearAutosave();
    replaceDocument(createInitialEditorState(
        config: EditorConfig(containerWidth: editorState.containerWidth)));
    setDocumentTitle(options.documentTitle);
    _interaction.editPositions.clear();
    _setSaveState('Novo documento');
    focus();
  }

  // ── PDF / print ────────────────────────────────────────────────────────

  Uint8List _exportPdfBytes() {
    final canvas = _document.createElement('canvas') as web.HTMLCanvasElement;
    final images = <String, Uint8List>{};
    for (final block in iterateBlocksInDocumentOrder(editorState.state)) {
      final src = block.attrs['src'];
      if (block.type != 'image' || src is! String || images.containsKey(src)) {
        continue;
      }
      final comma = src.indexOf(',');
      if (src.startsWith('data:image/') && src.contains(';base64,')) {
        final bytes = base64ToBytes(src.substring(comma + 1));
        if (bytes != null) images[src] = bytes;
      }
    }
    return exportWordDocumentPdf(
      editorState.state,
      page: _rootPageConfigForState(editorState),
      shaper: createCanvasShaper(canvas),
      registry:
          options.componentRegistry ?? _controller.config.componentRegistry,
      images: images,
      lang: options.locale,
    );
  }

  void _exportPdf() {
    if (_destroyed) return;
    _updateDateFields();
    final Uint8List bytes;
    try {
      bytes = _exportPdfBytes();
    } catch (_) {
      _statusState.textContent = 'Não foi possível gerar o PDF.';
      return;
    }
    _downloadBytes(bytes, 'application/pdf', _downloadName('pdf'));
    _setSaveState('PDF exportado');
  }

  void _downloadBytes(Uint8List bytes, String type, String name) {
    final blob = web.Blob(
      <JSAny>[bytes.toJS].toJS,
      web.BlobPropertyBag(type: type),
    );
    final url = web.URL.createObjectURL(blob);
    final download = _document.createElement('a') as web.HTMLAnchorElement
      ..href = url
      ..download = name
      ..setAttribute('data-testid', 'tw-download-$name');
    root.appendChild(download);
    download.click();
    download.remove();
    Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
  }

  /// Ctrl+P: prints the PDF rendition (exact pagination, headers, footers)
  /// through a hidden frame; falls back to the browser's print of the page
  /// (the stylesheet's print rules hide the chrome) when PDF printing is
  /// unavailable.
  void _printDocument() {
    if (_destroyed) return;
    _updateDateFields();
    Uint8List bytes;
    try {
      bytes = _exportPdfBytes();
    } catch (_) {
      _printPageFallback();
      return;
    }
    final blob = web.Blob(
      <JSAny>[bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'application/pdf'),
    );
    final url = web.URL.createObjectURL(blob);
    final frame = _document.createElement('iframe') as web.HTMLIFrameElement
      ..className = 'tw-editor__print-frame'
      ..setAttribute('aria-hidden', 'true')
      ..setAttribute('data-testid', 'tw-print-frame');
    frame.addEventListener(
        'load',
        ((web.Event _) {
          try {
            frame.contentWindow?.focus();
            frame.contentWindow?.print();
          } catch (_) {
            web.window.open(url, '_blank');
          }
        }).toJS);
    frame.src = url;
    root.appendChild(frame);
    _statusState.textContent = 'Preparando impressão…';
    Timer(const Duration(minutes: 2), () {
      frame.remove();
      web.URL.revokeObjectURL(url);
    });
  }

  void _printPageFallback() {
    final page = _rootPageConfigForState(editorState);
    final style = _document.createElement('style')
      ..setAttribute('data-tw-print-page', '')
      // The on-screen pages already carry their margins as padding.
      ..textContent =
          '@page { size: ${page.width}pt ${page.height}pt; margin: 0; }';
    (_document.head ?? _document.documentElement)?.appendChild(style);
    root.classList.add('tw-editor--printing');
    try {
      web.window.print();
    } finally {
      root.classList.remove('tw-editor--printing');
      style.remove();
    }
  }

  // ── Properties ─────────────────────────────────────────────────────────

  void _openPropertiesDialog() {
    if (_destroyed) return;
    final current = documentPropertiesOf(editorState.state);
    web.HTMLInputElement input(String testId, String value) =>
        _document.createElement('input') as web.HTMLInputElement
          ..type = 'text'
          ..value = value
          ..setAttribute('data-testid', testId);
    final title = input('tw-properties-title', current.title);
    final author = input(
        'tw-properties-author',
        current.author.isNotEmpty
            ? current.author
            : (options.editorConfig.suggestingAuthor ?? ''));
    final subject = input('tw-properties-subject', current.subject);
    final keywords = input('tw-properties-keywords', current.keywords);
    final comments = input('tw-properties-description', current.description);
    var characters = 0;
    var paragraphs = 0;
    for (final block in iterateLeafBlocksInDocumentOrder(editorState.state)) {
      final content = block.inlineContent;
      if (content == null) continue;
      paragraphs++;
      for (final item in content.items) {
        if (item is TextItem) characters += item.text.length;
      }
    }
    final stats = _element('dl', 'tw-editor__properties-stats')
      ..setAttribute('data-testid', 'tw-properties-stats');
    for (final (label, value) in [
      ('Páginas', '$_physicalPageCount'),
      ('Palavras', '${_wordCount(editorState)}'),
      ('Caracteres', '$characters'),
      ('Parágrafos', '$paragraphs'),
    ]) {
      stats
        ..appendChild(_element('dt', null, label))
        ..appendChild(_element('dd', null, value));
    }
    _showSimpleDialog(
      id: 'properties',
      title: 'Propriedades do documento',
      hint: 'Gravadas no documento e no DOCX (docProps/core.xml).',
      fields: [
        _dialogField('Título', title),
        _element('div', 'tw-editor__page-setup-fields')
          ..appendChild(_dialogField('Autor', author))
          ..appendChild(_dialogField('Assunto', subject)),
        _dialogField('Palavras-chave', keywords),
        _dialogField('Comentários', comments),
        stats,
      ],
      onApply: () {
        if (_mode != TaleweaverEditorMode.editor) return true;
        this.setDocumentProperties(current.copyWith(
          title: title.value.trim(),
          author: author.value.trim(),
          subject: subject.value.trim(),
          keywords: keywords.value.trim(),
          description: comments.value.trim(),
        ));
        return true;
      },
    );
    title.focus();
  }

  // ── Autosave ───────────────────────────────────────────────────────────

  String get _autosaveKey {
    final id = host.id.trim();
    final key = id.isNotEmpty ? id : options.documentTitle;
    return '$_autosavePrefix$key';
  }

  web.Storage? get _storage {
    try {
      return web.window.localStorage;
    } catch (_) {
      return null;
    }
  }

  void _scheduleAutosave() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final interaction = _interaction;
    interaction.autosaveTimer?.cancel();
    interaction.autosaveTimer = Timer(_autosaveDelay, () {
      interaction.autosaveTimer = null;
      if (!_destroyed && _dirty) _writeAutosave();
    });
  }

  void _writeAutosave() {
    final storage = _storage;
    if (storage == null) return;
    try {
      final bytes = createBinaryDocumentSerializer().encode(editorState.state);
      storage.setItem(
        _autosaveKey,
        jsonEncode({
          'v': 1,
          'title': documentTitle,
          'savedAt': DateTime.now().millisecondsSinceEpoch,
          'data': bytesToBase64(bytes),
        }),
      );
    } catch (_) {
      // Quota exceeded or storage disabled: autosave is best effort.
    }
  }

  void _clearAutosave() {
    _interaction.autosaveTimer?.cancel();
    _interaction.autosaveTimer = null;
    try {
      _storage?.removeItem(_autosaveKey);
    } catch (_) {}
    _interaction.recoveryBanner?.remove();
    _interaction.recoveryBanner = null;
  }

  /// Offers the autosaved version when it differs from the mounted document.
  bool _offerAutosaveRecovery() {
    if (_mode != TaleweaverEditorMode.editor) return false;
    final storage = _storage;
    if (storage == null) return false;
    String? raw;
    try {
      raw = storage.getItem(_autosaveKey);
    } catch (_) {
      return false;
    }
    if (raw == null || raw.isEmpty) return false;
    State recovered;
    String title;
    DateTime savedAt;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final bytes = base64ToBytes(decoded['data'] as String);
      if (bytes == null) return false;
      recovered = createBinaryDocumentSerializer().decode(bytes);
      title = decoded['title'] as String? ?? options.documentTitle;
      savedAt = DateTime.fromMillisecondsSinceEpoch(decoded['savedAt'] as int);
      final current = bytesToBase64(
          createBinaryDocumentSerializer().encode(editorState.state));
      if (current == decoded['data']) return false;
    } catch (_) {
      _clearAutosave();
      return false;
    }
    _interaction.recoveryBanner?.remove();
    final banner = _element('div', 'tw-editor__recovery')
      ..setAttribute('role', 'status')
      ..setAttribute('data-testid', 'tw-recovery-banner');
    String two(int v) => v.toString().padLeft(2, '0');
    final when =
        '${two(savedAt.day)}/${two(savedAt.month)} às ${two(savedAt.hour)}:${two(savedAt.minute)}';
    final recover = _dialogButton('Recuperar documento')
      ..setAttribute('data-testid', 'tw-recover-apply');
    final discard = _dialogButton('Descartar', secondary: true)
      ..setAttribute('data-testid', 'tw-recover-discard');
    recover.addEventListener(
        'click',
        ((web.Event _) {
          banner.remove();
          _interaction.recoveryBanner = null;
          replaceDocument(_editorStateForImportedDelta(recovered));
          setDocumentTitle(title);
          _dirty = true;
          _setSaveState('Documento recuperado');
          focus();
        }).toJS);
    discard.addEventListener('click', ((web.Event _) => _clearAutosave()).toJS);
    banner
      ..appendChild(_element('strong', null, 'Recuperar documento'))
      ..appendChild(_element('span', null,
          'Há uma versão não salva de "$title" de $when neste navegador.'))
      ..appendChild(recover)
      ..appendChild(discard);
    _workspace.insertBefore(banner, _workspace.firstChild);
    _interaction.recoveryBanner = banner;
    return true;
  }
}
