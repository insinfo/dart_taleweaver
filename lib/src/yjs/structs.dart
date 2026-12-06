library;

import 'dart:collection';
import 'dart:convert';

import 'id.dart';
import 'ids.dart';

abstract class YStruct {
  YId id;
  int length;
  YStruct(this.id, this.length) {
    if (length <= 0) throw ArgumentError.value(length, 'length');
  }

  bool get deleted;

  bool mergeWith(YStruct right) => false;

  YStruct splice(int offset) {
    if (offset <= 0 || offset >= length)
      throw ArgumentError.value(offset, 'offset');
    final remainder = copyWith(
        id: YId(id.client, id.clock + offset), length: length - offset);
    length = offset;
    return remainder;
  }

  YStruct copyWith({required YId id, required int length});
}

class YGC extends YStruct {
  YGC(super.id, super.length);
  @override
  bool get deleted => true;
  @override
  bool mergeWith(YStruct right) {
    if (right is! YGC || id.clock + length != right.id.clock) return false;
    length += right.length;
    return true;
  }

  @override
  YGC copyWith({required YId id, required int length}) => YGC(id, length);
}

class YSkip extends YStruct {
  YSkip(super.id, super.length);
  @override
  bool get deleted => false;
  @override
  bool mergeWith(YStruct right) {
    if (right is! YSkip || id.clock + length != right.id.clock) return false;
    length += right.length;
    return true;
  }

  @override
  YSkip copyWith({required YId id, required int length}) => YSkip(id, length);
}

/// Yjs ContentDeleted payload (content ref 1).
class YDeletedContent {
  final int length;
  const YDeletedContent(this.length);
}

/// Yjs ContentJSON payload (content ref 2): a legacy list content whose
/// elements are written as individual JSON strings.
///
/// It behaves as an unmodifiable list of the decoded values (so shared types
/// materialize it exactly like ContentAny), but keeps the exact strings it
/// was decoded from, so re-encoding it produces the original bytes (ref 2,
/// `undefined` entries and the number/escape formatting of the writer are
/// preserved).
class YJsonContent extends ListBase<dynamic> {
  final List<String> _encoded;
  final List<dynamic> _values;

  YJsonContent._(this._encoded, this._values);

  /// Content built from already encoded JSON strings (`'undefined'` stands
  /// for a JavaScript `undefined` entry and decodes to `null`).
  factory YJsonContent.fromEncoded(Iterable<String> encoded) {
    final strings = List<String>.unmodifiable(encoded);
    return YJsonContent._(
        strings,
        List<dynamic>.unmodifiable(strings
            .map((value) => value == 'undefined' ? null : jsonDecode(value))));
  }

  /// Content built from JSON-compatible [values].
  factory YJsonContent(Iterable<dynamic> values) {
    final list = List<dynamic>.unmodifiable(values);
    return YJsonContent._(
        List<String>.unmodifiable(list.map(jsonEncode)), list);
  }

  /// The JSON string written on the wire for every element.
  List<String> get encoded => _encoded;

  @override
  int get length => _values.length;

  @override
  set length(int value) => throw UnsupportedError('ContentJSON is immutable');

  @override
  dynamic operator [](int index) => _values[index];

  @override
  void operator []=(int index, dynamic value) =>
      throw UnsupportedError('ContentJSON is immutable');

  @override
  YJsonContent sublist(int start, [int? end]) {
    final stop = RangeError.checkValidRange(start, end, length);
    return YJsonContent._(
        _encoded.sublist(start, stop), _values.sublist(start, stop));
  }
}

class YBinaryContent {
  final List<int> bytes;
  const YBinaryContent(this.bytes);
}

class YEmbedContent {
  final dynamic value;
  const YEmbedContent(this.value);
}

class YFormatContent {
  final String key;
  final dynamic value;
  const YFormatContent(this.key, this.value);
}

class YTypeContent {
  final int typeRef;
  final String? key;
  const YTypeContent(this.typeRef, {this.key});

  @override
  bool operator ==(Object other) =>
      other is YTypeContent && other.typeRef == typeRef && other.key == key;

  @override
  int get hashCode => Object.hash(typeRef, key);
}

class YDocContent {
  final String guid;
  final dynamic options;
  const YDocContent(this.guid, this.options);
}

class YItem extends YStruct {
  dynamic content;
  bool isDeleted;
  final YId? origin;
  final YId? rightOrigin;
  final Object parent;
  final String? parentSub;

  YItem(
    super.id,
    super.length,
    this.content, {
    this.isDeleted = false,
    this.origin,
    this.rightOrigin,
    this.parent = '',
    this.parentSub,
  });

  /// Yjs `Item.keep`: the item must not be garbage collected (e.g. it is
  /// referenced by an UndoManager stack item). Propagated to split halves.
  bool keep = false;

  @override
  bool get deleted => isDeleted;

  YId get lastId => YId(id.client, id.clock + length - 1);

  void delete() => isDeleted = true;

  /// Yjs `Item.mergeWith` preconditions that only depend on the two items:
  /// contiguous ids of one client, [right] inserted directly after this item
  /// (`right.origin == lastId`) towards the same right origin, the same
  /// deleted state and mergeable content of the same kind (string, any,
  /// JSON or deleted content). The list adjacency (`left.right === right`)
  /// is verified by the [YStructStore] that owns both items.
  bool canMergeWith(YItem right) =>
      id.client == right.id.client &&
      id.clock + length == right.id.clock &&
      right.origin == lastId &&
      rightOrigin == right.rightOrigin &&
      isDeleted == right.isDeleted &&
      _mergedContent(content, right.content, dryRun: true) != null;

  /// Content of a merged item, `null` when [a] and [b] cannot be merged
  /// (Yjs `content.mergeWith`). Lists are never mutated in place: the
  /// materialized shared types may hold the same list instances.
  static Object? _mergedContent(Object? a, Object? b, {bool dryRun = false}) {
    if (a is String && b is String) return dryRun ? a : '$a$b';
    if (a is YDeletedContent && b is YDeletedContent) {
      return dryRun ? a : YDeletedContent(a.length + b.length);
    }
    if (a is YJsonContent && b is YJsonContent) {
      return dryRun
          ? a
          : YJsonContent.fromEncoded([...a.encoded, ...b.encoded]);
    }
    if (a is List && b is List && a is! YJsonContent && b is! YJsonContent) {
      return dryRun ? a : <dynamic>[...a, ...b];
    }
    return null;
  }

  /// Yjs `Item.mergeWith`: appends [right] to this item when
  /// [canMergeWith] holds. The caller is responsible for the list adjacency
  /// check and for removing [right] from the store.
  @override
  bool mergeWith(YStruct right) {
    if (right is! YItem || !canMergeWith(right)) return false;
    content = _mergedContent(content, right.content);
    length += right.length;
    if (right.keep) keep = true;
    return true;
  }

  @override
  YItem copyWith({required YId id, required int length}) =>
      YItem(id, length, content,
          isDeleted: isDeleted,
          origin: origin,
          rightOrigin: rightOrigin,
          parent: parent,
          parentSub: parentSub);
}

class YStructStore {
  final Map<int, List<YStruct>> clients = {};
  final YIdSet skips = YIdSet();
  final Map<int, List<YStruct>> pending = {};

  /// Delete ranges received before their corresponding structs.
  final YIdSet pendingDeletes = YIdSet();

  /// Invoked after a live item holding a shared type ([YTypeContent]) is
  /// deleted, so the owner can delete the type's children as Yjs
  /// `ContentType.delete` does.
  void Function(YId typeItem)? onTypeItemDeleted;

  /// Maps deleted item IDs to their redone replacement IDs (Yjs `Item.redone`),
  /// allowing relative positions to follow items across collaborative undo/redo.
  final Map<YId, YId> redone = {};

  /// Deletions performed during the current document transaction (Yjs
  /// `transaction.deleteSet`). `null` outside of a transaction.
  YIdSet? transactionDeletes;

  void _trackDeletion(YStruct struct, int offset, int length) {
    if (struct is YItem && !struct.deleted) {
      transactionDeletes?.add(
          struct.id.client, struct.id.clock + offset, length);
    }
  }

  YIdSet get deleteSet {
    final result = YIdSet();
    for (final entry in clients.entries) {
      for (final struct in entry.value) {
        if (struct.deleted)
          result.add(entry.key, struct.id.clock, struct.length);
      }
    }
    for (final entry in pendingDeletes.clients.entries) {
      for (final range in entry.value) {
        result.add(entry.key, range.clock, range.length);
      }
    }
    return result;
  }

  void add(YStruct struct) {
    // Like Yjs `ContentDeleted.integrate`: an item integrated as deleted is
    // part of the transaction's delete set.
    if (struct is YItem && struct.deleted) {
      transactionDeletes?.add(struct.id.client, struct.id.clock, struct.length);
    }
    final structs = clients.putIfAbsent(struct.id.client, () => []);
    if (structs.isEmpty ||
        structs.last.id.clock + structs.last.length == struct.id.clock) {
      structs.add(struct);
      return;
    }

    final index = _findIndex(structs, struct.id.clock);
    if (index < 0) throw StateError('StructStore gap before ${struct.id}');
    final existing = structs[index];
    if (existing.id.clock > struct.id.clock ||
        struct.id.clock + struct.length > existing.id.clock + existing.length) {
      throw StateError('StructStore overlap at ${struct.id}');
    }
    final before = struct.id.clock - existing.id.clock;
    final after =
        existing.id.clock + existing.length - (struct.id.clock + struct.length);
    final replacement = <YStruct>[
      if (before > 0) _sliceStruct(existing, 0, before),
      struct,
      if (after > 0)
        _sliceStruct(existing,
            struct.id.clock + struct.length - existing.id.clock, after),
    ];
    structs
      ..removeAt(index)
      ..insertAll(index, replacement);
    skips.remove(struct.id.client, struct.id.clock, struct.length);
  }

  /// Integrates a remote struct when its causal predecessor is available;
  /// otherwise retains it until a later update fills the clock gap.
  List<YStruct> addOrPend(YStruct struct) {
    final existing = getIndex(struct.id);
    if (existing.index >= 0) {
      final value = existing.structs[existing.index];
      final existingEnd = value.id.clock + value.length;
      final incomingEnd = struct.id.clock + struct.length;
      if (incomingEnd <= existingEnd) {
        if (struct.id == value.id &&
            incomingEnd == existingEnd &&
            value is! YGC &&
            struct is! YGC &&
            !_equivalent(value, struct)) {
          if (value is YItem &&
              struct is YItem &&
              _equivalentIgnoringDeleted(value, struct)) {
            if (struct.deleted && !value.deleted) {
              _trackDeletion(value, 0, value.length);
              value.delete();
              return [value];
            }
            if (value.deleted && !struct.deleted) {
              return const [];
            }
          }
          throw StateError('Conflicting struct payload at ${struct.id}');
        }
        // A shorter prefix is already represented by the integrated struct;
        // its DeleteSet is applied separately below.
        return const [];
      }
      if (struct.id.clock >= value.id.clock) {
        final offset = existingEnd - struct.id.clock;
        return addOrPend(
            _sliceStruct(struct, offset, incomingEnd - existingEnd));
      }
      throw StateError('Conflicting struct at ${struct.id}');
    }
    if (getClock(struct.id.client) < struct.id.clock ||
        _missingDependency(struct) != null) {
      // Like Yjs `getMissing`: a struct is only integrated once its own
      // client clock is contiguous and every causal reference (origin,
      // rightOrigin, parent item) is known locally.
      final queue = pending.putIfAbsent(struct.id.client, () => []);
      if (queue.any((value) => value.id == struct.id)) return const [];
      queue.add(struct);
      queue.sort((a, b) => a.id.clock.compareTo(b.id.clock));
      return const [];
    }
    if (getClock(struct.id.client) > struct.id.clock) {
      throw StateError('Overlapping struct at ${struct.id}');
    }
    final added = <YStruct>[struct];
    if (struct is YItem) splitAtOrigins(struct);
    add(struct);
    _trackGc(struct);
    added.addAll(_drainPending());
    return added;
  }

  /// Yjs `getItemCleanEnd(origin)` / `getItemCleanStart(rightOrigin)` on
  /// integration: the structs holding the origins of [item] are split so that
  /// the left origin ends and the right origin starts a struct. The right
  /// halves are remembered in [mergeStructs]; they are merged back at the end
  /// of the transaction unless an item ends up between them.
  void splitAtOrigins(YItem item) {
    final origin = item.origin;
    if (origin != null) _splitForIntegration(origin.client, origin.clock + 1);
    final rightOrigin = item.rightOrigin;
    if (rightOrigin != null) {
      _splitForIntegration(rightOrigin.client, rightOrigin.clock);
    }
  }

  void _splitForIntegration(int client, int clock) {
    final structs = clients[client];
    if (structs == null) return;
    final index = _findIndex(structs, clock);
    if (index < 0) return;
    final struct = structs[index];
    final offset = clock - struct.id.clock;
    if (offset <= 0 || struct is! YItem) return;
    final right = _sliceStruct(struct, offset, struct.length - offset);
    structs.replaceRange(
        index, index + 1, [_sliceStruct(struct, 0, offset), right]);
    mergeStructs.add(right);
  }

  /// Like Yjs `GC.integrate`: an integrated GC struct is part of the
  /// transaction's delete set.
  void _trackGc(YStruct struct) {
    if (struct is YGC) {
      transactionDeletes?.add(struct.id.client, struct.id.clock, struct.length);
    }
  }

  /// First causal reference of [struct] that is not yet in this store.
  YId? _missingDependency(YStruct struct) {
    if (struct is! YItem) return null;
    bool missing(YId? dep) =>
        dep != null &&
        dep.client != struct.id.client &&
        dep.clock >= getClock(dep.client);
    if (missing(struct.origin)) return struct.origin;
    if (missing(struct.rightOrigin)) return struct.rightOrigin;
    final parent = struct.parent;
    if (parent is YId && missing(parent)) return parent;
    return null;
  }

  /// Integrates pending structs whose clock gap and causal references are
  /// now satisfied, repeating until no queue makes progress.
  List<YStruct> _drainPending() {
    final added = <YStruct>[];
    var progressed = true;
    while (progressed && pending.isNotEmpty) {
      progressed = false;
      for (final client in pending.keys.toList()) {
        final queue = pending[client]!;
        while (queue.isNotEmpty) {
          final next = queue.first;
          final clock = getClock(client);
          final nextEnd = next.id.clock + next.length;
          if (nextEnd <= clock) {
            // Already integrated through another update.
            queue.removeAt(0);
            continue;
          }
          if (next.id.clock > clock || _missingDependency(next) != null) {
            break;
          }
          queue.removeAt(0);
          final integrated = next.id.clock < clock
              ? _sliceStruct(next, clock - next.id.clock, nextEnd - clock)
              : next;
          if (integrated is YItem) splitAtOrigins(integrated);
          add(integrated);
          _trackGc(integrated);
          added.add(integrated);
          progressed = true;
        }
        if (queue.isEmpty) pending.remove(client);
      }
    }
    return added;
  }

  /// Marks an arbitrary clock range as deleted, fragmenting the containing
  /// struct when the range only covers part of an item.
  void deleteRange(YId id, int length) {
    if (length <= 0) return;
    var clock = id.clock;
    var remaining = length;
    while (remaining > 0) {
      final entry = getIndex(YId(id.client, clock));
      if (entry.index < 0) throw StateError('Unknown clock $clock');
      final current = entry.structs[entry.index];
      final offset = clock - current.id.clock;
      final take = remaining.clamp(1, current.length - offset);
      final before = offset;
      final after = current.length - offset - take;
      final deletedType = current is YItem &&
              !current.deleted &&
              current.content is YTypeContent
          ? current.id
          : null;
      _trackDeletion(current, offset, take);
      final replacement = <YStruct>[
        if (before > 0) _sliceStruct(current, 0, before),
        _deletedSlice(current, offset, take),
        if (after > 0) _sliceStruct(current, offset + take, after),
      ];
      entry.structs
        ..removeAt(entry.index)
        ..insertAll(entry.index, replacement);
      clock += take;
      remaining -= take;
      if (deletedType != null) onTypeItemDeleted?.call(deletedType);
    }
  }

  static YStruct _deletedSlice(YStruct struct, int offset, int length) {
    if (struct is YGC)
      return YGC(YId(struct.id.client, struct.id.clock + offset), length);
    if (struct is YItem) {
      final sliced = _sliceStruct(struct, offset, length) as YItem;
      sliced.isDeleted = true;
      return sliced;
    }
    return YGC(YId(struct.id.client, struct.id.clock + offset), length);
  }

  static YStruct _sliceStruct(YStruct struct, int offset, int length) {
    final id = YId(struct.id.client, struct.id.clock + offset);
    if (struct is YGC) return YGC(id, length);
    if (struct is YSkip) return YSkip(id, length);
    if (struct is YItem) {
      final dynamic content;
      if (offset == 0 && length == struct.length) {
        content = switch (struct.content) {
          String value => value,
          YJsonContent value => value,
          List value => List<dynamic>.of(value),
          YBinaryContent value => YBinaryContent(List<int>.of(value.bytes)),
          YDeletedContent() => YDeletedContent(length),
          YEmbedContent() ||
          YFormatContent() ||
          YTypeContent() ||
          YDocContent() =>
            struct.content,
          _ => throw StateError('Cannot split ${struct.content.runtimeType}'),
        };
      } else {
        content = switch (struct.content) {
          String value =>
            sliceStringSplittingSurrogates(value, offset, offset + length),
          YJsonContent value => value.sublist(offset, offset + length),
          List value => value.sublist(offset, offset + length),
          YBinaryContent value =>
            YBinaryContent(value.bytes.sublist(offset, offset + length)),
          YDeletedContent() => YDeletedContent(length),
          _ => throw StateError('Cannot split ${struct.content.runtimeType}'),
        };
      }
      // Yjs `splitItem`: the right part's origin is the last id of the left
      // part, so a sliced tail integrates directly after its own prefix.
      return YItem(id, length, content,
          isDeleted: struct.isDeleted,
          origin: offset > 0 ? YId(id.client, id.clock - 1) : struct.origin,
          rightOrigin: struct.rightOrigin,
          parent: struct.parent,
          parentSub: struct.parentSub)
        ..keep = struct.keep;
    }
    throw StateError('Cannot split ${struct.runtimeType}');
  }

  static bool _equivalent(YStruct left, YStruct right) {
    if (left.runtimeType != right.runtimeType || left.length != right.length)
      return false;
    if (left is YGC && right is YGC || left is YSkip && right is YSkip) {
      return true;
    }
    if (left is YItem && right is YItem) {
      return left.isDeleted == right.isDeleted &&
          _equivalentIgnoringDeleted(left, right);
    }
    return false;
  }

  /// Duplicate-delivery check. Only the payload identifies a struct: the
  /// origin of a split tail and the implicit parent of an item that carries
  /// an origin legitimately differ between encoders (Yjs skips duplicates
  /// without comparing them at all). Deleted content (ContentDeleted) is
  /// compatible with any payload of the same length.
  static bool _equivalentIgnoringDeleted(YItem left, YItem right) =>
      (left.content is YDeletedContent ||
          right.content is YDeletedContent ||
          _deepEqual(left.content, right.content));

  static bool _deepEqual(dynamic left, dynamic right) {
    if (left is List && right is List) {
      return left.length == right.length &&
          List.generate(left.length, (i) => _deepEqual(left[i], right[i]))
              .every((value) => value);
    }
    if (left is Map && right is Map) {
      return left.length == right.length &&
          left.entries.every((e) =>
              right.containsKey(e.key) && _deepEqual(e.value, right[e.key]));
    }
    if (left is YDeletedContent && right is YDeletedContent)
      return left.length == right.length;
    if (left is YBinaryContent && right is YBinaryContent)
      return _deepEqual(left.bytes, right.bytes);
    if (left is YEmbedContent && right is YEmbedContent)
      return _deepEqual(left.value, right.value);
    if (left is YFormatContent && right is YFormatContent)
      return left.key == right.key && _deepEqual(left.value, right.value);
    if (left is YTypeContent && right is YTypeContent) return left == right;
    if (left is YDocContent && right is YDocContent)
      return left.guid == right.guid && _deepEqual(left.options, right.options);
    return left == right;
  }

  /// Slices a struct for state-vector diff encoding.
  static YStruct sliceForCodec(YStruct struct, int offset, int length) =>
      _sliceStruct(struct, offset, length);

  YStruct get(YId id) {
    final structs = clients[id.client];
    if (structs == null) throw StateError('Unknown client ${id.client}');
    final index = _findIndex(structs, id.clock);
    if (index < 0) throw StateError('Unknown clock ${id.clock}');
    return structs[index];
  }

  int getClock(int client) {
    final structs = clients[client];
    if (structs == null || structs.isEmpty) return 0;
    final last = structs.last;
    return last.id.clock + last.length;
  }

  ({List<YStruct> structs, int index}) getIndex(YId id) {
    final structs = clients[id.client] ?? const <YStruct>[];
    return (structs: structs, index: _findIndex(structs, id.clock));
  }

  YStateVector get stateVector {
    final vector = YStateVector();
    for (final entry in clients.entries) {
      if (entry.value.isNotEmpty)
        vector[entry.key] = entry.value.last.id.clock + entry.value.last.length;
    }
    for (final entry in skips.clients.entries) {
      final ranges = entry.value;
      if (ranges.isNotEmpty) vector[entry.key] = ranges.first.clock;
    }
    return vector;
  }

  void checkIntegrity() {
    for (final structs in clients.values) {
      for (var i = 1; i < structs.length; i++) {
        if (structs[i - 1].id.clock + structs[i - 1].length !=
            structs[i].id.clock) {
          throw StateError('StructStore failed integrity check');
        }
      }
    }
  }

  /// Splits the struct of [client] that contains [clock] so that a struct
  /// starts exactly at [clock] (Yjs `getItemCleanStart` / `splitStruct`).
  void _splitAt(int client, int clock) {
    final structs = clients[client];
    if (structs == null) return;
    final index = _findIndex(structs, clock);
    if (index < 0) return;
    final struct = structs[index];
    final offset = clock - struct.id.clock;
    if (offset <= 0) return;
    if (struct is! YItem && struct is! YGC) return;
    structs.replaceRange(index, index + 1, [
      _sliceStruct(struct, 0, offset),
      _sliceStruct(struct, offset, struct.length - offset),
    ]);
  }

  // -------------------------------------------------------------------------
  // Garbage collection and struct merging (Yjs `transaction-helpers.js`).

  /// Yjs `left.right === right`: whether [right] directly follows [left] in
  /// the item list of their parent type. Set by the owning [YDoc]; without
  /// it items are never merged (GC structs still are).
  bool Function(YItem left, YItem right)? itemsAdjacent;

  /// Yjs `ContentType.gc`: the structs of every child item of the shared
  /// type held by the (deleted) item [typeItem]. Set by the owning [YDoc].
  Iterable<(YId, int)> Function(YItem typeItem)? typeChildRanges;

  /// Yjs `transaction._mergeStructs`: structs replaced during the current
  /// transaction (e.g. by a [YGC]) that should be merged with their
  /// neighbours when the transaction is cleaned up.
  final List<YStruct> mergeStructs = [];

  bool _isRedone(YStruct struct) {
    if (redone.isEmpty) return false;
    for (var i = 0; i < struct.length; i++) {
      if (redone.containsKey(YId(struct.id.client, struct.id.clock + i))) {
        return true;
      }
    }
    return false;
  }

  bool _tryMergePair(YStruct left, YStruct right) {
    if (left.deleted != right.deleted ||
        left.runtimeType != right.runtimeType ||
        left.id.client != right.id.client ||
        left.id.clock + left.length != right.id.clock) {
      return false;
    }
    if (left is YItem && right is YItem) {
      if (!left.canMergeWith(right) || _isRedone(left) || _isRedone(right)) {
        return false;
      }
      final adjacent = itemsAdjacent;
      if (adjacent == null || !adjacent(left, right)) return false;
    }
    return left.mergeWith(right);
  }

  /// Yjs `tryToMergeWithLefts`: merges `structs[pos]` into its left
  /// neighbours as far as possible and returns the number of merged structs
  /// (removed from [structs]).
  int tryToMergeWithLefts(List<YStruct> structs, int pos) {
    var i = pos;
    while (i > 0 && _tryMergePair(structs[i - 1], structs[i])) {
      i--;
    }
    final merged = pos - i;
    if (merged > 0) structs.removeRange(pos + 1 - merged, pos + 1);
    return merged;
  }

  /// Index of the last struct of [structs] that starts at or before [clock]
  /// (`-1` when [clock] precedes every struct).
  static int _lastIndexAtOrBefore(List<YStruct> structs, int clock) {
    var low = 0;
    var high = structs.length - 1;
    var result = -1;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      if (structs[mid].id.clock <= clock) {
        result = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return result;
  }

  /// Yjs `tryMerge(ds, store)`: tries to merge the (deleted / collected)
  /// structs referenced by [ds] with their left neighbours.
  void tryMerge(YIdSet ds) {
    for (final entry in ds.clients.entries) {
      final structs = clients[entry.key];
      if (structs == null || structs.isEmpty) continue;
      final ranges = entry.value;
      for (var di = ranges.length - 1; di >= 0; di--) {
        final range = ranges[di];
        final lastIndex = _lastIndexAtOrBefore(structs, range.end - 1);
        if (lastIndex < 0) continue;
        var si = lastIndex + 1 < structs.length ? lastIndex + 1 : lastIndex;
        while (si > 0 && structs[si].id.clock >= range.clock) {
          si -= 1 + tryToMergeWithLefts(structs, si);
        }
      }
    }
  }

  /// Yjs `tryToMergeWithLefts` over every struct of [client] from the one
  /// containing [fromClock] to the end (structs inserted by a transaction).
  void mergeInsertedStructs(int client, int fromClock) {
    final structs = clients[client];
    if (structs == null || structs.length < 2) return;
    final first = _lastIndexAtOrBefore(structs, fromClock);
    final firstChangePos = first < 1 ? 1 : first;
    for (var i = structs.length - 1; i >= firstChangePos;) {
      i -= 1 + tryToMergeWithLefts(structs, i);
    }
  }

  /// Merges the structs collected in [mergeStructs] with their neighbours
  /// and clears the list (Yjs `cleanupTransactions`).
  void mergeReplacedStructs() {
    for (var i = mergeStructs.length - 1; i >= 0; i--) {
      final id = mergeStructs[i].id;
      final structs = clients[id.client];
      if (structs == null) continue;
      final pos = _findIndex(structs, id.clock);
      if (pos < 0) continue;
      if (pos + 1 < structs.length &&
          tryToMergeWithLefts(structs, pos + 1) > 1) {
        continue;
      }
      if (pos > 0) tryToMergeWithLefts(structs, pos);
    }
    mergeStructs.clear();
  }

  /// Yjs `replaceStruct`: replaces [struct] by [replacement] (same id and
  /// length) and remembers it for merging.
  void replaceStruct(YStruct struct, YStruct replacement) {
    final structs = clients[struct.id.client];
    if (structs == null) return;
    final index = _findIndex(structs, struct.id.clock);
    if (index < 0) return;
    structs[index] = replacement;
    mergeStructs.add(replacement);
  }

  /// Yjs `Item.gc(tr, parentGCd)`: drops the content of the deleted [item]
  /// (children of a shared type are replaced by [YGC] structs). With
  /// [parentGCd] the item itself becomes a [YGC] struct.
  void gcItem(YItem item, bool parentGCd) {
    if (item.content is YTypeContent) {
      final ranges = typeChildRanges?.call(item) ?? const <(YId, int)>[];
      for (final (start, length) in ranges) {
        _gcChildRange(start, length);
      }
    }
    if (parentGCd) {
      if (!item.deleted) _trackDeletion(item, 0, item.length);
      replaceStruct(item, YGC(item.id, item.length));
    } else if (item.content is! YDeletedContent) {
      item.content = YDeletedContent(item.length);
    }
  }

  void _gcChildRange(YId start, int length) {
    final structs = clients[start.client];
    if (structs == null) return;
    final end = start.clock + length;
    var index = _findIndex(structs, start.clock);
    if (index < 0) return;
    for (; index < structs.length; index++) {
      final struct = structs[index];
      if (struct.id.clock >= end) break;
      if (struct is YItem) gcItem(struct, true);
    }
  }

  /// Yjs `tryGcDeleteSet`: collects every deleted, non-[YItem.keep] item
  /// referenced by [ds] that [gcFilter] accepts.
  void tryGcDeleteSet(YIdSet ds, bool Function(YItem item) gcFilter) {
    for (final entry in ds.clients.entries) {
      final structs = clients[entry.key];
      if (structs == null || structs.isEmpty) continue;
      final ranges = entry.value;
      for (var di = ranges.length - 1; di >= 0; di--) {
        final range = ranges[di];
        var si = _lastIndexAtOrBefore(structs, range.clock);
        if (si < 0) si = 0;
        for (; si < structs.length; si++) {
          final struct = structs[si];
          if (struct.id.clock >= range.end) break;
          if (struct.id.clock + struct.length <= range.clock) continue;
          if (struct is YItem &&
              struct.deleted &&
              !struct.keep &&
              gcFilter(struct)) {
            gcItem(struct, false);
          }
        }
      }
    }
  }

  /// Yjs `tryGc(tr, idset, gcFilter)`.
  void tryGc(YIdSet ids, bool Function(YItem item) gcFilter) {
    tryGcDeleteSet(ids, gcFilter);
    tryMerge(ids);
  }

  /// Yjs `gcIdSet` (store part): splits structs exactly at the boundaries of
  /// [ids] and collects the deleted content they reference ([tryGc]).
  void gcIdSet(YIdSet ids, bool Function(YItem item) gcFilter) {
    for (final entry in ids.clients.entries) {
      for (final range in entry.value) {
        _splitAt(entry.key, range.clock);
        _splitAt(entry.key, range.end);
      }
    }
    tryGc(ids, gcFilter);
  }

  int _findIndex(List<YStruct> structs, int clock) {
    var low = 0;
    var high = structs.length - 1;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      final value = structs[mid];
      if (clock < value.id.clock) {
        high = mid - 1;
      } else if (clock >= value.id.clock + value.length) {
        low = mid + 1;
      } else {
        return mid;
      }
    }
    return -1;
  }
}

/// `value.substring(start, end)`, but a surrogate pair cut by either
/// boundary is replaced by U+FFFD on that side, like Yjs
/// `ContentString.splice` (lone surrogates cannot be UTF-8 encoded, so every
/// peer must agree on the replacement).
String sliceStringSplittingSurrogates(String value, int start, int end) {
  var result = value.substring(start, end);
  if (result.isEmpty) return result;
  bool isHigh(int c) => c >= 0xD800 && c <= 0xDBFF;
  bool isLow(int c) => c >= 0xDC00 && c <= 0xDFFF;
  if (start > 0 &&
      isHigh(value.codeUnitAt(start - 1)) &&
      isLow(value.codeUnitAt(start))) {
    result = '\uFFFD${result.substring(1)}';
  }
  if (end < value.length &&
      isHigh(value.codeUnitAt(end - 1)) &&
      isLow(value.codeUnitAt(end))) {
    result = '${result.substring(0, result.length - 1)}\uFFFD';
  }
  return result;
}
