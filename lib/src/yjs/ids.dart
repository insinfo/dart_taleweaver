/// Port of `referencias/yjs-main/src/utils/ids.js` (Yjs v14): [YIdSet],
/// [YIdMap] and the set algebra / binary encoding built on top of them.
library;

import 'dart:convert';

import 'encoding.dart';
import 'id.dart';
import 'structs.dart';

class YIdRange {
  final int clock;
  final int length;
  const YIdRange(this.clock, this.length);
  int get end => clock + length;

  /// Yjs `IdRange.len`.
  int get len => length;

  /// Yjs `IdRange.copyWith`: same kind of range (an [YAttrRange] keeps its
  /// attributes) over another clock interval.
  YIdRange copyWith(int clock, int length) => YIdRange(clock, length);

  @override
  String toString() => 'YIdRange($clock, $length)';
}

class YMaybeIdRange extends YIdRange {
  final bool exists;
  const YMaybeIdRange(super.clock, super.length, this.exists);
}

/// Anything that exposes sorted, merged id ranges per client ([YIdSet] and
/// [YIdMap]). Lets the set algebra mix both kinds like the JS version does.
abstract interface class YIdRangeSource {
  Iterable<int> get clientIds;

  /// Sorted, merged ranges of [client] (`clients.get(client)?.getIds()`).
  List<YIdRange>? rangesOf(int client);
}

/// Encoder half used by [writeIdSet] / [writeIdMap] (Yjs `IdSetEncoderV1|V2`).
abstract interface class YIdSetEncoder {
  YEncoder get restEncoder;
  void resetIdSetCurVal();
  void writeIdSetClock(int clock);
  void writeIdSetLen(int length);
  List<int> toBytes();
}

/// Decoder half used by [readIdSet] / [readIdMap] (Yjs `IdSetDecoderV1|V2`).
abstract interface class YIdSetDecoder {
  YDecoder get restDecoder;
  void resetDsCurVal();
  int readDsClock();
  int readDsLen();
}

/// Yjs `IdSetEncoderV1`: plain var-uint clocks and lengths.
class IdSetEncoderV1 implements YIdSetEncoder {
  @override
  final YEncoder restEncoder = YEncoder();
  @override
  void resetIdSetCurVal() {}
  @override
  void writeIdSetClock(int clock) => restEncoder.writeVarUint(clock);
  @override
  void writeIdSetLen(int length) => restEncoder.writeVarUint(length);
  @override
  List<int> toBytes() => restEncoder.toBytes();
}

/// Yjs `IdSetEncoderV2`: clocks are diff-encoded, lengths are stored `-1`.
class IdSetEncoderV2 implements YIdSetEncoder {
  @override
  final YEncoder restEncoder = YEncoder();
  int _dsCurrVal = 0;
  @override
  void resetIdSetCurVal() => _dsCurrVal = 0;
  @override
  void writeIdSetClock(int clock) {
    final diff = clock - _dsCurrVal;
    _dsCurrVal = clock;
    restEncoder.writeVarUint(diff);
  }

  @override
  void writeIdSetLen(int length) {
    if (length == 0) throw StateError('Unexpected empty id range');
    restEncoder.writeVarUint(length - 1);
    _dsCurrVal += length;
  }

  @override
  List<int> toBytes() => restEncoder.toBytes();
}

/// Yjs `IdSetDecoderV1`.
class IdSetDecoderV1 implements YIdSetDecoder {
  @override
  final YDecoder restDecoder;
  IdSetDecoderV1(Iterable<int> bytes) : restDecoder = YDecoder(bytes);
  IdSetDecoderV1.fromDecoder(this.restDecoder);
  @override
  void resetDsCurVal() {}
  @override
  int readDsClock() => restDecoder.readVarUint();
  @override
  int readDsLen() => restDecoder.readVarUint();
}

/// Yjs `IdSetDecoderV2`.
class IdSetDecoderV2 implements YIdSetDecoder {
  @override
  final YDecoder restDecoder;
  int _dsCurrVal = 0;
  IdSetDecoderV2(Iterable<int> bytes) : restDecoder = YDecoder(bytes);
  IdSetDecoderV2.fromDecoder(this.restDecoder);
  @override
  void resetDsCurVal() => _dsCurrVal = 0;
  @override
  int readDsClock() {
    _dsCurrVal += restDecoder.readVarUint();
    return _dsCurrVal;
  }

  @override
  int readDsLen() {
    final diff = restDecoder.readVarUint() + 1;
    _dsCurrVal += diff;
    return diff;
  }
}

/// Yjs `findIndexInIdRanges`: index of the range containing [clock].
int? findIndexInIdRanges(List<YIdRange> ranges, int clock) {
  var left = 0;
  var right = ranges.length - 1;
  while (left <= right) {
    final mid = (left + right) >> 1;
    final range = ranges[mid];
    if (range.clock <= clock) {
      if (clock < range.clock + range.length) return mid;
      left = mid + 1;
    } else {
      right = mid - 1;
    }
  }
  return null;
}

/// Yjs `findRangeStartInIdRanges`: the first range that contains [clock] or
/// comes after it.
int? findRangeStartInIdRanges(List<YIdRange> ranges, int clock) {
  var left = 0;
  var right = ranges.length - 1;
  while (left <= right) {
    final mid = (left + right) >> 1;
    final range = ranges[mid];
    if (range.clock <= clock) {
      if (clock < range.clock + range.length) return mid;
      left = mid + 1;
    } else {
      right = mid - 1;
    }
  }
  return left < ranges.length ? left : null;
}

int _coveredLength(List<YIdRange>? ranges, int clock, int length) {
  var covered = 0;
  if (ranges == null) return 0;
  final end = clock + length;
  final start = findRangeStartInIdRanges(ranges, clock);
  if (start == null) return 0;
  for (var index = start; index < ranges.length; index++) {
    final r = ranges[index];
    if (r.clock >= end) break;
    final from = r.clock < clock ? clock : r.clock;
    final to = r.end > end ? end : r.end;
    covered += to - from;
  }
  return covered;
}

/// A normalized set of client-clock intervals used by Yjs updates and delete
/// sets (Yjs `IdSet`). Ranges are kept sorted and merged at all times, so
/// [clients] always holds what `getIds()` returns in Yjs.
class YIdSet implements YIdRangeSource {
  final Map<int, List<YIdRange>> clients = {};

  bool get isEmpty => clients.values.every((ranges) => ranges.isEmpty);

  @override
  Iterable<int> get clientIds => clients.keys;

  @override
  List<YIdRange>? rangesOf(int client) => clients[client];

  void forEach(void Function(YIdRange range, int client) f) {
    for (final entry in clients.entries.toList()) {
      for (final range in List<YIdRange>.of(entry.value)) {
        f(range, entry.key);
      }
    }
  }

  void add(int client, int clock, int length) {
    if (length <= 0) return;
    final ranges = clients.putIfAbsent(client, () => []);
    if (ranges.isEmpty || clock > ranges.last.end) {
      ranges.add(YIdRange(clock, length));
      return;
    }
    final last = ranges.last;
    if (clock >= last.clock) {
      final end = clock + length;
      if (end > last.end) {
        ranges[ranges.length - 1] = YIdRange(last.clock, end - last.clock);
      }
      return;
    }
    ranges.add(YIdRange(clock, length));
    _normalize(ranges);
  }

  void remove(int client, int clock, int length) {
    if (length <= 0) return;
    final ranges = clients[client];
    if (ranges == null) return;
    final end = clock + length;
    final result = <YIdRange>[];
    for (final range in ranges) {
      if (range.end <= clock || range.clock >= end) {
        result.add(range);
        continue;
      }
      if (range.clock < clock) {
        result.add(YIdRange(range.clock, clock - range.clock));
      }
      if (range.end > end) {
        result.add(YIdRange(end, range.end - end));
      }
    }
    if (result.isEmpty) {
      clients.remove(client);
    } else {
      clients[client] = result;
    }
  }

  /// Yjs `IdSet.delete`.
  void delete(int client, int clock, int length) =>
      remove(client, clock, length);

  bool has(int client, int clock) {
    final ranges = clients[client];
    return ranges != null && findIndexInIdRanges(ranges, clock) != null;
  }

  bool hasId(YId id) => has(id.client, id.clock);

  /// Whether any id in `[clock, clock+length)` of [client] is in this set.
  bool intersects(int client, int clock, int length) {
    if (length <= 0) return false;
    final ranges = clients[client];
    if (ranges == null) return false;
    final index = findRangeStartInIdRanges(ranges, clock);
    return index != null && ranges[index].clock < clock + length;
  }

  /// Whether the entire range `[clock, clock+length)` of [client] is in
  /// this set.
  bool covers(int client, int clock, int length) {
    if (length < 0) return false;
    final ranges = clients[client];
    if (ranges == null) return false;
    final index = findIndexInIdRanges(ranges, clock);
    return index != null && clock + length <= ranges[index].end;
  }

  /// Number of ids of `[clock, clock+length)` of [client] in this set.
  int coveredLength(int client, int clock, int length) {
    if (length <= 0) return 0;
    return _coveredLength(clients[client], clock, length);
  }

  /// Slices of `[clock, clock+length)` that exist / don't exist in this set.
  List<YMaybeIdRange> slice(int client, int clock, int length) {
    if (length <= 0) return const [];
    final end = clock + length;
    final result = <YMaybeIdRange>[];
    final ranges = clients[client];
    var cursor = clock;
    if (ranges != null) {
      final start = findRangeStartInIdRanges(ranges, clock);
      if (start != null) {
        for (var index = start; index < ranges.length; index++) {
          final range = ranges[index];
          if (range.clock >= end) break;
          final from = range.clock < clock ? clock : range.clock;
          if (from > cursor) {
            result.add(YMaybeIdRange(cursor, from - cursor, false));
          }
          final to = range.end > end ? end : range.end;
          if (to > from) {
            result.add(YMaybeIdRange(from, to - from, true));
            cursor = to;
          }
        }
      }
    }
    if (cursor < end) result.add(YMaybeIdRange(cursor, end - cursor, false));
    return result;
  }

  YIdSet copy() {
    final result = YIdSet();
    for (final entry in clients.entries) {
      result.clients[entry.key] = List<YIdRange>.of(entry.value);
    }
    return result;
  }

  @override
  bool operator ==(Object other) {
    if (other is! YIdSet || clients.length != other.clients.length) {
      return false;
    }
    for (final entry in clients.entries) {
      final theirs = other.clients[entry.key];
      if (theirs == null || entry.value.length != theirs.length) return false;
      for (var i = 0; i < entry.value.length; i++) {
        if (entry.value[i].clock != theirs[i].clock ||
            entry.value[i].length != theirs[i].length) {
          return false;
        }
      }
    }
    return true;
  }

  @override
  int get hashCode =>
      clients.entries.fold(0, (hash, entry) => hash ^ entry.key);

  @override
  String toString() {
    final keys = clients.keys.toList()..sort();
    return 'YIdSet(${keys.map((c) => '$c:${clients[c]!.map((r) => '[${r.clock},${r.length}]').join()}').join(' ')})';
  }

  static void _normalize(List<YIdRange> ranges) {
    ranges.sort((a, b) => a.clock.compareTo(b.clock));
    final merged = <YIdRange>[];
    for (final range in ranges) {
      if (range.length <= 0) continue;
      if (merged.isEmpty || range.clock > merged.last.end) {
        merged.add(range);
      } else if (range.end > merged.last.end) {
        final last = merged.removeLast();
        merged.add(YIdRange(last.clock, range.end - last.clock));
      }
    }
    ranges
      ..clear()
      ..addAll(merged);
  }

  /// Builds a normalized range list from arbitrary (unsorted, overlapping)
  /// ranges.
  static List<YIdRange> normalizedRanges(Iterable<YIdRange> ranges) {
    final list = <YIdRange>[
      for (final r in ranges)
        if (r is YMaybeIdRange || r is YAttrRange)
          YIdRange(r.clock, r.length)
        else
          r
    ];
    _normalize(list);
    return list;
  }
}

YIdSet createIdSet() => YIdSet();

/// Yjs `equalIdSets`.
bool equalIdSets(YIdSet a, YIdSet b) => a == b;

/// Yjs `mergeIdSets`: a fresh set with all ranges of [idSets].
YIdSet mergeIdSets(List<YIdSet> idSets) {
  final merged = YIdSet();
  for (var i = 0; i < idSets.length; i++) {
    for (final entry in idSets[i].clients.entries) {
      if (merged.clients.containsKey(entry.key)) continue;
      final ranges = <YIdRange>[...entry.value];
      for (var j = i + 1; j < idSets.length; j++) {
        final next = idSets[j].clients[entry.key];
        if (next != null) ranges.addAll(next);
      }
      final normalized = YIdSet.normalizedRanges(ranges);
      if (normalized.isNotEmpty) merged.clients[entry.key] = normalized;
    }
  }
  return merged;
}

/// Yjs `insertIntoIdSet`: adds all ranges of [src] (an id set or id map) to
/// [dest].
void insertIntoIdSet(YIdSet dest, YIdRangeSource src) {
  for (final client in src.clientIds.toList()) {
    final ranges = src.rangesOf(client);
    if (ranges == null || ranges.isEmpty) continue;
    final target = dest.clients[client];
    if (target == null) {
      dest.clients[client] = YIdSet.normalizedRanges(ranges);
    } else {
      dest.clients[client] = YIdSet.normalizedRanges([...target, ...ranges]);
    }
  }
}

/// Generic port of Yjs `_diffSet` over one client's sorted ranges.
List<R> diffRanges<R extends YIdRange>(
    List<R> setRanges, List<YIdRange>? excludedRanges) {
  if (excludedRanges == null) return List<R>.of(setRanges);
  final res = <R>[];
  var i = 0;
  var j = 0;
  R? curr = setRanges.isEmpty ? null : setRanges[0];
  R? at(int index) => index < setRanges.length ? setRanges[index] : null;
  while (i < setRanges.length && j < excludedRanges.length) {
    final c = curr!;
    final e = excludedRanges[j];
    if (c.clock + c.length <= e.clock) {
      // no overlapping, use next range item
      if (c.length > 0) res.add(c);
      curr = at(++i);
    } else if (e.clock + e.length <= c.clock) {
      // no overlapping, use next excluded item
      j++;
    } else if (e.clock <= c.clock) {
      // exclude laps into range
      final newClock = e.clock + e.length;
      final newLen = c.clock + c.length - newClock;
      if (newLen > 0) {
        curr = c.copyWith(newClock, newLen) as R;
        j++;
      } else {
        // this item is completely overwritten
        curr = at(++i);
      }
    } else {
      // c.clock < e.clock - range laps into exclude => adjust len
      final nextLen = e.clock - c.clock;
      res.add(c.copyWith(c.clock, nextLen) as R);
      final remaining = c.length - e.length - nextLen;
      curr = c.copyWith(
          c.clock + e.length + nextLen, remaining > 0 ? remaining : 0) as R;
      if (curr.length == 0) {
        curr = at(++i);
      } else {
        j++;
      }
    }
  }
  if (curr != null) res.add(curr);
  i++;
  while (i < setRanges.length) {
    res.add(setRanges[i++]);
  }
  return res;
}

/// Generic port of Yjs `_intersectSets` over one client's sorted ranges.
List<YIdRange> intersectRanges(List<YIdRange> aRanges, List<YIdRange> bRanges,
    YIdRange Function(YIdRange a, YIdRange b, int clock, int length) build) {
  final res = <YIdRange>[];
  for (var a = 0, b = 0; a < aRanges.length && b < bRanges.length;) {
    final aRange = aRanges[a];
    final bRange = bRanges[b];
    final clock = aRange.clock > bRange.clock ? aRange.clock : bRange.clock;
    final aLen = aRange.length - (clock - aRange.clock);
    final bLen = bRange.length - (clock - bRange.clock);
    final len = aLen < bLen ? aLen : bLen;
    if (len > 0) res.add(build(aRange, bRange, clock, len));
    if (aRange.clock + aRange.length < bRange.clock + bRange.length) {
      a++;
    } else {
      b++;
    }
  }
  return res;
}

/// Yjs `diffIdSet`: a fresh set with all ranges of [set] that are not in
/// [exclude].
YIdSet diffIdSet(YIdSet set, YIdRangeSource exclude) {
  final res = YIdSet();
  for (final entry in set.clients.entries) {
    final ranges =
        diffRanges<YIdRange>(entry.value, exclude.rangesOf(entry.key));
    if (ranges.isNotEmpty) res.clients[entry.key] = ranges;
  }
  return res;
}

/// Yjs `intersectSets` (for an [YIdSet] on the left side).
YIdSet intersectSets(YIdSet setA, YIdRangeSource setB) {
  final res = YIdSet();
  for (final entry in setA.clients.entries) {
    final bRanges = setB.rangesOf(entry.key);
    if (bRanges == null) continue;
    final ranges = intersectRanges(
        entry.value, bRanges, (_, __, clock, len) => YIdRange(clock, len));
    if (ranges.isNotEmpty) res.clients[entry.key] = ranges;
  }
  return res;
}

/// Yjs `createDeleteSetFromStructStore`.
YIdSet createDeleteSetFromStructStore(YStructStore store) {
  final ds = YIdSet();
  for (final entry in store.clients.entries) {
    for (final struct in entry.value) {
      if (struct is YSkip) continue;
      if (struct.deleted) {
        ds.add(entry.key, struct.id.clock, struct.length);
      }
    }
  }
  return ds;
}

/// Yjs `createInsertSetFromStructStore`. With [filterDeleted] the deleted
/// content is left out (the currently visible content).
YIdSet createInsertSetFromStructStore(YStructStore store, bool filterDeleted) {
  final ids = YIdSet();
  for (final entry in store.clients.entries) {
    for (final struct in entry.value) {
      if (struct is YSkip) continue;
      if (filterDeleted && struct.deleted) continue;
      ids.add(entry.key, struct.id.clock, struct.length);
    }
  }
  return ids;
}

/// Yjs `writeIdSet`: clients in descending order.
void writeIdSet(YIdSetEncoder encoder, YIdSet idSet) {
  final entries = idSet.clients.entries.toList()
    ..sort((a, b) => b.key.compareTo(a.key));
  encoder.restEncoder.writeVarUint(entries.length);
  for (final entry in entries) {
    encoder.resetIdSetCurVal();
    encoder.restEncoder
      ..writeVarUint(entry.key)
      ..writeVarUint(entry.value.length);
    for (final range in entry.value) {
      encoder.writeIdSetClock(range.clock);
      encoder.writeIdSetLen(range.length);
    }
  }
}

/// Yjs `readIdSet`.
YIdSet readIdSet(YIdSetDecoder decoder) {
  final ds = YIdSet();
  final numClients = decoder.restDecoder.readVarUint();
  for (var i = 0; i < numClients; i++) {
    decoder.resetDsCurVal();
    final client = decoder.restDecoder.readVarUint();
    final numberOfDeletes = decoder.restDecoder.readVarUint();
    for (var j = 0; j < numberOfDeletes; j++) {
      ds.add(client, decoder.readDsClock(), decoder.readDsLen());
    }
  }
  return ds;
}

/// Yjs `encodeIdSet` (IdSetEncoderV2).
List<int> encodeIdSet(YIdSet idSet) {
  final encoder = IdSetEncoderV2();
  writeIdSet(encoder, idSet);
  return encoder.toBytes();
}

/// Yjs `decodeIdSet` (IdSetDecoderV2).
YIdSet decodeIdSet(List<int> data) => readIdSet(IdSetDecoderV2(data));

// ---------------------------------------------------------------------------
// IdMap
// ---------------------------------------------------------------------------

/// Yjs `ContentAttribute` (a named attribution value such as
/// `insert: 'kevin'`).
class YContentAttribute<V> {
  final String name;
  final V val;
  String? _hash;

  YContentAttribute(this.name, this.val);

  /// Content hash used to deduplicate equal attributes in an [YIdMap].
  ///
  /// Yjs hashes the `writeVarString(name) + writeAny(val)` encoding with a
  /// Rabin fingerprint; the Dart port keys on the (base64) encoding itself,
  /// which identifies exactly the same attributes.
  String hash() => _hash ??= base64Encode((YEncoder()
        ..writeString(name)
        ..writeAny(val))
      .toBytes());

  @override
  String toString() => 'YContentAttribute($name, $val)';
}

YContentAttribute<V> createContentAttribute<V>(String name, V val) =>
    YContentAttribute<V>(name, val);

/// Yjs `AttrRange`: an id range carrying attributes.
class YAttrRange<T> extends YIdRange {
  final List<YContentAttribute<T>> attrs;
  YAttrRange(int clock, int length, this.attrs) : super(clock, length);

  @override
  YAttrRange<T> copyWith(int clock, int length) =>
      YAttrRange<T>(clock, length, attrs);

  @override
  String toString() => 'YAttrRange($clock, $length, $attrs)';
}

/// Yjs `MaybeAttrRange`: [attrs] is `null` for ids that are not in the map.
class YMaybeAttrRange<T> {
  final int clock;
  final int length;
  final List<YContentAttribute<T>>? attrs;
  const YMaybeAttrRange(this.clock, this.length, this.attrs);
  int get len => length;
}

bool _attrsHas<T>(List<T> attrs, T attr) {
  for (var i = 0; i < attrs.length; i++) {
    if (identical(attrs[i], attr)) return true;
  }
  return false;
}

/// Yjs `idmapAttrsEqual` (identity based, order independent).
bool idmapAttrsEqual<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!_attrsHas(b, a[i])) return false;
  }
  return true;
}

List<T> _attrRangeJoin<T>(List<T> a, List<T> b) =>
    [...a, ...b.where((attr) => !_attrsHas(a, attr))];

/// Stable merge sort (Dart's `List.sort` is not guaranteed to be stable,
/// while `Array.prototype.sort` is).
void _stableSort<T>(List<T> list, int Function(T a, T b) compare) {
  if (list.length < 2) return;
  var isSorted = true;
  for (var i = 1; i < list.length; i++) {
    if (compare(list[i - 1], list[i]) > 0) {
      isSorted = false;
      break;
    }
  }
  if (isSorted) return;
  var src = List<T>.of(list);
  var dst = List<T>.of(list);
  for (var width = 1; width < list.length; width *= 2) {
    for (var lo = 0; lo < list.length; lo += 2 * width) {
      final mid = lo + width < list.length ? lo + width : list.length;
      final hi = lo + 2 * width < list.length ? lo + 2 * width : list.length;
      var i = lo, j = mid, k = lo;
      while (i < mid && j < hi) {
        dst[k++] = compare(src[j], src[i]) < 0 ? src[j++] : src[i++];
      }
      while (i < mid) {
        dst[k++] = src[i++];
      }
      while (j < hi) {
        dst[k++] = src[j++];
      }
    }
    final tmp = src;
    src = dst;
    dst = tmp;
  }
  for (var i = 0; i < list.length; i++) {
    list[i] = src[i];
  }
}

/// lib0 `array.bubblesortItem`.
int _bubblesortItem<T>(List<T> arr, int i, int Function(T a, T b) compare) {
  final n = arr[i];
  var j = i;
  while (j + 1 < arr.length && compare(n, arr[j + 1]) > 0) {
    arr[j] = arr[j + 1];
    arr[++j] = n;
  }
  if (i == j && j > 0) {
    while (j > 0 && compare(arr[j - 1], n) > 0) {
      arr[j] = arr[j - 1];
      arr[--j] = n;
    }
  }
  return j;
}

/// Yjs `AttrRanges`: lazily sorted / merged attribute ranges of one client.
class YAttrRanges<T> {
  bool sorted = false;
  final List<YAttrRange<T>> _ids;

  YAttrRanges(this._ids);

  YAttrRanges<T> copy() => YAttrRanges<T>(List.of(_ids))..sorted = sorted;

  void add(int clock, int length, List<YContentAttribute<T>> attrs) {
    if (length == 0) return;
    sorted = false;
    _ids.add(YAttrRange<T>(clock, length, attrs));
  }

  /// The sorted list of ranges. Overlapping ranges are split so that every
  /// id carries the union of the attributes; neighbours with equal
  /// attributes are merged.
  List<YAttrRange<T>> getIds() {
    final ids = _ids;
    if (!sorted) {
      sorted = true;
      // Optimization (same result as normalizing the whole list): the
      // longest already-normalized prefix that ends before the smallest
      // clock of the remaining ranges is left untouched.
      final known = _normalizedLength;
      var p = ids.isEmpty || ids[0].length == 0 ? 0 : 1;
      if (known > 0 &&
          known <= ids.length &&
          identical(ids[known - 1], _normalizedLast)) {
        // the list was normalized up to here by the previous call (in-place
        // deletions keep a normalized list normalized)
        p = known;
      }
      if (p >= 1) {
        while (p < ids.length) {
          final l = ids[p - 1];
          final r = ids[p];
          if (r.length != 0 &&
              (l.end < r.clock ||
                  (l.end == r.clock && !idmapAttrsEqual(l.attrs, r.attrs)))) {
            p++;
          } else {
            break;
          }
        }
      }
      if (p == ids.length) return _markNormalized(ids);
      var start = 0;
      if (p > 0) {
        var minClock = ids[p].clock;
        var hasEmpty = false;
        for (var k = p; k < ids.length; k++) {
          if (ids[k].clock < minClock) minClock = ids[k].clock;
          if (ids[k].length == 0) hasEmpty = true;
        }
        if (!hasEmpty) {
          // first prefix range whose end reaches minClock
          var lo = 0;
          var hi = p;
          while (lo < hi) {
            final mid = (lo + hi) >> 1;
            if (ids[mid].end >= minClock) {
              hi = mid;
            } else {
              lo = mid + 1;
            }
          }
          start = lo;
        }
      }
      if (start == 0) {
        _normalizeAttrRanges(ids);
      } else {
        final tail = ids.sublist(start);
        _normalizeAttrRanges(tail);
        ids.replaceRange(start, ids.length, tail);
      }
      return _markNormalized(ids);
    }
    return ids;
  }

  int _normalizedLength = 0;
  YAttrRange<T>? _normalizedLast;

  List<YAttrRange<T>> _markNormalized(List<YAttrRange<T>> ids) {
    _normalizedLength = ids.length;
    _normalizedLast = ids.isEmpty ? null : ids.last;
    return ids;
  }

  /// The Yjs `AttrRanges.getIds` normalization: sort (stable), split
  /// overlapping ranges joining their attributes, drop empty ranges and
  /// merge neighbours with equal attributes.
  static void _normalizeAttrRanges<T>(List<YAttrRange<T>> ids) {
    int cmp(YAttrRange<T> a, YAttrRange<T> b) => a.clock - b.clock;
    _stableSort(ids, cmp);
    for (var i = 0; i < ids.length - 1;) {
      final range = ids[i];
      final nextRange = ids[i + 1];
      if (range.clock < nextRange.clock) {
        if (range.clock + range.length > nextRange.clock) {
          final diff = nextRange.clock - range.clock;
          ids[i] = YAttrRange<T>(range.clock, diff, range.attrs);
          ids.insert(i + 1,
              YAttrRange<T>(nextRange.clock, range.length - diff, range.attrs));
        }
        i++;
        continue;
      }
      // range.clock == nextRange.clock: merge range with nextRange
      final largerRange = range.length > nextRange.length ? range : nextRange;
      final smallerLen =
          range.length < nextRange.length ? range.length : nextRange.length;
      ids[i] = YAttrRange<T>(range.clock, smallerLen,
          _attrRangeJoin(range.attrs, nextRange.attrs));
      if (range.length == nextRange.length) {
        ids.removeAt(i + 1);
      } else {
        ids[i + 1] = YAttrRange<T>(range.clock + smallerLen,
            largerRange.length - smallerLen, largerRange.attrs);
        _bubblesortItem(ids, i + 1, cmp);
      }
      if (smallerLen == 0) i++;
    }
    while (ids.isNotEmpty && ids[0].length == 0) {
      ids.removeAt(0);
    }
    var j = 1;
    for (var i = 1; i < ids.length; i++) {
      final left = ids[j - 1];
      final right = ids[i];
      if (left.clock + left.length == right.clock &&
          idmapAttrsEqual(left.attrs, right.attrs)) {
        ids[j - 1] =
            YAttrRange<T>(left.clock, left.length + right.length, left.attrs);
      } else if (right.length != 0) {
        if (j < i) ids[j] = right;
        j++;
      }
    }
    final newLength = ids.isEmpty ? 0 : (ids[j - 1].length == 0 ? j - 1 : j);
    ids.length = newLength;
  }
}

/// Yjs `IdMap`: maps id ranges to lists of [YContentAttribute]s.
class YIdMap<T> implements YIdRangeSource {
  final Map<int, YAttrRanges<T>> clients = {};

  /// Attributes by [YContentAttribute.hash] (Yjs `attrsH`).
  Map<String, YContentAttribute<T>> attrsH = {};

  /// Every (canonical) attribute used by this map (Yjs `attrs`).
  Set<YContentAttribute<T>> attrs = Set.identity();

  @override
  Iterable<int> get clientIds => clients.keys;

  @override
  List<YIdRange>? rangesOf(int client) => clients[client]?.getIds();

  void forEach(void Function(YAttrRange<T> range, int client) f) {
    for (final entry in clients.entries.toList()) {
      for (final range in List.of(entry.value.getIds())) {
        f(range, entry.key);
      }
    }
  }

  bool get isEmpty => clients.isEmpty;

  bool hasId(YId id) => has(id.client, id.clock);

  bool has(int client, int clock) {
    final ranges = clients[client];
    return ranges != null &&
        findIndexInIdRanges(ranges.getIds(), clock) != null;
  }

  /// Number of ids of `[clock, clock+length)` of [client] carrying an
  /// attribution (including an empty one).
  int coveredLength(int client, int clock, int length) =>
      _coveredLength(clients[client]?.getIds(), clock, length);

  List<YMaybeAttrRange<T>> sliceId(YId id, int length) =>
      slice(id.client, id.clock, length);

  /// Attributions for `[clock, clock+length)` of [client]: gaps are
  /// reported with `attrs == null`.
  List<YMaybeAttrRange<T>> slice(int client, int clock, int length) {
    final res = <YMaybeAttrRange<T>>[];
    final dr = clients[client];
    if (dr != null) {
      final ranges = dr.getIds();
      var index = findRangeStartInIdRanges(ranges, clock);
      if (index != null) {
        YMaybeAttrRange<T>? prev;
        while (index! < ranges.length) {
          var r = YMaybeAttrRange<T>(
              ranges[index].clock, ranges[index].length, ranges[index].attrs);
          if (r.clock < clock) {
            r = YMaybeAttrRange<T>(
                clock, r.length - (clock - r.clock), r.attrs);
          }
          if (r.clock + r.length > clock + length) {
            r = YMaybeAttrRange<T>(r.clock, clock + length - r.clock, r.attrs);
          }
          if (r.length <= 0) break;
          final prevEnd = prev != null ? prev.clock + prev.length : clock;
          if (prevEnd < r.clock) {
            res.add(YMaybeAttrRange<T>(prevEnd, r.clock - prevEnd, null));
          }
          prev = r;
          res.add(r);
          index++;
        }
      }
    }
    if (res.isNotEmpty) {
      final last = res.last;
      final end = last.clock + last.length;
      if (end < clock + length) {
        res.add(YMaybeAttrRange<T>(end, clock + length - end, null));
      }
    } else {
      res.add(YMaybeAttrRange<T>(clock, length, null));
    }
    return res;
  }

  void add(
      int client, int clock, int length, List<YContentAttribute<T>> attrs) {
    if (length == 0) return;
    final ensured = _ensureAttrs(this, attrs);
    final ranges = clients[client];
    if (ranges == null) {
      clients[client] = YAttrRanges<T>([YAttrRange<T>(clock, length, ensured)]);
    } else {
      ranges.add(clock, length, ensured);
    }
  }

  /// Removes `[clock, clock+length)` of [client] (Yjs `IdMap.delete`).
  void delete(int client, int clock, int length) {
    final dr = clients[client];
    if (dr == null || length <= 0) return;
    final ids = dr.getIds();
    var index = findRangeStartInIdRanges(ids, clock);
    if (index == null) return;
    while (index! < ids.length) {
      final r = ids[index];
      if (!(r.clock < clock + length)) break;
      if (r.clock < clock) {
        ids[index] = r.copyWith(r.clock, clock - r.clock);
        if (clock + length < r.end) {
          ids.insert(
              index + 1, r.copyWith(clock + length, r.end - clock - length));
        }
      } else if (clock + length < r.end) {
        ids[index] = r.copyWith(clock + length, r.end - clock - length);
      } else if (ids.length == 1) {
        clients.remove(client);
        return;
      } else {
        ids.removeAt(index--);
      }
      index++;
    }
  }
}

List<YContentAttribute<T>> _ensureAttrs<T>(
        YIdMap<T> idmap, List<YContentAttribute<T>> attrs) =>
    [
      for (final attr in attrs)
        idmap.attrs.contains(attr)
            ? attr
            : idmap.attrsH.putIfAbsent(attr.hash(), () {
                idmap.attrs.add(attr);
                return attr;
              })
    ];

YIdMap<T> createIdMap<T>() => YIdMap<T>();

/// Yjs `mergeIdMaps`: merges [maps] and deduplicates equal attributes.
YIdMap<T> mergeIdMaps<T>(List<YIdMap<T>> maps) {
  final attrMapper = Map<YContentAttribute<T>, YContentAttribute<T>>.identity();
  final merged = YIdMap<T>();
  for (var i = 0; i < maps.length; i++) {
    for (final entry in maps[i].clients.entries) {
      if (merged.clients.containsKey(entry.key)) continue;
      final ids = <YAttrRange<T>>[...entry.value.getIds()];
      for (var j = i + 1; j < maps.length; j++) {
        final next = maps[j].clients[entry.key];
        if (next != null) ids.addAll(next.getIds());
      }
      merged.clients[entry.key] = YAttrRanges<T>([
        for (final id in ids)
          YAttrRange<T>(id.clock, id.length, [
            for (final attr in id.attrs)
              attrMapper.putIfAbsent(
                  attr, () => _ensureAttrs(merged, [attr])[0])
          ])
      ]);
    }
  }
  return merged;
}

/// Yjs `insertIntoIdMap`: adds all ranges of [src] (an id map, or an id set
/// whose ranges carry no attributes) to [dest].
void insertIntoIdMap<T>(YIdMap<T> dest, YIdRangeSource src) {
  for (final client in src.clientIds.toList()) {
    final List<YAttrRange<T>> srcRanges;
    if (src is YIdMap<T>) {
      final ranges = src.clients[client]!;
      srcRanges = ranges.getIds();
    } else {
      srcRanges = [
        for (final r in src.rangesOf(client) ?? const <YIdRange>[])
          YAttrRange<T>(r.clock, r.length, <YContentAttribute<T>>[])
      ];
    }
    final target = dest.clients[client];
    if (target != null) {
      target.getIds().addAll(srcRanges);
      target.sorted = false;
    } else {
      dest.clients[client] = YAttrRanges<T>(List.of(srcRanges))
        ..sorted = src is YIdMap<T>;
    }
  }
}

/// Yjs `createIdMapFromIdSet`: every range of [idset] gets [attrs].
YIdMap<T> createIdMapFromIdSet<T>(
    YIdSet idset, List<YContentAttribute<T>> attrs) {
  final idmap = YIdMap<T>();
  final ensured = _ensureAttrs(idmap, attrs);
  final checkedAttrs = <YContentAttribute<T>>[];
  for (final attr in ensured) {
    if (!_attrsHas(checkedAttrs, attr)) checkedAttrs.add(attr);
  }
  for (final entry in idset.clients.entries) {
    if (entry.value.isEmpty) continue;
    idmap.clients[entry.key] = YAttrRanges<T>([
      for (final range in entry.value)
        YAttrRange<T>(range.clock, range.length, checkedAttrs)
    ])
      ..sorted = true;
  }
  return idmap;
}

/// Yjs `createIdSetFromIdMap`: strips the attributes.
YIdSet createIdSetFromIdMap(YIdMap<dynamic> idmap) {
  final idset = YIdSet();
  for (final entry in idmap.clients.entries) {
    final ranges = <YIdRange>[];
    for (final range in entry.value.getIds()) {
      if (ranges.isNotEmpty && ranges.last.end == range.clock) {
        ranges[ranges.length - 1] =
            YIdRange(ranges.last.clock, ranges.last.length + range.length);
      } else {
        ranges.add(YIdRange(range.clock, range.length));
      }
    }
    idset.clients[entry.key] = ranges;
  }
  return idset;
}

/// Yjs `writeIdMap`: clients ascending (diff encoded), attribute names and
/// attributes are written once and referenced by index afterwards.
void writeIdMap<T>(YIdSetEncoder encoder, YIdMap<T> idmap) {
  encoder.restEncoder.writeVarUint(idmap.clients.length);
  var lastWrittenClientId = 0;
  final visitedAttributions = Map<YContentAttribute<T>, int>.identity();
  final visitedAttrNames = <String, int>{};
  final entries = idmap.clients.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  for (final entry in entries) {
    final attrRanges = entry.value.getIds();
    encoder.resetIdSetCurVal();
    encoder.restEncoder.writeVarUint(entry.key - lastWrittenClientId);
    lastWrittenClientId = entry.key;
    encoder.restEncoder.writeVarUint(attrRanges.length);
    for (final item in attrRanges) {
      encoder.writeIdSetClock(item.clock);
      encoder.writeIdSetLen(item.length);
      encoder.restEncoder.writeVarUint(item.attrs.length);
      for (final attr in item.attrs) {
        final attrId = visitedAttributions[attr];
        if (attrId != null) {
          encoder.restEncoder.writeVarUint(attrId);
        } else {
          final newAttrId = visitedAttributions.length;
          visitedAttributions[attr] = newAttrId;
          encoder.restEncoder.writeVarUint(newAttrId);
          final attrNameId = visitedAttrNames[attr.name];
          if (attrNameId != null) {
            encoder.restEncoder.writeVarUint(attrNameId);
          } else {
            final newAttrNameId = visitedAttrNames.length;
            encoder.restEncoder
              ..writeVarUint(newAttrNameId)
              ..writeString(attr.name);
            visitedAttrNames[attr.name] = newAttrNameId;
          }
          encoder.restEncoder.writeAny(attr.val);
        }
      }
    }
  }
}

/// Yjs `encodeIdMap` (IdSetEncoderV2).
List<int> encodeIdMap(YIdMap<dynamic> idmap) {
  final encoder = IdSetEncoderV2();
  writeIdMap(encoder, idmap);
  return encoder.toBytes();
}

/// Yjs `readIdMap`.
YIdMap<dynamic> readIdMap(YIdSetDecoder decoder) {
  final idmap = YIdMap<dynamic>();
  final numClients = decoder.restDecoder.readVarUint();
  final visitedAttributions = <YContentAttribute<dynamic>>[];
  final visitedAttrNames = <String>[];
  var lastClientId = 0;
  for (var i = 0; i < numClients; i++) {
    decoder.resetDsCurVal();
    final client = lastClientId + decoder.restDecoder.readVarUint();
    lastClientId = client;
    final numberOfRanges = decoder.restDecoder.readVarUint();
    final attrRanges = <YAttrRange<dynamic>>[];
    for (var j = 0; j < numberOfRanges; j++) {
      final rangeClock = decoder.readDsClock();
      final rangeLen = decoder.readDsLen();
      final attrs = <YContentAttribute<dynamic>>[];
      final attrsLen = decoder.restDecoder.readVarUint();
      for (var k = 0; k < attrsLen; k++) {
        final attrId = decoder.restDecoder.readVarUint();
        if (attrId >= visitedAttributions.length) {
          final attrNameId = decoder.restDecoder.readVarUint();
          if (attrNameId >= visitedAttrNames.length) {
            visitedAttrNames.add(decoder.restDecoder.readString());
          }
          visitedAttributions.add(YContentAttribute<dynamic>(
              visitedAttrNames[attrNameId], decoder.restDecoder.readAny()));
        }
        attrs.add(visitedAttributions[attrId]);
      }
      attrRanges.add(YAttrRange<dynamic>(rangeClock, rangeLen, attrs));
    }
    idmap.clients[client] = YAttrRanges<dynamic>(attrRanges);
  }
  for (final attr in visitedAttributions) {
    idmap.attrs.add(attr);
    idmap.attrsH[attr.hash()] = attr;
  }
  return idmap;
}

/// Yjs `decodeIdMap` (IdSetDecoderV2).
YIdMap<dynamic> decodeIdMap(List<int> data) => readIdMap(IdSetDecoderV2(data));

/// Yjs `diffIdMap`: all ranges of [set] that are not in [exclude]. The
/// result shares the attribute registry of [set].
YIdMap<T> diffIdMap<T>(YIdMap<T> set, YIdRangeSource exclude) {
  final res = YIdMap<T>();
  for (final entry in set.clients.entries) {
    final ranges = diffRanges<YAttrRange<T>>(
        entry.value.getIds(), exclude.rangesOf(entry.key));
    if (ranges.isNotEmpty) res.clients[entry.key] = YAttrRanges<T>(ranges);
  }
  res.attrs = set.attrs;
  res.attrsH = set.attrsH;
  return res;
}

/// Yjs `intersectMaps`: overlapping ranges carry the attributes of both
/// sides (a [YIdSet] on the right side contributes no attributes).
YIdMap<T> intersectMaps<T>(YIdMap<T> setA, YIdRangeSource setB) {
  final res = YIdMap<T>();
  for (final entry in setA.clients.entries) {
    final bRanges = setB.rangesOf(entry.key);
    if (bRanges == null) continue;
    final ranges =
        intersectRanges(entry.value.getIds(), bRanges, (a, b, clock, len) {
      final aAttrs = (a as YAttrRange<T>).attrs;
      final bAttrs =
          b is YAttrRange ? b.attrs.cast<YContentAttribute<T>>() : const [];
      return YAttrRange<T>(
          clock, len, <YContentAttribute<T>>[...aAttrs, ...bAttrs]);
    });
    if (ranges.isNotEmpty) {
      res.clients[entry.key] = YAttrRanges<T>(List<YAttrRange<T>>.from(ranges));
    }
  }
  return res;
}

/// Yjs `filterIdMap`: the ranges whose attributes satisfy [predicate].
YIdMap<T> filterIdMap<T>(YIdMap<T> idmap,
    bool Function(List<YContentAttribute<T>> attrs) predicate) {
  final filtered = YIdMap<T>();
  for (final entry in idmap.clients.entries) {
    final attrRanges = <YAttrRange<T>>[];
    for (final range in entry.value.getIds()) {
      if (predicate(range.attrs)) {
        final copy = range.copyWith(range.clock, range.length);
        attrRanges.add(copy);
        for (final attr in copy.attrs) {
          filtered.attrs.add(attr);
          filtered.attrsH[attr.hash()] = attr;
        }
      }
    }
    if (attrRanges.isNotEmpty) {
      filtered.clients[entry.key] = YAttrRanges<T>(attrRanges);
    }
  }
  return filtered;
}
