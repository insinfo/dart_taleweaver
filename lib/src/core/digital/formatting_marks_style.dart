/// "Mostrar/ocultar ¶" for the digital (DOM) backend: a display-only class on
/// the editing surface whose rules paint Word's formatting marks as CSS
/// generated content — the ¶ after every text block and an arrow on every tab
/// atom. Generated content is not part of the editable DOM text, so model
/// offsets, the selection bridge and the reconciler are unaffected.
library;

import 'package:web/web.dart' as web;

/// The class [DigitalEditorHost.setShowFormattingMarks] toggles on the
/// surface.
const String formattingMarksClass = 'tw-show-formatting-marks';

const String _styleId = 'tw-formatting-marks-style';

/// The stylesheet (scoped to [formattingMarksClass]). A text block is a keyed
/// block element without keyed block children; replaced / atomic blocks and
/// blocks already showing a tracked ¶ are skipped.
const String formattingMarksCss = '''
.$formattingMarksClass [data-block-id]:not(:has([data-block-id])):not(hr):not(img):not(table):not(tr):not([data-tw-drawing]):not(:has(> .tw-break-mark))::after {
  content: "\\00b6";
  color: #6f7f99;
  font-weight: 400;
  font-style: normal;
  text-decoration: none;
  pointer-events: none;
  user-select: none;
  -webkit-user-select: none;
}
.$formattingMarksClass [data-tw-tab] {
  position: relative;
}
.$formattingMarksClass [data-tw-tab]::before {
  content: "\\2192";
  position: absolute;
  inset-inline-start: 0;
  color: #6f7f99;
  font-weight: 400;
  font-style: normal;
  pointer-events: none;
}
''';

/// Installs [formattingMarksCss] once per document.
void ensureFormattingMarksStyle(web.Document document) {
  if (document.getElementById(_styleId) != null) return;
  final style = document.createElement('style')
    ..id = _styleId
    ..textContent = formattingMarksCss;
  (document.head ?? document.documentElement)?.appendChild(style);
}

/// Shows or hides the marks on [surface].
void setFormattingMarksVisible(web.HTMLElement surface, bool visible) {
  final document = surface.ownerDocument;
  if (visible && document != null) ensureFormattingMarksStyle(document);
  surface.classList.toggle(formattingMarksClass, visible);
}
