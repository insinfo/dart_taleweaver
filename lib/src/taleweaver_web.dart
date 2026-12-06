/// Browser-only exports requiring `dart:js_interop` and `package:web`.
library;

export 'core/accessibility/dom_mirror.dart';
export 'core/accessibility/dom_mirror_reconciler.dart';
export 'core/digital/browser_selection_bridge.dart';
export 'core/digital/cell_clip.dart';
export 'core/digital/decorate_dom_web.dart';
export 'core/digital/decoration_pointer_dom.dart';
export 'core/digital/widget_caret_dom.dart';
export 'core/print/decoration_overlay.dart';
export 'core/print/dom_mirror_cache.dart';
export 'core/print/dom_mirror_host.dart';
export 'core/print/dom_mirror_selection.dart';
export 'core/print/print_editor_dom_binding.dart';
export 'core/print/canvas_measurer.dart';
export 'core/print/image_cache.dart';
export 'core/print/offscreen_surface.dart';
export 'core/digital/digital_editor_host.dart';
export 'core/digital/digital_editor_host_config.dart';
export 'core/digital/platform_modifier.dart';
export 'core/digital/dom_browser_reconciler.dart';
export 'core/digital/render_to_dom.dart';
export 'core/digital/word_editor.dart';
export 'core/digital/word_editor_js.dart';
export 'core/print/canvas_renderer.dart'
    hide
        commentHighlightFill,
        activeCommentHighlightFill,
        suggestionHighlightFill,
        activeSuggestionHighlightFill;
export 'core/print/canvas_shaper.dart';
export 'yjs/websocket_provider.dart';
