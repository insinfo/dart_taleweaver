/// Pure-Dart delegated pointer tracking (enter / leave / click) over decorated
/// DOM attribute stacks (VM-safe).
///
/// Port of `packages/digital/src/editor-digital/decoration-pointer.ts`.
library;

import '../decorations/decorations.dart';
import '../state/block_id.dart';
import 'decorate_dom.dart';

/// Pointer interaction kind emitted by [DecorationPointerTracker].
enum DecorationPointerEventType {
  enter,
  leave,
  click,
}

/// One ancestor element in the pointer target stack (innermost to outermost,
/// stopping before the editor container).
class DecorationTargetNode {
  /// Value of `data-tw-deco`, if this node is a decoration wrapper or widget.
  final String? decoId;

  /// Decoration IDs listed in `data-tw-block-deco`, if this node is a decorated
  /// block element.
  final List<String> blockDecoIds;

  /// Block ID from `data-block-id`, if this node is a block element.
  final BlockId? blockId;

  const DecorationTargetNode({
    this.decoId,
    this.blockDecoIds = const [],
    this.blockId,
  });

  /// Parses decoration and block attributes from an element's attribute map.
  factory DecorationTargetNode.fromAttributes(Map<String, String> attributes) {
    final rawDeco = attributes[decoIdAttr];
    final decoId = (rawDeco != null && rawDeco.isNotEmpty) ? rawDeco : null;

    final rawBlockDecos = attributes[blockDecoAttr];
    final blockDecoIds = (rawBlockDecos != null && rawBlockDecos.isNotEmpty)
        ? rawBlockDecos
            .split(' ')
            .where((id) => id.isNotEmpty)
            .toList(growable: false)
        : const <String>[];

    final rawBlockId = attributes['data-block-id'];
    final blockId = (rawBlockId != null && rawBlockId.isNotEmpty)
        ? BlockId(rawBlockId)
        : null;

    return DecorationTargetNode(
      decoId: decoId,
      blockDecoIds: blockDecoIds,
      blockId: blockId,
    );
  }
}

/// Pointer event emitted for a live (or just-left) [Decoration].
class DecorationPointerEvent {
  final DecorationPointerEventType type;

  /// The live decoration (or the last-seen decoration for `leave` after removal).
  final Decoration decoration;

  /// The block ID where the decoration fragment was located, if known.
  final BlockId? blockId;

  const DecorationPointerEvent({
    required this.type,
    required this.decoration,
    this.blockId,
  });

  String get decorationId => decoration.id;
}

typedef DecorationPointerCallback = void Function(DecorationPointerEvent event);

class _HoveredEntry {
  Decoration decoration;
  BlockId? blockId;

  _HoveredEntry({required this.decoration, required this.blockId});
}

/// Pure-Dart hover and click tracker over decorated target stacks.
///
/// Tracks hovered decoration IDs from innermost-to-outermost
/// [DecorationTargetNode] stacks and deterministically dispatches `enter`,
/// `leave`, and `click` callbacks.
class DecorationPointerTracker {
  final DecorationSet Function() _currentDecorations;
  final DecorationPointerCallback _onEvent;
  final Map<String, _HoveredEntry> _hovered = <String, _HoveredEntry>{};

  DecorationPointerTracker({
    required DecorationSet Function() currentDecorations,
    required DecorationPointerCallback onEvent,
  })  : _currentDecorations = currentDecorations,
        _onEvent = onEvent;

  /// Currently hovered decoration IDs.
  Set<String> get hoveredIds => Set<String>.unmodifiable(_hovered.keys);

  /// Processes a pointer move / mouseover over [targetStack] (ordered from
  /// innermost target node up to the outermost node inside the container).
  void handleMove(List<DecorationTargetNode> targetStack) {
    final under = _idsUnder(targetStack);
    final next = <String, _HoveredEntry>{};
    for (final entry in under.entries) {
      final decoration = _lookup(entry.key, entry.value);
      if (decoration != null) {
        next[entry.key] = _HoveredEntry(
          decoration: decoration,
          blockId: entry.value,
        );
      }
    }

    for (final entry in _hovered.entries) {
      if (!next.containsKey(entry.key)) {
        _onEvent(DecorationPointerEvent(
          type: DecorationPointerEventType.leave,
          decoration: entry.value.decoration,
          blockId: entry.value.blockId,
        ));
      }
    }

    for (final entry in next.entries) {
      if (!_hovered.containsKey(entry.key)) {
        _onEvent(DecorationPointerEvent(
          type: DecorationPointerEventType.enter,
          decoration: entry.value.decoration,
          blockId: entry.value.blockId,
        ));
      }
    }

    _hovered
      ..clear()
      ..addAll(next);
  }

  /// Processes a pointer leaving the editor container: emits `leave` for all
  /// currently hovered decorations.
  void handleLeave() {
    if (_hovered.isEmpty) return;
    handleMove(const []);
  }

  /// Processes a pointer click over [targetStack]: emits `click` for every live
  /// decoration under the pointer.
  void handleClick(List<DecorationTargetNode> targetStack) {
    final under = _idsUnder(targetStack);
    for (final entry in under.entries) {
      final decoration = _lookup(entry.key, entry.value);
      if (decoration != null) {
        _onEvent(DecorationPointerEvent(
          type: DecorationPointerEventType.click,
          decoration: decoration,
          blockId: entry.value,
        ));
      }
    }
  }

  /// Synchronizes hover state after a document edit or decoration replacement.
  ///
  /// Decorations that no longer exist emit `leave` with their last-seen
  /// [Decoration] and are dropped; surviving decorations refresh their live
  /// edit-mapped [Decoration] reference.
  void sync() {
    if (_hovered.isEmpty) return;
    final toRemove = <String>[];
    for (final entry in _hovered.entries) {
      final live = _lookup(entry.key, entry.value.blockId);
      if (live == null) {
        toRemove.add(entry.key);
      } else {
        entry.value.decoration = live;
      }
    }
    for (final id in toRemove) {
      final removed = _hovered.remove(id);
      if (removed != null) {
        _onEvent(DecorationPointerEvent(
          type: DecorationPointerEventType.leave,
          decoration: removed.decoration,
          blockId: removed.blockId,
        ));
      }
    }
  }

  /// Clears tracked hover state without emitting events.
  void dispose() {
    _hovered.clear();
  }

  Map<String, BlockId?> _idsUnder(List<DecorationTargetNode> targetStack) {
    final out = <String, BlockId?>{};
    // Precompute nearest blockId at or above each index in targetStack.
    final nearestBlock = List<BlockId?>.filled(targetStack.length, null);
    BlockId? currentBlock;
    for (var i = targetStack.length - 1; i >= 0; i--) {
      if (targetStack[i].blockId != null) {
        currentBlock = targetStack[i].blockId;
      }
      nearestBlock[i] = currentBlock;
    }
    // Walk innermost to outermost so nearer blockIds win.
    BlockId? innerBlock;
    for (var i = 0; i < targetStack.length; i++) {
      final node = targetStack[i];
      if (node.blockId != null) innerBlock = node.blockId;
      final effectiveBlock = node.blockId ?? innerBlock ?? nearestBlock[i];
      final decoId = node.decoId;
      if (decoId != null && decoId.isNotEmpty && !out.containsKey(decoId)) {
        out[decoId] = effectiveBlock;
      }
      for (final b in node.blockDecoIds) {
        if (b.isNotEmpty && !out.containsKey(b)) {
          out[b] = effectiveBlock;
        }
      }
    }
    return out;
  }

  Decoration? _lookup(String id, BlockId? blockId) {
    final set = _currentDecorations();
    if (blockId != null) {
      final blockDecos = set.forBlock(blockId);
      for (final seg in blockDecos.inline) {
        if (seg.decoration.id == id) return seg.decoration;
      }
      for (final widget in blockDecos.widgets) {
        if (widget.id == id) return widget;
      }
      for (final block in blockDecos.block) {
        if (block.id == id) return block;
      }
    }
    for (final d in set.decorations) {
      if (d.id == id) return d;
    }
    return null;
  }
}
