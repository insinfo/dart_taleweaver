import 'package:test/test.dart';
import 'package:taleweaver/src/core/accessibility/accessibility.dart';
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/numbering/types.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/render/resolve_cross_reference.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart'
    show crossReferenceEmbedType;
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/page_field.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';

final _registry = createDefaultComponentRegistry();

const _orderedDef = ListDef(levels: [
  ListLevelConfig(style: 'decimal', start: 1, restart: 'after-break'),
]);

/// [items] wrapped in a bookmark's markers (fields target bookmarks).
List<InlineItem> _bookmarked(String id, List<InlineItem> items) => [
      EmbedItem(
          embedType: bookmarkStartEmbedType, properties: {'bookmarkId': id}),
      ...items,
      EmbedItem(
          embedType: bookmarkEndEmbedType, properties: {'bookmarkId': id}),
    ];

EmbedItem _xref(Map<String, dynamic> properties) =>
    EmbedItem(embedType: crossReferenceEmbedType, properties: properties);

/// A document whose root children are [blocks]; returns the state and the
/// child ids in document order (`<prefix>-1`, `<prefix>-2`, ...).
(State, List<BlockId>) _doc(
  List<LeafBlockNode> blocks, {
  Map<String, ListDef> listDefs = const {},
  String prefix = 'xref',
}) {
  final state = buildDocumentFromTree(
    ContainerBlockNode(type: 'document', children: blocks),
    listDefs,
    createTestAllocator(prefix),
  );
  return (
    state,
    [for (var i = 1; i <= blocks.length; i++) BlockId('$prefix-$i')]
  );
}

LeafBlockNode _para(List<InlineItem> items) =>
    LeafBlockNode(type: 'paragraph', inlineContent: InlineContent(items));

/// Locate the (first, in document order) cross-reference element box in a
/// render tree by its `metadata.embedType`. A cross-reference renders as ONE
/// inline-block ElementBox holding exactly one TextBox child — that atom shape
/// is the property under test (one IFC token = the state model's 1-unit
/// EmbedItem offset).
ElementBox? _findCrossRef(RenderNode root) {
  if (root is! ElementBox) return null;
  if (root.metadata?.embedType == crossReferenceEmbedType) return root;
  for (final child in root.children) {
    final found = _findCrossRef(child);
    if (found != null) return found;
  }
  return null;
}

/// The resolved display string of a cross-reference atom (its lone text
/// child).
String _crossRefText(ElementBox? el) {
  expect(el, isNotNull);
  expect(el!.children, hasLength(1));
  final child = el.children.single;
  expect(child, isA<TextBox>());
  return (child as TextBox).text;
}

/// `[h: bookmarked "Intro"] [p: <text-mode ref to h>]`.
(State, List<BlockId>) _textRefDoc(String targetText,
        {List<LeafBlockNode> between = const []}) =>
    _doc([
      _para(_bookmarked('h', [TextItem(text: targetText)])),
      ...between,
      _para([
        _xref({'bookmarkId': 'h', 'refMode': 'text'})
      ]),
    ]);

void main() {
  group('resolveCrossReference — page mode', () {
    test('resolves a one-based page number', () {
      final state = buildDocumentFromTree(
        const ContainerBlockNode(
          type: 'document',
          children: [
            LeafBlockNode(
              type: 'heading',
              inlineContent: InlineContent([TextItem(text: 'Chapter')]),
            ),
          ],
        ),
        const <String, ListDef>{},
        createTestAllocator('xref'),
      );
      final target = getBlock(state, state.rootId)!.firstChildId!;
      expect(
        resolveCrossReference(
          state,
          const <BlockId, CounterValue>{},
          CrossReferenceProps(targetId: target, refMode: 'page'),
          pageNumbers: {target: 4},
        ),
        '5',
      );
      // The field's numberStyle formats the page (page-field contract).
      expect(
        resolveCrossReference(
          state,
          const <BlockId, CounterValue>{},
          CrossReferenceProps(
              targetId: target, refMode: 'page', numberStyle: 'lower-roman'),
          pageNumbers: {target: 4},
        ),
        'v',
      );
    });

    test('reports missing targets', () {
      final state = buildDocumentFromTree(
        const ContainerBlockNode(type: 'document', children: []),
        const <String, ListDef>{},
        createTestAllocator('xref-missing'),
      );
      expect(
        resolveCrossReference(
          state,
          const <BlockId, CounterValue>{},
          const CrossReferenceProps(
              targetId: BlockId('missing'), refMode: 'page'),
          pageNumbers: const {},
        ),
        brokenCrossReferenceText,
      );
    });
  });

  group('render — cross-reference field wiring', () {
    test(
        'renders a text-mode reference as an inline-block atom carrying the '
        "target's text", () {
      final (state, ids) = _doc([
        _para(_bookmarked('h', [const TextItem(text: 'Introduction')])),
        _para([
          const TextItem(text: 'See '),
          _xref({'bookmarkId': 'h', 'refMode': 'text'}),
          const TextItem(text: ' above.'),
        ]),
      ]);
      final out = renderState(state, _registry);
      final el = _findCrossRef(out.root);
      expect(el, isNotNull);
      // The atom is an inline-block (one IFC token), NOT a bare text box that
      // would tokenize the resolved string into N tokens and drift the offset
      // accumulator.
      expect(el!.style.display, Display.inlineBlock);
      expect(_crossRefText(el), 'Introduction');
      // Keys are stable and scoped like TS: `${blockId}/inline/${i}` for the
      // atom, `${key}/0` for its text child.
      expect(el.key, '${ids[1].value}/inline/1');
      expect(el.children.single.key, '${ids[1].value}/inline/1/0');
      // The atom carries `targetId` in EVERY ref mode (PDF /GoTo link).
      expect(el.metadata?.targetId, ids[0].value);
      expect(el.metadata?.bookmarkId, 'h');
      expect(el.metadata?.refMode, isNull);
      // The surrounding text runs are untouched.
      final host = el;
      final para = (out.root as ElementBox).children[1] as ElementBox;
      expect(para.children, hasLength(3));
      expect(identical(para.children[1], host), isTrue);
    });

    test("renders a number-mode reference as the target list-item's counter",
        () {
      final (state, ids) = _doc(
        [
          LeafBlockNode(
            type: 'list-item',
            attrs: const {'listId': 'L1', 'listLevel': 0},
            inlineContent: InlineContent([const TextItem(text: 'first')]),
          ),
          LeafBlockNode(
            type: 'list-item',
            attrs: const {'listId': 'L1', 'listLevel': 0},
            inlineContent: InlineContent(
                _bookmarked('i2', [const TextItem(text: 'second')])),
          ),
          _para([
            const TextItem(text: 'see item '),
            _xref({'bookmarkId': 'i2', 'refMode': 'number'}),
          ]),
        ],
        listDefs: const {'L1': _orderedDef},
      );
      final el = _findCrossRef(renderState(state, _registry).root);
      // i2 is the 2nd list-item → counter `formatted` "2" (the bare number —
      // the list marker's "." suffix is not part of the counter value).
      expect(_crossRefText(el), '2');
      expect(el!.metadata?.targetId, ids[1].value);
      expect(el.style.display, Display.inlineBlock);
    });

    test('renders the broken-reference text for a dangling target', () {
      final (state, _) = _doc([
        _para([
          _xref({'bookmarkId': 'ghost', 'refMode': 'text'})
        ]),
      ]);
      final el = _findCrossRef(renderState(state, _registry).root);
      expect(_crossRefText(el), brokenCrossReferenceText);
      expect(el!.metadata?.targetId, isNull);
    });

    test(
        'renders the broken-reference text for a number ref to an unnumbered '
        'target', () {
      final (state, _) = _doc([
        _para(_bookmarked('h', [const TextItem(text: 'Plain')])),
        _para([
          _xref({'bookmarkId': 'h', 'refMode': 'number'})
        ]),
      ]);
      expect(_crossRefText(_findCrossRef(renderState(state, _registry).root)),
          brokenCrossReferenceText);
    });

    test('renders the broken-reference text for a missing or unknown refMode',
        () {
      for (final props in [
        {'bookmarkId': 'h'},
        {'bookmarkId': 'h', 'refMode': 'bogus'},
        {'refMode': 'text'},
      ]) {
        final (state, _) = _doc([
          _para(_bookmarked('h', [const TextItem(text: 'Target')])),
          _para([_xref(props)]),
        ]);
        final el = _findCrossRef(renderState(state, _registry).root);
        expect(_crossRefText(el), brokenCrossReferenceText, reason: '$props');
        expect(el!.style.display, Display.inlineBlock);
      }
    });

    test('a legacy targetId-only reference still resolves (Dart fallback)', () {
      final (state, ids) = _doc([
        _para([const TextItem(text: 'Legacy')]),
        _para([
          _xref({'targetId': 'xref-1', 'refMode': 'text'})
        ]),
      ]);
      final el = _findCrossRef(renderState(state, _registry).root);
      expect(_crossRefText(el), 'Legacy');
      expect(el!.metadata?.targetId, ids[0].value);
      expect(el.metadata?.bookmarkId, isNull);
    });

    test("reflects an edit to the target's text on full re-render", () {
      final (state, ids) = _textRefDoc('Intro');
      expect(_crossRefText(_findCrossRef(renderState(state, _registry).root)),
          'Intro');

      // Append to the target (offset 6 = after "Intro", inside the bookmark);
      // a fresh full render must show the new text.
      final next =
          insertText(state, createPosition(ids[0], 6), 'duction', const {})
              .state;
      expect(_crossRefText(_findCrossRef(renderState(next, _registry).root)),
          'Introduction');
    });

    test(
        'renders a page-mode reference as a placeholder atom carrying '
        'refMode/targetId/numberStyle metadata', () {
      // A "page" cross-ref is a LAYOUT-dependent field: without a page map
      // the target's page is unknown at render time, so it renders a
      // PLACEHOLDER atom (like a page-field) carrying the metadata the later
      // layout field-resolution pass discriminates on.
      final (state, ids) = _doc([
        _para(_bookmarked('h', [const TextItem(text: 'Introduction')])),
        _para([
          const TextItem(text: 'see page '),
          _xref({
            'bookmarkId': 'h',
            'refMode': 'page',
            'numberStyle': 'decimal',
          }),
        ]),
      ]);
      final el = _findCrossRef(renderState(state, _registry).root);
      expect(el, isNotNull);
      // One inline-block atom = one IFC token = one cursor stop.
      expect(el!.style.display, Display.inlineBlock);
      expect(el.metadata?.refMode, 'page');
      expect(el.metadata?.targetId, ids[0].value);
      expect(el.metadata?.numberStyle, 'decimal');
      // The lone text child is the reserved-glyph placeholder ("00"), NOT a
      // resolved value — the real page number is bound late at materialize.
      expect(_crossRefText(el), '0' * pageFieldReservedGlyphs);
    });

    test('a page-mode reference with a malformed numberStyle stamps decimal',
        () {
      final (state, _) = _doc([
        _para(_bookmarked('h', [const TextItem(text: 'T')])),
        _para([
          _xref({'bookmarkId': 'h', 'refMode': 'page', 'numberStyle': 42})
        ]),
      ]);
      final el = _findCrossRef(renderState(state, _registry).root);
      expect(el!.metadata?.numberStyle, 'decimal');
    });

    test(
        'a page-mode reference resolves early (formatted) when a page map is '
        'supplied, keeping the atom shape', () {
      final (state, ids) = _doc([
        _para(_bookmarked('h', [const TextItem(text: 'Target')])),
        _para([
          _xref({
            'bookmarkId': 'h',
            'refMode': 'page',
            'numberStyle': 'upper-roman',
          })
        ]),
      ]);
      final el = _findCrossRef(
          renderState(state, _registry, pageNumbers: {ids[0]: 3}).root);
      expect(el!.style.display, Display.inlineBlock);
      expect(_crossRefText(el), 'IV');
      expect(el.metadata?.refMode, 'page');

      // A page map that lacks the target → broken-reference text.
      final broken = _findCrossRef(
          renderState(state, _registry, pageNumbers: const {}).root);
      expect(_crossRefText(broken), brokenCrossReferenceText);
    });

    test('the embed attrs style the atom but never override inline-block', () {
      final (state, _) = _doc([
        _para(_bookmarked('h', [const TextItem(text: 'T')])),
        _para([
          EmbedItem(
            embedType: crossReferenceEmbedType,
            attrs: const {'bold': true},
            properties: const {'bookmarkId': 'h', 'refMode': 'text'},
          ),
        ]),
      ]);
      final el = _findCrossRef(renderState(state, _registry).root)!;
      expect(el.style.display, Display.inlineBlock);
      expect(el.style.fontWeight, isNotNull);
      // The inner text inherits through the cascade (empty own style).
      expect(el.children.single.style.fontWeight, isNull);
      final cascaded =
          _findCrossRef(cascadePass(renderState(state, _registry).root))!
              .children
              .single;
      expect(cascaded.computedStyle?.fontWeight, el.style.fontWeight);
    });

    test(
        'renders the atom on the incremental path when the ref host is '
        'invalidated', () {
      final (state, ids) = _textRefDoc('Title');
      final prev = renderState(state, _registry);
      expect(_crossRefText(_findCrossRef(prev.root)), 'Title');

      final out = renderStateIncremental(state, _registry,
          prevRoot: prev.root, dirtyIds: {ids[1]});
      final el = _findCrossRef(out.root);
      expect(el!.style.display, Display.inlineBlock);
      expect(_crossRefText(el), 'Title');
    });
  });

  group('render — cross-reference incremental dirty-propagation', () {
    test(
        "re-renders the ref host when the TARGET's text is edited (host not "
        'in dirtyIds)', () {
      final (state, ids) = _textRefDoc('Intro');
      final prev = renderState(state, _registry);
      expect(_crossRefText(_findCrossRef(prev.root)), 'Intro');

      // Edit the TARGET only: dirtyIds names "h", NOT the host "p". The
      // cross-reference index expansion must invalidate p.
      final result =
          insertText(state, createPosition(ids[0], 6), 'duction', const {});
      expect(result.dirtyIds.contains(ids[1]), isFalse);
      final out = renderStateIncremental(result.state, _registry,
          prevRoot: prev.root, dirtyIds: result.dirtyIds);
      expect(_crossRefText(_findCrossRef(out.root)), 'Introduction');
    });

    test(
        're-renders the ref host to broken-ref when the bookmarked text is '
        'deleted (host not in dirtyIds)', () {
      final (state, ids) = _textRefDoc('Intro', between: [
        _para([const TextItem(text: 'middle')])
      ]);
      final prev = renderState(state, _registry);
      expect(_crossRefText(_findCrossRef(prev.root)), 'Intro');

      final deleted = deleteRange(state,
          createSpan(createPosition(ids[0], 1), createPosition(ids[0], 6)));
      expect(deleted.dirtyIds.contains(ids[2]), isFalse);
      final out = renderStateIncremental(deleted.state, _registry,
          prevRoot: prev.root, dirtyIds: deleted.dirtyIds);
      // Deleting exactly the bookmarked text removes the bookmark.
      expect(collectBookmarks(deleted.state).containsKey('h'), isFalse);
      expect(_crossRefText(_findCrossRef(out.root)), brokenCrossReferenceText);
    });
  });

  group('print IFC — a cross-reference atom is one offset unit', () {
    test('runs tile the state offsets with the field as a single unit', () {
      final (state, ids) = _doc([
        _para(_bookmarked('h', [const TextItem(text: 'Introduction')])),
        _para([
          const TextItem(text: 'See '),
          _xref({'bookmarkId': 'h', 'refMode': 'text'}),
          const TextItem(text: ' above.'),
        ]),
      ]);
      final host = ids[1];
      expect(inlineContentLength(getBlock(state, host)!.inlineContent!), 12);

      final cascaded = cascadePass(renderState(state, _registry).root);
      final node = (cascaded as ElementBox)
          .children
          .firstWhere((c) => c.key == host.value) as ElementBox;
      final box = layoutBlockTree(
        root: node,
        shaper: createMockShaper(8, 16),
        inlineSize: 1000,
        fallbackStyle: initialComputedStyle,
      );
      final runs = [
        for (final line in box.children.whereType<LineBox>())
          ...line.children.whereType<TextRunBox>(),
      ];
      var expected = 0;
      for (final run in runs) {
        expect(run.logicalOffsetStart, expected, reason: 'run "${run.text}"');
        expected += run.offsetLength;
      }
      expect(expected, 12);
      final field = runs.singleWhere((r) => r.text == 'Introduction');
      expect(field.offsetLength, 1);
      expect(field.logicalOffsetStart, 4);
      final after = runs.firstWhere((r) => r.text.contains('above'));
      expect(after.logicalOffsetStart, 5);
    });
  });

  group('accessibility — cross-reference runs', () {
    test('a bookmark-only reference resolves like the render atom', () {
      final (state, ids) = _doc([
        _para(_bookmarked('h', [const TextItem(text: 'Introduction')])),
        _para([
          _xref({'bookmarkId': 'h', 'refMode': 'text'})
        ]),
      ]);
      final run = buildAccessibilityTree(state).children[1].text!.single;
      expect(run.text, 'Introduction');
      expect(run.fieldKind, 'cross-ref-text');
      expect(run.fieldKey, '${ids[1].value}/inline/0');
      expect(run.sourceOffsetStart, 0);
      expect(run.sourceOffsetEnd, 1);
    });

    test('a dangling bookmark reference reads the broken-reference text', () {
      final (state, _) = _doc([
        _para([
          _xref({'bookmarkId': 'ghost', 'refMode': 'number'})
        ]),
      ]);
      final run = buildAccessibilityTree(state).children.single.text!.single;
      expect(run.text, brokenCrossReferenceText);
    });
  });
}
