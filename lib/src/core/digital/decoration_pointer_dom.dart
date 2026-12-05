/// Delegated DOM hover / click tracking over decorated content.
///
/// Port of `packages/digital/src/editor-digital/decoration-pointer.ts` (the
/// DOM adapter; `decoration_pointer.dart` keeps the VM-safe tracker).
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../decorations/decorations.dart';
import '../state/block_id.dart';
import 'decorate_dom.dart';
import 'decoration_pointer.dart' show DecorationPointerEventType;

/// A pointer event on decorated content, reported by `DigitalEditorHost`
/// through `DigitalEditorHostConfig.onDecorationPointer`.
class DecorationPointerDomEvent {
  final DecorationPointerEventType type;

  /// The live decoration (positions mapped to the current document); for a
  /// `leave` after the host removed it, its last-seen snapshot.
  final Decoration decoration;

  /// Viewport rect of the decoration's DOM fragment under the pointer (for
  /// `leave`, its last known fragment; for block decorations, the block).
  final web.DOMRect rect;

  /// Viewport rects of every DOM fragment of the decoration (multi-line /
  /// multi-block).
  final List<web.DOMRect> rects;

  /// The browser event that caused this report.
  final web.MouseEvent originalEvent;

  const DecorationPointerDomEvent({
    required this.type,
    required this.decoration,
    required this.rect,
    required this.rects,
    required this.originalEvent,
  });

  String get decorationId => decoration.id;
}

typedef DecorationPointerDomCallback = void Function(
    DecorationPointerDomEvent event);

class _Hovered {
  web.HTMLElement el;
  final Decoration decoration;
  _Hovered(this.el, this.decoration);
}

bool _isElement(web.Node? node) =>
    node != null && node.nodeType == web.Node.ELEMENT_NODE;

/// Delegated hover / click tracking over decorated DOM. The decorations under
/// the pointer are every `data-tw-deco` wrapper / widget and every
/// `data-tw-block-deco` block (the target's block and its ancestor blocks,
/// e.g. a flagged table cell) between the event target and the container —
/// so overlapping decorations all report.
class DomDecorationPointer {
  final web.HTMLElement container;
  final DecorationSet Function() _current;
  final DecorationPointerDomCallback _emit;
  final web.HTMLElement? Function(BlockId blockId) _blockElement;

  Map<String, _Hovered> _hovered = {};
  late final JSFunction _onMove;
  late final JSFunction _onLeave;
  late final JSFunction _onClick;

  DomDecorationPointer(
    this.container,
    this._current,
    this._emit,
    this._blockElement,
  ) {
    _onMove = ((web.Event e) {
      final mouse = e as web.MouseEvent;
      _update(_idsUnder(mouse.target), mouse);
    }).toJS;
    _onLeave = ((web.Event e) {
      _update(const {}, e as web.MouseEvent);
    }).toJS;
    _onClick = ((web.Event e) {
      final mouse = e as web.MouseEvent;
      for (final entry in _idsUnder(mouse.target).entries) {
        final decoration = _lookup(entry.key, entry.value);
        if (decoration != null) {
          _emitFor(DecorationPointerEventType.click, entry.key, entry.value,
              decoration, mouse);
        }
      }
    }).toJS;
    container.addEventListener('mouseover', _onMove);
    container.addEventListener('mouseleave', _onLeave);
    container.addEventListener('click', _onClick);
  }

  /// Currently hovered decoration ids.
  Set<String> get hoveredIds => Set.unmodifiable(_hovered.keys);

  Map<String, web.HTMLElement> _idsUnder(web.EventTarget? target) {
    final out = <String, web.HTMLElement>{};
    web.Element? el;
    if (target != null && (target as JSObject).isA<web.Node>()) {
      final node = target as web.Node;
      el = _isElement(node) ? node as web.Element : node.parentElement;
    }
    while (el != null && !el.isSameNode(container)) {
      final id = el.getAttribute(decoIdAttr);
      if (id != null && !out.containsKey(id)) {
        out[id] = el as web.HTMLElement;
      }
      final blockIds = el.getAttribute(blockDecoAttr);
      if (blockIds != null) {
        for (final b in blockIds.split(' ')) {
          if (b.isNotEmpty && !out.containsKey(b)) {
            out[b] = el as web.HTMLElement;
          }
        }
      }
      el = el.parentElement;
    }
    return out;
  }

  /// The live decoration [id], found through the block [el] sits in
  /// (O(decorations in that block)). Falls back to a scan of the whole set
  /// only when [el] is no longer in the document.
  Decoration? _lookup(String id, web.Element el) {
    final set = _current();
    Decoration? scan() {
      for (final d in set.decorations) {
        if (d.id == id) return d;
      }
      return null;
    }

    web.Element? block = container.contains(el) ? el : null;
    while (block != null &&
        !block.isSameNode(container) &&
        !block.hasAttribute('data-block-id')) {
      block = block.parentElement;
    }
    if (block == null || block.isSameNode(container)) return scan();
    final rawId = block.getAttribute('data-block-id');
    if (rawId == null) return scan();
    final b = set.forBlock(BlockId(rawId));
    for (final s in b.inline) {
      if (s.decoration.id == id) return s.decoration;
    }
    for (final w in b.widgets) {
      if (w.id == id) return w;
    }
    for (final k in b.block) {
      if (k.id == id) return k;
    }
    // A block decoration of an ANCESTOR block.
    final parent = block.parentElement;
    return parent != null ? _lookup(id, parent) : null;
  }

  List<web.DOMRect> _rectsOf(String id, web.HTMLElement fallback) {
    final out = <web.DOMRect>[];
    final nodes = container.querySelectorAll('[$decoIdAttr]');
    for (var i = 0; i < nodes.length; i++) {
      final el = nodes.item(i)! as web.Element;
      if (el.getAttribute(decoIdAttr) != id) continue;
      final rects = el.getClientRects();
      for (var r = 0; r < rects.length; r++) {
        out.add(rects.item(r)!);
      }
    }
    return out.isNotEmpty ? out : [fallback.getBoundingClientRect()];
  }

  /// The block id an element (possibly detached by a re-render) was drawn in.
  BlockId? _blockIdOf(web.Element el) {
    final id = el.closest('[data-block-id]')?.getAttribute('data-block-id');
    return id != null ? BlockId(id) : null;
  }

  /// The element to measure: [el] while it is still in the document, else the
  /// current fragment of the same decoration inside its (re-rendered) block.
  web.HTMLElement _live(String id, web.HTMLElement el) {
    if (container.contains(el)) return el;
    final blockId = _blockIdOf(el);
    final block = blockId != null ? _blockElement(blockId) : null;
    if (block == null) return el;
    if ((block.getAttribute(blockDecoAttr) ?? '').split(' ').contains(id)) {
      return block;
    }
    final nodes = block.querySelectorAll('[$decoIdAttr]');
    for (var i = 0; i < nodes.length; i++) {
      final c = nodes.item(i)! as web.Element;
      if (c.getAttribute(decoIdAttr) == id) return c as web.HTMLElement;
    }
    return el;
  }

  void _emitFor(
    DecorationPointerEventType type,
    String id,
    web.HTMLElement el,
    Decoration decoration,
    web.MouseEvent e,
  ) {
    final target = _live(id, el);
    _emit(DecorationPointerDomEvent(
      type: type,
      decoration: decoration,
      rect: target.getBoundingClientRect(),
      rects: _rectsOf(id, target),
      originalEvent: e,
    ));
  }

  void _update(Map<String, web.HTMLElement> under, web.MouseEvent e) {
    final next = <String, _Hovered>{};
    for (final entry in under.entries) {
      final decoration = _lookup(entry.key, entry.value);
      if (decoration != null) {
        next[entry.key] = _Hovered(entry.value, decoration);
      }
    }
    for (final entry in _hovered.entries) {
      if (!next.containsKey(entry.key)) {
        _emitFor(DecorationPointerEventType.leave, entry.key, entry.value.el,
            entry.value.decoration, e);
      }
    }
    for (final entry in next.entries) {
      if (!_hovered.containsKey(entry.key)) {
        _emitFor(DecorationPointerEventType.enter, entry.key, entry.value.el,
            entry.value.decoration, e);
      }
    }
    _hovered = next;
  }

  /// Drops hover state for decorations that no longer exist (the host
  /// replaced the set, or an edit deleted their range): each reports `leave`
  /// with its last-seen snapshot.
  void sync() {
    if (_hovered.isEmpty) return;
    final e = web.MouseEvent('mouseleave');
    for (final id in _hovered.keys.toList()) {
      final h = _hovered[id]!;
      final el = _live(id, h.el);
      if (_lookup(id, el) == null) {
        _hovered.remove(id);
        _emitFor(DecorationPointerEventType.leave, id, el, h.decoration, e);
      } else {
        h.el = el; // re-anchor on the re-rendered element
      }
    }
  }

  void destroy() {
    container.removeEventListener('mouseover', _onMove);
    container.removeEventListener('mouseleave', _onLeave);
    container.removeEventListener('click', _onClick);
    _hovered = {};
  }
}
