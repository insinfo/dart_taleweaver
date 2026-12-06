// Port of packages/core/src/layout/uax9/*.test.ts: bidi-class, bidi, mirror,
// reorder and conformance (the vendored BidiCharacterTest.txt / BidiTest.txt,
// read from referencias/).
//
// Not ported: bidi-class-table.test.ts (a TS codegen-drift guard over
// `scripts/gen-uax9-table.ts`; the Dart table has no generator script).
//
// API mapping / accepted divergences:
// - TS `CC.X` numeric class codes → Dart `BidiClass.x`; TS `bidiClass()`
//   returns the class NAME string ("R"), Dart returns the enum.
// - TS `resolveBidiLevels(s, dir)` → Dart `resolveBidi(s, baseDirection: dir)`.
// - TS `applyExplicit(codes, para, matchingPDI, matchingIsolate)` → Dart drops
//   the unused `matchingIsolate`; TS `computeIsolatingRunSequences(codes, …)`
//   → Dart drops the leading `codes`.
// - TS `bracketPair` → `{paired, kind: "open"|"close"}`; Dart →
//   `(paired:, opening:)`.
// - TS `reorderVisual(levels, types, para, lineStart, lineEnd)` applies L1+L2.
//   Dart `reorderVisual(levels)` is L2-only (an alias of
//   `reorderRunsByLevel`), so the TS calls are emulated with
//   `reorderRunsByLevel(applyL1(levels, types, para, start, end))`.
// - `UAX9_UNICODE_VERSION` has no Dart counterpart; the barrel check reads the
//   text of lib/taleweaver_core.dart.
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:taleweaver/src/core/layout/uax9/index.dart';

const _dataDir =
    'referencias/taleweaver-main/packages/core/src/layout/uax9/data';

typedef _C = BidiClass;

// Explicit-formatting code points used by the X-pass tests.
const _rle = '\u202B';
const _pdf = '\u202C';
const _lro = '\u202D';
const _rlo = '\u202E';
const _lri = '\u2066';
const _rli = '\u2067';
const _fsi = '\u2068';
const _pdi = '\u2069';

// Strong / weak / neutral code points used by the W/N/I tests.
const _heb = 'א'; // R
const _arb = 'ا'; // AL
const _and = '٠'; // AN
const _nsm = '́'; // NSM
const _es = '+';
const _cs = ',';
const _et = r'$';
final _langle = String.fromCharCode(0x2329); // paired 232A, canon ≡ 3008
final _rangleCanon = String.fromCharCode(0x3009); // canon ≡ 232A
const _enDigit = '1';

List<BidiClass> _codes(String s) => [for (final cp in s.runes) bidiClass(cp)];

/// TS `reorderVisual(levels, types, para, start, end)` (L1 + L2).
List<int> _reorderVisual(List<int> levels, List<BidiClass> types, int para,
        int start, int end) =>
    reorderRunsByLevel(applyL1(levels, types, para, start, end));

({List<int> levels, List<BidiClass> workingTypes}) _runExplicit(
    String s, int para) {
  final c = _codes(s);
  final m = computeMatchingPDI(c);
  return applyExplicit(c, para, m.matchingPDI);
}

List<IsolatingRunSequence> _runSeqs(String s, int para) {
  final c = _codes(s);
  final m = computeMatchingPDI(c);
  final x = applyExplicit(c, para, m.matchingPDI);
  return computeIsolatingRunSequences(
      x.levels, x.workingTypes, m.matchingPDI, m.matchingIsolate, para);
}

/// Runs X → W (and optionally N / I) for `s`; returns (resolvedTypes, levels).
(List<BidiClass>, List<int>) _run(String s, int para,
    {bool neutral = false, bool implicit = false}) {
  final c = _codes(s);
  final cps = s.runes.toList();
  final m = computeMatchingPDI(c);
  final x = applyExplicit(c, para, m.matchingPDI);
  final seqs = computeIsolatingRunSequences(
      x.levels, x.workingTypes, m.matchingPDI, m.matchingIsolate, para);
  final resolved = List<BidiClass>.from(x.workingTypes);
  for (final seq in seqs) {
    applyWeak(seq, resolved);
    if (neutral || implicit) applyNeutral(seq, cps, x.levels, resolved);
    if (implicit) applyImplicit(seq, x.levels, resolved);
  }
  return (resolved, x.levels);
}

List<BidiClass> _runWeak(String s, int para) => _run(s, para).$1;
List<BidiClass> _runNeutral(String s, int para) =>
    _run(s, para, neutral: true).$1;
List<int> _runImplicit(String s, int para) => _run(s, para, implicit: true).$2;

void main() {
  // ---------------------------------------------------------------------------
  // bidi-class.test.ts
  // ---------------------------------------------------------------------------
  group('bidiClass', () {
    test('classifies representative codepoints', () {
      expect(bidiClass(0x41), _C.l);
      expect(bidiClass(0x5d0), _C.r);
      expect(bidiClass(0x627), _C.al);
      expect(bidiClass(0x30), _C.en);
      expect(bidiClass(0x660), _C.an);
      expect(bidiClass(0x20), _C.ws);
      expect(bidiClass(0x21), _C.on);
      expect(bidiClass(0x2066), _C.lri);
      expect(bidiClass(0x2069), _C.pdi);
      expect(bidiClass(0x202a), _C.lre);
      expect(bidiClass(0x300), _C.nsm);
      expect(bidiClass(0x2029), _C.b);
      expect(bidiClass(0x9), _C.s);
    });

    test('honors @missing default-bidi ranges for unassigned codepoints', () {
      expect(bidiClass(0x5eb), _C.r);
    });
  });

  // ---------------------------------------------------------------------------
  // mirror.test.ts
  // ---------------------------------------------------------------------------
  group('bidiMirror / bracketPair', () {
    test('mirrors paired punctuation', () {
      expect(bidiMirror(0x28), 0x29);
      expect(bidiMirror(0x29), 0x28);
      expect(bidiMirror(0x5b), 0x5d);
      expect(bidiMirror(0xab), 0xbb);
      expect(bidiMirror(0x41), isNull);
    });

    test('identifies bracket pairs with open/close kind for N0', () {
      expect(bracketPair(0x28), (paired: 0x29, opening: true));
      expect(bracketPair(0x29), (paired: 0x28, opening: false));
      expect(bracketPair(0x5b), (paired: 0x5d, opening: true));
      expect(bracketPair(0x41), isNull);
    });

    test(
        'exposes both angle-bracket forms raw + canonical-equivalence for N0 '
        '(BD16)', () {
      expect(bracketPair(0x2329), (paired: 0x232a, opening: true));
      expect(bracketPair(0x232a), (paired: 0x2329, opening: false));
      expect(bracketPair(0x3008), (paired: 0x3009, opening: true));
      expect(bracketPair(0x3009), (paired: 0x3008, opening: false));
      expect(canonicalBracketEquiv(0x2329), 0x3008);
      expect(canonicalBracketEquiv(0x3008), 0x3008);
      expect(canonicalBracketEquiv(0x232a), 0x3009);
      expect(canonicalBracketEquiv(0x3009), 0x3009);
      expect(canonicalBracketEquiv(0x28), 0x28);
      expect(canonicalBracketEquiv(0x232a), canonicalBracketEquiv(0x3009));
    });
  });

  // ---------------------------------------------------------------------------
  // bidi.test.ts
  // ---------------------------------------------------------------------------
  group('computeParagraphLevel (P2/P3)', () {
    int level(String s, [int start = 0]) {
      final t = _codes(s);
      return computeParagraphLevel(t, start, t.length);
    }

    test('LTR (0) when the first strong char is L', () {
      expect(level('abc'), 0);
    });
    test('RTL (1) when the first strong char is R', () {
      expect(level('אב'), 1);
    });
    test('RTL (1) when the first strong char is AL (Arabic)', () {
      expect(level('اب'), 1);
    });
    test('ignores numbers/neutrals before the first strong char', () {
      expect(level('123 א'), 1);
    });
    test('P3 default 0 when there is no strong char', () {
      expect(level('123 '), 0);
    });
    test('skips an isolate-initiated run when finding the first strong char',
        () {
      expect(level('$_lriא$_pdiב'), 1);
    });
    test(
        'an LTR char inside an isolate does not set the level if a later '
        'outside char is strong', () {
      expect(level('${_lri}a$_pdiא'), 1);
    });
    test('a strong char outside the range start/end is not considered', () {
      expect(level('aא', 1), 1);
    });
    test('handles nested isolates: inner+outer fully skipped', () {
      expect(level('$_lri$_lriא$_pdi$_pdiב'), 1);
    });
    test(
        'an unmatched isolate initiator swallows the rest of the range (P3 '
        'default 0)', () {
      expect(level('$_lriא'), 0);
    });
    test(
        'a stray PDI (no matching initiator) does not un-skip a following '
        'strong char', () {
      expect(level('$_pdiא'), 1);
    });
  });

  group('computeMatchingPDI (BD9 pre-scan)', () {
    test('matches a simple initiator/PDI pair', () {
      final m = computeMatchingPDI(_codes('a${_lri}b${_pdi}c'));
      expect(m.matchingPDI[1], 3);
      expect(m.matchingIsolate[3], 1);
      expect(m.matchingPDI[0], -1);
      expect(m.matchingPDI[2], -1);
      expect(m.matchingPDI[4], -1);
      expect(m.matchingIsolate[0], -1);
    });

    test('matches nested LRI LRI PDI PDI inner-to-outer', () {
      final m = computeMatchingPDI(_codes('$_lri$_lri$_pdi$_pdi'));
      expect(m.matchingPDI[1], 2);
      expect(m.matchingIsolate[2], 1);
      expect(m.matchingPDI[0], 3);
      expect(m.matchingIsolate[3], 0);
    });

    test('an unmatched initiator points at end-of-paragraph (codes.length)',
        () {
      final c = _codes('${_lri}a');
      expect(computeMatchingPDI(c).matchingPDI[0], c.length);
    });

    test('a stray PDI (empty stack) gets matchingIsolate -1', () {
      expect(computeMatchingPDI(_codes('${_pdi}a')).matchingIsolate[0], -1);
    });

    test('FSI is an isolate initiator for pairing purposes', () {
      final m = computeMatchingPDI(_codes('${_fsi}a$_pdi'));
      expect(m.matchingPDI[0], 2);
      expect(m.matchingIsolate[2], 0);
    });
  });

  group('applyExplicit (X1–X9)', () {
    test('RLE … PDF raises the enclosed content to an odd level (base 0)', () {
      final r = _runExplicit('a${_rle}b${_pdf}c', 0);
      expect(r.levels[0], 0);
      expect(r.levels[2], 1);
      expect(r.levels[4], 0);
      expect(r.workingTypes[1], _C.bn);
      expect(r.workingTypes[3], _C.bn);
    });

    test('LRO override forces the enclosed content type to L at an even level',
        () {
      final r = _runExplicit('a${_lro}b${_pdf}c', 0);
      expect(r.levels[2], 2);
      expect(r.workingTypes[2], _C.l);
    });

    test('RLO override forces the enclosed content type to R', () {
      final r = _runExplicit('a${_rlo}b$_pdf', 0);
      expect(r.levels[2], 1);
      expect(r.workingTypes[2], _C.r);
    });

    test('caps the level under deep overflowing embeddings (≤125)', () {
      final r = _runExplicit('${_rle * 130}a${_pdf * 130}', 0);
      expect(r.levels[130], lessThanOrEqualTo(125));
      expect(r.levels[130], 125);
    });

    test('a RLI Heb PDI b → content levels 0,_,1,_,0', () {
      final r = _runExplicit('a$_rliא${_pdi}b', 0);
      expect(r.levels[0], 0);
      expect(r.levels[2], 1);
      expect(r.levels[4], 0);
    });

    test('FSI with RTL content behaves as RLI (raises to odd)', () {
      expect(_runExplicit('$_fsiא$_pdi', 0).levels[1], 1);
    });

    test('FSI with LTR content behaves as LRI (raises to even)', () {
      expect(_runExplicit('${_fsi}a$_pdi', 0).levels[1], 2);
    });

    test('X6a resets overflow-embedding when a valid isolate closes', () {
      final s = '$_rli${_rle * 130}$_pdi${_rle}b$_pdf';
      expect(_runExplicit(s, 0).levels[133], 1);
    });

    test('retains a 1:1 mapping over format chars (no removal)', () {
      final s = 'a${_rle}b${_pdf}c';
      final c = _codes(s);
      final r = _runExplicit(s, 0);
      final cpCount = s.runes.length;
      expect(c.length, cpCount);
      expect(r.levels.length, cpCount);
      expect(r.workingTypes.length, cpCount);
    });
  });

  group('computeIsolatingRunSequences (X10 / BD13)', () {
    test('a plain L R L line at base 0 is one level-0 sequence with sos=eos=L',
        () {
      final seqs = _runSeqs('aאb', 0);
      expect(seqs.length, 1);
      expect(seqs[0].indices, [0, 1, 2]);
      expect(seqs[0].sos, 0);
      expect(seqs[0].eos, 0);
    });

    test('joins an isolate initiator run to its matching-PDI run', () {
      final seqs = _runSeqs('a${_rli}b${_pdi}c', 0).toList()
        ..sort((x, y) => y.indices.length - x.indices.length);
      expect(seqs[0].indices, [0, 1, 3, 4]);
      expect(seqs[0].sos, 0);
      expect(seqs[0].eos, 0);
      expect(seqs[1].indices, [2]);
      expect(seqs[1].sos, 1);
      expect(seqs[1].eos, 1);
    });

    test(
        'eos for a sequence ending in an unmatched isolate initiator uses the '
        'paragraph level', () {
      final seqs = _runSeqs('a${_rli}b', 1);
      final withA = seqs.where((q) => q.indices.contains(0)).toList();
      expect(withA, hasLength(1));
      expect(withA.single.eos, 1);
    });
  });

  group('applyWeak (W1–W7)', () {
    test('W1: an NSM takes the type of the previous character (propagating)',
        () {
      final t = _runWeak('a$_nsm$_nsm', 0);
      expect(t[1], _C.l);
      expect(t[2], _C.l);
    });

    test(
        'W1: an NSM whose sequence-predecessor is an isolate initiator '
        'becomes ON', () {
      final types = [_C.rli, _C.nsm];
      applyWeak(const IsolatingRunSequence([0, 1], 0, 0), types);
      expect(types[1], _C.on);
    });

    test('W1: an NSM after a PDI becomes ON', () {
      expect(_runWeak('a${_rli}b$_pdi$_nsm', 0)[4], _C.on);
    });

    test('W1: an NSM first in the sequence takes sos', () {
      expect(_runWeak('${_nsm}a', 1)[0], _C.r);
    });

    test('W2: an EN after AL becomes AN', () {
      expect(_runWeak('${_arb}1', 0)[1], _C.an);
    });

    test('W2: an EN after L stays EN (W2), then W7 makes it L', () {
      expect(_runWeak('a1', 0)[1], _C.l);
    });

    test('W3: every AL becomes R', () {
      expect(_runWeak('${_arb}b', 0)[0], _C.r);
    });

    test('W4: a single ES between two EN becomes EN', () {
      final t = _runWeak('${_heb}1${_es}2', 0);
      expect(t[1], _C.en);
      expect(t[2], _C.en);
      expect(t[3], _C.en);
    });

    test('W4: a single CS between two AN becomes AN', () {
      final t = _runWeak('$_and$_cs$_and', 0);
      expect(t[0], _C.an);
      expect(t[1], _C.an);
      expect(t[2], _C.an);
    });

    test('W4: a CS between EN and AN does NOT bridge (W6 makes it ON)', () {
      final t = _runWeak('${_heb}1$_cs$_and', 0);
      expect(t[1], _C.en);
      expect(t[2], _C.on);
      expect(t[3], _C.an);
    });

    test('W5: a run of ET before an EN becomes EN', () {
      final t = _runWeak('$_heb$_et${_et}1', 0);
      expect(t[1], _C.en);
      expect(t[2], _C.en);
      expect(t[3], _C.en);
    });

    test('W5: a run of ET after an EN becomes EN (incl. the far end)', () {
      final t = _runWeak('${_heb}1$_et$_et$_et', 0);
      expect(t.sublist(1, 5), [_C.en, _C.en, _C.en, _C.en]);
    });

    test('W6: a separator/terminator with no number neighbor becomes ON', () {
      final t = _runWeak('a$_es$_et${_cs}b', 0);
      expect(t[1], _C.on);
      expect(t[2], _C.on);
      expect(t[3], _C.on);
    });

    test('W7: an EN after L becomes L', () {
      expect(_runWeak('a1', 0)[1], _C.l);
    });

    test('W7: an EN after R stays EN', () {
      expect(_runWeak('${_heb}1', 0)[1], _C.en);
    });

    test('W2/W7: a leading EN uses sos as the strong boundary (sos=L → L)', () {
      expect(_runWeak('1a', 0)[0], _C.l);
    });

    test('W2/W7: a leading EN with sos=R stays EN (no spurious AN or L)', () {
      expect(_runWeak('1', 1)[0], _C.en);
    });
  });

  group('applyNeutral (N0–N2)', () {
    test('N0(a): enclosed strong matching the embedding → embedding dir (RTL)',
        () {
      final t = _runNeutral('$_heb($_heb)', 1);
      expect(t[1], _C.r);
      expect(t[3], _C.r);
    });

    test('N0(a): EN/AN count as R inside the bracket (RTL)', () {
      final t = _runNeutral('$_heb($_enDigit)', 1);
      expect(t[1], _C.r);
      expect(t[3], _C.r);
    });

    test('N0(b): opposite enclosed + preceding opposite context → opposite',
        () {
      final t = _runNeutral('a(a)', 1);
      expect(t[1], _C.l);
      expect(t[3], _C.l);
    });

    test('N0(b): opposite enclosed but NON-opposite context → embedding dir',
        () {
      final t = _runNeutral('$_heb(a)', 1);
      expect(t[1], _C.r);
      expect(t[3], _C.r);
    });

    test('N0(b): opposite enclosed at the sequence start uses sos', () {
      final t = _runNeutral('($_heb)', 0);
      expect(t[0], _C.l);
      expect(t[2], _C.l);
    });

    test('N0 cross-form BD16: U+2329 opener with U+3009 closer is a pair', () {
      final t = _runNeutral('$_heb$_langle$_heb$_rangleCanon', 0);
      expect(t[1], _C.r);
      expect(t[3], _C.r);
    });

    test('N0 NSM follow-on: an NSM after a resolved bracket takes its dir', () {
      final t = _runNeutral('$_heb($_heb)$_nsm', 1);
      expect(t[3], _C.r);
      expect(t[4], _C.r);
    });

    test('N0(c): a bracket pair enclosing NO strong type is left for N1/N2',
        () {
      final t = _runNeutral('a(,)a', 0);
      expect(t[1], _C.l);
      expect(t[2], _C.l);
      expect(t[3], _C.l);
    });

    test("N1: an ON run between two L's becomes L", () {
      expect(_runNeutral('a*a', 0)[1], _C.l);
    });

    test("N1: an ON run between two R's becomes R", () {
      expect(_runNeutral('$_heb*$_heb', 1)[1], _C.r);
    });

    test('N1: an ON between R and EN becomes R', () {
      expect(_runNeutral('$_heb*$_enDigit', 1)[1], _C.r);
    });

    test('N1: a leading ON with sos=R and a following R becomes R', () {
      expect(_runNeutral('*$_heb', 1)[0], _C.r);
    });

    test('N2: a lone ON between opposite strongs takes the embedding dir', () {
      expect(_runNeutral('a*$_heb', 0)[1], _C.l);
    });
  });

  group('applyImplicit (I1/I2)', () {
    test('I1: at an even (LTR) level, an R bumps +1 (0→1)', () {
      final levels = _runImplicit('a$_heb', 0);
      expect(levels[0], 0);
      expect(levels[1], 1);
    });

    test('I1: at an even level, EN bumps +2 and AN bumps +2', () {
      final levels = _runImplicit('$_heb$_enDigit$_and', 0);
      expect(levels, [1, 2, 2]);
    });

    test('I2: at an odd (RTL) level, an L bumps +1, and EN/AN bump +1', () {
      final levels = _runImplicit('a$_enDigit$_and', 1);
      expect(levels, [2, 2, 2]);
    });

    test('I2: at an odd (RTL) level, an R keeps its level', () {
      expect(_runImplicit(_heb, 1)[0], 1);
    });
  });

  group('resolveBidiLevels (full pipeline)', () {
    test(
        'base ltr: Latin level 0, Hebrew level 1, digits resolve, '
        'paragraphLevel 0', () {
      const text = 'hello אבג 123';
      final r = resolveBidi(text, baseDirection: 'ltr');
      expect(r.paragraphLevel, 0);
      expect(r.levels.length, text.runes.length);
      for (var i = 0; i < 6; i++) {
        expect(r.levels[i], 0);
      }
      expect(r.levels.sublist(6, 9), [1, 1, 1]);
      expect(r.levels.sublist(10, 13), [2, 2, 2]);
      expect(r.types[0], _C.l);
      expect(r.types[6], _C.r);
      // `types` is the ORIGINAL class codes: the space stays WS.
      expect(r.types[5], _C.ws);
      expect(r.types.length, text.runes.length);
    });

    test('base rtl: a leading Latin run sits at an odd level above the base',
        () {
      final r = resolveBidi('abc', baseDirection: 'rtl');
      expect(r.paragraphLevel, 1);
      expect(r.levels, [2, 2, 2]);
    });

    test('base auto: the first strong char picks the direction (Hebrew → 1)',
        () {
      final r = resolveBidi('אבג hello');
      expect(r.paragraphLevel, 1);
      expect(r.levels.sublist(0, 3), [1, 1, 1]);
      expect(r.levels[4], 2);
    });

    test('base auto: a leading Latin char picks LTR (paragraphLevel 0)', () {
      expect(resolveBidi('hello אבג').paragraphLevel, 0);
    });
  });

  group('uax9 public barrel', () {
    test('re-exports the bidi surface from the core barrel', () {
      final barrel = File('lib/taleweaver_core.dart').readAsStringSync();
      expect(barrel, contains("export 'src/core/layout/uax9/index.dart';"));
      expect(bidiMirror(0x28), 0x29);
      expect(bidiClass(0x05d0), _C.r);
      final r = resolveBidi('abc אבג', baseDirection: 'ltr');
      expect(r.paragraphLevel, 0);
      expect(_reorderVisual(r.levels, r.types, r.paragraphLevel, 0, 7),
          [0, 1, 2, 3, 6, 5, 4]);
    });

    test('TS-shaped reorderVisual(levels, types, para, start, end) (L1+L2)',
        () {
      // Dart `reorderVisual(levels)` is L2-only; the TS signature applies L1
      // first. The emulation above is what the TS tests exercise.
    },
        skip: 'layout divergence: Dart reorderVisual(levels) lacks the TS '
            '(types, paragraphLevel, lineStart, lineEnd) L1 parameters '
            '(lib/src/core/layout/uax9/reorder.dart, not owned)');
  });

  // ---------------------------------------------------------------------------
  // reorder.test.ts
  // ---------------------------------------------------------------------------
  group('reorderVisual — UAX #9 L1 + L2', () {
    test('reverses a single RTL run inside an LTR paragraph (L2 only)', () {
      final r = resolveBidi('abc אבג', baseDirection: 'ltr');
      expect(r.levels, [0, 0, 0, 0, 1, 1, 1]);
      expect(_reorderVisual(r.levels, r.types, r.paragraphLevel, 0, 7),
          [0, 1, 2, 3, 6, 5, 4]);
    });

    test('applies L1 to a segment separator (TAB) — discriminating case', () {
      final r = resolveBidi('a אב\tגד', baseDirection: 'ltr');
      expect(r.levels, [0, 0, 1, 1, 1, 1, 1]);
      expect(r.types, [_C.l, _C.ws, _C.r, _C.r, _C.s, _C.r, _C.r]);
      expect(_reorderVisual(r.levels, r.types, r.paragraphLevel, 0, 7),
          [0, 1, 3, 2, 4, 6, 5]);
    });

    test('reverses nested runs across levels 0/1/2 (max→minOdd loop)', () {
      final r = resolveBidi('a אב12', baseDirection: 'ltr');
      expect(r.levels, [0, 0, 1, 1, 2, 2]);
      expect(_reorderVisual(r.levels, r.types, r.paragraphLevel, 0, 6),
          [0, 1, 4, 5, 3, 2]);
    });

    test('resets trailing whitespace run at end of line to the paragraph level',
        () {
      expect(_reorderVisual([1, 1, 1, 1], [_C.r, _C.r, _C.ws, _C.ws], 0, 0, 4),
          [1, 0, 2, 3]);
    });

    test('returns [] for an empty line and [0] for a single char', () {
      final r = resolveBidi('a', baseDirection: 'ltr');
      expect(
          _reorderVisual(r.levels, r.types, r.paragraphLevel, 0, 0), isEmpty);
      expect(_reorderVisual(r.levels, r.types, r.paragraphLevel, 0, 1), [0]);
    });

    test('returns indices relative to lineStart for a non-zero lineStart', () {
      final r = resolveBidi('abc אבג', baseDirection: 'ltr');
      expect(
          _reorderVisual(r.levels, r.types, r.paragraphLevel, 4, 7), [2, 1, 0]);
    });
  });

  group('reorderRunsByLevel — L2 over per-run levels', () {
    test('reverses a single embedded run', () {
      expect(reorderRunsByLevel([0, 1, 1, 0]), [0, 2, 1, 3]);
    });
    test('reverses nested runs from max down to minOdd', () {
      expect(reorderRunsByLevel([1, 2, 1]), [2, 1, 0]);
    });
    test('is identity when there is no odd level', () {
      expect(reorderRunsByLevel([0, 0]), [0, 1]);
    });
    test('reverses the whole array when all levels are the same odd level', () {
      expect(reorderRunsByLevel([1, 1, 1]), [2, 1, 0]);
    });
    test('returns the singleton for a single run', () {
      expect(reorderRunsByLevel([0]), [0]);
    });
    test('returns [] for an empty array', () {
      expect(reorderRunsByLevel([]), isEmpty);
    });
  });

  group('applyL1 — post-L1 line levels (lineStart-relative)', () {
    test('resets a segment separator (TAB) to the paragraph level', () {
      final r = resolveBidi('a אב\tגד', baseDirection: 'ltr');
      expect(applyL1(r.levels, r.types, r.paragraphLevel, 0, 7),
          [0, 0, 1, 1, 0, 1, 1]);
    });

    test('resets a trailing whitespace run at end of line', () {
      expect(applyL1([1, 1, 1, 1], [_C.r, _C.r, _C.ws, _C.ws], 0, 0, 4),
          [1, 1, 0, 0]);
    });

    test('leaves levels unchanged when L1 has no effect', () {
      final r = resolveBidi('abc אבג', baseDirection: 'ltr');
      expect(applyL1(r.levels, r.types, r.paragraphLevel, 0, 7),
          [0, 0, 0, 0, 1, 1, 1]);
    });

    test('returns levels relative to a non-zero lineStart', () {
      final r = resolveBidi('abc אבג', baseDirection: 'ltr');
      expect(applyL1(r.levels, r.types, r.paragraphLevel, 4, 7), [1, 1, 1]);
    });

    test('returns an empty array for an empty line', () {
      final r = resolveBidi('a', baseDirection: 'ltr');
      expect(applyL1(r.levels, r.types, r.paragraphLevel, 0, 0), isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // conformance.test.ts
  // ---------------------------------------------------------------------------
  group('UAX #9 conformance', () {
    /// Shared comparison core (removing model: compact to the non-`x`
    /// positions, then L1 / L1+L2 over the compacted sequence).
    ({bool ok, String detail, List<int> visual}) compareRow(
        List<int> cps,
        String base,
        int? oracleParagraphLevel,
        List<int?> oracleLevels,
        List<bool> removed) {
      final r = resolveBidi(String.fromCharCodes(cps), baseDirection: base);
      if (oracleParagraphLevel != null &&
          r.paragraphLevel != oracleParagraphLevel) {
        return (
          ok: false,
          detail: 'paragraphLevel got=${r.paragraphLevel} '
              'expected=$oracleParagraphLevel',
          visual: const <int>[],
        );
      }
      final keep = [
        for (var i = 0; i < cps.length; i++)
          if (!removed[i]) i
      ];
      final cl = [for (final i in keep) r.levels[i]];
      final ct = [for (final i in keep) r.types[i]];
      final l1 = applyL1(cl, ct, r.paragraphLevel);
      for (var k = 0; k < keep.length; k++) {
        final want = oracleLevels[keep[k]];
        if (want != null && l1[k] != want) {
          return (
            ok: false,
            detail: 'levels[${keep[k]}] got=${l1[k]} expected=$want',
            visual: const <int>[],
          );
        }
      }
      final visual = [
        for (final rank
            in _reorderVisual(cl, ct, r.paragraphLevel, 0, keep.length))
          keep[rank]
      ];
      return (ok: true, detail: '', visual: visual);
    }

    String baseFromDirection(int code) => switch (code) {
          0 => 'ltr',
          1 => 'rtl',
          _ => 'auto',
        };

    test('BidiCharacterTest.txt: every row matches exactly', () {
      final lines = File('$_dataDir/BidiCharacterTest.txt').readAsLinesSync();
      var rows = 0;
      final failures = <String>[];
      for (var i = 0; i < lines.length && failures.length < 20; i++) {
        final line = lines[i].trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        final f = line.split(';');
        if (f.length < 5) continue;
        rows++;
        final cps = [
          for (final h in f[0].trim().split(RegExp(r'\s+')))
            int.parse(h, radix: 16)
        ];
        final levelToks = f[3].trim().isEmpty
            ? <String>[]
            : f[3].trim().split(RegExp(r'\s+'));
        final reorder = f[4].trim().isEmpty
            ? <int>[]
            : [for (final t in f[4].trim().split(RegExp(r'\s+'))) int.parse(t)];
        final res = compareRow(
          cps,
          baseFromDirection(int.parse(f[1].trim())),
          int.parse(f[2].trim()),
          [for (final t in levelToks) t == 'x' ? null : int.parse(t)],
          [for (final t in levelToks) t == 'x'],
        );
        if (!res.ok) {
          failures.add('line ${i + 1}: ${res.detail}\n  raw: $line');
        } else if (!_listEq(res.visual, reorder)) {
          failures.add('line ${i + 1}: reorder got=${res.visual} '
              'expected=$reorder\n  raw: $line');
        }
      }
      expect(failures, isEmpty, reason: failures.join('\n'));
      expect(rows, greaterThan(1000));
    });

    const rep = <BidiClass, int>{
      _C.l: 0x0041, _C.r: 0x05d0, _C.al: 0x0627, _C.en: 0x0030, //
      _C.es: 0x002b, _C.et: 0x0024, _C.an: 0x0660, _C.cs: 0x002c,
      _C.nsm: 0x0300, _C.bn: 0x00ad, _C.b: 0x2029, _C.s: 0x0009,
      _C.ws: 0x0020, _C.on: 0x0021, _C.lre: 0x202a, _C.rle: 0x202b,
      _C.lro: 0x202d, _C.rlo: 0x202e, _C.pdf: 0x202c, _C.lri: 0x2066,
      _C.rli: 0x2067, _C.fsi: 0x2068, _C.pdi: 0x2069,
    };

    test('REP table is self-consistent', () {
      for (final e in rep.entries) {
        expect(bidiClass(e.value), e.key, reason: 'REP[${e.key}]');
      }
      expect(rep.length, BidiClass.values.length);
    });

    test('BidiTest.txt: every (data line × base) expansion matches', () {
      final byName = {
        for (final c in BidiClass.values) c.name.toUpperCase(): c
      };
      final lines = File('$_dataDir/BidiTest.txt').readAsLinesSync();
      var levelToks = <String>[];
      var reorder = <int>[];
      var covered = 0;
      final failures = <String>[];
      const dirs = [(1, 'auto'), (2, 'ltr'), (4, 'rtl')];
      for (var li = 0; li < lines.length && failures.length < 20; li++) {
        final body = lines[li].split('#').first.trim();
        if (body.isEmpty) continue;
        if (body.startsWith('@Levels:')) {
          final rest = body.substring('@Levels:'.length).trim();
          levelToks = rest.isEmpty ? [] : rest.split(RegExp(r'\s+'));
          continue;
        }
        if (body.startsWith('@Reorder:')) {
          final rest = body.substring('@Reorder:'.length).trim();
          reorder = rest.isEmpty
              ? []
              : [for (final t in rest.split(RegExp(r'\s+'))) int.parse(t)];
          continue;
        }
        final semi = body.indexOf(';');
        if (semi == -1) continue;
        final classPart = body.substring(0, semi).trim();
        final bitsetPart = body.substring(semi + 1).trim();
        if (classPart.isEmpty || bitsetPart.isEmpty) continue;
        final classes = [
          for (final n in classPart.split(RegExp(r'\s+'))) byName[n]
        ];
        if (classes.contains(null)) continue;
        final cps = [for (final c in classes) rep[c]!];
        final bitset = int.parse(bitsetPart, radix: 16);
        final oracle = [
          for (final t in levelToks) t == 'x' ? null : int.parse(t)
        ];
        final removed = [for (final t in levelToks) t == 'x'];
        for (final (bit, base) in dirs) {
          if (bitset & bit == 0) continue;
          covered++;
          final res = compareRow(cps, base, null, oracle, removed);
          if (!res.ok) {
            failures.add(
                'line ${li + 1} base=$base: ${res.detail}\n  classes: $classPart');
          } else if (!_listEq(res.visual, reorder)) {
            failures.add('line ${li + 1} base=$base: reorder got=${res.visual} '
                'expected=$reorder\n  classes: $classPart');
          }
          if (failures.length >= 20) break;
        }
      }
      expect(failures, isEmpty, reason: failures.join('\n'));
      expect(covered, greaterThan(10000));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}

bool _listEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
