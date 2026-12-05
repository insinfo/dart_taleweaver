import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/builtin_attrs.dart';
import 'package:taleweaver/src/core/editor/atomic_marks.dart';
import 'package:taleweaver/src/core/editor/block_parent_lookup.dart';
import 'package:taleweaver/src/core/editor/document_io.dart';
import 'package:taleweaver/src/core/editor/edit.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/extensions.dart';
import 'package:taleweaver/src/core/editor/foreign_change.dart';
import 'package:taleweaver/src/core/editor/inline_format_keys.dart';
import 'package:taleweaver/src/core/editor/reconcile_foreign_change.dart';
import 'package:taleweaver/src/core/editor/typing_attrs.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/extract_text.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/mark_ranges.dart';
import 'package:taleweaver/src/core/state/ops/extract_fragment.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/serialize/document_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/fragment_clip.dart';
import 'package:taleweaver/src/core/state/serialize/html_node.dart';
import 'package:taleweaver/src/core/state/serialize/serializer_registry.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

class _MentionInterpreter extends AttrInterpreter {
  @override
  String get attrKey => 'mention';

  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => const Style();

  @override
  MarkSpec get mark => const MarkSpec(
        inclusive: false,
        exclusive: true,
        atomic: true,
      );
}

class _TagInterpreter extends AttrInterpreter {
  @override
  String get attrKey => 'tag';

  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => const Style();

  @override
  MarkSpec get mark => const MarkSpec(
        inclusive: false,
        exclusive: false,
        atomic: false,
      );
}

class _FakeHtmlNode implements HtmlNode {
  @override
  final HtmlNodeKind kind;
  @override
  final String tagName;
  @override
  final String data;
  @override
  final List<HtmlNode> childNodes;

  const _FakeHtmlNode.element(this.tagName, this.childNodes)
      : kind = HtmlNodeKind.element,
        data = '';

  const _FakeHtmlNode.text(this.data)
      : kind = HtmlNodeKind.text,
        tagName = '',
        childNodes = const [];

  @override
  List<HtmlNode> get children =>
      childNodes.where((n) => n.kind == HtmlNodeKind.element).toList();

  @override
  String? getAttribute(String name) => null;

  @override
  String? getStyleProperty(String prop) => null;
}

AttrRegistry _makeRegistry() {
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  reg.register(_MentionInterpreter());
  reg.register(_TagInterpreter());
  return reg;
}

void main() {
  group('Mutable Editor shell', () {
    test(
        'dispatch updates in place, notifies subscribers, and queues re-entrant dispatches',
        () {
      final editor = createEditor(EditorConfig(attrRegistry: _makeRegistry()));
      final log = <String>[];
      var triggeredSecond = false;

      final off = editor.subscribe((change) {
        log.add('listener:${change.action.runtimeType}');
        if (!triggeredSecond && change.action is InsertTextAction) {
          triggeredSecond = true;
          editor.dispatch(const InsertTextAction('!'));
          log.add('after-queued-call');
        }
      });

      editor.dispatch(const InsertTextAction('Hi'));
      off();

      expect(log, [
        'listener:InsertTextAction',
        'after-queued-call',
        'listener:InsertTextAction',
      ]);
      final pId = editor.selection.focus.blockId;
      final text = extractText(
        editor.document,
        Span(
          anchor: Position(blockId: pId, offset: 0),
          focus: Position(blockId: pId, offset: 3),
        ),
      );
      expect(text, 'Hi!');
    });

    test('dispatch rolls back fields on throw and does not notify subscribers',
        () {
      final editor = createEditor(EditorConfig(attrRegistry: _makeRegistry()));
      editor.dispatch(const InsertTextAction('Hello'));
      final beforeDoc = editor.document;
      final beforeSel = editor.selection;
      var notified = false;
      editor.subscribe((_) => notified = true);

      expect(
        () => editor.dispatch(TransactionAction((tx) {
          tx.dispatch(const InsertTextAction(' world'));
          throw StateError('boom');
        })),
        throwsStateError,
      );

      expect(notified, isFalse);
      expect(identical(editor.document, beforeDoc), isTrue);
      expect(editor.selection, beforeSel);
    });

    test(
        'setConfig rejects registry change and invalid keymap, accepts valid updates',
        () {
      final reg = _makeRegistry();
      final editor = createEditor(EditorConfig(attrRegistry: reg));

      expect(
        () => editor.setConfig(EditorConfig(attrRegistry: _makeRegistry())),
        throwsStateError,
      );
      expect(
        () => editor.setConfig(
          EditorConfig(
            attrRegistry: reg,
            extensions: const EditorExtensions(keymap: {'BadMod-a': null}),
          ),
        ),
        throwsArgumentError,
      );

      editor.setConfig(
          EditorConfig(attrRegistry: reg, suggestingAuthor: 'alice'));
      expect(editor.config.suggestingAuthor, 'alice');
    });

    test('toEditorState and Editor.fromState round-trip state cleanly', () {
      final editor = createEditor(EditorConfig(attrRegistry: _makeRegistry()));
      editor.dispatch(const InsertTextAction('Roundtrip'));
      final snap = editor.toEditorState();
      final restored = Editor.fromState(snap, editor.config);
      expect(identical(restored.document, editor.document), isTrue);
      expect(restored.selection, editor.selection);
      expect(restored.lastChange, editor.lastChange);
    });
  });

  group('SetMarkAction, RemoveMarkAction, InsertLineBreakAction, PasteAction',
      () {
    test('exclusive and non-exclusive marks apply, replace, and remove cleanly',
        () {
      final reg = _makeRegistry();
      final editor = createEditor(EditorConfig(attrRegistry: reg));
      editor.dispatch(const InsertTextAction('hello world'));
      final pId = editor.selection.focus.blockId;
      final span = Span(
        anchor: Position(blockId: pId, offset: 0),
        focus: Position(blockId: pId, offset: 5),
      );

      editor.dispatch(SetMarkAction(key: 'tag', value: 'a', span: span));
      editor.dispatch(SetMarkAction(key: 'tag', value: 'b', span: span));
      var ranges = getMarkRanges(editor.document, 'tag');
      expect(ranges.length, 2);

      editor.dispatch(
        SetMarkAction(key: 'tag', value: 'c', replace: 'a', span: span),
      );
      ranges = getMarkRanges(editor.document, 'tag');
      expect(ranges.map((r) => r.value).toSet(), {'b', 'c'});

      editor.dispatch(RemoveMarkAction(key: 'tag', value: 'b', span: span));
      ranges = getMarkRanges(editor.document, 'tag');
      expect(ranges.map((r) => r.value).toList(), ['c']);

      editor.dispatch(RemoveMarkAction(key: 'tag', span: span));
      expect(getMarkRanges(editor.document, 'tag'), isEmpty);
    });

    test('InsertLineBreakAction inserts hard-break embed and advances caret',
        () {
      final editor = createEditor(EditorConfig(attrRegistry: _makeRegistry()));
      editor.dispatch(const InsertTextAction('ab'));
      final pId = editor.selection.focus.blockId;
      editor.dispatch(
        SetSelectionAction(
          Span(
            anchor: Position(blockId: pId, offset: 1),
            focus: Position(blockId: pId, offset: 1),
          ),
        ),
      );
      editor.dispatch(const InsertLineBreakAction());
      expect(editor.selection.focus.offset, 2);
      final items = getBlock(editor.document, pId)!.inlineContent!.items;
      expect(
        items.any((i) => i is EmbedItem && i.embedType == hardBreakEmbedType),
        isTrue,
      );
    });

    test('PasteAction routes clip -> html -> plain text', () {
      final reg = _makeRegistry();
      // Build a bold clip fragment.
      final src = createEditor(EditorConfig(attrRegistry: reg));
      src.dispatch(const InsertTextAction('Bold'));
      final srcP = src.selection.focus.blockId;
      src.dispatch(
        SetSelectionAction(
          Span(
            anchor: Position(blockId: srcP, offset: 0),
            focus: Position(blockId: srcP, offset: 4),
          ),
        ),
      );
      src.dispatch(const ToggleStyleAction('bold'));
      final frag = extractFragment(src.document, src.selection);
      final clip = encodeFragmentClip(frag);

      // Priority 1: clip
      final dest = createEditor(EditorConfig(attrRegistry: reg));
      dest.dispatch(PasteAction(clip: clip, text: 'fallback'));
      final destP = dest.selection.focus.blockId;
      final clipItem = getBlock(dest.document, destP)!
          .inlineContent!
          .items
          .first as TextItem;
      expect(clipItem.text, 'Bold');
      expect(clipItem.attrs['bold'], isTrue);

      // Priority 2: html via htmlParser
      HtmlNode parseSimple(String html) => _FakeHtmlNode.element('BODY', [
            _FakeHtmlNode.element('P', [
              _FakeHtmlNode.element('EM', [_FakeHtmlNode.text(html)]),
            ]),
          ]);
      final htmlEditor = createEditor(
        EditorConfig(attrRegistry: reg, htmlParser: parseSimple),
      );
      htmlEditor.dispatch(const PasteAction(html: 'Ital', text: 'fallback'));
      final htmlP = htmlEditor.selection.focus.blockId;
      final htmlItem = getBlock(htmlEditor.document, htmlP)!
          .inlineContent!
          .items
          .first as TextItem;
      expect(htmlItem.text, 'Ital');
      expect(htmlItem.attrs['italic'], isTrue);

      // Priority 3: plain text & PasteTextAction compatibility
      final plainEditor = createEditor(EditorConfig(attrRegistry: reg));
      plainEditor.dispatch(const PasteTextAction('Plain'));
      final plainP = plainEditor.selection.focus.blockId;
      expect(
        (getBlock(plainEditor.document, plainP)!.inlineContent!.items.first
                as TextItem)
            .text,
        'Plain',
      );
    });
  });

  group('Typing attrs & atomic marks', () {
    test(
        'collapsed toggle stores typing attrs and next typed text inherits them',
        () {
      final editor = createEditor(EditorConfig(attrRegistry: _makeRegistry()));
      editor.dispatch(const ToggleStyleAction('bold'));
      expect(editor.storedAttrs?['bold'], isTrue);
      expect(getTypingAttrs(editor)['bold'], isTrue);

      editor.dispatch(const InsertTextAction('X'));
      expect(editor.storedAttrs, isNull);
      final pId = editor.selection.focus.blockId;
      final item = getBlock(editor.document, pId)!.inlineContent!.items.single
          as TextItem;
      expect(item.text, 'X');
      expect(item.attrs['bold'], isTrue);

      final rep = replacementAttrs(
        editor.document,
        Position(blockId: pId, offset: 0),
        Position(blockId: pId, offset: 1),
      );
      expect(rep['bold'], isTrue);
    });

    test(
        'atomic marks keep caret out of interior and expand range/delete spans',
        () {
      final reg = _makeRegistry();
      final editor = createEditor(EditorConfig(attrRegistry: reg));
      editor.dispatch(const InsertTextAction('hi @Anna!'));
      final pId = editor.selection.focus.blockId;
      final mentionSpan = Span(
        anchor: Position(blockId: pId, offset: 3),
        focus: Position(blockId: pId, offset: 8),
      );
      editor.dispatch(
        SetMarkAction(key: 'mention', value: 'u1', span: mentionSpan),
      );

      // Place caret at start edge (3), then step into interior (4) -> jumps to end (8)
      editor.dispatch(
        SetSelectionAction(
          Span(
            anchor: Position(blockId: pId, offset: 3),
            focus: Position(blockId: pId, offset: 3),
          ),
        ),
      );
      editor.dispatch(
        SetSelectionAction(
          Span(
            anchor: Position(blockId: pId, offset: 4),
            focus: Position(blockId: pId, offset: 4),
          ),
        ),
      );
      expect(editor.selection.focus.offset, 8);

      // expandSpanOverAtomicMarks grows partial overlap to cover full [3, 8]
      final expanded = expandSpanOverAtomicMarks(
        editor.document,
        Span(
          anchor: Position(blockId: pId, offset: 5),
          focus: Position(blockId: pId, offset: 9),
        ),
      );
      expect(expanded.anchor.offset, 3);
      expect(expanded.focus.offset, 9);
    });
  });

  group('Foreign change rebasing, Document IO, and helpers', () {
    test(
        'ApplyForeignChangeAction rebases caret with assoc -1 and updates history',
        () {
      final editor = createEditor(EditorConfig(attrRegistry: _makeRegistry()));
      editor.dispatch(const InsertTextAction('world'));
      final pId = editor.selection.focus.blockId;
      // Place caret at offset 0
      editor.dispatch(
        SetSelectionAction(
          Span(
            anchor: Position(blockId: pId, offset: 0),
            focus: Position(blockId: pId, offset: 0),
          ),
        ),
      );
      // Simulate peer inserting "hello " at offset 0 directly into underlying doc
      final remote = insertText(
        editor.document,
        Position(blockId: pId, offset: 0),
        'hello ',
        const {},
      );
      editor.dispatch(ApplyForeignChangeAction(remote.dirtyIds));
      // Assoc -1: caret at 0 stays at 0 when peer inserts at 0.
      expect(editor.selection.focus.offset, 0);
      expect(
          identical(editor.history.currentDocument, editor.document), isTrue);
      expect(editor.lastChange, isNotNull);

      // reconcileEditorForeignChange also updates document & clears transient state
      reconcileEditorForeignChange(editor, {pId});
      expect(editor.targetX, isNull);

      // Grapheme snapping snaps back inside combining sequence
      expect(
        snapOffsetToGrapheme([const TextItem(text: 'a\u0301b')], 1),
        0,
      );
      expect(
        snapOffsetToGrapheme([const TextItem(text: 'a\u0301b')], 2),
        2,
      );
    });

    test('exportDocument and loadDocument round-trip binary format', () {
      final registry = createDefaultSerializerRegistry();
      final config = EditorConfig(attrRegistry: _makeRegistry());
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('Saved text'));

      final bytes = exportDocument(editor, 'taleweaver-binary', registry);
      final loaded = loadDocument(bytes, 'taleweaver-binary', registry, config);
      final pId = loaded.selection.focus.blockId;
      expect(
        (getBlock(loaded.document, pId)!.inlineContent!.items.single
                as TextItem)
            .text,
        'Saved text',
      );

      expect(
        () => exportDocument(editor, 'unknown-fmt', registry),
        throwsA(isA<UnknownSerializerFormatError>()),
      );
    });

    test(
        'inlineFormatAttrKeys includes textTransform and makeBlockParentLookup returns parent',
        () {
      expect(inlineFormatAttrKeys, contains('textTransform'));
      final editor = createEditor(EditorConfig(attrRegistry: _makeRegistry()));
      final lookup = makeBlockParentLookup(editor.document);
      final pId = editor.selection.focus.blockId;
      expect(lookup(pId), editor.document.rootId);
      expect(lookup(editor.document.rootId), isNull);
    });

    test('applyEdit applies SelectionView hints properly', () {
      final editor = createEditor(EditorConfig(attrRegistry: _makeRegistry()));
      applyEdit(
        editor,
        const Edit(
          view: SelectionView(
            caretPageHint: 2,
            caretAffinity: 'before',
            anchorAffinity: 'after',
            targetX: 120.0,
          ),
        ),
      );
      expect(editor.caretPageHint, 2);
      expect(editor.caretAffinity, 'before');
      expect(editor.anchorAffinity, 'after');
      expect(editor.targetX, 120.0);
      expect(seedAnchorAffinity(editor), 'after');
    });
  });
}
