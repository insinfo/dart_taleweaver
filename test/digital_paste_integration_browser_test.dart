@TestOn('browser')
library;

// Browser half of the `paste-integration.test.ts` port: the same two cases
// driven through `DigitalEditorHost` (the Dart counterpart of the TS
// `createDigitalController`) with a REAL `paste` ClipboardEvent, the real
// reconciler and `dartHtmlParser` — NO mocks. Adds the TS
// `container.textContent` assertion that the VM port
// (`digital_paste_integration_test.dart`) cannot make.

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host_config.dart';
import 'package:taleweaver/src/core/digital/html_parser.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';

/// Builds a paste event carrying the given clipboard flavors.
web.ClipboardEvent _makePasteEvent({String? html, String? text}) {
  final data = web.DataTransfer();
  data.setData('text/html', html ?? '');
  data.setData('text/plain', text ?? '');
  return web.ClipboardEvent(
    'paste',
    web.ClipboardEventInit(
        clipboardData: data, bubbles: true, cancelable: true),
  );
}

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

({DigitalEditorHost ctrl, web.HTMLElement container}) _mountController() {
  final container = web.document.createElement('div') as web.HTMLElement;
  web.document.body!.appendChild(container);
  final ctrl = DigitalEditorHost.mount(
    container,
    config: DigitalEditorHostConfig(
      editorConfig: EditorConfig(
        componentRegistry: createDefaultComponentRegistry(),
        attrRegistry: createDefaultAttrRegistry(),
        containerWidth: 800,
        htmlParser: dartHtmlParser,
      ),
    ),
  );
  ctrl.focus();
  return (ctrl: ctrl, container: container);
}

void main() {
  group('digital HTML paste — end-to-end through real core', () {
    test('decodes and inserts a single rich paragraph (marks preserved)', () {
      final (:ctrl, :container) = _mountController();
      // The TS controller's container IS the contenteditable; the Dart host
      // listens on its surface (a child of the container).
      ctrl.surface.dispatchEvent(_makePasteEvent(
          html: '<p>world <strong>bold</strong></p>', text: 'world bold'));
      expect(
          _blockTexts(ctrl.editorState.state).join(), contains('world bold'));
      // The reconciler rendered it into the live contentEditable DOM.
      expect(container.textContent, contains('world bold'));
      ctrl.destroy();
      container.remove();
    });

    test(
        'decodes and inserts a multi-block paste (heading + paragraphs + list)',
        () {
      final (:ctrl, :container) = _mountController();
      const html = '<h1>Title</h1><p>First para with <em>italic</em>.</p>'
          '<p>Second.</p><ul><li>one</li><li>two</li></ul>';
      ctrl.surface.dispatchEvent(_makePasteEvent(
          html: html,
          text: 'Title\nFirst para with italic.\nSecond.\none\ntwo'));
      final joined = _blockTexts(ctrl.editorState.state).join('|');
      expect(joined, contains('Title'));
      expect(joined, contains('First para with italic.'));
      expect(joined, contains('Second.'));
      expect(joined, contains('two'));
      ctrl.destroy();
      container.remove();
    });
  });
}
