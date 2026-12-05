import 'package:test/test.dart';
import 'package:taleweaver/src/core/layout/uax9/bidi.dart';
import 'package:taleweaver/src/core/layout/uax9/bidi_class.dart';
import 'package:taleweaver/src/core/layout/uax9/mirror.dart';
import 'package:taleweaver/src/core/layout/uax9/reorder.dart';

const _rle = '\u202B';
const _pdf = '\u202C';
const _lro = '\u202D';
const _rlo = '\u202E';
const _lri = '\u2066';
const _rli = '\u2067';
const _fsi = '\u2068';
const _pdi = '\u2069';

List<BidiClass> _codes(String s) => [for (final cp in s.runes) bidiClass(cp)];

void main() {
  test('bidi classes and paragraph direction detect Hebrew/Arabic (P2/P3)', () {
    expect(bidiClass(0x41), BidiClass.l);
    expect(bidiClass(0x05d0), BidiClass.r);
    expect(bidiClass(0x0627), BidiClass.al);
    expect(resolveBidi('abc').paragraphLevel, 0);
    expect(resolveBidi('אב').paragraphLevel, 1);
    expect(resolveBidi('اب').paragraphLevel, 1);
    expect(resolveBidi('123 א').paragraphLevel, 1);
    expect(resolveBidi('123 ').paragraphLevel, 0);
    // Isolates are skipped in P2/P3
    expect(computeParagraphLevel(_codes('${_lri}a${_pdi}א')), 1);
    expect(computeParagraphLevel(_codes('${_lri}א')), 0);
    // Stray PDI floors depth at 0
    expect(computeParagraphLevel(_codes('${_pdi}א')), 1);
  });

  test('BD9 computeMatchingPDI pairs nested and unmatched isolates', () {
    final c = _codes('a${_lri}b${_pdi}c');
    final m = computeMatchingPDI(c);
    expect(m.matchingPDI, [-1, 3, -1, -1, -1]);
    expect(m.matchingIsolate, [-1, -1, -1, 1, -1]);

    final nested = _codes('$_lri$_lri$_pdi$_pdi');
    final mn = computeMatchingPDI(nested);
    expect(mn.matchingPDI[1], 2);
    expect(mn.matchingPDI[0], 3);
    expect(mn.matchingIsolate[2], 1);
    expect(mn.matchingIsolate[3], 0);

    final unmatched = _codes('${_rli}a');
    final mu = computeMatchingPDI(unmatched);
    expect(mu.matchingPDI[0], 2);
  });

  test('X1-X9 explicit embeddings, overrides, and isolates', () {
    final rloRes = resolveBidi('${_rlo}abc$_pdf', baseDirection: 'ltr');
    expect(rloRes.paragraphLevel, 0);
    // a, b, c forced to R at level 1
    expect(rloRes.levels.sublist(1, 4), [1, 1, 1]);

    final lroRes = resolveBidi('${_lro}אב$_pdf', baseDirection: 'rtl');
    expect(lroRes.paragraphLevel, 1);
    // Hebrew forced to L at level 2
    expect(lroRes.levels.sublist(1, 3), [2, 2]);

    final fsiRes = resolveBidi('a ${_fsi}אב$_pdi b', baseDirection: 'ltr');
    expect(fsiRes.levels[0], 0); // a
    expect(fsiRes.levels[3], 1); // א inside FSI->RTL
    expect(fsiRes.levels[4], 1); // ב
    expect(fsiRes.levels[7], 0); // b

    final rleRes = resolveBidi('${_rle}123$_pdf', baseDirection: 'ltr');
    // EN inside RTL embedding -> level 2 (I2)
    expect(rleRes.levels.sublist(1, 4), [2, 2, 2]);
  });

  test('W1-W7 weak types: Arabic numbers, separators, terminators', () {
    // Arabic AL followed by EN -> AN -> level 2 in RTL
    final arNum = resolveBidi('ا123', baseDirection: 'rtl');
    expect(arNum.levels, [1, 2, 2, 2]);

    // LTR with EN -> W7 turns EN into L -> level 0
    final ltrNum = resolveBidi('a 123', baseDirection: 'ltr');
    expect(ltrNum.levels, [0, 0, 0, 0, 0]);

    // RTL with EN + ES + EN -> stays EN -> level 2
    final rtlPlus = resolveBidi('א 1+2', baseDirection: 'rtl');
    expect(rtlPlus.levels, [1, 1, 2, 2, 2]);

    // RTL with ET adjacent to EN -> EN -> level 2
    final rtlDollar = resolveBidi(r'א $5', baseDirection: 'rtl');
    expect(rtlDollar.levels, [1, 1, 2, 2]);
  });

  test('N0-N2 paired brackets and neutrals', () {
    // Hebrew with parentheses around Hebrew: N0 resolves parens to R (level 1)
    final rtlBrackets = resolveBidi('א(ב)', baseDirection: 'ltr');
    expect(rtlBrackets.levels, [1, 1, 1, 1]);

    // LTR paragraph with parens around Latin: level 0
    final ltrBrackets = resolveBidi('a(b)', baseDirection: 'ltr');
    expect(ltrBrackets.levels, [0, 0, 0, 0]);

    // Neutral between two R chars in LTR paragraph -> N1 makes it R (level 1)
    final n1 = resolveBidi('א ב', baseDirection: 'ltr');
    expect(n1.levels, [1, 1, 1]);

    // Neutral between L and R in LTR paragraph -> N2 takes embedding level (0)
    final n2 = resolveBidi('a א', baseDirection: 'ltr');
    expect(n2.levels, [0, 0, 1]);
  });

  test('L1 resets trailing whitespace, isolates, S and B to paragraphLevel',
      () {
    // RTL text in LTR paragraph with trailing spaces
    final res = resolveBidi('אב  ', baseDirection: 'ltr');
    // Before L1, trailing spaces are level 0 (N2) or if inside RTL run, level 1.
    // Force a case where trailing WS is at level 1 (RTL paragraph with Latin + trailing spaces)
    final rtlRes = resolveBidi('abc  ', baseDirection: 'rtl');
    expect(rtlRes.paragraphLevel, 1);
    final postL1 = applyL1(
      rtlRes.levels,
      rtlRes.types,
      rtlRes.paragraphLevel,
    );
    expect(postL1, [2, 2, 2, 1, 1]);

    // Segment separator (tab) resets itself and preceding WS
    final tabRes = resolveBidi('abc \tdef', baseDirection: 'rtl');
    final tabL1 = applyL1(
      tabRes.levels,
      tabRes.types,
      tabRes.paragraphLevel,
    );
    expect(tabL1[3], 1); // space before tab
    expect(tabL1[4], 1); // tab (S)
    // Original levels untouched
    expect(res.paragraphLevel, 0);
  });

  test('L2 reorders runs from highest level down to lowest odd level', () {
    expect(reorderRunsByLevel([0, 1, 1, 0]), [0, 2, 1, 3]);
    expect(reorderRunsByLevel([0, 2, 0]), [0, 1, 2]);
  });

  test('mirror and canonical bracket helpers cover basic pairs', () {
    expect(bidiMirror(0x28), 0x29);
    expect(canonicalBracketEquiv(0x2329), 0x3008);
  });

  test('full Unicode mirror and bracket tables cover non-ASCII pairs', () {
    expect(bidiMirror(0x00AB), 0x00BB);
    expect(bidiMirror(0x2264), 0x2265);
    expect(bracketPair(0x3008)?.paired, 0x3009);
    expect(bracketPair(0x3008)?.opening, isTrue);
    expect(bracketPair(0x3009)?.opening, isFalse);
    expect(bracketPair(0x0041), isNull);
  });
}
