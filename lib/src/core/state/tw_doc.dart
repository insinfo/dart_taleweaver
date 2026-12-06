/// Document-model container that replaces Yjs (Y.Doc).
///
/// This is the core data store for the Taleweaver document model.
/// It maintains named maps for blocks, embed contents, template contents,
/// list definitions, comments, suggestions, and metadata.
///
/// Unlike the original TypeScript which uses Yjs CRDTs for real-time
/// collaboration, this implementation uses simple Dart maps with a
/// transaction system for batched mutations and dirty tracking.
library;

import 'dart:async';

import 'block_id.dart';
import 'break_tags.dart';
import 'inline_content.dart';
import 'undo/flow_step.dart';

final Object _transactionOriginZoneKey = Object();

/// Runs synchronous/asynchronous document work with an ambient transaction
/// origin, matching the TypeScript collaboration helper.
R runWithTransactionOrigin<R>(String? origin, R Function() action) {
  return runZoned(action, zoneValues: {_transactionOriginZoneKey: origin});
}

String? get ambientTransactionOrigin =>
    Zone.current[_transactionOriginZoneKey] as String?;

// ---------------------------------------------------------------------------
// TwDoc — Document container
// ---------------------------------------------------------------------------

/// One logged document-changing transaction (see [TwDoc.transactionsSince]).
class TwTransactionRecord {
  /// The document revision this transaction produced.
  final int revision;

  /// The entry ids the transaction changed (blocks, embed / template
  /// contents; the root id stands for a side-table or meta change).
  final Set<String> dirtyIds;

  /// The transaction origin, if any.
  final String? origin;

  /// How the transaction moved the characters of the inline-bearing blocks
  /// it changed, per block tree (blocks, embed contents, template contents),
  /// as steps applied in order; `null` for a tree whose characters did not
  /// move.
  final List<List<FlowStep>?> flows;

  const TwTransactionRecord(
    this.revision,
    this.dirtyIds,
    this.origin, [
    this.flows = const [null, null, null],
  ]);

  /// This record as a `(revision, flows)` pair for [trackUnits].
  (int, List<List<FlowStep>?>) get steps => (revision, flows);
}

/// Callback invoked after a transaction completes.
typedef AfterTransactionCallback = void Function(
  Set<String> dirtyBlockIds,
  String? origin,
);

/// The core document data container, replacing Y.Doc from Yjs.
///
/// Maintains named maps for the document's various data stores and supports
/// transactions that batch mutations with dirty tracking.
class TwDoc {
  /// Block tree: blockId → block field map.
  final Map<String, Map<String, dynamic>> blocks = {};

  /// Embed content trees (footnote bodies, etc.): blockId → block field map.
  final Map<String, Map<String, dynamic>> embedContents = {};

  /// Template content trees (headers/footers): blockId → block field map.
  final Map<String, Map<String, dynamic>> templateContents = {};

  /// List definitions: listId → list config map.
  final Map<String, Map<String, dynamic>> listDefs = {};

  /// Comments side-table: commentId → comment record map.
  final Map<String, Map<String, dynamic>> comments = {};

  /// Suggestions side-table: suggestionId → suggestion record map.
  final Map<String, Map<String, dynamic>> suggestions = {};

  /// Metadata: immutable document-level fields (e.g. rootId).
  final Map<String, dynamic> meta = {};

  /// After-transaction listeners.
  final List<AfterTransactionCallback> _afterTransactionListeners = [];

  /// Whether we're currently inside a transaction.
  bool _inTransaction = false;

  /// The current transaction's origin (if any).
  String? _transactionOrigin;

  /// Dirty block IDs accumulated during the current transaction.
  final Set<String> _transactionDirtyIds = {};

  /// Monotonic revision of observable document mutations.
  ///
  /// A [State] intentionally creates fresh snapshot wrappers for cursor-only
  /// changes, so wrapper identity cannot distinguish selection movement from
  /// a real document write. Browser hosts use this revision to avoid treating
  /// a caret move as an unsaved content change.
  int _revision = 0;

  int get revision => _revision;

  /// Bounded log of the most recent document-changing transactions: their
  /// revision and dirty entry ids. Lets an undo manager learn which entries
  /// were touched by transactions it did not record (a peer's edit, an
  /// untracked proposal) without registering a listener.
  final List<TwTransactionRecord> _log = [];

  /// Maximum number of [TwTransactionRecord]s kept by [transactionsSince].
  static const int transactionLogCapacity = 4096;

  /// The logged transactions with a revision greater than [revision], oldest
  /// first, or `null` when the log no longer reaches back that far.
  List<TwTransactionRecord>? transactionsSince(int revision) {
    if (revision >= _revision) return const [];
    if (_log.isEmpty || _log.first.revision > revision + 1) return null;
    final out = <TwTransactionRecord>[];
    for (var i = _log.length - 1; i >= 0; i--) {
      final record = _log[i];
      if (record.revision <= revision) break;
      out.add(record);
    }
    return out.reversed.toList(growable: false);
  }

  Map<String, Map<String, dynamic>>? _beforeBlocks;
  Map<String, Map<String, dynamic>>? _beforeEmbedContents;
  Map<String, Map<String, dynamic>>? _beforeTemplateContents;
  Map<String, Map<String, dynamic>>? _beforeListDefs;
  Map<String, Map<String, dynamic>>? _beforeComments;
  Map<String, Map<String, dynamic>>? _beforeSuggestions;
  Map<String, dynamic>? _beforeMeta;

  /// Nesting depth for transactions (supports nested transact calls).
  int _transactionDepth = 0;

  TwDoc();

  /// Register a listener called after each top-level transaction.
  void onAfterTransaction(AfterTransactionCallback callback) {
    _afterTransactionListeners.add(callback);
  }

  /// Remove an after-transaction listener.
  void offAfterTransaction(AfterTransactionCallback callback) {
    _afterTransactionListeners.remove(callback);
  }

  /// Whether a transaction is currently in progress.
  bool get inTransaction => _inTransaction;

  /// The current transaction's origin, if any.
  String? get transactionOrigin => _transactionOrigin;

  /// Execute [fn] within a transaction.
  ///
  /// Mutations within [fn] are batched. Dirty block IDs are accumulated
  /// and emitted to listeners when the outermost transaction completes.
  ///
  /// [origin] is an optional transaction origin string for filtering
  /// (e.g., 'suggestion-resolve' transactions are excluded from undo).
  void transact(void Function() fn, {String? origin}) {
    _transactionDepth++;
    final wasInTransaction = _inTransaction;
    _inTransaction = true;
    if (_transactionDepth == 1) {
      _transactionOrigin = origin ?? ambientTransactionOrigin;
      _transactionDirtyIds.clear();
      _flowOverride = null;
      _beforeBlocks = snapshotBlocks();
      _beforeEmbedContents = snapshotEmbedContents();
      _beforeTemplateContents = snapshotTemplateContents();
      _beforeListDefs = snapshotListDefs();
      _beforeComments = snapshotComments();
      _beforeSuggestions = snapshotSuggestions();
      _beforeMeta = Map<String, dynamic>.from(_deepClone(meta) as Map);
    }

    try {
      fn();
    } finally {
      _transactionDepth--;
      if (_transactionDepth == 0) {
        final documentChanged = _captureTreeChanges();
        _inTransaction = false;
        final dirtyIds =
            documentChanged ? Set<String>.of(_transactionDirtyIds) : <String>{};
        final txOrigin = _transactionOrigin;
        if (documentChanged) {
          _revision++;
          _log.add(TwTransactionRecord(
              _revision, dirtyIds, txOrigin, _flowSteps(dirtyIds)));
          if (_log.length > transactionLogCapacity) {
            _log.removeRange(0, _log.length - transactionLogCapacity);
          }
        }
        _transactionDirtyIds.clear();
        _transactionOrigin = null;
        _flowOverride = null;
        _beforeBlocks = null;
        _beforeEmbedContents = null;
        _beforeTemplateContents = null;
        _beforeListDefs = null;
        _beforeComments = null;
        _beforeSuggestions = null;
        _beforeMeta = null;

        // Notify listeners.
        if (!wasInTransaction) {
          for (final listener in _afterTransactionListeners) {
            listener(dirtyIds, txOrigin);
          }
        }
      }
    }
  }

  /// Explicit flow steps for the current transaction (see
  /// [overrideFlowSteps]).
  List<List<FlowStep>?>? _flowOverride;

  /// Declare how the current transaction moves characters, per block tree,
  /// instead of letting the document diff its before / after states (an undo
  /// knows exactly which characters it removes and which it brings back; a
  /// diff can only guess among identical neighbours). A `null` tree entry is
  /// still diffed. Only valid inside [transact].
  void overrideFlowSteps(List<List<FlowStep>?> flows) {
    _flowOverride = flows;
  }

  /// The [FlowStep]s of the transaction ending now (before-state: the
  /// transaction's start snapshots).
  List<List<FlowStep>?> _flowSteps(Set<String> dirtyIds) {
    final root = meta['rootId'];
    final rootId = root is String ? root : null;
    final override = _flowOverride;
    List<FlowStep>? step(int tree, Map<String, Map<String, dynamic>>? before,
        Map<String, Map<String, dynamic>> after) {
      final explicit =
          override != null && tree < override.length ? override[tree] : null;
      if (explicit != null) return explicit;
      if (before == null) return null;
      final computed = computeFlowStep(
        MapTableView(before),
        MapTableView(after),
        dirtyIds,
        rootId,
        _deepEqual,
      );
      return computed == null ? null : [computed];
    }

    return [
      step(0, _beforeBlocks, blocks),
      step(1, _beforeEmbedContents, embedContents),
      step(2, _beforeTemplateContents, templateContents),
    ];
  }

  /// Mark a block ID as dirty within the current transaction.
  ///
  /// Called by state-layer mutation code whenever a block is created,
  /// modified, or deleted.
  void markDirty(String blockId) {
    _transactionDirtyIds.add(blockId);
  }

  /// Diffs all serializable document stores and returns whether the document
  /// truly changed. `markDirty` is intentionally not enough for this decision:
  /// callers may touch a value and put it back inside one transaction.
  bool _captureTreeChanges() {
    var documentChanged = false;
    final before = <String, Map<String, Map<String, dynamic>>?>{
      'blocks': _beforeBlocks,
      'embedContents': _beforeEmbedContents,
      'templateContents': _beforeTemplateContents,
    };
    final after = <String, Map<String, Map<String, dynamic>>>{
      'blocks': blocks,
      'embedContents': embedContents,
      'templateContents': templateContents,
    };
    for (final name in before.keys) {
      final oldTable = before[name];
      final newTable = after[name]!;
      if (oldTable == null) continue;
      for (final id in {...oldTable.keys, ...newTable.keys}) {
        if (!_deepEqual(oldTable[id], newTable[id])) {
          documentChanged = true;
          _transactionDirtyIds.add(id);
        }
      }
    }

    // Side tables are observable document state too. They do not map one to
    // one to a render block, so a change invalidates the root rather than
    // leaking comment/list/suggestion IDs into the block cache. This matters
    // especially for undo/redo, which restores these tables wholesale.
    final sideTablesChanged = !_deepEqual(_beforeListDefs, listDefs) ||
        !_deepEqual(_beforeComments, comments) ||
        !_deepEqual(_beforeSuggestions, suggestions) ||
        !_deepEqual(_beforeMeta, meta);
    if (sideTablesChanged) {
      documentChanged = true;
      final root = meta['rootId'];
      _transactionDirtyIds
          .add(root is String && root.isNotEmpty ? root : '__document__');
    }
    return documentChanged;
  }

  // -------------------------------------------------------------------------
  // Block operations — convenience wrappers
  // -------------------------------------------------------------------------

  /// Get a block's field map, or null if not found.
  Map<String, dynamic>? getBlockMap(String blockId) => blocks[blockId];

  /// Set a block's complete field map.
  void setBlockMap(String blockId, Map<String, dynamic> fields) {
    blocks[blockId] = fields;
    markDirty(blockId);
  }

  /// Delete a block.
  void deleteBlock(String blockId) {
    blocks.remove(blockId);
    markDirty(blockId);
  }

  /// Update a single field of a block.
  void setBlockField(String blockId, String field, dynamic value) {
    final map = blocks[blockId];
    if (map != null) {
      map[field] = value;
      markDirty(blockId);
    }
  }

  /// Get a single field from a block, or null.
  dynamic getBlockField(String blockId, String field) {
    return blocks[blockId]?[field];
  }

  // -------------------------------------------------------------------------
  // Embed content operations
  // -------------------------------------------------------------------------

  Map<String, dynamic>? getEmbedContentMap(String blockId) =>
      embedContents[blockId];

  void setEmbedContentMap(String blockId, Map<String, dynamic> fields) {
    embedContents[blockId] = fields;
    markDirty(blockId);
  }

  void deleteEmbedContent(String blockId) {
    embedContents.remove(blockId);
    markDirty(blockId);
  }

  // -------------------------------------------------------------------------
  // Template content operations
  // -------------------------------------------------------------------------

  Map<String, dynamic>? getTemplateContentMap(String blockId) =>
      templateContents[blockId];

  void setTemplateContentMap(String blockId, Map<String, dynamic> fields) {
    templateContents[blockId] = fields;
    markDirty(blockId);
  }

  void deleteTemplateContent(String blockId) {
    templateContents.remove(blockId);
    markDirty(blockId);
  }

  // -------------------------------------------------------------------------
  // Snapshot: take a deep copy of all maps (for undo)
  // -------------------------------------------------------------------------

  /// Take a deep-copy snapshot of all block data (for undo).
  Map<String, Map<String, dynamic>> snapshotBlocks() {
    return _deepCopyTable(blocks);
  }

  /// Take a deep-copy snapshot of embed contents.
  Map<String, Map<String, dynamic>> snapshotEmbedContents() {
    return _deepCopyTable(embedContents);
  }

  /// Take a deep-copy snapshot of template contents.
  Map<String, Map<String, dynamic>> snapshotTemplateContents() {
    return _deepCopyTable(templateContents);
  }

  /// Take a deep-copy snapshot of list defs.
  Map<String, Map<String, dynamic>> snapshotListDefs() {
    return _deepCopyTable(listDefs);
  }

  /// Take a deep-copy snapshot of comments.
  Map<String, Map<String, dynamic>> snapshotComments() {
    return _deepCopyTable(comments);
  }

  /// Take a deep-copy snapshot of suggestions.
  Map<String, Map<String, dynamic>> snapshotSuggestions() {
    return _deepCopyTable(suggestions);
  }

  /// Take a deep-copy snapshot of document-level metadata.
  Map<String, dynamic> snapshotMeta() =>
      Map<String, dynamic>.from(_deepClone(meta) as Map);

  /// Restore blocks from a snapshot.
  void restoreBlocks(Map<String, Map<String, dynamic>> snapshot) {
    blocks.clear();
    for (final entry in snapshot.entries) {
      blocks[entry.key] =
          Map<String, dynamic>.from(_deepClone(entry.value) as Map);
    }
  }

  /// Restore embed contents from a snapshot.
  void restoreEmbedContents(Map<String, Map<String, dynamic>> snapshot) {
    embedContents.clear();
    for (final entry in snapshot.entries) {
      embedContents[entry.key] =
          Map<String, dynamic>.from(_deepClone(entry.value) as Map);
    }
  }

  /// Restore template contents from a snapshot.
  void restoreTemplateContents(Map<String, Map<String, dynamic>> snapshot) {
    templateContents.clear();
    for (final entry in snapshot.entries) {
      templateContents[entry.key] =
          Map<String, dynamic>.from(_deepClone(entry.value) as Map);
    }
  }

  /// Restore list defs from a snapshot.
  void restoreListDefs(Map<String, Map<String, dynamic>> snapshot) {
    listDefs.clear();
    for (final entry in snapshot.entries) {
      listDefs[entry.key] =
          Map<String, dynamic>.from(_deepClone(entry.value) as Map);
    }
  }

  /// Restore comments from a snapshot.
  void restoreComments(Map<String, Map<String, dynamic>> snapshot) {
    comments.clear();
    for (final entry in snapshot.entries) {
      comments[entry.key] =
          Map<String, dynamic>.from(_deepClone(entry.value) as Map);
    }
  }

  /// Restore suggestions from a snapshot.
  void restoreSuggestions(Map<String, Map<String, dynamic>> snapshot) {
    suggestions.clear();
    for (final entry in snapshot.entries) {
      suggestions[entry.key] =
          Map<String, dynamic>.from(_deepClone(entry.value) as Map);
    }
  }

  /// Restore document-level metadata from a snapshot.
  void restoreMeta(Map<String, dynamic> snapshot) {
    meta
      ..clear()
      ..addAll(Map<String, dynamic>.from(_deepClone(snapshot) as Map));
  }

  /// Create a new empty TwDoc with the given rootId.
  factory TwDoc.create({BlockId? rootId}) {
    final doc = TwDoc();
    if (rootId != null) {
      doc.meta['rootId'] = rootId.value;
    }
    return doc;
  }
  Map<String, dynamic> toJson() {
    return {
      'meta': meta,
      'blocks': _encodeTable(blocks),
      'embedContents': _encodeTable(embedContents),
      'templateContents': _encodeTable(templateContents),
      'listDefs': listDefs,
      'comments': comments,
      'suggestions': suggestions,
    };
  }

  factory TwDoc.fromJson(Map<String, dynamic> json) {
    final doc =
        TwDoc.create(rootId: BlockId(json['meta']?['rootId'] ?? 'unknown'));
    doc.meta.addAll(Map<String, dynamic>.from(json['meta'] ?? {}));
    doc.blocks.addAll(_decodeBlockTable(json['blocks']));
    doc.embedContents.addAll(_decodeBlockTable(json['embedContents']));
    doc.templateContents.addAll(_decodeBlockTable(json['templateContents']));
    doc.listDefs.addAll(_decodeTable(json['listDefs']));
    doc.comments.addAll(_decodeTable(json['comments']));
    doc.suggestions.addAll(_decodeTable(json['suggestions']));
    return doc;
  }

  List<BlockId> getEmbedContentIds() {
    return embedContents.keys.map((k) => BlockId(k)).toList();
  }

  List<BlockId> getTemplateContentIds() {
    return templateContents.keys.map((k) => BlockId(k)).toList();
  }
}

Map<String, Map<String, dynamic>> _encodeTable(
  Map<String, Map<String, dynamic>> source,
) {
  return source.map((key, fields) {
    final out = <String, dynamic>{};
    for (final entry in fields.entries) {
      final v = entry.value;
      if (v is InlineContent) {
        out[entry.key] = v.items.map((item) {
          if (item is TextItem) {
            return <String, dynamic>{
              'kind': 'text',
              'text': item.text,
              if (item.attrs.isNotEmpty)
                'attrs': Map<String, dynamic>.of(item.attrs),
            };
          } else if (item is EmbedItem) {
            return <String, dynamic>{
              'kind': 'embed',
              'embedType': item.embedType,
              if (item.attrs.isNotEmpty)
                'attrs': Map<String, dynamic>.of(item.attrs),
              if (item.properties.isNotEmpty)
                'properties': Map<String, dynamic>.of(item.properties),
            };
          }
          return <String, dynamic>{};
        }).toList();
      } else if (v is BreakSuggestion) {
        out[entry.key] = <String, dynamic>{
          if (v.insertionId != null) 'insertionId': v.insertionId!.value,
          if (v.deletionId != null) 'deletionId': v.deletionId!.value,
        };
      } else {
        out[entry.key] = v;
      }
    }
    return MapEntry(key, out);
  });
}

Map<String, Map<String, dynamic>> _decodeBlockTable(dynamic raw) {
  final table = _decodeTable(raw);
  for (final fields in table.values) {
    final ic = fields['inlineContent'];
    if (ic is List) {
      final items = <InlineItem>[];
      for (final itemRaw in ic) {
        if (itemRaw is Map) {
          final kind = itemRaw['kind'] as String?;
          final attrs = itemRaw['attrs'] is Map
              ? Map<String, dynamic>.from(itemRaw['attrs'] as Map)
              : const <String, dynamic>{};
          if (kind == 'text') {
            items.add(TextItem(
              text: itemRaw['text'] as String? ?? '',
              attrs: attrs,
            ));
          } else if (kind == 'embed') {
            items.add(EmbedItem(
              embedType: itemRaw['embedType'] as String? ?? '',
              attrs: attrs,
              properties: itemRaw['properties'] is Map
                  ? Map<String, dynamic>.from(itemRaw['properties'] as Map)
                  : const {},
            ));
          }
        }
      }
      fields['inlineContent'] = InlineContent(items);
    }
    final bs = breakSuggestionFromMap(fields);
    if (bs != null) {
      fields['breakSuggestion'] = bs;
    }
  }
  return table;
}

Map<String, Map<String, dynamic>> _decodeTable(dynamic raw) {
  if (raw is! Map) return {};
  return raw.map((key, value) {
    final fields = value is Map ? value : const <String, dynamic>{};
    return MapEntry(
      key.toString(),
      Map<String, dynamic>.from(_deepClone(fields) as Map),
    );
  });
}

/// Deep copy of a document value (maps, lists, sets, [InlineContent]); other
/// values are immutable and returned as is.
dynamic twDeepClone(dynamic value) => _deepClone(value);

/// Structural equality of two document values (see [twDeepClone]).
bool twDeepEqual(dynamic a, dynamic b) => _deepEqual(a, b);

Map<String, Map<String, dynamic>> _deepCopyTable(
  Map<String, Map<String, dynamic>> source,
) {
  return source.map(
    (key, value) => MapEntry(
      key,
      Map<String, dynamic>.from(_deepClone(value) as Map),
    ),
  );
}

dynamic _deepClone(dynamic value) {
  if (value is InlineContent) {
    return InlineContent(
        value.items.map(_deepCloneInlineItem).toList(growable: false));
  }
  if (value is Map) {
    return <dynamic, dynamic>{
      for (final entry in value.entries) entry.key: _deepClone(entry.value),
    };
  }
  if (value is List) return value.map(_deepClone).toList(growable: false);
  if (value is Set) return value.map(_deepClone).toSet();
  return value;
}

InlineItem _deepCloneInlineItem(InlineItem item) {
  return switch (item) {
    TextItem(:final text, :final attrs) => TextItem(
        text: text,
        attrs: Map<String, dynamic>.from(_deepClone(attrs) as Map),
      ),
    EmbedItem(:final embedType, :final attrs, :final properties) => EmbedItem(
        embedType: embedType,
        attrs: Map<String, dynamic>.from(_deepClone(attrs) as Map),
        properties: Map<String, dynamic>.from(_deepClone(properties) as Map),
      ),
  };
}

bool _deepEqual(dynamic a, dynamic b) {
  if (a is InlineContent && b is InlineContent) {
    return a.items.length == b.items.length &&
        a.items.asMap().entries.every(
            (entry) => _deepEqualInlineItem(entry.value, b.items[entry.key]));
  }
  if (a is Map && b is Map) {
    if (a.length != b.length || !a.keys.every(b.containsKey)) return false;
    return a.keys.every((key) => _deepEqual(a[key], b[key]));
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        a
            .asMap()
            .entries
            .every((entry) => _deepEqual(entry.value, b[entry.key]));
  }
  if (a is Set && b is Set) return a.length == b.length && a.containsAll(b);
  return a == b;
}

bool _deepEqualInlineItem(InlineItem a, InlineItem b) {
  if (a is TextItem && b is TextItem) {
    return a.text == b.text && _deepEqual(a.attrs, b.attrs);
  }
  if (a is EmbedItem && b is EmbedItem) {
    return a.embedType == b.embedType &&
        _deepEqual(a.attrs, b.attrs) &&
        _deepEqual(a.properties, b.properties);
  }
  return false;
}
