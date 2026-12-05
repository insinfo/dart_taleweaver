/// Browser DOM drawing for core decorations.
///
/// Port of the DOM half of `packages/digital/src/dom-view/decorate-dom.ts`
/// (the pure planning / sanitization half lives in `decorate_dom.dart`).
///
/// Decorations are view-only: every node this module creates is either a
/// wrapper around existing document text or inline embeds (`data-tw-deco`) or
/// a zero-offset, non-editable widget (`data-tw-widget`), so the selection
/// bridge's offset walk and the document model are unaffected.
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../decorations/builtin_highlights.dart';
import '../decorations/decorations.dart';
import '../state/position_mapping.dart';
import 'decorate_dom.dart';

bool _isElement(web.Node? node) =>
    node != null && node.nodeType == web.Node.ELEMENT_NODE;

bool _isText(web.Node? node) =>
    node != null && node.nodeType == web.Node.TEXT_NODE;

/// True for engine-generated DOM that carries no content offsets (list
/// marker, widget, tracked ¶ / section-break label, selected-¶ indicator).
bool isGeneratedDomNode(web.Node node) {
  if (!_isElement(node)) return false;
  final el = node as web.Element;
  return el.hasAttribute('data-tw-marker') ||
      el.hasAttribute(widgetAttr) ||
      el.hasAttribute(generatedAttr);
}

/// True when [node] is a decoration widget element.
bool isWidgetDomNode(web.Node? node) =>
    _isElement(node) && (node! as web.Element).hasAttribute(widgetAttr);

bool _isDecoWrapper(web.Node? node) =>
    _isElement(node) &&
    (node! as web.Element).hasAttribute(decoIdAttr) &&
    !(node as web.Element).hasAttribute(widgetAttr);

bool _isInlineEmbed(web.Node node) =>
    _isElement(node) && (node as web.Element).hasAttribute('data-inline-embed');

void _addClasses(web.Element el, String? cls) {
  for (final c in (cls ?? '').split(RegExp(r'\s+'))) {
    if (c.isEmpty || el.classList.contains(c)) continue;
    el.classList.add(c);
  }
}

/// Applies a decoration's engine visual through the CSSOM: `setProperty`
/// validates each value per property, so a value can never smuggle extra
/// declarations into the style attribute.
void _applyVisual(web.HTMLElement el, Decoration d) {
  for (final entry in decorationInlineStyles(d).entries) {
    el.style.setProperty(entry.key, entry.value);
  }
}

/// Puts host-supplied classes + attributes on [el], filtering reserved /
/// unsafe attribute names (see [isAllowedDecorationAttribute]).
void applyHostClassAndAttributes(
  web.Element el,
  String? cls,
  Map<String, String>? attributes,
) {
  _addClasses(el, cls);
  for (final entry in filterDecorationAttributes(attributes).entries) {
    el.setAttribute(entry.key, entry.value);
  }
}

void _applyAttrs(web.HTMLElement el, Decoration d) {
  applyHostClassAndAttributes(el, d.cssClass, d.attributes);
  _applyVisual(el, d);
}

web.HTMLElement _decoSpan(web.Document doc, Decoration d) {
  final span = doc.createElement('span') as web.HTMLElement;
  span.setAttribute(decoIdAttr, d.id);
  _applyAttrs(span, d);
  return span;
}

/// A text node or an inline-embed element (one offset unit) of a leaf block,
/// with the block offset of its first unit.
class _Unit {
  final web.Node node;
  final int start;
  const _Unit(this.node, this.start);
}

/// Text nodes and inline embeds of a leaf block element in offset order
/// (generated nodes skipped).
List<_Unit> _collectUnits(web.Node root) {
  final out = <_Unit>[];
  var acc = 0;
  void visit(web.Node node) {
    if (_isText(node)) {
      out.add(_Unit(node, acc));
      acc += (node as web.Text).length;
      return;
    }
    if (isGeneratedDomNode(node)) return;
    if (_isInlineEmbed(node)) {
      out.add(_Unit(node, acc));
      acc += 1;
      return;
    }
    for (final child in _children(node)) {
      visit(child);
    }
  }

  for (final child in _children(root)) {
    visit(child);
  }
  return out;
}

List<web.Node> _children(web.Node node) {
  final kids = node.childNodes;
  return [
    for (var i = 0; i < kids.length; i++) kids.item(i)!,
  ];
}

void _wrapRange(
  web.HTMLElement block,
  int start,
  int end,
  Decoration d,
  web.Document doc,
) {
  // An empty piece (a paragraph-boundary range's end) wraps no content; it
  // only styles the block's ¶ glyphs (`styleBoundaryMarks`).
  if (end <= start) return;
  for (final slice in _collectUnits(block)) {
    if (!_isText(slice.node)) {
      // An inline embed inside the range (e.g. a formatting suggestion on a
      // tab) is wrapped whole — it is one offset unit.
      if (slice.start < start || slice.start >= end) continue;
      final span = _decoSpan(doc, d);
      final embed = slice.node as web.Element;
      embed.replaceWith(span);
      span.appendChild(embed);
      continue;
    }
    final text = slice.node as web.Text;
    final nodeEnd = slice.start + text.length;
    if (nodeEnd <= start || slice.start >= end || text.length == 0) continue;
    var target = text;
    final localStart = start - slice.start;
    if (localStart > 0) target = target.splitText(localStart);
    final from = start > slice.start ? start : slice.start;
    final to = end < nodeEnd ? end : nodeEnd;
    final localEnd = to - from;
    if (localEnd < target.length) target.splitText(localEnd);
    final span = _decoSpan(doc, d);
    target.replaceWith(span);
    span.appendChild(target);
  }
}

web.HTMLElement _widgetElement(WidgetDecoration w, web.Document doc) {
  final el = doc.createElement('span') as web.HTMLElement;
  el.setAttribute(decoIdAttr, w.id);
  el.setAttribute(widgetAttr, w.side == Assoc.before ? '-1' : '1');
  el.setAttribute('contenteditable', 'false');
  el.style.setProperty('user-select', 'none');
  _applyAttrs(el, w);
  final content = w.toDom?.call(doc);
  if (content is JSAny && content.isA<web.Node>()) {
    el.appendChild(content as web.Node);
  } else if (w.text != null) {
    el.appendChild(doc.createTextNode(w.text!));
  }
  return el;
}

/// A DOM insertion point: before [ref] in [parent] ([ref] null = append).
class _Point {
  final web.Node parent;
  final web.Node? ref;
  const _Point(this.parent, this.ref);
}

/// The point right after [node], climbed out of any decoration wrappers
/// [node] ends (widgets never nest inside another decoration's wrapper) and
/// past widgets already placed there (so widgets at one offset keep their
/// sorted order: side -1 before side 1).
_Point _pointAfter(web.Node node) {
  var cur = node;
  while (cur.nextSibling == null && _isDecoWrapper(cur.parentNode)) {
    cur = cur.parentNode!;
  }
  var ref = cur.nextSibling;
  while (isWidgetDomNode(ref)) {
    ref = ref!.nextSibling;
  }
  final parent = cur.parentNode;
  return _Point(parent ?? node, parent == null ? null : ref);
}

/// The point right before [node], climbed out of decoration wrappers [node]
/// starts.
_Point _pointBefore(web.Node node) {
  var cur = node;
  while (cur.previousSibling == null && _isDecoWrapper(cur.parentNode)) {
    cur = cur.parentNode!;
  }
  return _Point(cur.parentNode ?? node, cur);
}

void _insertWidget(
    web.HTMLElement block, WidgetDecoration w, web.Document doc) {
  final el = _widgetElement(w, doc);
  final offset = w.at.offset;
  // One offset walk: sit right AFTER the text unit ending at `offset`
  // (inheriting that run's formatting, like typed text would), else right
  // BEFORE the unit (text or embed) starting there. Generated nodes are
  // skipped.
  var acc = 0;
  _Point? point;
  void visit(web.Node node) {
    if (point != null) return;
    if (_isText(node)) {
      final text = node as web.Text;
      if (acc < offset && offset <= acc + text.length) {
        if (offset - acc < text.length) text.splitText(offset - acc);
        point = _pointAfter(text);
      } else if (acc == offset && text.length > 0) {
        point = _pointBefore(text);
      }
      acc += text.length;
      return;
    }
    if (isGeneratedDomNode(node)) return;
    if (_isInlineEmbed(node)) {
      if (acc == offset) point = _pointBefore(node);
      acc += 1;
      return;
    }
    for (final child in _children(node)) {
      visit(child);
    }
  }

  for (final child in _children(block)) {
    visit(child);
  }
  // End of content (or an empty block): after any widgets already there,
  // before the boundary ¶ anchor / empty-line filler / list marker (the first
  // of them) — the ¶ always follows every widget at (E, len).
  final target = point ??
      _Point(
        block,
        block.querySelector(':scope > [$generatedAttr], '
            ':scope > br[data-tw-empty-line], :scope > [data-tw-marker]'),
      );
  target.parent.insertBefore(el, target.ref);
}

/// Applies a block's BLOCK decorations to its (freshly rendered) element.
void applyBlockDecorations(web.HTMLElement el, List<BlockDecoration> decos) {
  if (decos.isEmpty) return;
  for (final d in decos) {
    _addClasses(el, d.cssClass);
    for (final entry in filterDecorationAttributes(d.attributes).entries) {
      if (el.hasAttribute(entry.key)) continue;
      el.setAttribute(entry.key, entry.value);
    }
    final bg = d.style?.backgroundColor;
    if (bg != null) el.style.setProperty('background-color', bg);
  }
  el.setAttribute(blockDecoAttr, decos.map((d) => d.id).join(' '));
}

/// Draws [decos] into a freshly rendered block element: wraps inline ranges,
/// inserts widgets (in side order), applies block decorations. Inline ranges
/// are wrapped first; widgets are then placed OUTSIDE those wrappers.
void decorateBlockElement(
  web.HTMLElement el,
  BlockDecorations decos,
  web.Document doc,
) {
  for (final seg in decos.inline) {
    _wrapRange(el, seg.start, seg.end, seg.decoration, doc);
    styleBoundaryMarks(el, seg.decoration);
  }
  for (final slot in planWidgetSlots(decos.widgets, 1 << 30)) {
    _insertWidget(el, slot.widget, doc);
  }
  applyBlockDecorations(el, decos.block);
}

/// A suggestion decoration (built-in highlight, or host group styling) also
/// reaches the block's generated boundary ¶ glyphs naming one of its
/// suggestions: a paragraph-boundary suggestion's range covers no character,
/// so the glyph is styled directly (its `data-tw-suggestion-id` list).
void styleBoundaryMarks(web.HTMLElement el, Decoration d) {
  final ids = suggestionIdsOf(d.data);
  if (ids.isEmpty) return;
  final anchors = el.querySelectorAll(':scope > [data-tw-suggestion-id]');
  for (var i = 0; i < anchors.length; i++) {
    final anchor = anchors.item(i)! as web.Element;
    final named =
        (anchor.getAttribute('data-tw-suggestion-id') ?? '').split(' ');
    if (!ids.any(named.contains)) continue;
    final glyph = anchor.firstElementChild;
    if (glyph != null) wrapGeneratedText(glyph as web.HTMLElement, d);
  }
}

/// Draws decoration [d] on a generated glyph / label like a decorated text
/// range: its content goes into a `data-tw-deco` span inside it, so the
/// decoration COMPOSES with the glyph's own underline / strike instead of
/// replacing it, and pointer tracking finds it.
void wrapGeneratedText(web.HTMLElement glyph, Decoration d) {
  final span = _decoSpan(glyph.ownerDocument ?? web.document, d);
  for (final child in _children(glyph)) {
    span.appendChild(child);
  }
  glyph.appendChild(span);
}
