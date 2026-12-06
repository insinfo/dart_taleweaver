/// Port of the Yjs v14 `DiffRenderer` and `SnapshotRenderer`
/// (`referencias/yjs-main/src/utils/Renderer.js`).
///
/// [YDiffRenderer] attributes the differences between a base document
/// (`prevDoc`) and a suggestion document (`nextDoc`), keeps itself current
/// while both documents change, syncs base changes into the suggestion doc
/// and (with `suggestionMode == false`) local suggestion-doc changes into
/// the base doc, and accepts / rejects suggestions.
///
/// [YSnapshotRenderer] renders the state of a snapshot (optionally the
/// difference between two snapshots) like the v13 snapshot API.
library;

import 'doc.dart';
import 'id.dart';
import 'ids.dart';
import 'meta.dart';
import 'renderer.dart';
import 'snapshot.dart';
import 'structs.dart';
import 'types.dart';
import 'undo_manager.dart';
import 'update_codec.dart';

/// A mutable `MaybeAttrRange` (Yjs mutates the slice while reading).
class _Range {
  final int clock;
  int len;
  final List<YContentAttribute<dynamic>>? attrs;
  _Range(this.clock, this.len, this.attrs);
}

/// Converts the content of a struct-store item to renderer content.
YRenderContent? _renderContentOfStoreItem(YDoc doc, YItem item) {
  final content = item.content;
  if (content is String) return YRenderString(content);
  if (content is YFormatContent) {
    return YRenderFormat(content.key, content.value);
  }
  if (content is YEmbedContent) return YRenderEmbed(content.value);
  if (content is YDeletedContent) return YRenderDeleted(content.length);
  if (content is YTypeContent) {
    final type = doc.typeForItemId(item.id);
    return doc.resolveParentType(item) is YText
        ? YRenderEmbed(type)
        : YRenderAny([type]);
  }
  if (content is List) return YRenderAny(List<dynamic>.of(content));
  return YRenderAny([content]);
}

/// Yjs `extractAttributions`.
YIdMap<dynamic> _extractAttributions(YIdMap<dynamic>? attrs, YIdSet slice) =>
    attrs == null
        ? createIdMapFromIdSet<dynamic>(slice, [])
        : mergeIdMaps<dynamic>([
            intersectMaps<dynamic>(attrs, slice),
            createIdMapFromIdSet<dynamic>(slice, [])
          ]);

/// Yjs `DiffRenderer`: renders the changes from [prevDoc] to [nextDoc] as
/// attributed content (`{insert: [...]}` / `{delete: [...]}`), optionally
/// with the attributions of a [YContentMap].
class YDiffRenderer extends YAbstractRenderer {
  final YDoc _prevDoc;
  final YDoc _nextDoc;
  final YContentMap<dynamic>? _attributions;

  /// Attributed inserts (the diff of the insert sets).
  YIdMap<dynamic> inserts;

  /// Attributed deletes (the diff of the delete sets).
  YIdMap<dynamic> deletes;

  final YIdSet _prevDocInserts;
  final YIdSet _prevDocDeletes;

  /// While `true` (the default), local changes of the suggestion doc stay
  /// suggestions; otherwise they flow into the base doc.
  bool suggestionMode = true;

  /// Optionally limits the origins that may sync changes to the base doc
  /// when suggestion mode is disabled.
  List<Object?>? suggestionOrigins;

  late final YDocObserver _nextBOH;
  late final YDocObserver _prevBOH;
  late final YEncodedUpdateObserver _prevUpdateListener;
  late final YEncodedUpdateObserver _ndUpdateListener;
  late final YDocObserver _afterTrListener;
  late final YLifecycleObserver _destroyHandler;
  bool _destroyed = false;

  YDiffRenderer._(
      this._prevDoc,
      this._nextDoc,
      this._attributions,
      this.inserts,
      this.deletes,
      this._prevDocInserts,
      this._prevDocDeletes,
      YIdSet attr) {
    attributed = attr;
    _nextBOH = (tr) {
      // update inserts
      final diffInserts = diffIdSet(tr.insertSet, _prevDocInserts);
      insertIntoIdMap(
          inserts, _extractAttributions(_attributions?.inserts, diffInserts));
      // update deletes
      final diffDeletes =
          diffIdSet(diffIdSet(tr.deleteSet, _prevDocDeletes), inserts);
      insertIntoIdMap(
          deletes, _extractAttributions(_attributions?.deletes, diffDeletes));
      insertIntoIdSet(attributed, diffInserts);
      insertIntoIdSet(attributed, diffDeletes);
    };
    _prevBOH = (tr) {
      insertIntoIdSet(_prevDocInserts, tr.insertSet);
      insertIntoIdSet(_prevDocDeletes, tr.deleteSet);
      if (tr.insertSet.clients.length < 2) {
        tr.insertSet.forEach((range, client) {
          inserts.delete(client, range.clock, range.length);
        });
      } else {
        inserts = diffIdMap(inserts, tr.insertSet);
      }
      if (tr.deleteSet.clients.length < 2) {
        tr.deleteSet.forEach((range, client) {
          deletes.delete(client, range.clock, range.length);
        });
      } else {
        deletes = diffIdMap(deletes, tr.deleteSet);
      }
      // evict the accepted/rejected ranges from the coverage set, then
      // re-add whatever the maps still claim
      final evicted = mergeIdSets([tr.insertSet, tr.deleteSet]);
      attributed = diffIdSet(attributed, evicted);
      insertIntoIdSet(attributed, intersectSets(evicted, inserts));
      insertIntoIdSet(attributed, intersectSets(evicted, deletes));
      // fire the "changed attributions" event, excluding items that were
      // added & deleted in the same transaction
      emitChange(
          diffIdSet(mergeIdSets([tr.insertSet, tr.deleteSet]),
              intersectSets(tr.insertSet, tr.deleteSet)),
          tr.origin,
          tr.local);
    };
    // changes from prevDoc always flow into the suggestion doc; changes of
    // the suggestion doc only flow into prevDoc if suggestion mode is off
    _prevUpdateListener = (update, origin, tr) {
      if (!identical(origin, this)) applyUpdate(_nextDoc, update);
    };
    _ndUpdateListener = (update, origin, tr) {
      if (_syncsToBase(tr, origin)) applyUpdate(_prevDoc, update, this);
    };
    _afterTrListener = (tr) {
      // apply deletes on attributed deletes (content that is already
      // deleted, but rendered by the renderer)
      if (_syncsToBase(tr, tr.origin)) {
        final attributedDeletes = tr.meta['attributedDeletes'];
        if (attributedDeletes is YIdSet) {
          _prevDoc.transact(() {
            applyUpdate(
                _prevDoc,
                YStructUpdateCodec.encode(
                    YStructUpdate(deleteSet: attributedDeletes)));
          }, origin: this);
        }
      }
    };
    _destroyHandler = destroy;
    _nextDoc.onBeforeObserverCalls(_nextBOH);
    _prevDoc.onBeforeObserverCalls(_prevBOH);
    _prevDoc.onUpdateV1(_prevUpdateListener);
    _nextDoc.onUpdateV1(_ndUpdateListener);
    _nextDoc.onAfterTransaction(_afterTrListener);
    _nextDoc.onDestroy(_destroyHandler);
    _prevDoc.onDestroy(_destroyHandler);
  }

  /// [attributions]: the attributions to apply to the diff.
  factory YDiffRenderer(YDoc prevDoc, YDoc nextDoc,
      {YContentMap<dynamic>? attributions}) {
    final nextDocInserts = createInsertSetFromStructStore(nextDoc.store, false);
    final prevDocInserts = createInsertSetFromStructStore(prevDoc.store, false);
    final nextDocDeletes = createDeleteSetFromStructStore(nextDoc.store);
    final prevDocDeletes = createDeleteSetFromStructStore(prevDoc.store);
    final insertDiff = diffIdSet(nextDocInserts, prevDocInserts);
    final deleteDiff = diffIdSet(nextDocDeletes, prevDocDeletes);
    return YDiffRenderer._(
        prevDoc,
        nextDoc,
        attributions,
        _extractAttributions(attributions?.inserts, insertDiff),
        _extractAttributions(attributions?.deletes, deleteDiff),
        prevDocInserts,
        prevDocDeletes,
        mergeIdSets([insertDiff, deleteDiff]));
  }

  bool _syncsToBase(YTransaction tr, Object? origin) =>
      !suggestionMode &&
      tr.local &&
      (suggestionOrigins == null || suggestionOrigins!.any((o) => o == origin));

  @override
  bool hasItem(YRenderItem item) =>
      attributed.intersects(item.id.client, item.id.clock, item.length);

  @override
  void destroy() {
    if (_destroyed) return;
    _destroyed = true;
    super.destroy();
    _nextDoc.offDestroy(_destroyHandler);
    _prevDoc.offDestroy(_destroyHandler);
    _nextDoc.offBeforeObserverCalls(_nextBOH);
    _prevDoc.offBeforeObserverCalls(_prevBOH);
    _prevDoc.offUpdateV1(_prevUpdateListener);
    _nextDoc.offUpdateV1(_ndUpdateListener);
    _nextDoc.offAfterTransaction(_afterTrListener);
  }

  /// Yjs `acceptAllChanges`: applies the whole suggestion doc to the base.
  void acceptAllChanges() {
    applyUpdate(_prevDoc, encodeStateAsUpdate(_nextDoc));
  }

  /// Yjs `rejectAllChanges`: applies the suggestion doc to the base doc and
  /// reverts the result in the same transaction.
  void rejectAllChanges() {
    _prevDoc.transact(() {
      final insertsBefore =
          createInsertSetFromStructStore(_prevDoc.store, false);
      final deletesBefore = createDeleteSetFromStructStore(_prevDoc.store);
      applyUpdate(_prevDoc, encodeStateAsUpdate(_nextDoc));
      final trInserts = diffIdSet(
          createInsertSetFromStructStore(_prevDoc.store, false), insertsBefore);
      final trDeletes = diffIdSet(
          createDeleteSetFromStructStore(_prevDoc.store), deletesBefore);
      final um = YUndoManager(_prevDoc);
      um.pushUndoStackItem(
          YUndoStackItem(insertions: trInserts, deletions: trDeletes));
      um.undo();
      um.dispose();
    });
  }

  /// Yjs `acceptChanges(start, end)`: accepts the suggestions around the
  /// item range `[start, end]`.
  void acceptChanges(YId start, [YId? end]) {
    final collected = _collectSuggestedChanges(start, end ?? start, true);
    final update = intersectUpdateWithContentIds(encodeStateAsUpdate(_nextDoc),
        createContentIds(collected.inserts, collected.deletes));
    applyUpdate(_prevDoc, update);
  }

  /// Yjs `rejectChanges(start, end)`: reverts the suggestions around the
  /// item range `[start, end]` in the suggestion doc.
  void rejectChanges(YId start, [YId? end]) {
    _nextDoc.transact(() {
      final collected = _collectSuggestedChanges(start, end ?? start, false);
      final um = YUndoManager(_nextDoc);
      um.pushUndoStackItem(YUndoStackItem(
          insertions: collected.inserts, deletions: collected.deletes));
      um.undo();
      um.dispose();
    });
    acceptChanges(start, end);
  }

  /// The item list (of the suggestion doc) holding [id], and the index of
  /// the item containing it.
  (List<YRenderItem>, int)? _siblingsOf(YId id) {
    final entry = _nextDoc.store.getIndex(id);
    if (entry.index < 0) return null;
    final struct = entry.structs[entry.index];
    if (struct is! YItem) return null;
    final parent = _nextDoc.resolveParentType(struct);
    final List<YRenderItem> items = switch (parent) {
      YText() => parent.renderItems().toList(),
      YArray() => parent.renderItems().toList(),
      _ => const [],
    };
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item.id.client == id.client &&
          id.clock >= item.id.clock &&
          id.clock < item.id.clock + item.length) {
        return (items, i);
      }
    }
    return null;
  }

  /// Yjs `collectSuggestedChanges` (without the gc'd-content refill: the
  /// Dart port keeps deleted content).
  YContentIds _collectSuggestedChanges(YId start, YId end, bool collectAll) {
    final insertsOut = createIdSet();
    final deletesOut = createIdSet();
    final found = _siblingsOf(start);
    if (found == null) return createContentIds(insertsOut, deletesOut);
    final (items, startIndex) = found;
    var endIndex = -1;
    if (start == end) {
      endIndex = startIndex;
    } else {
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        if (item.id.client == end.client &&
            end.clock >= item.id.clock &&
            end.clock < item.id.clock + item.length) {
          endIndex = i;
          break;
        }
      }
    }
    // make sure to collect suggestions until all formats are closed
    final openedCollectedFormats = <String>{};
    var i = startIndex;
    // walk to the left and find the first un-attributed rendered change
    while (i > 0) {
      i--;
      final item = items[i];
      final content = item.content;
      if (content is YRenderFormat && content.value == null) {
        i++;
        break;
      }
      if (!item.deleted) {
        final slice = inserts.slice(item.id.client, item.id.clock, item.length);
        if (slice.any((s) => s.attrs == null)) {
          for (var j = slice.length - 1; j >= 0; j--) {
            final s = slice[j];
            if (s.attrs == null) break;
            insertsOut.add(item.id.client, s.clock, s.length);
          }
          i++;
          break;
        }
      }
    }
    var foundEndItem = false;
    itemLoop:
    while (i < items.length) {
      final item = items[i];
      final itemClient = item.id.client;
      final slice = (item.deleted ? deletes : inserts)
          .slice(itemClient, item.id.clock, item.length);
      foundEndItem = foundEndItem || i == endIndex;
      if (item.deleted) {
        for (var j = slice.length - 1; j >= 0; j--) {
          final s = slice[j];
          if (s.attrs != null || collectAll) {
            deletesOut.add(itemClient, s.clock, s.length);
            if (collectAll) {
              // in case the item has been added and deleted
              insertsOut.add(itemClient, s.clock, s.length);
            }
          }
        }
      } else {
        final content = item.content;
        if (content is YRenderFormat) {
          if (content.value == null) {
            openedCollectedFormats.remove(content.key);
          } else {
            openedCollectedFormats.add(content.key);
          }
        }
        for (final s in slice) {
          if (s.attrs != null) {
            insertsOut.add(itemClient, s.clock, s.length);
          } else if (foundEndItem && openedCollectedFormats.isEmpty) {
            break itemLoop;
          }
        }
      }
      i++;
    }
    return createContentIds(insertsOut, deletesOut);
  }

  YRenderContent? _prevContent(int client, int clock) {
    // the retrieved item is never more fragmented than the newer item
    final entry = _prevDoc.store.getIndex(YId(client, clock));
    if (entry.index < 0) return null;
    final prevItem = entry.structs[entry.index];
    if (prevItem is! YItem) return null;
    var content = _renderContentOfStoreItem(_prevDoc, prevItem);
    if (content == null) return null;
    final diffStart = clock - prevItem.id.clock;
    if (prevItem.length > 1) content = content.copy();
    if (diffStart > 0) content = content.splice(diffStart);
    return content;
  }

  @override
  void readContent(List<YAttributedContent<dynamic>> contents, int client,
      int clock, bool deleted, YRenderContent content, int shouldRender) {
    final slice = [
      for (final s
          in (deleted ? deletes : inserts).slice(client, clock, content.length))
        _Range(s.clock, s.length, s.attrs)
    ];
    YRenderContent? rest = slice.length == 1 ? content : content.copy();
    for (var i = 0; i < slice.length; i++) {
      final s = slice[i];
      if (rest == null || rest is YRenderDeleted) {
        if ((shouldRender == 0 && s.attrs == null) ||
            inserts.has(client, s.clock)) {
          continue;
        }
        rest = _prevContent(client, s.clock);
        if (rest == null) continue;
      }
      final c = rest;
      final clen = c.length;
      if (clen < s.len) {
        slice.insert(i + 1, _Range(s.clock + clen, s.len - clen, s.attrs));
        s.len = clen;
      }
      rest = s.len < clen ? c.splice(s.len) : null;
      // mode 3 (fresh content deleted in the same transaction) renders only
      // where the renderer attributes it
      if (!deleted ||
          s.attrs != null ||
          (shouldRender != 0 && shouldRender != 3)) {
        contents.add(YAttributedContent<dynamic>(
            c, s.clock, deleted, s.attrs, shouldRender));
      }
    }
  }

  @override
  int contentLength(YRenderItem item) {
    if (!item.deleted) {
      return item.content.isCountable ? item.length : 0;
    }
    final cs = <YAttributedContent<dynamic>>[];
    readContent(cs, item.id.client, item.id.clock, true, item.content, 0);
    return cs.fold(
        0,
        (cnt, c) =>
            cnt +
            ((c.attrs != null && c.content.isCountable)
                ? c.content.length
                : 0));
  }
}

/// Yjs `createDiffRenderer(prevDoc, nextDoc, { attributions })`.
YDiffRenderer createDiffRenderer(YDoc prevDoc, YDoc nextDoc,
        {YContentMap<dynamic>? attributions}) =>
    YDiffRenderer(prevDoc, nextDoc, attributions: attributions);

/// Yjs `SnapshotRenderer`: renders the state of [nextSnapshot], attributing
/// the changes since [prevSnapshot] (content inserted after it renders as
/// `{insert: []}`, content deleted since as `{delete: []}`).
class YSnapshotRenderer extends YAbstractRenderer {
  final YSnapshot prevSnapshot;
  final YSnapshot nextSnapshot;
  late final YIdMap<dynamic> attrs;

  YSnapshotRenderer(this.prevSnapshot, this.nextSnapshot) {
    final change = createContentAttribute<dynamic>('change', '');
    final inserts = createIdMap<dynamic>();
    final deletes = createIdMapFromIdSet<dynamic>(
        diffIdSet(nextSnapshot.deleteSet, prevSnapshot.deleteSet), [change]);
    nextSnapshot.stateVector.clocks.forEach((client, clock) {
      final prevClock = prevSnapshot.stateVector[client];
      // content included in prevSnapshot renders without attributes
      inserts.add(client, 0, prevClock, []);
      // content after prevSnapshot renders as "inserted"
      inserts.add(client, prevClock, clock - prevClock, [change]);
    });
    attrs = mergeIdMaps<dynamic>(
        [diffIdMap<dynamic>(inserts, prevSnapshot.deleteSet), deletes]);
    attributed = createIdSetFromIdMap(attrs);
  }

  @override
  bool hasItem(YRenderItem item) =>
      // claim future content: `readContent` hides it
      nextSnapshot.stateVector[item.id.client] < item.id.clock + item.length ||
      attributed.intersects(item.id.client, item.id.clock, item.length);

  @override
  void readContent(List<YAttributedContent<dynamic>> contents, int client,
      int clock, bool deleted, YRenderContent content, int shouldRender) {
    final sv = nextSnapshot.stateVector[client];
    // future item that should not be displayed
    if (sv <= clock) return;
    final slice = attrs.slice(client, clock, content.length);
    var rest = slice.length == 1 ? content : content.copy();
    for (final s in slice) {
      final isDeleted = nextSnapshot.deleteSet.has(client, s.clock);
      final nonExistent = sv <= s.clock;
      final c = rest;
      if (s.length < c.length) rest = c.splice(s.length);
      if (nonExistent) continue;
      final sAttrs = s.attrs;
      if (shouldRender != 0 ||
          !isDeleted ||
          (sAttrs != null && sAttrs.isNotEmpty)) {
        List<YContentAttribute<dynamic>>? attrsWithoutChange =
            sAttrs?.where((attr) => attr.name != 'change').toList();
        if (sAttrs != null && sAttrs.isEmpty) attrsWithoutChange = null;
        contents.add(YAttributedContent<dynamic>(
            c, s.clock, isDeleted, attrsWithoutChange, shouldRender));
      }
    }
  }

  @override
  int contentLength(YRenderItem item) => item.content.isCountable
      ? (item.deleted
          ? attrs
              .sliceId(item.id, item.length)
              .fold(0, (len, s) => s.attrs != null ? len + s.length : len)
          : item.length)
      : 0;
}

/// Yjs `createSnapshotRenderer(prevSnapshot, nextSnapshot = prevSnapshot)`.
YSnapshotRenderer createSnapshotRenderer(YSnapshot prevSnapshot,
        [YSnapshot? nextSnapshot]) =>
    YSnapshotRenderer(prevSnapshot, nextSnapshot ?? prevSnapshot);
