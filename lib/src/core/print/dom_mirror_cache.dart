/// Incremental, identity-preserving reconcile of the accessibility DOM mirror.
///
/// Port of `packages/print/src/dom-mirror-cache.ts`. The pure keys and
/// fingerprints ([reconcileKey], [selfFingerprint], [renderedTag]) live in
/// `dom_mirror_fingerprint.dart` and are re-exported here.
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../accessibility/accessibility.dart';
import '../accessibility/dom_mirror.dart';
import 'dom_mirror_fingerprint.dart';

export 'dom_mirror_fingerprint.dart'
    show reconcileKey, selfFingerprint, renderedTag, accessibilityRoleName;

/// Node → mirror element map of one reconcile (every node of the tree that
/// was reconciled). Keyed by node IDENTITY.
typedef NodeElMap = Map<AccessibilityNode, web.HTMLElement>;

/// Top-level entry: reconcile [parentEl]'s reconciled children from [prior]
/// to [next], mutating in place. Returns the fresh node→element map (every
/// node in [next]). The first call passes `prior == null`,
/// `priorMap == null` → every child is freshly built.
NodeElMap reconcileMirror(
  web.HTMLElement parentEl,
  List<AccessibilityNode>? prior,
  List<AccessibilityNode> next,
  NodeElMap? priorMap,
  web.Document doc,
) {
  final out = Map<AccessibilityNode, web.HTMLElement>.identity();
  _reconcileChildren(parentEl, prior, next, priorMap, out, doc);
  return out;
}

bool _isRunWrapper(web.Node node) =>
    node.isA<web.HTMLElement>() &&
    (node as web.HTMLElement).hasAttribute('data-offset-start');

/// Build a fresh subtree for [node] AND record every node→element pair.
web.HTMLElement _materialize(
    AccessibilityNode node, web.Document doc, NodeElMap out) {
  final el = buildAccessibilityDomMirror(node, doc) as web.HTMLElement;
  _recordSubtree(node, el, out);
  return el;
}

/// Walk [node] + its freshly-built [el] in lockstep, recording each
/// node→element. The element's reconciled (block) children are its element
/// children WITHOUT `data-offset-start` (those are run wrappers, not nodes);
/// they map 1:1 to `node.children`.
void _recordSubtree(AccessibilityNode node, web.HTMLElement el, NodeElMap out) {
  out[node] = el;
  final blockEls = <web.HTMLElement>[];
  final children = el.children;
  for (var i = 0; i < children.length; i++) {
    final c = children.item(i);
    if (c == null || !c.isA<web.HTMLElement>()) continue;
    if (!c.hasAttribute('data-offset-start'))
      blockEls.add(c as web.HTMLElement);
  }
  for (var i = 0; i < node.children.length && i < blockEls.length; i++) {
    _recordSubtree(node.children[i], blockEls[i], out);
  }
}

/// The first reconciled (block) child slot in [parentEl]: the first child
/// that is NOT a run wrapper. Block children are placed at/after this slot.
web.Node? _firstBlockChildSlot(web.HTMLElement parentEl) {
  final nodes = parentEl.childNodes;
  for (var i = 0; i < nodes.length; i++) {
    final c = nodes.item(i);
    if (c != null && !_isRunWrapper(c)) return c;
  }
  return null;
}

void _reconcileChildren(
  web.HTMLElement parentEl,
  List<AccessibilityNode>? oldChildren,
  List<AccessibilityNode> newChildren,
  NodeElMap? priorMap,
  NodeElMap out,
  web.Document doc,
) {
  final oldByKey = <String, AccessibilityNode>{};
  if (oldChildren != null) {
    final ordinals = <String, int>{};
    for (final c in oldChildren) {
      oldByKey[reconcileKey(c, ordinals)] = c;
    }
  }
  var ref = _firstBlockChildSlot(parentEl);
  final ordinals = <String, int>{};
  for (final nc in newChildren) {
    final k = reconcileKey(nc, ordinals);
    final oldNode = oldByKey[k];
    final oldEl = oldNode == null ? null : priorMap?[oldNode];
    web.HTMLElement el;
    if (oldNode != null &&
        oldEl != null &&
        renderedTag(oldNode) == renderedTag(nc)) {
      // key + tag match → REUSE the element (preserves DOM identity / AT
      // focus).
      el = _reconcileNode(oldEl, oldNode, nc, priorMap, out, doc);
      oldByKey.remove(k); // matched — do not delete its element below
    } else {
      // no match (insert / tag change / role change) → fresh build. A
      // same-key old node with a DIFFERENT tag stays in oldByKey and its
      // element is removed below — the tag change is a replace.
      el = _materialize(nc, doc, out);
    }
    // Place `el` at the current slot; skipped when already in place.
    if (ref != el) parentEl.insertBefore(el, ref);
    ref = el.nextSibling;
  }
  // Remove leftover old elements (deleted blocks, or the old element of a
  // tag change).
  for (final leftover in oldByKey.values) {
    final e = priorMap?[leftover];
    if (e != null && e.parentNode == parentEl) e.remove();
  }
}

/// Reconcile a matched (same key + same rendered tag) node in place: rebuild
/// its run children only if its own surface changed, then recurse into block
/// children. The element identity is preserved (the AT-focus anchor).
web.HTMLElement _reconcileNode(
  web.HTMLElement el,
  AccessibilityNode oldNode,
  AccessibilityNode newNode,
  NodeElMap? priorMap,
  NodeElMap out,
  web.Document doc,
) {
  if (selfFingerprint(oldNode) != selfFingerprint(newNode)) {
    _syncElementAttrs(el, newNode);
    _rebuildRunChildren(el, newNode.text ?? const [], doc);
  }
  _reconcileChildren(
      el, oldNode.children, newNode.children, priorMap, out, doc);
  out[newNode] = el;
  return el;
}

/// Re-apply element-level attributes the mirror builder derives from MUTABLE
/// node data that the run rebuild does not touch: `img` / `navigation`
/// `aria-label` (from `name`) and `listitem` `value` (from `listOrdinal`).
/// Tag-derived differences are handled by the [renderedTag] reuse gate; the
/// footnote `id` is the `sourceBlockId` key, stable across a reuse.
void _syncElementAttrs(web.HTMLElement el, AccessibilityNode node) {
  switch (node.role) {
    case AccessibilityRole.image:
      // Decorative-image convention: always write (empty name → empty label).
      el.setAttribute('aria-label', node.name ?? '');
    case AccessibilityRole.navigation:
      // Landmark convention: no/empty name yields NO label.
      final name = node.name;
      if (name != null && name.isNotEmpty) {
        el.setAttribute('aria-label', name);
      } else {
        el.removeAttribute('aria-label');
      }
    case AccessibilityRole.listitem:
      final ordinal = node.listOrdinal;
      if (ordinal != null) {
        el.setAttribute('value', '$ordinal');
      } else {
        el.removeAttribute('value');
      }
    default:
      break;
  }
}

/// Replace [el]'s run-wrapper children (the `data-offset-start` children)
/// with freshly-built ones, leaving any block children untouched.
void _rebuildRunChildren(
    web.HTMLElement el, List<AccessibilityTextRun> runs, web.Document doc) {
  final stale = <web.Element>[];
  final children = el.children;
  for (var i = 0; i < children.length; i++) {
    final c = children.item(i);
    if (c != null && _isRunWrapper(c)) stale.add(c);
  }
  for (final c in stale) {
    c.remove();
  }
  final anchor = _firstBlockChildSlot(el);
  for (final r in runs) {
    el.insertBefore(buildAccessibilityRunElement(r, doc), anchor);
  }
}
