/// Lazy `<img>` loader cache with a repaint callback.
///
/// Port of `packages/print/src/image-cache.ts`.
///
/// This is an API-parity port, not a duplicate of `CanvasImageCache`
/// (canvas_renderer.dart). The two differ in contract:
/// * [ImageCache.get] returns `null` until the image has fully loaded and fires
///   a single `onLoad` callback per successful load; `CanvasImageCache`
///   returns the (possibly pending) element immediately and keeps per-call
///   repaint listeners.
/// * A failed load is forgotten here (the next [ImageCache.get] retries),
///   while `CanvasImageCache` keeps the failed element cached forever.
/// * The image factory is injectable (TS `createImage`), which tests use.
/// Wrapping `CanvasImageCache` would change those semantics, so the small TS
/// algorithm is ported directly.
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Creates a fresh, unloaded image element.
typedef CreateImage = web.HTMLImageElement Function();

web.HTMLImageElement _defaultCreateImage() => web.HTMLImageElement();

/// Caches loaded images by `src`, starting each load at most once at a time.
class ImageCache {
  final Map<String, web.HTMLImageElement> _cache = {};
  final Set<String> _loading = {};
  final void Function() _onLoad;
  final CreateImage _createImage;

  /// [onLoad] is invoked every time an image finishes loading (typically to
  /// schedule a repaint). [createImage] defaults to `new Image()`.
  ImageCache(void Function() onLoad, [CreateImage? createImage])
      : _onLoad = onLoad,
        _createImage = createImage ?? _defaultCreateImage;

  /// Returns the loaded image for [src], or `null` while it is still loading
  /// (starting the load on first request).
  web.HTMLImageElement? get(String src) {
    // An empty src has nothing to load. Without this guard `img.src = ""`
    // fires `onerror` (browsers treat empty-string src as an error), which
    // clears the loading gate, so every subsequent render frame would
    // re-create an Image and re-attempt the failed load. A sanitized dangerous
    // <img> decodes to src="", so this path is reachable from untrusted input.
    if (src.isEmpty) return null;

    final cached = _cache[src];
    if (cached != null) return cached;

    if (_loading.add(src)) {
      final img = _createImage();
      img.onload = ((web.Event _) {
        _cache[src] = img;
        _loading.remove(src);
        _onLoad();
      }).toJS;
      img.onerror = ((web.Event _) {
        _loading.remove(src);
      }).toJS;
      img.src = src;
    }

    return null;
  }
}
