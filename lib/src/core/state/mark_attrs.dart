/// A paragraph mark's character props (`markAttrs`, Word's ¶ rPr): the
/// inclusive formatting keys of a run, never change-tracking provenance.
///
/// Port of `mark-attrs.ts`.
library;

import '../cascade/attr_registry.dart';
import 'attrs.dart';
import 'block_id.dart';
import 'block_schema.dart';
import 'suggestions.dart';
import 'tw_doc.dart';

/// Decides whether a formatting key is inclusive (typing at its edge extends it).
typedef InclusiveKey = bool Function(String key);

/// The `markAttrs` a ¶ ending a run with [attrs] takes.
ReadonlyAttrs markAttrsOfRun(ReadonlyAttrs attrs, InclusiveKey isInclusive) {
  final out = <String, dynamic>{};
  for (final entry in attrs.entries) {
    final k = entry.key;
    final v = entry.value;
    if (v == null) continue;
    if (k == insertionSuggestionAttr ||
        k == deletionSuggestionAttr ||
        isFormattingSuggestionKey(k)) {
      continue;
    }
    if (!isInclusive(k)) continue;
    out[k] = v;
  }
  return Map<String, dynamic>.unmodifiable(out);
}

final Expando<AttrRegistry> _boundRegistries =
    Expando<AttrRegistry>('attrRegistry');

/// Bind the host [AttrRegistry] to [doc].
void bindAttrRegistry(TwDoc doc, AttrRegistry registry) {
  _boundRegistries[doc] = registry;
}

/// The [AttrRegistry] bound to [doc], or null.
AttrRegistry? attrRegistryOf(TwDoc doc) => _boundRegistries[doc];

/// Per-key custom equality from the registry bound to [doc] for [keys]
/// (upstream passes `attrRegistryOf(doc)` to `attrsEqual`); null when none
/// is bound.
Map<String, AttrEqualsFn>? boundAttrEquals(TwDoc doc, Iterable<String> keys) {
  final registry = _boundRegistries[doc];
  if (registry == null) return null;
  return {
    for (final k in keys)
      if (registry.get(k) case final interp?) k: interp.equals,
  };
}

/// The [AttrRegistry] bound to [doc]. Throws when none is bound.
AttrRegistry requireAttrRegistry(TwDoc doc) {
  final registry = _boundRegistries[doc];
  if (registry == null) {
    throw StateError(
      'attrs: no AttrRegistry bound to this document '
      '(adopt its Document in an editor, or call bindAttrRegistry)',
    );
  }
  return registry;
}

/// The bound registry's inclusiveness predicate, or null.
InclusiveKey? inclusiveKeysOf(TwDoc doc) {
  final registry = _boundRegistries[doc];
  return registry == null ? null : (k) => registry.isInclusive(k);
}

/// Merge the inclusive keys of [attrs] into a block's `markAttrs` in-tx.
void mergeMarkAttrsInTx(TwDoc doc, BlockId blockId, ReadonlyAttrs attrs) {
  final isInclusive = inclusiveKeysOf(doc);
  if (isInclusive == null) return;

  final map = doc.getBlockMap(blockId.value) ??
      doc.getEmbedContentMap(blockId.value) ??
      doc.getTemplateContentMap(blockId.value);
  if (map == null) return;

  final existingRaw = map[BlockFields.markAttrs];
  final current = existingRaw is Map
      ? Map<String, dynamic>.from(existingRaw)
      : <String, dynamic>{};

  var changed = false;
  for (final entry in attrs.entries) {
    final k = entry.key;
    if (k == insertionSuggestionAttr ||
        k == deletionSuggestionAttr ||
        isFormattingSuggestionKey(k)) {
      continue;
    }
    if (!isInclusive(k)) continue;
    final v = entry.value;
    if (v == null) {
      if (current.containsKey(k)) {
        current.remove(k);
        changed = true;
      }
    } else if (current[k] != v) {
      current[k] = v;
      changed = true;
    }
  }

  if (!changed) return;
  if (current.isEmpty) {
    map.remove(BlockFields.markAttrs);
  } else {
    map[BlockFields.markAttrs] = Map<String, dynamic>.unmodifiable(current);
  }
  doc.markDirty(blockId.value);
}
