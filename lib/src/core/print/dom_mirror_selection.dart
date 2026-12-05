/// Browser Selection ⇄ engine Selection mapping for the accessibility DOM
/// mirror (run wrappers carry `data-offset-start` / `data-offset-end`, blocks
/// carry `data-block-id`).
///
/// Port of `packages/print/src/dom-mirror-selection.ts`.
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../state/block_id.dart';
import '../state/block_position.dart';

/// A DOM boundary point (a text node + offset, or an element + child index).
class MirrorPoint {
  final web.Node node;
  final int nodeOffset;

  const MirrorPoint(this.node, this.nodeOffset);

  @override
  String toString() => 'MirrorPoint(${node.nodeName}, $nodeOffset)';
}

bool _isHtmlElement(web.Node? node) =>
    node != null && node.isA<web.HTMLElement>();

/// The run wrapper element that holds a text node: nearest ancestor with
/// `data-offset-start`.
web.HTMLElement? _enclosingRun(web.Node node) {
  web.Node? cur = node.nodeType == web.Node.TEXT_NODE ? node.parentNode : node;
  while (_isHtmlElement(cur)) {
    final el = cur as web.HTMLElement;
    if (el.hasAttribute('data-offset-start')) return el;
    cur = el.parentNode;
  }
  return null;
}

/// Nearest ancestor (inclusive) carrying `data-block-id`.
BlockId? _enclosingBlockId(web.Element el) {
  web.Element? cur = el;
  while (cur != null) {
    final id = cur.getAttribute('data-block-id');
    if (id != null) return BlockId(id);
    cur = cur.parentElement;
  }
  return null;
}

/// Map a browser-Selection endpoint (DOM node + offset within it) to an
/// engine [Position]. Returns `null` when the point is not inside a mirrored
/// run.
Position? positionFromMirrorNode(web.Node node, int nodeOffset) {
  final run = _enclosingRun(node);
  if (run == null) return null;
  final blockId = _enclosingBlockId(run);
  if (blockId == null) return null;
  final runStart = int.tryParse(run.getAttribute('data-offset-start') ?? '');
  final runEnd = int.tryParse(run.getAttribute('data-offset-end') ?? '');
  if (runStart == null || runEnd == null) return null;
  // When the endpoint is the run element itself (not its text node),
  // nodeOffset is a child index; clamp to the run's own start.
  final within = node.nodeType == web.Node.TEXT_NODE
      ? (nodeOffset < runEnd - runStart ? nodeOffset : runEnd - runStart)
      : 0;
  return Position(blockId: blockId, offset: runStart + within);
}

/// Descend the run wrapper (through emphasis nesting like `<strong>/<em>`) to
/// the first leaf text node.
web.Text? _findLeafText(web.Node el) {
  var cur = el.firstChild;
  while (cur != null) {
    if (cur.nodeType == web.Node.TEXT_NODE) return cur as web.Text;
    if (_isHtmlElement(cur)) {
      final found = _findLeafText(cur);
      if (found != null) return found;
    }
    cur = cur.nextSibling;
  }
  return null;
}

/// Inverse of [positionFromMirrorNode]: the text node + in-node offset for an
/// engine [Position], by scanning the mirror for the run whose
/// `[runStart, runEnd]` contains `pos.offset` under the matching
/// `data-block-id`. Returns `null` when no run covers the position. A shared
/// run boundary resolves to the LATER run's start (its canonical home); the
/// block end resolves to the end of the last run.
MirrorPoint? locateOffsetInMirror(web.Element mirror, Position pos) {
  final runs = mirror.querySelectorAll('[data-offset-start]');
  MirrorPoint? best;
  for (var i = 0; i < runs.length; i++) {
    final node = runs.item(i);
    if (node == null || !node.isA<web.Element>()) continue;
    final run = node as web.Element;
    if (_enclosingBlockId(run) != pos.blockId) continue;
    final runStart = int.tryParse(run.getAttribute('data-offset-start') ?? '');
    final runEnd = int.tryParse(run.getAttribute('data-offset-end') ?? '');
    if (runStart == null || runEnd == null) continue;
    if (pos.offset < runStart || pos.offset > runEnd) continue;
    final text = _findLeafText(run);
    if (text == null) continue;
    final candidate = MirrorPoint(text, pos.offset - runStart);
    if (pos.offset < runEnd) return candidate;
    best = candidate;
  }
  return best;
}

/// The mirror element of block [blockId] (it carries `data-block-id`).
web.Element? _blockElement(web.Element mirror, BlockId blockId) {
  final els = mirror.querySelectorAll('[data-block-id]');
  for (var i = 0; i < els.length; i++) {
    final node = els.item(i);
    if (node == null || !node.isA<web.Element>()) continue;
    final el = node as web.Element;
    if (el.getAttribute('data-block-id') == blockId.value) return el;
  }
  return null;
}

/// Does [el] mirror an OBJECT block (an image, rule, table of contents or
/// table — covered whole by a range)?
bool _isObjectElement(web.Element el) {
  final tag = el.tagName.toUpperCase();
  return tag == 'HR' ||
      tag == 'TABLE' ||
      tag == 'NAV' ||
      el.getAttribute('role') == 'img';
}

/// The DOM point for an endpoint whose block has no text run. On an object
/// block it is the boundary before the object's element when the range runs
/// on past it ([other] follows it), else the boundary after it — so the DOM
/// range covers the whole element. On an empty text block it is the block's
/// own start.
MirrorPoint? _runlessPoint(web.Element el, web.Node other) {
  if (!_isObjectElement(el)) return MirrorPoint(el, 0);
  final parent = el.parentNode;
  if (parent == null) return null;
  var index = -1;
  final siblings = parent.childNodes;
  for (var i = 0; i < siblings.length; i++) {
    if (siblings.item(i) == el) {
      index = i;
      break;
    }
  }
  if (index < 0) return null;
  final otherFollows = (el.compareDocumentPosition(other) &
          web.Node.DOCUMENT_POSITION_FOLLOWING) !=
      0;
  return MirrorPoint(parent, otherFollows ? index : index + 1);
}

/// Place the engine [selection] into the browser Selection of [win],
/// preserving anchor/focus direction. An endpoint without a text run (an
/// object block, an empty paragraph) is placed by its block element; a
/// collapsed selection there stays unmapped (an object selection paints on
/// the canvas only).
void placeMirrorSelection(
    web.Element mirror, Selection selection, web.Window win) {
  var anchor = locateOffsetInMirror(mirror, selection.anchor);
  var focus = locateOffsetInMirror(mirror, selection.focus);
  if (selection.anchor.blockId != selection.focus.blockId) {
    final anchorEl =
        anchor == null ? _blockElement(mirror, selection.anchor.blockId) : null;
    final focusEl =
        focus == null ? _blockElement(mirror, selection.focus.blockId) : null;
    final web.Node? anchorOther = focus?.node ?? focusEl;
    final web.Node? focusOther = anchorEl ?? anchor?.node;
    if (anchorEl != null && anchorOther != null) {
      anchor = _runlessPoint(anchorEl, anchorOther);
    }
    if (focusEl != null && focusOther != null) {
      focus = _runlessPoint(focusEl, focusOther);
    }
  }
  if (anchor == null || focus == null) return;
  final browser = win.getSelection();
  if (browser == null) return;
  browser.removeAllRanges();
  browser.setBaseAndExtent(
      anchor.node, anchor.nodeOffset, focus.node, focus.nodeOffset);
}

/// Read the browser Selection of [win] back as an engine span — `null` unless
/// both endpoints live inside [mirror] and map to mirrored runs.
Span? readMirrorSelection(web.Element mirror, web.Window win) {
  final browser = win.getSelection();
  if (browser == null) return null;
  final anchorNode = browser.anchorNode;
  final focusNode = browser.focusNode;
  if (anchorNode == null || focusNode == null) return null;
  if (!mirror.contains(anchorNode) || !mirror.contains(focusNode)) {
    return null;
  }
  final anchor = positionFromMirrorNode(anchorNode, browser.anchorOffset);
  final focus = positionFromMirrorNode(focusNode, browser.focusOffset);
  if (anchor == null || focus == null) return null;
  return Span(anchor: anchor, focus: focus);
}
