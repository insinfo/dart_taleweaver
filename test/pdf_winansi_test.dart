// Port of packages/pdf/src/winansi.test.ts.
import 'package:taleweaver/src/pdf/winansi.dart';
import 'package:test/test.dart';

void main() {
  group('encodeWinAnsi', () {
    test('encodes ASCII 1:1', () {
      final r = encodeWinAnsi('Hi!');
      expect(r.bytes.toList(), [0x48, 0x69, 0x21]);
      expect(r.dropped, 0);
    });

    test('encodes a Latin-1 letter (é = 0xE9 in WinAnsi)', () {
      final r = encodeWinAnsi('é');
      expect(r.bytes.toList(), [0xe9]);
      expect(r.dropped, 0);
    });

    test("maps an out-of-range codepoint to '?' and counts it", () {
      final r = encodeWinAnsi('中');
      expect(r.bytes.toList(), [0x3f]);
      expect(r.dropped, 1);
    });

    test('maps the 0x80-0x9F smart-punctuation block (NOT dropped)', () {
      // U+2019 curly apostrophe → 0x92, U+2014 em dash → 0x97, U+201C/D
      // quotes, U+2026 ellipsis → 0x85 — all WinAnsi-native.
      final apos = encodeWinAnsi('it’s');
      expect(apos.bytes.toList(), [0x69, 0x74, 0x92, 0x73]);
      expect(apos.dropped, 0);

      final dash = encodeWinAnsi('a—b');
      expect(dash.bytes.toList(), [0x61, 0x97, 0x62]);
      expect(dash.dropped, 0);

      final mix = encodeWinAnsi('“hi”…');
      expect(mix.bytes.toList(), [0x93, 0x68, 0x69, 0x94, 0x85]);
      expect(mix.dropped, 0);
    });

    test('counts one drop per astral character (surrogate pair)', () {
      final r = encodeWinAnsi('\u{1F389}'); // 🎉
      expect(r.bytes.toList(), [0x3f]);
      expect(r.dropped, 1);
    });
  });
}
