/// Browser-backed selection bridge for a rendered Taleweaver document.
///
/// The model keeps UTF-16 offsets on leaf blocks, while the browser exposes
/// node/child-index points.  This adapter is deliberately separate from the
/// serializable helpers in `selection_bridge.dart`: hosts that do not use the
/// DOM can keep using those helpers without importing browser APIs.
library;

import 'package:web/web.dart' as web;

import '../cursor/cursor_ops.dart';
import '../state/block_compare.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/inline_content.dart';
import '../state/span_iteration.dart';
import '../state/state.dart';
import 'decorate_dom.dart';
import 'selection_bridge.dart';

typedef BlockElementLookup = web.HTMLElement? Function(BlockId blockId);
typedef StateLookup = State? Function();

/// Converts DOM selections inside [root] to Taleweaver positions and back.
///
/// Inline embeds count as one document unit regardless of the text used to
/// paint their label. Generated list markers, decoration widgets, `.tw-break-mark`
/// (`data-tw-generated`), and empty-line `<br>` fillers are deliberately
/// zero-width in the model. Object blocks (`image`, `horizontal-line`, `table`,
/// `table-of-contents`) map to/from `(blockId, 0)` outer element boundaries.
class BrowserSelectionBridge {
  final web.HTMLElement root;
  final web.Window window;
  final BlockElementLookup? _blockElementLookup;
  final StateLookup? _stateOf;

  BrowserSelectionBridge(
    this.root, {
    web.Window? window,
    BlockElementLookup? blockElementLookup,
    StateLookup? stateOf,
  })  : window = window ?? web.window,
        _blockElementLookup = blockElementLookup,
        _stateOf = stateOf;

  Position? domToPosition(
    web.Node node,
    int nodeOffset, {
    RangeEdge edge = RangeEdge.start,
  }) {
    final document = _stateOf?.call();
    final raw = _rawDomToPosition(node, nodeOffset, edge, document);
    if (raw == null || document == null) return raw;
    return normalizeSelectionPosition(document, raw);
  }

  Position? _rawDomToPosition(
    web.Node node,
    int nodeOffset,
    RangeEdge edge,
    State? document,
  ) {
    final block = _enclosingBlock(node);
    if (block == null || !root.contains(block)) return null;
    final rawId = block.getAttribute('data-block-id');
    if (rawId == null || rawId.isEmpty) return null;
    final blockId = BlockId(rawId);

    // Non-text block (object block or container): map object blocks to
    // `(blockId, 0)` and container gaps to the adjacent stop in `edge`.
    if (document != null &&
        resolveBlock(document, blockId)?.block.inlineContent == null) {
      if (node.isSameNode(block)) {
        return _boundaryStop(document, root, block, nodeOffset, edge);
      }
      var child = node;
      while (child.parentNode != null && !child.parentNode!.isSameNode(block)) {
        child = child.parentNode!;
      }
      final index = _indexOfChild(block, child);
      if (index < 0) {
        return _boundaryStop(document, root, block, 0, edge);
      }
      return _boundaryStop(
        document,
        root,
        block,
        edge == RangeEdge.start ? index : index + 1,
        edge,
      );
    }

    // Click inside a generated break mark (`.tw-break-mark` / `data-tw-generated`):
    // drawn at `(blockId, len)` and is never a caret stop.
    if (_breakMarkOf(node, block) != null) {
      return Position(blockId: blockId, offset: _measure(block));
    }

    final offset = _accumulateToNode(block, node, nodeOffset);
    if (offset == null) return null;
    return Position(blockId: blockId, offset: offset);
  }

  Selection? readDomSelection() {
    final selection = window.getSelection();
    final anchorNode = selection?.anchorNode;
    final focusNode = selection?.focusNode;
    if (anchorNode == null || focusNode == null) return null;
    if (!root.contains(anchorNode) || !root.contains(focusNode)) return null;

    var anchorIsStart = true;
    if (selection!.rangeCount > 0) {
      final range = selection.getRangeAt(0);
      anchorIsStart = range.startContainer.isSameNode(anchorNode) &&
          range.startOffset == selection.anchorOffset;
    }

    final anchor = domToPosition(
      anchorNode,
      selection.anchorOffset,
      edge: anchorIsStart ? RangeEdge.start : RangeEdge.end,
    );
    final focus = domToPosition(
      focusNode,
      selection.focusOffset,
      edge: anchorIsStart ? RangeEdge.end : RangeEdge.start,
    );
    if (anchor == null || focus == null) return null;
    return Selection(anchor: anchor, focus: focus);
  }

  /// The text [block]'s DOM currently shows, in model offset space (generated
  /// markers, widgets, ¶ glyphs and empty-line fillers are zero-width), or
  /// null when it holds an inline embed (whose model unit has no text). Used
  /// to read back a native edit the browser made outside `beforeinput`
  /// (spellcheck / autocorrect, a non-cancelable input).
  String? blockText(web.HTMLElement block) {
    final out = StringBuffer();
    var readable = true;
    void visit(web.Node node) {
      if (!readable || _isGeneratedNode(node)) return;
      if (node.nodeType == web.Node.TEXT_NODE) {
        out.write(node.nodeValue ?? '');
        return;
      }
      if (_isInlineEmbed(node)) {
        readable = false;
        return;
      }
      for (var i = 0; i < node.childNodes.length; i++) {
        final child = node.childNodes.item(i);
        if (child != null) visit(child);
      }
    }

    for (var i = 0; i < block.childNodes.length; i++) {
      final child = block.childNodes.item(i);
      if (child != null) visit(child);
    }
    return readable ? out.toString() : null;
  }

  /// The DOM selection's collapsed caret as an offset into [block]'s current
  /// DOM text (see [blockText]) — not clamped to the model, so it is
  /// meaningful right after a native edit — or null when the selection is
  /// not a caret inside [block].
  int? domCaretOffsetIn(web.HTMLElement block) {
    final selection = window.getSelection();
    final focus = selection?.focusNode;
    if (selection == null || focus == null || !selection.isCollapsed) {
      return null;
    }
    if (!block.contains(focus)) return null;
    return _accumulateToNode(block, focus, selection.focusOffset);
  }

  /// Returns the DOM point where [position] renders, or `null` if its block
  /// element is not mounted.
  ({web.Node node, int offset})? pointAt(Position position) {
    final block = _findBlock(position.blockId);
    if (block == null) return null;
    return _locateOffset(block, position.offset);
  }

  /// Restores [selection] through the browser's directional selection API.
  ///
  /// It is intentionally a no-op during transient structural reconciliations
  /// when one of the referenced block elements is not mounted yet.
  void positionToDom(Selection selection) {
    final anchorBlock = _findBlock(selection.anchor.blockId);
    final focusBlock = _findBlock(selection.focus.blockId);
    if (anchorBlock == null || focusBlock == null) return;

    final document = _stateOf?.call();
    final collapsed = positionsEqual(selection.anchor, selection.focus);
    final anchorIsStart = document == null ||
        collapsed ||
        comparePositions(document, selection.anchor, selection.focus) <= 0;

    ({web.Node node, int offset}) pointFor(
      web.HTMLElement el,
      Position pos,
      bool isStart,
    ) {
      if (document != null && !collapsed) {
        final parent = el.parentNode;
        if (parent != null) {
          final index = _indexOfChild(parent, el);
          if (index >= 0) {
            final boundary = objectBlockBoundaryOffset(
              document,
              pos,
              index,
              isCollapsed: false,
              isStart: isStart,
            );
            if (boundary.isObjectBoundary && boundary.childOffset != null) {
              return (node: parent, offset: boundary.childOffset!);
            }
          }
        }
      }
      return _locateOffset(el, pos.offset);
    }

    final anchor = pointFor(anchorBlock, selection.anchor, anchorIsStart);
    final focus = pointFor(focusBlock, selection.focus, !anchorIsStart);
    final domSelection = window.getSelection();
    if (domSelection == null) return;
    domSelection.setBaseAndExtent(
      anchor.node,
      anchor.offset,
      focus.node,
      focus.offset,
    );
  }

  /// After-slot normalization: when the DOM selection is a collapsed caret
  /// inside generated content (`data-tw-generated` / `.tw-break-mark`) or
  /// right after one, moves it to where [position] renders (normalized past
  /// leading markers). No-op otherwise.
  void normalizeCaret(Position position) {
    final sel = window.getSelection();
    if (sel == null || !sel.isCollapsed) return;
    final focusNode = sel.focusNode;
    if (focusNode == null || !root.contains(focusNode)) return;
    if (!_inGeneratedSlot(focusNode, sel.focusOffset)) return;
    final document = _stateOf?.call();
    final normalized =
        document != null ? caretAfterMarkers(document, position) : position;
    final target = pointAt(normalized);
    if (target != null &&
        (!target.node.isSameNode(focusNode) ||
            target.offset != sel.focusOffset)) {
      sel.collapse(target.node, target.offset);
    }
  }

  web.HTMLElement? _findBlock(BlockId id) {
    final lookedUp = _blockElementLookup?.call(id);
    if (lookedUp != null) return lookedUp;
    if (root.getAttribute('data-block-id') == id.value) return root;
    final candidates = root.querySelectorAll('[data-block-id]');
    for (var index = 0; index < candidates.length; index++) {
      final candidate = candidates.item(index);
      // `package:web` interop types are erased at runtime; querySelectorAll
      // guarantees elements, so use the DOM guarantee rather than `is`.
      if (candidate != null) {
        final element = candidate as web.HTMLElement;
        if (element.getAttribute('data-block-id') == id.value) {
          return element;
        }
      }
    }
    return null;
  }
}

web.HTMLElement? _enclosingBlock(web.Node node) {
  web.Node? current =
      node.nodeType == web.Node.TEXT_NODE ? node.parentNode : node;
  while (current != null) {
    final element = _asElement(current);
    if (element != null && element.hasAttribute('data-block-id')) {
      return element as web.HTMLElement;
    }
    current = current.parentNode;
  }
  return null;
}

web.Element? _asElement(web.Node node) =>
    node.nodeType == web.Node.ELEMENT_NODE ? node as web.Element : null;

bool _isInlineEmbed(web.Node node) =>
    _asElement(node)?.hasAttribute('data-inline-embed') ?? false;

bool _isWidget(web.Node? node) =>
    node != null && (_asElement(node)?.hasAttribute(widgetAttr) ?? false);

bool _isGeneratedElement(web.Element element) =>
    element.hasAttribute('data-tw-marker') ||
    element.hasAttribute(widgetAttr) ||
    element.hasAttribute(generatedAttr) ||
    element.classList.contains('tw-break-mark');

bool _isGeneratedNode(web.Node node) {
  final el = _asElement(node);
  return el != null && _isGeneratedElement(el);
}

bool _isEmptyLineFiller(web.Node node) =>
    _asElement(node)?.localName == 'br' &&
    (_asElement(node)?.hasAttribute('data-tw-empty-line') ?? false);

web.Element? _breakMarkOf(web.Node node, web.HTMLElement block) {
  web.Node? cur = node;
  while (cur != null && !cur.isSameNode(block)) {
    final el = _asElement(cur);
    if (el != null &&
        (el.hasAttribute(generatedAttr) ||
            el.classList.contains('tw-break-mark'))) {
      return el;
    }
    cur = cur.parentNode;
  }
  return null;
}

bool _inGeneratedSlot(web.Node node, int offset) {
  web.Node? cur = node;
  while (cur != null) {
    final el = _asElement(cur);
    if (el != null &&
        (el.hasAttribute(generatedAttr) ||
            el.classList.contains('tw-break-mark'))) {
      return true;
    }
    cur = cur.parentNode;
  }
  if (_asElement(node) == null || offset <= 0) return false;
  final prev = node.childNodes.item(offset - 1);
  if (prev == null) return false;
  final prevEl = _asElement(prev);
  return prevEl != null &&
      (prevEl.hasAttribute(generatedAttr) ||
          prevEl.classList.contains('tw-break-mark'));
}

int _indexOfChild(web.Node parent, web.Node child) {
  final kids = parent.childNodes;
  for (var i = 0; i < kids.length; i++) {
    final item = kids.item(i);
    if (item != null && item.isSameNode(child)) return i;
  }
  return -1;
}

int _textLength(web.Node node) => node.textContent?.length ?? 0;

int _measure(web.Node node) {
  if (node.nodeType == web.Node.TEXT_NODE) return _textLength(node);
  if (_isInlineEmbed(node)) return 1;
  if (_isGeneratedNode(node)) return 0;
  var result = 0;
  for (var index = 0; index < node.childNodes.length; index++) {
    final child = node.childNodes.item(index);
    if (child != null) result += _measure(child);
  }
  return result;
}

int? _accumulateToNode(
    web.HTMLElement block, web.Node target, int targetOffset) {
  var accumulated = 0;
  int? found;

  void visit(web.Node node) {
    if (found != null || _isGeneratedNode(node)) return;
    if (node.isSameNode(target)) {
      if (node.nodeType == web.Node.TEXT_NODE) {
        found = accumulated + targetOffset.clamp(0, _textLength(node));
      } else if (_isInlineEmbed(node)) {
        found = accumulated + targetOffset.clamp(0, 1);
      } else {
        var local = 0;
        final childLimit = targetOffset.clamp(0, node.childNodes.length);
        for (var index = 0; index < childLimit; index++) {
          final child = node.childNodes.item(index);
          if (child != null) local += _measure(child);
        }
        found = accumulated + local;
      }
      return;
    }
    if (node.nodeType == web.Node.TEXT_NODE) {
      accumulated += _textLength(node);
      return;
    }
    if (_isInlineEmbed(node)) {
      accumulated++;
      return;
    }
    for (var index = 0; index < node.childNodes.length; index++) {
      final child = node.childNodes.item(index);
      if (child != null) visit(child);
    }
  }

  visit(block);
  return found;
}

({web.Node node, int offset})? _pastLeadingWidgets(web.Node node) {
  var cur = node;
  while (cur.nextSibling == null &&
      cur.parentNode != null &&
      (_asElement(cur.parentNode!)?.hasAttribute(decoIdAttr) ?? false)) {
    cur = cur.parentNode!;
  }
  web.Node? last;
  for (var sib = cur.nextSibling;
      _isWidget(sib) && _asElement(sib!)?.getAttribute(widgetAttr) == '-1';
      sib = sib.nextSibling) {
    last = sib;
  }
  final parent = cur.parentNode;
  if (last == null || parent == null) return null;
  final idx = _indexOfChild(parent, last);
  if (idx < 0) return null;
  return (node: parent, offset: idx + 1);
}

({web.Node node, int offset})? _beforeTrailingWidgets(web.Node node) {
  var cur = node;
  while (cur.previousSibling == null &&
      cur.parentNode != null &&
      (_asElement(cur.parentNode!)?.hasAttribute(decoIdAttr) ?? false)) {
    cur = cur.parentNode!;
  }
  web.Node? first;
  for (var sib = cur.previousSibling;
      _isWidget(sib) && _asElement(sib!)?.getAttribute(widgetAttr) != '-1';
      sib = sib.previousSibling) {
    first = sib;
  }
  final parent = cur.parentNode;
  if (first == null || parent == null) return null;
  final idx = _indexOfChild(parent, first);
  if (idx < 0) return null;
  return (node: parent, offset: idx);
}

({web.Node node, int offset}) _locateOffset(
    web.HTMLElement block, int requestedOffset) {
  var remaining = requestedOffset < 0 ? 0 : requestedOffset;
  ({web.Node node, int offset})? result;

  bool visit(web.Node node, web.Node parent, int indexInParent) {
    if (result != null || _isGeneratedNode(node)) return result != null;
    if (node.nodeType == web.Node.TEXT_NODE) {
      final length = _textLength(node);
      if (remaining <= length) {
        result = (remaining == length && remaining > 0
                ? _pastLeadingWidgets(node)
                : null) ??
            (remaining == 0 ? _beforeTrailingWidgets(node) : null) ??
            (node: node, offset: remaining);
        return true;
      }
      remaining -= length;
      return false;
    }
    if (_isInlineEmbed(node)) {
      if (remaining == 0) {
        result = _beforeTrailingWidgets(node) ??
            (node: parent, offset: indexInParent);
        return true;
      }
      if (remaining == 1) {
        result = _pastLeadingWidgets(node) ??
            (node: parent, offset: indexInParent + 1);
        return true;
      }
      remaining--;
      return false;
    }
    for (var index = 0; index < node.childNodes.length; index++) {
      final child = node.childNodes.item(index);
      if (child != null && visit(child, node, index)) return true;
    }
    return false;
  }

  for (var index = 0; index < block.childNodes.length; index++) {
    final child = block.childNodes.item(index);
    if (child != null && visit(child, block, index)) break;
  }
  if (result != null) return result!;

  final contentChildren = <web.Node>[];
  for (var index = 0; index < block.childNodes.length; index++) {
    final child = block.childNodes.item(index);
    if (child != null && !_isGeneratedNode(child)) contentChildren.add(child);
  }
  if (contentChildren.length == 1 &&
      _isEmptyLineFiller(contentChildren.first)) {
    var lead = 0;
    for (var kid = block.firstChild; kid != null; kid = kid.nextSibling) {
      if (!(_isWidget(kid) &&
          _asElement(kid)?.getAttribute(widgetAttr) == '-1')) {
        break;
      }
      lead++;
    }
    return (node: block, offset: lead);
  }
  return (node: block, offset: block.childNodes.length);
}

Position? _stopIn(State document, web.Node node, RangeEdge edge) {
  final el = _asElement(node);
  if (el == null || _isGeneratedElement(el)) return null;
  final raw = el.getAttribute('data-block-id');
  final block = raw == null || raw.isEmpty
      ? null
      : resolveBlock(document, BlockId(raw))?.block;
  if (block != null && block.inlineContent != null) {
    return Position(
      blockId: block.id,
      offset: edge == RangeEdge.start
          ? 0
          : inlineContentLength(block.inlineContent!),
    );
  }
  if (block != null && isObjectBlock(block)) {
    return Position(blockId: block.id, offset: 0);
  }
  final kids = <web.Node>[];
  for (var i = 0; i < el.childNodes.length; i++) {
    final kid = el.childNodes.item(i);
    if (kid != null) kids.add(kid);
  }
  final ordered = edge == RangeEdge.end ? kids.reversed : kids;
  for (final kid in ordered) {
    final p = _stopIn(document, kid, edge);
    if (p != null) return p;
  }
  return null;
}

Position? _boundaryStop(
  State document,
  web.HTMLElement root,
  web.HTMLElement el,
  int index,
  RangeEdge edge,
) {
  final raw = el.getAttribute('data-block-id');
  final block = raw == null || raw.isEmpty
      ? null
      : resolveBlock(document, BlockId(raw))?.block;
  if (block != null && isObjectBlock(block)) {
    return Position(blockId: block.id, offset: 0);
  }
  final kids = el.childNodes;
  if (edge == RangeEdge.start) {
    for (var i = index; i < kids.length; i++) {
      final kid = kids.item(i);
      final p = kid == null ? null : _stopIn(document, kid, edge);
      if (p != null) return p;
    }
  } else {
    final startIdx = (index < kids.length ? index : kids.length) - 1;
    for (var i = startIdx; i >= 0; i--) {
      final kid = kids.item(i);
      final p = kid == null ? null : _stopIn(document, kid, edge);
      if (p != null) return p;
    }
  }
  final parent = el.parentNode;
  if (el.isSameNode(root) ||
      parent == null ||
      _asElement(parent) == null ||
      !root.contains(parent)) {
    return null;
  }
  final at = _indexOfChild(parent, el);
  if (at < 0) return null;
  return _boundaryStop(
    document,
    root,
    parent as web.HTMLElement,
    edge == RangeEdge.start ? at + 1 : at,
    edge,
  );
}
