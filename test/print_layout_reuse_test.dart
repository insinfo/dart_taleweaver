// Port of TS `layout/layout-reuse.test.ts` (isLayoutBoxReusable,
// createLayoutBoxCache, buildLayoutBoxCacheFromTree incl. the paginated
// transparent-wrapper descent, renderNodesLayoutEquivalent),
// `layout/layout-incremental.test.ts`, `layout-driver/layout-driver.test.ts`
// and `layout-driver/incremental-reuse.test.ts` (unchanged blocks are reused
// by reference across edits, the edited one is rebuilt; a caret move never
// re-lays out).
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/layout_reuse.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

final _shaper = createMockShaper(8, 16);

BlockBox _block({
  String key = 'test',
  double blockOffset = 0,
  double inlineSize = 500,
  double blockSize = 100,
  ComputedStyle? style,
  List<LayoutBox> children = const [],
}) =>
    BlockBox(
      key: key,
      inlineOffset: 0,
      blockOffset: blockOffset,
      inlineSize: inlineSize,
      blockSize: blockSize,
      x: 0,
      y: blockOffset,
      width: inlineSize,
      height: blockSize,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: style ?? initialComputedStyle,
      children: children,
    );

ReuseInputs _inputs({
  ComputedStyle? style,
  double availableInlineSize = 500,
  WritingMode writingMode = WritingMode.horizontalTb,
  Direction direction = Direction.ltr,
  double floatEnvDirtyBlockOffset = double.infinity,
}) =>
    ReuseInputs(
      computedStyle: style ?? initialComputedStyle,
      availableInlineSize: availableInlineSize,
      writingMode: writingMode,
      direction: direction,
      floatEnvDirtyBlockOffset: floatEnvDirtyBlockOffset,
    );

ElementBox _cascaded(ElementBox root) =>
    cascadePassIncremental(root, null, null) as ElementBox;

ElementBox _para(String key, String text) => createElementBox(
    key,
    const Style(display: Display.block),
    [createTextBox('$key-t', const Style(), text)]);

State _doc(List<String> texts) => buildDocumentFromTree(
      ContainerBlockNode(type: 'document', children: [
        for (final t in texts)
          LeafBlockNode(
              type: 'paragraph',
              inlineContent: InlineContent([TextItem(text: t)])),
      ]),
      const <String, ListDef>{},
      createTestAllocator('ru'),
    );

LayoutConfig _config({double pageHeight = 400}) => LayoutConfig(
      pageConfig: PrintLayoutConfig(
        pageSize: PrintPageSize(300, pageHeight),
        margins:
            const PrintPageMargins(top: 10, right: 10, bottom: 10, left: 10),
      ),
      shaper: _shaper,
      registry: createDefaultComponentRegistry(),
    );

/// Top-level body boxes of [pages] by key (first fragment wins).
Map<String, LayoutBox> _bodyBoxes(List<PageBox> pages) => {
      for (final p in pages.reversed)
        for (final c in p.children) c.key: c,
    };

void main() {
  group('isLayoutBoxReusable', () {
    test('reuses when all inputs match', () {
      expect(isLayoutBoxReusable(_block(), _inputs()), isTrue);
    });

    test('does not reuse when computed style differs (different display)', () {
      final other = _cascaded(createElementBox(
              'x', const Style(display: Display.inlineBlock), const []))
          .computedStyle!;
      expect(isLayoutBoxReusable(_block(), _inputs(style: other)), isFalse);
    });

    test('reuses an EQUAL (non-identical) computed style', () {
      final a = _cascaded(createElementBox('x', const Style(), const []))
          .computedStyle!;
      final b = _cascaded(createElementBox('y', const Style(), const []))
          .computedStyle!;
      expect(identical(a, b), isFalse);
      expect(a, b);
      expect(isLayoutBoxReusable(_block(style: a), _inputs(style: b)), isTrue);
    });

    test('does not reuse when availableInlineSize differs', () {
      expect(isLayoutBoxReusable(_block(), _inputs(availableInlineSize: 400)),
          isFalse);
    });

    test('does not reuse when writingMode differs', () {
      expect(
          isLayoutBoxReusable(
              _block(), _inputs(writingMode: WritingMode.verticalRl)),
          isFalse);
    });

    test('does not reuse when direction differs', () {
      expect(isLayoutBoxReusable(_block(), _inputs(direction: Direction.rtl)),
          isFalse);
    });

    test('does not reuse when float dirty offset is at box block-end', () {
      expect(
          isLayoutBoxReusable(_block(blockOffset: 0, blockSize: 100),
              _inputs(floatEnvDirtyBlockOffset: 100)),
          isFalse);
    });

    test('does not reuse when float dirty offset is above box', () {
      expect(
          isLayoutBoxReusable(_block(blockOffset: 50, blockSize: 100),
              _inputs(floatEnvDirtyBlockOffset: 10)),
          isFalse);
    });

    test('reuses when float dirty offset is strictly below box block-end', () {
      expect(
          isLayoutBoxReusable(_block(blockOffset: 0, blockSize: 100),
              _inputs(floatEnvDirtyBlockOffset: 101)),
          isTrue);
    });

    test('reuses when float dirty offset is infinity (no float change)', () {
      expect(isLayoutBoxReusable(_block(), _inputs()), isTrue);
    });
  });

  group('createLayoutBoxCache', () {
    test('stores and retrieves entries by key', () {
      final cache = createLayoutBoxCache();
      final box = _block(key: 'a');
      final rn = createElementBox('a', const Style(), const []);
      cache.set('a',
          LayoutBoxCacheEntry(box: box, renderNode: rn, inFlowConsumed: 100));
      expect(cache.get('a')!.box, same(box));
      expect(cache.get('a')!.renderNode, same(rn));
      expect(cache.get('missing'), isNull);
    });

    test('clear() removes all entries', () {
      final cache = createLayoutBoxCache()
        ..set(
            'a',
            LayoutBoxCacheEntry(
                box: _block(),
                renderNode: createElementBox('a', const Style(), const []),
                inFlowConsumed: 0));
      cache.clear();
      expect(cache.get('a'), isNull);
      expect(cache.length, 0);
    });
  });

  group('buildLayoutBoxCacheFromTree', () {
    test('indexes root box with its render node', () {
      final rn = createElementBox('root', const Style(), const []);
      final box = _block(key: 'root');
      final cache = buildLayoutBoxCacheFromTree(box, rn);
      expect(cache.get('root')!.box, same(box));
      expect(cache.get('root')!.renderNode, same(rn));
      expect(cache.get('root')!.inFlowConsumed, box.blockSize);
    });

    test('indexes nested children', () {
      final p1 = _para('p1', 'one');
      final p2 = _para('p2', 'two');
      final root = createElementBox('root', const Style(), [p1, p2]);
      final b1 = _block(key: 'p1', blockSize: 16);
      final b2 = _block(key: 'p2', blockSize: 16);
      final cache = buildLayoutBoxCacheFromTree(
          _block(key: 'root', children: [b1, b2]), root);
      expect(cache.get('p1')!.box, same(b1));
      expect(cache.get('p1')!.renderNode, same(p1));
      expect(cache.get('p2')!.renderNode, same(p2));
    });

    test('accepts an existing cache and populates it', () {
      final existing = createLayoutBoxCache();
      final out = buildLayoutBoxCacheFromTree(_block(key: 'r'),
          createElementBox('r', const Style(), const []), existing);
      expect(out, same(existing));
      expect(existing.get('r'), isNotNull);
    });

    test('indexes children flattened through a display:contents wrapper', () {
      final p1 = _para('p1', 'one');
      final wrapper =
          createElementBox('w', const Style(display: Display.contents), [p1]);
      final root =
          _cascaded(createElementBox('root', const Style(), [wrapper]));
      final cascadedP1 =
          (root.children.single as ElementBox).children.single as ElementBox;
      final b1 = _block(key: 'p1');
      final cache = buildLayoutBoxCacheFromTree(
          _block(key: 'root', children: [b1]), root);
      expect(cache.get('p1')!.box, same(b1));
      expect(cache.get('p1')!.renderNode, same(cascadedP1));
    });

    test('descends through PageBox wrappers to index per-page paragraph boxes',
        () {
      final state = _doc(['alpha', 'beta', 'gamma']);
      final driver = createLayoutDriver(_config(pageHeight: 60));
      final pages = driver.layout(state);
      expect(pages.length, greaterThan(1));
      // The positioned root (keyed like the root render node) wraps the
      // pages; pages and per-page boxes are transparent wrappers.
      final root = driver.lastCascaded!;
      final cache = buildLayoutBoxCacheFromTree(
          _block(key: root.key, children: pages), root);
      for (final id in ['ru-1', 'ru-2', 'ru-3']) {
        expect(cache.get(id), isNotNull, reason: id);
        expect(cache.get(id)!.renderNode.key, id);
      }
    });

    test('indexes a SINGLE PageBox passed as root (transparent descent)', () {
      final state = _doc(['alpha']);
      final driver = createLayoutDriver(_config());
      final page = driver.layout(state).single;
      final root = driver.lastCascaded! as ElementBox;
      final cache = buildLayoutBoxCacheFromTree(
          page, createElementBox(page.key, const Style(), root.children));
      expect(cache.get('ru-1'), isNotNull);
    });
  });

  group('renderNodesLayoutEquivalent', () {
    test('returns true when both nodes are the same reference', () {
      final n = _para('p', 'x');
      expect(renderNodesLayoutEquivalent(n, n), isTrue);
    });

    test('returns true when an ElementBox was rebuilt with the same children',
        () {
      final a = _cascaded(_para('p', 'x'));
      final b = a.copyWith(children: List.of(a.children));
      expect(identical(a, b), isFalse);
      expect(renderNodesLayoutEquivalent(a, b), isTrue);
    });

    test('returns false when keys differ', () {
      final a = _cascaded(_para('p', 'x'));
      expect(
          renderNodesLayoutEquivalent(a, _cascaded(_para('q', 'x'))), isFalse);
    });

    test('returns false when child references differ', () {
      final a = _cascaded(_para('p', 'x'));
      final b =
          a.copyWith(children: [_cascaded(_para('p', 'x')).children.single]);
      expect(renderNodesLayoutEquivalent(a, b), isFalse);
    });

    test('returns false when children-array length differs', () {
      final a = _cascaded(_para('p', 'x'));
      final b = a.copyWith(children: [...a.children, ...a.children]);
      expect(renderNodesLayoutEquivalent(a, b), isFalse);
    });

    test('returns false when types differ', () {
      final el = createElementBox('k', const Style(), const []);
      final text = createTextBox('k', const Style(), 'x');
      expect(renderNodesLayoutEquivalent(el, text), isFalse);
    });

    test('compares text content for text nodes', () {
      final a = _cascaded(_para('p', 'x')).children.single as TextBox;
      TextBox withText(String t) => TextBox(
          key: a.key, style: a.style, text: t, computedStyle: a.computedStyle);
      expect(renderNodesLayoutEquivalent(a, withText('x')), isTrue);
      expect(renderNodesLayoutEquivalent(a, withText('y')), isFalse);
    });

    test('returns false when the computed style reference differs', () {
      final a = _cascaded(_para('p', 'x'));
      final b = a.copyWith(
          computedStyle: _cascaded(createElementBox(
                  'z', const Style(display: Display.inlineBlock), const []))
              .computedStyle);
      expect(renderNodesLayoutEquivalent(a, b), isFalse);
    });
  });

  group('BlockLayoutCache', () {
    test('reuses by identity, rebuilds on width change, keeps hits/misses', () {
      final cache = BlockLayoutCache();
      final node = _cascaded(_para('p', 'hello'));
      var calls = 0;
      LayoutBox lay(double w) {
        calls++;
        return layoutLeafBlock(
            node: node,
            key: node.key,
            ownerBlockId: const BlockId('p'),
            shaper: _shaper,
            style: node.computedStyle!,
            inlineSize: w);
      }

      final a = cache.layoutOrReuse(node, 200, () => lay(200));
      final b = cache.layoutOrReuse(node, 200, () => lay(200));
      expect(b, same(a));
      expect(calls, 1);
      final c = cache.layoutOrReuse(node, 300, () => lay(300));
      expect(c, isNot(same(a)));
      expect(calls, 2);
      expect(cache.hits, 1);
      expect(cache.misses, 2);
    });

    test('reuses a rebuilt-but-equivalent node (ref-equal children)', () {
      final cache = BlockLayoutCache();
      final node = _cascaded(_para('p', 'hello'));
      final box = _block(key: 'p');
      cache.layoutOrReuse(node, 100, () => box);
      final rebuilt = node.copyWith(children: List.of(node.children));
      expect(cache.layoutOrReuse(rebuilt, 100, () => _block(key: 'new')),
          same(box));
    });

    test('bypass neither reads nor writes the cache; retainKeys prunes', () {
      final cache = BlockLayoutCache();
      final node = _cascaded(_para('p', 'hello'));
      final box = _block(key: 'p');
      cache.layoutOrReuse(node, 100, () => box);
      final other = cache.bypass(() => _block(key: 'grown'));
      expect(other.key, 'grown');
      expect(cache.layoutOrReuse(node, 100, () => _block(key: 'x')), same(box));
      cache.retainKeys(const {});
      expect(cache.length, 0);
    });
  });

  group('LayoutDriver incremental reuse (TS layout-driver tests)', () {
    test(
        'a selection-only update (no dirty set) returns the prior pages: a '
        'caret move never re-lays-out the document', () {
      final state = _doc(['one', 'two']);
      final driver = createLayoutDriver(_config());
      final first = driver.layout(state);
      expect(driver.layout(state, dirtyIds: const {}), same(first));
    });

    test(
        'CASE 1: an untouched block subtree is reused by reference; the '
        'edited one is rebuilt', () {
      var state = _doc(['alpha', 'beta', 'gamma']);
      final driver = createLayoutDriver(_config());
      final before = _bodyBoxes(driver.layout(state));
      final r = insertText(state,
          const Position(blockId: BlockId('ru-2'), offset: 0), 'X', const {});
      state = r.state;
      final after = _bodyBoxes(driver.layout(state, dirtyIds: r.dirtyIds));
      // Pagination re-places every block box on its page, but an untouched
      // block keeps its laid-out LINES by reference; the edited one does not.
      LayoutBox firstLine(Map<String, LayoutBox> m, String id) =>
          (m[id] as BlockBox).children.first;
      expect(firstLine(after, 'ru-1'), same(firstLine(before, 'ru-1')));
      expect(firstLine(after, 'ru-3'), same(firstLine(before, 'ru-3')));
      expect(firstLine(after, 'ru-2'), isNot(same(firstLine(before, 'ru-2'))));
    });

    test('full rebuild (null dirty ids) matches a fresh driver', () {
      final state = _doc(['alpha', 'beta']);
      final driver = createLayoutDriver(_config());
      driver.layout(state);
      final again = driver.layout(state);
      final fresh = createLayoutDriver(_config()).layout(state);
      expect(again.length, fresh.length);
      expect([for (final c in again.single.children) c.key],
          [for (final c in fresh.single.children) c.key]);
    });
  });

  group('VirtualLayoutTree block cache', () {
    test('an edit re-lays out ONLY the edited top-level block', () {
      var state = _doc(['alpha', 'beta', 'gamma', 'delta']);
      final tree = VirtualLayoutTree(
          state: state, driver: createLayoutDriver(_config()));
      expect(tree.blockCacheMisses, 4);
      expect(tree.blockCacheHits, 0);
      final r = insertText(state,
          const Position(blockId: BlockId('ru-3'), offset: 1), 'Z', const {});
      state = r.state;
      tree.updateState(state, dirtyIds: r.dirtyIds);
      expect(tree.blockCacheMisses, 5);
      expect(tree.blockCacheHits, 3);
    });

    test(
        'CASE 2: a header page is retained across a later-page body edit '
        '(page cache)', () {
      var state = _doc([for (var i = 0; i < 12; i++) 'paragraph $i']);
      final tree = VirtualLayoutTree(
          state: state, driver: createLayoutDriver(_config(pageHeight: 120)));
      expect(tree.pageCount, greaterThan(2));
      final page0 = tree.getPage(0);
      final lastBlock = BlockId('ru-12');
      final r = insertText(
          state, Position(blockId: lastBlock, offset: 0), 'x', const {});
      state = r.state;
      tree.updateState(state, dirtyIds: r.dirtyIds);
      expect(tree.getPage(0), same(page0));
    });
  });
}
