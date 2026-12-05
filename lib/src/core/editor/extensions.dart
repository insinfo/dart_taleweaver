/// Host extension API: commands, keymap, input rules, triggers, and transactions.
///
/// Port of `editor/extensions.ts`.
library;

import 'dart:math' as math;

import '../cascade/attr_registry.dart';
import '../cascade/builtin_attrs.dart';
import '../components/component_registry.dart';
import '../cursor/object_selection.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/inline_content.dart';
import '../state/position_mapping.dart';
import '../state/state.dart';
import 'editor.dart';
import 'editor_action.dart';
import 'foreign_change.dart';

/// The live view a [TransactionAction]'s `run` works against.
abstract class Transaction {
  /// The editor (changed in place by every step dispatched so far).
  Editor get editor;

  /// Apply one action through the reducer, inside the transaction's single undo
  /// entry. Throws before applying for non-undoable actions (`UndoAction`,
  /// `RedoAction`, `ApplyForeignChangeAction`, `ProposeAction`).
  void dispatch(EditorAction action);
}

/// A host command. Called without [dispatch] it only answers "can it run here?";
/// with [dispatch] it runs.
typedef Command = bool Function(
  Editor editor, [
  void Function(EditorAction action)? dispatch,
]);

/// A key binding's target: a [Command] or a command name. `null` in a keymap
/// means explicitly unbound (blocks backend defaults).
sealed class KeyBinding {
  const KeyBinding();

  const factory KeyBinding.command(Command command) = CommandKeyBinding;
  const factory KeyBinding.named(String name) = NamedKeyBinding;
}

class CommandKeyBinding extends KeyBinding {
  final Command command;
  const CommandKeyBinding(this.command);
}

class NamedKeyBinding extends KeyBinding {
  final String name;
  const NamedKeyBinding(this.name);
}

/// The range an input rule matched (text before the caret, in one block).
class InputRuleRange {
  final Position from;
  final Position to;

  const InputRuleRange({required this.from, required this.to});
}

/// Pattern → transform on user-typed text.
class InputRule {
  final RegExp pattern;
  final String? replacementText;
  final List<EditorAction> Function(RegExpMatch match, InputRuleRange range)?
      replacementActions;

  const InputRule.text({
    required this.pattern,
    required String replace,
  })  : replacementText = replace,
        replacementActions = null;

  const InputRule.actions({
    required this.pattern,
    required List<EditorAction> Function(
            RegExpMatch match, InputRuleRange range)
        replace,
  })  : replacementText = null,
        replacementActions = replace;
}

/// A typed trigger (`@`, `[[`) that opens a host picker while the user types a
/// query.
class TriggerSpec {
  final String id;

  /// The trigger text the user types.
  final String text;

  /// Only at block start or after whitespace/opening punctuation (default true).
  final bool startOfWord;

  /// Whether the query may contain spaces (default false).
  final bool allowSpaces;

  /// Longest query before the trigger ends (default 64).
  final int maxQueryLength;

  const TriggerSpec({
    required this.id,
    required this.text,
    this.startOfWord = true,
    this.allowSpaces = false,
    this.maxQueryLength = 64,
  });
}

/// The trigger the user is typing.
class ActiveTrigger {
  final String id;
  final Position from;
  final Position to;
  final String query;

  const ActiveTrigger({
    required this.id,
    required this.from,
    required this.to,
    required this.query,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ActiveTrigger &&
          id == other.id &&
          from == other.from &&
          to == other.to &&
          query == other.query;

  @override
  int get hashCode => Object.hash(id, from, to, query);

  @override
  String toString() =>
      'ActiveTrigger(id: $id, from: $from, to: $to, query: $query)';
}

/// Everything a host plugs into the editor (`EditorConfig.extensions`).
class EditorExtensions {
  /// Named commands (runnable by name from the keymap).
  final Map<String, Command>? commands;

  /// Key bindings, consulted before the backend's defaults; `null` unbinds a
  /// default.
  final Map<String, KeyBinding?>? keymap;

  final List<InputRule>? inputRules;
  final List<TriggerSpec>? triggers;

  const EditorExtensions({
    this.commands,
    this.keymap,
    this.inputRules,
    this.triggers,
  });
}

// ─── Transactions ─────────────────────────────────────────────────────────

/// The editor reducer, handed to actions that run other actions.
typedef Reduce = void Function(Editor editor, EditorAction action);

class _TransactionImpl implements Transaction {
  @override
  final Editor editor;
  final void Function(EditorAction action) _dispatch;

  const _TransactionImpl(this.editor, this._dispatch);

  @override
  void dispatch(EditorAction action) => _dispatch(action);
}

/// Run a [TransactionAction]: every step goes through [reduce] inside ONE
/// history batch (one undo entry).
void runTransaction(
  Editor editor,
  void Function(Transaction tx) run,
  Reduce reduce,
) {
  final start = editor.document;
  final dirty = <BlockId>{};
  var unknown = false;
  editor.history.beginBatch(selectionBefore: editor.selection);
  var ok = false;
  try {
    run(
      _TransactionImpl(editor, (action) {
        if (action is UndoAction ||
            action is RedoAction ||
            action is ApplyForeignChangeAction ||
            action is ProposeAction) {
          throw StateError(
            'TRANSACTION: "${action.runtimeType}" is not undoable here and '
            'cannot be a transaction step',
          );
        }
        final document = editor.document;
        reduce(editor, action);
        if (!identical(editor.document, document)) {
          final stepDirty = editor.lastDirtyIds;
          if (stepDirty == null) {
            unknown = true;
          } else {
            dirty.addAll(stepDirty);
          }
        }
      }),
    );
    ok = true;
  } finally {
    if (ok) {
      editor.history.endBatch();
    } else {
      editor.history.abortBatch();
    }
  }
  editor.internalFields.lastDirtyIds =
      identical(editor.document, start) || unknown ? null : dirty;
}

/// Union of two dirty sets (`null` = unknown wins).
Set<BlockId>? unionDirty(Set<BlockId>? a, Set<BlockId>? b) {
  if (a == null || b == null) return null;
  return {...a, ...b};
}

// ─── Text before the caret ────────────────────────────────────────────────

String _blockText(Document document, BlockId blockId, int from, int to) {
  final items = resolveBlock(document, blockId)?.block.inlineContent?.items ??
      const <InlineItem>[];
  final out = StringBuffer();
  var pos = 0;
  for (final item in items) {
    if (pos >= to) break;
    final text = item is TextItem ? item.text : '\uFFFC';
    final end = pos + text.length;
    if (end > from) {
      out.write(
        text.substring(
            math.max(0, from - pos), math.min(text.length, to - pos)),
      );
    }
    pos = end;
  }
  return out.toString();
}

const int _inputRuleWindow = 500;

// ─── Input rules ──────────────────────────────────────────────────────────

/// After user-typed text: run the first input rule whose pattern matches up to
/// the caret, as its OWN undo entry (typing coalescing is broken first).
void applyInputRules(Editor editor, Reduce reduce) {
  final rules = editor.config.extensions?.inputRules;
  if (rules == null || rules.isEmpty || !isCollapsed(editor.selection)) {
    return;
  }
  final caret = editor.selection.focus;
  final start = math.max(0, caret.offset - _inputRuleWindow);
  final before =
      _blockText(editor.document, caret.blockId, start, caret.offset);
  for (final rule in rules) {
    final matches = rule.pattern.allMatches(before);
    RegExpMatch? match;
    for (final m in matches) {
      if (m.end == before.length && m.end > m.start) {
        match = m;
        break;
      }
    }
    if (match == null) continue;
    final range = InputRuleRange(
      from: Position(blockId: caret.blockId, offset: start + match.start),
      to: caret,
    );
    final List<EditorAction> actions;
    if (rule.replacementText != null) {
      actions = [
        SetSelectionAction(Span(anchor: range.from, focus: range.to)),
        InsertTextAction(rule.replacementText!),
      ];
    } else if (rule.replacementActions != null) {
      actions = rule.replacementActions!(match, range);
    } else {
      continue;
    }
    if (actions.isEmpty) continue;
    editor.history.breakCoalescing();
    final document = editor.document;
    final selection = editor.selection;
    final lastDirtyIds = editor.lastDirtyIds;
    reduce(
      editor,
      TransactionAction((tx) {
        for (final a in actions) {
          tx.dispatch(a);
        }
      }),
    );
    if (identical(editor.document, document) && editor.selection == selection) {
      continue;
    }
    editor.internalFields.lastDirtyIds =
        unionDirty(lastDirtyIds, editor.lastDirtyIds);
    return;
  }
}

// ─── Triggers ─────────────────────────────────────────────────────────────

final RegExp _wordStartBefore =
    RegExp(r'''^[\s\p{Ps}\p{Pi}\p{Pf}"']$''', unicode: true);
final RegExp _whitespaceRe = RegExp(r'\s');

AttrRegistry? _fallbackRegistry;
AttrRegistry _effectiveRegistry(AttrRegistry? configured) {
  if (configured != null) return configured;
  if (_fallbackRegistry != null) return _fallbackRegistry!;
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  _fallbackRegistry = reg;
  return reg;
}

bool _hasAtomicMark(
  Document document,
  BlockId blockId,
  int from,
  int to,
  AttrRegistry registry,
) {
  if (!registry.hasAtomicMarks()) return false;
  var pos = 0;
  final items = resolveBlock(document, blockId)?.block.inlineContent?.items ??
      const <InlineItem>[];
  for (final item in items) {
    final end = pos + (item is TextItem ? item.text.length : 1);
    if (end > from &&
        pos < to &&
        item.attrs.keys.any((k) => registry.isAtomic(k))) {
      return true;
    }
    if (end >= to) break;
    pos = end;
  }
  return false;
}

ActiveTrigger? _validTrigger(
  TriggerSpec spec,
  Editor editor,
  Position from,
  AttrRegistry registry,
) {
  final selection = editor.selection;
  final document = editor.document;
  if (!isCollapsed(selection)) return null;
  final caret = selection.focus;
  if (caret.blockId != from.blockId ||
      caret.offset < from.offset + spec.text.length) {
    return null;
  }
  final text = _blockText(document, caret.blockId, from.offset, caret.offset);
  if (!text.startsWith(spec.text)) return null;
  final query = text.substring(spec.text.length);
  if (query.contains('\uFFFC') || query.contains('\n')) return null;
  if (!spec.allowSpaces && _whitespaceRe.hasMatch(query)) return null;
  if (query.length > spec.maxQueryLength) return null;
  if (_hasAtomicMark(
      document, caret.blockId, from.offset, caret.offset, registry)) {
    return null;
  }
  return ActiveTrigger(id: spec.id, from: from, to: caret, query: query);
}

ActiveTrigger? _stableTrigger(ActiveTrigger? prev, ActiveTrigger? next) {
  if (prev == null || next == null) return next;
  return prev == next ? prev : next;
}

/// Maintain `Editor.activeTrigger` across one action.
void updateActiveTrigger(
  EditorSnapshot before,
  Editor result,
  EditorAction action,
) {
  final config = result.config;
  if (result.history.batching) {
    if (action is EscapeAction) {
      result.internalFields.activeTrigger = null;
    }
    return;
  }
  final specs = config.extensions?.triggers ?? const <TriggerSpec>[];
  final registry = _effectiveRegistry(config.attrRegistry);
  final prev = result.activeTrigger;
  ActiveTrigger? next;
  if (prev != null && action is! EscapeAction) {
    TriggerSpec? spec;
    for (final s in specs) {
      if (s.id == prev.id) {
        spec = s;
        break;
      }
    }
    Position? from = prev.from;
    if (!identical(result.document, before.document)) {
      final mapped =
          transitionMapping(before, result).map(prev.from, Assoc.after);
      from = mapped.position;
    }
    if (spec != null && from != null) {
      next = _validTrigger(spec, result, from, registry);
    }
  }
  if (next == null &&
      action is InsertTextAction &&
      action.userInput &&
      isCollapsed(result.selection)) {
    final caret = result.selection.focus;
    final typedStart = caret.offset - action.text.length;
    for (final spec in specs) {
      final windowStart = math.max(0, typedStart - spec.text.length);
      final text =
          _blockText(result.document, caret.blockId, windowStart, caret.offset);
      final idx = text.lastIndexOf(spec.text);
      if (idx < 0 || windowStart + idx + spec.text.length <= typedStart) {
        continue;
      }
      final start = windowStart + idx;
      if (spec.startOfWord && start > 0) {
        final prevChar =
            _blockText(result.document, caret.blockId, start - 1, start);
        if (!_wordStartBefore.hasMatch(prevChar)) continue;
      }
      next = _validTrigger(
        spec,
        result,
        Position(blockId: caret.blockId, offset: start),
        registry,
      );
      if (next != null) break;
    }
  }
  next = _stableTrigger(prev, next);
  if (!identical(next, prev)) {
    result.internalFields.activeTrigger = next;
  }
}

/// How the active trigger changed from `prev` to `next`.
sealed class TriggerChange {
  final ActiveTrigger trigger;
  String get type;
  const TriggerChange(this.trigger);
}

class TriggerStart extends TriggerChange {
  @override
  String get type => 'start';
  const TriggerStart(super.trigger);
}

class TriggerUpdate extends TriggerChange {
  @override
  String get type => 'update';
  const TriggerUpdate(super.trigger);
}

class TriggerExit extends TriggerChange {
  @override
  String get type => 'exit';
  const TriggerExit(super.trigger);
}

TriggerChange? triggerChange(ActiveTrigger? a, ActiveTrigger? b) {
  if (a == b) return null;
  if (b == null) return a == null ? null : TriggerExit(a);
  if (a == null || a.id != b.id) return TriggerStart(b);
  return TriggerUpdate(b);
}

/// The transaction replacing `[from, to]` with [text] carrying inline mark
/// [markKey]=[markValue], then typing [suffix] after it — ONE undo step.
EditorAction replaceRangeWithMarkedText({
  required Position from,
  required Position to,
  required String text,
  required String markKey,
  required dynamic markValue,
  String suffix = '',
}) {
  return TransactionAction((tx) {
    tx.dispatch(SetSelectionAction(Span(anchor: from, focus: to)));
    tx.dispatch(InsertTextAction(text));
    final end =
        Position(blockId: from.blockId, offset: from.offset + text.length);
    tx.dispatch(
      SetMarkAction(
        key: markKey,
        value: markValue,
        span: Span(anchor: from, focus: end),
      ),
    );
    tx.dispatch(SetSelectionAction(Span(anchor: end, focus: end)));
    if (suffix.isNotEmpty) {
      tx.dispatch(InsertTextAction(suffix));
    }
    tx.dispatch(const EscapeAction());
  });
}

// ─── Keymap ───────────────────────────────────────────────────────────────

/// The key fields a binding is matched against.
class KeyEventLike {
  final String key;
  final String? code;
  final bool ctrlKey;
  final bool metaKey;
  final bool altKey;
  final bool shiftKey;
  final bool Function(String key)? getModifierState;

  const KeyEventLike({
    required this.key,
    this.code,
    this.ctrlKey = false,
    this.metaKey = false,
    this.altKey = false,
    this.shiftKey = false,
    this.getModifierState,
  });
}

/// What `Mod` means: `meta` (Cmd, Apple platforms) or `ctrl` (elsewhere).
enum ModConvention { meta, ctrl }

final RegExp _appleUa = RegExp(r'Mac|iPhone|iPad|iPod', caseSensitive: false);

/// `Mod` for a platform: Cmd on Apple platforms, Ctrl elsewhere.
ModConvention modConventionFor(String userAgent) =>
    _appleUa.hasMatch(userAgent) ? ModConvention.meta : ModConvention.ctrl;

class ParsedBinding {
  final String key;
  final bool mod;
  final bool ctrl;
  final bool meta;
  final bool alt;
  final bool shift;

  const ParsedBinding({
    required this.key,
    required this.mod,
    required this.ctrl,
    required this.meta,
    required this.alt,
    required this.shift,
  });
}

bool _isLetter(String k) => k.length == 1 && k.toLowerCase() != k.toUpperCase();

String _normalizeKey(String key) {
  if (key == 'Space' || key == 'Spacebar') return ' ';
  if (key == 'Esc') return 'Escape';
  return key.length == 1 ? key.toLowerCase() : key;
}

final RegExp _bindingSplit = RegExp(r'-(?!$)');
final RegExp _physicalCode = RegExp(r'^(?:Key([A-Z])|Digit([0-9]))$');

/// Parse `"Mod-Shift-m"` (modifier names case-insensitive; `"Mod--"` binds `"-"`).
ParsedBinding parseKeyBinding(String name) {
  final parts = name.split(_bindingSplit);
  if (parts.isEmpty) {
    throw ArgumentError('parseKeyBinding: no key in "$name"');
  }
  final rawKey = parts.removeLast();
  if (rawKey.isEmpty) {
    throw ArgumentError('parseKeyBinding: no key in "$name"');
  }
  var mod = false;
  var ctrl = false;
  var meta = false;
  var alt = false;
  var shift = false;
  for (final part in parts) {
    final m = part.toLowerCase();
    if (m == 'mod') {
      mod = true;
    } else if (m == 'ctrl' || m == 'control' || m == 'c') {
      ctrl = true;
    } else if (m == 'meta' || m == 'cmd' || m == 'm') {
      meta = true;
    } else if (m == 'alt' || m == 'option' || m == 'a') {
      alt = true;
    } else if (m == 'shift' || m == 's') {
      shift = true;
    } else {
      throw ArgumentError(
          'parseKeyBinding: unknown modifier "$part" in "$name"');
    }
  }
  return ParsedBinding(
    key: _normalizeKey(rawKey),
    mod: mod,
    ctrl: ctrl,
    meta: meta,
    alt: alt,
    shift: shift,
  );
}

String? _physicalKey(String? code) {
  if (code == null) return null;
  final m = _physicalCode.firstMatch(code);
  if (m == null) return null;
  final ch = m.group(1) ?? m.group(2) ?? '';
  return ch.isEmpty ? null : ch.toLowerCase();
}

bool _matchesBinding(ParsedBinding b, KeyEventLike e, ModConvention mod) {
  var key = _normalizeKey(e.key);
  final altGraph = mod == ModConvention.meta
      ? false
      : e.getModifierState != null
          ? e.getModifierState!('AltGraph')
          : e.ctrlKey && e.altKey && !e.metaKey && key.length == 1;
  if (!altGraph &&
      (e.ctrlKey || e.metaKey || e.altKey) &&
      key.length == 1 &&
      key.codeUnitAt(0) > 127) {
    key = _physicalKey(e.code) ?? key;
  }
  if (key != b.key) return false;
  if (b.alt != e.altKey) return false;
  if (b.shift != e.shiftKey &&
      !(!b.shift && b.key.length == 1 && !_isLetter(b.key))) {
    return false;
  }
  var ctrl = b.ctrl;
  var meta = b.meta;
  if (b.mod) {
    if (mod == ModConvention.meta) {
      meta = true;
    } else {
      ctrl = true;
    }
  }
  return ctrl == e.ctrlKey && meta == e.metaKey;
}

typedef CompiledKeyBinding = ({String name, ParsedBinding parsed});

final Expando<List<CompiledKeyBinding>> _parsedKeymaps =
    Expando<List<CompiledKeyBinding>>('parsedKeymaps');

/// Parse (and cache) every binding of [keymap], throwing on a malformed name.
List<CompiledKeyBinding> compileKeymap(Map<String, KeyBinding?> keymap) {
  var compiled = _parsedKeymaps[keymap];
  if (compiled == null) {
    compiled = [
      for (final name in keymap.keys)
        (name: name, parsed: parseKeyBinding(name)),
    ];
    _parsedKeymaps[keymap] = compiled;
  }
  return compiled;
}

/// Match a key event against [keymap]. Explicit modifiers win over `Mod`.
({String name, KeyBinding? binding})? matchKeyBinding(
  Map<String, KeyBinding?>? keymap,
  KeyEventLike event,
  ModConvention mod,
) {
  if (keymap == null) return null;
  ({String name, KeyBinding? binding})? modMatch;
  for (final entry in compileKeymap(keymap)) {
    if (!_matchesBinding(entry.parsed, event, mod)) continue;
    final binding = keymap[entry.name];
    if (!entry.parsed.mod) return (name: entry.name, binding: binding);
    modMatch ??= (name: entry.name, binding: binding);
  }
  return modMatch;
}

/// The [Command] a binding refers to (`null` when unbound or unknown).
Command? resolveCommand(KeyBinding? target, EditorExtensions? extensions) {
  if (target == null) return null;
  return switch (target) {
    CommandKeyBinding(:final command) => command,
    NamedKeyBinding(:final name) => extensions?.commands?[name],
  };
}

/// Result of [runKeyBinding].
enum KeyBindingResult { handled, blocked, fallback }

/// Run a host key binding before backend defaults.
KeyBindingResult runKeyBinding(
  EditorExtensions? extensions,
  KeyEventLike event,
  ModConvention mod,
  Editor editor,
  void Function(EditorAction action) dispatch,
) {
  final hit = matchKeyBinding(extensions?.keymap, event, mod);
  if (hit == null) return KeyBindingResult.fallback;
  if (hit.binding == null) return KeyBindingResult.blocked;
  final command = resolveCommand(hit.binding, extensions);
  if (command == null) return KeyBindingResult.fallback;
  return command(editor, dispatch)
      ? KeyBindingResult.handled
      : KeyBindingResult.fallback;
}

/// Whether `EscapeAction` would change anything: an object selection to
/// collapse or an active trigger to end.
bool escapeWouldChange(Editor editor, ComponentRegistry componentRegistry) {
  return editor.activeTrigger != null ||
      objectSelection(editor.document, editor.selection, componentRegistry) !=
          null;
}
