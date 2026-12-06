/// Helpers for the state table / suggestion parity suites — Dart adaptation of
/// `packages/core/src/test-utils/invariant-i.ts`.
///
/// Divergence: the Dart port stores the tree as linked blocks (tw_doc), not
/// as ¶-terminated Yjs flows, so [flowShape] / [assertInvariantI] read the
/// block tree: each text leaf prints as `id:"text"` (the last text leaf of a
/// section as `id:"text"/sectionId`), each object (table, image, …) as
/// `[id]`.
library;

import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/table_context.dart';

Block? _any(State s, BlockId id) =>
    getBlock(s, id) ?? resolveBlock(s, id)?.block;

String _text(InlineContent ic) => [
      for (final it in ic.items)
        if (it is TextItem) it.text else '￼'
    ].join();

/// The holder's flow as a string (see library doc).
String flowShape(State s, String holderId) {
  final holder = _any(s, BlockId(holderId));
  if (holder == null) throw StateError('flowShape: "$holderId" not found');
  final out = <String>[];
  void walk(BlockId? first, String? sectionId) {
    for (var c = first; c != null;) {
      final b = _any(s, c);
      if (b == null) break;
      if (b.type == 'section') {
        walk(b.firstChildId, b.id);
      } else if (b.inlineContent != null) {
        final last = b.nextSiblingId == null && sectionId != null;
        out.add('${b.id}:"${_text(b.inlineContent!)}"'
            '${last ? '/$sectionId' : ''}');
      } else {
        out.add('[${b.id}]');
      }
      c = b.nextSiblingId;
    }
  }

  walk(holder.firstChildId, null);
  return out.join(' ');
}

/// The first read-model violation of invariant I over the main tree's
/// holders (root, sections, table cells), or null.
String? readViolation(State s) {
  String? check(BlockId holderId) {
    final holder = _any(s, holderId);
    if (holder == null) return 'missing holder $holderId';
    final leaves = <bool>[]; // true = text
    String? walk(BlockId? first, bool inSection) {
      if (inSection && first == null) return 'empty section';
      for (var c = first; c != null;) {
        final b = _any(s, c);
        if (b == null) return 'dangling $c';
        if (b.type == 'section') {
          final bad = walk(b.firstChildId, true);
          if (bad != null) return 'section $c: $bad';
        } else {
          leaves.add(b.inlineContent != null);
          if (b.type == 'table') {
            for (final r in getChildIds(s, b.id)) {
              for (final cell in getChildIds(s, r)) {
                final bad = check(cell);
                if (bad != null) return bad;
              }
            }
          }
        }
        c = b.nextSiblingId;
      }
      return null;
    }

    final bad = walk(holder.firstChildId, false);
    if (bad != null) return 'holder $holderId: $bad';
    if (leaves.isEmpty) return 'holder $holderId: no children';
    for (var i = 0; i < leaves.length; i++) {
      if (!leaves[i] && (i + 1 >= leaves.length || !leaves[i + 1])) {
        return 'holder $holderId: object at $i not followed by a paragraph';
      }
    }
    return null;
  }

  return check(s.rootId);
}

/// Assert invariant I (read model; `storage` is checked identically — the
/// Dart store has no separate storage form).
void assertInvariantI(State s, [String mode = 'storage', String label = '']) {
  final bad = readViolation(s);
  if (bad != null) throw StateError('invariant I ($mode) $label: $bad');
}

/// Child ids of [parentId] as plain strings.
List<String> childIds(State s, String parentId) =>
    [for (final c in getChildIds(s, BlockId(parentId))) c.value];

/// A table cell + its empty paragraph (`${id}p`) — the span suites' `cell()`.
List<Block> cellBlocks(String id, String rowId, Map<String, dynamic>? attrs,
        String? prev, String? next,
        [String content = '']) =>
    [
      Block(
        id: BlockId(id),
        type: 'table-cell',
        attrs: attrs ?? const {},
        parentId: BlockId(rowId),
        prevSiblingId: prev == null ? null : BlockId(prev),
        nextSiblingId: next == null ? null : BlockId(next),
        firstChildId: BlockId('${id}p'),
        lastChildId: BlockId('${id}p'),
      ),
      Block(
        id: BlockId('${id}p'),
        type: 'paragraph',
        attrs: const {},
        parentId: BlockId(id),
        inlineContent: InlineContent(
            content.isEmpty ? const [] : [TextItem(text: content)]),
      ),
    ];

/// `resolveTableContext` that must succeed.
TableContext ctxAt(State s, String blockId) {
  final ctx = resolveTableContext(s, BlockId(blockId));
  if (ctx == null) throw StateError('expected a table context');
  return ctx;
}

/// `doc` document block holding a single `table` child.
Block tDocBlock() => const Block(
    id: BlockId('doc'),
    type: 'document',
    firstChildId: BlockId('table'),
    lastChildId: BlockId('table'));

/// The `table` block under `doc`.
Block tTableBlock(String first, String last, [Map<String, dynamic>? attrs]) =>
    Block(
        id: const BlockId('table'),
        type: 'table',
        attrs: attrs ?? const {},
        parentId: const BlockId('doc'),
        firstChildId: BlockId(first),
        lastChildId: BlockId(last));

/// A `table-row` under `table`.
Block tRowBlock(
        String id, String? prev, String? next, String? first, String? last) =>
    Block(
        id: BlockId(id),
        type: 'table-row',
        parentId: const BlockId('table'),
        prevSiblingId: prev == null ? null : BlockId(prev),
        nextSiblingId: next == null ? null : BlockId(next),
        firstChildId: first == null ? null : BlockId(first),
        lastChildId: last == null ? null : BlockId(last));

/// The `table` grid occupancy as plain strings.
List<List<String?>> tOccupancy(State s, [String tableId = 'table']) => [
      for (final r in buildTableGrid(s, BlockId(tableId))!.occupancy)
        [for (final c in r) c?.value]
    ];
