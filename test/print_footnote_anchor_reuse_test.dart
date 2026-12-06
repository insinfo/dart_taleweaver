// FN-8 in production — port of TS `nav/footnote-anchor-reuse.test.ts`
// through the print drivers: an incremental layout renders against the
// previous cycle's full `RenderOutput` (`renderStateIncremental(prev: …)`),
// so a text edit to a NON-anchor block reuses the cached footnote anchor
// list BY REFERENCE (the O(N) `collectFootnoteAnchors` walk is skipped),
// while an edit to an anchor host re-collects it.
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/render/render_pipeline.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart'
    show footnoteAnchorEmbedType;
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

const _cfg = PrintLayoutConfig(
    pageSize: PrintPageSize(320, 200),
    margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0));

InlineItem _anchor(String body) => EmbedItem(
    embedType: footnoteAnchorEmbedType, properties: {'contentBlockId': body});

/// `p0` anchors `fa`, `p2` anchors `fb`; `p1` is anchor-free.
State _doc({String p0 = 'abc', String p1 = 'xyz', bool secondAnchor = true}) =>
    buildDoc([
      const B('doc', 'document'),
      B('p0', 'paragraph',
          parent: 'doc',
          inline: InlineContent([TextItem(text: p0), _anchor('fa')])),
      B('p1', 'paragraph', parent: 'doc', inline: txt(p1)),
      B('p2', 'paragraph',
          parent: 'doc',
          inline: InlineContent([
            const TextItem(text: 'def'),
            if (secondAnchor) _anchor('fb'),
          ])),
    ], embedContents: [
      const B('fa', 'footnote-body'),
      B('fa-p', 'paragraph', parent: 'fa', inline: txt('note a')),
      const B('fb', 'footnote-body'),
      B('fb-p', 'paragraph', parent: 'fb', inline: txt('note b')),
    ]);

List<String> _markers(List<PageBox> pages) => [
      for (final p in pages)
        for (final c in p.footnoteSlot?.children ?? const <LayoutBox>[])
          if (c is MarkerBox) c.text,
    ];

void main() {
  group('LayoutDriver threads the previous RenderOutput (FN-8)', () {
    test('a text edit to a NON-anchor block reuses the anchor array', () {
      final driver = driverFor(_cfg);
      driver.layout(_doc());
      final prev = driver.lastRenderOutput!;
      expect(prev.footnoteAnchors, hasLength(2));

      final pages = driver.layout(_doc(p1: 'xyzd'), dirtyIds: {bid('p1')});
      final next = driver.lastRenderOutput!;
      expect(identical(next.footnoteAnchors, prev.footnoteAnchors), isTrue);
      expect(identical(next.footnoteNumbers, prev.footnoteNumbers), isTrue);
      // The reused numbering still drives the slot markers.
      expect(_markers(pages), ['1.', '2.']);
    });

    test('an edit to an anchor host re-collects the anchors', () {
      final driver = driverFor(_cfg);
      driver.layout(_doc());
      final prev = driver.lastRenderOutput!;
      driver.layout(_doc(p0: 'abcd'), dirtyIds: {bid('p0')});
      expect(
          identical(
              driver.lastRenderOutput!.footnoteAnchors, prev.footnoteAnchors),
          isFalse);
    });

    test('removing an anchor drops it from the reused cycle', () {
      final driver = driverFor(_cfg);
      driver.layout(_doc());
      final pages =
          driver.layout(_doc(secondAnchor: false), dirtyIds: {bid('p2')});
      expect(driver.lastRenderOutput!.footnoteAnchors.map((a) => a.blockId),
          [bid('p0')]);
      expect(_markers(pages), ['1.']);
    });

    test('an incremental layout equals a fresh one', () {
      final driver = driverFor(_cfg);
      driver.layout(_doc());
      final incremental =
          driver.layout(_doc(p1: 'xyz more'), dirtyIds: {bid('p1')});
      final fresh = driverFor(_cfg).layout(_doc(p1: 'xyz more'));
      expect(incremental.length, fresh.length);
      expect(_markers(incremental), _markers(fresh));
    });
  });

  group('VirtualLayoutTree threads the previous RenderOutput (FN-8)', () {
    test('updateState with a non-anchor edit reuses the anchor array', () {
      final tree = VirtualLayoutTree(state: _doc(), driver: driverFor(_cfg));
      final prev = tree.lastRenderOutput!;
      tree.updateState(_doc(p1: 'xyzd'), dirtyIds: {bid('p1')});
      final next = tree.lastRenderOutput!;
      expect(identical(next.footnoteAnchors, prev.footnoteAnchors), isTrue);
      expect(_markers(tree.allPages()), ['1.', '2.']);
    });

    test('updateState with an anchor-host edit re-collects the anchors', () {
      final tree = VirtualLayoutTree(state: _doc(), driver: driverFor(_cfg));
      final prev = tree.lastRenderOutput!;
      tree.updateState(_doc(p0: 'abcd'), dirtyIds: {bid('p0')});
      expect(
          identical(
              tree.lastRenderOutput!.footnoteAnchors, prev.footnoteAnchors),
          isFalse);
    });

    test('updateState without dirty ids renders from scratch', () {
      final tree = VirtualLayoutTree(state: _doc(), driver: driverFor(_cfg));
      final prev = tree.lastRenderOutput!;
      tree.updateState(_doc(p1: 'xyzd'));
      expect(
          identical(
              tree.lastRenderOutput!.footnoteAnchors, prev.footnoteAnchors),
          isFalse);
    });
  });

  group('renderCascadedCycle', () {
    final registry = createDefaultComponentRegistry();

    test('reuses unchanged subtrees and the anchor list with prev + dirtyIds',
        () {
      final first = renderCascadedCycle(state: _doc(), registry: registry);
      final next = renderCascadedCycle(
          state: _doc(p1: 'xyzd'),
          registry: registry,
          prev: first.output,
          prevCascaded: first.cascaded,
          dirtyIds: {bid('p1')});
      expect(
          identical(next.output.footnoteAnchors, first.output.footnoteAnchors),
          isTrue);
      expect(next.cascaded, isNot(same(first.cascaded)));
    });

    test('falls back to a full render without dirty ids', () {
      final first = renderCascadedCycle(state: _doc(), registry: registry);
      final next = renderCascadedCycle(
          state: _doc(), registry: registry, prev: first.output);
      expect(
          identical(next.output.footnoteAnchors, first.output.footnoteAnchors),
          isFalse);
    });
  });
}
