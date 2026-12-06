/// Compiles `web/main.dart` with dart2js and serves the Word editor demo page
/// for the end-to-end suite.
///
/// The committed `web/main.dart.js` is never used: it is a stale artifact.
/// Every run compiles the current sources once into
/// `.dart_tool/taleweaver_e2e/`, keyed by a fingerprint of the sources, so the
/// several `*_e2e_test.dart` files (which `dart test` runs in parallel isolates
/// of one process) share a single compilation.
library;

import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_static/shelf_static.dart';

/// Where the compiled bundle and its fingerprint live.
final Directory e2eBuildDir = Directory('.dart_tool/taleweaver_e2e');

/// Failure screenshots and traces (uploaded by CI on failure).
const String e2eArtifactsDir = 'build/e2e-artifacts';

/// dart2js optimisation level (`E2E_DART2JS_OPT=-O2` to override).
String get _optLevel => Platform.environment['E2E_DART2JS_OPT'] ?? '-O1';

/// Compiles `web/main.dart` when the sources changed since the last run and
/// returns the compiled `main.dart.js`.
///
/// `E2E_MAIN_JS=/path/main.dart.js` skips the compilation and uses that file.
Future<File> ensureCompiledEditorBundle() async {
  final override = Platform.environment['E2E_MAIN_JS'];
  if (override != null && override.isNotEmpty) {
    final file = File(override);
    if (!file.existsSync()) {
      throw StateError('E2E_MAIN_JS aponta para um arquivo inexistente: '
          '$override');
    }
    return file;
  }
  await e2eBuildDir.create(recursive: true);
  final output = File('${e2eBuildDir.path}/main.dart.js');
  final stamp = File('${e2eBuildDir.path}/main.dart.js.fingerprint');
  final lock = File('${e2eBuildDir.path}/compile.lock');

  bool fresh(String fingerprint) =>
      output.existsSync() &&
      stamp.existsSync() &&
      stamp.readAsStringSync() == fingerprint;

  // `createSync(exclusive: true)` is an atomic O_EXCL create, so it also
  // serialises isolates of the same process (POSIX record locks would not).
  final deadline = DateTime.now().add(const Duration(minutes: 10));
  while (true) {
    final fingerprint = _sourceFingerprint();
    if (fresh(fingerprint)) return output;
    try {
      lock.createSync(exclusive: true);
    } on FileSystemException {
      final age = _ageOf(lock);
      if (age != null && age > const Duration(minutes: 10)) {
        // A crashed run left the lock behind.
        _tryDelete(lock);
        continue;
      }
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('Timeout esperando outra compilação E2E '
            '(${lock.path}). Remova o arquivo se nenhuma estiver rodando.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      continue;
    }
    try {
      final current = _sourceFingerprint();
      if (fresh(current)) return output;
      final tmp = File('${e2eBuildDir.path}/main.tmp.js');
      final sw = Stopwatch()..start();
      final result = await Process.run(Platform.resolvedExecutable, [
        'compile',
        'js',
        _optLevel,
        '-o',
        tmp.path,
        'web/main.dart',
      ]);
      if (result.exitCode != 0) {
        throw StateError('dart compile js falhou (exit ${result.exitCode}):\n'
            '${result.stdout}\n${result.stderr}');
      }
      tmp.renameSync(output.path);
      final map = File('${tmp.path}.map');
      if (map.existsSync()) map.renameSync('${output.path}.map');
      stamp.writeAsStringSync(current);
      stderr.writeln('[e2e] web/main.dart compilado ($_optLevel) em '
          '${sw.elapsed.inSeconds}s -> ${output.path}');
      return output;
    } finally {
      _tryDelete(lock);
    }
  }
}

Duration? _ageOf(File file) {
  try {
    return DateTime.now().difference(file.statSync().modified);
  } on FileSystemException {
    return null;
  }
}

void _tryDelete(File file) {
  try {
    file.deleteSync();
  } on FileSystemException {
    // Already gone.
  }
}

/// A cheap fingerprint (path, size, mtime) of everything the bundle depends
/// on inside this package, plus the resolved dependency versions.
String _sourceFingerprint() {
  final entries = <String>[];
  void add(FileSystemEntity entity) {
    if (entity is! File) return;
    final stat = entity.statSync();
    entries.add('${entity.path}|${stat.size}|'
        '${stat.modified.microsecondsSinceEpoch}');
  }

  for (final root in ['lib', 'web']) {
    final dir = Directory(root);
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync(recursive: true)) {
      if (entity.path.endsWith('.dart')) add(entity);
    }
  }
  add(File('pubspec.lock'));
  entries
    ..sort()
    ..add(_optLevel);
  // FNV-1a 64-bit over the joined entries.
  var hash = 0xcbf29ce484222325;
  for (final unit in entries.join('\n').codeUnits) {
    hash ^= unit;
    hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return '${entries.length}:${hash.toRadixString(16)}';
}

/// The demo page served over HTTP on an ephemeral port.
class EditorServer {
  EditorServer._(this._server);

  final HttpServer _server;

  Uri get baseUrl => Uri.parse('http://127.0.0.1:${_server.port}/');

  /// Serves `web/index.html`, the freshly compiled `main.dart.js` (+ map) and
  /// the package assets the editor links (`packages/taleweaver/assets/...`).
  static Future<EditorServer> start(File bundle) async {
    final bundleDir = bundle.parent.path;
    final bundleName = bundle.uri.pathSegments.last;
    final packages = createStaticHandler('lib');
    final web = createStaticHandler('web', defaultDocument: 'index.html');
    final compiled = createStaticHandler(bundleDir);

    FutureOr<shelf.Response> handler(shelf.Request request) {
      final path = request.url.path;
      // The demo page has no icon; answer it so Chromium logs no 404.
      if (path == 'favicon.ico') return shelf.Response(204);
      if (path == 'main.dart.js' || path == 'main.dart.js.map') {
        final mapped = path.replaceFirst('main.dart.js', bundleName);
        return compiled(_withPath(request, mapped));
      }
      const prefix = 'packages/taleweaver/';
      if (path.startsWith(prefix)) {
        return packages(_withPath(request, path.substring(prefix.length)));
      }
      return web(request);
    }

    final server = await shelf_io.serve(
      const shelf.Pipeline().addMiddleware(_noCache).addHandler(handler),
      InternetAddress.loopbackIPv4,
      0,
    );
    return EditorServer._(server);
  }

  Future<void> close() => _server.close(force: true);
}

shelf.Request _withPath(shelf.Request request, String path) => shelf.Request(
      request.method,
      request.requestedUri.replace(path: '/$path'),
      headers: request.headers,
    );

shelf.Handler _noCache(shelf.Handler inner) => (request) async {
      final response = await inner(request);
      return response.change(headers: {'cache-control': 'no-store'});
    };
