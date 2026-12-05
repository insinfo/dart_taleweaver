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
  final List<({YStateVector sv, YIdSet ds})> _txStack = [];

  TestYInstance(this.tc, this.userId) : doc = YDoc(clientId: userId) {
    tc.allConns.add(this);
    doc.onBeforeTransaction((_) {
      _txStack.add((sv: doc.store.stateVector, ds: doc.store.deleteSet));
    });
    doc.onAfterTransaction((tr) {
      final before = _txStack.removeAt(0);
      if (identical(tr.origin, tc)) return;
      final update = _transactionUpdate(before.sv, before.ds);
      if (update == null) return;
      updates.add(update);
      _broadcast(_SyncUpdate(update));
    });
    connect();
  }

  YArray get array => doc.getArray('array');
  YMap get map => doc.getMap('map');
  YText get text => doc.getText('text');

  List<int>? _transactionUpdate(YStateVector svBefore, YIdSet dsBefore) {
    final full = YStructUpdateCodec.decode(encodeStateAsUpdate(doc, svBefore));
    final ds = YIdSet();
    for (final entry in doc.store.deleteSet.clients.entries) {
      for (final range in entry.value) {
        for (final piece
            in dsBefore.slice(entry.key, range.clock, range.length)) {
          if (!piece.exists) ds.add(entry.key, piece.clock, piece.length);
        }
      }
    }
    if (full.structs.isEmpty && ds.isEmpty) return null;
    return YStructUpdateCodec.encode(
        YStructUpdate(structs: full.structs, deleteSet: ds));
  }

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
    applyUpdate(ydoc, mergeUpdates(u.updates));
    docs.add(ydoc);
  }
  final arrays = [for (final d in docs) d.getArray('array').toJson()];
  final maps = [for (final d in docs) d.getMap('map').toJson()];
  final texts = [for (final d in docs) deltaJson(d.getText('text'))];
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

/// Emulates Yjs `doc.on('update' | 'updateV2')`: every transaction that
/// changes the document appends its update (new structs plus the deletions
/// of that transaction) to the returned list.
List<List<int>> recordTransactionUpdates(YDoc doc, {bool v2 = false}) {
  final updates = <List<int>>[];
  final stack = <({YStateVector sv, YIdSet ds})>[];
  doc.onBeforeTransaction((_) {
    stack.add((sv: doc.store.stateVector, ds: doc.store.deleteSet));
  });
  doc.onAfterTransaction((_) {
    final before = stack.removeAt(0);
    final full = YStructUpdateCodec.decode(encodeStateAsUpdate(doc, before.sv));
    final ds = YIdSet();
    for (final entry in doc.store.deleteSet.clients.entries) {
      for (final range in entry.value) {
        for (final piece
            in before.ds.slice(entry.key, range.clock, range.length)) {
          if (!piece.exists) ds.add(entry.key, piece.clock, piece.length);
        }
      }
    }
    if (full.structs.isEmpty && ds.isEmpty) return;
    final update = YStructUpdate(structs: full.structs, deleteSet: ds);
    updates.add(v2
        ? YStructUpdateCodec.encodeV2(update)
        : YStructUpdateCodec.encode(update));
  });
  return updates;
}
