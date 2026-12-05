/// Pure-Dart keyboard navigation intent resolver for the print backend.
///
/// Maps keyboard navigation events (`ArrowLeft`, `ArrowRight`, `ArrowUp`,
/// `ArrowDown`, `Home`, `End`, `PageUp`, `PageDown`) onto geometry-free
/// [EditorAction]s using the laid-out [PageBox]es, preserving sticky `targetX`,
/// `shiftKey` selection extension, `modKey` word/document jumps, and
/// object-block stepping.
///
/// Port of `packages/print/src/nav/nav-intent.ts`.
library;

import '../../components/component_registry.dart';
import '../../cursor/cursor_ops.dart';
import '../../cursor/object_range.dart';
import '../../cursor/object_selection.dart';
import '../../cursor/selection.dart';
import '../../editor/editor.dart';
import '../../editor/editor_action.dart';
import '../../state/block_compare.dart';
import '../../state/block_position.dart';
import '../../state/inline_content.dart';
import '../../state/state.dart';
import '../cursor/hit_test.dart';
import '../cursor/line_navigation.dart';
import '../cursor/visual_motion.dart';
import '../layout/layout_box.dart';
import '../layout/page_box.dart';

/// Platform-agnostic keyboard event for print navigation resolution.
class NavKeyEvent {
  final String key;
  final bool shiftKey;
  final bool modKey;
  final bool altKey;

  const NavKeyEvent({
    required this.key,
    this.shiftKey = false,
    this.modKey = false,
    this.altKey = false,
  });
}

/// Resolve a keyboard navigation [event] against [editor] and [pages] into a
/// geometry-free [EditorAction], or `null` if the key is unhandled or a no-op.
EditorAction? resolveNavIntent(
  NavKeyEvent event,
  Editor editor,
  List<PageBox> pages, {
  ComponentRegistry? registry,
}) {
  final reg = registry ?? editor.config.componentRegistry;

  switch (event.key) {
    case 'ArrowLeft':
      if (event.modKey || event.altKey) {
        return event.shiftKey
            ? const ExpandWordAction('backward')
            : const MoveWordAction('backward');
      }
      return event.shiftKey
          ? _resolveExpandHorizontal(editor, pages, 'backward')
          : _resolveMoveHorizontal(editor, pages, 'backward', reg);

    case 'ArrowRight':
      if (event.modKey || event.altKey) {
        return event.shiftKey
            ? const ExpandWordAction('forward')
            : const MoveWordAction('forward');
      }
      return event.shiftKey
          ? _resolveExpandHorizontal(editor, pages, 'forward')
          : _resolveMoveHorizontal(editor, pages, 'forward', reg);

    case 'ArrowUp':
      if (event.modKey) {
        return event.shiftKey
            ? const ExpandDocumentBoundaryAction('start')
            : const MoveDocumentBoundaryAction('start');
      }
      return event.shiftKey
          ? _resolveExpandLine(editor, pages, 'up')
          : _resolveMoveLine(editor, pages, 'up', reg);

    case 'ArrowDown':
      if (event.modKey) {
        return event.shiftKey
            ? const ExpandDocumentBoundaryAction('end')
            : const MoveDocumentBoundaryAction('end');
      }
      return event.shiftKey
          ? _resolveExpandLine(editor, pages, 'down')
          : _resolveMoveLine(editor, pages, 'down', reg);

    case 'Home':
      if (event.modKey) {
        return event.shiftKey
            ? const ExpandDocumentBoundaryAction('start')
            : const MoveDocumentBoundaryAction('start');
      }
      return event.shiftKey
          ? _resolveExpandLineBoundary(editor, pages, 'start')
          : _resolveMoveLineBoundary(editor, pages, 'start');

    case 'End':
      if (event.modKey) {
        return event.shiftKey
            ? const ExpandDocumentBoundaryAction('end')
            : const MoveDocumentBoundaryAction('end');
      }
      return event.shiftKey
          ? _resolveExpandLineBoundary(editor, pages, 'end')
          : _resolveMoveLineBoundary(editor, pages, 'end');

    case 'PageUp':
      return _resolvePageMove(editor, pages, 'up', shiftKey: event.shiftKey);

    case 'PageDown':
      return _resolvePageMove(editor, pages, 'down', shiftKey: event.shiftKey);

    default:
      return null;
  }
}

EditorAction _setCaret(
  Position caret, {
  CaretAffinity? caretAffinity,
  double? targetX,
}) {
  return SetSelectionAction(
    createSpan(caret, caret),
    caretAffinity: caretAffinity,
    anchorAffinity: null,
    targetX: targetX,
  );
}

Position? _collapseOffObject(Editor editor, String direction) {
  final edge = direction == 'forward'
      ? spanEnd(editor.document, editor.selection)
      : spanStart(editor.document, editor.selection);
  final off = stepOffObject(editor.document, edge, direction);
  return off.isObject ? off.position : edge;
}

EditorAction? _resolveMoveHorizontal(
  Editor editor,
  List<PageBox> pages,
  String direction,
  ComponentRegistry? registry,
) {
  final selection = editor.selection;
  if (registry != null) {
    final objId = objectSelection(editor.document, selection, registry);
    if (objId != null) {
      final sel = moveOffObjectSelection(editor.document, objId, direction);
      return sel == null ? null : SetSelectionAction(sel, targetX: null);
    }
  }

  if (!isCollapsed(selection)) {
    final pos = _collapseOffObject(editor, direction);
    return pos == null ? null : _setCaret(pos, targetX: null);
  }

  final visualDir = direction == 'forward' ? 'right' : 'left';
  final visual = moveVisuallyOnLine(
    editor.document,
    selection.focus,
    pages,
    visualDir,
    caretAffinity: editor.caretAffinity ?? 'after',
  );
  if (visual != null) {
    final normalized = caretAfterMarkers(editor.document, visual);
    return _setCaret(normalized, caretAffinity: 'after', targetX: null);
  }

  final fallback = moveByCharacter(editor.document, selection.focus, direction);
  return _setCaret(fallback, targetX: null);
}

EditorAction? _resolveExpandHorizontal(
  Editor editor,
  List<PageBox> pages,
  String direction,
) {
  final selection = editor.selection;
  final newAnchorAffinity = seedAnchorAffinity(editor);

  final off = stepOffObject(editor.document, selection.focus, direction);
  if (off.isObject) {
    if (off.position == null) return null;
    return SetSelectionAction(
      createSpan(selection.anchor, off.position!),
      caretAffinity: null,
      anchorAffinity: newAnchorAffinity,
      targetX: null,
    );
  }

  final visualDir = direction == 'forward' ? 'right' : 'left';
  final visual = moveVisuallyOnLine(
    editor.document,
    selection.focus,
    pages,
    visualDir,
    caretAffinity: editor.caretAffinity ?? 'after',
  );
  if (visual != null) {
    final normalized = caretAfterMarkers(editor.document, visual);
    return SetSelectionAction(
      createSpan(selection.anchor, normalized),
      caretAffinity: 'after',
      anchorAffinity: newAnchorAffinity,
      targetX: null,
    );
  }

  final expanded = expandSelection(editor.document, selection, direction);
  return SetSelectionAction(
    expanded,
    caretAffinity: null,
    anchorAffinity: newAnchorAffinity,
    targetX: null,
  );
}

EditorAction? _resolveMoveLine(
  Editor editor,
  List<PageBox> pages,
  String direction,
  ComponentRegistry? registry,
) {
  final selection = editor.selection;
  final objDir = direction == 'up' ? 'backward' : 'forward';

  if (registry != null) {
    final objId = objectSelection(editor.document, selection, registry);
    if (objId != null) {
      final sel = moveOffObjectSelection(editor.document, objId, objDir);
      return sel == null ? null : SetSelectionAction(sel, targetX: null);
    }
  }

  final moveFocus = isCollapsed(selection)
      ? selection.focus
      : direction == 'up'
          ? spanStart(editor.document, selection)
          : spanEnd(editor.document, selection);

  if (!isCollapsed(selection)) {
    final off = stepOffObject(editor.document, moveFocus, objDir);
    if (off.isObject) {
      return off.position == null
          ? null
          : _setCaret(off.position!, targetX: null);
    }
  }

  final result = moveToLine(
    editor.document,
    moveFocus,
    pages,
    direction,
    targetX: editor.targetX,
    caretAffinity: editor.caretAffinity ?? 'after',
  );
  if (result == null) return null;
  return _setCaret(
    result.position,
    caretAffinity: result.caretAffinity,
    targetX: result.targetX,
  );
}

EditorAction? _resolveExpandLine(
  Editor editor,
  List<PageBox> pages,
  String direction,
) {
  final newAnchorAffinity = seedAnchorAffinity(editor);
  final objDir = direction == 'up' ? 'backward' : 'forward';
  final off = stepOffObject(editor.document, editor.selection.focus, objDir);
  if (off.isObject) {
    if (off.position == null) return null;
    return SetSelectionAction(
      createSpan(editor.selection.anchor, off.position!),
      caretAffinity: null,
      anchorAffinity: newAnchorAffinity,
      targetX: null,
    );
  }

  final result = moveToLine(
    editor.document,
    editor.selection.focus,
    pages,
    direction,
    targetX: editor.targetX,
    caretAffinity: editor.caretAffinity ?? 'after',
  );
  if (result == null) return null;
  return SetSelectionAction(
    createSpan(editor.selection.anchor, result.position),
    caretAffinity: result.caretAffinity,
    anchorAffinity: newAnchorAffinity,
    targetX: result.targetX,
  );
}

EditorAction? _resolveMoveLineBoundary(
  Editor editor,
  List<PageBox> pages,
  String boundary,
) {
  final result = moveToLineBoundary(
    editor.document,
    editor.selection.focus,
    pages,
    boundary,
    caretAffinity: editor.caretAffinity ?? 'after',
  );
  if (result == null) return null;
  final affinity = boundary == 'start' ? 'after' : 'before';
  return _setCaret(
    caretAfterMarkers(editor.document, result.position),
    caretAffinity: affinity,
    targetX: null,
  );
}

EditorAction? _resolveExpandLineBoundary(
  Editor editor,
  List<PageBox> pages,
  String boundary,
) {
  final newAnchorAffinity = seedAnchorAffinity(editor);
  final objDir = boundary == 'start' ? 'backward' : 'forward';
  final off = stepOffObject(editor.document, editor.selection.focus, objDir);
  if (off.isObject) {
    if (off.position == null) return null;
    return SetSelectionAction(
      createSpan(editor.selection.anchor, off.position!),
      caretAffinity: null,
      anchorAffinity: newAnchorAffinity,
      targetX: null,
    );
  }

  final result = moveToLineBoundary(
    editor.document,
    editor.selection.focus,
    pages,
    boundary,
    caretAffinity: editor.caretAffinity ?? 'after',
  );
  if (result == null) return null;
  final affinity = boundary == 'start' ? 'after' : 'before';
  return SetSelectionAction(
    createSpan(
      editor.selection.anchor,
      caretAfterMarkers(editor.document, result.position),
    ),
    caretAffinity: affinity,
    anchorAffinity: newAnchorAffinity,
    targetX: null,
  );
}

EditorAction? _resolvePageMove(
  Editor editor,
  List<PageBox> pages,
  String direction, {
  required bool shiftKey,
}) {
  if (pages.isEmpty) return null;

  final focus = editor.selection.focus;
  final placed = resolveLineForPosition(
    editor.document,
    focus,
    pages,
    caretAffinity: editor.caretAffinity ?? 'after',
  );
  final currentPageIndex = placed?.page.pageIndex ?? 0;
  final currentCaret = placed != null
      ? caretRectForPosition(
          placed.page,
          focus,
          editor.caretAffinity ?? 'after',
        )
      : null;
  final goalX = editor.targetX ?? currentCaret?.x ?? placed?.x ?? 0.0;

  final targetPageIndex =
      direction == 'up' ? currentPageIndex - 1 : currentPageIndex + 1;

  Position? targetPos;
  CaretAffinity affinity = 'after';

  if (targetPageIndex < 0) {
    final firstLine = _firstLineOfPage(pages.first);
    if (firstLine == null) return null;
    targetPos = Position(blockId: firstLine.ownerBlockId!, offset: 0);
    affinity = 'after';
  } else if (targetPageIndex >= pages.length) {
    final lastLine = _lastLineOfPage(pages.last);
    if (lastLine == null) return null;
    final owner = lastLine.ownerBlockId!;
    final block = resolveBlock(editor.document, owner)?.block;
    final endOffset = block?.inlineContent != null
        ? inlineContentLength(block!.inlineContent!)
        : lastLine.offsetStart +
            lastLine.children
                .whereType<TextRunBox>()
                .fold<int>(0, (sum, r) => sum + r.offsetLength);
    targetPos = Position(blockId: owner, offset: endOffset);
    affinity = 'before';
  } else {
    final targetPage = pages[targetPageIndex];
    final targetLine = direction == 'up'
        ? _firstLineOfPage(targetPage)
        : _firstLineOfPage(targetPage);
    if (targetLine == null) return null;
    final linePlacement = _findLinePlacement(targetPage, targetLine);
    if (linePlacement != null) {
      final hit = hitTestPage(
        targetPage,
        goalX.clamp(linePlacement.x, linePlacement.x + targetLine.width),
        linePlacement.y + targetLine.height / 2,
      );
      if (hit != null && hit.blockId == targetLine.ownerBlockId) {
        targetPos = hit;
      }
    }
    targetPos ??= Position(
      blockId: targetLine.ownerBlockId!,
      offset: targetLine.offsetStart,
    );
  }

  if (shiftKey) {
    return SetSelectionAction(
      createSpan(editor.selection.anchor, targetPos),
      caretAffinity: affinity,
      anchorAffinity: seedAnchorAffinity(editor),
      targetX: goalX,
    );
  }
  return _setCaret(targetPos, caretAffinity: affinity, targetX: goalX);
}

LineBox? _firstLineOfPage(PageBox page) {
  LineBox? found;
  void walk(LayoutBox box) {
    if (found != null) return;
    if (box is LineBox && box.ownerBlockId != null) {
      found = box;
      return;
    }
    if (box is MultiColumnBox) {
      for (final col in box.columns) {
        walk(col);
      }
      return;
    }
    final children = switch (box) {
      BlockBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      _ => const <LayoutBox>[],
    };
    for (final c in children) {
      walk(c);
    }
  }

  for (final child in page.children) {
    walk(child);
  }
  return found;
}

LineBox? _lastLineOfPage(PageBox page) {
  LineBox? last;
  void walk(LayoutBox box) {
    if (box is LineBox && box.ownerBlockId != null) {
      last = box;
      return;
    }
    if (box is MultiColumnBox) {
      for (final col in box.columns) {
        walk(col);
      }
      return;
    }
    final children = switch (box) {
      BlockBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      _ => const <LayoutBox>[],
    };
    for (final c in children) {
      walk(c);
    }
  }

  for (final child in page.children) {
    walk(child);
  }
  return last;
}

({double x, double y})? _findLinePlacement(PageBox page, LineBox target) {
  ({double x, double y})? found;
  void walk(LayoutBox box, double px, double py) {
    if (found != null) return;
    final x = px + box.x;
    final y = py + box.y;
    if (identical(box, target)) {
      found = (x: x, y: y);
      return;
    }
    if (box is MultiColumnBox) {
      for (final col in box.columns) {
        walk(col, x, y);
      }
      return;
    }
    final children = switch (box) {
      BlockBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      _ => const <LayoutBox>[],
    };
    for (final c in children) {
      walk(c, x, y);
    }
  }

  for (final child in page.children) {
    walk(child, page.x, page.y);
  }
  return found;
}
