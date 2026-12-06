// Parity port of `packages/core/src/render/render-suggestion-visuals.test.ts`.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/resolve.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/styles/author_color.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/style.dart';

import 'support/document_builders.dart';
import 'support/render_cascade_helpers.dart';

final _reg = createDefaultComponentRegistry();
final _attrReg = createDefaultAttrRegistry();
const _author = 'alice';

RenderNode _root(State d, [SuggestionView v = SuggestionView.suggesting]) =>
    renderState(d, _reg, attrs: _attrReg, suggestionView: v).root;

TextBox? _maybeTextBox(RenderNode root, String t) {
  TextBox? found;
  void walk(RenderNode n) {
    if (found != null) return;
    if (n is TextBox) {
      if (n.text == t) found = n;
      return;
    }
    for (final c in (n as ElementBox).children) {
      walk(c);
    }
  }

  walk(root);
  return found;
}

TextBox _textBoxWith(RenderNode root, String t) =>
    _maybeTextBox(root, t) ?? (throw StateError('no TextBox "$t"'));

List<String> _allTexts(RenderNode root) {
  final out = <String>[];
  void walk(RenderNode n) {
    if (n is TextBox) {
      out.add(n.text);
      return;
    }
    for (final c in (n as ElementBox).children) {
      walk(c);
    }
  }

  walk(root);
  return out;
}

ElementBox? _blockBox(RenderNode root, String id) {
  ElementBox? found;
  void walk(RenderNode n) {
    if (found != null || n is! ElementBox) return;
    if (n.key == id) {
      found = n;
      return;
    }
    for (final c in n.children) {
      walk(c);
    }
  }

  walk(root);
  return found;
}

SuggestionRecord _rec(String id, String kind,
        {String author = _author,
        int createdAt = 0,
        Map<String, dynamic>? proposedAttrs}) =>
    SuggestionRecord(
        id: SuggestionId(id),
        kind: kind,
        author: author,
        createdAt: createdAt,
        proposedAttrs: proposedAttrs);

State _withRecords(State d, List<SuggestionRecord> records) {
  for (final r in records) {
    d = applyOperation(d, (doc) => writeSuggestionRecordInTx(doc, r)).state;
  }
  return d;
}

State _buildDoc(List<InlineItem> items, List<SuggestionRecord> records) =>
    _withRecords(
        buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
          buildBlock(
              id: 'p',
              type: 'paragraph',
              parentId: 'doc',
              inlineContent: inlineContent(items)),
        ]),
        records);

String _fk(String id) => formattingSuggestionKey(SuggestionId(id));

SuggestionMintInput _mint(String id) =>
    SuggestionMintInput(id: SuggestionId(id), author: _author, createdAt: 0);

/// doc > p("abc") split (suggested) at 2 → head "n-0" ("ab", keyed ¶) | p.
(State, String) _buildSplitDoc(String id) {
  final r = splitWithSuggestion(
      _buildDoc([text('abc')], []),
      createPosition(const BlockId('p'), 2),
      createTestAllocator('n'),
      _mint(id));
  return (r.state, 'n-0');
}

State _buildJoinDoc(String id) {
  final base = buildDocument(rootId: 'doc', blocks: [
    buildBlock(
        id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
    buildBlock(
        id: 'p1',
        type: 'paragraph',
        parentId: 'doc',
        nextSiblingId: 'p2',
        inlineContent: inlineContent([text('ab')])),
    buildBlock(
        id: 'p2',
        type: 'paragraph',
        parentId: 'doc',
        prevSiblingId: 'p1',
        inlineContent: inlineContent([text('c')])),
  ]);
  return markParagraphMarkDeletion(base, const BlockId('p1'), _mint(id)).state;
}

State _twoSections() => buildFlowDoc([
      const Sec('s1', [P('a', 'A')]),
      const Sec('s2', [P('b', 'B')]),
    ]);

State _tagInsertion(State d, String blockId, String id) =>
    applyOperation(d, (doc) {
      doc.setBlockMap(blockId, {...doc.blocks[blockId]!, insertionTagKey: id});
    }).state;

void _expectMark(ElementBox? box, String kind, String author, String id) {
  final m = box?.metadata?.endMark;
  expect(m, isNotNull);
  expect(m!.kind, kind);
  expect(m.color, authorColorOf(author));
  expect(m.suggestionIds, [id]);
}

void main() {
  group('expandInlineItems — suggestion visuals (slice 5a)', () {
    test('insertion run gets author color + underline', () {
      final d = _buildDoc([
        text('inserted', {insertionSuggestionAttr: 'ins'})
      ], [
        _rec('ins', 'insertion')
      ]);
      final box = _textBoxWith(_root(d), 'inserted');
      expect(box.style.underline, isTrue);
      expect(box.style.color, authorColorOf(_author));
      expect(box.style.lineThrough, isNull);
    });

    test('deletion run gets author color + lineThrough (still laid out)', () {
      final d = _buildDoc([
        text('deleted', {deletionSuggestionAttr: 'del'})
      ], [
        _rec('del', 'deletion')
      ]);
      final box = _textBoxWith(_root(d), 'deleted');
      expect(box.style.lineThrough, isTrue);
      expect(box.style.color, authorColorOf(_author));
      expect(box.style.underline, isNull);
    });

    test(
        'formatting run composites proposedAttrs + author-color underline '
        'indicator, live attrs unchanged', () {
      final d = _buildDoc([
        text('formatted', {'italic': true, _fk('fmt'): true})
      ], [
        _rec('fmt', 'formatting', proposedAttrs: {'bold': true})
      ]);
      final box = _textBoxWith(_root(d), 'formatted');
      expect(box.style.fontWeight, FontWeight.bold);
      expect(box.style.fontStyle, FontStyle.italic);
      expect(box.style.underline, isTrue);
      expect(box.style.color, authorColorOf(_author));
    });

    test(
        'stacked formatting suggestions composite in (createdAt, id) order; '
        'the newest author tints; a proposed removal previews; a record-less '
        'tag is ignored', () {
      final d = _buildDoc([
        text('stacked', {
          'italic': true,
          _fk('fB'): true,
          _fk('fA'): true,
          _fk('fGone'): true,
        })
      ], [
        _rec('fA', 'formatting',
            createdAt: 1, proposedAttrs: {'bold': true, 'fontSize': 20}),
        _rec('fB', 'formatting',
            author: 'bob',
            createdAt: 2,
            proposedAttrs: {'fontSize': 30, 'italic': null}),
      ]);
      final box = _textBoxWith(_root(d), 'stacked');
      expect(box.style.fontWeight, FontWeight.bold);
      expect(box.style.fontSize, const Length.px(30));
      expect(box.style.fontStyle, isNull);
      expect(box.style.color, authorColorOf('bob'));
      expect(box.style.underline, isTrue);
      final fin = _textBoxWith(_root(d, SuggestionView.finalView), 'stacked');
      expect([fin.style.fontWeight, fin.style.fontSize, fin.style.underline],
          [FontWeight.bold, const Length.px(30), null]);
      final orig =
          _textBoxWith(_root(d, SuggestionView.originalView), 'stacked');
      expect([orig.style.fontWeight, orig.style.fontStyle],
          [null, FontStyle.italic]);
    });

    test(
        'a visible embed tagged by a formatting suggestion gets the same '
        'composite + indicator; its final view equals accepting it', () {
      State build() => _buildDoc([
            text('x'),
            embed('tab', {}, {_fk('fEmb'): true}),
            text('y'),
          ], [
            _rec('fEmb', 'formatting',
                author: 'bob', createdAt: 1, proposedAttrs: {'bold': true})
          ]);
      Style tabStyle(RenderNode root) {
        ElementBox? found;
        void walk(RenderNode n) {
          if (found != null || n is! ElementBox) return;
          if (n.metadata?.embedType == 'tab') {
            found = n;
          } else {
            for (final c in n.children) {
              walk(c);
            }
          }
        }

        walk(root);
        return found!.style;
      }

      final s = tabStyle(_root(build()));
      expect([s.fontWeight, s.underline, s.color],
          [FontWeight.bold, true, authorColorOf('bob')]);
      final fin = tabStyle(_root(build(), SuggestionView.finalView));
      final accepted = tabStyle(
          _root(acceptSuggestion(build(), const SuggestionId('fEmb')).state));
      expect(styleMap(fin), styleMap(accepted));
      expect(fin.fontWeight, FontWeight.bold);
    });

    test(
        'nested insertion+deletion run gets author color + underline + '
        'lineThrough', () {
      final d = _buildDoc([
        text('nested',
            {insertionSuggestionAttr: 'ins', deletionSuggestionAttr: 'del'})
      ], [
        _rec('ins', 'insertion'),
        _rec('del', 'deletion'),
      ]);
      final box = _textBoxWith(_root(d), 'nested');
      expect(box.style.underline, isTrue);
      expect(box.style.lineThrough, isTrue);
      expect(box.style.color, authorColorOf(_author));
    });

    test(
        'plain run (no suggestion ids) is byte-identical to a no-suggestion '
        'baseline', () {
      final d = _buildDoc([
        text('plain', {'bold': true})
      ], []);
      final box = _textBoxWith(_root(d), 'plain');
      expect(box.style.underline, isNull);
      expect(box.style.lineThrough, isNull);
      expect(box.style.color, isNull);
      expect(box.style.fontWeight, FontWeight.bold);
    });
  });

  group('expandInlineItems — link passthrough (#521)', () {
    test('carries item.attrs.link onto the render TextBox', () {
      final d = _buildDoc([
        text('click', {'link': 'https://x.com'})
      ], []);
      expect(_textBoxWith(_root(d), 'click').link, 'https://x.com');
    });

    test('leaves link undefined on a TextBox built from an unlinked item', () {
      final d = _buildDoc([text('plain')], []);
      expect(_textBoxWith(_root(d), 'plain').link, isNull);
    });
  });

  group('authorColorOf', () {
    test('is deterministic per author', () {
      expect(authorColorOf('alice'), authorColorOf('alice'));
      expect(authorColorOf('bob'), authorColorOf('bob'));
    });

    test('maps two distinct example authors to distinct colors', () {
      expect(authorColorOf('alice'), isNot(authorColorOf('carol')));
    });
  });

  group('render — tracked ¶ metadata (endMark self-derived)', () {
    test(
        'a split draws an author-colored `split` endMark on the block whose '
        'OWN ¶ is inserted (the new head); no inline child, no ¶ text', () {
      final (d, head) = _buildSplitDoc('split');
      final root = _root(d);
      _expectMark(_blockBox(root, head), 'split', _author, 'split');
      expect(_blockBox(root, 'p')?.metadata?.endMark, isNull);
      expect(_allTexts(root).join(), 'abc');
    });

    test(
        'a join draws an author-colored `join` endMark on the block whose ¶ '
        'is suggested for deletion', () {
      final root = _root(_buildJoinDoc('join'));
      _expectMark(_blockBox(root, 'p1'), 'join', _author, 'join');
      expect(_blockBox(root, 'p2')?.metadata?.endMark, isNull);
      expect(_allTexts(root), isNot(contains('¶')));
    });

    test("a key on the first block's own ¶ is drawn on that block", () {
      final base = _buildDoc([text('abc')], [_rec('s', 'insertion')]);
      final tagged = _tagInsertion(base, 'p', 's');
      _expectMark(_blockBox(_root(tagged), 'p'), 'split', _author, 's');
    });

    test('a tag whose record is gone draws no mark', () {
      final (d, head) = _buildSplitDoc('orphan');
      final orphaned = applyOperation(d, (doc) {
        doc.suggestions.remove('orphan');
        doc.markDirty(d.rootId.value);
      }).state;
      expect(_blockBox(_root(orphaned), head)?.metadata?.endMark, isNull);
    });

    test(
        'a section-end ¶ draws a `section-*` endMark on its own paragraph, '
        'only in the suggesting view', () {
      final keyed = markParagraphMarkDeletion(
              _twoSections(), const BlockId('a'), _mint('sb'))
          .state;
      final root = _root(keyed);
      _expectMark(_blockBox(root, 'a'), 'section-join', _author, 'sb');
      expect(_blockBox(root, 'b')?.metadata?.endMark, isNull);
      expect(
          _blockBox(_root(keyed, SuggestionView.finalView), 'a')
              ?.metadata
              ?.endMark,
          isNull);

      final inserted = _tagInsertion(
          _withRecords(_twoSections(), [_rec('si', 'insertion')]), 'a', 'si');
      _expectMark(
          _blockBox(_root(inserted), 'a'), 'section-insert', _author, 'si');
    });
  });

  group('render — SuggestionView preview projection (slice 5c-iii)', () {
    State insDel() => _buildDoc([
          text('keep'),
          text('INS', {insertionSuggestionAttr: 'ins'}),
          text('DEL', {deletionSuggestionAttr: 'del'}),
        ], [
          _rec('ins', 'insertion'),
          _rec('del', 'deletion'),
        ]);

    test('"final" drops deletion text, renders insertion as plain', () {
      final root = _root(insDel(), SuggestionView.finalView);
      expect(_maybeTextBox(root, 'DEL'), isNull);
      final ins = _maybeTextBox(root, 'INS');
      expect(ins, isNotNull);
      expect(ins!.style.underline, isNull);
      expect(ins.style.color, isNull);
    });

    test('"original" drops insertion text, renders deletion as plain', () {
      final root = _root(insDel(), SuggestionView.originalView);
      expect(_maybeTextBox(root, 'INS'), isNull);
      final del = _maybeTextBox(root, 'DEL');
      expect(del, isNotNull);
      expect(del!.style.lineThrough, isNull);
      expect(del.style.color, isNull);
    });

    State fmt() => _buildDoc([
          text('formatted', {'italic': true, _fk('fmt'): true})
        ], [
          _rec('fmt', 'formatting', proposedAttrs: {'bold': true})
        ]);

    test(
        '"final" applies a formatting proposal FOR REAL (bold), no underline '
        'indicator', () {
      final box =
          _textBoxWith(_root(fmt(), SuggestionView.finalView), 'formatted');
      expect(box.style.fontWeight, FontWeight.bold);
      expect(box.style.fontStyle, FontStyle.italic);
      expect(box.style.underline, isNull);
      expect(box.style.color, isNull);
    });

    test('"original" drops a formatting proposal (live attrs only)', () {
      final box =
          _textBoxWith(_root(fmt(), SuggestionView.originalView), 'formatted');
      expect(box.style.fontWeight, isNull);
      expect(box.style.fontStyle, FontStyle.italic);
      expect(box.style.underline, isNull);
    });

    test('break tags: a SURVIVING break draws no ¶ mark in preview views', () {
      final (d, head) = _buildSplitDoc('split');
      final splitRoot = _root(d, SuggestionView.finalView);
      expect(_allTexts(splitRoot).join(), 'abc');
      expect(_blockBox(splitRoot, head)?.metadata?.endMark, isNull);
      final joinRoot =
          _root(_buildJoinDoc('join'), SuggestionView.originalView);
      expect(_blockBox(joinRoot, 'p1')?.metadata?.endMark, isNull);
      expect(_allTexts(joinRoot), isNot(contains('¶')));
    });

    test(
        'default (no option) renders the literal suggesting view with 5a '
        'visuals intact', () {
      final d = _buildDoc([
        text('inserted', {insertionSuggestionAttr: 'ins'})
      ], [
        _rec('ins', 'insertion')
      ]);
      final box = _textBoxWith(_root(d), 'inserted');
      expect(box.style.underline, isTrue);
      expect(box.style.color, authorColorOf(_author));
    });
  });
}
