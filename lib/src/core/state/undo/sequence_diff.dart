/// Myers alignment of two integer sequences, used by the selective undo to
/// give the units of a document flow (characters, embeds, block marks) an
/// identity across two versions.
library;

import 'dart:typed_data';

/// The matched index pairs of a longest-common-subsequence alignment of [a]
/// and [b], in increasing order: `matchA[i]` is the index in [b] matched to
/// `a[i]` (or `-1`), `matchB[j]` the index in [a] matched to `b[j]`.
class SequenceAlignment {
  final Int32List matchA;
  final Int32List matchB;

  SequenceAlignment(this.matchA, this.matchB);
}

/// Above this many edits the middle of the alignment is given up (treated as
/// one replacement) to bound time and memory.
const int _maxEdits = 2000;

/// Align [a] with [b] (common prefix / suffix trimmed, Myers O(ND) diff on
/// the middle).
SequenceAlignment alignSequences(List<int> a, List<int> b) {
  final matchA = Int32List(a.length)..fillRange(0, a.length, -1);
  final matchB = Int32List(b.length)..fillRange(0, b.length, -1);
  var start = 0;
  while (start < a.length && start < b.length && a[start] == b[start]) {
    matchA[start] = start;
    matchB[start] = start;
    start++;
  }
  var endA = a.length;
  var endB = b.length;
  while (endA > start && endB > start && a[endA - 1] == b[endB - 1]) {
    endA--;
    endB--;
    matchA[endA] = endB;
    matchB[endB] = endA;
  }
  final n = endA - start;
  final m = endB - start;
  if (n == 0 || m == 0) return SequenceAlignment(matchA, matchB);

  final max = n + m;
  final offset = max + 1;
  final v = Int32List(2 * max + 3);
  final trace = <Int32List>[];
  var found = false;
  for (var d = 0; d <= max && d <= _maxEdits; d++) {
    // Keep only the diagonals step `d` can read: [-d-1, d+1].
    trace.add(Int32List.fromList(v.sublist(offset - d - 1, offset + d + 2)));
    for (var k = -d; k <= d; k += 2) {
      int x;
      if (k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1])) {
        x = v[offset + k + 1];
      } else {
        x = v[offset + k - 1] + 1;
      }
      var y = x - k;
      while (x < n && y < m && a[start + x] == b[start + y]) {
        x++;
        y++;
      }
      v[offset + k] = x;
      if (x >= n && y >= m) {
        found = true;
        break;
      }
    }
    if (found) break;
  }
  if (!found) return SequenceAlignment(matchA, matchB);

  var x = n;
  var y = m;
  for (var d = trace.length - 1; d >= 0; d--) {
    final vd = trace[d];
    int at(int k) => vd[k + d + 1];
    final k = x - y;
    int prevK;
    if (k == -d || (k != d && at(k - 1) < at(k + 1))) {
      prevK = k + 1;
    } else {
      prevK = k - 1;
    }
    final prevX = d == 0 ? 0 : at(prevK);
    final prevY = d == 0 ? 0 : prevX - prevK;
    while (x > prevX && y > prevY) {
      x--;
      y--;
      matchA[start + x] = start + y;
      matchB[start + y] = start + x;
    }
    x = prevX;
    y = prevY;
  }
  return SequenceAlignment(matchA, matchB);
}
