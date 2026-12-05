/// Paragraph-break / section-break suggestion tags (schema 3).
///
/// Port of `break-tags.ts`.
library;

import 'suggestions.dart';

const String insertionTagKey = 'insertionSuggestionId';
const String deletionTagKey = 'deletionSuggestionId';

const List<String> breakTagKeys = [insertionTagKey, deletionTagKey];

/// True iff [key] is a break-suggestion tag key.
bool isBreakTagKey(String key) =>
    key == insertionTagKey || key == deletionTagKey;

/// The break-suggestion tags of a block (`Block.breakSuggestion`): the raw ids
/// stored on its entry.
class BreakSuggestion {
  /// This mark was inserted (suggested split / section-break insertion).
  final SuggestionId? insertionId;

  /// This mark is suggested for removal (suggested join).
  final SuggestionId? deletionId;

  const BreakSuggestion({this.insertionId, this.deletionId});

  bool get isEmpty => insertionId == null && deletionId == null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BreakSuggestion &&
          insertionId == other.insertionId &&
          deletionId == other.deletionId;

  @override
  int get hashCode => Object.hash(insertionId, deletionId);

  @override
  String toString() =>
      'BreakSuggestion(insertionId: $insertionId, deletionId: $deletionId)';
}

/// The tag key a [BreakSuggestion] field is stored under.
String breakKeyOf(String field) =>
    field == 'insertionId' ? insertionTagKey : deletionTagKey;

/// Read [BreakSuggestion] from a raw map (e.g. a block map in TwDoc or JSON).
BreakSuggestion? breakSuggestionFromMap(Map<String, dynamic> map) {
  final raw = map['breakSuggestion'];
  if (raw is BreakSuggestion) {
    return raw.isEmpty ? null : raw;
  }
  SuggestionId? ins;
  SuggestionId? del;
  if (raw is Map) {
    if (raw['insertionId'] is String) {
      ins = SuggestionId(raw['insertionId'] as String);
    }
    if (raw['deletionId'] is String) {
      del = SuggestionId(raw['deletionId'] as String);
    }
  }
  // Also support top-level tag keys on the map (schema 3 entry style).
  if (ins == null && map[insertionTagKey] is String) {
    ins = SuggestionId(map[insertionTagKey] as String);
  }
  if (del == null && map[deletionTagKey] is String) {
    del = SuggestionId(map[deletionTagKey] as String);
  }
  if (ins == null && del == null) return null;
  return BreakSuggestion(insertionId: ins, deletionId: del);
}
