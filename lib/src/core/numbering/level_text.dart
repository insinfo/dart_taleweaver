/// Word level-text templates of multilevel lists (`w:lvlText`).
library;

import '../state/list_defs.dart';
import '../styles/format_counter.dart';

/// [template] with every `%n` (1-based level) replaced by that level's
/// current counter formatted in that level's style; a level without a
/// counter yet counts as its start value (Word shows `1.0.1` as `1.1.1`
/// only once the level exists — the start keeps the marker readable).
String formatListLevelText(String template, List<int> counters, ListDef def) {
  return template.replaceAllMapped(RegExp(r'%([1-9])'), (m) {
    final index = int.parse(m.group(1)!) - 1;
    final cfg = index < def.levels.length ? def.levels[index] : null;
    var value = index < counters.length ? counters[index] : 0;
    if (value <= 0) value = cfg?.start ?? 1;
    return formatCounter(value, cfg?.style ?? 'decimal');
  });
}

/// Whether the level [level] of [def] renders a full template marker (no
/// automatic trailing `.`).
bool listLevelHasTemplate(ListDef? def, int level) =>
    def != null && level < def.levels.length && def.levels[level].text != null;
