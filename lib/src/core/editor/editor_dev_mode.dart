/// Development-mode switch for the editor reducer's programmer-error checks
/// (TS `isDevMode()` in `state/dev-mode.ts`).
///
/// Divergence from TS: TS defaults to dev mode unless `NODE_ENV` is
/// `production`; Dart defaults to the production path (overridable at compile
/// time with `-Dtaleweaver.editorDevMode=true`, or at runtime by setting
/// [editorDevMode]) so an editor never crashes on a programmer error unless a
/// host or test opts in — the same convention as `cursorDevMode`.
library;

/// Whether the editor reducer dev-throws on a programmer error (e.g. a
/// cross-context `SET_SELECTION`); in production the same call is a no-op.
bool editorDevMode =
    const bool.fromEnvironment('taleweaver.editorDevMode', defaultValue: false);
