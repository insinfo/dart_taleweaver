import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/cascade/flatten_lengths.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/style.dart';

double _px(ComputedLengthOrAuto v) =>
    ((v as ComputedLengthValue).value as ComputedPxLength).value;

void main() {
  // TS flatten-lengths.ts: em lengths resolve against the element's OWN
  // font size (an em font-size itself resolves against the initial 16px).
  test('em margins/padding/text-indent resolve against own font size', () {
    final cs = flattenLengths(composeComputed(
        const Style(
          fontSize: PxLength(20),
          marginBlockStart: LengthValue(EmLength(0.5)),
          marginBlockEnd: LengthValue(EmLength(1)),
          paddingInlineStart: EmLength(0.25),
          textIndent: EmLength(2),
        ),
        null));
    expect(_px(cs.marginBlockStart), 10);
    expect(_px(cs.marginBlockEnd), 20);
    expect((cs.paddingInlineStart as ComputedPxLength).value, 5);
    expect((cs.textIndent as ComputedPxLength).value, 40);
  });

  test('inherited font size drives em margins of a child', () {
    final parent = flattenLengths(
        composeComputed(const Style(fontSize: PxLength(24)), null));
    final child = flattenLengths(composeComputed(
        const Style(marginBlockEnd: LengthValue(EmLength(0.5))), parent));
    expect(_px(child.marginBlockEnd), 12);
  });

  test('default paragraph-like 0.5em margin is 8px at 16px', () {
    final cs = flattenLengths(composeComputed(
        const Style(marginBlockEnd: LengthValue(EmLength(0.5))), null));
    expect(_px(cs.marginBlockEnd), 8);
  });
}
