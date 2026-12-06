// Port of `packages/core/src/state/root-id-cache.test.ts`.
//
// Adaptation: the Dart `getEmbedContentIds` / `getTemplateContentIds` scan
// the side-table on demand (no observer-maintained cache), so the root-only
// and add/remove/undo contracts are asserted through them; the
// recompute-counter (perf-shape) cases have no counterpart.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_schema.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

List<String> _ids(Set<BlockId> s) => [for (final b in s) b.value]..sort();

/// Raw side-table fields for a root body `type` (optionally with children).
Map<String, dynamic> _fields(String type,
        {String? parent, String? first, String? last, String? txt}) =>
    {
      BlockFields.type: type,
      BlockFields.attrs: <String, dynamic>{},
      BlockFields.parentId: parent,
      BlockFields.prevSiblingId: null,
      BlockFields.nextSiblingId: null,
      BlockFields.firstChildId: first,
      BlockFields.lastChildId: last,
      BlockFields.inlineContent:
          txt == null ? null : InlineContent([TextItem(text: txt)]),
    };

State _docWith(
        {List<String> embeds = const [], List<String> tpls = const []}) =>
    buildDocument(
      rootId: 'root',
      blocks: [buildBlock(id: 'root', type: 'document')],
      embedContents: [
        for (final id in embeds)
          buildBlock(
              id: id,
              type: 'paragraph',
              inlineContent: inlineContent([text('a')])),
      ],
      templateContents: [
        for (final id in tpls)
          buildBlock(
              id: id,
              type: 'header-body',
              inlineContent: inlineContent([text('a')])),
      ],
    );

void main() {
  group('root-id-cache: #313 root-only contract preserved', () {
    test('getEmbedContentIds yields ONLY the root of a multi-level embed body',
        () {
      final d = buildDocument(rootId: 'root', blocks: [
        buildBlock(id: 'root', type: 'document'),
      ], embedContents: [
        buildBlock(
            id: 'emb-root',
            type: 'body-container',
            firstChildId: 'c1',
            lastChildId: 'c2'),
        buildBlock(
            id: 'c1',
            type: 'paragraph',
            parentId: 'emb-root',
            nextSiblingId: 'c2',
            inlineContent: inlineContent([text('first')])),
        buildBlock(
            id: 'c2',
            type: 'paragraph',
            parentId: 'emb-root',
            prevSiblingId: 'c1',
            inlineContent: inlineContent([text('second')])),
      ]);
      expect(_ids(getEmbedContentIds(d)), ['emb-root']);
    });

    test(
        'getTemplateContentIds yields ONLY the root of a multi-level template body',
        () {
      final d = buildDocument(rootId: 'root', blocks: [
        buildBlock(id: 'root', type: 'document'),
      ], templateContents: [
        buildBlock(
            id: 'tpl-root',
            type: 'header-body',
            firstChildId: 'h1',
            lastChildId: 'h2'),
        buildBlock(
            id: 'h1',
            type: 'paragraph',
            parentId: 'tpl-root',
            nextSiblingId: 'h2',
            inlineContent: inlineContent([text('first')])),
        buildBlock(
            id: 'h2',
            type: 'paragraph',
            parentId: 'tpl-root',
            prevSiblingId: 'h1',
            inlineContent: inlineContent([text('second')])),
      ]);
      expect(_ids(getTemplateContentIds(d)), ['tpl-root']);
    });

    test('yields a single-level leaf root and an empty set when empty', () {
      expect(
          _ids(getEmbedContentIds(_docWith(embeds: ['fn-leaf']))), ['fn-leaf']);
      final empty = _docWith();
      expect(getEmbedContentIds(empty), isEmpty);
      expect(getTemplateContentIds(empty), isEmpty);
    });

    test('yields both roots when two sibling roots exist', () {
      expect(_ids(getEmbedContentIds(_docWith(embeds: ['fn-1', 'fn-2']))),
          ['fn-1', 'fn-2']);
    });
  });

  group('root-id-cache: invalidation across add/remove', () {
    test('includes a newly added root and drops a removed root (embed)', () {
      final d = _docWith(embeds: ['fn-1']);
      expect(_ids(getEmbedContentIds(d)), ['fn-1']);
      applyOperation(d, (doc) {
        doc.setEmbedContentMap(
            'fn-2', _fields('footnote-body', first: 'fn-2-p', last: 'fn-2-p'));
        doc.setEmbedContentMap(
            'fn-2-p', _fields('paragraph', parent: 'fn-2', txt: 'b'));
      });
      expect(_ids(getEmbedContentIds(d)), ['fn-1', 'fn-2']);
      applyOperation(d, (doc) => doc.deleteEmbedContent('fn-1'));
      expect(_ids(getEmbedContentIds(d)), ['fn-2']);
    });

    test('includes a newly added root and drops a removed root (template)', () {
      final d = _docWith(tpls: ['tpl-1']);
      expect(_ids(getTemplateContentIds(d)), ['tpl-1']);
      applyOperation(d, (doc) {
        doc.setTemplateContentMap(
            'tpl-2', _fields('header-body', first: 'tpl-2-p', last: 'tpl-2-p'));
        doc.setTemplateContentMap(
            'tpl-2-p', _fields('paragraph', parent: 'tpl-2', txt: 'b'));
      });
      expect(_ids(getTemplateContentIds(d)), ['tpl-1', 'tpl-2']);
      applyOperation(d, (doc) => doc.deleteTemplateContent('tpl-1'));
      expect(_ids(getTemplateContentIds(d)), ['tpl-2']);
    });

    test('excludes a non-root child added to a body', () {
      final d = buildDocument(rootId: 'root', blocks: [
        buildBlock(id: 'root', type: 'document'),
      ], embedContents: [
        buildBlock(id: 'fn-root', type: 'body-container'),
      ]);
      expect(_ids(getEmbedContentIds(d)), ['fn-root']);
      applyOperation(d, (doc) {
        doc.setEmbedContentMap(
            'fn-child', _fields('paragraph', parent: 'fn-root', txt: 'child'));
        doc.embedContents['fn-root']![BlockFields.firstChildId] = 'fn-child';
        doc.embedContents['fn-root']![BlockFields.lastChildId] = 'fn-child';
      });
      expect(_ids(getEmbedContentIds(d)), ['fn-root']);
    });
  });

  group('root-id-cache: invalidation across UNDO/REDO', () {
    test(
        'reflects a resurrected embed root after undo, and re-removal after redo',
        () {
      final d = _docWith(embeds: ['fn-1']);
      expect(_ids(getEmbedContentIds(d)), ['fn-1']);
      final h = createHistory(d);
      h.beginCapture();
      applyOperation(d, (doc) => doc.deleteEmbedContent('fn-1'));
      h.commit();
      expect(getEmbedContentIds(d), isEmpty);
      expect(h.undo(), isNotNull);
      expect(_ids(getEmbedContentIds(d)), ['fn-1']);
      expect(h.redo(), isNotNull);
      expect(getEmbedContentIds(d), isEmpty);
    });

    test('reflects a resurrected template root after undo', () {
      final d = _docWith(tpls: ['tpl-1']);
      expect(_ids(getTemplateContentIds(d)), ['tpl-1']);
      final h = createHistory(d);
      h.beginCapture();
      applyOperation(d, (doc) => doc.deleteTemplateContent('tpl-1'));
      h.commit();
      expect(getTemplateContentIds(d), isEmpty);
      expect(h.undo(), isNotNull);
      expect(_ids(getTemplateContentIds(d)), ['tpl-1']);
    });
  });

  group('root-id-cache: recompute-counter (perf shape)', () {
    const reason = 'the Dart root-id sets are scanned on demand (no '
        'observer-maintained cache / recompute counter)';
    test('N main-tree keystrokes trigger 0 embed/template root-set recomputes',
        () {
      // Behavioural part: keystrokes leave the root sets unchanged.
      final d = buildDocument(rootId: 'root', blocks: [
        buildBlock(
            id: 'root', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'root',
            inlineContent: inlineContent([text('x')])),
      ], embedContents: [
        buildBlock(
            id: 'fn-1',
            type: 'paragraph',
            inlineContent: inlineContent([text('a')])),
      ]);
      var s = d;
      for (var i = 0; i < 5; i++) {
        s = insertText(s, createPosition(const BlockId('p'), 0), 'k', const {})
            .state;
      }
      expect(_ids(getEmbedContentIds(s)), ['fn-1']);
      expect(getTemplateContentIds(s), isEmpty);
    });
    test("editing an embed BODY's text (not key-set) triggers 0 recomputes",
        () {},
        skip: reason);
    test(
        "exactly ONE root add triggers exactly ONE recompute of that map's set",
        () {},
        skip: reason);
    test(
        "exactly ONE root remove triggers exactly ONE recompute of that map's set",
        () {},
        skip: reason);
  });
}
