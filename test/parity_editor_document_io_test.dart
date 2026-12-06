// Parity port of `editor/document-io.test.ts`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/document_io.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/foreign_change.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/serialize/binary_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/document_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/serializer_registry.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';
import 'support/editor_core_helpers.dart';

String _docText(State document) {
  final parts = <String>[];
  void collect(BlockId id) {
    final block = getBlock(document, id);
    if (block == null) return;
    if (block.inlineContent != null) {
      parts.add(block.inlineContent!.items
          .map((it) => it is TextItem ? it.text : '')
          .join());
      return;
    }
    var child = block.firstChildId;
    while (child != null) {
      collect(child);
      child = getBlock(document, child)?.nextSiblingId;
    }
  }

  collect(document.rootId);
  return parts.join('\n');
}

State _twoParagraphDocument() => buildDocument(rootId: 'root', blocks: [
      buildBlock(
          id: 'root', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
      buildBlock(
        id: 'p1',
        type: 'paragraph',
        parentId: 'root',
        nextSiblingId: 'p2',
        inlineContent: inlineContent([text('alpha')]),
      ),
      buildBlock(
        id: 'p2',
        type: 'paragraph',
        parentId: 'root',
        prevSiblingId: 'p1',
        inlineContent: inlineContent([text('beta')]),
      ),
    ]);

State _sectionWrappedDocument() => buildDocument(rootId: 'sw-root', blocks: [
      buildBlock(
          id: 'sw-root',
          type: 'document',
          firstChildId: 'sw-section',
          lastChildId: 'sw-section'),
      buildBlock(
          id: 'sw-section',
          type: 'section',
          parentId: 'sw-root',
          firstChildId: 'sw-para',
          lastChildId: 'sw-para'),
      buildBlock(
        id: 'sw-para',
        type: 'paragraph',
        parentId: 'sw-section',
        inlineContent: inlineContent([text('inner')]),
      ),
    ]);

void main() {
  group('document-io — exportDocument / loadDocument', () {
    test('export → load round-trip preserves the document', () {
      final editor = createEditor(config, document: _twoParagraphDocument());
      final reg = createDefaultSerializerRegistry();
      final bytes = exportDocument(editor, binaryFormat, reg);
      final loaded = loadDocument(bytes, binaryFormat, reg, config);
      expect(loaded.document.rootId, editor.document.rootId);
      expect(_docText(loaded.document), _docText(editor.document));
      expect(_docText(loaded.document), 'alpha\nbeta');
    });

    test(
        'loadDocument places a valid collapsed initial caret on a content leaf',
        () {
      final editor = createEditor(config, document: _twoParagraphDocument());
      final reg = createDefaultSerializerRegistry();
      final loaded = loadDocument(
          exportDocument(editor, binaryFormat, reg), binaryFormat, reg, config);
      final sel = loaded.selection;
      expect(sel.anchor.blockId, sel.focus.blockId);
      expect(sel.anchor.offset, sel.focus.offset);
      expect(sel.anchor.offset, 0);
      final caretBlock = getBlock(loaded.document, sel.anchor.blockId);
      expect(caretBlock, isNotNull);
      expect(caretBlock!.inlineContent, isNotNull);
    });

    test(
        'loadDocument gives a fresh, independent History (cannot undo into '
        'the exporting edits)', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('history'));
      expect(editor.history.canUndo, isTrue);
      final reg = createDefaultSerializerRegistry();
      final loaded = loadDocument(
          exportDocument(editor, binaryFormat, reg), binaryFormat, reg, config);
      expect(loaded.history.canUndo, isFalse);
      expect(loaded.history.canRedo, isFalse);
    });

    test(
        'loadDocument yields a live, editable editor (INSERT_TEXT round-trips '
        'through the full pipeline)', () {
      final editor = createEditor(config, document: _twoParagraphDocument());
      final reg = createDefaultSerializerRegistry();
      final loaded = loadDocument(
          exportDocument(editor, binaryFormat, reg), binaryFormat, reg, config);
      final caretBlockId = loaded.selection.anchor.blockId;
      loaded.dispatch(const InsertTextAction('X'));
      expect(getBlock(loaded.document, caretBlockId), isNotNull);
      expect(getTextOf(loaded.document, caretBlockId), 'Xalpha');
    });

    test(
        'exportDocument throws UnknownSerializerFormatError for an '
        'unregistered format', () {
      final editor = createEditor(config);
      expect(
          () =>
              exportDocument(editor, binaryFormat, createSerializerRegistry()),
          throwsA(isA<UnknownSerializerFormatError>()));
    });

    test(
        'loadDocument throws UnknownSerializerFormatError for an unregistered '
        'format', () {
      final editor = createEditor(config);
      final full = createDefaultSerializerRegistry();
      final bytes = full.get(binaryFormat)!.encode(editor.document) as Object;
      expect(
          () => loadDocument(
              bytes, binaryFormat, createSerializerRegistry(), config),
          throwsA(isA<UnknownSerializerFormatError>()));
    });

    test('loadDocument throws MalformedDocumentError for malformed wire data',
        () {
      // TS feeds a genuine (empty) Yjs update with no meta.rootId; the Dart
      // wire format is the TwDoc JSON, so the analogue is a well-formed
      // payload that seeds no rootId.
      final reg = createDefaultSerializerRegistry();
      final noRoot = Uint8List.fromList(utf8.encode(jsonEncode({
        'blocks': <String, dynamic>{},
        'meta': <String, dynamic>{},
      })));
      expect(() => loadDocument(noRoot, binaryFormat, reg, config),
          throwsA(isA<MalformedDocumentError>()));
    });
  });

  group('initialSelectionForDocument — robust caret derivation', () {
    test('empty document: caret on the seeded paragraph (a content leaf)', () {
      final editor = createEditor(config);
      final sel = editor.selection;
      expect(sel.anchor.blockId, sel.focus.blockId);
      expect(sel.anchor.offset, 0);
      final block = getBlock(editor.document, sel.anchor.blockId);
      expect(block, isNotNull);
      expect(block!.inlineContent, isNotNull);
    });

    test('collapsed caret on the first content leaf of a two-paragraph doc',
        () {
      final sel = initialSelectionForDocument(_twoParagraphDocument());
      expect(sel.anchor.blockId, sel.focus.blockId);
      expect(sel.anchor.blockId, const BlockId('p1'));
      expect(sel.anchor.offset, 0);
    });

    test(
        'caret lands on the inner paragraph, NOT a container first child '
        '(section-wrapped)', () {
      final document = _sectionWrappedDocument();
      final sel = initialSelectionForDocument(document);
      expect(sel.anchor.blockId, const BlockId('sw-para'));
      expect(sel.anchor.blockId, isNot(const BlockId('sw-section')));
      expect(sel.anchor.offset, 0);
      expect(getBlock(document, sel.anchor.blockId)!.inlineContent, isNotNull);
      expect(sel, caret(const BlockId('sw-para'), 0));
    });
  });
}
