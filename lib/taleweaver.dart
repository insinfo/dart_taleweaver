/// Taleweaver — a pure-Dart port of the Taleweaver word processor engine.
///
/// This is the full API surface (core + browser adapters). For VM/Flutter/CLI
/// environments without `dart:js_interop`, import `package:taleweaver/taleweaver_core.dart`.
library taleweaver;

export 'taleweaver_core.dart';
export 'src/taleweaver_web.dart';
