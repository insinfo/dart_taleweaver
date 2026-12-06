/// Shared harness for the Word editor end-to-end suite.
///
/// Every test drives the real demo page (`web/index.html` + a freshly
/// compiled `main.dart.js`) in Chromium through `package:playwright`, using
/// the keyboard, the mouse, the ribbon and the dialogs like a user would.
///
/// The suite only runs with `RUN_E2E=1`; otherwise every group is skipped so
/// the plain `dart test` run stays fast.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:playwright_test/playwright_test.dart';

import 'e2e_server.dart';

export 'package:playwright_test/playwright_test.dart';

export 'e2e_server.dart' show e2eArtifactsDir;

/// True when the end-to-end suite was requested.
final bool e2eEnabled = Platform.environment['RUN_E2E'] == '1';

const String _skipReason =
    'Testes E2E desligados: defina RUN_E2E=1 (requer `dart run playwright '
    'install chromium`).';

const PlaywrightTestOptions _options = PlaywrightTestOptions(
  viewport: (width: 1440, height: 960),
  locale: 'pt-BR',
  timezoneId: 'America/Sao_Paulo',
  artifactsPath: e2eArtifactsDir,
);

EditorServer? _server;

/// Declares a group of end-to-end tests that share one server (and one
/// Chromium) per test file. Skipped unless `RUN_E2E=1`.
void editorGroup(String description, void Function() body) {
  group(description, () {
    if (!e2eEnabled) {
      body();
      return;
    }
    setUpAll(() async {
      final bundle = await ensureCompiledEditorBundle();
      _server = await EditorServer.start(bundle);
    });
    tearDownAll(() async {
      await _server?.close();
      _server = null;
    });
    playwrightGroup('chromium', body);
  },
      skip: e2eEnabled ? null : _skipReason,
      tags: 'e2e',
      // The `setUpAll` above compiles the editor bundle (20–60 s cold, e.g.
      // on CI): far past package:test's 30 s default. Each `editorTest`
      // still sets its own 2-minute timeout.
      timeout: const Timeout(Duration(minutes: 10)));
}

/// Whether the suite emulates a Mac by default (`E2E_PRIMARY_MODIFIER=Meta`).
final bool _defaultMac = Platform.environment['E2E_PRIMARY_MODIFIER'] == 'Meta';

/// One end-to-end test: a fresh browser context, the editor page opened and
/// ready, page errors turned into failures and, on failure, a screenshot plus
/// a Playwright trace (`trace.zip`) in `build/e2e-artifacts/`.
///
/// [mac] picks the platform the page reports (`navigator.platform` and
/// `navigator.userAgentData.platform`), and with it the editor's primary
/// shortcut modifier: Cmd (`Meta`) on a Mac, Ctrl elsewhere. Null follows
/// `E2E_PRIMARY_MODIFIER` (default: a non-Mac platform, Ctrl), whatever the
/// host OS.
void editorTest(
  String description,
  Future<void> Function(EditorPage editor) body, {
  Object? skip,
  Timeout? timeout,
  bool? mac,
}) {
  playwrightTest(
    description,
    (t) async {
      final page = t.page;
      final pageErrors = <PageError>[];
      final consoleErrors = <String>[];
      final subscriptions = <StreamSubscription<Object?>>[
        page.onPageError.listen(pageErrors.add),
        page.onConsole.listen((message) {
          if (message.type() == 'error') consoleErrors.add(message.text());
        }),
        page.onResponse.listen((response) {
          if (response.status() >= 400) {
            consoleErrors.add('HTTP ${response.status()} ${response.url()}');
          }
        }),
      ];
      final tracing = Platform.environment['E2E_TRACE'] != '0';
      if (tracing) {
        await t.context.tracing
            .start(title: description, screenshots: true, snapshots: true);
      }
      final editor =
          EditorPage._(page, t.context, _server!.baseUrl, mac ?? _defaultMac);
      try {
        await editor.open();
        await body(editor);
        if (pageErrors.isNotEmpty) {
          fail('Erro(s) não capturado(s) na página:\n'
              '${pageErrors.map((e) => '${e.name}: ${e.message}\n${e.stack}').join('\n---\n')}');
        }
        if (tracing) await t.context.tracing.stop();
      } catch (_) {
        if (tracing) {
          final file = '$e2eArtifactsDir/${_slug(description)}-trace.zip';
          try {
            await Directory(e2eArtifactsDir).create(recursive: true);
            await t.context.tracing.stop(path: file);
            stderr.writeln('[e2e] trace: $file');
          } catch (error) {
            stderr.writeln('[e2e] falha ao salvar o trace: $error');
          }
        }
        if (consoleErrors.isNotEmpty) {
          stderr.writeln('[e2e] console.error durante "$description":\n'
              '${consoleErrors.join('\n')}');
        }
        rethrow;
      } finally {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
      }
    },
    options: _options,
    skip: skip,
    timeout: timeout ?? const Timeout(Duration(minutes: 2)),
    tags: 'e2e',
  );
}

String _slug(String text) => text
    .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '')
    .toLowerCase();

/// Page object over the Word editor demo.
class EditorPage {
  EditorPage._(this.page, this.context, this.baseUrl, this.mac);

  final Page page;
  final BrowserContext context;
  final Uri baseUrl;

  /// Whether the page reports a Mac platform (see [editorTest]).
  final bool mac;

  /// The modifier every editor shortcut (undo, bold, page break, Ctrl+F,
  /// Ctrl+End...) answers to: the editor detects the platform, so `Meta`
  /// (Cmd) on an emulated Mac and `Control` elsewhere.
  String get primaryModifier => mac ? 'Meta' : 'Control';

  /// Whether the editor page sees a Mac platform (read back from the page).
  late final bool macPlatform;

  Locator testId(String id) => page.getByTestId(id);

  /// The editable document body.
  Locator get surface => testId('tw-editor-surface');

  Locator get statusBar => testId('tw-status');

  Future<void> open() async {
    // Pin the platform the editor detects before any page script runs, so
    // the shortcut convention does not depend on the host OS.
    await page.addInitScript(r'''(mac) => {
      const platform = mac ? 'MacIntel' : 'Linux x86_64';
      const hint = mac ? 'macOS' : 'Linux';
      Object.defineProperty(Navigator.prototype, 'platform', {
        configurable: true, get: () => platform});
      const data = navigator.userAgentData;
      if (data) {
        const pinned = new Proxy(data, {
          get: (target, key) => {
            if (key === 'platform') return hint;
            const value = Reflect.get(target, key, target);
            return typeof value === 'function' ? value.bind(target) : value;
          },
        });
        Object.defineProperty(Navigator.prototype, 'userAgentData', {
          configurable: true, get: () => pinned});
      }
    }''', arg: mac);
    await page.goto(baseUrl.toString(), waitUntil: WaitUntilState.load);
    await expectLocator(surface)
        .toBeVisible(timeout: const Duration(seconds: 30));
    macPlatform = await page
        .evaluate('() => /Mac|iPhone|iPad/i.test(navigator.platform)') as bool;
    await page.evaluate('() => document.fonts.ready.then(() => true)');
  }

  /// Puts the caret at the end of the document (click + Ctrl+End).
  Future<void> focusEnd() async {
    await surface.click();
    await press('Mod+End');
  }

  /// Puts the caret at the start of the document.
  Future<void> focusStart() async {
    await surface.click();
    await press('Mod+Home');
  }

  /// Caret to the start of the line. Line navigation is the browser's own
  /// editing behaviour, so it follows the host OS: Home/End do not move the
  /// caret on macOS, Cmd+Left/Right do.
  Future<void> lineStart({bool extend = false}) => page.keyboard.press(
      '${extend ? 'Shift+' : ''}${Platform.isMacOS ? 'Meta+ArrowLeft' : 'Home'}');

  /// Caret to the end of the line (see [lineStart]).
  Future<void> lineEnd({bool extend = false}) => page.keyboard.press(
      '${extend ? 'Shift+' : ''}${Platform.isMacOS ? 'Meta+ArrowRight' : 'End'}');

  /// Presses a key chord; `Mod` stands for the platform primary modifier.
  Future<void> press(String chord) =>
      page.keyboard.press(chord.replaceAll('Mod', primaryModifier));

  /// Types [text] key by key (trusted key events + beforeinput).
  Future<void> typeText(String text) => page.keyboard.type(text);

  /// Text of the document body: the [paragraphs] joined by newlines (list
  /// markers and the page header/footer decorations left out).
  Future<String> documentText() async => (await paragraphs()).join('\n');

  /// The document body's HTML.
  Future<String> documentHtml() => surface.innerHTML();

  /// Paragraph-level texts in document order (empty paragraphs included):
  /// every block that holds inline content, without list markers or the
  /// text of nested blocks.
  Future<List<String>> paragraphs() async {
    final list = await page.evaluate('''() => {
      const s = document.querySelector('[data-testid="tw-editor-surface"]');
      const out = [];
      for (const block of s.querySelectorAll('[data-block-id]')) {
        // Containers (body, table, row, cell) hold other blocks; list items
        // hold their own text plus nested lists.
        if (block.tagName !== 'LI' && block.querySelector('[data-block-id]')) {
          continue;
        }
        let inline = false;
        let text = '';
        const visit = (node) => {
          for (const child of node.childNodes) {
            if (child.nodeType === Node.TEXT_NODE) {
              inline = true;
              text += child.data;
            } else if (child.nodeType === Node.ELEMENT_NODE) {
              if (child.hasAttribute('data-block-id')) continue;
              if (child.hasAttribute('data-tw-marker')) continue;
              if (child.querySelector('[data-block-id]')) {
                // A wrapper (e.g. a nested <ol>) around other blocks.
                continue;
              }
              inline = true;
              if (child.tagName === 'BR') continue;
              visit(child);
            }
          }
        };
        visit(block);
        if (inline) {
          out.push(text.replace(/\u00a0/g, ' ').replace(/[\u200b\ufeff]/g, ''));
        }
      }
      return out;
    }''') as List;
    return list.cast<String>();
  }

  /// Selects the first occurrence of [needle] inside the document with a DOM
  /// Range (the editor follows `selectionchange`), optionally the
  /// [occurrence]-th one.
  Future<void> selectText(String needle, {int occurrence = 0}) async {
    final ok = await page.evaluate('''([needle, occurrence]) => {
      const root = document.querySelector('[data-testid="tw-editor-surface"]');
      root.focus();
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      const nodes = [];
      let text = '';
      for (let n = walker.nextNode(); n; n = walker.nextNode()) {
        nodes.push([n, text.length]);
        text += n.data;
      }
      let at = -1;
      for (let i = 0; i <= occurrence; i++) {
        at = text.indexOf(needle, at + 1);
        if (at < 0) return false;
      }
      const end = at + needle.length;
      const locate = (offset, isEnd) => {
        for (const [node, start] of nodes) {
          const stop = start + node.data.length;
          if (offset < stop || (isEnd && offset === stop)) {
            return [node, offset - start];
          }
        }
        const [last, s] = nodes[nodes.length - 1];
        return [last, last.data.length];
      };
      const [sn, so] = locate(at, false);
      const [en, eo] = locate(end, true);
      const range = document.createRange();
      range.setStart(sn, so);
      range.setEnd(en, eo);
      const sel = window.getSelection();
      sel.removeAllRanges();
      sel.addRange(range);
      document.dispatchEvent(new Event('selectionchange'));
      return true;
    }''', arg: [needle, occurrence]);
    if (ok != true) fail('Texto "$needle" não encontrado no documento.');
    // Let the host read the DOM selection back into the editor state.
    await page.waitForTimeout(const Duration(milliseconds: 80));
  }

  /// The text currently selected in the DOM.
  Future<String> selectedText() async =>
      await page.evaluate('() => window.getSelection().toString()') as String;

  /// Clicks a ribbon tab (`home`, `insert`, `layout`, `review`, ...). Like
  /// Word, the editor keeps the focus (and the caret) in the document.
  Future<void> clickRibbonTab(String id) async {
    await testId('tw-ribbon-tab-$id').click();
    await expectLocator(testId('tw-ribbon-tab-$id'))
        .toHaveAttribute('aria-selected', 'true');
  }

  /// Whether the keyboard focus is in the document body.
  Future<bool> documentHasFocus() async => await page.evaluate('''() => {
        const s = document.querySelector('[data-testid="tw-editor-surface"]');
        return !!s && s.contains(document.activeElement);
      }''') as bool;

  /// Clicks a ribbon command (`data-testid="tw-command-<id>"`) without moving
  /// the focus out of the document (ribbon buttons keep the selection).
  Future<void> clickCommand(String id, {String? tab}) async {
    if (tab != null) await clickRibbonTab(tab);
    await testId('tw-command-$id').click();
  }

  /// Retries until the status bar contains [pattern].
  Future<void> waitForStatus(Pattern pattern,
          {Duration timeout = const Duration(seconds: 10)}) =>
      expectLocator(statusBar).toContainText(pattern, timeout: timeout);

  /// Retries until the document text matches [matcher].
  Future<void> expectDocumentText(Object matcher,
          {Duration timeout = const Duration(seconds: 5)}) =>
      expectPoll(documentText, matcher, timeout: timeout);

  /// Starts waiting for a download, runs [action], and returns the bytes.
  Future<({String name, List<int> bytes})> captureDownload(
      Future<void> Function() action) async {
    final pending = page.waitForDownload(timeout: const Duration(seconds: 30));
    await action();
    final download = await pending;
    final path = await download.path();
    if (path == null) {
      fail('Download falhou: ${await download.failure()}');
    }
    return (
      name: download.suggestedFilename(),
      bytes: await File(path).readAsBytes(),
    );
  }

  /// Answers the next file chooser opened by [action] with [file].
  Future<void> chooseFile(Future<void> Function() action,
      {required String name,
      required String mimeType,
      required List<int> bytes}) async {
    final pending =
        page.waitForFileChooser(timeout: const Duration(seconds: 15));
    await action();
    final chooser = await pending;
    final dir = await Directory.systemTemp.createTemp('tw_e2e_upload');
    final file = File('${dir.path}/$name');
    await file.writeAsBytes(bytes);
    await chooser.setFiles(file.path);
  }

  /// Dispatches a synthetic `paste` ClipboardEvent at the caret.
  Future<void> paste({String? html, String? text}) async {
    await page.evaluate('''([html, text]) => {
      const data = new DataTransfer();
      if (html != null) data.setData('text/html', html);
      if (text != null) data.setData('text/plain', text);
      const target = document.activeElement && document.activeElement.closest
          && document.activeElement.closest('[data-testid="tw-editor-surface"]')
        ? document.activeElement
        : document.querySelector('[data-testid="tw-editor-surface"]');
      const event = new ClipboardEvent('paste', {
        clipboardData: data, bubbles: true, cancelable: true});
      target.dispatchEvent(event);
    }''', arg: [html, text]);
  }

  /// Computed style property of the element wrapping the first occurrence of
  /// [needle] in the document.
  Future<String> styleOfText(String needle, String property) async {
    final value = await page.evaluate('''([needle, property]) => {
      const root = document.querySelector('[data-testid="tw-editor-surface"]');
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      for (let n = walker.nextNode(); n; n = walker.nextNode()) {
        if (n.data.includes(needle)) {
          return getComputedStyle(n.parentElement).getPropertyValue(property);
        }
      }
      return null;
    }''', arg: [needle, property]);
    if (value == null) fail('Texto "$needle" não encontrado.');
    return value as String;
  }

  /// Computed style [property] of the block (paragraph, list item, heading)
  /// holding the first occurrence of [needle].
  Future<String> blockStyleOfText(String needle, String property) async {
    final value = await page.evaluate('''([needle, property]) => {
      const root = document.querySelector('[data-testid="tw-editor-surface"]');
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      for (let n = walker.nextNode(); n; n = walker.nextNode()) {
        if (n.data.includes(needle)) {
          const block = n.parentElement.closest('[data-block-id]');
          return getComputedStyle(block).getPropertyValue(property);
        }
      }
      return null;
    }''', arg: [needle, property]);
    if (value == null) fail('Texto "$needle" não encontrado.');
    return value as String;
  }

  /// Tag name of the block holding the first occurrence of [needle].
  Future<String> blockTagOfText(String needle) async {
    final value = await page.evaluate('''(needle) => {
      const root = document.querySelector('[data-testid="tw-editor-surface"]');
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      for (let n = walker.nextNode(); n; n = walker.nextNode()) {
        if (n.data.includes(needle)) {
          return n.parentElement.closest('[data-block-id]').tagName.toLowerCase();
        }
      }
      return null;
    }''', arg: needle);
    if (value == null) fail('Texto "$needle" não encontrado.');
    return value as String;
  }

  /// List marker (`1.`, `a.`, `•`) rendered for the list item holding
  /// [needle], or null when it is not a list item.
  Future<String?> listMarkerOfText(String needle) async =>
      await page.evaluate('''(needle) => {
        const root = document.querySelector('[data-testid="tw-editor-surface"]');
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
        for (let n = walker.nextNode(); n; n = walker.nextNode()) {
          if (n.data.includes(needle)) {
            const li = n.parentElement.closest('li[data-block-id]');
            if (!li) return null;
            const marker = Array.from(li.children)
                .find(c => c.hasAttribute('data-tw-marker'));
            return marker ? marker.textContent : '';
          }
        }
        return null;
      }''', arg: needle) as String?;

  /// Nesting depth (1 = top level) of the list item holding [needle].
  Future<int> listLevelOfText(String needle) async =>
      await page.evaluate('''(needle) => {
        const root = document.querySelector('[data-testid="tw-editor-surface"]');
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
        for (let n = walker.nextNode(); n; n = walker.nextNode()) {
          if (n.data.includes(needle)) {
            let depth = 0;
            for (let e = n.parentElement; e && e !== root; e = e.parentElement) {
              if (e.tagName === 'OL' || e.tagName === 'UL') depth++;
            }
            return depth;
          }
        }
        return -1;
      }''', arg: needle) as int;

  /// Tag names from the text node holding [needle] up to its block.
  Future<List<String>> ancestorsOfText(String needle) async {
    final value = await page.evaluate('''(needle) => {
      const root = document.querySelector('[data-testid="tw-editor-surface"]');
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      for (let n = walker.nextNode(); n; n = walker.nextNode()) {
        if (n.data.includes(needle)) {
          const out = [];
          for (let e = n.parentElement; e && e !== root; e = e.parentElement) {
            out.push(e.tagName.toLowerCase());
          }
          return out;
        }
      }
      return null;
    }''', arg: needle);
    if (value == null) fail('Texto "$needle" não encontrado.');
    return (value as List).cast<String>();
  }

  /// Saves a screenshot under `build/e2e-artifacts/` (debug aid).
  Future<void> snapshot(String name) async {
    await Directory(e2eArtifactsDir).create(recursive: true);
    await page.screenshot(path: '$e2eArtifactsDir/$name.png', fullPage: true);
  }

  /// JSON-ish dump of something evaluated in the page (debug aid).
  Future<String> dump(String expression) async =>
      const JsonEncoder.withIndent(' ')
          .convert(await page.evaluate(expression));
}
