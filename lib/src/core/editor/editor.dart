/// Mutable [Editor] shell with queued re-entrant dispatch, subscriptions,
/// rollback on throw, and [EditorState] interoperability.
///
/// Port of `editor/editor.ts`.
library;

import 'dart:async';

import '../cascade/attr_registry.dart';
import '../cascade/builtin_attrs.dart';
import '../cursor/selection.dart';
import '../state/attrs.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/history.dart';
import '../state/mark_attrs.dart';
import '../state/state.dart';
import 'document_change.dart';
import 'editor_action.dart';
import 'editor_state.dart';
import 'extensions.dart';
import 'foreign_change.dart';
import 'proposals.dart';

void _reportError(Object error, StackTrace stackTrace) {
  scheduleMicrotask(() {
    Error.throwWithStackTrace(error, stackTrace);
  });
}

AttrRegistry _defaultAttrRegistry() {
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  return reg;
}

/// Mutable backing fields of [Editor] (internal to the editor layer).
class EditorFields {
  EditorConfig config;
  Document document;
  Selection selection;
  final History history;
  Set<BlockId>? lastDirtyIds;
  DocumentChange? lastChange;
  double containerWidth;
  double? targetX;
  int? caretPageHint;
  CaretAffinity? caretAffinity;
  CaretAffinity? anchorAffinity;
  Position? anchorBeforeLift;
  ReadonlyAttrs? storedAttrs;
  ActiveTrigger? activeTrigger;
  ProposalOutcome? lastProposal;

  EditorFields({
    required this.config,
    required this.document,
    required this.selection,
    required this.history,
    required this.containerWidth,
    this.lastDirtyIds,
    this.lastChange,
    this.targetX,
    this.caretPageHint,
    this.caretAffinity,
    this.anchorAffinity,
    this.anchorBeforeLift,
    this.storedAttrs,
    this.activeTrigger,
    this.lastProposal,
  });

  EditorFields copy() => EditorFields(
        config: config,
        document: document,
        selection: selection,
        history: history,
        containerWidth: containerWidth,
        lastDirtyIds: lastDirtyIds,
        lastChange: lastChange,
        targetX: targetX,
        caretPageHint: caretPageHint,
        caretAffinity: caretAffinity,
        anchorAffinity: anchorAffinity,
        anchorBeforeLift: anchorBeforeLift,
        storedAttrs: storedAttrs,
        activeTrigger: activeTrigger,
        lastProposal: lastProposal,
      );

  void restoreFrom(EditorFields saved) {
    config = saved.config;
    document = saved.document;
    selection = saved.selection;
    lastDirtyIds = saved.lastDirtyIds;
    lastChange = saved.lastChange;
    containerWidth = saved.containerWidth;
    targetX = saved.targetX;
    caretPageHint = saved.caretPageHint;
    caretAffinity = saved.caretAffinity;
    anchorAffinity = saved.anchorAffinity;
    anchorBeforeLift = saved.anchorBeforeLift;
    storedAttrs = saved.storedAttrs;
    activeTrigger = saved.activeTrigger;
    lastProposal = saved.lastProposal;
  }
}

/// The part of the editor a change is measured against: the document version
/// and the selection before it.
class EditorSnapshot {
  final Document document;
  final Selection selection;

  const EditorSnapshot({required this.document, required this.selection});
}

/// One dispatch, as a listener sees it: the action and the editor before it.
class EditorChange {
  final EditorAction action;
  final EditorSnapshot before;

  const EditorChange({required this.action, required this.before});
}

typedef EditorListener = void Function(EditorChange change);

/// One long-lived, mutable editor object per editing session.
class Editor {
  final EditorFields internalFields;
  final Set<EditorListener> _listeners = {};
  final List<EditorAction> _queue = [];
  final Map<EditorAction, void Function()> _actionFailures =
      Map<EditorAction, void Function()>.identity();

  Editor._(this.internalFields);

  factory Editor(
    EditorConfig config,
    Document document,
    Selection selection, {
    String? historyOrigin,
  }) {
    final registry = config.attrRegistry ?? _defaultAttrRegistry();
    bindAttrRegistry(document.doc, registry);
    final keymap = config.extensions?.keymap;
    if (keymap != null) compileKeymap(keymap);
    final effectiveConfig = config.attrRegistry != null
        ? config
        : EditorConfig(
            containerWidth: config.containerWidth,
            now: config.now,
            suggestingAuthor: config.suggestingAuthor,
            componentRegistry: config.componentRegistry,
            pageConfig: config.pageConfig,
            attrRegistry: registry,
            htmlParser: config.htmlParser,
            extensions: config.extensions,
          );
    return Editor._(
      EditorFields(
        config: effectiveConfig,
        document: document,
        selection: selection,
        history: createHistory(
          document,
          excludedOrigins: historyOrigin != null ? {historyOrigin} : null,
        ),
        containerWidth: config.containerWidth,
      ),
    );
  }

  /// Wrap an existing immutable [EditorState] into a mutable [Editor] shell.
  factory Editor.fromState(
    EditorState editorState, [
    EditorConfig config = const EditorConfig(),
  ]) {
    final registry = config.attrRegistry ??
        attrRegistryOf(editorState.state.doc) ??
        _defaultAttrRegistry();
    bindAttrRegistry(editorState.state.doc, registry);
    final keymap = config.extensions?.keymap;
    if (keymap != null) compileKeymap(keymap);
    final effectiveConfig = config.attrRegistry != null
        ? config
        : EditorConfig(
            containerWidth: editorState.containerWidth,
            now: config.now,
            suggestingAuthor: config.suggestingAuthor,
            componentRegistry: config.componentRegistry,
            pageConfig: config.pageConfig,
            attrRegistry: registry,
            htmlParser: config.htmlParser,
            extensions: config.extensions,
          );
    return Editor._(
      EditorFields(
        config: effectiveConfig,
        document: editorState.state,
        selection: editorState.selection,
        history: editorState.history,
        containerWidth: editorState.containerWidth,
        lastDirtyIds: editorState.lastDirtyIds,
        lastChange: editorState.lastChange,
        targetX: editorState.targetX,
        caretPageHint: editorState.caretPageHint,
        caretAffinity: editorState.caretAffinity,
        anchorAffinity: editorState.anchorAffinity,
        storedAttrs: editorState.storedAttrs,
        activeTrigger: editorState.activeTrigger,
        lastProposal: editorState.lastProposal,
      ),
    );
  }

  /// Export the current state of this mutable [Editor] as an immutable
  /// [EditorState].
  EditorState toEditorState() => EditorState(
        state: document,
        selection: selection,
        history: history,
        containerWidth: containerWidth,
        lastDirtyIds: lastDirtyIds,
        lastChange: lastChange,
        storedAttrs: storedAttrs,
        activeTrigger: activeTrigger,
        lastProposal: lastProposal,
        caretPageHint: caretPageHint,
        caretAffinity: caretAffinity,
        anchorAffinity: anchorAffinity,
        targetX: targetX,
      );

  EditorConfig get config => internalFields.config;
  Document get document => internalFields.document;
  Selection get selection => internalFields.selection;
  History get history => internalFields.history;
  Set<BlockId>? get lastDirtyIds => internalFields.lastDirtyIds;
  DocumentChange? get lastChange => internalFields.lastChange;
  double get containerWidth => internalFields.containerWidth;
  double? get targetX => internalFields.targetX;
  int? get caretPageHint => internalFields.caretPageHint;
  CaretAffinity? get caretAffinity => internalFields.caretAffinity;
  CaretAffinity? get anchorAffinity => internalFields.anchorAffinity;
  ReadonlyAttrs? get storedAttrs => internalFields.storedAttrs;
  ActiveTrigger? get activeTrigger => internalFields.activeTrigger;
  ProposalOutcome? get lastProposal => internalFields.lastProposal;

  /// The document version and selection now — what a later change is measured
  /// against.
  EditorSnapshot snapshot() =>
      EditorSnapshot(document: document, selection: selection);

  /// Internal hook used by [dispatchProposal] to settle if a queued action fails.
  void registerActionFailure(EditorAction action, void Function() onFail) {
    _actionFailures[action] = onFail;
  }

  /// Internal hook used by [dispatchProposal] to clear its failure handler.
  void clearActionFailure(EditorAction action) {
    _actionFailures.remove(action);
  }

  /// Replace the environment (e.g. enter suggesting mode); the registries must
  /// stay the same.
  void setConfig(EditorConfig nextConfig) {
    final current = internalFields.config;
    if (nextConfig.componentRegistry != current.componentRegistry ||
        (nextConfig.attrRegistry != null &&
            nextConfig.attrRegistry != current.attrRegistry)) {
      throw StateError(
        "Editor.setConfig: the component and attr registries are fixed for the "
        "editor's lifetime",
      );
    }
    final keymap = nextConfig.extensions?.keymap;
    if (keymap != null) compileKeymap(keymap);
    internalFields.config = nextConfig.attrRegistry != null
        ? nextConfig
        : EditorConfig(
            containerWidth: nextConfig.containerWidth,
            now: nextConfig.now,
            suggestingAuthor: nextConfig.suggestingAuthor,
            componentRegistry: nextConfig.componentRegistry,
            pageConfig: nextConfig.pageConfig,
            attrRegistry: current.attrRegistry,
            htmlParser: nextConfig.htmlParser,
            extensions: nextConfig.extensions,
          );
  }

  /// Run [action], changing the editor in place, then call every subscriber.
  /// Re-entrant dispatches are queued and run in order after all subscribers
  /// see the current change.
  void dispatch(EditorAction action) {
    _queue.add(action);
    if (_queue.length > 1) return;
    ({Object error, StackTrace stackTrace})? failed;
    try {
      for (var i = 0; i < _queue.length; i++) {
        final next = _queue[i];
        final before = snapshot();
        try {
          reduceEditorInPlace(this, next);
        } catch (error, stackTrace) {
          if (i == 0) {
            failed = (error: error, stackTrace: stackTrace);
          } else {
            _reportError(error, stackTrace);
            _actionFailures.remove(next)?.call();
          }
          continue;
        }
        final change = EditorChange(action: next, before: before);
        for (final listener in List<EditorListener>.of(_listeners)) {
          try {
            listener(change);
          } catch (error, stackTrace) {
            _reportError(error, stackTrace);
          }
        }
      }
    } finally {
      _queue.clear();
    }
    if (failed != null) {
      Error.throwWithStackTrace(failed.error, failed.stackTrace);
    }
  }

  /// Call [listener] after every dispatch. Returns the unsubscribe function.
  void Function() subscribe(EditorListener listener) {
    _listeners.add(listener);
    return () {
      _listeners.remove(listener);
    };
  }

  /// Convenience wrapper around top-level [dispatchProposal].
  Future<ProposeResult> propose(Proposal proposal, {Document? basedOn}) =>
      dispatchProposal(this, proposal, basedOn: basedOn);
}

/// Create a new mutable [Editor] over [document] (default: an empty document).
Editor createEditor(
  EditorConfig config, {
  Document? document,
  Selection? selection,
  String? historyOrigin,
}) {
  final doc = document ?? createEmptyDocument();
  final sel = selection ?? initialSelectionForDocument(doc);
  return Editor(config, doc, sel, historyOrigin: historyOrigin);
}

/// Reset the transient view fields that go stale on any document mutation.
void clearTransientViewState(Editor editor) {
  final fields = editor.internalFields;
  fields.targetX = null;
  fields.caretAffinity = null;
  fields.anchorAffinity = null;
}

/// The shared `anchorAffinity` seed/persist rule for focus-only selection
/// extenders.
CaretAffinity? seedAnchorAffinity(Editor editor) {
  final collapsed = editor.selection.anchor == editor.selection.focus;
  return collapsed && editor.anchorAffinity == null
      ? editor.caretAffinity
      : editor.anchorAffinity;
}
