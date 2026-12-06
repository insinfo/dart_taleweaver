// Port of `state/ops/replace-with-fragment.test.ts`
// (`insertFragmentAsSuggestion`, `replaceWithSuggestedFragment` PF-1/PF-2).
//
// Divergence: no implicit final section — `blockSeq` walks the root.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_blocks_after.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/fragment.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/insert.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/resolve.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/state_ops_flow_helpers.dart';

SuggestionMintInput _input(String sid) =>
    SuggestionMintInput(id: SuggestionId(sid), author: 'alice', createdAt: 1);

ReplaceSuggestionInput _repl(String d, String i) => ReplaceSuggestionInput(
    deletionId: SuggestionId(d),
    insertionId: SuggestionId(i),
    author: 'alice',
    createdAt: 1);

State _oneBlock([String s = 'abcdef']) => paragraphsDoc([
      ('p', [text(s)])
    ]);

State _twoBlocks(String a, String b) => paragraphsDoc([
      ('p1', [text(a)]),
      ('p2', [text(b)]),
    ]);

String _blockText(State s, String b) => (itemsOf(s, b) ?? const <InlineItem>[])
    .map((i) => i is TextItem ? i.text : '')
    .join();

BreakSuggestion? _breakOf(State s, String b) =>
    resolveBlock(s, id(b))?.block.breakSuggestion;

List<String> _blockSeq(State s) => childIds(s, 'doc');

List<SiblingBlockInit> _lines(List<String> lines) => [
      for (final l in lines)
        SiblingBlockInit(
            type: 'paragraph', inlineContent: inlineContent([text(l)]))
    ];

List<String> _kinds(State s) => [for (final x in getSuggestions(s)) x.kind];

Position _pos(String b, int o) => Position(blockId: id(b), offset: o);

State _fnDoc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('m')])),
    ], embedContents: [
      buildBlock(
          id: 'fn',
          type: 'body-container',
          firstChildId: 'fnp',
          lastChildId: 'fnp'),
      buildBlock(
          id: 'fnp',
          type: 'paragraph',
          parentId: 'fn',
          inlineContent: inlineContent([text('body')])),
    ]);

void main() {
  group(
      'insertFragmentAsSuggestion — collapsed-span tracked fragment insert (PF-1)',
      () {
    test(
        'single-line fragment ≡ mintInsertion (no split, tagged run, suffix preserved)',
        () {
      final r = insertFragmentAsSuggestion(_oneBlock(), _pos('p', 3),
          _lines(['Z']), _input('s1'), createTestAllocator());
      final d = r.result.document;
      expect(_blockText(d, 'p'), 'abcZdef');
      expect(_kinds(d), ['insertion']);
      final z = itemsOf(d, 'p')!
          .whereType<TextItem>()
          .firstWhere((i) => i.text == 'Z');
      expect(z.attrs[insertionSuggestionAttr], 's1');
      expect(r.endPosition, _pos('p', 4));
    });

    test(
        'two-line fragment splits the block: a new head holds prefix+line0 (its ¶ keyed); B holds line1+suffix',
        () {
      final r = insertFragmentAsSuggestion(_oneBlock(), _pos('p', 3),
          _lines(['X', 'Y']), _input('s1'), createTestAllocator());
      final d = r.result.document;
      final seq = _blockSeq(d);
      expect(seq.length, 2);
      expect(_blockText(d, seq[0]), 'abcX');
      expect(_blockText(d, seq[1]), 'Ydef');
      expect(_breakOf(d, seq[0]),
          const BreakSuggestion(insertionId: SuggestionId('s1')));
      expect(seq[1], 'p');
      expect(_breakOf(d, 'p'), isNull);
      expect(_kinds(d), ['insertion']);
    });

    test(
        'ACCEPT-all keeps the two-line split for real (2 blocks, no tag, no suggestions)',
        () {
      final r = insertFragmentAsSuggestion(_oneBlock(), _pos('p', 3),
          _lines(['X', 'Y']), _input('s1'), createTestAllocator());
      final accepted = acceptAll(r.result.document).document;
      final seq = _blockSeq(accepted);
      expect([for (final b in seq) _blockText(accepted, b)], ['abcX', 'Ydef']);
      expect([for (final b in seq) _breakOf(accepted, b)], [null, null]);
      expect(getSuggestions(accepted), isEmpty);
    });

    test(
        'REJECT-all removes the whole fragment (1 block, original text restored)',
        () {
      final r = insertFragmentAsSuggestion(_oneBlock(), _pos('p', 3),
          _lines(['X', 'Y']), _input('s1'), createTestAllocator());
      final rejected = rejectAll(r.result.document).document;
      final seq = _blockSeq(rejected);
      expect(seq.length, 1);
      expect(_blockText(rejected, seq[0]), 'abcdef');
      expect(getSuggestions(rejected), isEmpty);
    });

    test(
        "three-line fragment: each inserted ¶ (the two new heads') gets the insertion key; accept keeps 3, reject re-merges",
        () {
      ReplaceFragmentResult mk() => insertFragmentAsSuggestion(
          _oneBlock(),
          _pos('p', 3),
          _lines(['X', 'Y', 'Z']),
          _input('s1'),
          createTestAllocator());
      final r = mk();
      final d = r.result.document;
      final seq = _blockSeq(d);
      expect(seq.length, 3);
      expect([for (final b in seq) _blockText(d, b)], ['abcX', 'Y', 'Zdef']);
      expect([
        for (final b in seq) _breakOf(d, b)
      ], [
        const BreakSuggestion(insertionId: SuggestionId('s1')),
        const BreakSuggestion(insertionId: SuggestionId('s1')),
        null,
      ]);
      expect(_kinds(d), ['insertion']);
      final accepted = acceptAll(mk().result.document).document;
      expect([for (final b in _blockSeq(accepted)) _blockText(accepted, b)],
          ['abcX', 'Y', 'Zdef']);
      expect(getSuggestions(accepted), isEmpty);
      final rejected = rejectAll(mk().result.document).document;
      final rseq = _blockSeq(rejected);
      expect(rseq.length, 1);
      expect(_blockText(rejected, rseq[0]), 'abcdef');
      expect(getSuggestions(rejected), isEmpty);
    });

    test(
        'body-context (footnote) collapsed fragment resolves tree-correctly (MT round-trip)',
        () {
      final r = insertFragmentAsSuggestion(_fnDoc(), _pos('fnp', 4),
          _lines(['P', 'Q']), _input('s1'), createTestAllocator());
      expect(_kinds(r.result.document), ['insertion']);
      final accepted = acceptAll(r.result.document).document;
      final seq = childIds(accepted, 'fn');
      expect(seq.length, 2);
      expect(_blockText(accepted, seq[0]), 'bodyP');
      expect(_blockText(accepted, seq[1]), 'Q');
      expect(getSuggestions(accepted), isEmpty);
    });

    test(
        'body-context reject restores the footnote body to ONE block (MT round-trip, reject side)',
        () {
      final r = insertFragmentAsSuggestion(_fnDoc(), _pos('fnp', 4),
          _lines(['P', 'Q']), _input('s1'), createTestAllocator());
      final rejected = rejectAll(r.result.document).document;
      expect(childIds(rejected, 'fn'), ['fnp']);
      expect(_blockText(rejected, 'fnp'), 'body');
      expect(getSuggestions(rejected), isEmpty);
    });
  });

  group('replaceWithSuggestedFragment — strike + fragment (PF-2)', () {
    test(
        'empty fragment over a single-block selection ≡ markDeletion (no new blocks)',
        () {
      final r = replaceWithSuggestedFragment(
          _oneBlock(),
          spanOf('p', 1, 'p', 4),
          const [],
          _repl('d', 'i'),
          createTestAllocator());
      final d = r.result.document;
      expect(_blockText(d, 'p'), 'abcdef');
      expect(_kinds(d), ['deletion']);
      expect(_blockSeq(d).length, 1);
      expect(_blockText(acceptAll(d).document, 'p'), 'aef');
    });

    test(
        'single-block text fragment is byte-identical to replaceWithSuggestion',
        () {
      final span = spanOf('p', 1, 'p', 4);
      final viaFragment = replaceWithSuggestedFragment(_oneBlock(), span,
          _lines(['XY']), _repl('d', 'i'), createTestAllocator());
      final viaShipped = replaceWithSuggestion(
          _oneBlock(), span, 'XY', const {}, _repl('d', 'i'));
      expect([
        for (final i in itemsOf(viaFragment.result.document, 'p')!) itemShape(i)
      ], [
        for (final i in itemsOf(viaShipped.document, 'p')!) itemShape(i)
      ]);
    });

    test(
        'CROSS-block selection + 1-line fragment: strikes both blocks + a join tag; accept merges to one flow; reject restores',
        () {
      ReplaceFragmentResult mk() => replaceWithSuggestedFragment(
          _twoBlocks('abcdef', 'ghijkl'),
          spanOf('p1', 2, 'p2', 4),
          _lines(['XYZ']),
          _repl('d', 'i'),
          createTestAllocator());
      final r = mk();
      final d = r.result.document;
      expect(_breakOf(d, 'p1')?.deletionId, const SuggestionId('d'));
      expect(_breakOf(d, 'p2'), isNull);
      expect(_blockSeq(d).length, 2);
      expect(_kinds(d)..sort(), ['deletion', 'insertion']);
      final accepted = acceptAll(mk().result.document).document;
      expect([for (final b in _blockSeq(accepted)) _blockText(accepted, b)],
          ['abXYZkl']);
      expect(getSuggestions(accepted), isEmpty);
      final rejected = rejectAll(mk().result.document).document;
      expect([for (final b in _blockSeq(rejected)) _blockText(rejected, b)],
          ['abcdef', 'ghijkl']);
      expect(getSuggestions(rejected), isEmpty);
    });

    test(
        'CROSS-block selection + 2-line fragment: accept yields ab+line0 | line1+kl across the merged flow; reject restores',
        () {
      ReplaceFragmentResult mk() => replaceWithSuggestedFragment(
          _twoBlocks('abcdef', 'ghijkl'),
          spanOf('p1', 2, 'p2', 4),
          _lines(['X', 'Y']),
          _repl('d', 'i'),
          createTestAllocator());
      final accepted = acceptAll(mk().result.document).document;
      expect([for (final b in _blockSeq(accepted)) _blockText(accepted, b)],
          ['abX', 'Ykl']);
      expect(getSuggestions(accepted), isEmpty);
      final rejected = rejectAll(mk().result.document).document;
      expect([for (final b in _blockSeq(rejected)) _blockText(rejected, b)],
          ['abcdef', 'ghijkl']);
      expect(getSuggestions(rejected), isEmpty);
    });
  });
}
