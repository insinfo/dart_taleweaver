library;

import 'doc.dart';
import 'renderer.dart';
import 'types.dart';

class YKeyChange {
  /// One of `'add'`, `'update'`, or `'delete'`.
  final String action;
  final dynamic oldValue;

  const YKeyChange({required this.action, this.oldValue});

  @override
  bool operator ==(Object other) =>
      other is YKeyChange &&
      other.action == action &&
      other.oldValue == oldValue;

  @override
  int get hashCode => Object.hash(action, oldValue);

  @override
  String toString() => 'YKeyChange(action: $action, oldValue: $oldValue)';
}

class YEventChanges {
  final Set<dynamic> added;
  final Set<dynamic> deleted;
  final Map<String, YKeyChange> keys;
  final List<Map<String, dynamic>> delta;

  const YEventChanges({
    this.added = const {},
    this.deleted = const {},
    this.keys = const {},
    this.delta = const [],
  });
}

class YEvent {
  final YType target;
  final YType? _currentTarget;
  final YTransaction? transaction;
  final Set<String> keysChanged;
  final List<Map<String, dynamic>> delta;
  final Map<String, YKeyChange> keys;
  final Set<dynamic> added;
  final Set<dynamic> deleted;

  const YEvent({
    required this.target,
    required this.keysChanged,
    YType? currentTarget,
    this.transaction,
    this.delta = const [],
    this.keys = const {},
    this.added = const {},
    this.deleted = const {},
  }) : _currentTarget = currentTarget;

  YType get currentTarget => _currentTarget ?? target;

  /// Yjs `event.getDelta({ renderer })`: the change of this event's
  /// transaction on [target], rendered with [renderer] (default: the
  /// target's active renderer, see [YType.useRenderer]). Without any
  /// renderer this is [delta] (sequence types) or the rendered attribute
  /// change (maps). Returns an empty delta when nothing changed.
  Object getDelta({YAbstractRenderer? renderer}) {
    final r = renderer ?? target.renderer;
    final tr = transaction;
    if (tr == null ||
        (r == null && target is! YMap && target is! YXmlElement)) {
      return delta;
    }
    return target.renderTransactionChange(tr, r) ??
        switch (target) {
          YMap() => const <String, Map<String, dynamic>>{},
          final YXmlElement x => YTypeDelta(x.name),
          _ => const <Map<String, dynamic>>[],
        };
  }

  YEventChanges get changes => YEventChanges(
        added: added,
        deleted: deleted,
        keys: keys,
        delta: delta,
      );

  /// Path from [currentTarget] down to [target] (keys for `YMap`, indices for
  /// `YArray` / `YText` embeds), matching Yjs' `YEvent.path`.
  List<Object> get path => _computePath(currentTarget, target);

  YEvent forTarget(YType observerTarget, {YTransaction? transaction}) => YEvent(
        target: target,
        keysChanged: keysChanged,
        currentTarget: observerTarget,
        transaction: transaction ?? this.transaction,
        delta: delta,
        keys: keys,
        added: added,
        deleted: deleted,
      );

  /// Folds the per-operation events recorded during one transaction into a
  /// single event per target, like Yjs (one `YEvent` per changed type per
  /// transaction): key changes are relative to the state before the
  /// transaction and sequence deltas are composed.
  static List<YEvent> mergeTransactionEvents(List<YEvent> events) {
    if (events.length <= 1) return events;
    final byTarget = <YType, List<YEvent>>{};
    for (final event in events) {
      byTarget.putIfAbsent(event.target, () => []).add(event);
    }
    if (byTarget.length == events.length) return events;
    return [
      for (final group in byTarget.values)
        group.length == 1 ? group.single : _merge(group),
    ];
  }

  static YEvent _merge(List<YEvent> group) {
    final keysChanged = <String>{};
    final first = <String, YKeyChange>{};
    final lastAction = <String, String>{};
    final added = <dynamic>{};
    final deleted = <dynamic>{};
    List<Map<String, dynamic>> delta = const [];
    for (final event in group) {
      keysChanged.addAll(event.keysChanged);
      for (final entry in event.keys.entries) {
        first.putIfAbsent(entry.key, () => entry.value);
        lastAction[entry.key] = entry.value.action;
      }
      added.addAll(event.added);
      deleted.addAll(event.deleted);
      if (event.delta.isNotEmpty) {
        delta = delta.isEmpty ? event.delta : composeDeltas(delta, event.delta);
      }
    }
    final keys = <String, YKeyChange>{};
    for (final entry in first.entries) {
      final existedBefore = entry.value.action != 'add';
      final deletedAfter = lastAction[entry.key] == 'delete';
      if (existedBefore) {
        keys[entry.key] = YKeyChange(
            action: deletedAfter ? 'delete' : 'update',
            oldValue: entry.value.oldValue);
      } else if (!deletedAfter) {
        keys[entry.key] = const YKeyChange(action: 'add');
      }
    }
    final last = group.last;
    return YEvent(
      target: last.target,
      keysChanged: keysChanged,
      transaction: last.transaction,
      delta: delta,
      keys: keys,
      added: added,
      deleted: deleted,
    );
  }

  static List<Object> _computePath(YType ancestor, YType node) {
    final segments = <Object>[];
    YType? current = node;
    while (current != null && !identical(current, ancestor)) {
      final parent = current.parent;
      if (parent == null) break;
      if (parent is YMap) {
        final key = current.parentKey;
        if (key != null) segments.add(key);
      } else if (parent is YArray) {
        final index = parent.rawValues.indexOf(current);
        if (index >= 0) segments.add(index);
      } else if (parent is YText) {
        final index = parent.indexOfEmbed(current);
        if (index >= 0) segments.add(index);
      }
      current = parent;
    }
    return segments.reversed.toList(growable: false);
  }
}

typedef YObserver = void Function(YEvent event);
typedef YDeepObserver = void Function(List<YEvent> events);

int _opLength(Map<String, dynamic> op) {
  if (op.containsKey('delete')) return op['delete'] as int;
  if (op.containsKey('retain')) return op['retain'] as int;
  final insert = op['insert'];
  if (insert is String) return insert.length;
  if (insert is List) return insert.length;
  return 1;
}

class _DeltaIterator {
  final List<Map<String, dynamic>> ops;
  int index = 0;
  int offset = 0;
  _DeltaIterator(this.ops);

  bool get hasNext => index < ops.length;

  String get peekType {
    if (!hasNext) return 'retain';
    final op = ops[index];
    if (op.containsKey('delete')) return 'delete';
    if (op.containsKey('retain')) return 'retain';
    return 'insert';
  }

  int get peekLength =>
      hasNext ? _opLength(ops[index]) - offset : 1 << 52; // infinite retain

  Map<String, dynamic> next([int? length]) {
    if (!hasNext) return {'retain': length ?? (1 << 52)};
    final op = ops[index];
    final opLength = _opLength(op);
    final take = length == null || length >= opLength - offset
        ? opLength - offset
        : length;
    final start = offset;
    if (start + take >= opLength) {
      index++;
      offset = 0;
    } else {
      offset += take;
    }
    if (op.containsKey('delete')) return {'delete': take};
    final attrs = op['attributes'];
    final result = <String, dynamic>{};
    if (op.containsKey('retain')) {
      result['retain'] = take;
    } else {
      final insert = op['insert'];
      result['insert'] = insert is String
          ? insert.substring(start, start + take)
          : insert is List
              ? insert.sublist(start, start + take)
              : insert;
    }
    if (attrs is Map && attrs.isNotEmpty) {
      result['attributes'] = Map<String, dynamic>.from(attrs);
    }
    return result;
  }
}

Map<String, dynamic>? _composeAttributes(Map? a, Map? b, bool keepNull) {
  final result = <String, dynamic>{
    if (a != null) ...Map<String, dynamic>.from(a),
    if (b != null) ...Map<String, dynamic>.from(b),
  };
  if (!keepNull) result.removeWhere((_, value) => value == null);
  return result.isEmpty ? null : result;
}

bool _sameAttrs(Map? a, Map? b) {
  if ((a == null || a.isEmpty) && (b == null || b.isEmpty)) return true;
  if (a == null || b == null || a.length != b.length) return false;
  return a.entries.every((e) => b.containsKey(e.key) && b[e.key] == e.value);
}

void _pushOp(List<Map<String, dynamic>> ops, Map<String, dynamic> op) {
  if (ops.isNotEmpty) {
    final last = ops.last;
    if (op.containsKey('delete') && last.containsKey('delete')) {
      last['delete'] = (last['delete'] as int) + (op['delete'] as int);
      return;
    }
    if (op.containsKey('retain') &&
        last.containsKey('retain') &&
        _sameAttrs(last['attributes'] as Map?, op['attributes'] as Map?)) {
      last['retain'] = (last['retain'] as int) + (op['retain'] as int);
      return;
    }
    if (op.containsKey('insert') &&
        last.containsKey('insert') &&
        _sameAttrs(last['attributes'] as Map?, op['attributes'] as Map?)) {
      final a = last['insert'];
      final b = op['insert'];
      if (a is String && b is String) {
        last['insert'] = a + b;
        return;
      }
      if (a is List && b is List) {
        last['insert'] = [...a, ...b];
        return;
      }
    }
  }
  ops.add(op);
}

/// Composes two sequence deltas (Quill/lib0 semantics): the result applied
/// to a document equals applying [a] followed by [b].
List<Map<String, dynamic>> composeDeltas(
    List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
  final left = _DeltaIterator(a);
  final right = _DeltaIterator(b);
  final ops = <Map<String, dynamic>>[];
  while (left.hasNext || right.hasNext) {
    if (right.peekType == 'insert') {
      _pushOp(ops, right.next());
    } else if (left.peekType == 'delete') {
      _pushOp(ops, left.next());
    } else {
      final length = left.peekLength < right.peekLength
          ? left.peekLength
          : right.peekLength;
      final leftOp = left.next(length);
      final rightOp = right.next(length);
      if (rightOp.containsKey('retain')) {
        final Map<String, dynamic> op;
        if (leftOp.containsKey('retain')) {
          op = {'retain': length};
          final attrs = _composeAttributes(leftOp['attributes'] as Map?,
              rightOp['attributes'] as Map?, true);
          if (attrs != null) op['attributes'] = attrs;
        } else {
          op = {'insert': leftOp['insert']};
          final attrs = _composeAttributes(leftOp['attributes'] as Map?,
              rightOp['attributes'] as Map?, false);
          if (attrs != null) op['attributes'] = attrs;
        }
        _pushOp(ops, op);
      } else if (rightOp.containsKey('delete') &&
          leftOp.containsKey('retain')) {
        _pushOp(ops, rightOp);
      }
      // delete of a fresh insert cancels out.
    }
  }
  while (ops.isNotEmpty &&
      ops.last.containsKey('retain') &&
      ops.last['attributes'] == null) {
    ops.removeLast();
  }
  return ops;
}
