@TestOn('browser')
library;

// Port of `packages/digital/src/index.test.ts` (the `@taleweaver/digital`
// barrel). The Dart package splits the TS barrel in two: the pure
// `taleweaver_core.dart` (re-exported by `taleweaver.dart`) carries
// `computedStyleToInlineStyle`, and the browser-only `src/taleweaver_web.dart`
// carries the DOM viewer (`renderDocumentToDom` / `renderNodeToDom`) and the
// contenteditable host. The TS `createDigitalController(options)` factory maps
// to `DigitalEditorHost.mount(container, ...)`.

import 'package:taleweaver/taleweaver.dart' as tw;
import 'package:test/test.dart';

void main() {
  group('@taleweaver/digital barrel', () {
    test('exports the read-only DOM viewer entry points', () {
      expect(tw.renderDocumentToDom, isA<Function>());
      expect(tw.renderNodeToDom, isA<Function>());
      expect(tw.computedStyleToInlineStyle, isA<Function>());
    });

    test('exports the contenteditable controller factory', () {
      expect(tw.DigitalEditorHost.mount, isA<Function>());
    });
  });
}
