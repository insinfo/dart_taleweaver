/// Declarative [Edit] result applied to an [Editor] in place.
///
/// Port of `editor/edit.ts`.
library;

import '../cursor/selection.dart';
import '../state/attrs.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/state.dart';
import 'document_change.dart';
import 'editor.dart';
import 'foreign_change.dart';
import 'proposals.dart';

const Object _unset = Object();

/// The view hints a selection carries, set exactly as given: an absent
/// [caretPageHint] / [caretAffinity] / [anchorAffinity] clears it; an absent
/// [targetX] leaves it unchanged.
class SelectionView {
  final int? caretPageHint;
  final CaretAffinity? caretAffinity;
  final CaretAffinity? anchorAffinity;
  final Object? _targetX;

  const SelectionView({
    this.caretPageHint,
    this.caretAffinity,
    this.anchorAffinity,
    Object? targetX = _unset,
  }) : _targetX = targetX;

  bool get hasTargetX => !identical(_targetX, _unset);
  double? get targetX =>
      identical(_targetX, _unset) ? null : _targetX as double?;
}

/// What an action did, for the reducer to apply via [applyEdit].
class Edit {
  /// The document change: one or more [OperationResult] steps in order.
  final List<OperationResult>? change;

  /// The explicit selection after the action, if any.
  final Selection? selection;

  /// When `true`, rebases the prior selection through [change] instead of using
  /// [selection].
  final bool rebaseSelection;

  /// The view hints to set with the selection.
  final SelectionView? view;

  /// New pending typing attrs (a format command at a collapsed caret).
  final ReadonlyAttrs? storedAttrs;

  /// When `false`, the change is not an undo step of this editor; history
  /// follows it via [History.advanceDocument] instead of committing.
  final bool undoable;

  /// A proposal's verdict (`Editor.lastProposal`).
  final ProposalOutcome? proposal;

  /// A new container width (`SetContainerWidthAction`).
  final double? containerWidth;

  const Edit({
    this.change,
    this.selection,
    this.rebaseSelection = false,
    this.view,
    this.storedAttrs,
    this.undoable = true,
    this.proposal,
    this.containerWidth,
  });
}

/// Apply [edit] to [editor] in place: record the change (`lastDirtyIds` /
/// `lastChange`), commit it as one undo entry — or advance history past it
/// when `!edit.undoable` — then set the selection, view hints, and other fields.
void applyEdit(Editor editor, Edit? edit) {
  if (edit == null) return;
  final steps = edit.change ?? const <OperationResult>[];
  final fields = editor.internalFields;
  final before = editor.snapshot();
  var document = editor.document;
  var lastChange = editor.lastChange;
  Set<BlockId>? dirtyIds;
  for (final step in steps) {
    if (identical(step.document, document)) continue;
    lastChange = recordChange(lastChange, document, step.dirtyIds);
    dirtyIds = dirtyIds == null
        ? Set<BlockId>.of(step.dirtyIds)
        : {...dirtyIds, ...step.dirtyIds};
    document = step.document;
  }
  if (dirtyIds != null) {
    fields.document = document;
    fields.lastDirtyIds = dirtyIds;
    fields.lastChange = lastChange;
  }
  final selection = edit.rebaseSelection
      ? rebaseSelection(before, editor)
      : (edit.selection ?? before.selection);
  if (dirtyIds != null) {
    if (!edit.undoable) {
      editor.history.advanceDocument(document);
    } else {
      editor.history.commit(selectionAfter: selection);
    }
  }
  fields.selection = selection;
  final view = edit.view;
  if (view != null) {
    fields.caretPageHint = view.caretPageHint;
    fields.caretAffinity = view.caretAffinity;
    fields.anchorAffinity = view.anchorAffinity;
    if (view.hasTargetX) fields.targetX = view.targetX;
  }
  if (edit.storedAttrs != null) fields.storedAttrs = edit.storedAttrs;
  if (edit.proposal != null) fields.lastProposal = edit.proposal;
  if (edit.containerWidth != null) fields.containerWidth = edit.containerWidth!;
}
