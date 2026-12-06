@TestOn('browser')
library;

// Port of `packages/digital/src/perf/typing-latency.test.ts` and
// `packages/digital/src/perf/selection-latency.test.ts`, driven through
// `DigitalEditorHost`.
//
// The REAL gates are deterministic counts, independent of machine load:
// - typing: DOM blocks touched per keystroke (a `MutationObserver` over the
//   surface; the Dart counterpart of the TS `digital.renderBlock` count) and
//   per one-decoration `setDecorations`; every untouched block keeps its DOM
//   element by reference;
// - selection: `digital.selectedParagraph` (¶ indicators touched) and
//   `digital.selectedParagraphWalk` (blocks walked) per Shift+Down step / per
//   remote change, from the perf trace.
// Wall-clock checks are COARSE backstops (generous budgets: the Dart DOM
// reconciler re-renders the document to diff it, and the snapshot undo
// manager copies it, per keystroke). Not ported (no Dart instrumentation):
// the TS `render.blockBody` (core render) and `decorations.mapped` counts —
// the decoration count is checked as a liveness proxy instead.

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/decorations/builtin_highlights.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host_config.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/perf/perf_trace.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/collab.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/tw_doc.dart';

/// Coarse wall-clock backstop (TS: 100 ms on jsdom).
const double _backstopMs = 250;

/// DOM blocks touched per keystroke (TS `digital.renderBlock` ≤ 5).
const int _domBlocksPerKeystroke = 5;

/// DOM blocks touched per one-decoration update (TS ≤ 3).
const int _domBlocksPerUpdate = 3;

const int _steps = 50;

Position _pos(BlockId b, int o) => Position(blockId: b, offset: o);
Selection _caret(BlockId b, int o) =>
    Selection(anchor: _pos(b, o), focus: _pos(b, o));

State _chapter(int paragraphs) {
  final words =
      'the quick brown fox jumps over a lazy dog while Anna watches'.split(' ');
  return buildDocumentFromTree(
    ContainerBlockNode(
      type: 'document',
      attrs: const {},
      children: [
        for (var p = 0; p < paragraphs; p++)
          LeafBlockNode(
            type: 'paragraph',
            attrs: const {},
            inlineContent: InlineContent([
              TextItem(
                text: [
                  for (var w = 0; w < 50; w++) words[(p + w) % words.length]
                ].join(' '),
              ),
            ]),
          ),
      ],
    ),
    const {},
    createTestAllocator('perf'),
  );
}

List<BlockId> _paragraphIds(State document) => [
      for (final b in iterateLeafBlocksInDocumentOrder(document))
        if (b.inlineContent != null) b.id,
    ];

int _countOf(String label) {
  for (final e in report().entries) {
    if (e.label == label) return e.count;
  }
  return 0;
}

double _median(List<double> samples) {
  final sorted = [...samples]..sort();
  return sorted.isEmpty ? 0 : sorted[sorted.length ~/ 2];
}

DigitalEditorHost _mount(State document,
    {Selection? selection,
    DigitalRemoteChanges remoteChanges = DigitalRemoteChanges.ignore}) {
  final container = web.document.createElement('div') as web.HTMLElement;
  web.document.body!.replaceChildren(container);
  final first = _paragraphIds(document).first;
  final host = DigitalEditorHost.mount(
    container,
    config: DigitalEditorHostConfig(
      mac: false,
      remoteChanges: remoteChanges,
      initialEditorState: EditorState(
        state: document,
        selection: selection ?? _caret(first, 0),
        history: createHistory(document),
        containerWidth: 800,
      ),
    ),
  );
  addTearDown(() {
    host.destroy();
    container.remove();
  });
  return host;
}

/// The DOM blocks a host operation touches: every mutation record's target
/// mapped to its innermost `[data-block-id]` element.
class _TouchedBlocks {
  _TouchedBlocks(this.surface) {
    _observer = web.MutationObserver(
        ((JSArray<web.MutationRecord> _, web.MutationObserver __) {}).toJS);
    _observer.observe(
      surface,
      web.MutationObserverInit(
        childList: true,
        subtree: true,
        attributes: true,
        characterData: true,
      ),
    );
    addTearDown(() => _observer.disconnect());
  }

  final web.HTMLElement surface;
  late final web.MutationObserver _observer;

  /// Drops pending records.
  void reset() => _observer.takeRecords();

  /// The distinct blocks touched since the last [reset] / [take].
  Set<String> take() {
    final out = <String>{};
    final records = _observer.takeRecords().toDart;
    for (final r in records) {
      web.Node? cur = r.target;
      while (cur != null && !cur.isSameNode(surface)) {
        if (cur.nodeType == web.Node.ELEMENT_NODE) {
          final id = (cur as web.Element).getAttribute('data-block-id');
          if (id != null && id.isNotEmpty) {
            out.add(id);
            break;
          }
        }
        cur = cur.parentNode;
      }
    }
    return out;
  }
}

({List<double> samples, double domBlocks}) _counted(
    int times, _TouchedBlocks touched, void Function(int i) fn) {
  final samples = <double>[];
  var blocks = 0;
  for (var i = 0; i < times; i++) {
    touched.reset();
    final t = web.window.performance.now();
    fn(i);
    samples.add(web.window.performance.now() - t);
    blocks += touched.take().length;
  }
  return (samples: samples, domBlocks: blocks / times);
}

/// Whether every block in [ids] except [except] kept its DOM element.
bool _untouchedKept(DigitalEditorHost host, List<BlockId> ids,
    Map<BlockId, web.HTMLElement?> before, Set<BlockId> except) {
  for (final id in ids) {
    if (except.contains(id)) continue;
    final now = host.blockElement(id);
    final was = before[id];
    if (now == null || was == null || !now.isSameNode(was)) return false;
  }
  return true;
}

void main() {
  group('digital typing latency (20k words, 1,000 decorations)', () {
    test('stays within budget for keystrokes and decoration updates', () {
      final document = _chapter(400);
      final host = _mount(document);
      final ids = _paragraphIds(document);
      final decorations = <Decoration>[];
      for (var p = 0; p < ids.length; p++) {
        for (final start in [4, 40, 120].sublist(0, p.isEven ? 3 : 2)) {
          decorations.add(InlineDecoration(
            id: 'e$p:$start',
            from: _pos(ids[p], start),
            to: _pos(ids[p], start + 5),
            cssClass: 'mention',
          ));
        }
      }
      expect(decorations, hasLength(1000));
      host.setDecorations(decorations);
      final target = ids[200];
      host.dispatch(SetSelectionAction(_caret(target, 10)));
      final elements = {for (final id in ids) id: host.blockElement(id)};

      final touched = _TouchedBlocks(host.surface);
      final typing = _counted(
          60, touched, (_) => host.dispatch(const InsertTextAction('x')));
      expect(_untouchedKept(host, ids, elements, {target}), isTrue);
      final updates = _counted(30, touched, (i) {
        host.setDecorations([
          for (var k = 0; k < decorations.length; k++)
            k == 500
                ? InlineDecoration(
                    id: decorations[k].id,
                    from: (decorations[k] as InlineDecoration).from,
                    to: (decorations[k] as InlineDecoration).to,
                    cssClass: 'mention v$i',
                  )
                : decorations[k],
        ]);
      });
      print('typing median ${_median(typing.samples).toStringAsFixed(2)}ms '
          'domBlocks ${typing.domBlocks}; decoration update median '
          '${_median(updates.samples).toStringAsFixed(2)}ms domBlocks '
          '${updates.domBlocks}');
      // Liveness first: a silent probe must not pass a budget vacuously.
      expect(typing.domBlocks, greaterThan(0));
      expect(typing.domBlocks, lessThanOrEqualTo(_domBlocksPerKeystroke));
      expect(updates.domBlocks, greaterThan(0));
      expect(updates.domBlocks, lessThanOrEqualTo(_domBlocksPerUpdate));
      expect(_median(typing.samples), lessThan(_backstopMs));
      expect(_median(updates.samples), lessThan(_backstopMs));
      expect(host.decorations.decorations, hasLength(1000));
      expect(_paragraphIds(host.editorState.state), hasLength(400));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
        'stays within budget on a ~100-page document with comment highlights '
        'shown', () {
      final document = _chapter(1000);
      final host = _mount(document);
      final ids = _paragraphIds(document);
      final first = ids[0];
      final target = ids[500];
      host.dispatch(SetSelectionAction(
          Selection(anchor: _pos(first, 0), focus: _pos(first, 9))));
      host.dispatch(const AddCommentAction('c', 'a', 'b', 1));
      host.setCommentHighlights([CommentHighlight(commentId: CommentId('c'))]);
      host.setDecorations([
        for (var k = 0; k < ids.length; k++)
          InlineDecoration(
              id: 'd$k', from: _pos(ids[k], 4), to: _pos(ids[k], 9)),
      ]);
      expect(
          host.surface.querySelectorAll('.tw-comment').length, greaterThan(0));
      host.dispatch(SetSelectionAction(_caret(target, 10)));
      final touched = _TouchedBlocks(host.surface);
      final typing = _counted(
          40, touched, (_) => host.dispatch(const InsertTextAction('x')));
      print('100-page typing median '
          '${_median(typing.samples).toStringAsFixed(2)}ms domBlocks '
          '${typing.domBlocks}');
      expect(typing.domBlocks, greaterThan(0));
      expect(typing.domBlocks, lessThanOrEqualTo(_domBlocksPerKeystroke));
      expect(_median(typing.samples), lessThan(_backstopMs));
      expect(host.decorations.decorations, hasLength(1000));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('digital selected-¶ latency (Shift+Down, 1-page vs 100-page selection)',
      () {
    ({
      List<int> touched,
      List<int> walked,
      int replaced,
      double medianMs,
      int selected,
    }) shiftDown(int from) {
      final document = _chapter(1000);
      final ids = _paragraphIds(document);
      final host = _mount(document);
      host.dispatch(SetSelectionAction(
          Selection(anchor: _pos(ids[0], 0), focus: _pos(ids[from], 0))));
      web.Node text(int i) =>
          host.blockElement(ids[i])!.querySelector('span')!.firstChild!;
      final sel = web.window.getSelection()!;
      final elements = {for (final id in ids) id: host.blockElement(id)};
      final touched = <int>[];
      final walked = <int>[];
      final samples = <double>[];
      for (var step = 1; step <= _steps; step++) {
        final anchorText = text(0);
        final focusText = text(from + step); // DOM lookups outside timing
        resetPerfTrace();
        setPerfTraceEnabled(true);
        final t = web.window.performance.now();
        try {
          // Shift+Down: the focus moves one paragraph.
          sel.setBaseAndExtent(anchorText, 0, focusText, 0);
          web.document.dispatchEvent(web.Event('selectionchange'));
        } finally {
          samples.add(web.window.performance.now() - t);
          setPerfTraceEnabled(false);
        }
        touched.add(_countOf('digital.selectedParagraph'));
        walked.add(_countOf('digital.selectedParagraphWalk'));
      }
      expect(host.editorState.selection.focus, _pos(ids[from + _steps], 0));
      var replaced = 0;
      for (final id in ids) {
        if (!(host.blockElement(id)?.isSameNode(elements[id]) ?? false)) {
          replaced++;
        }
      }
      return (
        touched: touched,
        walked: walked,
        replaced: replaced,
        medianMs: _median(samples),
        selected: host.surface.querySelectorAll('.tw-selected').length,
      );
    }

    test('touches one ¶ per step at both sizes', () {
      final small = shiftDown(10);
      final large = shiftDown(900);
      print('Shift+Down median ${small.medianMs.toStringAsFixed(2)}ms '
          '(1-page selection) vs ${large.medianMs.toStringAsFixed(2)}ms '
          '(100-page selection)');
      expect(small.touched, List<int>.filled(_steps, 1));
      expect(large.touched, small.touched);
      // The model walk is the changed blocks too, never the selection.
      expect(
          small.walked.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(4));
      expect(large.walked, small.walked);
      expect(small.replaced, 0);
      expect(large.replaced, 0);
      expect(small.selected, 10 + _steps);
      expect(large.selected, 900 + _steps);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group("digital selected-¶ under a peer's edit", () {
    test(
        'a remote keystroke while a 900-paragraph selection is held walks a '
        'constant number of blocks', () {
      final document = _chapter(1000);
      final ids = _paragraphIds(document);
      // The peer: a second editor over the SAME shared document writing under
      // a foreign transaction origin (the Dart counterpart of a synced Y.Doc
      // replica).
      final peer = createEditor(const EditorConfig(),
          document: document, selection: _caret(ids[450], 3));
      final off = subscribeForeignChanges(peer.document, 'peer',
          (dirty) => peer.dispatch(ApplyForeignChangeAction(dirty)));
      addTearDown(off);
      void peerDispatch(EditorAction action) =>
          runWithTransactionOrigin('peer', () => peer.dispatch(action));

      final host =
          _mount(document, remoteChanges: DigitalRemoteChanges.observe);
      host.dispatch(SetSelectionAction(
          Selection(anchor: _pos(ids[0], 0), focus: _pos(ids[900], 0))));
      final walks = <int>[];
      int traced(void Function() fn) {
        resetPerfTrace();
        setPerfTraceEnabled(true);
        try {
          fn();
        } finally {
          setPerfTraceEnabled(false);
        }
        return _countOf('digital.selectedParagraphWalk');
      }

      for (final (i, text) in [(450, 'x'), (0, 'y'), (900, 'z'), (950, 'w')]) {
        peerDispatch(SetSelectionAction(_caret(ids[i], 3)));
        walks.add(traced(() => peerDispatch(InsertTextAction(text))));
      }
      // A peer's Enter inside the selection: the new ¶ is selected, without a
      // selection walk.
      peerDispatch(SetSelectionAction(_caret(ids[300], 3)));
      walks.add(traced(() => peerDispatch(const SplitNodeAction())));
      expect(host.surface.querySelectorAll('.tw-selected').length, 901);
      // The peer removes the anchor's paragraph (merging it into the next):
      // the anchor maps to the survivor, without a selection walk.
      peerDispatch(SetSelectionAction(
          Selection(anchor: _pos(ids[0], 0), focus: _pos(ids[1], 0))));
      walks.add(traced(() => peerDispatch(const DeleteBackwardAction())));
      expect(getBlock(host.editorState.state, ids[0]), isNull);
      expect(host.editorState.selection.anchor.blockId, ids[1]);
      print('selected-¶ walk per remote change, 900-paragraph selection: '
          '${walks.join(', ')}');
      expect(host.surface.textContent, contains('x'));
      expect(walks.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(8));
      expect(host.surface.querySelectorAll('.tw-selected').length, 900);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
