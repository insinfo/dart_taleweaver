/// Shared harness for the `yjs_*_parity_test.dart` suites.
///
/// Mirrors `referencias/yjs-main/tests/testHelper.js`: a [TestConnector]
/// that buffers sync-protocol messages (SyncStep1 / SyncStep2 / Update)
/// between [TestYInstance]s, a deterministic [Prng] replacing `lib0/prng`,
/// [init] / [compare] / [applyRandomTests] with the same semantics.
library;

import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/id.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:taleweaver/src/yjs/snapshot.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

/// Deterministic PRNG (xorshift32 seeded through splitmix) used instead of
/// `lib0/prng` so the randomized suites are reproducible and fast.
class Prng {
  int _state;

  Prng(int seed) : _state = _splitmix(seed) | 1;

  static int _splitmix(int seed) {
    var z = (seed + 0x9E3779B9) & 0xFFFFFFFF;
    z = ((z ^ (z >> 16)) * 0x85EBCA6B) & 0xFFFFFFFF;
    z = ((z ^ (z >> 13)) * 0xC2B2AE35) & 0xFFFFFFFF;
    return (z ^ (z >> 16)) & 0xFFFFFFFF;
  }

  int next32() {
    var x = _state;
    x ^= (x << 13) & 0xFFFFFFFF;
    x ^= x >> 17;
    x ^= (x << 5) & 0xFFFFFFFF;
    _state = x & 0xFFFFFFFF;
    return _state;
  }

  double real() => next32() / 4294967296.0;

  /// Inclusive range, like `prng.int32(gen, min, max)`.
  int int32(int min, int max) => min + (real() * (max - min + 1)).floor();

  bool boolean() => (next32() & 1) == 1;

  T oneOf<T>(List<T> values) => values[int32(0, values.length - 1)];

  String word([int minLen = 0, int maxLen = 20]) {
    final len = int32(minLen, maxLen);
    final buf = StringBuffer();
    for (var i = 0; i < len; i++) {
      buf.writeCharCode(int32(97, 122));
    }
    return buf.toString();
  }

  /// UTF-16 string that may include surrogate pairs (like `prng.utf16String`).
  String utf16String([int maxLen = 20]) {
    final len = int32(0, maxLen);
    final buf = StringBuffer();
    for (var i = 0; i < len; i++) {
      if (int32(0, 9) == 0) {
        buf.writeCharCode(int32(0x1F600, 0x1F64F));
      } else {
        buf.writeCharCode(int32(32, 0x7E));
      }
    }
    return buf.toString();
  }
}

sealed class _SyncMessage {
  const _SyncMessage();
}

final class _SyncStep1 extends _SyncMessage {
  final List<int> stateVector;
  const _SyncStep1(this.stateVector);
}

final class _SyncStep2 extends _SyncMessage {
  final List<int> update;
  const _SyncStep2(this.update);
}

final class _SyncUpdate extends _SyncMessage {
  final List<int> update;
  const _SyncUpdate(this.update);
}

class TestYInstance {
  final TestConnector tc;
  final YDoc doc;
  final int userId;

  /// Every update created or received by this instance (V1 framing). They
  /// are merged in [compare] to verify `mergeUpdates`.
  final List<List<int>> updates = [];
  Map<TestYInstance, List<_SyncMessage>> receiving = {};

  TestYInstance(this.tc, this.userId) : doc = YDoc(clientId: userId) {
    tc.allConns.add(this);
    // Yjs `doc.on('update', (update, origin) => ...)`.
    doc.onUpdateV1((update, origin, _) {
      if (identical(origin, tc)) return;
      updates.add(update);
      _broadcast(_SyncUpdate(update));
    });
    connect();
  }

  YArray get array => doc.getArray('array');
  YMap get map => doc.getMap('map');
  YText get text => doc.getText('text');
  YXmlElement get xml => doc.getType('xml');

  void _broadcast(_SyncMessage m) {
    if (!tc.onlineConns.contains(this)) return;
    for (final remote in tc.onlineConns) {
      if (!identical(remote, this)) remote._receive(m, this);
    }
  }

  void _receive(_SyncMessage m, TestYInstance sender) {
    receiving.putIfAbsent(sender, () => []).add(m);
  }

  void disconnect() {
    receiving = {};
    tc.onlineConns.remove(this);
  }

  void connect() {
    if (tc.onlineConns.contains(this)) return;
    tc.onlineConns.add(this);
    _broadcast(_SyncStep1(doc.store.stateVector.encode()));
    for (final remote in tc.onlineConns) {
      if (!identical(remote, this)) {
        _receive(_SyncStep1(remote.doc.store.stateVector.encode()), remote);
      }
    }
  }

  /// Reads one sync message; returns a reply (SyncStep2) when required.
  _SyncMessage? _read(_SyncMessage m) {
    switch (m) {
      case _SyncStep1(:final stateVector):
        return _SyncStep2(
            encodeStateAsUpdate(doc, YStateVector.decode(stateVector)));
      case _SyncStep2(:final update):
      case _SyncUpdate(:final update):
        updates.add(update);
        applyUpdate(doc, update, tc);
        return null;
    }
  }
}

class TestConnector {
  final Set<TestYInstance> allConns = {};
  final Set<TestYInstance> onlineConns = {};
  final Prng prng;

  TestConnector(this.prng);

  TestYInstance createY(int clientId) => TestYInstance(this, clientId);

  bool flushRandomMessage() {
    final conns = onlineConns
        .where((c) => c.receiving.isNotEmpty)
        .toList(growable: false);
    if (conns.isEmpty) return false;
    final receiver = prng.oneOf(conns);
    final entry = prng.oneOf(receiver.receiving.entries.toList());
    final sender = entry.key;
    final messages = entry.value;
    final m = messages.isEmpty ? null : messages.removeAt(0);
    if (messages.isEmpty) receiver.receiving.remove(sender);
    if (m == null) return flushRandomMessage();
    final reply = receiver._read(m);
    if (reply != null) sender._receive(reply, receiver);
    return true;
  }

  bool flushAllMessages() {
    var didSomething = false;
    while (flushRandomMessage()) {
      didSomething = true;
    }
    return didSomething;
  }

  void reconnectAll() {
    for (final c in allConns) {
      c.connect();
    }
  }

  void disconnectAll() {
    for (final c in allConns) {
      c.disconnect();
    }
  }

  void syncAll() {
    reconnectAll();
    flushAllMessages();
  }

  bool disconnectRandom() {
    if (onlineConns.isEmpty) return false;
    prng.oneOf(onlineConns.toList()).disconnect();
    return true;
  }

  bool reconnectRandom() {
    final reconnectable =
        allConns.where((c) => !onlineConns.contains(c)).toList();
    if (reconnectable.isEmpty) return false;
    prng.oneOf(reconnectable).connect();
    return true;
  }
}

class TestInit {
  final TestConnector testConnector;
  final List<TestYInstance> users;
  TestInit(this.testConnector, this.users);

  YArray array(int i) => users[i].array;
  YMap map(int i) => users[i].map;
  YText text(int i) => users[i].text;
  YArray get array0 => array(0);
  YArray get array1 => array(1);
  YArray get array2 => array(2);
  YMap get map0 => map(0);
  YMap get map1 => map(1);
  YMap get map2 => map(2);
  YMap get map3 => map(3);
  YText get text0 => text(0);
  YText get text1 => text(1);
  YText get text2 => text(2);
  YXmlElement xml(int i) => users[i].xml;
  YXmlElement get xml0 => xml(0);
  YXmlElement get xml1 => xml(1);
  YXmlElement get xml2 => xml(2);
}

/// Port of `init(tc, {users})`.
TestInit init({int users = 5, int seed = 42}) {
  final connector = TestConnector(Prng(seed));
  final result = <TestYInstance>[];
  for (var i = 0; i < users; i++) {
    final y = connector.createY(i);
    // Materialize the root types like `y.get('array')` etc. in Yjs.
    y.array;
    y.map;
    y.text;
    y.xml;
    result.add(y);
  }
  connector.syncAll();
  return TestInit(connector, result);
}

/// JSON-comparable view of a text delta (nested types rendered via toJson).
List<Map<String, dynamic>> deltaJson(YText text) => [
      for (final op in text.toDelta())
        {
          for (final e in op.entries)
            e.key: e.value is YType ? (e.value as YType).toJson() : e.value
        }
    ];

int _deltaLength(List<Map<String, dynamic>> delta) => delta.fold(
    0,
    (sum, op) =>
        sum + (op['insert'] is String ? (op['insert'] as String).length : 1));

/// Port of `compare(users)`: reconnect + flush, rebuild every user from its
/// merged update log, then compare content, state vectors, delete sets and
/// encoded snapshots pairwise.
void compare(List<TestYInstance> users) {
  for (final u in users) {
    u.connect();
  }
  while (users.first.tc.flushAllMessages()) {}
  final docs = <YDoc>[for (final u in users) u.doc];
  for (final u in users) {
    final ydoc = YDoc(clientId: 1 << 30);
    ydoc.getArray('array');
    ydoc.getMap('map');
    ydoc.getText('text');
    ydoc.getType('xml');
    applyUpdate(ydoc, mergeUpdates(u.updates));
    docs.add(ydoc);
  }
  final arrays = [for (final d in docs) d.getArray('array').toJson()];
  final maps = [for (final d in docs) d.getMap('map').toJson()];
  final texts = [for (final d in docs) deltaJson(d.getText('text'))];
  final xmls = [for (final d in docs) d.getType('xml').toJson()];
  for (final d in docs) {
    expect(d.store.pendingDeletes.isEmpty, isTrue,
        reason: 'pending deletes left in ${d.clientId}');
    expect(d.store.pending.values.every((q) => q.isEmpty), isTrue,
        reason: 'pending structs left in ${d.clientId}');
  }
  final keys = docs.first.getMap('map').keys.toList();
  expect(keys.length, maps.first.length);
  for (var i = 0; i < docs.length - 1; i++) {
    final reason = 'doc $i vs doc ${i + 1}';
    expect(arrays[i].length, docs[i].getArray('array').length, reason: reason);
    expect(arrays[i], arrays[i + 1], reason: 'array $reason');
    expect(maps[i], maps[i + 1], reason: 'map $reason');
    expect(_deltaLength(texts[i]), docs[i].getText('text').length,
        reason: reason);
    expect(texts[i], texts[i + 1], reason: 'text $reason');
    expect(xmls[i], xmls[i + 1], reason: 'xml $reason');
    expect(docs[i].store.stateVector, docs[i + 1].store.stateVector,
        reason: 'state vector $reason');
    expect(idSetToString(docs[i].store.deleteSet),
        idSetToString(docs[i + 1].store.deleteSet),
        reason: 'delete set $reason');
    expect(encodeSnapshot(createSnapshot(docs[i])),
        encodeSnapshot(createSnapshot(docs[i + 1])),
        reason: 'snapshot $reason');
  }
}

String idSetToString(YIdSet set) {
  final clients = set.clients.keys.toList()..sort();
  return clients
      .map((c) =>
          '$c:${set.clients[c]!.map((r) => '[${r.clock},${r.length}]').join()}')
      .join(' ');
}

typedef RandomMod = void Function(TestYInstance user, Prng gen);

/// Port of `applyRandomTests` with a fixed seed.
TestInit applyRandomTests(List<RandomMod> mods, int iterations,
    {int seed = 42}) {
  final result = init(users: 5, seed: seed);
  final gen = result.testConnector.prng;
  final users = result.users;
  for (var i = 0; i < iterations; i++) {
    if (gen.int32(0, 100) <= 2) {
      if (gen.boolean()) {
        result.testConnector.disconnectRandom();
      } else {
        result.testConnector.reconnectRandom();
      }
    } else if (gen.int32(0, 100) <= 1) {
      result.testConnector.flushAllMessages();
    } else if (gen.int32(0, 100) <= 50) {
      result.testConnector.flushRandomMessage();
    }
    final user = gen.int32(0, users.length - 1);
    final mod = gen.oneOf(mods);
    mod(users[user], gen);
  }
  compare(users);
  return result;
}

/// Registers TS cases that cannot be ported because they exercise Yjs v14
/// APIs absent from the Dart port (attribution, renderers, lib0 delta, XML).
void registerNotPortable(Map<String, String> casesWithReason) {
  for (final entry in casesWithReason.entries) {
    test(entry.key, () {}, skip: entry.value);
  }
}

/// Yjs `doc.on('update' | 'updateV2')`: every transaction that changes the
/// document (including delete-only transactions) appends its update to the
/// returned list.
List<List<int>> recordTransactionUpdates(YDoc doc, {bool v2 = false}) {
  final updates = <List<int>>[];
  if (v2) {
    doc.onUpdateV2((update, _, __) => updates.add(update));
  } else {
    doc.onUpdateV1((update, _, __) => updates.add(update));
  }
  return updates;
}

/// Port of `compareIdSets` (testHelper.js).
void compareIdSets(YIdSet idSet1, YIdSet idSet2) {
  expect(idSet1.clients.length, idSet2.clients.length,
      reason: '$idSet1 vs $idSet2');
  for (final entry in idSet1.clients.entries) {
    final items2 = idSet2.clients[entry.key];
    expect(items2, isNotNull, reason: '$idSet1 vs $idSet2');
    expect(entry.value.length, items2!.length, reason: '$idSet1 vs $idSet2');
    for (var i = 0; i < entry.value.length; i++) {
      expect(entry.value[i].clock, items2[i].clock);
      expect(entry.value[i].length, items2[i].length);
    }
  }
}

bool _idmapAttrsHas<T>(
    List<YContentAttribute<T>> attrs, YContentAttribute<T> attr) {
  final hash = attr.hash();
  return attrs.any((a) => a.hash() == hash);
}

/// Port of `_idmapAttrsEqual` (testHelper.js): hash based.
bool idmapAttrsEqualByHash<T>(
        List<YContentAttribute<T>> a, List<YContentAttribute<T>> b) =>
    a.length == b.length && a.every((v) => _idmapAttrsHas(b, v));

/// Port of `validateIdMap` (testHelper.js).
void validateIdMap<T>(YIdMap<T> idmap) {
  final copy = YIdMap<T>();
  for (final entry in idmap.clients.entries) {
    final ranges = entry.value.getIds();
    for (final range in ranges) {
      for (final attr in range.attrs) {
        expect(idmap.attrs.contains(attr), isTrue);
        expect(identical(idmap.attrsH[attr.hash()], attr), isTrue);
        copy.add(entry.key, range.clock, range.length, List.of(range.attrs));
      }
    }
    expect(copy.clients[entry.key]?.getIds().length, ranges.length);
  }
  expect(idmap.attrsH.length, idmap.attrs.length);
}

/// Port of `compareIdmaps` (testHelper.js).
void compareIdMaps<T>(YIdMap<T> idmap1, YIdMap<T> idmap2) {
  expect(idmap1.clients.length, idmap2.clients.length);
  for (final entry in idmap1.clients.entries) {
    final items1 = entry.value.getIds();
    final items2 = idmap2.clients[entry.key]?.getIds();
    expect(items2, isNotNull);
    expect(items1.length, items2!.length);
    for (var i = 0; i < items1.length; i++) {
      expect(items1[i].clock, items2[i].clock);
      expect(items1[i].length, items2[i].length);
      expect(idmapAttrsEqualByHash(items1[i].attrs, items2[i].attrs), isTrue);
    }
  }
  validateIdMap(idmap1);
  validateIdMap(idmap2);
}

/// Port of `createRandomIdSet` (testHelper.js).
YIdSet createRandomIdSet(Prng gen, int clients, int clockRange) {
  const maxOpLen = 5;
  final numOfOps = ((clients * clockRange) / maxOpLen).ceil();
  final idset = YIdSet();
  for (var i = 0; i < numOfOps; i++) {
    final client = gen.int32(0, clients - 1);
    final clockStart = gen.int32(0, clockRange);
    final len = gen.int32(0, clockRange - clockStart);
    idset.add(client, clockStart, len);
  }
  if (idset.clients.length == clients && clients > 1 && gen.boolean()) {
    idset.clients.remove(gen.int32(0, clients));
  }
  return idset;
}

/// Port of `createRandomIdMap` (testHelper.js).
YIdMap<T> createRandomIdMap<T>(
    Prng gen, int clients, int clockRange, List<T> attrChoices) {
  const maxOpLen = 5;
  final numOfOps = ((clients * clockRange) / maxOpLen).ceil();
  final idMap = YIdMap<T>();
  for (var i = 0; i < numOfOps; i++) {
    final client = gen.int32(0, clients - 1);
    final clockStart = gen.int32(0, clockRange);
    final len = gen.int32(0, clockRange - clockStart);
    // `prng.oneOf(gen, [])` yields `undefined` in JS.
    T pick() => attrChoices.isEmpty ? null as T : gen.oneOf(attrChoices);
    final attrs = <T>[pick()];
    // maybe add another attr
    if (gen.boolean()) {
      final a = pick();
      if (!attrs.contains(a)) attrs.add(a);
    }
    idMap.add(client, clockStart, len,
        [for (final v in attrs) createContentAttribute<T>('', v)]);
  }
  return idMap;
}
