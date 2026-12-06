// VM half of the `packages/digital/src/index.test.ts` port: the pure-Dart
// barrel (`taleweaver_core.dart`) must expose the DOM-free digital entry points
// so non-browser hosts can use them. The browser-only exports
// (`renderDocumentToDom`, `renderNodeToDom`, `DigitalEditorHost.mount`) are
// checked in `digital_index_browser_test.dart`.

import 'package:taleweaver/taleweaver_core.dart' as core;
import 'package:test/test.dart';

void main() {
  group('@taleweaver/digital barrel (pure core)', () {
    test('exports computedStyleToInlineStyle', () {
      expect(core.computedStyleToInlineStyle, isA<Function>());
    });

    test('exports the DOM-free beforeinput / key mappers', () {
      expect(core.mapBeforeInput, isA<Function>());
      expect(core.replacementInsertText, isA<Function>());
      expect(core.mapDigitalKey, isA<Function>());
    });
  });
}
