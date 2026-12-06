/// List definitions.
///
/// Port of `list-defs.ts`.
library;

import 'state.dart';
import 'tw_doc.dart';

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------

/// Per-level numbering configuration for a list.
class ListLevelConfig {
  final String style;
  final int start;
  final String restart;

  /// DART: Word's level text template (`w:lvlText`), e.g. `'%1.%2.'` — `%n`
  /// is the counter of level n formatted in that level's [style]. `null` =
  /// the classic single-level marker (`'<counter>.'`, or the bullet glyph).
  final String? text;

  const ListLevelConfig({
    required this.style,
    required this.start,
    required this.restart,
    this.text,
  });
}

/// The JSON map of a level ([text] only when set, so TS-shaped defs stay
/// byte-identical).
Map<String, dynamic> listLevelToMap(ListLevelConfig l) => {
      'style': l.style,
      'start': l.start,
      'restart': l.restart,
      if (l.text != null) 'text': l.text,
    };

/// The level of a stored JSON map ([listLevelToMap]).
ListLevelConfig listLevelFromMap(Map raw) {
  final text = raw['text'];
  return ListLevelConfig(
    style: raw['style'] as String? ?? 'decimal',
    start: raw['start'] as int? ?? 1,
    restart: raw['restart'] as String? ?? 'none',
    text: text is String && text.isNotEmpty ? text : null,
  );
}

/// Per-list numbering config: one entry per nesting level.
class ListDef {
  final List<ListLevelConfig> levels;

  const ListDef({required this.levels});
}

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

const _bulletStyles = <String>{'disc', 'circle', 'square'};

// ---------------------------------------------------------------------------
// Classification
// ---------------------------------------------------------------------------

/// Classify a list def as 'ordered' or 'unordered' by its level-0 marker style.
String classifyListDef(ListDef def) {
  if (def.levels.isEmpty) return 'ordered';
  final style = def.levels[0].style;
  return _bulletStyles.contains(style) ? 'unordered' : 'ordered';
}

// ---------------------------------------------------------------------------
// State Access
// ---------------------------------------------------------------------------

/// All list defs as a plain Map, resolved from a State.
Map<String, ListDef> getListDefsForState(State state) {
  final out = <String, ListDef>{};
  for (final entry in state.doc.listDefs.entries) {
    final listId = entry.key;
    final map = entry.value;
    final levelsRaw = map['levels'] as List?;
    if (levelsRaw != null) {
      final levels = <ListLevelConfig>[];
      for (final raw in levelsRaw) {
        if (raw is Map) levels.add(listLevelFromMap(raw));
      }
      out[listId] = ListDef(levels: levels);
    }
  }
  return out;
}

/// The def stored for [listId] in [doc], or null when unknown
/// (upstream `getListDef`).
ListDef? getListDef(TwDoc doc, String listId) {
  final raw = doc.listDefs[listId];
  if (raw == null) return null;
  final levelsRaw = raw['levels'] as List? ?? const [];
  return ListDef(levels: [
    for (final l in levelsRaw)
      if (l is Map) listLevelFromMap(l),
  ]);
}

/// Upstream alias for [getListDefsForState].
Map<String, ListDef> getListDefsForDocument(Document document) =>
    getListDefsForState(document);

/// Write a list definition in the current transaction.
void writeListDefInTx(TwDoc doc, String listId, ListDef def) {
  doc.listDefs[listId] = {
    'levels': def.levels.map(listLevelToMap).toList(),
  };
}
