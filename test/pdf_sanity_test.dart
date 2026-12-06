// Port of `packages/pdf/src/sanity.test.ts`.
import 'package:taleweaver/src/pdf/index.dart';
import 'package:test/test.dart';

void main() {
  group('@taleweaver/pdf scaffolding', () {
    test('exports the package marker', () {
      expect(pdfPackageName, '@taleweaver/pdf');
    });
  });
}
