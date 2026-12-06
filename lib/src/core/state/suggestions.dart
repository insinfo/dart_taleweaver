/// Suggestion models, stacked formatting tags, Lamport ordering, groups & range index.
///
/// Port of `suggestions.ts`.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'attrs.dart';
import 'block_id.dart';
import 'block_position.dart';
import 'break_suggestions.dart';
import 'document_order.dart';
import 'inline_content.dart';
import 'state.dart';
import 'tw_doc.dart';

class SuggestionId {
  final String value;
  const SuggestionId(this.value);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SuggestionId &&
          runtimeType == other.runtimeType &&
          value == other.value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// Mint a fresh [SuggestionId].
SuggestionId newSuggestionId([IdAllocator? allocator]) =>
    SuggestionId((allocator ?? productionAllocator).allocate().value);

const blockJoinSuggestionEmbedType = 'block-join-suggestion';
const blockSplitSuggestionEmbedType = 'block-split-suggestion';

const deletionSuggestionAttr = 'deletionSuggestionId';
const formattingSuggestionAttr = 'formattingSuggestionId';
const formattingSuggestionKeyPrefix = 'formattingSuggestionId:';
const insertionSuggestionAttr = 'insertionSuggestionId';

const suggestionResolveOrigin = 'suggestion-resolve';

// ---------------------------------------------------------------------------
// Lamport order counter
// ---------------------------------------------------------------------------

int _lastSuggestionOrder = 0;

/// Next strictly increasing suggestion mint sequence number.
int nextSuggestionOrder() {
  // Saturates at the largest safe integer (only reachable via a peer-written
  // maximal order); ties there fall back to `createdAt`, then id.
  if (_lastSuggestionOrder < 9007199254740991) _lastSuggestionOrder += 1;
  return _lastSuggestionOrder;
}

/// Advance the mint counter past an [order] seen in a document (Lamport receive).
void observeSuggestionOrder(int order) {
  if (isValidSuggestionOrder(order) && order > _lastSuggestionOrder) {
    _lastSuggestionOrder = order;
  }
}

/// True iff [value] is a valid non-negative integer suggestion order.
bool isValidSuggestionOrder(dynamic value) =>
    value is int && value >= 0 && value <= 9007199254740991; // safe integer

/// Deterministic (`order`, `createdAt`, `id`) comparison for suggestions.
int compareSuggestionOrder(SuggestionRecord a, SuggestionRecord b) {
  final ord = (a.order ?? 0) - (b.order ?? 0);
  if (ord != 0) return ord;
  final ts = a.createdAt - b.createdAt;
  if (ts != 0) return ts;
  return a.id.value.compareTo(b.id.value);
}

// ---------------------------------------------------------------------------
// Stacked formatting suggestion keys
// ---------------------------------------------------------------------------

/// Key under which a stacked formatting suggestion id is stored on a run.
String formattingSuggestionKey(SuggestionId id) =>
    '$formattingSuggestionKeyPrefix${id.value}';

/// True iff [key] is either the legacy single formatting suggestion key or a
/// stacked `formattingSuggestionId:<id>` key.
bool isFormattingSuggestionKey(String key) =>
    key == formattingSuggestionAttr ||
    (key.startsWith(formattingSuggestionKeyPrefix) &&
        key.length > formattingSuggestionKeyPrefix.length);

/// All formatting suggestion ids tagged on a run (supports both stacked
/// `formattingSuggestionId:<id>` keys and legacy `formattingSuggestionId`,
/// deduplicated in insertion order).
List<SuggestionId> formattingSuggestionIds(ReadonlyAttrs attrs) {
  final seen = <String>{};
  final out = <SuggestionId>[];
  for (final key in attrs.keys) {
    if (key.startsWith(formattingSuggestionKeyPrefix) &&
        key.length > formattingSuggestionKeyPrefix.length) {
      final raw = key.substring(formattingSuggestionKeyPrefix.length);
      if (seen.add(raw)) out.add(SuggestionId(raw));
    }
  }
  final legacy = attrs[formattingSuggestionAttr];
  if (legacy is String && legacy.isNotEmpty && seen.add(legacy)) {
    out.add(SuggestionId(legacy));
  }
  return out;
}

Set<String> _shadowedKeysOf(dynamic value) {
  if (value is! String) return <String>{};
  try {
    final parsed = jsonDecode(value);
    if (parsed is List) {
      return parsed.whereType<String>().toSet();
    }
  } catch (_) {}
  return <String>{};
}

Object _tagValueOf(Set<String> shadowed) {
  if (shadowed.isEmpty) return true;
  final sorted = shadowed.toList()..sort();
  return jsonEncode(sorted);
}

/// One pending formatting suggestion on a run: its record + shadowed attr keys.
class PendingFormattingSuggestion {
  final SuggestionRecord record;
  final Set<String> shadowed;

  const PendingFormattingSuggestion({
    required this.record,
    required this.shadowed,
  });
}

/// Pending formatting suggestions tagged on [attrs], ordered by
/// [compareSuggestionOrder].
List<PendingFormattingSuggestion> pendingFormattingSuggestions(
  ReadonlyAttrs attrs,
  SuggestionRecord? Function(SuggestionId id) readRecord,
) {
  final out = <PendingFormattingSuggestion>[];
  for (final id in formattingSuggestionIds(attrs)) {
    final record = readRecord(id);
    if (record == null || record.kind != 'formatting') continue;
    final tagVal = attrs[formattingSuggestionKey(id)];
    out.add(PendingFormattingSuggestion(
      record: record,
      shadowed: _shadowedKeysOf(tagVal),
    ));
  }
  out.sort((a, b) => compareSuggestionOrder(a.record, b.record));
  return out;
}

/// Resolve formatting suggestions on one run in (`order`, `createdAt`, `id`) order.
///
/// [decide] returns `'accept'`, `'reject'`, or `null` (stays pending).
ReadonlyAttrs resolveFormattingSuggestionTags(
  ReadonlyAttrs attrs,
  String? Function(SuggestionId id) decide,
  SuggestionRecord? Function(SuggestionId id) readRecord,
) {
  final ids = formattingSuggestionIds(attrs);
  if (!ids.any((id) => decide(id) != null)) return attrs;

  var live = <String, dynamic>{};
  for (final entry in attrs.entries) {
    if (!isFormattingSuggestionKey(entry.key)) {
      live[entry.key] = entry.value;
    }
  }

  final kept = <({SuggestionId id, Set<String> shadowed})>[];
  for (final p in pendingFormattingSuggestions(attrs, readRecord)) {
    final decision = decide(p.record.id);
    if (decision == null) {
      kept.add((id: p.record.id, shadowed: Set<String>.of(p.shadowed)));
      continue;
    }
    if (decision == 'reject') continue;
    final effective = <String, dynamic>{};
    for (final entry in (p.record.proposedAttrs ?? const {}).entries) {
      if (!p.shadowed.contains(entry.key)) {
        effective[entry.key] = entry.value;
      }
    }
    live = Map<String, dynamic>.of(mergeAttrs(live, effective));
    for (final older in kept) {
      older.shadowed.addAll(effective.keys);
    }
  }

  for (final k in kept) {
    live[formattingSuggestionKey(k.id)] = _tagValueOf(k.shadowed);
  }
  return Map<String, dynamic>.unmodifiable(live);
}

// ---------------------------------------------------------------------------
// SuggestionView & visibility
// ---------------------------------------------------------------------------

enum SuggestionView {
  suggesting,
  finalView,
  originalView,
}

bool itemVisibleInView(InlineItem item, SuggestionView view) {
  switch (view) {
    case SuggestionView.suggesting:
      return true;
    case SuggestionView.finalView:
      if (item is EmbedItem && item.embedType == blockJoinSuggestionEmbedType) {
        return false;
      }
      return item.attrs[deletionSuggestionAttr] is! String;
    case SuggestionView.originalView:
      if (item is EmbedItem &&
          item.embedType == blockSplitSuggestionEmbedType) {
        return false;
      }
      return item.attrs[insertionSuggestionAttr] is! String;
  }
}

bool blockBoundaryMergesInView(List<InlineItem> items, SuggestionView view) {
  if (view == SuggestionView.suggesting) return false;
  if (items.isEmpty) return false;

  final last = items.last;
  if (last is EmbedItem) {
    if (last.embedType == blockJoinSuggestionEmbedType ||
        last.embedType == blockSplitSuggestionEmbedType) {
      return !itemVisibleInView(last, view);
    }
  }
  return false;
}

// ---------------------------------------------------------------------------
// Mint input & records
// ---------------------------------------------------------------------------

class SuggestionMintInput {
  final SuggestionId id;
  final String author;
  final int createdAt;
  final int? order;
  final bool noCoalesce;
  final String? groupId;
  final Map<String, dynamic>? metadata;

  const SuggestionMintInput({
    required this.id,
    required this.author,
    required this.createdAt,
    this.order,
    this.noCoalesce = false,
    this.groupId,
    this.metadata,
  });
}

class SuggestionRecord {
  final SuggestionId id;
  final String kind;
  final String author;
  final int createdAt;
  final int? order;
  final ReadonlyAttrs? proposedAttrs;
  final String? groupId;
  final Map<String, dynamic>? metadata;

  const SuggestionRecord({
    required this.id,
    required this.kind,
    required this.author,
    required this.createdAt,
    this.order,
    this.proposedAttrs,
    this.groupId,
    this.metadata,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id.value,
      'kind': kind,
      'author': author,
      'createdAt': createdAt,
      if (order != null) 'order': order,
      if (proposedAttrs != null)
        'proposedAttrs': Map<String, dynamic>.of(proposedAttrs!),
      if (groupId != null) 'groupId': groupId,
      if (metadata != null) 'metadata': Map<String, dynamic>.of(metadata!),
    };
  }
}

/// The group a suggestion belongs to: its `groupId`, or its own id.
String suggestionGroupOf(SuggestionRecord record) =>
    record.groupId ?? record.id.value;

void writeSuggestionRecordInTx(TwDoc doc, SuggestionRecord record) {
  if (record.order != null) observeSuggestionOrder(record.order!);
  doc.suggestions[record.id.value] = record.toJson();
}

SuggestionRecord? readSuggestionRecord(TwDoc doc, SuggestionId id) {
  final json = doc.suggestions[id.value];
  if (json == null) return null;
  final rawOrder = json['order'];
  final order = isValidSuggestionOrder(rawOrder) ? rawOrder as int : null;
  if (order != null) observeSuggestionOrder(order);
  return SuggestionRecord(
    id: SuggestionId((json['id'] as String?) ?? id.value),
    kind: json['kind'] as String,
    author: json['author'] as String,
    createdAt: json['createdAt'] as int,
    order: order,
    proposedAttrs: json['proposedAttrs'] is Map
        ? Map<String, dynamic>.from(json['proposedAttrs'] as Map)
        : null,
    groupId: json['groupId'] is String ? json['groupId'] as String : null,
    metadata: json['metadata'] is Map
        ? Map<String, dynamic>.from(json['metadata'] as Map)
        : null,
  );
}

/// Legacy compatible read of all suggestion records stored in `doc.suggestions`.
List<SuggestionRecord> getSuggestions(State state) {
  final out = <SuggestionRecord>[];
  for (final key in state.doc.suggestions.keys) {
    final rec = readSuggestionRecord(state.doc, SuggestionId(key));
    if (rec != null) out.add(rec);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Range index, resolved suggestions, and groups
// ---------------------------------------------------------------------------

class SuggestionRange {
  final Position start;
  final Position end;

  const SuggestionRange({required this.start, required this.end});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SuggestionRange && start == other.start && end == other.end;

  @override
  int get hashCode => Object.hash(start, end);
}

class ResolvedSuggestion {
  final SuggestionRecord record;
  final SuggestionRange range;

  const ResolvedSuggestion({required this.record, required this.range});

  SuggestionId get id => record.id;
  String get kind => record.kind;
  String get author => record.author;
  int get createdAt => record.createdAt;
  int? get order => record.order;
  ReadonlyAttrs? get proposedAttrs => record.proposedAttrs;
  String? get groupId => record.groupId;
  Map<String, dynamic>? get metadata => record.metadata;
}

class SuggestionGroup {
  final String id;
  final String author;
  final int createdAt;
  final Map<String, dynamic>? metadata;
  final List<ResolvedSuggestion> suggestions;
  final List<SuggestionRange> ranges;

  const SuggestionGroup({
    required this.id,
    required this.author,
    required this.createdAt,
    required this.metadata,
    required this.suggestions,
    required this.ranges,
  });
}

class _RangeAcc {
  final Position start;
  Position end;
  _RangeAcc(this.start, this.end);
}

void _extend(
  Map<SuggestionId, _RangeAcc> acc,
  SuggestionId id,
  Position start,
  Position end,
) {
  final existing = acc[id];
  if (existing == null) {
    acc[id] = _RangeAcc(start, end);
  } else {
    existing.end = end;
  }
}

/// All suggestion ids carried on a single inline item.
List<SuggestionId> suggestionIdsOnInlineItem(InlineItem item) {
  final out = <SuggestionId>[];
  final ins = item.attrs[insertionSuggestionAttr];
  if (ins is String) out.add(SuggestionId(ins));
  final del = item.attrs[deletionSuggestionAttr];
  if (del is String) out.add(SuggestionId(del));
  out.addAll(formattingSuggestionIds(item.attrs));
  if (item is EmbedItem &&
      (item.embedType == blockJoinSuggestionEmbedType ||
          item.embedType == blockSplitSuggestionEmbedType)) {
    final id = item.properties['suggestionId'];
    if (id is String) out.add(SuggestionId(id));
  }
  return out;
}

/// Build the document-order range index for every live suggestion id.
Map<SuggestionId, SuggestionRange> buildSuggestionRangeIndex(
    Document document) {
  final acc = <SuggestionId, _RangeAcc>{};
  for (final block in iterateAllBlocksInDocumentOrder(document)) {
    final content = block.inlineContent;
    if (content == null) continue;
    var offset = 0;
    for (final item in content.items) {
      final len = item is TextItem ? item.text.length : 1;
      final start = Position(blockId: block.id, offset: offset);
      offset += len;
      final end = Position(blockId: block.id, offset: offset);
      for (final id in suggestionIdsOnInlineItem(item)) {
        _extend(acc, id, start, end);
      }
    }
    for (final part in boundaryRangeParts(document, block)) {
      _extend(acc, part.id, part.start, part.end);
    }
  }
  return {
    for (final entry in acc.entries)
      entry.key:
          SuggestionRange(start: entry.value.start, end: entry.value.end),
  };
}

/// Resolve a single suggestion's range by content scan, or null if orphaned.
SuggestionRange? resolveSuggestionRange(Document document, SuggestionId id) =>
    buildSuggestionRangeIndex(document)[id];

/// Every live suggestion record joined with its scanned range.
List<ResolvedSuggestion> getResolvedSuggestions(Document document) {
  final rangeIndex = buildSuggestionRangeIndex(document);
  final out = <ResolvedSuggestion>[];
  for (final key in document.doc.suggestions.keys) {
    final id = SuggestionId(key);
    final range = rangeIndex[id];
    if (range == null) continue;
    final rec = readSuggestionRecord(document.doc, id);
    if (rec == null) continue;
    out.add(ResolvedSuggestion(record: rec, range: range));
  }
  return List.unmodifiable(out);
}

/// Every open suggestion group with ≥1 visible member, in document order.
List<SuggestionGroup> getSuggestionGroups(Document document) {
  final rangeIndex = buildSuggestionRangeIndex(document);
  final orderMap = <SuggestionId, int>{};
  var k = 0;
  for (final id in rangeIndex.keys) {
    orderMap[id] = k++;
  }
  int rank(ResolvedSuggestion s) => orderMap[s.id] ?? 0x3fffffff;

  final byGroup = <String, List<ResolvedSuggestion>>{};
  for (final s in getResolvedSuggestions(document)) {
    final gid = suggestionGroupOf(s.record);
    (byGroup[gid] ??= <ResolvedSuggestion>[]).add(s);
  }

  final groups = <SuggestionGroup>[];
  for (final entry in byGroup.entries) {
    final members = entry.value..sort((a, b) => rank(a).compareTo(rank(b)));
    if (members.isEmpty) continue;
    final first = members.first;
    groups.add(SuggestionGroup(
      id: entry.key,
      author: first.author,
      createdAt: first.createdAt,
      metadata: first.metadata,
      suggestions: List.unmodifiable(members),
      ranges: List.unmodifiable(members.map((m) => m.range)),
    ));
  }

  int groupRank(SuggestionGroup g) => g.suggestions.map(rank).reduce(math.min);
  groups.sort((a, b) => groupRank(a).compareTo(groupRank(b)));
  return List.unmodifiable(groups);
}
