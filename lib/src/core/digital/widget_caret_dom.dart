/// DOM caret hops over zero-width decoration widgets.
///
/// Port of `packages/digital/src/editor-digital/widget-caret.ts` (the
/// VM-safe index helpers live in `widget_caret.dart`) and of
/// `inlineArrowForward` from `digital-controller.ts`.
library;

import 'package:web/web.dart' as web;

import 'decorate_dom.dart';
import 'decorate_dom_web.dart' show isWidgetDomNode;

/// Decoration widgets are `contenteditable=false` and carry zero document
/// offsets, but the browser still gives the caret a stop on each side of one
/// — both map to the same model position, so an arrow press would be "dead".
/// Before the browser's default arrow move, hop the DOM caret over any widgets
/// directly in the direction of travel; the default move then advances one
/// real character.
void hopWidgets(web.Selection selection, bool forward, bool extend) {
  final node = selection.focusNode;
  if (node == null) return;
  var neighbor = _adjacent(node, selection.focusOffset, forward);
  if (!isWidgetDomNode(neighbor)) return;
  var last = neighbor!;
  web.Node? n = neighbor;
  while (n != null && isWidgetDomNode(n)) {
    last = n;
    n = forward ? n.nextSibling : n.previousSibling;
  }
  neighbor = last;
  final parent = neighbor.parentNode;
  if (parent == null) return;
  var index = -1;
  for (var i = 0; i < parent.childNodes.length; i++) {
    if (parent.childNodes.item(i)!.isSameNode(neighbor)) {
      index = i;
      break;
    }
  }
  if (index < 0) return;
  final target = index + (forward ? 1 : 0);
  if (extend) {
    selection.extend(parent, target);
  } else {
    selection.collapse(parent, target);
  }
}

/// The node directly beside DOM point (node, offset) in the given direction,
/// climbing out of decoration wrappers the point sits at the edge of.
web.Node? _adjacent(web.Node node, int offset, bool forward) {
  if (node.nodeType != web.Node.TEXT_NODE) {
    final index = forward ? offset : offset - 1;
    if (index < 0 || index >= node.childNodes.length) return null;
    return node.childNodes.item(index);
  }
  final length = (node as web.Text).length;
  if (forward ? offset < length : offset > 0) return null;
  web.Node cur = node;
  while ((forward ? cur.nextSibling : cur.previousSibling) == null) {
    final parent = cur.parentNode;
    if (parent == null ||
        parent.nodeType != web.Node.ELEMENT_NODE ||
        !(parent as web.Element).hasAttribute(decoIdAttr)) {
      break;
    }
    cur = parent;
  }
  return forward ? cur.nextSibling : cur.previousSibling;
}

/// Whether arrow [key] moves FORWARD along the inline axis of text styled
/// [style], or null for a block-axis key (the browser's mapping: horizontal →
/// Left / Right, vertical → Up / Down; ArrowRight / ArrowDown run with the
/// inline direction; `direction: rtl` reverses it).
bool? inlineArrowForward(String key, web.CSSStyleDeclaration style) {
  final mode = style.getPropertyValue('writing-mode');
  final vertical = mode.startsWith('vertical');
  final ahead = vertical ? 'ArrowDown' : 'ArrowRight';
  final back = vertical ? 'ArrowUp' : 'ArrowLeft';
  if (key != ahead && key != back) return null;
  return (key == ahead) != (style.direction == 'rtl');
}
