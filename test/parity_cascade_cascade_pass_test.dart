// Parity port of `packages/core/src/cascade/{cascade-pass,
// cascade-embed-bodies,cascade-template-bodies}.test.ts`.
//
// Divergence: the Dart `cascadeEmbedContents` / `cascadeTemplateContents`
// take the body MAPS of a `RenderOutput` (and `dirtyIds` as a named arg)
// instead of the whole RenderOutput; `render(doc, …, {prev, prevDocument,
// dirtyIds})` is `renderStateIncremental(doc, …, prev:, dirtyIds:)`.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/cascade_embed_contents.dart';
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/cascade/cascade_template_contents.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';

import 'support/document_builders.dart';
import 'support/render_cascade_helpers.dart';

final _components = createDefaultComponentRegistry();
final _attrs = createDefaultAttrRegistry();

ElementBox _el(RenderNode n) => n as ElementBox;

RenderNode? _findByKey(RenderNode node, String key) {
  if (node.key == key) return node;
  if (node is ElementBox) {
    for (final c in node.children) {
      final f = _findByKey(c, key);
      if (f != null) return f;
    }
  }
  return null;
}

List<Block> _mainDocWithAnchors(List<String> bodyRootIds,
        [String bodyText = 'body']) =>
    [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
        id: 'p',
        type: 'paragraph',
        parentId: 'doc',
        inlineContent: inlineContent([
          text(bodyText),
          for (final id in bodyRootIds)
            embed('footnote-anchor', {'contentBlockId': id}),
        ]),
      ),
    ];

List<Block> _mainDoc([String t = 'body text']) => [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
        id: 'p',
        type: 'paragraph',
        parentId: 'doc',
        inlineContent: inlineContent([text(t)]),
      ),
    ];

List<Block> _body(String type, String rootId, String leafId, String leafText) =>
    [
      buildBlock(
          id: rootId, type: type, firstChildId: leafId, lastChildId: leafId),
      buildBlock(
        id: leafId,
        type: 'paragraph',
        parentId: rootId,
        inlineContent: inlineContent([text(leafText)]),
      ),
    ];

RenderOutput _render(State d) => renderState(d, _components, attrs: _attrs);

void main() {
  // ---------------------------------------------------------------------
  // cascade-pass.test.ts
  // ---------------------------------------------------------------------
  group('cascadePass', () {
    test('produces a tree where every node carries computedStyle', () {
      final tree =
          createElementBox('root', const Style(display: Display.block), [
        createElementBox('p', const Style(), [
          createTextBox('t', const Style(), 'hello'),
        ]),
      ]);
      final cascaded = _el(cascadePass(tree));
      expect(cascaded.computedStyle, isNotNull);
      expect(cascaded.computedStyle!.display, Display.block);
      final p = _el(cascaded.children[0]);
      expect(p.computedStyle!.display, Display.inline);
      final t = p.children[0];
      expect(t, isA<TextBox>());
      expect(t.computedStyle, isNotNull);
    });

    test('propagates inheritable properties down', () {
      final tree = createElementBox(
          'root', const Style(color: 'red', fontSize: Length.px(24)), [
        createElementBox('p', const Style(), [
          createTextBox('t', const Style(), 'hello'),
        ]),
      ]);
      final t = _el(_el(cascadePass(tree)).children[0]).children[0];
      expect(t.computedStyle!.color, 'red');
      expect(t.computedStyle!.fontSize, 24);
    });

    test(
        'inherits `language` from an ancestor; defaults to empty string at '
        'the root', () {
      final tree = createElementBox('root', const Style(language: 'en-US'), [
        createElementBox('p', const Style(), [
          createTextBox('t', const Style(), 'hello'),
        ]),
      ]);
      final cascaded = _el(cascadePass(tree));
      final t = _el(cascaded.children[0]).children[0];
      expect(cascaded.computedStyle!.language, 'en-US');
      expect(t.computedStyle!.language, 'en-US');
      final noLang = cascadePass(
          createElementBox('root', const Style(display: Display.block), []));
      expect(noLang.computedStyle!.language, '');
    });

    test(
        'inherits `hyphenateLimitChars` from an ancestor; defaults to '
        '[5, 2, 2] at the root', () {
      final tree = createElementBox(
          'root', const Style(hyphenateLimitChars: [4, 3, 3]), [
        createElementBox('p', const Style(), [
          createTextBox('t', const Style(), 'hello'),
        ]),
      ]);
      final cascaded = _el(cascadePass(tree));
      final t = _el(cascaded.children[0]).children[0];
      expect(cascaded.computedStyle!.hyphenateLimitChars, [4, 3, 3]);
      expect(t.computedStyle!.hyphenateLimitChars, [4, 3, 3]);
      final noLimit = cascadePass(
          createElementBox('root', const Style(display: Display.block), []));
      expect(noLimit.computedStyle!.hyphenateLimitChars, [5, 2, 2]);
    });

    test(
        'overflowWrap: defaults to `normal` and inherits (overflow-wrap '
        'break-word v1)', () {
      final def = cascadePass(
          createElementBox('root', const Style(display: Display.block), []));
      expect(def.computedStyle!.overflowWrap, OverflowWrap.normal);
      final tree = createElementBox(
          'root', const Style(overflowWrap: OverflowWrap.breakWord), [
        createElementBox('p', const Style(), [
          createTextBox('t', const Style(), 'hello'),
        ]),
      ]);
      final t = _el(_el(cascadePass(tree)).children[0]).children[0];
      expect(t.computedStyle!.overflowWrap, OverflowWrap.breakWord);
    });

    test('does NOT propagate non-inheritable properties', () {
      final tree = createElementBox(
          'root', const Style(marginBlockStart: LengthValue(Length.px(50))), [
        createElementBox('p', const Style(), []),
      ]);
      final p = _el(_el(cascadePass(tree)).children[0]);
      expect(p.computedStyle!.marginBlockStart,
          const ComputedLengthValue(ComputedPxLength(0)));
    });

    test('flattens em values using own fontSize', () {
      final tree = createElementBox(
          'root',
          const Style(
            fontSize: Length.px(20),
            marginBlockStart: LengthValue(Length.em(0.5)),
          ),
          []);
      expect(cascadePass(tree).computedStyle!.marginBlockStart,
          const ComputedLengthValue(ComputedPxLength(10)));
    });
  });

  group('cascadePassIncremental', () {
    test('reuses computed style for unchanged subtrees (reference-equal)', () {
      final subtree =
          createElementBox('inner', const Style(display: Display.block), [
        createTextBox('t', const Style(), 'x'),
      ]);
      final treeA = createElementBox(
          'root', const Style(display: Display.block), [subtree]);
      final treeB = createElementBox(
          'root', const Style(display: Display.block), [subtree]);
      final cascadedA = _el(cascadePass(treeA));
      final cascadedB = _el(cascadePassIncremental(treeB, treeA, cascadedA));
      expect(identical(cascadedB.children[0], cascadedA.children[0]), isTrue);
    });

    test('recomputes when an inheritable property changes on parent', () {
      final child = createElementBox('c', const Style(), []);
      final treeA =
          createElementBox('root', const Style(color: 'red'), [child]);
      final treeB =
          createElementBox('root', const Style(color: 'blue'), [child]);
      final cascadedA = _el(cascadePass(treeA));
      final cascadedB = _el(cascadePassIncremental(treeB, treeA, cascadedA));
      expect(cascadedA.children[0].computedStyle!.color, 'red');
      expect(cascadedB.children[0].computedStyle!.color, 'blue');
    });
  });

  group('computedStylesEqual structural comparison', () {
    final initial = initialComputedStyle;

    test(
        'treats reference-distinct but structurally-equal transformOrigin as '
        'equal', () {
      final a = csWith(initial, {
        'transformOrigin': TransformOrigin(
            x: Length.percent(25.0 + 0), y: Length.percent(75.0 + 0)),
      });
      final b = csWith(initial, {
        'transformOrigin': TransformOrigin(
            x: Length.percent(25.0 + 0), y: Length.percent(75.0 + 0)),
      });
      expect(computedStylesEqual(a, b), isTrue);
    });

    test('treats differing transformOrigin as unequal', () {
      final a = csWith(initial, {
        'transformOrigin':
            const TransformOrigin(x: Length.percent(25), y: Length.percent(75)),
      });
      final b = csWith(initial, {
        'transformOrigin':
            const TransformOrigin(x: Length.percent(50), y: Length.percent(75)),
      });
      expect(computedStylesEqual(a, b), isFalse);
    });

    test(
        'treats reference-distinct but structurally-equal transform arrays as '
        'equal', () {
      List<TransformFn> mk() =>
          [TransformFn.rotate(1.5 + 0), TransformFn.scale(2.0 + 0, 3)];
      expect(
          computedStylesEqual(csWith(initial, {'transform': mk()}),
              csWith(initial, {'transform': mk()})),
          isTrue);
    });

    test(
        'treats transform arrays differing in a struct field or length as '
        'unequal', () {
      final a = csWith(initial, {
        'transform': const [TransformFn.rotate(1.5)]
      });
      final b = csWith(initial, {
        'transform': const [TransformFn.rotate(2.0)]
      });
      final c = csWith(initial, {
        'transform': const [TransformFn.rotate(1.5), TransformFn.scale(1, 1)]
      });
      expect(computedStylesEqual(a, b), isFalse);
      expect(computedStylesEqual(a, c), isFalse);
    });

    test(
        'the default shared-frozen transform/transformOrigin compare equal '
        '(reference + structural)', () {
      expect(computedStylesEqual(csWith(initial, {}), csWith(initial, {})),
          isTrue);
    });

    test(
        'reference-distinct but structurally-equal list values '
        '(hyphenateLimitChars / fontFeatureSettings) compare equal', () {
      // Dart-specific guard of the same TS contract for the list-typed slots.
      final a = csWith(initial, {
        'hyphenateLimitChars': [4, 3, 3],
        'fontFeatureSettings': ['liga']
      });
      final b = csWith(initial, {
        'hyphenateLimitChars': [4, 3, 3],
        'fontFeatureSettings': ['liga']
      });
      expect(computedStylesEqual(a, b), isTrue);
      expect(a.hashCode, b.hashCode);
    });
  });

  group('COMPUTED_STYLE_KEYS', () {
    test('matches the PROPERTY_META key set (drift insurance)', () {
      // Dart: the style property list (every `Style` field) must match the
      // PROPERTY_META key set.
      final keys = styleFieldNames();
      expect(keys.length, propertyMeta.length);
      expect(keys.toSet(), propertyMeta.keys.toSet());
    });
  });

  // ---------------------------------------------------------------------
  // cascade-embed-bodies.test.ts
  // ---------------------------------------------------------------------
  group('cascadeEmbedContents: cascade embedContents bodies (FN-1)', () {
    test(
        'full path: a footnote body is cascaded — body root has non-null '
        'computedStyle and cascaded children', () {
      final d = buildDocument(
        rootId: 'doc',
        blocks: _mainDocWithAnchors(['fn-root']),
        embedContents:
            _body('footnote-body', 'fn-root', 'fn-p', 'footnote text'),
      );
      final cascaded =
          cascadeEmbedContents(_render(d).embedContents, null, null);
      final body = cascaded[const BlockId('fn-root')];
      expect(body, isNotNull);
      expect(body!.computedStyle, isNotNull);
      final leaf = _findByKey(body, 'fn-p');
      expect(leaf, isNotNull);
      expect(leaf!.computedStyle, isNotNull);
    });

    test(
        'incremental: editing a block inside a footnote body re-cascades that '
        'body; an unchanged second body is reused by reference', () {
      State doc(String aText) => buildDocument(
            rootId: 'doc',
            blocks: _mainDocWithAnchors(['fn-a-root', 'fn-b-root']),
            embedContents: [
              ..._body('footnote-body', 'fn-a-root', 'fn-a-p', aText),
              ..._body('footnote-body', 'fn-b-root', 'fn-b-p', 'B unchanged'),
            ],
          );
      final d1 = doc('A original');
      final r1 = _render(d1);
      final c1 = cascadeEmbedContents(r1.embedContents, null, null);

      final d2 = doc('A EDITED');
      final dirty = {const BlockId('fn-a-p')};
      final r2 = renderStateIncremental(d2, _components,
          prev: r1, dirtyIds: dirty, attrs: _attrs);
      final c2 = cascadeEmbedContents(r2.embedContents, r1.embedContents, c1,
          dirtyIds: dirty);

      const a = BlockId('fn-a-root');
      const b = BlockId('fn-b-root');
      expect(identical(c2[a], c1[a]), isFalse);
      final leafA = _findByKey(c2[a]!, 'fn-a-p') as ElementBox;
      final textNode = leafA.children[0];
      expect(textNode, isA<TextBox>());
      expect((textNode as TextBox).text, 'A EDITED');
      expect(identical(c2[b], c1[b]), isTrue);
    });

    test(
        'incremental: a doc-body-only edit (no embed change) reuses ALL '
        'footnote bodies by reference', () {
      final d1 = buildDocument(
        rootId: 'doc',
        blocks: _mainDocWithAnchors(['fn-root']),
        embedContents: _body('footnote-body', 'fn-root', 'fn-p', 'footnote'),
      );
      final r1 = _render(d1);
      final c1 = cascadeEmbedContents(r1.embedContents, null, null);
      final d2 = buildDocument(
        rootId: 'doc',
        blocks: _mainDocWithAnchors(['fn-root'], 'body EDITED'),
        embedContents: _body('footnote-body', 'fn-root', 'fn-p', 'footnote'),
      );
      final dirty = {const BlockId('p')};
      final r2 = renderStateIncremental(d2, _components,
          prev: r1, dirtyIds: dirty, attrs: _attrs);
      final c2 = cascadeEmbedContents(r2.embedContents, r1.embedContents, c1,
          dirtyIds: dirty);
      expect(
          identical(c2[const BlockId('fn-root')], c1[const BlockId('fn-root')]),
          isTrue);
    });

    test(
        'no-regression: a doc WITHOUT footnote bodies → cascaded embed map is '
        'empty', () {
      final d = buildDocument(rootId: 'doc', blocks: _mainDoc('plain'));
      expect(
          cascadeEmbedContents(_render(d).embedContents, null, null), isEmpty);
    });
  });

  // ---------------------------------------------------------------------
  // cascade-template-bodies.test.ts
  // ---------------------------------------------------------------------
  group('cascadeTemplateContents: cascade templateContents bodies (C.2c T3)',
      () {
    test(
        'full path: a templateContents body is cascaded — body root has '
        'non-null computedStyle and cascaded children', () {
      final d = buildDocument(
        rootId: 'doc',
        blocks: _mainDoc(),
        templateContents: _body('document', 'hdr-root', 'hdr-p', 'header text'),
      );
      final cascaded =
          cascadeTemplateContents(_render(d).templateContents, null, null);
      final body = cascaded[const BlockId('hdr-root')];
      expect(body, isNotNull);
      expect(body!.computedStyle, isNotNull);
      final leaf = _findByKey(body, 'hdr-p');
      expect(leaf, isNotNull);
      expect(leaf!.computedStyle, isNotNull);
    });

    test(
        'incremental: editing a block inside a header body re-cascades that '
        'body; an unchanged second body is reused by reference', () {
      State doc(String aText) => buildDocument(
            rootId: 'doc',
            blocks: _mainDoc(),
            templateContents: [
              ..._body('document', 'hdr-a-root', 'hdr-a-p', aText),
              ..._body('document', 'hdr-b-root', 'hdr-b-p', 'B unchanged'),
            ],
          );
      final d1 = doc('A original');
      final r1 = _render(d1);
      final c1 = cascadeTemplateContents(r1.templateContents, null, null);
      final d2 = doc('A EDITED');
      final dirty = {const BlockId('hdr-a-p')};
      final r2 = renderStateIncremental(d2, _components,
          prev: r1, dirtyIds: dirty, attrs: _attrs);
      final c2 = cascadeTemplateContents(
          r2.templateContents, r1.templateContents, c1,
          dirtyIds: dirty);
      const a = BlockId('hdr-a-root');
      const b = BlockId('hdr-b-root');
      expect(identical(c2[a], c1[a]), isFalse);
      final leafA = _findByKey(c2[a]!, 'hdr-a-p') as ElementBox;
      expect((leafA.children[0] as TextBox).text, 'A EDITED');
      expect(identical(c2[b], c1[b]), isTrue);
    });

    test(
        'incremental: a doc-body-only edit (no template change) reuses ALL '
        'template bodies by reference', () {
      State doc(String t) => buildDocument(
            rootId: 'doc',
            blocks: _mainDoc(t),
            templateContents: _body('document', 'hdr-root', 'hdr-p', 'header'),
          );
      final d1 = doc('body');
      final r1 = _render(d1);
      final c1 = cascadeTemplateContents(r1.templateContents, null, null);
      final d2 = doc('body EDITED');
      final dirty = {const BlockId('p')};
      final r2 = renderStateIncremental(d2, _components,
          prev: r1, dirtyIds: dirty, attrs: _attrs);
      final c2 = cascadeTemplateContents(
          r2.templateContents, r1.templateContents, c1,
          dirtyIds: dirty);
      expect(
          identical(
              c2[const BlockId('hdr-root')], c1[const BlockId('hdr-root')]),
          isTrue);
    });

    test(
        'no-regression: a doc WITHOUT template bodies → cascaded template map '
        'is empty', () {
      final d = buildDocument(rootId: 'doc', blocks: _mainDoc('plain'));
      expect(cascadeTemplateContents(_render(d).templateContents, null, null),
          isEmpty);
    });
  });
}
