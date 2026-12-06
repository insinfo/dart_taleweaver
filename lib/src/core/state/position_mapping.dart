/// Position mapping across state transitions (`prev → next`) using `peekBlock`
/// and Myers / common-prefix-suffix diffing.
///
/// Port of `state/position-mapping.ts`.
library;

import 'dart:math' as math;

import 'block.dart';
import 'block_id.dart';
import 'block_position.dart';
import 'inline_content.dart';
import 'paragraph_neighbour.dart';
import 'state.dart';

/// Which side an ambiguous position sticks to on insertion at that offset or
/// replacement of surrounding content: `-1` stays before, `1` moves after.
enum Assoc {
  before(-1),
  after(1);

  final int value;
  const Assoc(this.value);
}

/// Result of mapping a single [Position] across a transition.
class MappedPosition {
  final Position? position;
  final bool deleted;

  const MappedPosition({required this.position, required this.deleted});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MappedPosition &&
          position == other.position &&
          deleted == other.deleted;

  @override
  int get hashCode => Object.hash(position, deleted);

  @override
  String toString() => 'MappedPosition(position: $position, deleted: $deleted)';
}

/// Maps positions across one state transition (`prev → next`).
abstract class PositionMapping {
  bool get identity;
  Set<BlockId>? get dirty;

  MappedPosition map(Position position, [Assoc assoc = Assoc.after]);
  bool touches(Position from, Position to);
  bool restructured(BlockId id);
}

class _IdentityMapping implements PositionMapping {
  const _IdentityMapping();

  @override
  bool get identity => true;

  @override
  Set<BlockId>? get dirty => const <BlockId>{};

  @override
  MappedPosition map(Position position, [Assoc assoc = Assoc.after]) =>
      MappedPosition(position: position, deleted: false);

  @override
  bool touches(Position from, Position to) => false;

  @override
  bool restructured(BlockId id) => false;
}

class _UnknownMapping implements PositionMapping {
  const _UnknownMapping();

  @override
  bool get identity => false;

  @override
  Set<BlockId>? get dirty => null;

  @override
  MappedPosition map(Position position, [Assoc assoc = Assoc.after]) =>
      const MappedPosition(position: null, deleted: true);

  @override
  bool touches(Position from, Position to) => true;

  @override
  bool restructured(BlockId id) => true;
}

/// The identity mapping (no-op / selection-only transitions).
const PositionMapping identityMapping = _IdentityMapping();

/// Conservative mapping when the transition's changes are unknown.
const PositionMapping unknownMapping = _UnknownMapping();

// ---------------------------------------------------------------------------
// Diff hunks & per-block mapping
// ---------------------------------------------------------------------------

/// A single edit hunk in prev→next coordinates: `[from, to)` replaced by
/// length `inserted` starting at `nextFrom`.
class _EditHunk {
  final int from;
  final int to;
  final int nextFrom;
  final int nextTo;

  const _EditHunk({
    required this.from,
    required this.to,
    required this.nextFrom,
    required this.nextTo,
  });

  int get delta => (nextTo - nextFrom) - (to - from);
}

/// Flatten a block's inline content into a unit-aligned string of code units
/// (each embed occupies 1 sentinel unit `\uFFFC` so offsets match Position offsets).
String _unitString(Block block) {
  final content = block.inlineContent;
  if (content == null) return '';
  final buf = StringBuffer();
  for (final item in content.items) {
    if (item is TextItem) {
      buf.write(item.text);
    } else {
      buf.writeCharCode(0xFFFC);
    }
  }
  return buf.toString();
}

/// Compute minimal edit hunks transforming [oldStr] into [newStr].
///
/// Port of upstream `diffRegions`: the common suffix, then the common prefix,
/// are stripped first — neither may cross [hint] (an old-coordinate offset the
/// edit is known to touch) nor [nextHint] (its new-coordinate counterpart), so
/// an edit inside repeated text resolves where it happened. A non-trivial
/// middle gets a bounded Myers diff (one replacement hunk past the bound).
List<_EditHunk> _diffStrings(String oldStr, String newStr,
    [int? hint, int? nextHint]) {
  if (oldStr == newStr) return const [];

  var prefix = 0;
  var suffix = 0;
  if (hint == null && nextHint == null) {
    // No edit hint: strip the common prefix first (the Dart port's
    // historical order, relied on by hint-less callers).
    final minLen = math.min(oldStr.length, newStr.length);
    while (prefix < minLen &&
        oldStr.codeUnitAt(prefix) == newStr.codeUnitAt(prefix)) {
      prefix++;
    }
    while (suffix < minLen - prefix &&
        oldStr.codeUnitAt(oldStr.length - 1 - suffix) ==
            newStr.codeUnitAt(newStr.length - 1 - suffix)) {
      suffix++;
    }
  } else {
    // Upstream order: suffix, then prefix — neither crossing a hint.
    var maxSuffix = math.min(oldStr.length, newStr.length);
    if (hint != null) {
      maxSuffix = math.min(maxSuffix, math.max(0, oldStr.length - hint));
    }
    if (nextHint != null) {
      maxSuffix = math.min(maxSuffix, math.max(0, newStr.length - nextHint));
    }
    while (suffix < maxSuffix &&
        oldStr.codeUnitAt(oldStr.length - 1 - suffix) ==
            newStr.codeUnitAt(newStr.length - 1 - suffix)) {
      suffix++;
    }
    var maxPrefix = math.min(oldStr.length - suffix, newStr.length - suffix);
    if (hint != null) maxPrefix = math.min(maxPrefix, hint);
    if (nextHint != null) maxPrefix = math.min(maxPrefix, nextHint);
    while (prefix < maxPrefix &&
        oldStr.codeUnitAt(prefix) == newStr.codeUnitAt(prefix)) {
      prefix++;
    }
  }

  final oldEnd = oldStr.length - suffix;
  final newEnd = newStr.length - suffix;
  final aLen = oldEnd - prefix;
  final bLen = newEnd - prefix;
  if (aLen == 0 || bLen == 0) {
    return [
      _EditHunk(
        from: prefix,
        to: oldEnd,
        nextFrom: prefix,
        nextTo: newEnd,
      ),
    ];
  }

  // For modest middle regions, run Myers diff on code units for fine-grained hunks.
  const maxMyersSum = 2048;
  if (aLen + bLen <= maxMyersSum) {
    final hunks = _myersHunks(oldStr, newStr, prefix, aLen, bLen);
    if (hunks != null) return hunks;
  }

  // When the character-level edit distance is too large (many scattered
  // edits, e.g. replace-all in one long paragraph), diff WORD tokens — far
  // fewer edits — before falling back to one replacement hunk that would
  // swallow the untouched text between the edits (TS `tokenDiff`).
  final tokens = _tokenDiff(
    oldStr.substring(prefix, oldEnd),
    newStr.substring(prefix, newEnd),
  );
  if (tokens != null) {
    return [
      for (final h in tokens)
        _EditHunk(
          from: h.from + prefix,
          to: h.to + prefix,
          nextFrom: h.nextFrom + prefix,
          nextTo: h.nextTo + prefix,
        ),
    ];
  }

  // Fallback: single replacement hunk for the trimmed middle.
  return [
    _EditHunk(
      from: prefix,
      to: oldEnd,
      nextFrom: prefix,
      nextTo: newEnd,
    ),
  ];
}

/// Distinct tokens encodable as Private Use Area chars (U+E000..U+F8FF).
const int _maxDistinctTokens = 0x1900;

final RegExp _tokenPattern = RegExp(r'\s+|\S+');

/// Word-level diff: Myers over whitespace / non-whitespace token sequences,
/// hunks mapped back to character offsets (TS `tokenDiff`). Null past the
/// distance bound.
List<_EditHunk>? _tokenDiff(String a, String b) {
  final ta = [for (final m in _tokenPattern.allMatches(a)) m[0]!];
  final tb = [for (final m in _tokenPattern.allMatches(b)) m[0]!];
  final codes = <String, int>{};
  for (final t in [...ta, ...tb]) {
    if (codes.containsKey(t)) continue;
    if (codes.length >= _maxDistinctTokens) return null;
    codes[t] = 0xe000 + codes.length;
  }
  final ea = String.fromCharCodes([for (final t in ta) codes[t]!]);
  final eb = String.fromCharCodes([for (final t in tb) codes[t]!]);
  if (ea.isEmpty || eb.isEmpty) return null;
  final hunks = _myersHunks(ea, eb, 0, ea.length, eb.length);
  if (hunks == null) return null;
  List<int> offsets(List<String> tokens) {
    final out = <int>[0];
    var acc = 0;
    for (final t in tokens) {
      acc += t.length;
      out.add(acc);
    }
    return out;
  }

  final oa = offsets(ta);
  final ob = offsets(tb);
  return [
    for (final h in hunks)
      _EditHunk(
        from: oa[h.from],
        to: oa[h.to],
        nextFrom: ob[h.nextFrom],
        nextTo: ob[h.nextTo],
      ),
  ];
}

/// One diff hunk: `a[a0, a1)` replaced by `b[b0, b1)` (upstream `Hunk`).
typedef DiffHunk = ({int a0, int a1, int b0, int b1});

/// Diff [a] → [b] into ordered hunks (upstream `diffRegions`).
List<DiffHunk> diffRegions(String a, String b, [int? hint, int? nextHint]) => [
      for (final h in _diffStrings(a, b, hint, nextHint))
        (a0: h.from, a1: h.to, b0: h.nextFrom, b1: h.nextTo),
    ];

List<_EditHunk>? _myersHunks(
  String oldStr,
  String newStr,
  int offset,
  int n,
  int m,
) {
  final maxD = math.min(n + m, 256);
  final vSize = 2 * maxD + 1;
  final v = List<int>.filled(vSize, 0);
  final trace = <List<int>>[];

  var foundD = -1;
  for (var d = 0; d <= maxD; d++) {
    trace.add(List<int>.of(v));
    for (var k = -d; k <= d; k += 2) {
      int x;
      if (k == -d || (k != d && v[k - 1 + maxD] < v[k + 1 + maxD])) {
        x = v[k + 1 + maxD];
      } else {
        x = v[k - 1 + maxD] + 1;
      }
      var y = x - k;
      while (x < n &&
          y < m &&
          oldStr.codeUnitAt(offset + x) == newStr.codeUnitAt(offset + y)) {
        x++;
        y++;
      }
      v[k + maxD] = x;
      if (x >= n && y >= m) {
        foundD = d;
        break;
      }
    }
    if (foundD >= 0) break;
  }
  if (foundD < 0) return null;

  // Backtrack edit operations: (oldStart, oldEnd, newStart, newEnd).
  final rawOps = <({int x0, int y0, int x1, int y1})>[];
  var x = n;
  var y = m;
  for (var d = foundD; d > 0; d--) {
    final prevV = trace[d];
    final k = x - y;
    int prevK;
    if (k == -d || (k != d && prevV[k - 1 + maxD] < prevV[k + 1 + maxD])) {
      prevK = k + 1;
    } else {
      prevK = k - 1;
    }
    final prevX = prevV[prevK + maxD];
    final prevY = prevX - prevK;
    while (x > prevX && y > prevY) {
      x--;
      y--;
    }
    rawOps.add((x0: prevX, y0: prevY, x1: x, y1: y));
    x = prevX;
    y = prevY;
  }

  // Reverse and coalesce adjacent edit ops into hunks.
  final hunks = <_EditHunk>[];
  for (var i = rawOps.length - 1; i >= 0; i--) {
    final op = rawOps[i];
    final f = offset + op.x0;
    final t = offset + op.x1;
    final nf = offset + op.y0;
    final nt = offset + op.y1;
    if (hunks.isNotEmpty && hunks.last.to == f && hunks.last.nextTo == nf) {
      final prev = hunks.removeLast();
      hunks.add(_EditHunk(
        from: prev.from,
        to: t,
        nextFrom: prev.nextFrom,
        nextTo: nt,
      ));
    } else {
      hunks.add(_EditHunk(from: f, to: t, nextFrom: nf, nextTo: nt));
    }
  }
  return hunks;
}

MappedPosition _mapOffsetThroughHunks(
  BlockId blockId,
  int offset,
  List<_EditHunk> hunks,
  Assoc assoc,
) {
  var shift = 0;
  for (final h in hunks) {
    if (offset < h.from) {
      return MappedPosition(
        position: Position(blockId: blockId, offset: offset + shift),
        deleted: false,
      );
    }
    if (offset == h.from && h.from == h.to) {
      // Pure insertion at offset.
      final mapped = assoc == Assoc.before ? h.nextFrom : h.nextTo;
      return MappedPosition(
        position: Position(blockId: blockId, offset: mapped),
        deleted: false,
      );
    }
    if (offset > h.from && offset < h.to) {
      // Strictly inside deleted/replaced range.
      final mapped = assoc == Assoc.before ? h.nextFrom : h.nextTo;
      return MappedPosition(
        position: Position(blockId: blockId, offset: mapped),
        deleted: true,
      );
    }
    if (offset == h.from && h.to > h.from) {
      // Left edge of deletion/replacement.
      final mapped = assoc == Assoc.before ? h.nextFrom : h.nextTo;
      return MappedPosition(
        position: Position(blockId: blockId, offset: mapped),
        deleted: assoc == Assoc.after,
      );
    }
    if (offset == h.to && h.to > h.from) {
      // Right edge of deletion/replacement.
      final mapped = h.nextTo;
      return MappedPosition(
        position: Position(blockId: blockId, offset: mapped),
        deleted: assoc == Assoc.before,
      );
    }
    shift += h.delta;
  }
  return MappedPosition(
    position: Position(blockId: blockId, offset: offset + shift),
    deleted: false,
  );
}

bool _hunksTouch(List<_EditHunk> hunks, int from, int to) {
  for (final h in hunks) {
    // Pure insertion strictly inside (from, to).
    if (h.from == h.to) {
      if (h.from > from && h.from < to) return true;
    } else {
      // Deletion/replacement overlapping [from, to).
      if (h.from < to && h.to > from) return true;
    }
  }
  return false;
}

class _DiffPositionMapping implements PositionMapping {
  final Set<BlockId> _dirty;
  final Map<BlockId, List<_EditHunk>> _hunksByBlock;
  final Map<BlockId, ({BlockId targetId, int baseOffset, int splitAt})> _splits;

  /// Blocks split with the upstream shape (the NEW block is the head before
  /// the cut; the block keeps its id and the tail).
  final Map<BlockId, ({BlockId headId, int splitAt})> _headSplits;

  /// Blocks merged away (`joinWithNext`: ¶L deleted, the FOLLOWING block R
  /// survives holding L's kept prefix first): a position in L at offset `o`
  /// maps to `(R, o)` while `o <= keep`, else to `(R, keep)` (deleted). A
  /// block wholly inside a cross-block delete has `keep` = its run's seam and
  /// `whole` set.
  final Map<BlockId, ({BlockId targetId, int keep, bool whole})> _merges;

  /// Merge survivors R (holding `L[0, keep) ⊕ R[cut..)`): R's own content
  /// keeps its identity, so `(R, o)` maps to `(R, keep + o - cut)` for
  /// `o >= cut` whatever the assoc (upstream: the deleted ¶ is one unit, the
  /// seam is not an insertion point), and to the seam `(R, keep)` (deleted)
  /// for a position inside R's deleted prefix.
  final Map<BlockId, ({int keep, int cut})> _survivors;
  final Set<BlockId> _restructured;
  final Set<BlockId> _unknown;

  _DiffPositionMapping({
    required Set<BlockId> dirty,
    required Map<BlockId, List<_EditHunk>> hunksByBlock,
    required Map<BlockId, ({BlockId targetId, int baseOffset, int splitAt})>
        splits,
    Map<BlockId, ({BlockId headId, int splitAt})> headSplits = const {},
    Map<BlockId, ({BlockId targetId, int keep, bool whole})> merges = const {},
    Map<BlockId, ({int keep, int cut})> survivors = const {},
    required Set<BlockId> restructured,
    required Set<BlockId> unknown,
  })  : _dirty = dirty,
        _hunksByBlock = hunksByBlock,
        _splits = splits,
        _headSplits = headSplits,
        _merges = merges,
        _survivors = survivors,
        _restructured = restructured,
        _unknown = unknown;

  @override
  bool get identity =>
      _hunksByBlock.values.every((h) => h.isEmpty) &&
      _splits.isEmpty &&
      _headSplits.isEmpty &&
      _merges.isEmpty &&
      _restructured.isEmpty &&
      _unknown.isEmpty;

  @override
  Set<BlockId>? get dirty => _dirty;

  @override
  MappedPosition map(Position position, [Assoc assoc = Assoc.after]) {
    if (!_dirty.contains(position.blockId)) {
      return MappedPosition(position: position, deleted: false);
    }
    if (_unknown.contains(position.blockId)) {
      return const MappedPosition(position: null, deleted: true);
    }
    final headSplit = _headSplits[position.blockId];
    if (headSplit != null) {
      // Upstream split shape: the text before the cut moved into the new
      // HEAD block; the block keeps its id and the tail.
      if (position.offset < headSplit.splitAt ||
          (position.offset == headSplit.splitAt && assoc == Assoc.before)) {
        return MappedPosition(
          position:
              Position(blockId: headSplit.headId, offset: position.offset),
          deleted: false,
        );
      }
      return MappedPosition(
        position: Position(
          blockId: position.blockId,
          offset: position.offset - headSplit.splitAt,
        ),
        deleted: false,
      );
    }
    final merge = _merges[position.blockId];
    if (merge != null) {
      final kept = !merge.whole && position.offset <= merge.keep;
      return MappedPosition(
        position: Position(
          blockId: merge.targetId,
          offset: kept ? position.offset : merge.keep,
        ),
        deleted: !kept,
      );
    }
    final survivor = _survivors[position.blockId];
    if (survivor != null) {
      final inside = position.offset < survivor.cut;
      return MappedPosition(
        position: Position(
          blockId: position.blockId,
          offset: inside
              ? survivor.keep
              : survivor.keep + position.offset - survivor.cut,
        ),
        deleted: inside,
      );
    }
    final split = _splits[position.blockId];
    if (split != null) {
      if (position.offset > split.splitAt ||
          (position.offset == split.splitAt && assoc == Assoc.after)) {
        return MappedPosition(
          position: Position(
            blockId: split.targetId,
            offset: split.baseOffset + (position.offset - split.splitAt),
          ),
          deleted: false,
        );
      }
      return MappedPosition(position: position, deleted: false);
    }
    if (_restructured.contains(position.blockId)) {
      return const MappedPosition(position: null, deleted: true);
    }
    final hunks = _hunksByBlock[position.blockId];
    if (hunks == null || hunks.isEmpty) {
      return MappedPosition(position: position, deleted: false);
    }
    return _mapOffsetThroughHunks(
        position.blockId, position.offset, hunks, assoc);
  }

  @override
  bool touches(Position from, Position to) {
    if (from.blockId == to.blockId) {
      if (!_dirty.contains(from.blockId)) return false;
      if (_unknown.contains(from.blockId) ||
          _restructured.contains(from.blockId)) {
        return true;
      }
      final survivor = _survivors[from.blockId];
      if (survivor != null) return from.offset < survivor.cut;
      final splitAt =
          _splits[from.blockId]?.splitAt ?? _headSplits[from.blockId]?.splitAt;
      if (splitAt != null) {
        return splitAt > from.offset && splitAt < to.offset;
      }
      final hunks = _hunksByBlock[from.blockId];
      return hunks != null && _hunksTouch(hunks, from.offset, to.offset);
    }
    // Cross-block range: conservative if any dirty block is restructured or unknown.
    for (final id in _dirty) {
      if (_unknown.contains(id) ||
          _restructured.contains(id) ||
          _splits.containsKey(id) ||
          _headSplits.containsKey(id)) {
        return true;
      }
      final hunks = _hunksByBlock[id];
      if (hunks != null && hunks.isNotEmpty) return true;
    }
    return false;
  }

  @override
  bool restructured(BlockId id) =>
      _restructured.contains(id) ||
      _unknown.contains(id) ||
      _splits.containsKey(id) ||
      _headSplits.containsKey(id) ||
      _merges.values.any((m) => m.targetId == id);
}

/// Whether dirty block [id], uncached in [prev], existed before the
/// transition: `true` / `false`, or null when it cannot be told (upstream
/// `existedInPrev`). Walks back over uncached blocks (next-state links) to the
/// first block prev knows, then forward along prev's links.
bool? _existedInPrev(BlockId id, Block? after, Document prev, Document next) {
  if (after == null) return true; // deleted by this transition ⇒ it existed
  Block? prevGet(BlockId x) => peekBlock(prev, x);
  Block? nextGet(BlockId x) => resolveBlock(next, x)?.block;
  final walked = <BlockId>{id};
  var cur = after;
  for (var guard = 0; guard < 100000; guard++) {
    final sibId = cur.prevSiblingId;
    if (sibId == null) {
      final parentId = cur.parentId;
      if (parentId == null) return null;
      final parent = prevGet(parentId);
      return parent == null
          ? null
          : _linkedForward(parent.firstChildId, id, walked, prevGet, nextGet);
    }
    final sib = prevGet(sibId);
    if (sib != null) {
      return _linkedForward(sib.nextSiblingId, id, walked, prevGet, nextGet);
    }
    final sibNext = nextGet(sibId);
    if (sibNext == null) return null;
    walked.add(sibId);
    cur = sibNext;
  }
  return null;
}

/// From a known block's OLD forward link [start], walk prev's sibling chain
/// over blocks the transition deleted (upstream `linkedForward`).
bool? _linkedForward(
  BlockId? start,
  BlockId id,
  Set<BlockId> walked,
  Block? Function(BlockId) prevGet,
  Block? Function(BlockId) nextGet,
) {
  var x = start;
  for (var guard = 0; guard < 100000; guard++) {
    if (x == null)
      return false; // the run was appended after the old last child
    if (x == id) return true;
    if (nextGet(x) != null) return walked.contains(x) ? null : false;
    final gone = prevGet(x);
    if (gone == null) return null;
    x = gone.nextSiblingId;
  }
  return null;
}

/// Build a [PositionMapping] across `prev → next` for the given [dirtyIds].
///
/// Reads `prev` exclusively through [peekBlock] (cache-only, safe on a
/// superseded [Document]) and `next` through [resolveBlock].
///
/// [hint] (optional) is a prev-coordinate position the edit is known to touch
/// (e.g. the caret before it) and [nextHint] its next-coordinate counterpart
/// (the caret after it): an edit inside repeated text then maps where it
/// happened (upstream `createPositionMapping(prev, next, dirty, hint, nextHint)`).
PositionMapping createPositionMapping(
  Document prev,
  Document next,
  Set<BlockId>? dirtyIds, [
  Position? hint,
  Position? nextHint,
]) {
  if (identical(prev, next)) return identityMapping;
  if (dirtyIds == null) return unknownMapping;
  if (dirtyIds.isEmpty) return identityMapping;

  final hunksByBlock = <BlockId, List<_EditHunk>>{};
  final splits = <BlockId, ({BlockId targetId, int baseOffset, int splitAt})>{};
  final headSplits = <BlockId, ({BlockId headId, int splitAt})>{};
  final merges = <BlockId, ({BlockId targetId, int keep, bool whole})>{};
  final restructured = <BlockId>{};
  final unknown = <BlockId>{};

  for (final id in dirtyIds) {
    final oldBlock = peekBlock(prev, id);
    final newBlock = resolveBlock(next, id)?.block;

    if (oldBlock == null && newBlock == null) continue;
    if (oldBlock == null) {
      // Not cached in prev: newly inserted, or a COLD block whose previous
      // content is unknown — positions in it are then unmappable.
      if (_existedInPrev(id, newBlock, prev, next) != false) unknown.add(id);
      continue;
    }
    if (newBlock == null) {
      // Block was deleted — or merged away into the block after it.
      restructured.add(id);
      final merge = _mergeOf(prev, next, dirtyIds, oldBlock);
      if (merge != null) merges[id] = merge;
      continue;
    }
    if (oldBlock.inlineContent == null || newBlock.inlineContent == null) {
      if (oldBlock.type != newBlock.type) restructured.add(id);
      continue;
    }

    final oldStr = _unitString(oldBlock);
    final newStr = _unitString(newBlock);
    if (oldStr == newStr) continue;

    // Detect clean paragraph split: newStr is a prefix of oldStr and nextSibling
    // is a newly created dirty block whose content is the exact suffix!
    if (oldStr.startsWith(newStr) && newBlock.nextSiblingId != null) {
      final sibId = newBlock.nextSiblingId!;
      if (dirtyIds.contains(sibId) && peekBlock(prev, sibId) == null) {
        final sib = resolveBlock(next, sibId)?.block;
        if (sib != null &&
            sib.inlineContent != null &&
            _unitString(sib) == oldStr.substring(newStr.length)) {
          splits[id] = (
            targetId: sibId,
            baseOffset: 0,
            splitAt: newStr.length,
          );
          continue;
        }
      }
    }

    // The upstream split shape (`splitBlockAtPosition`): newStr is a SUFFIX
    // of oldStr and the block before it — its previous sibling, or across a
    // section break (`applySectionBreak`) the previous section's last block —
    // is a newly created dirty block holding the exact prefix (the head took
    // the text before the cut).
    final headBefore =
        oldStr.endsWith(newStr) ? blockBefore(next, newBlock)?.block.id : null;
    if (headBefore != null) {
      final headId = headBefore;
      if (dirtyIds.contains(headId) && peekBlock(prev, headId) == null) {
        final head = resolveBlock(next, headId)?.block;
        final cut = oldStr.length - newStr.length;
        if (head != null &&
            head.inlineContent != null &&
            _unitString(head) == oldStr.substring(0, cut)) {
          headSplits[id] = (headId: headId, splitAt: cut);
          continue;
        }
      }
    }

    hunksByBlock[id] = _diffStrings(
      oldStr,
      newStr,
      hint != null && hint.blockId == id
          ? math.min(hint.offset, oldStr.length)
          : null,
      nextHint != null && nextHint.blockId == id
          ? math.min(nextHint.offset, newStr.length)
          : null,
    );
  }

  // A merge survivor's text is `L[0, keep) ⊕ R[cut..)`: map it by that
  // shape rather than by a text diff (which would treat the joined prefix as
  // an insertion at R's offset 0 and split the seam by assoc).
  final survivors = <BlockId, ({int keep, int cut})>{};
  for (final m in merges.values) {
    final oldR = peekBlock(prev, m.targetId);
    final newR = resolveBlock(next, m.targetId)?.block;
    if (oldR?.inlineContent == null || newR?.inlineContent == null) continue;
    final cut =
        _unitString(oldR!).length - (_unitString(newR!).length - m.keep);
    if (cut < 0) continue;
    survivors[m.targetId] = (keep: m.keep, cut: cut);
    hunksByBlock.remove(m.targetId);
  }

  final mapping = _DiffPositionMapping(
    dirty: Set<BlockId>.unmodifiable(dirtyIds),
    hunksByBlock: hunksByBlock,
    splits: splits,
    headSplits: headSplits,
    merges: merges,
    survivors: survivors,
    restructured: restructured,
    unknown: unknown,
  );
  return mapping.identity ? identityMapping : mapping;
}

/// The merge shape of a deleted text block [gone] (`joinWithNext` /
/// cross-block `deleteRange`: ¶L and the crossed ¶s deleted, the FOLLOWING
/// text block R survives holding `L[0, keep) ⊕ R[f..)`): R is the first block
/// after [gone] in prev's sibling chain that survives, reached over blocks
/// this transition deleted. Null when [gone] is not a text block, no dirty
/// text block survives after the run, or R's new text is not that shape (R
/// unchanged: a plain removal).
({BlockId targetId, int keep, bool whole})? _mergeOf(
  Document prev,
  Document next,
  Set<BlockId> dirtyIds,
  Block gone,
) {
  if (gone.inlineContent == null) return null;
  bool deletedHere(BlockId id) =>
      dirtyIds.contains(id) && resolveBlock(next, id) == null;

  // The run's head: walk back over deleted siblings.
  var head = gone;
  for (var guard = 0; guard < 100000; guard++) {
    final prevId = head.prevSiblingId;
    if (prevId == null || !deletedHere(prevId)) break;
    final b = peekBlock(prev, prevId);
    if (b == null) break;
    head = b;
  }
  if (head.inlineContent == null) return null;

  // The survivor R: walk forward over deleted siblings — across a deleted
  // section break (`deleteSectionBreak`) into the next section.
  Block? survivorOld;
  var at = gone;
  var cur = gone.nextSiblingId ?? _firstAcrossSection(prev, at);
  for (var guard = 0; cur != null && guard < 100000; guard++) {
    if (!deletedHere(cur)) {
      survivorOld = peekBlock(prev, cur);
      break;
    }
    final b = peekBlock(prev, cur);
    if (b == null) break;
    at = b;
    cur = b.nextSiblingId ?? _firstAcrossSection(prev, at);
  }
  if (survivorOld == null ||
      survivorOld.inlineContent == null ||
      !dirtyIds.contains(survivorOld.id)) {
    return null;
  }
  final survivorNew = resolveBlock(next, survivorOld.id)?.block;
  if (survivorNew == null || survivorNew.inlineContent == null) return null;

  final oldHead = _unitString(head);
  final oldR = _unitString(survivorOld);
  final newR = _unitString(survivorNew);
  if (newR == oldR) return null;
  var keep = 0;
  final maxKeep = math.min(oldHead.length, newR.length);
  while (keep < maxKeep && oldHead.codeUnitAt(keep) == newR.codeUnitAt(keep)) {
    keep++;
  }
  if (!oldR.endsWith(newR.substring(keep))) return null;
  return (targetId: survivorOld.id, keep: keep, whole: head.id != gone.id);
}

/// The first block of the section after [last]'s doc-root section in [prev]
/// (read through [peekBlock]), or null when [last] is not in a doc-root
/// section or no later section has a block.
BlockId? _firstAcrossSection(Document prev, Block last) {
  final parentId = last.parentId;
  final section = parentId == null ? null : peekBlock(prev, parentId);
  if (section == null ||
      section.type != 'section' ||
      section.parentId != prev.rootId) {
    return null;
  }
  final nextId = section.nextSiblingId;
  final next = nextId == null ? null : peekBlock(prev, nextId);
  return next?.firstChildId;
}

/// Compose a sequence of [PositionMapping]s in order.
PositionMapping composeMappings(List<PositionMapping> mappings) {
  final live = mappings.where((m) => !m.identity).toList();
  if (live.isEmpty) return identityMapping;
  if (live.length == 1) return live.single;

  Set<BlockId>? unionDirty = <BlockId>{};
  for (final m in live) {
    final d = m.dirty;
    if (d == null) {
      unionDirty = null;
      break;
    }
    unionDirty!.addAll(d);
  }

  return _ComposedPositionMapping(
    mappings: live,
    dirty: unionDirty == null ? null : Set<BlockId>.unmodifiable(unionDirty),
  );
}

class _ComposedPositionMapping implements PositionMapping {
  final List<PositionMapping> _mappings;
  @override
  final Set<BlockId>? dirty;

  const _ComposedPositionMapping({
    required List<PositionMapping> mappings,
    required this.dirty,
  }) : _mappings = mappings;

  @override
  bool get identity => false;

  @override
  MappedPosition map(Position position, [Assoc assoc = Assoc.after]) {
    Position? pos = position;
    var deleted = false;
    for (final m in _mappings) {
      if (pos == null) break;
      final r = m.map(pos, assoc);
      pos = r.position;
      deleted = deleted || r.deleted;
    }
    return MappedPosition(position: pos, deleted: deleted || pos == null);
  }

  @override
  bool touches(Position from, Position to) {
    Position? curFrom = from;
    Position? curTo = to;
    for (final m in _mappings) {
      if (curFrom == null || curTo == null) return true;
      if (m.touches(curFrom, curTo)) return true;
      curFrom = m.map(curFrom, Assoc.after).position;
      curTo = m.map(curTo, Assoc.before).position;
    }
    return false;
  }

  @override
  bool restructured(BlockId id) => _mappings.any((m) => m.restructured(id));
}
