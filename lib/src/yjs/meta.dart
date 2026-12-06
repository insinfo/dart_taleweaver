/// Port of `referencias/yjs-main/src/utils/meta.js` (Yjs v14 "meta API":
/// [YContentIds] / [YContentMap]) and of the content-id helpers of
/// `updates.js` (`createContentIdsFromUpdate`,
/// `intersectUpdateWithContentIds`).
library;

import 'doc.dart';
import 'id.dart';
import 'ids.dart';
import 'structs.dart';
import 'update_codec.dart';

/// Common view of [YContentIds] and [YContentMap].
abstract interface class YContentRanges {
  YIdRangeSource get inserts;
  YIdRangeSource get deletes;
}

/// Yjs `ContentIds`: `{ inserts: IdSet, deletes: IdSet }`.
class YContentIds implements YContentRanges {
  @override
  final YIdSet inserts;
  @override
  final YIdSet deletes;
  YContentIds(this.inserts, this.deletes);
}

/// Yjs `ContentMap`: `{ inserts: IdMap, deletes: IdMap }`.
class YContentMap<T> implements YContentRanges {
  @override
  final YIdMap<T> inserts;
  @override
  final YIdMap<T> deletes;
  YContentMap(this.inserts, this.deletes);
}

YContentIds createContentIds([YIdSet? inserts, YIdSet? deletes]) =>
    YContentIds(inserts ?? YIdSet(), deletes ?? YIdSet());

YContentIds createContentIdsFromContentMap(YContentMap<dynamic> contentMap) =>
    createContentIds(createIdSetFromIdMap(contentMap.inserts),
        createIdSetFromIdMap(contentMap.deletes));

/// Yjs `createContentIdsFromDoc`. With [insertsContainDeletes] the inserts
/// include content the doc already deleted (a full structural snapshot);
/// otherwise only the currently visible content.
YContentIds createContentIdsFromDoc(YDoc ydoc, bool insertsContainDeletes) =>
    createContentIds(
        createInsertSetFromStructStore(ydoc.store, !insertsContainDeletes),
        createDeleteSetFromStructStore(ydoc.store));

YContentIds createContentIdsFromDocDiff(YDoc ydocPrev, YDoc ydocNext) =>
    excludeContentIds(createContentIdsFromDoc(ydocPrev, true),
        createContentIdsFromDoc(ydocNext, true));

YContentIds excludeContentIds(
        YContentIds content, YContentRanges excludeContent) =>
    createContentIds(diffIdSet(content.inserts, excludeContent.inserts),
        diffIdSet(content.deletes, excludeContent.deletes));

YContentMap<T> excludeContentMap<T>(
        YContentMap<T> content, YContentRanges excludeContent) =>
    createContentMap<T>(diffIdMap(content.inserts, excludeContent.inserts),
        diffIdMap(content.deletes, excludeContent.deletes));

YContentMap<T> mergeContentMaps<T>(List<YContentMap<T>> contents) =>
    createContentMap<T>(mergeIdMaps([for (final c in contents) c.inserts]),
        mergeIdMaps([for (final c in contents) c.deletes]));

YContentIds mergeContentIds(List<YContentIds> contents) => createContentIds(
    mergeIdSets([for (final c in contents) c.inserts]),
    mergeIdSets([for (final c in contents) c.deletes]));

YContentMap<T> createContentMap<T>([YIdMap<T>? inserts, YIdMap<T>? deletes]) =>
    YContentMap<T>(inserts ?? YIdMap<T>(), deletes ?? YIdMap<T>());

YContentMap<T> createContentMapFromContentIds<T>(
        YContentIds contentIds, List<YContentAttribute<T>> insertAttrs,
        [List<YContentAttribute<T>>? deleteAttrs]) =>
    createContentMap<T>(createIdMapFromIdSet(contentIds.inserts, insertAttrs),
        createIdMapFromIdSet(contentIds.deletes, deleteAttrs ?? insertAttrs));

void writeContentIds(YIdSetEncoder encoder, YContentIds contentIds) {
  writeIdSet(encoder, contentIds.inserts);
  writeIdSet(encoder, contentIds.deletes);
}

List<int> encodeContentIds(YContentIds contentIds) {
  final encoder = IdSetEncoderV2();
  writeContentIds(encoder, contentIds);
  return encoder.toBytes();
}

YContentIds readContentIds(YIdSetDecoder decoder) =>
    createContentIds(readIdSet(decoder), readIdSet(decoder));

YContentIds decodeContentIds(List<int> buf) =>
    readContentIds(IdSetDecoderV2(buf));

void writeContentMap(YIdSetEncoder encoder, YContentMap<dynamic> contentMap) {
  writeIdMap(encoder, contentMap.inserts);
  writeIdMap(encoder, contentMap.deletes);
}

YContentMap<dynamic> readContentMap(YIdSetDecoder decoder) =>
    createContentMap<dynamic>(readIdMap(decoder), readIdMap(decoder));

List<int> encodeContentMap(YContentMap<dynamic> contentMap) {
  final encoder = IdSetEncoderV2();
  writeContentMap(encoder, contentMap);
  return encoder.toBytes();
}

YContentMap<dynamic> decodeContentMap(List<int> buf) =>
    readContentMap(IdSetDecoderV2(buf));

YContentMap<T> intersectContentMap<T>(
        YContentMap<T> mapA, YContentRanges mapB) =>
    createContentMap<T>(intersectMaps(mapA.inserts, mapB.inserts),
        intersectMaps(mapA.deletes, mapB.deletes));

YContentIds intersectContentIds(YContentIds setA, YContentRanges setB) =>
    createContentIds(intersectSets(setA.inserts, setB.inserts),
        intersectSets(setA.deletes, setB.deletes));

YContentMap<T> filterContentMap<T>(
        YContentMap<T> contentMap,
        bool Function(List<YContentAttribute<T>> attrs) insertPredicate,
        bool Function(List<YContentAttribute<T>> attrs) deletePredicate) =>
    createContentMap<T>(filterIdMap(contentMap.inserts, insertPredicate),
        filterIdMap(contentMap.deletes, deletePredicate));

YStructUpdate _decode(List<int> update, bool v2) => v2
    ? YStructUpdateCodec.decodeV2(update)
    : YStructUpdateCodec.decode(update);

/// Yjs `createContentIdsFromUpdateV2`.
YContentIds createContentIdsFromUpdateV2(List<int> update) =>
    _contentIdsFromDecoded(_decode(update, true));

/// Yjs `createContentIdsFromUpdate` (V1 update).
YContentIds createContentIdsFromUpdate(List<int> update) =>
    _contentIdsFromDecoded(_decode(update, false));

YContentIds _contentIdsFromDecoded(YStructUpdate decoded) {
  final inserts = YIdSet();
  for (final struct in decoded.structs) {
    if (struct is YSkip) continue;
    inserts.add(struct.id.client, struct.id.clock, struct.length);
  }
  return YContentIds(inserts, decoded.deleteSet);
}

/// Yjs `intersectUpdateWithContentIdsV2`: keeps only the structs (sliced)
/// whose ids are in `contentIds.inserts` and only the deletions in
/// `contentIds.deletes`. Gaps inside a client's selection become Skips.
List<int> intersectUpdateWithContentIdsV2(
        List<int> update, YContentIds contentIds) =>
    _intersectUpdate(update, contentIds, true);

/// Yjs `intersectUpdateWithContentIds` (V1 update).
List<int> intersectUpdateWithContentIds(
        List<int> update, YContentIds contentIds) =>
    _intersectUpdate(update, contentIds, false);

List<int> _intersectUpdate(List<int> update, YContentIds contentIds, bool v2) {
  final decoded = _decode(update, v2);
  final inserts = contentIds.inserts;
  final out = <YStruct>[];
  final structs = [
    for (final s in decoded.structs)
      if (s is! YSkip) s
  ];
  var i = 0;
  while (i < structs.length) {
    final currClientId = structs[i].id.client;
    var nextClock = structs[i].id.clock;
    var firstWrite = false;
    while (i < structs.length && structs[i].id.client == currClientId) {
      final curr = structs[i];
      for (final slice
          in inserts.slice(currClientId, curr.id.clock, curr.length)) {
        if (!slice.exists) continue;
        final skipLen = slice.clock - nextClock;
        if (skipLen > 0 && firstWrite) {
          out.add(YSkip(YId(currClientId, nextClock), skipLen));
        }
        final offset = slice.clock - curr.id.clock;
        out.add(offset == 0 && slice.length == curr.length
            ? curr
            : YStructStore.sliceForCodec(curr, offset, slice.length));
        nextClock = slice.clock + slice.length;
        firstWrite = true;
      }
      i++;
    }
  }
  final filtered = YStructUpdate(
      structs: out,
      deleteSet: intersectSets(decoded.deleteSet, contentIds.deletes));
  return v2
      ? YStructUpdateCodec.encodeV2(filtered)
      : YStructUpdateCodec.encode(filtered);
}
