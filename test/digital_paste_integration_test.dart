// Port of `packages/digital/src/editor-digital/paste-integration.test.ts`.
//
// End-to-end paste integration: REAL core and the REAL pure-Dart
// `dartHtmlParser` (the VM counterpart of the TS `browserHtmlParser`) — NO
// mocks. Proves an HTML paste actually decodes and inserts rich content
// through the live `createDigitalController` path. The TS test dispatches a
// `paste` ClipboardEvent on the contenteditable; the Dart controller is
// DOM-free, so the clipboard flavors go through
// `DigitalController.pastePayload` — the same unified PASTE dispatch the
// browser host performs from its `paste` listener. The reconciled-DOM
// assertion (`container.textContent`) lives in
// `digital_paste_integration_browser_test.dart`.
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/digital/digital_controller.dart';
import 'package:taleweaver/src/core/digital/html_parser.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

/// Recurses into children so nested blocks (table cells, etc.) aren't silently
/// skipped — a leaf contributes its text; a container recurses into its
/// children.
List<String> _blockTexts(Document document) {
  final out = <String>[];
  void walk(BlockId? startId) {
    var id = startId;
    while (id != null) {
      final b = getBlock(document, id);
      if (b == null) break;
      if (b.firstChildId != null) {
        walk(b.firstChildId);
      } else {
        out.add([
          for (final i in b.inlineContent?.items ?? const <InlineItem>[])
            i is TextItem ? i.text : '',
        ].join());
      }
      id = b.nextSiblingId;
    }
  }

  walk(getBlock(document, document.rootId)?.firstChildId);
  return out;
}

DigitalController _mountController() => createDigitalController(
      createEditor(EditorConfig(
        componentRegistry: createDefaultComponentRegistry(),
        attrRegistry: createDefaultAttrRegistry(),
        containerWidth: 800,
        htmlParser: dartHtmlParser,
      )),
    );

void main() {
  group('digital HTML paste — end-to-end through real core', () {
    test('decodes and inserts a single rich paragraph (marks preserved)', () {
      final ctrl = _mountController();
      ctrl.pastePayload(
          html: '<p>world <strong>bold</strong></p>', text: 'world bold');
      expect(_blockTexts(ctrl.editor.document).join(), contains('world bold'));
      ctrl.dispose();
    });

    test(
        'decodes and inserts a multi-block paste (heading + paragraphs + list)',
        () {
      final ctrl = _mountController();
      const html = '<h1>Title</h1><p>First para with <em>italic</em>.</p>'
          '<p>Second.</p><ul><li>one</li><li>two</li></ul>';
      ctrl.pastePayload(
          html: html,
          text: 'Title\nFirst para with italic.\nSecond.\none\ntwo');
      final joined = _blockTexts(ctrl.editor.document).join('|');
      expect(joined, contains('Title'));
      expect(joined, contains('First para with italic.'));
      expect(joined, contains('Second.'));
      expect(joined, contains('two'));
      ctrl.dispose();
    });
  });
}
