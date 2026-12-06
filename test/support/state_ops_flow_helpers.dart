/// Helpers for the `state/ops` parity suites (slice F4b): a tree-model
/// emulation of upstream's `flowShape` (`test-utils/invariant-i.ts`) and a
/// few read helpers.
///
/// Divergence: the Dart port stores a block tree (TwDoc), not a CRDT flow of
/// ¶ marks, so [flowShape] is derived from the tree — each text leaf as
/// `id:"text"` (a leaf ending a non-final section `S` as `id:"text"/S`),
/// each object / table as `[id]`. The final section is the root's last
/// child (there is no implicit final section).
library;

import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/build_state_from_blocks.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';

BlockId id(String s) => BlockId(s);

/// Child ids of [parent], in order.
List<String> childIds(State s, String parent) => [
      for (var c = resolveBlock(s, BlockId(parent))?.block.firstChildId;
          c != null;
          c = resolveBlock(s, c)?.block.nextSiblingId)
        c.value,
    ];

/// The plain text of [blockId] (an embed reads as U+FFFC).
String textOf(State s, String blockId) =>
    (resolveBlock(s, BlockId(blockId))?.block.inlineContent?.items ??
            const <InlineItem>[])
        .map((i) => i is TextItem ? i.text : '￼')
        .join();

/// The inline items of [blockId].
List<InlineItem>? itemsOf(State s, String blockId) =>
    resolveBlock(s, BlockId(blockId))?.block.inlineContent?.items;

/// Tree emulation of upstream `flowShape(document, holderId)`.
String flowShape(State s, String holderId) {
  final out = <String>[];
  final root = s.rootId.value;
  void walk(String parent) {
    for (final cid in childIds(s, parent)) {
      final b = resolveBlock(s, BlockId(cid))!.block;
      if (b.type == 'section' ||
          (b.firstChildId != null &&
              b.inlineContent == null &&
              b.type != 'table' &&
              b.type != 'table-of-contents')) {
        walk(cid);
        continue;
      }
      if (b.inlineContent == null) {
        out.add('[$cid]');
        continue;
      }
      var entry = '$cid:"${textOf(s, cid)}"';
      final parentBlock =
          b.parentId == null ? null : resolveBlock(s, b.parentId!)?.block;
      if (b.nextSiblingId == null &&
          parentBlock != null &&
          parentBlock.type == 'section' &&
          !(parentBlock.parentId?.value == root &&
              parentBlock.nextSiblingId == null)) {
        entry = '$entry/${parentBlock.id.value}';
      }
      out.add(entry);
    }
  }

  walk(holderId);
  return out.join(' ');
}

/// `doc > [paragraphs]` from `(id, items)` pairs, linked in order.
State paragraphsDoc(List<(String, List<InlineItem>)> paras,
    {List<Block>? embedContents}) {
  final ids = [for (final p in paras) p.$1];
  return buildStateFromBlocks(BuildStateFromBlocksArgs(
    rootId: const BlockId('doc'),
    blocks: [
      Block(
        id: const BlockId('doc'),
        type: 'document',
        firstChildId: ids.isEmpty ? null : BlockId(ids.first),
        lastChildId: ids.isEmpty ? null : BlockId(ids.last),
      ),
      for (var i = 0; i < paras.length; i++)
        Block(
          id: BlockId(paras[i].$1),
          type: 'paragraph',
          parentId: const BlockId('doc'),
          prevSiblingId: i > 0 ? BlockId(ids[i - 1]) : null,
          nextSiblingId: i + 1 < ids.length ? BlockId(ids[i + 1]) : null,
          inlineContent: InlineContent(paras[i].$2),
        ),
    ],
    embedContents: embedContents,
  ));
}

/// `createSpan(createPosition(a, ao), createPosition(f, fo))`.
Span spanOf(String a, int ao, String f, int fo) => Span(
      anchor: Position(blockId: BlockId(a), offset: ao),
      focus: Position(blockId: BlockId(f), offset: fo),
    );

/// A collapsed span at (b, o).
Span caretSpan(String b, int o) => spanOf(b, o, b, o);

/// A text item summary `{text, attrs}` / `{embed}` for loose matching.
Object? itemShape(InlineItem item) => item is TextItem
    ? {'text': item.text, 'attrs': item.attrs}
    : {'embed': (item as EmbedItem).embedType};

/// Counts top-level transactions on [s]'s doc while [run] runs.
int countTransactions(State s, void Function() run) {
  var n = 0;
  void listener(Set<String> ids, Object? origin) => n++;
  s.doc.onAfterTransaction(listener);
  try {
    run();
  } finally {
    s.doc.offAfterTransaction(listener);
  }
  return n;
}
