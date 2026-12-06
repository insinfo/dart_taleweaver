/// Host proposals: changes offered as ONE reviewable suggestion group,
/// independent of suggesting mode and of the user's caret.
///
/// Port of `editor/proposals.ts`.
library;

import 'dart:async';

import '../perf/perf_trace.dart';
import '../state/attrs.dart';
import '../state/block_compare.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/inline_content.dart';
import '../state/ops/insert_blocks_after.dart';
import '../state/ops/suggestion_ops/fragment.dart';
import '../state/ops/suggestion_ops/insert.dart';
import '../state/ops/suggestion_ops/mark.dart';
import '../state/ops/suggestion_ops/utils.dart';
import '../state/position_mapping.dart';
import '../state/span_iteration.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import 'document_change.dart';
import 'edit.dart';
import 'editor.dart';
import 'editor_action.dart';
import 'typing_attrs.dart';

/// Host metadata (opaque JSON) carried by a group / suggestion.
typedef SuggestionMetadata = Map<String, dynamic>;

/// One edit of a [Proposal], in positions of the document the proposal is
/// applied to.
sealed class ProposedEdit {
  final Position from;
  final Position to;
  final SuggestionMetadata? metadata;

  const ProposedEdit({
    required this.from,
    required this.to,
    this.metadata,
  });

  ProposedEdit withPositions(Position from, Position to);
}

class ProposedReplaceEdit extends ProposedEdit {
  final String text;

  const ProposedReplaceEdit({
    required super.from,
    required super.to,
    required this.text,
    super.metadata,
  });

  @override
  ProposedReplaceEdit withPositions(Position from, Position to) =>
      ProposedReplaceEdit(from: from, to: to, text: text, metadata: metadata);
}

class ProposedFormatEdit extends ProposedEdit {
  final ReadonlyAttrs attrs;

  const ProposedFormatEdit({
    required super.from,
    required super.to,
    required this.attrs,
    super.metadata,
  });

  @override
  ProposedFormatEdit withPositions(Position from, Position to) =>
      ProposedFormatEdit(from: from, to: to, attrs: attrs, metadata: metadata);
}

/// A batch of proposed edits grouped under one [groupId].
class Proposal {
  final String groupId;
  final String author;
  final SuggestionMetadata? metadata;
  final List<ProposedEdit> edits;

  const Proposal({
    required this.groupId,
    required this.author,
    this.metadata,
    required this.edits,
  });

  Proposal withEdits(List<ProposedEdit> edits) => Proposal(
        groupId: groupId,
        author: author,
        metadata: metadata,
        edits: edits,
      );
}

/// A fresh, unique suggestion-group id.
String newSuggestionGroupId() => newSuggestionId().value;

/// Why a proposal cannot be applied.
sealed class ProposalProblem {
  String get kind;
  const ProposalProblem();
}

class InvalidProposalProblem extends ProposalProblem {
  final String message;
  @override
  String get kind => 'invalid';
  const InvalidProposalProblem(this.message);
}

class OverlapProposalProblem extends ProposalProblem {
  @override
  String get kind => 'overlap';
  const OverlapProposalProblem();
}

class ConflictProposalProblem extends ProposalProblem {
  final List<SuggestionId> suggestionIds;
  @override
  String get kind => 'conflict';
  const ConflictProposalProblem(this.suggestionIds);
}

(Position, Position)? _ordered(Document document, Position from, Position to) {
  final a = selectionContextOf(document, from.blockId);
  if (a == null || a != selectionContextOf(document, to.blockId)) return null;
  return comparePositions(document, from, to) <= 0 ? (from, to) : (to, from);
}

bool _validPosition(Document document, Position p) {
  final content = resolveBlock(document, p.blockId)?.block.inlineContent;
  if (content == null || p.offset < 0) return false;
  return p.offset <= inlineContentLength(content);
}

List<SuggestionId> _suggestionsUnder(
  Document document,
  Position from,
  Position to,
) {
  final out = <SuggestionId>{};
  if (from == to) {
    final content = resolveBlock(document, from.blockId)?.block.inlineContent;
    if (content != null && from.offset > 0) {
      final loc = findItemAtOffset(content, from.offset);
      if (loc.itemIndex < content.items.length && loc.withinItem > 0) {
        final item = content.items[loc.itemIndex];
        out.addAll(suggestionIdsOnItem(item));
      }
    }
    return out.toList();
  }
  for (final seg in iterateSpan(document, Span(anchor: from, focus: to))) {
    final content = seg.block.inlineContent;
    if (content == null) continue;
    var pos = 0;
    for (final item in content.items) {
      final end = pos + (item is TextItem ? item.text.length : 1);
      if (end > seg.rangeStart && pos < seg.rangeEnd) {
        out.addAll(suggestionIdsOnItem(item));
      }
      if (pos >= seg.rangeEnd) break;
      pos = end;
    }
  }
  return out.toList();
}

bool _selfOverlap(Document document, List<(Position, Position)> ranges) {
  int cmp(Position x, Position y) {
    recordSample('proposal.validateCompare', 0);
    return comparePositions(document, x, y);
  }

  final byContext = <BlockId, List<(Position, Position)>>{};
  for (final r in ranges) {
    final ctx = selectionContextOf(document, r.$1.blockId);
    if (ctx == null) continue;
    (byContext[ctx] ??= []).add(r);
  }
  for (final list in byContext.values) {
    list.sort((a, b) {
      final c = cmp(a.$1, b.$1);
      if (c != 0) return c;
      final ap = a.$1 == a.$2;
      final bp = b.$1 == b.$2;
      return ap == bp ? 0 : (ap ? -1 : 1);
    });
    Position? furthest;
    Position? lastPoint;
    for (final (from, to) in list) {
      final point = from == to;
      if (point && lastPoint != null && lastPoint == from) return true;
      if (furthest != null && cmp(from, furthest) < 0) return true;
      lastPoint = point ? from : null;
      if (furthest == null || cmp(to, furthest) > 0) furthest = to;
    }
  }
  return false;
}

/// Check a proposal against [document] before applying it. `null` = OK.
ProposalProblem? validateProposal(Document document, Proposal proposal) {
  if (proposal.edits.isEmpty) {
    return const InvalidProposalProblem('a proposal needs at least one edit');
  }
  final ranges = <(Position, Position)>[];
  for (final edit in proposal.edits) {
    if (!_validPosition(document, edit.from) ||
        !_validPosition(document, edit.to)) {
      return const InvalidProposalProblem(
        'an edit position is outside the document',
      );
    }
    final r = _ordered(document, edit.from, edit.to);
    if (r == null) {
      return const InvalidProposalProblem('an edit spans two editing contexts');
    }
    if (edit is ProposedFormatEdit && r.$1 == r.$2) {
      return const InvalidProposalProblem(
        'a format edit needs a non-empty range',
      );
    }
    if (edit is ProposedReplaceEdit && edit.text.isEmpty && r.$1 == r.$2) {
      return const InvalidProposalProblem('an empty replace changes nothing');
    }
    ranges.add(r);
  }
  if (_selfOverlap(document, ranges)) {
    return const OverlapProposalProblem();
  }
  final ids = <SuggestionId>{};
  for (final (from, to) in ranges) {
    ids.addAll(_suggestionsUnder(document, from, to));
  }
  return ids.isNotEmpty ? ConflictProposalProblem(ids.toList()) : null;
}

/// Map a proposal computed against an older document version through [mapping].
/// Returns `null` when stale (an edit's range was touched or unmappable).
Proposal? mapProposal(Proposal proposal, PositionMapping mapping) {
  final edits = <ProposedEdit>[];
  for (final edit in proposal.edits) {
    if (mapping.touches(edit.from, edit.to)) return null;
    final point = edit.from == edit.to;
    final from = mapping.map(edit.from, Assoc.after).position;
    final to = point ? from : mapping.map(edit.to, Assoc.before).position;
    if (from == null || to == null) return null;
    edits.add(edit.withPositions(from, to));
  }
  return proposal.withEdits(edits);
}

List<SiblingBlockInit> _linesFor(
  Document document,
  Position at,
  String text,
  ReadonlyAttrs attrs,
) {
  final block = resolveBlock(document, at.blockId)?.block;
  final type = block?.type ?? 'paragraph';
  final blockAttrs = block?.attrs ?? const <String, dynamic>{};
  return text
      .split('\n')
      .map(
        (line) => SiblingBlockInit(
          type: type,
          attrs: blockAttrs,
          inlineContent: line.isNotEmpty
              ? InlineContent([TextItem(text: line, attrs: attrs)])
              : InlineContent.empty,
        ),
      )
      .toList();
}

OperationResult _assignSuggestionGroup(
  Document document,
  List<SuggestionId> ids,
  String groupId,
  SuggestionMetadata? groupMeta,
  Map<SuggestionId, SuggestionMetadata> perIdMeta,
) {
  return applyOperation(document, (doc) {
    for (final id in ids) {
      final rec = readSuggestionRecord(doc, id);
      if (rec == null) continue;
      final mergedMeta = <String, dynamic>{
        if (groupMeta != null) ...groupMeta,
        if (rec.metadata != null) ...rec.metadata!,
        if (perIdMeta[id] != null) ...perIdMeta[id]!,
      };
      writeSuggestionRecordInTx(
        doc,
        SuggestionRecord(
          id: rec.id,
          kind: rec.kind,
          author: rec.author,
          createdAt: rec.createdAt,
          order: rec.order,
          proposedAttrs: rec.proposedAttrs,
          groupId: groupId,
          metadata: mergedMeta.isEmpty ? null : mergedMeta,
        ),
      );
    }
    doc.markDirty(document.rootId.value);
  });
}

/// Apply a validated [proposal] to [editor] as a single suggestion group.
Edit applyProposal(
  Editor editor,
  Proposal proposal,
  ProposalOutcome Function({
    required String groupId,
    required String outcome,
    ProposalProblem? problem,
  }) outcomeOf,
) {
  final createdAt =
      (editor.config.now ?? () => DateTime.now().millisecondsSinceEpoch)();
  var document = editor.document;
  final steps = <OperationResult>[];
  final minted = <SuggestionId>[];
  final perId = <SuggestionId, SuggestionMetadata>{};
  var pending = List<ProposedEdit>.of(proposal.edits);

  void step(
    OperationResult result,
    List<SuggestionId> ids,
    SuggestionMetadata? meta,
  ) {
    if (identical(result.document, document)) return;
    final mapping =
        createPositionMapping(document, result.document, result.dirtyIds);
    steps.add(result);
    document = result.document;
    for (final id in ids) {
      minted.add(id);
      if (meta != null) perId[id] = meta;
    }
    pending = [
      for (final e in pending)
        () {
          final point = e.from == e.to;
          final from = mapping.map(e.from, Assoc.after).position ?? e.from;
          final to =
              point ? from : (mapping.map(e.to, Assoc.before).position ?? e.to);
          return e.withPositions(from, to);
        }(),
    ];
  }

  while (pending.isNotEmpty) {
    final edit = pending.removeAt(0);
    final range = _ordered(document, edit.from, edit.to);
    if (range == null) continue;
    final (from, to) = range;
    final span = Span(anchor: from, focus: to);
    if (edit is ProposedFormatEdit) {
      final id = newSuggestionId();
      step(
        markFormatting(
          document,
          span,
          edit.attrs,
          SuggestionMintInput(
            id: id,
            author: proposal.author,
            createdAt: createdAt,
            order: nextSuggestionOrder(),
            noCoalesce: true,
          ),
        ),
        [id],
        edit.metadata,
      );
      continue;
    }
    final replaceEdit = edit as ProposedReplaceEdit;
    final attrs = replacementAttrs(document, from, to);
    final point = from == to;
    if (replaceEdit.text.isEmpty) {
      final id = newSuggestionId();
      step(
        markDeletion(
          document,
          span,
          SuggestionMintInput(
            id: id,
            author: proposal.author,
            createdAt: createdAt,
            order: nextSuggestionOrder(),
            noCoalesce: true,
          ),
        ),
        [id],
        replaceEdit.metadata,
      );
    } else if (replaceEdit.text.contains('\n')) {
      final delId = newSuggestionId();
      final insId = newSuggestionId();
      final input = ReplaceSuggestionInput(
        deletionId: delId,
        insertionId: insId,
        author: proposal.author,
        createdAt: createdAt,
        order: nextSuggestionOrder(),
        noCoalesce: true,
      );
      final res = replaceWithSuggestedFragment(
        document,
        span,
        _linesFor(document, from, replaceEdit.text, attrs),
        input,
        productionAllocator,
      );
      step(res.result, [delId, insId], replaceEdit.metadata);
    } else if (point) {
      final id = newSuggestionId();
      step(
        mintInsertion(
          document,
          from,
          replaceEdit.text,
          attrs,
          SuggestionMintInput(
            id: id,
            author: proposal.author,
            createdAt: createdAt,
            order: nextSuggestionOrder(),
            noCoalesce: true,
          ),
        ),
        [id],
        replaceEdit.metadata,
      );
    } else {
      final delId = newSuggestionId();
      final insId = newSuggestionId();
      final input = ReplaceSuggestionInput(
        deletionId: delId,
        insertionId: insId,
        author: proposal.author,
        createdAt: createdAt,
        order: nextSuggestionOrder(),
        noCoalesce: true,
      );
      step(
        replaceWithSuggestion(document, span, replaceEdit.text, attrs, input),
        [delId, insId],
        replaceEdit.metadata,
      );
    }
  }

  if (minted.isEmpty) {
    return Edit(
      proposal: outcomeOf(
        groupId: proposal.groupId,
        outcome: 'rejected',
        problem: const InvalidProposalProblem('nothing to propose'),
      ),
    );
  }

  final grouped = _assignSuggestionGroup(
    document,
    minted,
    proposal.groupId,
    proposal.metadata,
    perId,
  );
  steps.add(grouped);

  return Edit(
    change: steps,
    rebaseSelection: true,
    undoable: false,
    proposal: outcomeOf(groupId: proposal.groupId, outcome: 'applied'),
  );
}

/// Result of dispatching a proposal.
sealed class ProposeResult {
  bool get ok;
  String? get reason;
  const ProposeResult();
}

class ProposeOk extends ProposeResult {
  @override
  bool get ok => true;
  @override
  String? get reason => null;
  const ProposeOk();
}

class ProposeStale extends ProposeResult {
  @override
  bool get ok => false;
  @override
  String get reason => 'stale';
  const ProposeStale();
}

class ProposeRejected extends ProposeResult {
  final ProposalProblem problem;
  @override
  bool get ok => false;
  @override
  String get reason => 'rejected';
  const ProposeRejected(this.problem);
}

class ProposeHalted extends ProposeResult {
  @override
  bool get ok => false;
  @override
  String get reason => 'halted';
  const ProposeHalted();
}

/// The reducer's verdict on the last [ProposeAction].
class ProposalOutcome {
  final String groupId;
  final String outcome; // 'applied' | 'stale' | 'rejected'
  final ProposalProblem? problem;
  final Proposal proposal;

  const ProposalOutcome({
    required this.groupId,
    required this.outcome,
    this.problem,
    required this.proposal,
  });
}

/// Convert a recorded [ProposalOutcome] to a [ProposeResult].
ProposeResult proposeResultOf(ProposalOutcome? outcome) {
  if (outcome == null) {
    return const ProposeRejected(InvalidProposalProblem('not applied'));
  }
  if (outcome.outcome == 'applied') return const ProposeOk();
  if (outcome.outcome == 'stale') return const ProposeStale();
  return ProposeRejected(
    outcome.problem ?? const InvalidProposalProblem('rejected'),
  );
}

/// Walk the editor's [DocumentChange] chain from [basedOn] to `editor.document`.
/// Returns `null` when [basedOn] is not on the chain.
PositionMapping? mappingSince(Editor editor, Document basedOn) {
  if (identical(basedOn, editor.document)) return identityMapping;
  final links = <DocumentChange>[];
  for (var c = editor.lastChange; c != null; c = c.prior) {
    links.add(c);
    if (identical(c.from, basedOn)) {
      final forward = links.reversed.toList();
      final mappings = <PositionMapping>[];
      for (var i = 0; i < forward.length; i++) {
        final from = forward[i].from;
        final to =
            i + 1 < forward.length ? forward[i + 1].from : editor.document;
        mappings.add(createPositionMapping(from, to, forward[i].dirtyIds));
      }
      return composeMappings(mappings);
    }
  }
  return null;
}

/// Dispatch [proposal] to [editor] and resolve with the reducer's verdict once
/// it has run.
Future<ProposeResult> dispatchProposal(
  Editor editor,
  Proposal proposal, {
  Document? basedOn,
}) {
  final action = ProposeAction(proposal, basedOn: basedOn ?? editor.document);
  final completer = Completer<ProposeResult>();
  late final void Function() off;
  void settle(ProposalOutcome? ours) {
    off();
    editor.clearActionFailure(action);
    if (!completer.isCompleted) {
      completer.complete(
        proposeResultOf(
          ours != null && identical(ours.proposal, proposal) ? ours : null,
        ),
      );
    }
  }

  off = editor.subscribe((change) {
    if (identical(change.action, action)) {
      settle(editor.lastProposal);
    }
  });
  editor.registerActionFailure(action, () => settle(null));
  try {
    editor.dispatch(action);
  } catch (error) {
    settle(null);
    rethrow;
  }
  return completer.future;
}
