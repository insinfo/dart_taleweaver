library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../cascade/attr_registry.dart';
import '../components/component_registry.dart';
import '../decorations/decorations.dart';
import '../state/block_id.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import 'render_to_dom.dart';
import 'dom_reconciler.dart';

/// Browser-facing DOM adapter for mounting and reconciling a rendered state.
class DigitalDomReconciler {
  final web.Element host;
  final web.Document document;
  final ComponentRegistry components;
  final AttrRegistry attrs;

  /// When supplied, this reconciler renders one header/footer template body
  /// instead of the main document tree.
  final BlockId? templateBodyId;

  /// When supplied, this reconciler renders one foot/endnote body from
  /// `embedContents` instead of the main document tree.
  final BlockId? embedBodyId;
  int templatePageNumber;
  int templatePageCount;
  SuggestionView suggestionView;
  web.Element? _root;
  State? _state;
  DecorationSet _decorations = emptyDecorationSet;
  web.ResizeObserver? _tabLayoutResizeObserver;
  int? _tabLayoutFrame;

  /// Some DOM was left stale under an IME composition (see [reconcile]).
  bool _pending = false;

  DigitalDomReconciler({
    required this.host,
    required this.document,
    required this.components,
    required this.attrs,
    this.suggestionView = SuggestionView.suggesting,
    this.templateBodyId,
    this.embedBodyId,
    this.templatePageNumber = 1,
    this.templatePageCount = 1,
  });

  web.Element? get root => _root;
  State? get state => _state;

  /// The view-only decorations drawn by the last [mount] / [reconcile].
  DecorationSet get decorations => _decorations;

  /// True when the last [reconcile] left some DOM stale because it held an
  /// active IME composition: the block under the composition (or a
  /// structural change that would have rebuilt / removed it) was deferred.
  /// The next [reconcile] without a composition applies it in full.
  bool get hasPending => _pending;

  /// Re-renders a template projection with concrete PAGE/NUMPAGES values.
  ///
  /// Template hosts share the controller with the document host, so changing
  /// these display-only values must not dispatch a document transaction or
  /// alter undo history.
  void setTemplatePageValues(int pageNumber, int pageCount) {
    final normalizedPage = pageNumber < 1 ? 1 : pageNumber;
    final normalizedCount = pageCount < 1 ? 1 : pageCount;
    if (templateBodyId == null ||
        (templatePageNumber == normalizedPage &&
            templatePageCount == normalizedCount)) {
      return;
    }
    templatePageNumber = normalizedPage;
    templatePageCount = normalizedCount;
    final current = _state;
    if (current != null) reconcile(current);
  }

  /// Renders [state] (with [decorations], when given) below [host].
  void mount(State state, {DecorationSet? decorations}) {
    destroy();
    if (decorations != null) _decorations = decorations;
    final next = _render(state);
    host.appendChild(next);
    _root = next;
    _state = state;
    _layoutTabsNow();
    _installTabLayoutResizeObserver();
    _scheduleTabLayout();
  }

  /// Brings the DOM in line with [state] and [decorations] (default: the
  /// decorations drawn last), keeping keyed block elements.
  ///
  /// [composing] is the DOM node under an active IME composition (the
  /// selection focus), or null. Its innermost keyed block is never patched,
  /// replaced or detached while the composition lasts — rewriting it would
  /// cancel or corrupt the composition — and a structural change that would
  /// rebuild or remove it (a merged paragraph, a list restructured around
  /// it) is deferred: the element stays in place and [hasPending] reports
  /// the stale DOM until a later reconcile without a composition.
  void reconcile(State state,
      {DecorationSet? decorations, web.Node? composing}) {
    if (decorations != null) _decorations = decorations;
    if (_root == null) {
      mount(state);
      return;
    }
    final next = _render(state);
    final current = _root!;
    final patch = _Patch(_composedBlock(composing));
    if (!_reconcileElement(current, next, patch)) {
      host.replaceChild(next, current);
      _root = next;
    }
    _pending = patch.deferred;
    _state = state;
    _layoutTabsNow();
    _scheduleTabLayout();
  }

  /// Re-materializes the DOM from the last reconciled state, wholesale (no
  /// keyed patching): drops whatever an IME composition (or any other native
  /// edit) wrote into the DOM and restores the last good projection. Used
  /// when a composition is abandoned.
  void restore() {
    final state = _state;
    final current = _root;
    if (state == null || current == null) return;
    final next = _render(state);
    if (current.parentNode != null) {
      current.parentNode!.replaceChild(next, current);
    } else {
      host.appendChild(next);
    }
    _root = next;
    _pending = false;
    _layoutTabsNow();
    _scheduleTabLayout();
  }

  /// The innermost keyed block element holding [node] below the rendered
  /// root — the block actually being composed — or null.
  web.Element? _composedBlock(web.Node? node) {
    final root = _root;
    if (node == null || root == null || !root.contains(node)) return null;
    web.Node? cur = node;
    while (cur != null) {
      if (_isDomElement(cur) &&
          ((cur as web.Element).getAttribute('data-block-id') ?? '')
              .isNotEmpty) {
        return cur;
      }
      if (cur.isSameNode(root)) break;
      cur = cur.parentNode;
    }
    return null;
  }

  void destroy() {
    final frame = _tabLayoutFrame;
    if (frame != null) web.window.cancelAnimationFrame(frame);
    _tabLayoutFrame = null;
    _tabLayoutResizeObserver?.disconnect();
    _tabLayoutResizeObserver = null;
    final current = _root;
    if (current != null && current.parentNode != null) {
      current.parentNode!.removeChild(current);
    }
    _root = null;
    _state = null;
    _pending = false;
  }

  /// Tab stops need a mounted line box to resolve their advance.  Running once
  /// immediately covers ordinary edits; a second frame accounts for a newly
  /// attached host, font metrics and browser reflow.  Only style/data
  /// attributes on existing inline tab atoms are touched.
  void _layoutTabsNow() {
    final root = _root;
    if (root == null) return;
    layoutTabStopsInDom(root, window: document.defaultView);
  }

  void _scheduleTabLayout() {
    if (_tabLayoutFrame != null) return;
    _tabLayoutFrame = web.window.requestAnimationFrame(((double _) {
      _tabLayoutFrame = null;
      _layoutTabsNow();
    }).toJS);
  }

  void _installTabLayoutResizeObserver() {
    if (_tabLayoutResizeObserver != null) return;
    _tabLayoutResizeObserver = web.ResizeObserver(
      ((JSArray<web.ResizeObserverEntry> entries, web.ResizeObserver _) {
        if (entries.length > 0) _scheduleTabLayout();
      }).toJS,
    )..observe(host);
  }

  web.Element _render(State state) {
    final embed = embedBodyId;
    if (embed != null) {
      return renderEmbedBodyToDom(state, embed, components, attrs, document,
          suggestionView: suggestionView, decorations: _decorations);
    }
    final template = templateBodyId;
    if (template != null) {
      return renderTemplateBodyToDom(
        state,
        template,
        components,
        attrs,
        document,
        suggestionView: suggestionView,
        pageNumber: templatePageNumber,
        pageCount: templatePageCount,
        decorations: _decorations,
      );
    }
    return renderDocumentToDom(state, components, attrs, document,
        suggestionView: suggestionView, decorations: _decorations);
  }
}

/// One patch cycle's IME guard: the keyed block under an active composition
/// (if any), and whether some DOM was left stale because of it.
class _Patch {
  final web.Element? composed;
  bool deferred = false;

  _Patch(this.composed);

  /// [el] is the composed block or one of its ancestors.
  bool holds(web.Node el) {
    final c = composed;
    return c != null && (el.isSameNode(c) || el.contains(c));
  }
}

/// Reconciles a rendered subtree while retaining keyed block elements.
///
/// The fresh tree is still produced off-DOM (which keeps rendering pure), but
/// elements stamped with `data-block-id` are moved into the existing tree and
/// recursively patched instead of being discarded. This preserves browser
/// selection/focus and gives the digital backend a real fine-grained update
/// path. Non-keyed children are reconciled by node position so inline marker
/// and text subtrees are not needlessly destroyed.
///
/// IME guard ([_Patch.composed]): the composed block is left untouched, and
/// an element holding it is never replaced or removed (its own attributes and
/// its other children are still patched); each deferral sets
/// [_Patch.deferred].
bool _reconcileElement(web.Element current, web.Element fresh, _Patch patch) {
  final holds = patch.holds(current);
  if (current.localName != fresh.localName) {
    if (!holds) return false;
    patch.deferred = true; // never rebuild under an active composition
    return true;
  }
  if (holds && current.isSameNode(patch.composed!)) {
    if (!current.isEqualNode(fresh)) patch.deferred = true;
    return true;
  }
  // Copy the externally visible attributes used by the renderer.
  for (var i = 0; i < fresh.attributes.length; i++) {
    final attr = fresh.attributes.item(i);
    if (attr != null && current.getAttribute(attr.name) != attr.value) {
      current.setAttribute(attr.name, attr.value);
    }
  }
  final freshAttributeNames = <String>{};
  for (var i = 0; i < fresh.attributes.length; i++) {
    final attr = fresh.attributes.item(i);
    if (attr != null) freshAttributeNames.add(attr.name);
  }
  final currentAttributeNames = <String>[];
  for (var i = 0; i < current.attributes.length; i++) {
    final attr = current.attributes.item(i);
    if (attr != null) currentAttributeNames.add(attr.name);
  }
  for (final key in currentAttributeNames) {
    if (!freshAttributeNames.contains(key)) current.removeAttribute(key);
  }

  final freshNodes = _childNodes(fresh);
  final currentNodes = _childNodes(current);
  final keyed = <String, int>{};
  for (var i = 0; i < currentNodes.length; i++) {
    final key = _blockKey(currentNodes[i]);
    if (key != null) keyed[key] = i;
  }
  final hasKeys = freshNodes.any((node) => _blockKey(node) != null);
  if (!hasKeys) {
    _reconcileUnkeyedChildren(current, currentNodes, freshNodes, patch);
    return true;
  }

  final used = List<bool>.filled(currentNodes.length, false);
  final desired = <web.Node>[];
  for (var i = 0; i < freshNodes.length; i++) {
    final next = freshNodes[i];
    if (_isDomElement(next)) {
      final nextElement = next as web.Element;
      final key = _blockKey(nextElement);
      final keyedIndex = key == null ? null : keyed[key];
      if (keyedIndex != null &&
          !used[keyedIndex] &&
          _reconcileElement(
              currentNodes[keyedIndex] as web.Element, nextElement, patch)) {
        used[keyedIndex] = true;
        desired.add(currentNodes[keyedIndex]);
        continue;
      }
      final positional = i < currentNodes.length ? currentNodes[i] : null;
      if (key == null &&
          positional != null &&
          !used[i] &&
          _isDomElement(positional) &&
          // A keyed element under the composition keeps its own identity.
          !(_blockKey(positional) != null && patch.holds(positional)) &&
          _reconcileElement(positional as web.Element, nextElement, patch)) {
        used[i] = true;
        desired.add(positional);
        continue;
      }
    } else if (i < currentNodes.length && !used[i]) {
      final positional = currentNodes[i];
      if (positional.nodeType == web.Node.TEXT_NODE &&
          next.nodeType == web.Node.TEXT_NODE) {
        if (positional.nodeValue != next.nodeValue) {
          positional.nodeValue = next.nodeValue;
        }
        used[i] = true;
        desired.add(positional);
        continue;
      }
    }
    desired.add(next);
  }
  // Leftovers: removed, except an element holding the composition, which
  // stays where it was (deferred structural change).
  for (var i = 0; i < currentNodes.length; i++) {
    if (used[i]) continue;
    final node = currentNodes[i];
    if (patch.holds(node)) {
      patch.deferred = true;
      desired.insert(i < desired.length ? i : desired.length, node);
      continue;
    }
    current.removeChild(node);
  }
  _placeInOrder(current, desired);
  return true;
}

/// Puts [desired] in order as [parent]'s children, moving only nodes that are
/// out of place (a kept node — and the browser selection or IME composition
/// inside it — is never detached just to be re-appended). Every child not in
/// [desired] must already be removed.
void _placeInOrder(web.Element parent, List<web.Node> desired) {
  web.Node? cursor = parent.firstChild;
  for (final target in desired) {
    if (cursor != null && cursor.isSameNode(target)) {
      cursor = cursor.nextSibling;
      continue;
    }
    parent.insertBefore(target, cursor);
  }
  // Anything after the cursor is not desired (defensive).
  while (cursor != null) {
    final next = cursor.nextSibling;
    parent.removeChild(cursor);
    cursor = next;
  }
}

String? _blockKey(web.Node node) {
  if (!_isDomElement(node)) return null;
  final key = (node as web.Element).getAttribute('data-block-id');
  return key == null || key.isEmpty ? null : key;
}

List<web.Node> _childNodes(web.Element element) {
  final nodes = <web.Node>[];
  for (var i = 0; i < element.childNodes.length; i++) {
    final node = element.childNodes.item(i);
    if (node != null) nodes.add(node);
  }
  return nodes;
}

void _reconcileUnkeyedChildren(
  web.Element current,
  List<web.Node> currentNodes,
  List<web.Node> freshNodes,
  _Patch patch,
) {
  final common = currentNodes.length < freshNodes.length
      ? currentNodes.length
      : freshNodes.length;
  for (var i = 0; i < common; i++) {
    final oldNode = currentNodes[i];
    final newNode = freshNodes[i];
    if (oldNode.nodeType == web.Node.TEXT_NODE &&
        newNode.nodeType == web.Node.TEXT_NODE) {
      if (oldNode.nodeValue != newNode.nodeValue) {
        oldNode.nodeValue = newNode.nodeValue;
      }
    } else if (_isDomElement(oldNode) && _isDomElement(newNode)) {
      final oldElement = oldNode as web.Element;
      final newElement = newNode as web.Element;
      if (!_reconcileElement(oldElement, newElement, patch)) {
        current.replaceChild(newNode, oldNode);
      }
    } else if (oldNode.nodeType != newNode.nodeType) {
      if (patch.holds(oldNode)) {
        patch.deferred = true;
        current.insertBefore(newNode, oldNode);
      } else {
        current.replaceChild(newNode, oldNode);
      }
    }
  }
  for (var i = currentNodes.length - 1; i >= freshNodes.length; i--) {
    if (patch.holds(currentNodes[i])) {
      patch.deferred = true;
      continue;
    }
    current.removeChild(currentNodes[i]);
  }
  for (var i = common; i < freshNodes.length; i++) {
    current.appendChild(freshNodes[i]);
  }
}

/// `package:web` DOM interfaces are erased at runtime. Never use `is
/// web.Element` to distinguish a Text node; use the browser node type first.
bool _isDomElement(web.Node node) => node.nodeType == web.Node.ELEMENT_NODE;

/// Applies a keyed child order to a real DOM parent.
///
/// Nodes are supplied by key so the function never guesses identity from
/// position. Existing nodes are moved by `appendChild`, while removed nodes
/// are detached first; this mirrors the pure [reconcileKeys] contract.
void applyKeyedDomOrder(
  web.Element parent,
  List<String> previous,
  List<String> next,
  Map<String, web.Node> nodesByKey,
) {
  final nextKeys = next.toSet();
  for (final key in previous) {
    if (nextKeys.contains(key)) continue;
    final node = nodesByKey[key];
    if (node != null && node.parentNode == parent) {
      parent.removeChild(node);
    }
  }
  for (final key in next) {
    final node = nodesByKey[key];
    if (node != null) parent.appendChild(node);
  }
}
