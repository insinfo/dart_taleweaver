@TestOn('browser')
library;

// Port of `packages/digital/src/editor-digital/decorations.test.ts`, driven
// through `DigitalEditorHost` (the Dart counterpart of the TS digital
// controller): host decorations (inline / widget / block), the built-in find /
// comment / suggestion highlight layers, edit mapping, `basedOn` mapping, the
// IME redraw guard, decoration pointer events, the widget arrow-key hop, and
// incremental-vs-full render equality.
//
// "structural changes that hit the composed block are deferred, then fully
// applied" lives in `digital_composition_browser_test.dart` (an IME
// reconciler contract, not a decoration API). Not ported: the jsdom-only
// text-run look assertions of the stacked formatting suggestion case (its
// highlight / accept / undo half is ported).

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/decorations/builtin_highlights.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/digital/decoration_pointer.dart'
    show DecorationPointerEventType;
import 'package:taleweaver/src/core/digital/decoration_pointer_dom.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host_config.dart';
import 'package:taleweaver/src/core/digital/render_to_dom.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/find_session.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/find_matches.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

Position _pos(BlockId b, int o) => Position(blockId: b, offset: o);

Selection _span(BlockId a, int ao, BlockId f, int fo) =>
    Selection(anchor: _pos(a, ao), focus: _pos(f, fo));

SetSelectionAction _caret(BlockId b, int o) =>
    SetSelectionAction(_span(b, o, b, o));

List<BlockId> _leaves(State s) => [
      for (final b in iterateLeafBlocksInDocumentOrder(s))
        if (b.inlineContent != null) b.id,
    ];

String _text(State s, BlockId id) {
  final items = resolveBlock(s, id)?.block.inlineContent?.items ?? const [];
  return [for (final i in items) i is TextItem ? i.text : ''].join();
}

int _len(State s, BlockId id) {
  final content = resolveBlock(s, id)?.block.inlineContent;
  return content == null ? 0 : inlineContentLength(content);
}

class _Env {
  final DigitalEditorHost host;
  final web.HTMLElement container;
  _Env(this.host, this.container);

  State get doc => host.editorState.state;

  web.HTMLElement el(BlockId id) {
    final e = container.querySelector('[data-block-id="${id.value}"]');
    if (e == null) throw StateError('no element for $id');
    return e as web.HTMLElement;
  }

  String decoText(String id) {
    final nodes = container.querySelectorAll('[data-tw-deco="$id"]');
    return [
      for (var i = 0; i < nodes.length; i++) nodes.item(i)!.textContent ?? '',
    ].join();
  }

  int count(String selector) => container.querySelectorAll(selector).length;
}

_Env _setup({
  EditorState? initial,
  List<Decoration>? decorations,
  DecorationPointerDomCallback? onDecorationPointer,
}) {
  final container = web.document.createElement('div') as web.HTMLElement;
  web.document.body!.replaceChildren(container);
  final host = DigitalEditorHost.mount(
    container,
    config: DigitalEditorHostConfig(
      initialEditorState: initial,
      decorations: decorations,
      onDecorationPointer: onDecorationPointer,
    ),
  );
  addTearDown(() {
    host.destroy();
    container.remove();
  });
  return _Env(host, container);
}

/// "Anna met Rosa" / "in Berlin".
({_Env env, BlockId p1, BlockId p2}) _twoParas({
  DecorationPointerDomCallback? onDecorationPointer,
}) {
  final env = _setup(onDecorationPointer: onDecorationPointer);
  env.host.dispatch(const InsertTextAction('Anna met Rosa'));
  env.host.dispatch(const SplitNodeAction());
  env.host.dispatch(const InsertTextAction('in Berlin'));
  final ids = _leaves(env.doc);
  return (env: env, p1: ids[0], p2: ids[1]);
}

/// A canonical serialization (sorted attributes, merged adjacent text, the
/// selection-only `tw-selected` look dropped) to compare a reconciled DOM with
/// a fresh full render.
String _canon(web.Node node) {
  if (node.nodeType == web.Node.TEXT_NODE) return 'T(${node.nodeValue})';
  if (node.nodeType != web.Node.ELEMENT_NODE) return '';
  final el = node as web.Element;
  if (el.classList.contains('tw-selected-mark')) return '';
  final attrs = <String>[];
  for (var i = 0; i < el.attributes.length; i++) {
    final a = el.attributes.item(i)!;
    var value = a.value;
    if (a.name == 'class') {
      final tokens = value.split(' ')
        ..removeWhere((t) => t.isEmpty || t == 'tw-selected')
        ..sort();
      value = tokens.join(' ');
      if (value.isEmpty) continue;
    }
    attrs.add('${a.name}="$value"');
  }
  attrs.sort();
  final kids = <String>[];
  var text = StringBuffer();
  var inText = false;
  for (var i = 0; i < el.childNodes.length; i++) {
    final c = el.childNodes.item(i)!;
    if (c.nodeType == web.Node.TEXT_NODE) {
      text.write(c.nodeValue);
      inText = true;
      continue;
    }
    if (inText) {
      if (text.isNotEmpty) kids.add('T($text)');
      text = StringBuffer();
      inText = false;
    }
    final s = _canon(c);
    if (s.isNotEmpty) kids.add(s);
  }
  if (inText && text.isNotEmpty) kids.add('T($text)');
  return '<${el.localName} ${attrs.join(' ')}>${kids.join()}</>';
}

void _expectMatchesFullRender(_Env env, [String reason = '']) {
  final expected = renderDocumentToDom(
    env.doc,
    createDefaultComponentRegistry(),
    createDefaultAttrRegistry(),
    web.document,
    decorations: env.host.mergedDecorations,
  );
  expect(_canon(env.host.renderRoot!), _canon(expected), reason: reason);
}

int _indexIn(web.Node parent, web.Node child) {
  for (var i = 0; i < parent.childNodes.length; i++) {
    if (parent.childNodes.item(i)!.isSameNode(child)) return i;
  }
  return -1;
}

web.MouseEvent _mouse(String type, {bool bubbles = true}) =>
    web.MouseEvent(type, web.MouseEventInit(bubbles: bubbles));

void main() {
  group('digital host decorations', () {
    test('draws inline, widget and block decorations without changing offsets',
        () {
      final t = _twoParas();
      final env = t.env;
      env.host.setDecorations([
        InlineDecoration(
          id: 'anna',
          from: _pos(t.p1, 0),
          to: _pos(t.p1, 4),
          cssClass: 'mention',
          style: const DecorationStyle(
            underline: DecorationUnderline(style: 'wavy', color: 'red'),
          ),
          attributes: const {
            'data-ref': 'r1',
            'onclick': 'x',
            'data-block-id': 'evil',
          },
        ),
        WidgetDecoration(id: 'ghost', at: _pos(t.p2, 9), text: ' and beyond'),
        BlockDecoration(id: 'flag', blockId: t.p2, cssClass: 'flagged'),
      ]);
      final span = env.container.querySelector('[data-tw-deco="anna"]');
      expect(span?.textContent, 'Anna');
      expect(span?.classList.contains('mention'), isTrue);
      expect(span?.getAttribute('data-ref'), 'r1');
      // Reserved / handler attributes are dropped.
      expect(span?.hasAttribute('onclick'), isFalse);
      expect(span?.hasAttribute('data-block-id'), isFalse);
      expect(
          span?.getAttribute('style'), contains('text-decoration-style: wavy'));
      expect(env.el(t.p2).classList.contains('flagged'), isTrue);
      final widget =
          env.container.querySelector('[data-tw-widget][data-tw-deco="ghost"]');
      expect(widget?.textContent, ' and beyond');
      expect(widget?.getAttribute('contenteditable'), 'false');

      // The caret at the end of p2 lands BEFORE the widget, and typing goes
      // into the document only.
      env.host.dispatch(_caret(t.p2, 9));
      env.host.dispatch(const InsertTextAction('!'));
      expect(_text(env.doc, t.p2), 'in Berlin!');
      // Typing AT a side-1 widget's position moves it after the insertion.
      final ghost = env.host.decorations.decorations
          .whereType<WidgetDecoration>()
          .firstWhere((d) => d.id == 'ghost');
      expect(ghost.at.offset, 10);
    });

    test('keeps ranges attached through edits; untouched blocks keep their DOM',
        () {
      final t = _twoParas();
      final env = t.env;
      env.host.setDecorations([
        InlineDecoration(id: 'rosa', from: _pos(t.p1, 9), to: _pos(t.p1, 13)),
        InlineDecoration(id: 'berlin', from: _pos(t.p2, 3), to: _pos(t.p2, 9)),
      ]);
      final p2El = env.el(t.p2);
      env.host.dispatch(_caret(t.p1, 0));
      env.host.dispatch(const InsertTextAction('Then '));
      expect(env.decoText('rosa'), 'Rosa');
      expect(env.decoText('berlin'), 'Berlin');
      // Untouched block's DOM kept by reference.
      expect(env.el(t.p2).isSameNode(p2El), isTrue);

      // Replacing the set with an equal one keeps the elements.
      final p1El = env.el(t.p1);
      env.host.setDecorations([
        InlineDecoration(id: 'rosa', from: _pos(t.p1, 14), to: _pos(t.p1, 18)),
        InlineDecoration(id: 'berlin', from: _pos(t.p2, 3), to: _pos(t.p2, 9)),
      ]);
      expect(env.el(t.p1).isSameNode(p1El), isTrue);
      expect(env.decoText('rosa'), 'Rosa');

      // Deleting the decorated text removes the decoration.
      env.host.dispatch(DeleteRangeAction(_span(t.p2, 2, t.p2, 9)));
      expect(env.host.decorations.decorations.map((d) => d.id), ['rosa']);
      expect(env.container.querySelector('[data-tw-deco="berlin"]'), isNull);
    });

    test(
        'never rebuilds the block under an active IME composition; draws '
        'after it ends', () {
      final t = _twoParas();
      final env = t.env;
      final el = env.el(t.p1);
      final text = el.querySelector('span')?.firstChild ?? el;
      web.window.getSelection()!.setBaseAndExtent(text, 1, text, 1);
      env.host.surface.dispatchEvent(web.CompositionEvent('compositionstart'));
      env.host.setDecorations([
        InlineDecoration(id: 'anna', from: _pos(t.p1, 0), to: _pos(t.p1, 4)),
      ]);
      // Composition DOM untouched.
      expect(env.el(t.p1).isSameNode(el), isTrue);
      expect(env.count('[data-tw-deco]'), 0);
      expect(text.parentNode, isNotNull);
      env.host.surface.dispatchEvent(web.CompositionEvent(
          'compositionend', web.CompositionEventInit(data: '')));
      expect(env.decoText('anna'), 'Anna');
    });

    test('widgets are never copied', () {
      final t = _twoParas();
      final env = t.env;
      env.host.setDecorations([
        WidgetDecoration(id: 'ghost', at: _pos(t.p1, 4), text: 'GHOST'),
      ]);
      env.host.dispatch(SetSelectionAction(_span(t.p1, 0, t.p2, 2)));
      final data = web.DataTransfer();
      env.host.surface.dispatchEvent(web.ClipboardEvent(
        'copy',
        web.ClipboardEventInit(
            clipboardData: data, bubbles: true, cancelable: true),
      ));
      expect(data.getData('text/plain'), 'Anna met Rosa\nin');
      expect(data.getData('text/html'), isNot(contains('GHOST')));
    });

    test(
        'orders widgets by side, keeps them outside inline wrappers, and puts '
        'the caret between', () {
      final t = _twoParas();
      final env = t.env;
      env.host.setDecorations([
        InlineDecoration(
          id: 'anna',
          from: _pos(t.p1, 0),
          to: _pos(t.p1, 4),
          style: const DecorationStyle(backgroundColor: 'red'),
        ),
        WidgetDecoration(id: 'after', at: _pos(t.p1, 4), text: 'A'),
        WidgetDecoration(
            id: 'before', at: _pos(t.p1, 4), side: Assoc.before, text: 'B'),
      ]);
      final widgets = env.container.querySelectorAll('[data-tw-widget]');
      expect([
        for (var i = 0; i < widgets.length; i++)
          (widgets.item(i)! as web.Element).getAttribute('data-tw-deco'),
      ], [
        'before',
        'after'
      ]);
      for (var i = 0; i < widgets.length; i++) {
        final w = widgets.item(i)! as web.Element;
        expect(
            w.closest('[data-tw-deco="anna"]:not([data-tw-widget])'), isNull);
      }
      env.host.dispatch(_caret(t.p1, 4));
      final range = web.window.getSelection()!.getRangeAt(0);
      final probe = web.document.createElement('i');
      range.insertNode(probe);
      // The caret sits after the side=-1 widget and before the side=1 widget.
      String? decoOf(web.Node? n) =>
          n != null && n.nodeType == web.Node.ELEMENT_NODE
              ? (n as web.Element).getAttribute('data-tw-deco')
              : null;
      expect(decoOf(probe.previousSibling), 'before');
      expect(decoOf(probe.nextSibling), 'after');
      probe.remove();
    });

    test('ArrowRight hops the DOM caret over a widget so no keypress is dead',
        () {
      final t = _twoParas();
      final env = t.env;
      env.host.setDecorations([
        WidgetDecoration(id: 'w', at: _pos(t.p1, 4), text: 'W'),
      ]);
      env.host.dispatch(_caret(t.p1, 4));
      env.host.surface.dispatchEvent(web.KeyboardEvent(
          'keydown', web.KeyboardEventInit(key: 'ArrowRight', bubbles: true)));
      final sel = web.window.getSelection()!;
      final widget = env.container.querySelector('[data-tw-widget]')!;
      final parent = widget.parentNode!;
      expect(sel.focusNode?.isSameNode(parent), isTrue);
      expect(sel.focusOffset, _indexIn(parent, widget) + 1);
    });

    test(
        'refuses unsafe host attributes and style injection without breaking '
        'rendering', () {
      final t = _twoParas();
      final env = t.env;
      expect(
        () => env.host.setDecorations([
          InlineDecoration(
            id: 'x',
            from: _pos(t.p1, 0),
            to: _pos(t.p1, 4),
            attributes: const {'bad name': '1', 'data-ok': '1'},
            style: const DecorationStyle(backgroundColor: 'red; display: none'),
          ),
        ]),
        returnsNormally,
      );
      final span = env.container.querySelector('[data-tw-deco="x"]');
      expect(span?.getAttribute('data-ok'), '1');
      expect(span?.getAttribute('style') ?? '', isNot(contains('display')));
    });

    test('draws block decorations on images and drops them with their block',
        () {
      final t = _twoParas();
      final env = t.env;
      env.host.dispatch(_caret(t.p2, 9));
      env.host.dispatch(const InsertImageAction('data:image/png;base64,AA==',
          width: 10, height: 10));
      final img = env.container.querySelector('img[data-block-id]');
      final imgId = img?.getAttribute('data-block-id');
      if (imgId == null) fail('no image block');
      env.host.setDecorations([
        BlockDecoration(
            id: 'fig', blockId: BlockId(imgId), cssClass: 'flagged'),
        BlockDecoration(id: 'p2', blockId: t.p2, cssClass: 'flagged'),
      ]);
      expect(env.container.querySelector('img')?.classList.contains('flagged'),
          isTrue);
      env.host.dispatch(DeleteRangeAction(_span(t.p1, 13, t.p2, 9)));
      expect(env.host.decorations.decorations.map((d) => d.id),
          isNot(contains('p2')));
      _expectMatchesFullRender(env);
    });

    test('comment and suggestion highlights follow edits', () {
      final t = _twoParas();
      final env = t.env;
      env.host.dispatch(SetSelectionAction(_span(t.p1, 0, t.p1, 4)));
      env.host.dispatch(const AddCommentAction('c1', 'a', 'b', 1));
      env.host.setCommentHighlights(
          [const CommentHighlight(commentId: CommentId('c1'), active: true)]);
      expect(env.decoText('tw-comment:c1'), 'Anna');
      env.host.dispatch(_caret(t.p1, 0));
      env.host.dispatch(const InsertTextAction('So '));
      // The comment range is re-resolved from live state after the edit.
      expect(env.decoText('tw-comment:c1'), endsWith('Anna'));
      expect(env.count('.tw-comment-active'), greaterThan(0));
      env.host.clearCommentHighlights();
      expect(env.count('.tw-comment'), 0);
    });

    test('find / replace session: from the caret, live through edits, replace',
        () {
      final t = _twoParas();
      final env = t.env;
      env.host.dispatch(_caret(t.p1, 6));
      // "n": Anna ×2 (before the caret), "in", "Berlin" → the first at/after
      // the caret is #2.
      final started = env.host.findStart('n');
      expect([started.total, started.activeIndex], [4, 2]);
      expect(env.count('.tw-find-active'), 1);
      expect(env.count('.tw-find'), 4);
      expect(env.host.findNext().activeIndex, 3);
      env.host.dispatch(_caret(t.p2, 0));
      env.host.dispatch(const InsertTextAction('n'));
      expect(env.host.findStatus().total, 5); // re-found after the edit
      expect(env.count('.tw-find'), 5);
      env.host.replaceAll('m');
      expect(env.host.findStatus().total, 0);
      expect(env.count('.tw-find'), 0);
      env.host.findClose();
      final closed = env.host.findStatus();
      expect([closed.total, closed.activeIndex], [0, -1]);
      expect(_text(env.doc, t.p1), 'Amma met Rosa');
    });

    test(
        'decorations computed against an older Document are mapped onto the '
        'current one', () {
      final t = _twoParas();
      final env = t.env;
      // The host snapshots, computes asynchronously…
      final basedOn = env.host.version;
      env.host.dispatch(_caret(t.p1, 0));
      // …while the user types.
      env.host.dispatch(const InsertTextAction('So '));
      env.host.setDecorations([
        InlineDecoration(id: 'rosa', from: _pos(t.p1, 9), to: _pos(t.p1, 13)),
      ], basedOn: basedOn);
      // Not "o Ro" (the raw offsets now).
      expect(env.decoText('rosa'), 'Rosa');
    });

    test('built-in find highlights draw through the same layer', () {
      final t = _twoParas();
      final env = t.env;
      final matches = findMatches(env.doc, 'e');
      env.host.setFindHighlights(matches, 1);
      expect(env.count('.tw-find'), matches.length);
      expect(env.count('.tw-find-active'), 1);
      env.host.clearFindHighlights();
      expect(env.count('.tw-find'), 0);
    });

    test(
        'reports pointer enter / leave / click with the live decoration and '
        'rects', () {
      final events = <DecorationPointerDomEvent>[];
      final env = _setup(onDecorationPointer: events.add);
      env.host.dispatch(const InsertTextAction('Anna'));
      final p = _leaves(env.doc).first;
      env.host.setDecorations([
        InlineDecoration(
          id: 'anna',
          from: _pos(p, 0),
          to: _pos(p, 4),
          data: const {'refId': 'r1'},
        ),
      ]);
      final span = env.container.querySelector('[data-tw-deco="anna"]')!;
      span.dispatchEvent(_mouse('mouseover'));
      span.dispatchEvent(_mouse('click'));
      env.host.surface.dispatchEvent(_mouse('mouseleave', bubbles: false));
      expect(events.map((e) => e.type), [
        DecorationPointerEventType.enter,
        DecorationPointerEventType.click,
        DecorationPointerEventType.leave,
      ]);
      expect(events[0].decoration.data, {'refId': 'r1'});
      expect(events[0].rects, isNotEmpty);
      expect(events[0].rect.width, greaterThan(0));

      // Removing a hovered decoration reports `leave` with its last-known
      // snapshot.
      events.clear();
      env.container
          .querySelector('[data-tw-deco="anna"]')!
          .dispatchEvent(_mouse('mouseover'));
      env.host.setDecorations(const []);
      expect(events.map((e) => '${e.type.name}:${e.decoration.id}'),
          ['enter:anna', 'leave:anna']);

      // Block decorations and widgets report too.
      events.clear();
      env.host.setDecorations([
        BlockDecoration(id: 'blk', blockId: p),
        WidgetDecoration(id: 'wid', at: _pos(p, 4), text: 'W'),
      ]);
      env.container
          .querySelector('[data-tw-widget]')!
          .dispatchEvent(_mouse('click'));
      expect(
          events.map((e) => e.decoration.id).toList()..sort(), ['blk', 'wid']);
    });

    test('initial decorations from the config are drawn at mount', () {
      final seed = reduceEditor(createInitialEditorState(),
          const InsertTextAction('Hello'), const EditorConfig());
      final p = _leaves(seed.state).first;
      final env = _setup(
        initial: EditorState(
          state: seed.state,
          selection: _span(p, 0, p, 0),
          history: createHistory(seed.state),
          containerWidth: 800,
        ),
        decorations: [
          InlineDecoration(id: 'h', from: _pos(p, 0), to: _pos(p, 2)),
        ],
      );
      expect(env.decoText('h'), 'He');
      expect(env.host.decorations.decorations.single.id, 'h');
    });

    for (final initialSeed in [7, 42, 1234]) {
      test(
          'incremental DOM always equals a full re-render (randomized edits + '
          'decorations, seed $initialSeed)', () {
        final env = _setup();
        var seed = initialSeed;
        int rand(int n) {
          seed = (seed * 1103515245 + 12345) % 2147483648;
          return seed % n;
        }

        final actions = <EditorAction Function()>[
          () => InsertTextAction(['a', 'Anna ', 'xy', ' '][rand(4)]),
          () => const SplitNodeAction(),
          () => const DeleteBackwardAction(),
          () => ToggleListAction(rand(2) == 0 ? 'ordered' : 'unordered'),
          () => const ListIndentAction(),
          () => const ListOutdentAction(),
          () => const UndoAction(),
          () => const RedoAction(),
          () => const ToggleStyleAction('bold'),
          () => const InsertTableAction(2, 2),
          () => const InsertHorizontalLineAction(),
          () => rand(2) == 0
              ? const SetHeadingLevelAction(2)
              : const SetBlockTypeAction('paragraph'),
          () => const PasteTextAction('one\ntwo\nthree'),
          () => const DeleteForwardAction(),
          () => const SectionBreakAction(),
          () => const InsertImageAction('data:image/png;base64,AA==',
              width: 4, height: 4),
        ];
        for (var i = 0; i < 150; i++) {
          final ids = _leaves(env.doc);
          if (ids.isNotEmpty && rand(3) == 0) {
            final target = ids[rand(ids.length)];
            env.host.dispatch(_caret(target, rand(_len(env.doc, target) + 1)));
          }
          final make = actions[rand(actions.length)];
          env.host.dispatch(make());
          if (i % 10 == 0) {
            final decos = <Decoration>[];
            final leaves = _leaves(env.doc);
            for (var k = 0; k < leaves.length; k++) {
              final id = leaves[k];
              final len = _len(env.doc, id);
              if (len >= 2) {
                decos.add(InlineDecoration(
                    id: 'd$k',
                    from: _pos(id, 0),
                    to: _pos(id, 2),
                    cssClass: 'c'));
              }
              if (k % 2 == 0) {
                decos.add(
                    WidgetDecoration(id: 'w$k', at: _pos(id, len), text: '…'));
              }
              if (k % 3 == 0) {
                decos.add(WidgetDecoration(
                    id: 'v$k',
                    at: _pos(id, len < 1 ? len : 1),
                    side: Assoc.before,
                    text: '‹'));
              }
              if (k % 4 == 1) {
                decos.add(
                    BlockDecoration(id: 'b$k', blockId: id, cssClass: 'flag'));
              }
            }
            env.host.setDecorations(decos);
          }
          _expectMatchesFullRender(env, 'after step $i');
        }
      }, timeout: const Timeout(Duration(seconds: 60)));
    }
  });

  group('digital host — stacked formatting suggestions', () {
    const direct = EditorConfig();
    const alice = EditorConfig(suggestingAuthor: 'alice', now: _one);
    const bob = EditorConfig(suggestingAuthor: 'bob', now: _two);

    test('both highlights draw; accepting one keeps the other', () {
      var e = reduceEditor(createInitialEditorState(),
          const InsertTextAction('abcdefgh'), direct);
      final p = e.selection.focus.blockId;
      e = reduceEditor(e, SetSelectionAction(_span(p, 0, p, 4)), alice);
      e = reduceEditor(e, const ToggleStyleAction('bold'), alice);
      e = reduceEditor(e, SetSelectionAction(_span(p, 2, p, 6)), bob);
      e = reduceEditor(e, const ToggleStyleAction('italic'), bob);
      final ids = [for (final s in getSuggestions(e.state)) s.id];
      expect(ids, hasLength(2));
      final a = ids[0];
      final b = ids[1];

      final env = _setup(
        initial: EditorState(
          state: e.state,
          selection: _span(p, 0, p, 0),
          history: createHistory(e.state),
          containerWidth: 800,
        ),
      );
      env.host.setSuggestionHighlights([
        for (final id in ids) SuggestionHighlight(suggestionId: id),
      ]);
      expect(env.decoText('tw-suggestion:${a.value}'), 'abcd');
      expect(env.decoText('tw-suggestion:${b.value}'), 'cdef');

      env.host.dispatch(AcceptSuggestionAction(b.value));
      expect(env.decoText('tw-suggestion:${a.value}'), 'abcd');
      expect(env.decoText('tw-suggestion:${b.value}'), '');

      // The accept is its own undo entry: undo restores `b` (record and
      // tagged runs), and its highlight is re-derived from live state.
      env.host.dispatch(const UndoAction());
      expect(resolveSuggestionRange(env.doc, b), isNotNull);
      expect(env.decoText('tw-suggestion:${b.value}'), 'cdef');
      expect(env.decoText('tw-suggestion:${a.value}'), 'abcd');
    });

    test(
        'an embed-only formatting suggestion (a tab) is highlighted on the '
        'embed', () {
      var e = reduceEditor(
          createInitialEditorState(), const InsertTextAction('ab'), direct);
      e = reduceEditor(e, const InsertTabAction(), direct);
      e = reduceEditor(e, const InsertTextAction('cd'), direct);
      final p = e.selection.focus.blockId;
      e = reduceEditor(e, SetSelectionAction(_span(p, 2, p, 3)), alice);
      e = reduceEditor(e, const ToggleStyleAction('bold'), alice);
      final suggestions = getSuggestions(e.state);
      expect(suggestions, hasLength(1));
      final only = suggestions.single;

      final env = _setup(
        initial: EditorState(
          state: e.state,
          selection: _span(p, 0, p, 0),
          history: createHistory(e.state),
          containerWidth: 800,
        ),
      );
      env.host.setSuggestionHighlights(
          [SuggestionHighlight(suggestionId: only.id)]);
      final deco = env.container
          .querySelector('[data-tw-deco="tw-suggestion:${only.id.value}"]');
      expect(deco, isNotNull);
      // The band wraps exactly the tab.
      expect(deco?.textContent, '');
      expect(deco?.querySelector('[data-inline-embed]'), isNotNull);
    });
  });

  test('the host find status is empty after destroy', () {
    final t = _twoParas();
    t.env.host.destroy();
    final s = t.env.host.findStart('n');
    expect(s, isA<FindStatus>());
    expect([s.total, s.activeIndex], [0, -1]);
  });
}

int _one() => 1;
int _two() => 2;
