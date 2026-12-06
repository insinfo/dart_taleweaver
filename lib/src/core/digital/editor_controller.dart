library;

import '../components/component_registry.dart';
import '../editor/editor.dart' show Editor;
import '../editor/editor_action.dart';
import '../editor/editor_state.dart';
import '../editor/extensions.dart' as ext;
import '../editor/reconcile_foreign_change.dart' as foreign;
import '../state/block_id.dart';
import '../state/block_position.dart';
import 'map_before_input.dart';
import 'map_digital_key.dart';

typedef EditorStateListener = void Function(EditorState state);

/// Framework-independent controller used by both the browser host and tests.
/// It is deliberately synchronous: a DOM adapter only needs to translate an
/// event, dispatch it, and mirror the resulting selection/content.
class DigitalEditorController {
  EditorState _editor;
  final bool mac;

  /// Reducer configuration. Mutable so a shell can switch Word's *Controlar
  /// alterações* on/off (or rename the reviewing author) at runtime: every
  /// later dispatch reduces with the new value; past history is untouched.
  EditorConfig config;
  bool _isComposing = false;
  final List<EditorStateListener> _listeners = [];

  DigitalEditorController({
    EditorState? initial,
    this.mac = false,
    this.config = const EditorConfig(),
  }) : _editor = initial ?? createInitialEditorState(config: config) {
    // A malformed host keymap fails when the controller is created (as the
    // TS `createEditor` does), not on the first key press.
    final keymap = config.extensions?.keymap;
    if (keymap != null) ext.compileKeymap(keymap);
  }

  EditorState get editor => _editor;
  bool get isComposing => _isComposing;

  void compositionStart() => _isComposing = true;

  /// Ends the composition and commits the IME payload exactly once, as ONE
  /// transaction (one listener notification, one undo step). Intermediate
  /// `insertCompositionText` beforeinput events remain suppressed.
  ///
  /// [range] is the model range the composition replaces (default: the
  /// current selection) — e.g. the word an Android keyboard re-opened for
  /// composition. A non-empty [data] replaces it (typed as user input, so
  /// input rules and triggers apply); an empty [data] over a non-collapsed
  /// [range] deletes it (the IME removed the text); a null [data] (cancelled
  /// composition) or an empty one at a caret commits nothing.
  EditorState? compositionEnd(String? data, {Selection? range}) {
    if (!_isComposing) return null;
    _isComposing = false;
    final target = range ?? _editor.selection;
    final collapsed = positionsEqual(target.anchor, target.focus);
    final actions = <EditorAction>[
      if (!selectionsEqual(target, _editor.selection))
        SetSelectionAction(target),
    ];
    if (data != null && data.isNotEmpty) {
      actions.add(InsertTextAction(data, userInput: true));
    } else if (data != null && !collapsed) {
      actions.add(DeleteRangeAction(target));
    } else {
      return null;
    }
    return dispatchAll(actions);
  }

  void compositionCancel() => _isComposing = false;

  void addListener(EditorStateListener listener) => _listeners.add(listener);
  void removeListener(EditorStateListener listener) =>
      _listeners.remove(listener);

  EditorState dispatch(EditorAction action) {
    final next = _reduce(_editor, action);
    if (!identical(next, _editor)) {
      _editor = next;
      for (final listener in List<EditorStateListener>.of(_listeners)) {
        listener(_editor);
      }
    }
    return _editor;
  }

  /// Applies [actions] in order as one transaction: listeners are notified
  /// once, with the final state (e.g. a selection change followed by the
  /// text that replaces it — an IME commit or a read-back native edit).
  ///
  /// At most ONE of [actions] may change the document: listeners see the
  /// final state's `lastChange` / `lastDirtyIds`, which describe only the
  /// last document-changing step.
  EditorState dispatchAll(Iterable<EditorAction> actions) {
    var next = _editor;
    for (final action in actions) {
      next = _reduce(next, action);
    }
    if (!identical(next, _editor)) {
      _editor = next;
      for (final listener in List<EditorStateListener>.of(_listeners)) {
        listener(_editor);
      }
    }
    return _editor;
  }

  /// Replaces the controller snapshot through the ordinary listener channel.
  ///
  /// Import adapters use this instead of reaching into a mounted DOM host, so
  /// all embedded surfaces reconcile the same document and selection.
  EditorState replaceState(EditorState state) {
    if (identical(state, _editor)) return _editor;
    _editor = state;
    for (final listener in List<EditorStateListener>.of(_listeners)) {
      listener(_editor);
    }
    return _editor;
  }

  /// Adopts a remote/shared-document transaction without adding it to local
  /// undo history, then notifies mounted hosts to reconcile their DOM.
  EditorState reconcileForeignChange(Set<BlockId> dirtyIds) {
    if (dirtyIds.isEmpty) return _editor;
    _editor = foreign.reconcileForeignChange(_editor, dirtyIds);
    for (final listener in List<EditorStateListener>.of(_listeners)) {
      listener(_editor);
    }
    return _editor;
  }

  /// Runs [action] through the full editor pipeline over [current] — the
  /// mutable [Editor]'s in-place reducer, as the TS digital controller's
  /// `editor.dispatch` does: besides the document reducer it applies host
  /// input rules, tracks triggers, keeps atomic marks whole, carries typing
  /// attributes and records the document change chain (`lastChange`, which
  /// position mapping and `basedOn` versions walk).
  ///
  /// Returns [current] itself when nothing observable changed.
  EditorState _reduce(EditorState current, EditorAction action) {
    final shell = Editor.fromState(current, config);
    reduceEditorInPlace(shell, action);
    final next = shell.toEditorState();
    return _unchanged(current, next) ? current : next;
  }

  static bool _unchanged(EditorState a, EditorState b) =>
      identical(a.state, b.state) &&
      a.selection == b.selection &&
      identical(a.storedAttrs, b.storedAttrs) &&
      a.activeTrigger == b.activeTrigger &&
      identical(a.lastProposal, b.lastProposal) &&
      a.containerWidth == b.containerWidth &&
      a.caretPageHint == b.caretPageHint &&
      a.caretAffinity == b.caretAffinity &&
      a.anchorAffinity == b.anchorAffinity &&
      a.targetX == b.targetX;

  /// A mutable [Editor] view over the current state for host commands. Every
  /// action dispatched through [dispatch] goes through this controller, and
  /// the view follows the new state, so a command dispatching several steps
  /// reads its own effects.
  ({Editor editor, void Function(EditorAction action) dispatch})
      _commandView() {
    final view = Editor.fromState(_editor, config);
    void viewDispatch(EditorAction action) {
      dispatch(action);
      view.internalFields
          .restoreFrom(Editor.fromState(_editor, config).internalFields);
    }

    return (editor: view, dispatch: viewDispatch);
  }

  /// Runs a host [Command] against the current state; its dispatches go
  /// through this controller. Returns whether it ran.
  bool executeCommand(ext.Command command) {
    final view = _commandView();
    return command(view.editor, view.dispatch);
  }

  /// Runs the named command of `config.extensions.commands`. Returns whether
  /// the command exists and ran.
  bool runCommand(String name) {
    final command =
        ext.resolveCommand(ext.NamedKeyBinding(name), config.extensions);
    return command != null && executeCommand(command);
  }

  /// Consults the host keymap (`config.extensions.keymap`) for [event]:
  /// [KeyBindingResult.handled] when a bound command ran,
  /// [KeyBindingResult.blocked] for an explicitly unbound (`null`) key, and
  /// [KeyBindingResult.fallback] when the backend defaults apply.
  ext.KeyBindingResult runKeyBinding(
      ext.KeyEventLike event, ext.ModConvention mod) {
    final extensions = config.extensions;
    if (extensions?.keymap == null) return ext.KeyBindingResult.fallback;
    final view = _commandView();
    return ext.runKeyBinding(
        extensions, event, mod, view.editor, view.dispatch);
  }

  /// Whether `EscapeAction` would change anything now (an object selection
  /// to collapse or an active trigger to end).
  bool escapeWouldChange() => ext.escapeWouldChange(
        Editor.fromState(_editor, config),
        config.componentRegistry ?? createDefaultComponentRegistry(),
      );

  EditorState? beforeInput(DigitalInputEvent event) {
    final action = mapBeforeInput(event);
    if (action == null) return null;
    var result = dispatch(action);
    final replacement = event.data ?? event.dataTransferText;
    if (event.inputType == 'insertReplacementText' &&
        replacement != null &&
        replacement.isNotEmpty) {
      result = dispatch(InsertTextAction(replacement));
    }
    return result;
  }

  EditorState? key(
      {required String key,
      bool ctrl = false,
      bool meta = false,
      bool? mac,
      bool shift = false,
      bool inListItem = false}) {
    final action = mapDigitalKey(
        key: key,
        ctrl: ctrl,
        meta: meta,
        mac: mac ?? this.mac,
        shift: shift,
        inListItem: inListItem);
    return action == null ? null : dispatch(action);
  }
}
