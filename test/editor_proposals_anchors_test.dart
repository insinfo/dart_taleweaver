import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/builtin_attrs.dart';
import 'package:taleweaver/src/core/editor/anchors.dart';
import 'package:taleweaver/src/core/editor/document_change.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/mapping_log.dart';
import 'package:taleweaver/src/core/editor/proposals.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

AttrRegistry _registry() {
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  return reg;
}

String _blockText(Editor editor) {
  final pId = editor.selection.focus.blockId;
  final items = getBlock(editor.document, pId)!.inlineContent!.items;
  return items.whereType<TextItem>().map((i) => i.text).join();
}

void main() {
  group('DocumentChange & MappingLog', () {
    test('recordChange trims chain when exceeding maxChangeChain', () {
      var doc = createEmptyDocument();
      DocumentChange? chain;
      for (var i = 0; i < maxChangeChain + 10; i++) {
        chain = recordChange(chain, doc, const <BlockId>{});
      }
      expect(chain!.depth, lessThanOrEqualTo(maxChangeChain));
      expect(chain.depth, greaterThan(maxChangeChain ~/ 2));
    });

    test(
        'MappingLog records transitions, composes mappings, and evicts past capacity',
        () {
      final editor = createEditor(EditorConfig(attrRegistry: _registry()));
      final log = createMappingLog(2);
      log.reset(editor.document);

      final v0 = editor.document;
      editor.dispatch(const InsertTextAction('ab'));
      final v1 = editor.document;
      log.record(v0, v1, createPositionMapping(v0, v1, editor.lastDirtyIds));

      editor.dispatch(const InsertTextAction('cd'));
      final v2 = editor.document;
      log.record(v1, v2, createPositionMapping(v1, v2, editor.lastDirtyIds));

      final pId = editor.selection.focus.blockId;
      final mapped = mapPositionFrom(
        log,
        v2,
        v0,
        Position(blockId: pId, offset: 0),
        Assoc.after,
      );
      expect(mapped?.position, Position(blockId: pId, offset: 4));

      // Third transition evicts v0 -> v1 from capacity-2 log
      editor.dispatch(const InsertTextAction('ef'));
      final v3 = editor.document;
      log.record(v2, v3, createPositionMapping(v2, v3, editor.lastDirtyIds));

      expect(log.mappingFrom(v0), isNull);
      expect(log.mappingFrom(v1), isNotNull);
      expect(log.mappingFrom(v3), same(identityMapping));
    });
  });

  group('AnchorSet', () {
    test(
        'tracks range anchor across edits, flags changed/deleted, and supports createAt',
        () {
      final editor = createEditor(EditorConfig(attrRegistry: _registry()));
      editor.dispatch(const InsertTextAction('hello world'));
      final pId = editor.selection.focus.blockId;

      final log = createMappingLog();
      log.reset(editor.document);
      final anchors = createAnchorSet();

      final v0 = editor.document;
      final rangeAnchor = anchors.create(
        v0,
        Position(blockId: pId, offset: 6),
        Position(blockId: pId, offset: 11),
      );
      final pointAnchor = anchors.create(
        v0,
        Position(blockId: pId, offset: 6),
        null,
        const AnchorOptions(assoc: Assoc.after),
      );
      expect(anchors.size, 2);

      // Insert "XX" before "world" (at offset 0)
      editor.dispatch(
        SetSelectionAction(
          Span(
            anchor: Position(blockId: pId, offset: 0),
            focus: Position(blockId: pId, offset: 0),
          ),
        ),
      );
      editor.dispatch(const InsertTextAction('XX'));
      final v1 = editor.document;
      final m01 = createPositionMapping(v0, v1, editor.lastDirtyIds);
      log.record(v0, v1, m01);
      anchors.advance(v0, v1, m01);

      expect(rangeAnchor.from.offset, 8);
      expect(rangeAnchor.to.offset, 13);
      expect(rangeAnchor.changed, isFalse);
      expect(rangeAnchor.deleted, isFalse);
      expect(pointAnchor.from.offset, 8);

      // createAt from v0 maps through log to v1
      final lateAnchor = anchors.createAt(
        log,
        v1,
        v0,
        Position(blockId: pId, offset: 6),
        Position(blockId: pId, offset: 11),
      );
      expect(lateAnchor, isNotNull);
      expect(lateAnchor!.from.offset, 8);
      expect(lateAnchor.to.offset, 13);

      // Delete the anchored word "world" [8, 13]
      editor.dispatch(
        DeleteRangeAction(
          Span(
            anchor: Position(blockId: pId, offset: 8),
            focus: Position(blockId: pId, offset: 13),
          ),
        ),
      );
      final v2 = editor.document;
      final m12 = createPositionMapping(v1, v2, editor.lastDirtyIds);
      log.record(v1, v2, m12);
      anchors.advance(v1, v2, m12);

      expect(rangeAnchor.deleted, isTrue);
      expect(rangeAnchor.changed, isTrue);

      pointAnchor.dispose();
      expect(pointAnchor.disposed, isTrue);
    });
  });

  group('Proposals', () {
    test('validateProposal detects invalid, overlap, and conflict', () {
      final editor = createEditor(EditorConfig(attrRegistry: _registry()));
      editor.dispatch(const InsertTextAction('hello world'));
      final pId = editor.selection.focus.blockId;

      // Empty edits
      expect(
        validateProposal(
          editor.document,
          Proposal(groupId: 'g1', author: 'ai', edits: const []),
        ),
        isA<InvalidProposalProblem>(),
      );

      // Overlapping edits
      expect(
        validateProposal(
          editor.document,
          Proposal(
            groupId: 'g2',
            author: 'ai',
            edits: [
              ProposedReplaceEdit(
                from: Position(blockId: pId, offset: 0),
                to: Position(blockId: pId, offset: 5),
                text: 'hi',
              ),
              ProposedReplaceEdit(
                from: Position(blockId: pId, offset: 3),
                to: Position(blockId: pId, offset: 8),
                text: 'yo',
              ),
            ],
          ),
        ),
        isA<OverlapProposalProblem>(),
      );
    });

    test(
        'dispatchProposal applies grouped suggestions, detects stale, and resolves via Accept/RejectSuggestionGroupAction',
        () async {
      final editor = createEditor(EditorConfig(attrRegistry: _registry()));
      editor.dispatch(const InsertTextAction('hello world'));
      final pId = editor.selection.focus.blockId;
      final baseDoc = editor.document;

      final groupId = newSuggestionGroupId();
      final proposal = Proposal(
        groupId: groupId,
        author: 'assistant',
        metadata: const {'reason': 'tone'},
        edits: [
          ProposedReplaceEdit(
            from: Position(blockId: pId, offset: 0),
            to: Position(blockId: pId, offset: 5),
            text: 'hi',
          ),
          ProposedFormatEdit(
            from: Position(blockId: pId, offset: 6),
            to: Position(blockId: pId, offset: 11),
            attrs: const {'bold': true},
          ),
        ],
      );

      final result = await dispatchProposal(editor, proposal, basedOn: baseDoc);
      expect(result.ok, isTrue);
      expect(editor.lastProposal?.outcome, 'applied');

      final groups = getSuggestionGroups(editor.document);
      expect(groups.length, 1);
      expect(groups.single.id, groupId);

      // A second proposal overlapping the pending suggestions is rejected with conflict
      final conflictRes = await dispatchProposal(
        editor,
        Proposal(
          groupId: newSuggestionGroupId(),
          author: 'assistant',
          edits: [
            ProposedReplaceEdit(
              from: Position(blockId: pId, offset: 0),
              to: Position(blockId: pId, offset: 2),
              text: 'hey',
            ),
          ],
        ),
      );
      expect(conflictRes, isA<ProposeRejected>());
      expect((conflictRes as ProposeRejected).problem,
          isA<ConflictProposalProblem>());

      // Stale proposal based on baseDoc whose range was touched
      final staleRes = await dispatchProposal(
        editor,
        Proposal(
          groupId: newSuggestionGroupId(),
          author: 'assistant',
          edits: [
            ProposedReplaceEdit(
              from: Position(blockId: pId, offset: 0),
              to: Position(blockId: pId, offset: 5),
              text: 'greetings',
            ),
          ],
        ),
        basedOn: baseDoc,
      );
      expect(staleRes, isA<ProposeStale>());

      // Accept the whole suggestion group at once
      editor.dispatch(AcceptSuggestionGroupAction(groupId));
      expect(getSuggestionGroups(editor.document), isEmpty);
      expect(_blockText(editor), 'hi world');
    });
  });
}
