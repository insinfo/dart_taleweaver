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
import '../cursor/line_bidi.dart';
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

/// A geometric-navigation intent (TS `NavIntent`): the seven core handlers
/// lifted into the print backend.
///
/// [type] is one of `MOVE_CURSOR` / `EXPAND_SELECTION` (with [direction]
/// `'forward'`/`'backward'`), `MOVE_LINE` / `EXPAND_LINE` ([direction]
/// `'up'`/`'down'`), `MOVE_LINE_BOUNDARY` / `EXPAND_LINE_BOUNDARY`
/// ([boundary] `'start'`/`'end'`) and `DELETE_LINE`.
class NavIntent {
  final String type;
  final String? direction;
  final String? boundary;

  const NavIntent._(this.type, {this.direction, this.boundary});

  const NavIntent.moveCursor(String direction)
      : this._('MOVE_CURSOR', direction: direction);
  const NavIntent.expandSelection(String direction)
      : this._('EXPAND_SELECTION', direction: direction);
  const NavIntent.moveLine(String direction)
      : this._('MOVE_LINE', direction: direction);
  const NavIntent.expandLine(String direction)
      : this._('EXPAND_LINE', direction: direction);
  const NavIntent.moveLineBoundary(String boundary)
      : this._('MOVE_LINE_BOUNDARY', boundary: boundary);
  const NavIntent.expandLineBoundary(String boundary)
      : this._('EXPAND_LINE_BOUNDARY', boundary: boundary);
  const NavIntent.deleteLine() : this._('DELETE_LINE');
}

/// Resolve a [NavIntent] to the geometry-free [EditorAction] core should run
/// (TS `resolveNavIntent`), or `null` for a no-op.
///
/// [layout] is the driver-built layout: a `List<PageBox>`, a [LayoutBox], a
/// `VirtualLayoutTree` or a `CursorPageSource` (resolved page-by-page).
EditorAction? resolveNavIntentAction(
  NavIntent intent,
  Editor editor,
  Object layout, {
  ComponentRegistry? registry,
}) {
  final reg = registry ?? editor.config.componentRegistry;
  return switch (intent.type) {
    'MOVE_CURSOR' =>
      _resolveMoveHorizontal(editor, layout, intent.direction!, reg),
    'EXPAND_SELECTION' =>
      _resolveExpandHorizontal(editor, layout, intent.direction!),
    'MOVE_LINE' => _resolveMoveLine(editor, layout, intent.direction!, reg),
    'EXPAND_LINE' => _resolveExpandLine(editor, layout, intent.direction!),
    'MOVE_LINE_BOUNDARY' =>
      _resolveMoveLineBoundary(editor, layout, intent.boundary!),
    'EXPAND_LINE_BOUNDARY' =>
      _resolveExpandLineBoundary(editor, layout, intent.boundary!),
    'DELETE_LINE' => _resolveDeleteLine(editor, layout, reg),
    _ => null,
  };
}

/// DELETE_LINE (Cmd+Backspace): delete from the visual line start to the
/// caret, or the expanded selection (TS `resolveDeleteLine`).
EditorAction? _resolveDeleteLine(
  Editor editor,
  Object layout,
  ComponentRegistry? registry,
) {
  final selection = editor.selection;
  if (registry != null &&
      objectSelection(editor.document, selection, registry) != null) {
    return null;
  }
  if (!isCollapsed(selection)) {
    final a = selectionContextOf(editor.document, selection.anchor.blockId);
    final f = selectionContextOf(editor.document, selection.focus.blockId);
    if (a != f) return null;
    // Core's DELETE_RANGE applies the expanded-span collapse-point guard.
    return DeleteRangeAction(selection);
  }
  final pos = selection.focus;
  final lineStart = moveToLineBoundary(
    editor.document,
    pos,
    layout,
    'start',
    caretPageHint: editor.caretPageHint,
  )?.position;
  if (lineStart == null) return null;
  if (lineStart.blockId == pos.blockId && lineStart.offset == pos.offset) {
    return null;
  }
  if (lineStart.blockId != pos.blockId) return null;
  return DeleteRangeAction(createSpan(lineStart, pos));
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
  Object pages,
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
  final result = _stepPastMarkers(editor, pages, visualDir);
  if (result == null) {
    final fallback =
        moveByCharacter(editor.document, selection.focus, direction);
    return _setCaret(fallback, targetX: null);
  }
  if (result.isExit) {
    final next = moveByCharacter(
        editor.document, selection.focus, result.exitLogicalDir!);
    return _setCaret(next, targetX: null);
  }
  return _setCaret(
    Position(blockId: selection.focus.blockId, offset: result.offset!),
    caretAffinity: result.caretAffinity,
    targetX: null,
  );
}

/// One visual caret step from the focus that never stops beside a structural
/// marker (TS `stepPastMarkers`): a landing normalized by [caretAfterMarkers]
/// back onto the focus steps again, so one press crosses one character.
/// `null` when the focus line cannot be resolved.
MoveVisuallyResult? _stepPastMarkers(
  Editor editor,
  Object pages,
  String visualDir,
) {
  final focus = editor.selection.focus;
  final line = resolveAbsoluteLineForPosition(
    editor.document,
    focus,
    pages,
    caretPageHint: editor.caretPageHint,
    caretAffinity: editor.caretAffinity,
  );
  if (line == null) return null;
  final view = buildLineBidiView(line);
  final step = buildBlockGraphemeStepper(editor.document, focus.blockId);
  final seen = <int>{focus.offset};
  var result =
      moveVisually(view, focus.offset, editor.caretAffinity, visualDir, step);
  while (!result.isExit) {
    final landed = caretAfterMarkers(editor.document,
            Position(blockId: focus.blockId, offset: result.offset!))
        .offset;
    if (landed != focus.offset) {
      return landed == result.offset
          ? result
          : MoveVisuallyResult.caret(landed, 'after');
    }
    if (seen.contains(result.offset)) return result;
    seen.add(result.offset!);
    result = moveVisually(
        view, result.offset!, result.caretAffinity, visualDir, step);
  }
  return result;
}

EditorAction? _resolveExpandHorizontal(
  Editor editor,
  Object pages,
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
  final result = _stepPastMarkers(editor, pages, visualDir);
  if (result != null && !result.isExit) {
    return SetSelectionAction(
      createSpan(selection.anchor,
          Position(blockId: selection.focus.blockId, offset: result.offset!)),
      caretAffinity: result.caretAffinity,
      anchorAffinity: newAnchorAffinity,
      targetX: null,
    );
  }

  final logicalDir = result?.exitLogicalDir ?? direction;
  final expanded = expandSelection(editor.document, selection, logicalDir);
  return SetSelectionAction(
    expanded,
    caretAffinity: null,
    anchorAffinity: newAnchorAffinity,
    targetX: null,
  );
}

EditorAction? _resolveMoveLine(
  Editor editor,
  Object pages,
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
    caretPageHint: editor.caretPageHint,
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
  Object pages,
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
    caretPageHint: editor.caretPageHint,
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
  Object pages,
  String boundary,
) {
  final result = moveToLineBoundary(
    editor.document,
    editor.selection.focus,
    pages,
    boundary,
    caretAffinity: editor.caretAffinity ?? 'after',
    caretPageHint: editor.caretPageHint,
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
  Object pages,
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
    caretPageHint: editor.caretPageHint,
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
