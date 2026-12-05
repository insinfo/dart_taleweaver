/// Browser lifecycle adapter for the accessibility DOM mirror.
library;

import 'package:web/web.dart' as web;

import '../print/dom_mirror_cache.dart';
import '../print/dom_mirror_host.dart' show domMirrorHostCss;
import '../state/state.dart';
import '../state/suggestions.dart';
import 'accessibility.dart';
import 'dom_mirror.dart';

/// Maintains a detached/hidden semantic subtree alongside the visual editor.
///
/// The mirror is intentionally driven from [State] and an optional field map;
/// it never reads layout geometry and can therefore be updated independently
/// from Canvas pagination or the contenteditable renderer.
class AccessibilityDomMirror {
  final web.HTMLElement host;
  final web.Document document;
  SuggestionView suggestionView;
  web.HTMLElement? _root;
  AccessibilityNode? _tree;
  NodeElMap? _map;
  State? _state;

  AccessibilityDomMirror({
    required this.host,
    required this.document,
    this.suggestionView = SuggestionView.suggesting,
  }) {
    // Match dom-mirror-host.ts: the mirror is a focusable, AT-visible editing
    // surface. The semantic subtree remains visually clipped, but must not be
    // aria-hidden or display:none so screen readers can review it.
    host.setAttribute('data-taleweaver-a11y-mirror', 'true');
    host.contentEditable = 'true';
    host.setAttribute('role', 'textbox');
    host.setAttribute('aria-multiline', 'true');
    host.tabIndex = 0;
    host.style.cssText = domMirrorHostCss;
  }

  web.Element? get root => _root;
  State? get state => _state;

  /// Move browser focus to the semantic mirror, as the TypeScript host does.
  void focus() => host.focus();

  void mount(State state, {Map<String, String>? resolvedFields}) {
    destroy();
    final tree = _project(state, resolvedFields);
    // The document-role root keeps its own attributes; its children are
    // reconciled incrementally (dom-mirror-cache.ts) so unchanged blocks keep
    // their DOM identity — the browser Selection / AT review cursor survive.
    final next = buildAccessibilityDomMirror(
      AccessibilityNode(
        role: tree.role,
        sourceBlockId: tree.sourceBlockId,
        name: tree.name,
        level: tree.level,
        listOrdered: tree.listOrdered,
        listOrdinal: tree.listOrdinal,
        text: tree.text,
        children: const [],
      ),
      document,
    ) as web.HTMLElement;
    _map = reconcileMirror(next, null, tree.children, null, document);
    host.appendChild(next);
    _root = next;
    _tree = tree;
    _state = state;
  }

  void reconcile(State state, {Map<String, String>? resolvedFields}) {
    final root = _root;
    final prior = _tree;
    if (root == null || prior == null) {
      mount(state, resolvedFields: resolvedFields);
      return;
    }
    final tree = _project(state, resolvedFields);
    _map = reconcileMirror(root, prior.children, tree.children, _map, document);
    _tree = tree;
    _state = state;
  }

  AccessibilityNode _project(State state, Map<String, String>? resolvedFields) {
    final tree = buildAccessibilityTree(state, suggestionView: suggestionView);
    return resolvedFields == null || resolvedFields.isEmpty
        ? tree
        : resolveAccessibilityFields(tree, resolvedFields);
  }

  void destroy() {
    final current = _root;
    if (current != null && current.parentNode == host) {
      host.removeChild(current);
    }
    _root = null;
    _tree = null;
    _map = null;
    _state = null;
  }
}
