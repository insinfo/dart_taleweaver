/// Development-mode switch for the cursor geometry's programmer-error
/// checks (TS `isDevMode()`, i.e. `process.env.NODE_ENV !== "production"`).
///
/// In dev mode a caret on a block that maps to NO page of a virtual layout
/// (a stale caret on a detached block — a programmer error) throws a
/// [StateError] naming the function and the block (`... maps to no page
/// ...`) from `resolvePixelPosition`, `moveToLine` and `moveToLineBoundary`.
/// In production (the default) the same callers degrade safely: an
/// unresolvable caret (`null`), a no-op line move (`null`) and an unchanged
/// Home/End position respectively.
///
/// Divergence from TS: TS defaults to dev mode unless `NODE_ENV` is
/// `production`; Dart defaults to the production path (overridable at
/// compile time with `-Dtaleweaver.cursorDevMode=true`) so an editor never
/// crashes on a stale caret unless a host or test opts in.
library;

/// Whether the cursor geometry dev-throws on a stale (page-less) caret.
bool cursorDevMode =
    const bool.fromEnvironment('taleweaver.cursorDevMode', defaultValue: false);

/// Throw the TS dev-mode "maps to no page" error for [fn] / [blockId] when
/// [cursorDevMode] is on; a no-op in production.
void devThrowUnmappedCaret(String fn, Object blockId) {
  if (!cursorDevMode) return;
  throw StateError('$fn: block $blockId maps to no page (not a top-level '
      'body, header/footer, footnote, or nested main-tree block) — stale '
      'caret?');
}
