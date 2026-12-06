/// Platform detection for the primary shortcut modifier (Cmd vs Ctrl).
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

final RegExp _applePlatform =
    RegExp(r'mac|iphone|ipad|ipod|^ios$', caseSensitive: false);

/// Whether [navigator] reports an Apple platform (macOS, iOS, iPadOS), where
/// the primary shortcut modifier is Cmd (`metaKey`) instead of Ctrl.
///
/// The most specific hint wins: `navigator.userAgentData.platform` (Client
/// Hints, e.g. `macOS`), then the legacy `navigator.platform` (`MacIntel`,
/// `iPhone`), then the user agent string.
bool isMacLikePlatform(web.Navigator navigator) {
  try {
    final data = (navigator as JSObject)['userAgentData'];
    if (data != null && data.isA<JSObject>()) {
      final platform = (data as JSObject)['platform'];
      if (platform != null && platform.isA<JSString>()) {
        final value = (platform as JSString).toDart;
        if (value.isNotEmpty) return _applePlatform.hasMatch(value);
      }
    }
  } catch (_) {
    // A non-standard navigator: fall through to the legacy fields.
  }
  try {
    final platform = navigator.platform;
    if (platform.isNotEmpty) return _applePlatform.hasMatch(platform);
  } catch (_) {
    // Removed `navigator.platform`: use the user agent.
  }
  return RegExp(r'Mac|iPhone|iPad|iPod', caseSensitive: false)
      .hasMatch(navigator.userAgent);
}
