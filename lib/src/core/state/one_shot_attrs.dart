/// Block attrs that belong to one block instance and are never copied on split.
///
/// Port of `one-shot-attrs.ts`.
library;

import 'attrs.dart';
import 'mark_attrs.dart';
import 'tw_doc.dart';

const Set<String> _builtinOneShot = {'listCounterOverride'};

/// [attrs] without its one-shot keys (returns [attrs] unchanged when none).
ReadonlyAttrs withoutOneShotAttrs(ReadonlyAttrs attrs, TwDoc doc) {
  final registry = attrRegistryOf(doc);
  Map<String, dynamic>? out;
  for (final key in attrs.keys) {
    final isOneShot = _builtinOneShot.contains(key) ||
        registry?.get(key)?.inheritOnSplit == false;
    if (!isOneShot) continue;
    out ??= Map<String, dynamic>.of(attrs);
    out.remove(key);
  }
  return out == null ? attrs : Map<String, dynamic>.unmodifiable(out);
}
