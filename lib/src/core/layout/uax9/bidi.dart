library;

import 'bidi_class.dart';
import 'mirror.dart';

typedef _B = BidiClass;

class BidiResult {
  /// Per-code-point resolved embedding level.
  final List<int> levels;

  /// Per-code-point ORIGINAL bidi class (used by L1).
  final List<BidiClass> types;
  final int paragraphLevel;
  const BidiResult(this.levels, this.types, this.paragraphLevel);
}

bool _isInitiator(_B t) => t == _B.lri || t == _B.rli || t == _B.fsi;

/// P2/P3 over `types[start, end)` (defaults to the whole list).
int computeParagraphLevel(List<BidiClass> types, [int start = 0, int? end]) {
  final e = end ?? types.length;
  var depth = 0;
  for (var i = start; i < e; i++) {
    final t = types[i];
    if (_isInitiator(t)) {
      depth++;
    } else if (t == _B.pdi) {
      if (depth > 0) depth--;
    } else if (depth == 0) {
      if (t == _B.l) return 0;
      if (t == _B.r || t == _B.al) return 1;
    }
  }
  return 0;
}

/// BD9 isolate pairing. `matchingPDI[i]` = PDI index for an initiator
/// (`codes.length` if unmatched, -1 otherwise); `matchingIsolate[p]` =
/// initiator index for a PDI (-1 if stray / not a PDI).
({List<int> matchingPDI, List<int> matchingIsolate}) computeMatchingPDI(
    List<BidiClass> codes) {
  final n = codes.length;
  final pdi = List<int>.filled(n, -1);
  final iso = List<int>.filled(n, -1);
  final stack = <int>[];
  for (var i = 0; i < n; i++) {
    final t = codes[i];
    if (_isInitiator(t)) {
      stack.add(i);
    } else if (t == _B.pdi && stack.isNotEmpty) {
      final o = stack.removeLast();
      pdi[o] = i;
      iso[i] = o;
    }
  }
  for (final o in stack) {
    pdi[o] = n;
  }
  return (matchingPDI: pdi, matchingIsolate: iso);
}

const int _maxDepth = 125;

class _Status {
  final int level;
  final _B? override; // null = neutral, l or r
  final bool isolate;
  const _Status(this.level, this.override, this.isolate);
}

int _nextOdd(int l) => l + (l.isEven ? 1 : 2);
int _nextEven(int l) => l + (l.isEven ? 2 : 1);

/// X1–X9 (retaining model). Returns levels and working types.
({List<int> levels, List<BidiClass> workingTypes}) applyExplicit(
    List<BidiClass> codes, int paragraphLevel, List<int> matchingPDI) {
  final n = codes.length;
  final levels = List<int>.filled(n, 0);
  final working = List<BidiClass>.from(codes);
  final stack = <_Status>[_Status(paragraphLevel, null, false)];
  var overflowIsolate = 0, overflowEmbedding = 0, validIsolate = 0;

  void applyOverride(int i) {
    final o = stack.last.override;
    if (o != null) working[i] = o;
  }

  void pushEmbedding(int i, bool rtl, _B? override) {
    final cur = stack.last;
    levels[i] = cur.level;
    working[i] = _B.bn;
    final nl = rtl ? _nextOdd(cur.level) : _nextEven(cur.level);
    if (nl <= _maxDepth && overflowIsolate == 0 && overflowEmbedding == 0) {
      stack.add(_Status(nl, override, false));
    } else if (overflowIsolate == 0) {
      overflowEmbedding++;
    }
  }

  void pushIsolate(int i, bool rtl) {
    final cur = stack.last;
    levels[i] = cur.level;
    applyOverride(i);
    final nl = rtl ? _nextOdd(cur.level) : _nextEven(cur.level);
    if (nl <= _maxDepth && overflowIsolate == 0 && overflowEmbedding == 0) {
      validIsolate++;
      stack.add(_Status(nl, null, true));
    } else {
      overflowIsolate++;
    }
  }

  for (var i = 0; i < n; i++) {
    switch (codes[i]) {
      case _B.rle:
        pushEmbedding(i, true, null);
      case _B.lre:
        pushEmbedding(i, false, null);
      case _B.rlo:
        pushEmbedding(i, true, _B.r);
      case _B.lro:
        pushEmbedding(i, false, _B.l);
      case _B.rli:
        pushIsolate(i, true);
      case _B.lri:
        pushIsolate(i, false);
      case _B.fsi:
        pushIsolate(
            i, computeParagraphLevel(codes, i + 1, matchingPDI[i]) == 1);
      case _B.pdi:
        if (overflowIsolate > 0) {
          overflowIsolate--;
        } else if (validIsolate > 0) {
          overflowEmbedding = 0;
          while (!stack.last.isolate) {
            stack.removeLast();
          }
          stack.removeLast();
          validIsolate--;
        }
        levels[i] = stack.last.level;
        applyOverride(i);
      case _B.pdf:
        if (overflowIsolate == 0) {
          if (overflowEmbedding > 0) {
            overflowEmbedding--;
          } else if (!stack.last.isolate && stack.length >= 2) {
            stack.removeLast();
          }
        }
        levels[i] = stack.last.level;
        working[i] = _B.bn;
      case _B.b:
        levels[i] = paragraphLevel;
      case _B.bn:
        levels[i] = stack.last.level;
      default:
        levels[i] = stack.last.level;
        applyOverride(i);
    }
  }
  return (levels: levels, workingTypes: working);
}

class IsolatingRunSequence {
  final List<int> indices;
  final int sos; // 0 = L, 1 = R
  final int eos;
  const IsolatingRunSequence(this.indices, this.sos, this.eos);
}

/// X10 / BD13.
List<IsolatingRunSequence> computeIsolatingRunSequences(
    List<int> levels,
    List<BidiClass> working,
    List<int> matchingPDI,
    List<int> matchingIsolate,
    int paragraphLevel) {
  final n = levels.length;
  final positions = <int>[
    for (var i = 0; i < n; i++)
      if (working[i] != _B.bn) i
  ];
  final runs = <(int, int)>[];
  for (var k = 0; k < positions.length;) {
    final lv = levels[positions[k]];
    var j = k + 1;
    while (j < positions.length && levels[positions[j]] == lv) {
      j++;
    }
    runs.add((k, j));
    k = j;
  }
  final runStartingAt = <int, int>{
    for (var r = 0; r < runs.length; r++) positions[runs[r].$1]: r
  };
  final seqs = <IsolatingRunSequence>[];
  for (var r = 0; r < runs.length; r++) {
    final firstAbs = positions[runs[r].$1];
    if (working[firstAbs] == _B.pdi && matchingIsolate[firstAbs] != -1) {
      continue;
    }
    final indices = <int>[];
    var cur = r;
    while (true) {
      final run = runs[cur];
      for (var k = run.$1; k < run.$2; k++) {
        indices.add(positions[k]);
      }
      final lastAbs = positions[run.$2 - 1];
      if (_isInitiator(working[lastAbs]) && matchingPDI[lastAbs] < n) {
        final next = runStartingAt[matchingPDI[lastAbs]];
        if (next == null) break;
        cur = next;
        continue;
      }
      break;
    }
    final first = indices.first;
    final last = indices.last;
    final seqLevel = levels[first];
    var prevLevel = paragraphLevel;
    for (var p = first - 1; p >= 0; p--) {
      if (working[p] != _B.bn) {
        prevLevel = levels[p];
        break;
      }
    }
    final endsUnmatched = _isInitiator(working[last]) && matchingPDI[last] >= n;
    var nextLevel = paragraphLevel;
    if (!endsUnmatched) {
      for (var p = last + 1; p < n; p++) {
        if (working[p] != _B.bn) {
          nextLevel = levels[p];
          break;
        }
      }
    }
    seqs.add(IsolatingRunSequence(
        indices,
        (seqLevel > prevLevel ? seqLevel : prevLevel) & 1,
        (seqLevel > nextLevel ? seqLevel : nextLevel) & 1));
  }
  return seqs;
}

/// W1–W7, in place on `types`.
void applyWeak(IsolatingRunSequence seq, List<BidiClass> types) {
  final idx = seq.indices;
  final n = idx.length;
  final sosType = seq.sos == 0 ? _B.l : _B.r;

  for (var k = 0; k < n; k++) {
    final a = idx[k];
    if (types[a] != _B.nsm) continue;
    if (k == 0) {
      types[a] = sosType;
    } else {
      final prev = types[idx[k - 1]];
      types[a] = (_isInitiator(prev) || prev == _B.pdi) ? _B.on : prev;
    }
  }
  var lastStrong = sosType;
  for (var k = 0; k < n; k++) {
    final a = idx[k];
    final t = types[a];
    if (t == _B.l || t == _B.r || t == _B.al) {
      lastStrong = t;
    } else if (t == _B.en && lastStrong == _B.al) {
      types[a] = _B.an;
    }
  }
  for (var k = 0; k < n; k++) {
    if (types[idx[k]] == _B.al) types[idx[k]] = _B.r;
  }
  for (var k = 1; k < n - 1; k++) {
    final a = idx[k];
    final t = types[a];
    final prev = types[idx[k - 1]];
    final next = types[idx[k + 1]];
    if (t == _B.es) {
      if (prev == _B.en && next == _B.en) types[a] = _B.en;
    } else if (t == _B.cs) {
      if (prev == _B.en && next == _B.en) {
        types[a] = _B.en;
      } else if (prev == _B.an && next == _B.an) {
        types[a] = _B.an;
      }
    }
  }
  for (var k = 0; k < n;) {
    if (types[idx[k]] != _B.et) {
      k++;
      continue;
    }
    var j = k;
    while (j < n && types[idx[j]] == _B.et) {
      j++;
    }
    final before = k > 0 && types[idx[k - 1]] == _B.en;
    final after = j < n && types[idx[j]] == _B.en;
    if (before || after) {
      for (var m = k; m < j; m++) {
        types[idx[m]] = _B.en;
      }
    }
    k = j;
  }
  for (var k = 0; k < n; k++) {
    final t = types[idx[k]];
    if (t == _B.es || t == _B.et || t == _B.cs) types[idx[k]] = _B.on;
  }
  lastStrong = sosType;
  for (var k = 0; k < n; k++) {
    final a = idx[k];
    final t = types[a];
    if (t == _B.l || t == _B.r) {
      lastStrong = t;
    } else if (t == _B.en && lastStrong == _B.l) {
      types[a] = _B.l;
    }
  }
}

const int _bd16Capacity = 63;

/// 0 = L, 1 = R, -1 = not strong.
int _strongDir(_B t) {
  if (t == _B.l) return 0;
  if (t == _B.r || t == _B.en || t == _B.an) return 1;
  return -1;
}

bool _isNI(_B t) =>
    t == _B.b ||
    t == _B.s ||
    t == _B.ws ||
    t == _B.on ||
    t == _B.fsi ||
    t == _B.lri ||
    t == _B.rli ||
    t == _B.pdi;

/// N0–N2, in place on `types`.
void applyNeutral(IsolatingRunSequence seq, List<int> codePoints,
    List<int> levels, List<BidiClass> types) {
  final idx = seq.indices;
  final n = idx.length;

  final stackKey = List<int>.filled(_bd16Capacity, 0);
  final stackPos = List<int>.filled(_bd16Capacity, 0);
  var size = 0;
  final pairOpen = <int>[];
  final pairClose = <int>[];

  identify:
  for (var k = 0; k < n; k++) {
    final abs = idx[k];
    if (types[abs] != _B.on) continue;
    final bp = bracketPair(codePoints[abs]);
    if (bp == null) continue;
    if (bp.opening) {
      if (size >= _bd16Capacity) break identify;
      stackKey[size] = canonicalBracketEquiv(bp.paired);
      stackPos[size] = k;
      size++;
    } else {
      final closeKey = canonicalBracketEquiv(codePoints[abs]);
      for (var s = size - 1; s >= 0; s--) {
        if (stackKey[s] == closeKey) {
          pairOpen.add(stackPos[s]);
          pairClose.add(k);
          size = s;
          break;
        }
      }
    }
  }

  final order = List<int>.generate(pairOpen.length, (i) => i)
    ..sort((a, b) => pairOpen[a] - pairOpen[b]);
  for (final oi in order) {
    final openPos = pairOpen[oi];
    final closePos = pairClose[oi];
    final openAbs = idx[openPos];
    final closeAbs = idx[closePos];
    final e = levels[openAbs] & 1;
    var sawEmb = false, sawOpp = false;
    for (var k = openPos + 1; k < closePos; k++) {
      final d = _strongDir(types[idx[k]]);
      if (d == -1) continue;
      if (d == e) {
        sawEmb = true;
        break;
      }
      sawOpp = true;
    }
    var resolved = -1;
    if (sawEmb) {
      resolved = e;
    } else if (sawOpp) {
      final opp = 1 - e;
      var context = seq.sos;
      for (var k = openPos - 1; k >= 0; k--) {
        final d = _strongDir(types[idx[k]]);
        if (d != -1) {
          context = d;
          break;
        }
      }
      resolved = context == opp ? opp : e;
    }
    if (resolved != -1) {
      final t = resolved == 0 ? _B.l : _B.r;
      types[openAbs] = t;
      types[closeAbs] = t;
      for (final bpos in [openPos, closePos]) {
        for (var k = bpos + 1; k < n; k++) {
          final a = idx[k];
          if (bidiClass(codePoints[a]) != _B.nsm) break;
          types[a] = t;
        }
      }
    }
  }

  for (var k = 0; k < n;) {
    if (!_isNI(types[idx[k]])) {
      k++;
      continue;
    }
    var j = k;
    while (j < n && _isNI(types[idx[j]])) {
      j++;
    }
    var left = seq.sos;
    if (k > 0) {
      final d = _strongDir(types[idx[k - 1]]);
      if (d != -1) left = d;
    }
    var right = seq.eos;
    if (j < n) {
      final d = _strongDir(types[idx[j]]);
      if (d != -1) right = d;
    }
    if (left == right) {
      final t = left == 0 ? _B.l : _B.r;
      for (var m = k; m < j; m++) {
        types[idx[m]] = t;
      }
    }
    k = j;
  }
  for (var k = 0; k < n; k++) {
    final abs = idx[k];
    if (_isNI(types[abs])) {
      types[abs] = (levels[abs] & 1) == 0 ? _B.l : _B.r;
    }
  }
}

/// I1–I2, in place on `levels`.
void applyImplicit(
    IsolatingRunSequence seq, List<int> levels, List<BidiClass> types) {
  for (final abs in seq.indices) {
    final t = types[abs];
    final lvl = levels[abs];
    if (lvl.isEven) {
      if (t == _B.r) {
        levels[abs] = lvl + 1;
      } else if (t == _B.en || t == _B.an) {
        levels[abs] = lvl + 2;
      }
    } else if (t == _B.l || t == _B.en || t == _B.an) {
      levels[abs] = lvl + 1;
    }
  }
}

/// Full UAX #9 for a single paragraph. Arrays are per code point.
BidiResult resolveBidi(String text, {String baseDirection = 'auto'}) {
  final codePoints = text.runes.toList();
  final codes = [for (final cp in codePoints) bidiClass(cp)];
  final paragraph = baseDirection == 'rtl'
      ? 1
      : baseDirection == 'ltr'
          ? 0
          : computeParagraphLevel(codes);
  final m = computeMatchingPDI(codes);
  final x = applyExplicit(codes, paragraph, m.matchingPDI);
  final levels = x.levels;
  final seqs = computeIsolatingRunSequences(
      levels, x.workingTypes, m.matchingPDI, m.matchingIsolate, paragraph);
  final resolved = List<BidiClass>.from(x.workingTypes);
  for (final seq in seqs) {
    applyWeak(seq, resolved);
    applyNeutral(seq, codePoints, levels, resolved);
    applyImplicit(seq, levels, resolved);
  }
  return BidiResult(levels, codes, paragraph);
}

/// UAX #9 rule L1 — reset to `paragraphLevel` the embedding levels of segment
/// separators (`s`), paragraph separators (`b`), and runs of whitespace /
/// isolate-format characters (`ws`, `lri`, `rli`, `fsi`, `pdi`) that precede an
/// `s`/`b` or end the line slice `[lineStart, lineEnd)`.
///
/// Returns a new list of length `lineEnd - lineStart` indexed relative to
/// `lineStart`. Never mutates `levels`.
List<int> applyL1(
  List<int> levels,
  List<BidiClass> types,
  int paragraphLevel, [
  int lineStart = 0,
  int? lineEnd,
]) {
  final end = lineEnd ?? levels.length;
  final n = end - lineStart;
  if (n <= 0) return const [];
  final lineLevels = [for (var i = 0; i < n; i++) levels[lineStart + i]];
  var inResetRun = true;
  for (var i = n - 1; i >= 0; i--) {
    final code = types[lineStart + i];
    if (code == _B.s || code == _B.b) {
      lineLevels[i] = paragraphLevel;
      inResetRun = true;
    } else if (inResetRun &&
        (code == _B.ws ||
            code == _B.lri ||
            code == _B.rli ||
            code == _B.fsi ||
            code == _B.pdi)) {
      lineLevels[i] = paragraphLevel;
    } else {
      inResetRun = false;
    }
  }
  return lineLevels;
}
