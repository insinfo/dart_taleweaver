/// Named paragraph / character styles (Word's style table).
///
/// The TS model has no style table: formatting is direct attrs on blocks and
/// runs. This Dart extension keeps that contract intact and adds styles as a
/// pure cascade layer *under* direct formatting:
///
/// * a text block may carry `attrs.styleId` (a paragraph style). Without one,
///   a `heading` uses `Heading<level>` and every other text block `Normal`;
/// * a text run may carry `attrs.charStyle` (a character style);
/// * a style holds the SAME attr keys direct formatting uses
///   ([NamedStyle.paragraphAttrs] for block keys, [NamedStyle.runAttrs] for
///   character keys), so the cascade is a plain merge
///   `style chain (root first) → direct attrs`.
///
/// The table lives in the document's `meta['namedStyles']` side store (JSON
/// maps only), which every transaction diffs, undo/redo restores and the
/// lossless binary serializer carries. Only styles the document defines or
/// modifies are stored; the built-in catalog ([builtinNamedStyles]) supplies
/// the rest, so documents without a table render exactly as before.
library;

import 'attrs.dart';
import 'block.dart';
import 'block_id.dart';
import 'block_traversal.dart';
import 'state.dart';
import 'tw_doc.dart';

/// The `meta` key holding the document's style table.
const String namedStylesMetaKey = 'namedStyles';

/// The block attr naming a paragraph style.
const String paragraphStyleAttr = 'styleId';

/// The run attr naming a character style.
const String characterStyleAttr = 'charStyle';

/// Id of the default paragraph style.
const String normalStyleId = 'Normal';

/// `paragraph` or `character`.
enum NamedStyleType {
  paragraph,
  character;

  static NamedStyleType fromName(dynamic raw) =>
      raw == 'character' ? NamedStyleType.character : NamedStyleType.paragraph;
}

/// One style of the table.
class NamedStyle {
  /// Stable id (Word `w:styleId`, e.g. `Heading1`, `Quote`).
  final String id;

  /// Display name (pt-BR for the built-ins).
  final String name;
  final NamedStyleType type;

  /// The style this one inherits from (`null` = root).
  final String? basedOn;

  /// Style of the paragraph created by Enter at the end of this one.
  final String? next;

  /// Paragraph formatting (block attr keys: `textAlign`, `lineHeight`, …).
  final Map<String, dynamic> paragraphAttrs;

  /// Character formatting (run attr keys: `bold`, `fontSize`, …).
  final Map<String, dynamic> runAttrs;

  /// A heading style: applying it makes the block a `heading` of this level.
  final int? headingLevel;

  /// Ships with the editor (cannot be deleted, only modified).
  final bool builtin;

  /// Shown in the quick styles gallery.
  final bool quickStyle;

  const NamedStyle({
    required this.id,
    required this.name,
    this.type = NamedStyleType.paragraph,
    this.basedOn,
    this.next,
    this.paragraphAttrs = const {},
    this.runAttrs = const {},
    this.headingLevel,
    this.builtin = false,
    this.quickStyle = true,
  });

  bool get isParagraph => type == NamedStyleType.paragraph;
  bool get isCharacter => type == NamedStyleType.character;

  NamedStyle copyWith({
    String? name,
    String? Function()? basedOn,
    String? Function()? next,
    Map<String, dynamic>? paragraphAttrs,
    Map<String, dynamic>? runAttrs,
    bool? quickStyle,
  }) =>
      NamedStyle(
        id: id,
        name: name ?? this.name,
        type: type,
        basedOn: basedOn == null ? this.basedOn : basedOn(),
        next: next == null ? this.next : next(),
        paragraphAttrs: paragraphAttrs ?? this.paragraphAttrs,
        runAttrs: runAttrs ?? this.runAttrs,
        headingLevel: headingLevel,
        builtin: builtin,
        quickStyle: quickStyle ?? this.quickStyle,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'type': type.name,
        if (basedOn != null) 'basedOn': basedOn,
        if (next != null) 'next': next,
        if (paragraphAttrs.isNotEmpty)
          'paragraph': Map<String, dynamic>.of(paragraphAttrs),
        if (runAttrs.isNotEmpty) 'run': Map<String, dynamic>.of(runAttrs),
        if (headingLevel != null) 'headingLevel': headingLevel,
        if (builtin) 'builtin': true,
        if (!quickStyle) 'quickStyle': false,
      };

  static NamedStyle? fromJson(String id, dynamic raw) {
    if (raw is! Map || id.isEmpty) return null;
    final name = raw['name'];
    final basedOn = raw['basedOn'];
    final next = raw['next'];
    final paragraph = raw['paragraph'];
    final run = raw['run'];
    final level = raw['headingLevel'];
    return NamedStyle(
      id: id,
      name: name is String && name.isNotEmpty ? name : id,
      type: NamedStyleType.fromName(raw['type']),
      basedOn: basedOn is String && basedOn.isNotEmpty ? basedOn : null,
      next: next is String && next.isNotEmpty ? next : null,
      paragraphAttrs: paragraph is Map
          ? Map<String, dynamic>.from(paragraph)
          : const <String, dynamic>{},
      runAttrs: run is Map
          ? Map<String, dynamic>.from(run)
          : const <String, dynamic>{},
      headingLevel:
          level is num && level >= 1 && level <= 6 ? level.toInt() : null,
      builtin: raw['builtin'] == true,
      quickStyle: raw['quickStyle'] != false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NamedStyle &&
      other.id == id &&
      deepValueEqual(other.toJson(), toJson());

  @override
  int get hashCode => Object.hash(id, name, type, basedOn, next);
}

/// The heading component's built-in font sizes (`components/heading.dart`),
/// in the model's px (Título 1 = 32px = 24pt; see font_size_units.dart).
const Map<int, double> _headingFontSizes = {
  1: 32.0,
  2: 28.0,
  3: 24.0,
  4: 20.0,
  5: 18.0,
  6: 16.0,
};

NamedStyle _heading(int level) => NamedStyle(
      id: 'Heading$level',
      name: 'Título $level',
      basedOn: normalStyleId,
      next: normalStyleId,
      headingLevel: level,
      builtin: true,
      quickStyle: level <= 3,
      runAttrs: {'bold': true, 'fontSize': _headingFontSizes[level]!},
    );

/// The built-in catalog (Word's default quick styles, pt-BR names).
///
/// Values use the model's units (lengths and font sizes as the attrs store
/// them; `fontSize` is CSS px, so Word's point sizes are written `pt * 4 /
/// 3`). `Normal` is deliberately empty: an unstyled paragraph renders with
/// the components' own defaults, exactly as before styles existed; the
/// heading entries restate the heading component's size and weight, so they
/// too change nothing until the user modifies them.
final List<NamedStyle> builtinNamedStyles = List.unmodifiable([
  const NamedStyle(
      id: normalStyleId, name: 'Normal', next: normalStyleId, builtin: true),
  const NamedStyle(
    id: 'NoSpacing',
    name: 'Sem Espaçamento',
    basedOn: normalStyleId,
    next: 'NoSpacing',
    builtin: true,
    paragraphAttrs: {
      'marginBlockStart': 0,
      'marginBlockEnd': 0,
      'lineHeight': 1
    },
  ),
  for (var level = 1; level <= 6; level++) _heading(level),
  const NamedStyle(
    id: 'Title',
    name: 'Título',
    basedOn: normalStyleId,
    next: normalStyleId,
    builtin: true,
    paragraphAttrs: {'marginBlockEnd': 4, 'lineHeight': 1},
    runAttrs: {
      'fontSize': 28 * 4 / 3, // 28pt, Word's Title
      'fontFamily': 'Calibri Light',
      'letterSpacing': -0.5,
    },
  ),
  const NamedStyle(
    id: 'Subtitle',
    name: 'Subtítulo',
    basedOn: normalStyleId,
    next: normalStyleId,
    builtin: true,
    paragraphAttrs: {'marginBlockEnd': 8},
    runAttrs: {
      'fontSize': 11 * 4 / 3, // 11pt, Word's Subtitle
      'color': '#5a5a5a',
      'letterSpacing': 0.75,
    },
  ),
  const NamedStyle(
    id: 'Quote',
    name: 'Citação',
    basedOn: normalStyleId,
    next: normalStyleId,
    builtin: true,
    paragraphAttrs: {
      'marginBlockStart': 10,
      'marginInlineStart': 43,
      'marginInlineEnd': 43,
      'textAlign': 'center',
    },
    runAttrs: {'italic': true, 'color': '#404040'},
  ),
  const NamedStyle(
    id: 'IntenseQuote',
    name: 'Citação Intensa',
    basedOn: normalStyleId,
    next: normalStyleId,
    builtin: true,
    paragraphAttrs: {
      'marginBlockStart': 18,
      'marginBlockEnd': 18,
      'marginInlineStart': 58,
      'marginInlineEnd': 58,
      'textAlign': 'center',
      'paragraphBorders': {
        'top': {
          'style': 'solid',
          'width': 0.5,
          'color': '#2f5496',
          'space': 10,
        },
        'bottom': {
          'style': 'solid',
          'width': 0.5,
          'color': '#2f5496',
          'space': 10,
        },
      },
    },
    runAttrs: {'italic': true, 'color': '#2f5496'},
  ),
  const NamedStyle(
    id: 'ListParagraph',
    name: 'Parágrafo da Lista',
    basedOn: normalStyleId,
    builtin: true,
    quickStyle: false,
    paragraphAttrs: {'marginInlineStart': 36},
  ),
  const NamedStyle(
    id: 'SubtleEmphasis',
    name: 'Ênfase Sutil',
    type: NamedStyleType.character,
    builtin: true,
    runAttrs: {'italic': true, 'color': '#404040'},
  ),
  const NamedStyle(
    id: 'Emphasis',
    name: 'Ênfase',
    type: NamedStyleType.character,
    builtin: true,
    runAttrs: {'italic': true},
  ),
  const NamedStyle(
    id: 'IntenseEmphasis',
    name: 'Ênfase Intensa',
    type: NamedStyleType.character,
    builtin: true,
    runAttrs: {'italic': true, 'color': '#2f5496'},
  ),
  const NamedStyle(
    id: 'Strong',
    name: 'Forte',
    type: NamedStyleType.character,
    builtin: true,
    runAttrs: {'bold': true},
  ),
  const NamedStyle(
    id: 'SubtleReference',
    name: 'Referência Sutil',
    type: NamedStyleType.character,
    builtin: true,
    runAttrs: {'smallCaps': true, 'color': '#5a5a5a'},
  ),
  const NamedStyle(
    id: 'IntenseReference',
    name: 'Referência Intensa',
    type: NamedStyleType.character,
    builtin: true,
    runAttrs: {
      'bold': true,
      'smallCaps': true,
      'color': '#2f5496',
      'letterSpacing': 0.25,
    },
  ),
  const NamedStyle(
    id: 'BookTitle',
    name: 'Título do Livro',
    type: NamedStyleType.character,
    builtin: true,
    runAttrs: {'bold': true, 'italic': true, 'letterSpacing': 0.25},
  ),
]);

final Map<String, NamedStyle> _builtinById = {
  for (final s in builtinNamedStyles) s.id: s,
};

/// The built-in style [id], if any.
NamedStyle? builtinNamedStyle(String id) => _builtinById[id];

/// The style id of a heading of [level].
String headingStyleId(int level) => 'Heading${level.clamp(1, 6)}';

/// The heading level a style id denotes (`Heading1`…`Heading6`), if any.
int? headingLevelOfStyleId(String id) {
  final match = RegExp(r'^Heading([1-6])$').firstMatch(id);
  return match == null ? null : int.parse(match.group(1)!);
}

/// The document's stored (custom or modified) styles, by id.
Map<String, NamedStyle> storedNamedStyles(TwDoc doc) {
  final raw = doc.meta[namedStylesMetaKey];
  if (raw is! Map) return const {};
  final out = <String, NamedStyle>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String) continue;
    final style = NamedStyle.fromJson(key, entry.value);
    if (style != null) out[key] = style;
  }
  return out;
}

/// Every style of [state]: the built-ins, overridden / extended by the
/// document table. Built-ins come first in catalog order, then the
/// document's own styles in id order.
Map<String, NamedStyle> getNamedStyles(State state) =>
    namedStylesOfDoc(state.doc);

/// Parsed tables, keyed by the raw `meta` map they were parsed from (a
/// write always installs a NEW map, so a stale entry is never served).
final Expando<Map<String, NamedStyle>> _parsedTables =
    Expando<Map<String, NamedStyle>>('namedStyles');

/// [getNamedStyles] for a raw [TwDoc].
Map<String, NamedStyle> namedStylesOfDoc(TwDoc doc) {
  final raw = doc.meta[namedStylesMetaKey];
  if (raw is! Map || raw.isEmpty) return _builtinById;
  return _parsedTables[raw] ??= Map.unmodifiable(_mergeWithBuiltins(doc));
}

Map<String, NamedStyle> _mergeWithBuiltins(TwDoc doc) {
  final stored = storedNamedStyles(doc);
  if (stored.isEmpty) return _builtinById;
  final out = <String, NamedStyle>{};
  for (final style in builtinNamedStyles) {
    out[style.id] = stored[style.id] ?? style;
  }
  final custom =
      stored.keys.where((id) => !_builtinById.containsKey(id)).toList()..sort();
  for (final id in custom) {
    out[id] = stored[id]!;
  }
  return out;
}

/// The style [id] of [state] (document table first, then built-ins).
NamedStyle? getNamedStyle(State state, String id) =>
    storedNamedStyles(state.doc)[id] ?? _builtinById[id];

/// The paragraph style a text block uses: its explicit `styleId`, else
/// `Heading<level>` for a heading, else `Normal`.
String paragraphStyleIdOf(Block block) {
  final explicit = block.attrs[paragraphStyleAttr];
  if (explicit is String && explicit.isNotEmpty) return explicit;
  if (block.type == 'heading') {
    final level = block.attrs['level'];
    return headingStyleId(level is num ? level.toInt() : 1);
  }
  return normalStyleId;
}

/// The chain of [id] (root first), cycle-safe; unknown ids end the chain.
List<NamedStyle> namedStyleChain(Map<String, NamedStyle> styles, String id) {
  final out = <NamedStyle>[];
  final seen = <String>{};
  String? current = id;
  while (current != null && seen.add(current)) {
    final style = styles[current];
    if (style == null) break;
    out.insert(0, style);
    current = style.basedOn;
  }
  return out;
}

/// The merged formatting of style [id] through its `basedOn` chain.
({Map<String, dynamic> paragraph, Map<String, dynamic> run})
    resolvedNamedStyleAttrs(Map<String, NamedStyle> styles, String id) {
  final paragraph = <String, dynamic>{};
  final run = <String, dynamic>{};
  for (final style in namedStyleChain(styles, id)) {
    _mergeInto(paragraph, style.paragraphAttrs);
    _mergeInto(run, style.runAttrs);
  }
  return (paragraph: paragraph, run: run);
}

void _mergeInto(Map<String, dynamic> into, Map<String, dynamic> from) {
  for (final e in from.entries) {
    if (e.value == null) {
      into.remove(e.key);
    } else {
      into[e.key] = e.value;
    }
  }
}

/// Block attrs a style may never override (structure, not formatting).
const Set<String> _structuralBlockKeys = {
  'level',
  'listId',
  'listLevel',
  'listCounterOverride',
  'listContinue',
  paragraphStyleAttr,
};

/// The cascaded block attrs of a text block: its paragraph style chain under
/// its direct attrs. Returns [block]'s own attrs (identical) when the style
/// contributes nothing — the common case for every unstyled paragraph.
ReadonlyAttrs styledBlockAttrs(Map<String, NamedStyle> styles, Block block) {
  final id = paragraphStyleIdOf(block);
  final resolved = resolvedNamedStyleAttrs(styles, id).paragraph;
  if (resolved.isEmpty) return block.attrs;
  final out = <String, dynamic>{};
  for (final e in resolved.entries) {
    if (_structuralBlockKeys.contains(e.key)) continue;
    out[e.key] = e.value;
  }
  if (out.isEmpty) return block.attrs;
  out.addAll(block.attrs);
  return out;
}

/// The character formatting a text block's paragraph style gives its runs.
Map<String, dynamic> paragraphStyleRunAttrs(
        Map<String, NamedStyle> styles, Block block) =>
    resolvedNamedStyleAttrs(styles, paragraphStyleIdOf(block)).run;

/// The run attrs of [itemAttrs] with its character style (if any) merged
/// underneath. Returns [itemAttrs] itself when there is no character style.
ReadonlyAttrs styledRunAttrs(
    Map<String, NamedStyle> styles, ReadonlyAttrs itemAttrs) {
  final id = itemAttrs[characterStyleAttr];
  if (id is! String || id.isEmpty) return itemAttrs;
  final run = resolvedNamedStyleAttrs(styles, id).run;
  if (run.isEmpty) return itemAttrs;
  return {...run, ...itemAttrs};
}

/// Writes (creates or replaces) [style] into the document table, inside the
/// current transaction.
void writeNamedStyleInTx(TwDoc doc, NamedStyle style) {
  final raw = doc.meta[namedStylesMetaKey];
  final table =
      raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
  table[style.id] = style.toJson();
  doc.meta[namedStylesMetaKey] = table;
}

/// Removes style [id] from the document table (a built-in reverts to its
/// catalog definition), inside the current transaction.
void removeNamedStyleInTx(TwDoc doc, String id) {
  final raw = doc.meta[namedStylesMetaKey];
  if (raw is! Map || !raw.containsKey(id)) return;
  final table = Map<String, dynamic>.from(raw)..remove(id);
  if (table.isEmpty) {
    doc.meta.remove(namedStylesMetaKey);
  } else {
    doc.meta[namedStylesMetaKey] = table;
  }
}

/// Replaces the whole document table (DOCX import, deserialization).
void replaceNamedStylesInTx(TwDoc doc, Map<String, NamedStyle> styles) {
  if (styles.isEmpty) {
    doc.meta.remove(namedStylesMetaKey);
    return;
  }
  doc.meta[namedStylesMetaKey] = {
    for (final e in styles.entries) e.key: e.value.toJson(),
  };
}

/// Defines (creates or modifies) [style] in [state]'s table as one operation.
/// Every text block re-renders (the table is a document-level side store, so
/// the transaction already dirties the root).
OperationResult defineNamedStyle(State state, NamedStyle style) {
  return applyOperation(state, (doc) {
    writeNamedStyleInTx(doc, style);
  });
}

/// Every text block of the main tree whose paragraph style chain includes
/// [styleId] (the blocks a style change restyles).
Set<BlockId> blocksUsingNamedStyle(State state, String styleId) {
  final styles = getNamedStyles(state);
  final out = <BlockId>{};
  for (final block in iterateLeafBlocksInDocumentOrder(state)) {
    if (block.inlineContent == null) continue;
    final chain = namedStyleChain(styles, paragraphStyleIdOf(block));
    if (chain.any((s) => s.id == styleId)) out.add(block.id);
  }
  return out;
}

/// A fresh custom style id derived from [name] (letters/digits only),
/// unique in [styles].
String uniqueNamedStyleId(Map<String, NamedStyle> styles, String name) {
  final base = name
      .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
      .replaceAll(RegExp(r'^[0-9]+'), '');
  final stem = base.isEmpty ? 'Estilo' : base;
  var id = stem;
  var n = 1;
  while (styles.containsKey(id)) {
    id = '$stem${n++}';
  }
  return id;
}
