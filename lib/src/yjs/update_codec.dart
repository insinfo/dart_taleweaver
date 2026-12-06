library;

import 'dart:convert';

import 'compression.dart';
import 'doc.dart';
import 'encoding.dart';
import 'id.dart';
import 'ids.dart';
import 'structs.dart';
import 'types.dart';

abstract class YUpdateEncoder implements YIdSetEncoder {
  YEncoder get restEncoder;
  void writeLeftId(YId id);
  void writeRightId(YId id);
  void writeClient(int client);
  void writeInfo(int info);
  void writeString(String value);
  void writeParentInfo(bool isYKey);
  void writeLen(int length);
  void writeAny(dynamic value);
  void writeJson(dynamic value);
  void writeBuf(List<int> bytes);
  void writeKey(String key);
  void writeTypeRef(int ref);
  void resetDeleteSetClock();
  void writeDeleteSetClock(int clock);
  void writeDeleteSetLength(int length);
  List<int> toBytes();
}

/// The uncompressed update encoder used by Yjs' UpdateEncoderV1.
class UpdateEncoderV1 implements YUpdateEncoder {
  @override
  void resetIdSetCurVal() => resetDeleteSetClock();
  @override
  void writeIdSetClock(int clock) => writeDeleteSetClock(clock);
  @override
  void writeIdSetLen(int length) => writeDeleteSetLength(length);

  @override
  final YEncoder restEncoder = YEncoder();

  void writeLeftId(YId id) => restEncoder
    ..writeVarUint(id.client)
    ..writeVarUint(id.clock);
  void writeRightId(YId id) => writeLeftId(id);
  void writeClient(int client) => restEncoder.writeVarUint(client);
  void writeInfo(int info) => restEncoder.writeUint8(info);
  void writeString(String value) => restEncoder.writeString(value);
  void writeParentInfo(bool isYKey) => restEncoder.writeVarUint(isYKey ? 1 : 0);
  void writeLen(int length) => restEncoder.writeVarUint(length);
  void writeAny(dynamic value) => restEncoder.writeAny(value);
  void writeJson(dynamic value) => restEncoder.writeString(jsonEncode(value));
  @override
  void writeBuf(List<int> bytes) {
    restEncoder
      ..writeVarUint(bytes.length)
      ..writeBytes(bytes);
  }

  @override
  void writeKey(String key) => restEncoder.writeString(key);
  @override
  void writeTypeRef(int ref) => restEncoder.writeVarUint(ref);
  @override
  void resetDeleteSetClock() {}
  @override
  void writeDeleteSetClock(int clock) => restEncoder.writeVarUint(clock);
  @override
  void writeDeleteSetLength(int length) => restEncoder.writeVarUint(length);
  @override
  List<int> toBytes() => restEncoder.toBytes();
}

abstract class YUpdateDecoder implements YIdSetDecoder {
  YDecoder get restDecoder;
  YId readLeftId();
  YId readRightId();
  int readClient();
  int readInfo();
  String readString();
  bool readParentInfo();
  int readLen();
  dynamic readAny();
  dynamic readJson();
  List<int> readBuf();
  String readKey();
  int readTypeRef();
  void resetDeleteSetClock();
  int readDeleteSetClock();
  int readDeleteSetLength();
}

/// The uncompressed update decoder used by Yjs' UpdateDecoderV1.
class UpdateDecoderV1 implements YUpdateDecoder {
  @override
  void resetDsCurVal() => resetDeleteSetClock();
  @override
  int readDsClock() => readDeleteSetClock();
  @override
  int readDsLen() => readDeleteSetLength();

  @override
  final YDecoder restDecoder;
  UpdateDecoderV1(Iterable<int> bytes) : restDecoder = YDecoder(bytes);

  YId readLeftId() => YId(restDecoder.readVarUint(), restDecoder.readVarUint());
  YId readRightId() => readLeftId();
  int readClient() => restDecoder.readVarUint();
  int readInfo() => restDecoder.readUint8();
  String readString() => restDecoder.readString();
  bool readParentInfo() => restDecoder.readVarUint() == 1;
  int readLen() => restDecoder.readVarUint();
  dynamic readAny() => restDecoder.readAny();
  dynamic readJson() {
    final value = restDecoder.readString();
    return value == 'undefined' ? null : jsonDecode(value);
  }

  @override
  List<int> readBuf() => restDecoder.readBytes(restDecoder.readVarUint());
  @override
  String readKey() => restDecoder.readString();
  @override
  int readTypeRef() => restDecoder.readVarUint();

  @override
  void resetDeleteSetClock() {}
  @override
  int readDeleteSetClock() => restDecoder.readVarUint();
  @override
  int readDeleteSetLength() => restDecoder.readVarUint();
}

/// Channel-compressed encoder used by Yjs updates V2.
class UpdateEncoderV2 implements YUpdateEncoder {
  @override
  void resetIdSetCurVal() => resetDeleteSetClock();
  @override
  void writeIdSetClock(int clock) => writeDeleteSetClock(clock);
  @override
  void writeIdSetLen(int length) => writeDeleteSetLength(length);

  @override
  final YEncoder restEncoder = YEncoder();
  final YIntDiffOptRleEncoder _keyClock = YIntDiffOptRleEncoder();
  final YUintOptRleEncoder _client = YUintOptRleEncoder();
  final YIntDiffOptRleEncoder _leftClock = YIntDiffOptRleEncoder();
  final YIntDiffOptRleEncoder _rightClock = YIntDiffOptRleEncoder();
  final YRleByteEncoder _info = YRleByteEncoder();
  final YStringEncoder _string = YStringEncoder();
  final YRleByteEncoder _parentInfo = YRleByteEncoder();
  final YUintOptRleEncoder _typeRef = YUintOptRleEncoder();
  final YUintOptRleEncoder _length = YUintOptRleEncoder();
  int _deleteSetClock = 0;

  @override
  void writeLeftId(YId id) {
    _client.write(id.client);
    _leftClock.write(id.clock);
  }

  @override
  void writeRightId(YId id) {
    _client.write(id.client);
    _rightClock.write(id.clock);
  }

  @override
  void writeClient(int client) => _client.write(client);
  @override
  void writeInfo(int info) => _info.write(info);
  @override
  void writeString(String value) => _string.write(value);
  @override
  void writeParentInfo(bool isYKey) => _parentInfo.write(isYKey ? 1 : 0);
  @override
  void writeTypeRef(int ref) => _typeRef.write(ref);
  @override
  void writeKey(String key) {
    _keyClock.write(_nextKeyClock++);
    _string.write(key);
  }

  int _nextKeyClock = 0;
  @override
  void writeLen(int length) => _length.write(length);
  @override
  void writeAny(dynamic value) => restEncoder.writeAny(value);
  @override
  void writeJson(dynamic value) => restEncoder.writeAny(value);
  @override
  void writeBuf(List<int> bytes) {
    restEncoder
      ..writeVarUint(bytes.length)
      ..writeBytes(bytes);
  }

  @override
  void resetDeleteSetClock() => _deleteSetClock = 0;
  @override
  void writeDeleteSetClock(int clock) {
    restEncoder.writeVarUint(clock - _deleteSetClock);
    _deleteSetClock = clock;
  }

  @override
  void writeDeleteSetLength(int length) {
    if (length == 0) throw StateError('Empty delete-set range');
    restEncoder.writeVarUint(length - 1);
    _deleteSetClock += length;
  }

  @override
  List<int> toBytes() {
    final result = YEncoder()..writeVarUint(0);
    for (final channel in [
      _keyClock.toBytes(),
      _client.toBytes(),
      _leftClock.toBytes(),
      _rightClock.toBytes(),
      _info.toBytes(),
      _string.toBytes(),
      _parentInfo.toBytes(),
      _typeRef.toBytes(),
      _length.toBytes(),
    ]) {
      result
        ..writeVarUint(channel.length)
        ..writeBytes(channel);
    }
    result.writeBytes(restEncoder.toBytes());
    return result.toBytes();
  }
}

/// Channel-compressed decoder used by Yjs updates V2.
class UpdateDecoderV2 implements YUpdateDecoder {
  @override
  void resetDsCurVal() => resetDeleteSetClock();
  @override
  int readDsClock() => readDeleteSetClock();
  @override
  int readDsLen() => readDeleteSetLength();

  @override
  late final YDecoder restDecoder;
  late final YIntDiffOptRleDecoder _keyClock;
  late final YUintOptRleDecoder _client;
  late final YIntDiffOptRleDecoder _leftClock;
  late final YIntDiffOptRleDecoder _rightClock;
  late final YRleByteDecoder _info;
  late final YStringDecoder _string;
  late final YRleByteDecoder _parentInfo;
  late final YUintOptRleDecoder _typeRef;
  late final YUintOptRleDecoder _length;
  int _deleteSetClock = 0;
  final List<String> _keys = [];

  UpdateDecoderV2(Iterable<int> bytes) {
    final decoder = YDecoder(bytes);
    decoder.readVarUint(); // reserved feature flags
    List<int> channel() => decoder.readBytes(decoder.readVarUint());
    _keyClock = YIntDiffOptRleDecoder(channel());
    _client = YUintOptRleDecoder(channel());
    _leftClock = YIntDiffOptRleDecoder(channel());
    _rightClock = YIntDiffOptRleDecoder(channel());
    _info = YRleByteDecoder(channel());
    _string = YStringDecoder(channel());
    _parentInfo = YRleByteDecoder(channel());
    _typeRef = YUintOptRleDecoder(channel());
    _length = YUintOptRleDecoder(channel());
    restDecoder = YDecoder(decoder.readTail());
  }

  @override
  YId readLeftId() => YId(_client.read(), _leftClock.read());
  @override
  YId readRightId() => YId(_client.read(), _rightClock.read());
  @override
  int readClient() => _client.read();
  @override
  int readInfo() => _info.read();
  @override
  String readString() => _string.read();
  @override
  bool readParentInfo() => _parentInfo.read() == 1;
  @override
  int readTypeRef() => _typeRef.read();
  @override
  String readKey() {
    final clock = _keyClock.read();
    if (clock < _keys.length) return _keys[clock];
    final key = _string.read();
    _keys.add(key);
    return key;
  }

  @override
  List<int> readBuf() => restDecoder.readBytes(restDecoder.readVarUint());
  @override
  int readLen() => _length.read();
  @override
  dynamic readAny() => restDecoder.readAny();
  @override
  dynamic readJson() => restDecoder.readAny();
  @override
  void resetDeleteSetClock() => _deleteSetClock = 0;
  @override
  int readDeleteSetClock() {
    _deleteSetClock += restDecoder.readVarUint();
    return _deleteSetClock;
  }

  @override
  int readDeleteSetLength() {
    final length = restDecoder.readVarUint() + 1;
    _deleteSetClock += length;
    return length;
  }
}

class YStructUpdate {
  final List<YStruct> structs;
  final YIdSet deleteSet;

  YStructUpdate({Iterable<YStruct>? structs, YIdSet? deleteSet})
      : structs = List<YStruct>.of(structs ?? const []),
        deleteSet = deleteSet ?? YIdSet();
}

/// Byte-compatible implementation of the Yjs update V1 container format.
///
/// Every Yjs struct (GC, Skip) and item content reference (1-9) is modelled;
/// ContentJSON (ref 2) round-trips as [YJsonContent].
class YStructUpdateCodec {
  static List<int> encode(YStructUpdate update) =>
      _encodeWith(update, UpdateEncoderV1());

  static List<int> encodeV2(YStructUpdate update) =>
      _encodeWith(update, UpdateEncoderV2());

  static List<int> _encodeWith(YStructUpdate update, YUpdateEncoder encoder) {
    final byClient = <int, List<YStruct>>{};
    for (final struct in update.structs) {
      byClient.putIfAbsent(struct.id.client, () => []).add(struct);
    }
    final clients = byClient.keys.toList()..sort((a, b) => b.compareTo(a));
    encoder.restEncoder.writeVarUint(clients.length);
    for (final client in clients) {
      final structs = byClient[client]!..sort(_compareStructs);
      _validateContiguous(structs);
      encoder.restEncoder.writeVarUint(structs.length);
      encoder.writeClient(client);
      encoder.restEncoder.writeVarUint(structs.first.id.clock);
      for (final struct in structs) _writeStruct(encoder, struct);
    }
    _writeDeleteSet(encoder, update.deleteSet);
    return encoder.toBytes();
  }

  static YStructUpdate decode(Iterable<int> bytes) =>
      _decodeWith(UpdateDecoderV1(bytes));

  static YStructUpdate decodeV2(Iterable<int> bytes) =>
      _decodeWith(UpdateDecoderV2(bytes));

  static YStructUpdate _decodeWith(YUpdateDecoder decoder) {
    final numberOfClients = decoder.restDecoder.readVarUint();
    final structs = <YStruct>[];
    for (var clientIndex = 0; clientIndex < numberOfClients; clientIndex++) {
      final numberOfStructs = decoder.restDecoder.readVarUint();
      final client = decoder.readClient();
      var clock = decoder.restDecoder.readVarUint();
      for (var structIndex = 0; structIndex < numberOfStructs; structIndex++) {
        final info = decoder.readInfo();
        final struct = _readStruct(decoder, YId(client, clock), info);
        structs.add(struct);
        clock += struct.length;
      }
    }
    final deleteSet = _readDeleteSet(decoder);
    for (final struct in structs) {
      if (struct is YItem &&
          deleteSet.covers(struct.id.client, struct.id.clock, struct.length)) {
        struct.delete();
      }
    }
    if (!decoder.restDecoder.isDone) {
      throw FormatException('Trailing Yjs V1 update bytes');
    }
    return YStructUpdate(structs: structs, deleteSet: deleteSet);
  }

  static void _writeStruct(YUpdateEncoder encoder, YStruct struct) {
    switch (struct) {
      case YGC():
        encoder
          ..writeInfo(0)
          ..writeLen(struct.length);
      case YSkip():
        encoder.writeInfo(10);
        encoder.restEncoder.writeVarUint(struct.length);
      case YItem():
        final contentRef = switch (struct.content) {
          YDeletedContent() => 1,
          YJsonContent() => 2,
          YBinaryContent() => 3,
          String() => 4,
          YEmbedContent() => 5,
          YFormatContent() => 6,
          YTypeContent() => 7,
          List() => 8,
          YDocContent() => 9,
          _ => throw StateError(
              'Unsupported Yjs item content ${struct.content.runtimeType}'),
        };
        final info = contentRef |
            (struct.origin == null ? 0 : 0x80) |
            (struct.rightOrigin == null ? 0 : 0x40) |
            (struct.parentSub == null ? 0 : 0x20);
        encoder.writeInfo(info);
        if (struct.origin != null) encoder.writeLeftId(struct.origin!);
        if (struct.rightOrigin != null)
          encoder.writeRightId(struct.rightOrigin!);
        if (struct.origin == null && struct.rightOrigin == null) {
          final parent = struct.parent;
          if (parent is String) {
            encoder
              ..writeParentInfo(true)
              ..writeString(parent);
          } else if (parent is YId) {
            encoder
              ..writeParentInfo(false)
              ..writeLeftId(parent);
          } else {
            throw StateError('YItem parent must be a root key or YId');
          }
          if (struct.parentSub != null) encoder.writeString(struct.parentSub!);
        }
        if (struct.content case YDeletedContent(:final length)) {
          if (length != struct.length) {
            throw StateError(
                'ContentDeleted length does not match item length');
          }
          encoder.writeLen(length);
        } else if (struct.content case YBinaryContent(:final bytes)) {
          encoder.writeBuf(bytes);
        } else if (struct.content case String value) {
          if (value.length != struct.length) {
            throw StateError('ContentString length does not match item length');
          }
          encoder.writeString(value);
        } else if (struct.content case YJsonContent values) {
          // Yjs ContentJSON.write: one string per element, also in V2 (the
          // string channel), never through writeJSON/writeAny.
          if (values.length != struct.length) {
            throw StateError('ContentJSON length does not match item length');
          }
          encoder.writeLen(values.length);
          for (final value in values.encoded) encoder.writeString(value);
        } else if (struct.content case List values) {
          if (values.length != struct.length) {
            throw StateError('ContentAny length does not match item length');
          }
          encoder.writeLen(values.length);
          for (final value in values) encoder.writeAny(value);
        } else if (struct.content case YEmbedContent(:final value)) {
          encoder.writeJson(value);
        } else if (struct.content
            case YFormatContent(:final key, :final value)) {
          encoder
            ..writeKey(key)
            ..writeJson(value);
        } else if (struct.content
            case YTypeContent(:final typeRef, :final key)) {
          encoder.writeTypeRef(typeRef);
          if (key != null && (typeRef == 3 || typeRef == 5)) {
            encoder.writeKey(key);
          }
        } else if (struct.content
            case YDocContent(:final guid, :final options)) {
          encoder
            ..writeString(guid)
            ..writeAny(options);
        }
      default:
        throw StateError('Unsupported struct ${struct.runtimeType}');
    }
  }

  static YStruct _readStruct(YUpdateDecoder decoder, YId id, int info) {
    if (info == 10) return YSkip(id, decoder.restDecoder.readVarUint());
    final ref = info & 0x1f;
    if (ref == 0) return YGC(id, decoder.readLen());
    final origin = (info & 0x80) == 0 ? null : decoder.readLeftId();
    final rightOrigin = (info & 0x40) == 0 ? null : decoder.readRightId();
    Object parent = '';
    String? parentSub;
    if (origin == null && rightOrigin == null) {
      parent = decoder.readParentInfo()
          ? decoder.readString()
          : decoder.readLeftId();
      if ((info & 0x20) != 0) parentSub = decoder.readString();
    }
    final content = switch (ref) {
      1 => YDeletedContent(decoder.readLen()),
      3 => YBinaryContent(decoder.readBuf()),
      2 => _readJsonContent(decoder),
      4 => decoder.readString(),
      5 => YEmbedContent(decoder.readJson()),
      6 => YFormatContent(decoder.readKey(), decoder.readJson()),
      7 => _readTypeContent(decoder),
      8 => _readAnyContent(decoder),
      9 => YDocContent(decoder.readString(), decoder.readAny()),
      _ => throw FormatException('Unsupported Yjs item content ref $ref'),
    };
    final length = switch (content) {
      YDeletedContent(:final length) => length,
      YBinaryContent() ||
      YEmbedContent() ||
      YFormatContent() ||
      YTypeContent() ||
      YDocContent() =>
        1,
      String() => content.length,
      List() => content.length,
      _ => throw FormatException('Unsupported decoded content'),
    };
    return YItem(id, length, content,
        // Yjs `ContentDeleted.integrate` marks the item as deleted
        isDeleted: content is YDeletedContent,
        origin: origin,
        rightOrigin: rightOrigin,
        parent: parent,
        parentSub: parentSub);
  }

  static YTypeContent _readTypeContent(YUpdateDecoder decoder) {
    final typeRef = decoder.readTypeRef();
    final key = (typeRef == 3 || typeRef == 5) ? decoder.readKey() : null;
    return YTypeContent(typeRef, key: key);
  }

  static List<dynamic> _readAnyContent(YUpdateDecoder decoder) =>
      List<dynamic>.generate(decoder.readLen(), (_) => decoder.readAny());

  /// Yjs readContentJSON: every element is a string (`'undefined'` or
  /// JSON), read through `readString` in both V1 and V2.
  static YJsonContent _readJsonContent(YUpdateDecoder decoder) =>
      YJsonContent.fromEncoded(List<String>.generate(
          decoder.readLen(), (_) => decoder.readString()));

  static void _writeDeleteSet(YUpdateEncoder encoder, YIdSet deleteSet) {
    final clients = deleteSet.clients.entries.toList()
      ..sort((a, b) => b.key.compareTo(a.key));
    encoder.restEncoder.writeVarUint(clients.length);
    for (final entry in clients) {
      encoder.restEncoder
        ..writeVarUint(entry.key)
        ..writeVarUint(entry.value.length);
      encoder.resetDeleteSetClock();
      for (final range in entry.value) {
        encoder.writeDeleteSetClock(range.clock);
        encoder.writeDeleteSetLength(range.length);
      }
    }
  }

  static YIdSet _readDeleteSet(YUpdateDecoder decoder) {
    final result = YIdSet();
    final clients = decoder.restDecoder.readVarUint();
    for (var i = 0; i < clients; i++) {
      final client = decoder.restDecoder.readVarUint();
      final ranges = decoder.restDecoder.readVarUint();
      decoder.resetDeleteSetClock();
      for (var j = 0; j < ranges; j++) {
        result.add(client, decoder.readDeleteSetClock(),
            decoder.readDeleteSetLength());
      }
    }
    return result;
  }

  static int _compareStructs(YStruct left, YStruct right) =>
      left.id.clock.compareTo(right.id.clock);

  static void _validateContiguous(List<YStruct> structs) {
    for (var i = 1; i < structs.length; i++) {
      if (structs[i - 1].id.clock + structs[i - 1].length !=
          structs[i].id.clock) {
        throw StateError('Yjs V1 client struct ranges must be contiguous');
      }
    }
  }

  static List<int> merge(Iterable<List<int>> updates) {
    return _merge(updates, v2: false);
  }

  /// Merge updates encoded with Yjs' channel-compressed V2 codec.
  ///
  /// This is intentionally a separate entry point, matching Yjs'
  /// `mergeUpdatesV2`; V1 bytes and V2 bytes must never be decoded through the
  /// other codec because their framing is different even when they carry the
  /// same structs.
  static List<int> mergeV2(Iterable<List<int>> updates) {
    return _merge(updates, v2: true);
  }

  static List<int> _merge(Iterable<List<int>> updates, {required bool v2}) {
    final byClient = <int, List<YStruct>>{};
    final deletes = YIdSet();
    for (final bytes in updates) {
      final update = v2 ? decodeV2(bytes) : decode(bytes);
      for (final struct in update.structs) {
        if (struct is YSkip) continue;
        byClient.putIfAbsent(struct.id.client, () => []).add(struct);
      }
      for (final entry in update.deleteSet.clients.entries) {
        for (final range in entry.value) {
          deletes.add(entry.key, range.clock, range.length);
        }
      }
    }
    final structs = normalizeStructs(byClient);
    for (final struct in structs) {
      if (struct is YItem &&
          deletes.covers(struct.id.client, struct.id.clock, struct.length)) {
        struct.delete();
      }
    }
    final merged = YStructUpdate(structs: structs, deleteSet: deletes);
    return v2 ? encodeV2(merged) : encode(merged);
  }

  /// Like Yjs `mergeUpdates`: per client, keeps one contiguous run of
  /// structs, slicing overlapping structs (which may start at different
  /// clocks because of state-vector diffs) and filling clock gaps with
  /// Skips.
  static List<YStruct> normalizeStructs(Map<int, List<YStruct>> byClient) {
    final structs = <YStruct>[];
    final clients = byClient.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final client in clients) {
      final list = List<YStruct>.of(byClient[client]!)
        ..sort((a, b) {
          final byClock = a.id.clock.compareTo(b.id.clock);
          return byClock != 0 ? byClock : b.length.compareTo(a.length);
        });
      final out = <YStruct>[];
      void push(YStruct struct) {
        if (out.isNotEmpty) {
          final merged = _mergeForCodec(out.last, struct);
          if (merged != null) {
            out[out.length - 1] = merged;
            return;
          }
        }
        out.add(struct);
      }

      int? end;
      for (final struct in list) {
        if (struct is YSkip) continue;
        final structEnd = struct.id.clock + struct.length;
        if (end == null) {
          push(struct);
          end = structEnd;
          continue;
        }
        if (structEnd <= end) continue;
        if (struct.id.clock > end) {
          push(YSkip(YId(client, end), struct.id.clock - end));
          push(struct);
        } else if (struct.id.clock < end) {
          push(YStructStore.sliceForCodec(
              struct, end - struct.id.clock, structEnd - end));
        } else {
          push(struct);
        }
        end = structEnd;
      }
      structs.addAll(out);
    }
    return structs;
  }

  /// Codec-level counterpart of Yjs `mergeWith` inside `mergeUpdates`: only
  /// GC+GC and Skip+Skip merge there (`Item.mergeWith` requires the items to
  /// be linked in a document, which decoded update structs never are).
  static YStruct? _mergeForCodec(YStruct left, YStruct right) {
    if (left.id.client != right.id.client ||
        left.id.clock + left.length != right.id.clock) {
      return null;
    }
    if (left is YGC && right is YGC) {
      return YGC(left.id, left.length + right.length);
    }
    if (left is YSkip && right is YSkip) {
      return YSkip(left.id, left.length + right.length);
    }
    return null;
  }

  static void apply(YStructStore store, List<int> bytes) {
    _applyDecoded(store, decode(bytes));
  }

  static void applyV2(YStructStore store, List<int> bytes) {
    _applyDecoded(store, decodeV2(bytes));
  }

  static void applyToDoc(YDoc doc, List<int> bytes,
      {bool v2 = false, Object? origin}) {
    final update = v2 ? decodeV2(bytes) : decode(bytes);
    doc.transact(() {
      // Integrate inside the transaction (Yjs readUpdate), so transaction
      // observers and undo managers see the update's structs as changes.
      final added = _applyDecoded(doc.store, update);
      final ordered = _orderByDependencies(added);
      for (final struct in ordered) {
        if (struct is! YItem) {
          // a GC struct is deleted already: deletions that waited for it
          // are resolved
          if (struct is YGC) {
            doc.store.pendingDeletes
                .remove(struct.id.client, struct.id.clock, struct.length);
          }
          continue;
        }
        // Yjs `getMissing`: items referencing garbage-collected structs are
        // integrated as GC structs.
        if (doc.integrateAsGcIfOrphaned(struct)) continue;
        final wasDeleted = struct.deleted;
        if (wasDeleted) struct.isDeleted = false;
        doc.applyRemoteItem(struct);
        if (wasDeleted) {
          struct.isDeleted = true;
          doc.applyRemoteDelete(struct);
        }
        final ranges = List<YIdRange>.of(
            doc.store.pendingDeletes.clients[struct.id.client] ?? const []);
        for (final range in ranges) {
          final start =
              range.clock > struct.id.clock ? range.clock : struct.id.clock;
          final end = range.end < struct.id.clock + struct.length
              ? range.end
              : struct.id.clock + struct.length;
          if (start >= end) continue;
          doc.applyRemoteDelete(struct,
              offset: start - struct.id.clock, length: end - start);
          doc.store.pendingDeletes.remove(struct.id.client, start, end - start);
          // The struct store must record the deletion too, otherwise the
          // DeleteSet / snapshots diverge from peers that saw the struct
          // before its delete.
          doc.store.deleteRange(YId(struct.id.client, start), end - start);
        }
      }
      for (final entry in update.deleteSet.clients.entries) {
        for (final range in entry.value) {
          var clock = range.clock;
          while (clock < range.end) {
            final struct = _tryGet(doc.store, YId(entry.key, clock));
            if (struct == null) break;
            final available = struct.id.clock + struct.length - clock;
            final take =
                available < range.end - clock ? available : range.end - clock;
            doc.applyRemoteDelete(struct,
                offset: clock - struct.id.clock, length: take);
            clock += take;
          }
        }
      }
    }, origin: origin ?? 'remote', local: false);
  }

  static List<YStruct> _applyDecoded(YStructStore store, YStructUpdate update) {
    final added = <YStruct>[];
    for (final struct in update.structs) {
      // A Skip only marks a clock gap inside a merged update; the structs
      // after it wait in the pending queue until the gap is filled.
      if (struct is YSkip) continue;
      final existing = _tryGet(store, struct.id);
      if (existing != null &&
          existing.id == struct.id &&
          existing.length == struct.length) {
        // Let the store verify duplicate payloads instead of silently
        // accepting a same-clock struct with divergent semantic content.
        added.addAll(store.addOrPend(struct));
        continue;
      }
      added.addAll(store.addOrPend(struct));
    }
    for (final entry in update.deleteSet.clients.entries) {
      for (final range in entry.value) {
        var clock = range.clock;
        while (clock < range.end) {
          final struct = _tryGet(store, YId(entry.key, clock));
          if (struct is YItem) {
            final available = struct.id.clock + struct.length - clock;
            final take =
                available < range.end - clock ? available : range.end - clock;
            if (!struct.deleted) {
              store.deleteRange(YId(entry.key, clock), take);
            }
            clock += take;
          } else if (struct is YGC) {
            // already deleted (garbage collected)
            final available = struct.id.clock + struct.length - clock;
            clock +=
                available < range.end - clock ? available : range.end - clock;
          } else {
            store.pendingDeletes.add(entry.key, clock, 1);
            clock++;
          }
        }
      }
    }
    return added;
  }

  static YStruct? _tryGet(YStructStore store, YId id) {
    final index = store.getIndex(id);
    if (index.index < 0) return null;
    return index.structs[index.index];
  }

  /// Public access to [_orderByDependencies] (used to replay integrated
  /// structs into a lazily declared root type).
  static List<YStruct> orderByDependencies(List<YStruct> structs) =>
      _orderByDependencies(structs);

  /// Orders newly added structs so that causal dependencies (`origin`,
  /// `rightOrigin`, and `YId` `parent`) that appear in the same batch are
  /// materialized before items that reference them.
  static List<YStruct> _orderByDependencies(List<YStruct> structs) {
    if (structs.length <= 1) return structs;
    final inBatch = <YId>{};
    for (final s in structs) {
      for (var i = 0; i < s.length; i++) {
        inBatch.add(YId(s.id.client, s.id.clock + i));
      }
    }
    final remaining = List<YStruct>.of(structs);
    final ordered = <YStruct>[];
    final materialized = <YId>{};

    bool isReady(YStruct s) {
      if (s is! YItem) return true;
      bool depReady(YId? dep) =>
          dep == null || !inBatch.contains(dep) || materialized.contains(dep);
      final parentId = s.parent is YId ? s.parent as YId : null;
      return depReady(parentId) &&
          depReady(s.origin) &&
          depReady(s.rightOrigin);
    }

    while (remaining.isNotEmpty) {
      var progressed = false;
      for (var i = 0; i < remaining.length; i++) {
        final s = remaining[i];
        if (isReady(s)) {
          ordered.add(s);
          for (var k = 0; k < s.length; k++) {
            materialized.add(YId(s.id.client, s.id.clock + k));
          }
          remaining.removeAt(i);
          progressed = true;
          break;
        }
      }
      if (!progressed) {
        final next = remaining.removeAt(0);
        ordered.add(next);
        for (var k = 0; k < next.length; k++) {
          materialized.add(YId(next.id.client, next.id.clock + k));
        }
      }
    }
    return ordered;
  }
}

List<int> encodeStateAsUpdate(YDoc doc, [YStateVector? target]) {
  return YStructUpdateCodec.encode(_diffUpdate(doc, target));
}

List<int> encodeStateAsUpdateV2(YDoc doc, [YStateVector? target]) {
  return YStructUpdateCodec.encodeV2(_diffUpdate(doc, target));
}

/// Encode the state-vector frontier represented by an already encoded update.
List<int> encodeStateVectorFromUpdate(List<int> update) {
  return _stateVectorFromUpdate(YStructUpdateCodec.decode(update)).encode();
}

/// V2 counterpart of [encodeStateVectorFromUpdate].
List<int> encodeStateVectorFromUpdateV2(List<int> update) {
  return _stateVectorFromUpdate(YStructUpdateCodec.decodeV2(update)).encode();
}

/// Yjs `encodeStateVectorFromUpdate`: per client, the end of the contiguous
/// run of structs starting at clock 0 (a Skip or a gap stops the count).
/// DeleteSets do not contribute to the state vector.
YStateVector _stateVectorFromUpdate(YStructUpdate update) {
  final vector = YStateVector();
  final stopped = <int>{};
  final structs = List<YStruct>.of(update.structs)
    ..sort((a, b) {
      final byClient = a.id.client.compareTo(b.id.client);
      return byClient != 0 ? byClient : a.id.clock.compareTo(b.id.clock);
    });
  for (final struct in structs) {
    final client = struct.id.client;
    if (stopped.contains(client)) continue;
    if (struct is YSkip || struct.id.clock != vector[client]) {
      stopped.add(client);
      continue;
    }
    vector[client] = struct.id.clock + struct.length;
  }
  return vector;
}

/// Return the portion of a V1 update strictly after [target].
List<int> diffUpdate(List<int> update, YStateVector target) {
  return YStructUpdateCodec.encode(
      _diffDecoded(YStructUpdateCodec.decode(update), target));
}

/// V2 counterpart of [diffUpdate].
List<int> diffUpdateV2(List<int> update, YStateVector target) {
  return YStructUpdateCodec.encodeV2(
      _diffDecoded(YStructUpdateCodec.decodeV2(update), target));
}

YStructUpdate _diffDecoded(YStructUpdate update, YStateVector target) {
  final structs = <YStruct>[];
  for (final struct in update.structs) {
    final frontier = target[struct.id.client];
    final end = struct.id.clock + struct.length;
    if (end <= frontier) continue;
    if (struct.id.clock < frontier) {
      structs.add(YStructStore.sliceForCodec(
          struct, frontier - struct.id.clock, end - frontier));
    } else {
      structs.add(struct);
    }
  }
  // Yjs `diffUpdate` keeps the whole DeleteSet: deletions are not covered
  // by state vectors, so the receiver may not know them yet.
  return YStructUpdate(structs: structs, deleteSet: update.deleteSet.copy());
}

YStructUpdate _diffUpdate(YDoc doc, YStateVector? target) {
  final structs = <YStruct>[];
  // Like Yjs, structs and deletes still waiting for missing dependencies
  // are part of the encoded state, so they are never lost when the document
  // state is forwarded to another peer.
  final pending = <YStruct>[
    for (final queue in doc.store.pending.values)
      for (final struct in queue)
        if (target == null ||
            struct.id.clock + struct.length > target[struct.id.client])
          target == null || struct.id.clock >= target[struct.id.client]
              ? struct
              : YStructStore.sliceForCodec(
                  struct,
                  target[struct.id.client] - struct.id.clock,
                  struct.id.clock + struct.length - target[struct.id.client]),
  ];
  for (final values in doc.store.clients.values) {
    for (final struct in values) {
      if (target == null ||
          struct.id.clock + struct.length > target[struct.id.client]) {
        if (target == null || struct.id.clock >= target[struct.id.client]) {
          structs.add(struct);
        } else {
          final offset = target[struct.id.client] - struct.id.clock;
          structs.add(YStructStore.sliceForCodec(
              struct, offset, struct.length - offset));
        }
      }
    }
  }
  final deletes = YIdSet();
  for (final entry in doc.store.deleteSet.clients.entries) {
    for (final range in entry.value) {
      deletes.add(entry.key, range.clock, range.length);
    }
  }
  if (pending.isEmpty) {
    return YStructUpdate(structs: structs, deleteSet: deletes);
  }
  final byClient = <int, List<YStruct>>{};
  for (final struct in [...structs, ...pending]) {
    byClient.putIfAbsent(struct.id.client, () => []).add(struct);
  }
  return YStructUpdate(
      structs: YStructUpdateCodec.normalizeStructs(byClient),
      deleteSet: deletes);
}

void applyUpdate(YDoc doc, List<int> update, [Object? origin]) {
  YStructUpdateCodec.applyToDoc(doc, update, origin: origin);
}

void applyUpdateV2(YDoc doc, List<int> update, [Object? origin]) {
  YStructUpdateCodec.applyToDoc(doc, update, v2: true, origin: origin);
}

List<int> mergeUpdates(Iterable<List<int>> updates) =>
    YStructUpdateCodec.merge(updates);

/// V2 counterpart of [mergeUpdates], matching Yjs' `mergeUpdatesV2`.
List<int> mergeUpdatesV2(Iterable<List<int>> updates) =>
    YStructUpdateCodec.mergeV2(updates);

/// Port of Yjs `obfuscateUpdate`: replaces the content of every item while
/// keeping the CRDT structure (ids, origins, lengths, delete set) intact, so
/// buggy documents can be shared without leaking user content.
List<int> obfuscateUpdate(List<int> update,
        {bool formatting = true, bool subdocs = true, bool name = true}) =>
    YStructUpdateCodec.encode(_obfuscate(YStructUpdateCodec.decode(update),
        formatting: formatting, subdocs: subdocs, name: name));

/// V2 counterpart of [obfuscateUpdate].
List<int> obfuscateUpdateV2(List<int> update,
        {bool formatting = true, bool subdocs = true, bool name = true}) =>
    YStructUpdateCodec.encodeV2(_obfuscate(YStructUpdateCodec.decodeV2(update),
        formatting: formatting, subdocs: subdocs, name: name));

YStructUpdate _obfuscate(YStructUpdate update,
    {required bool formatting, required bool subdocs, required bool name}) {
  var i = 0;
  final mapKeyCache = <String, String>{};
  final nodeNameCache = <String, String>{};
  final formattingKeyCache = <String, String>{};
  final formattingValueCache = <String, dynamic>{};
  final structs = <YStruct>[];
  for (final struct in update.structs) {
    if (struct is! YItem) {
      structs.add(struct);
      continue;
    }
    final content = struct.content;
    final dynamic obfuscated = switch (content) {
      YDeletedContent() => content,
      YTypeContent(:final typeRef, :final key) => name && key != null
          ? YTypeContent(typeRef,
              key: nodeNameCache.putIfAbsent(key, () => 'typename-$i'))
          : content,
      YBinaryContent() => YBinaryContent([i & 0xff]),
      YDocContent() =>
        subdocs ? YDocContent('$i', <String, dynamic>{}) : content,
      YEmbedContent() => const YEmbedContent(<String, dynamic>{}),
      YFormatContent(:final key, :final value) => formatting
          ? YFormatContent(
              formattingKeyCache.putIfAbsent(key, () => '$i'),
              value == null
                  ? null
                  : formattingValueCache.putIfAbsent(
                      _formatCacheKey(value), () => {'i': i}))
          : content,
      String() => ('${i % 10}' * content.length),
      YJsonContent() => YJsonContent(List<dynamic>.filled(content.length, i)),
      List() => List<dynamic>.filled(content.length, i),
      _ => throw StateError('Unexpected item content ${content.runtimeType}'),
    };
    final parentSub = struct.parentSub == null
        ? null
        : mapKeyCache.putIfAbsent(struct.parentSub!, () => '$i');
    structs.add(YItem(struct.id, struct.length, obfuscated,
        isDeleted: struct.isDeleted,
        origin: struct.origin,
        rightOrigin: struct.rightOrigin,
        parent: struct.parent,
        parentSub: parentSub));
    i++;
  }
  return YStructUpdate(structs: structs, deleteSet: update.deleteSet);
}

String _formatCacheKey(dynamic value) => jsonEncode(value);

/// Yjs `cloneDoc(ydoc, opts)`: a new document holding the full state of
/// [ydoc] (`applyUpdate(clone, encodeStateAsUpdate(ydoc))`).
YDoc cloneDoc(YDoc ydoc, {int? clientId, String? guid}) {
  final clone = YDoc(clientId: clientId, guid: guid);
  // unified (y-xml) roots cannot be told apart from the update alone
  for (final entry in ydoc.sharedTypes) {
    if (entry.value is YXmlElement) clone.getType(entry.key);
  }
  applyUpdate(clone, encodeStateAsUpdate(ydoc));
  return clone;
}
