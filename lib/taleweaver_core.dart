/// Pure-Dart (VM/Flutter/CLI-safe) API surface of Taleweaver.
///
/// Contains all platform-independent core, state, operations, cursor, layout,
/// print geometry, pure digital mappers/reconcilers, accessibility tree, and
/// Yjs CRDT modules without `dart:js_interop` or `package:web` dependencies.
library taleweaver_core;

// ---------------------------------------------------------------------------
// URL Safety
// ---------------------------------------------------------------------------
export 'src/core/url_safety.dart';

// ---------------------------------------------------------------------------
// Performance Tracing
// ---------------------------------------------------------------------------
export 'src/core/perf/perf_trace.dart';

// ---------------------------------------------------------------------------
// Styles
// ---------------------------------------------------------------------------
export 'src/core/styles/color.dart';
export 'src/core/styles/font_size_units.dart';
export 'src/core/styles/length.dart';
export 'src/core/styles/tab_stops.dart';

// ---------------------------------------------------------------------------
// State — types and access primitives
// ---------------------------------------------------------------------------
export 'src/core/state/block_id.dart';
export 'src/core/state/attrs.dart';
export 'src/core/state/inline_content.dart';
export 'src/core/state/block.dart';
export 'src/core/state/block_position.dart';
export 'src/core/state/page_config.dart';
export 'src/core/state/block_kinds.dart';
export 'src/core/state/block_schema.dart';
export 'src/core/state/drawing.dart';
export 'src/core/state/tw_doc.dart';
export 'src/core/state/tw_undo_manager.dart';
export 'src/core/state/snapshot.dart';
export 'src/core/state/state.dart';
export 'src/core/state/collab.dart';
export 'src/core/state/extract_text.dart';
export 'src/core/state/block_traversal.dart';
export 'src/core/state/document_order.dart';
export 'src/core/state/find_matches.dart';
export 'src/core/state/history.dart';
export 'src/core/state/list_defs.dart';
export 'src/core/state/named_styles.dart';
export 'src/core/components/paragraph_format_attrs.dart';
export 'src/core/styles/line_height_rule.dart';
export 'src/core/numbering/multilevel_presets.dart';
export 'src/core/state/table_context.dart';
export 'src/core/state/build_document_from_tree.dart';
export 'src/core/state/active_formatting.dart';
export 'src/core/state/word_count.dart';
export 'src/core/state/bookmarks.dart';
export 'src/core/state/break_tags.dart';
export 'src/core/state/break_suggestions.dart';
export 'src/core/state/paragraph_neighbour.dart';
export 'src/core/state/embed_markers.dart';
export 'src/core/state/mark_attrs.dart';
export 'src/core/state/mark_ranges.dart';
export 'src/core/state/one_shot_attrs.dart';
export 'src/core/state/clone_pasted_subtree.dart';
export 'src/core/state/position_mapping.dart';
export 'src/core/state/suggestions.dart';
export 'src/core/state/comments.dart';
export 'src/core/state/serialize/base64.dart';
export 'src/core/state/serialize/document_serializer.dart';
export 'src/core/state/serialize/binary_serializer.dart';
export 'src/core/state/serialize/docx_serializer.dart';
export 'src/core/state/serialize/fragment_clip.dart';
export 'src/core/state/serialize/html_node.dart';
export 'src/core/state/serialize/html_encode.dart';
export 'src/core/state/serialize/html_decode.dart';
export 'src/core/state/serialize/html_serializer.dart';
export 'src/core/state/serialize/json_serializer.dart';
export 'src/core/state/serialize/quill_delta_codec.dart';
export 'src/core/state/serialize/serializer_registry.dart';

// Layer-3 document operations.
export 'src/core/state/ops/apply_attrs.dart';
export 'src/core/state/ops/delete_range.dart';
export 'src/core/state/ops/extract_fragment.dart';
export 'src/core/state/ops/insert_block.dart';
export 'src/core/state/ops/insert_blocks_after.dart';
export 'src/core/state/ops/insert_fragment.dart';
export 'src/core/state/ops/insert_inline_image.dart' hide inlineImageEmbedType;
export 'src/core/state/ops/insert_items.dart';
export 'src/core/state/ops/insert_line_break.dart';
export 'src/core/state/ops/insert_new_blocks.dart';
export 'src/core/state/ops/insert_page_field.dart';
export 'src/core/state/page_field.dart';
export 'src/core/print/layout/field_convergence.dart';
export 'src/core/print/layout/template_layout.dart';
export 'src/core/state/ops/insert_tab.dart';
export 'src/core/state/ops/insert_text.dart';
export 'src/core/state/ops/merge_blocks.dart';
export 'src/core/state/ops/remove_block.dart';
export 'src/core/state/ops/replace_range.dart';
export 'src/core/state/ops/set_block_attrs.dart';
export 'src/core/state/ops/set_block_type.dart';
export 'src/core/state/ops/split_block.dart';
export 'src/core/state/ops/suggestion_ops.dart';
export 'src/core/state/ops/bookmark_ops.dart';
export 'src/core/state/ops/table_formatting.dart';
export 'src/core/state/document_properties.dart';
export 'src/core/digital/word_pdf_export.dart';

// ---------------------------------------------------------------------------
// Geometry-free cursor
// ---------------------------------------------------------------------------
export 'src/core/cursor/cursor_ops.dart';
export 'src/core/cursor/grapheme_utils.dart';
export 'src/core/cursor/object_range.dart';
export 'src/core/cursor/object_selection.dart';
export 'src/core/cursor/paragraph_mark.dart';
export 'src/core/cursor/selection.dart' hide selectionsEqual;

// ---------------------------------------------------------------------------
// Footnotes & Decorations
// ---------------------------------------------------------------------------
export 'src/core/footnotes/index.dart';
export 'src/core/footnotes/endnotes.dart';
export 'src/core/state/section_layout.dart';
export 'src/core/decorations/index.dart';

// ---------------------------------------------------------------------------
// Text layout core
// ---------------------------------------------------------------------------
export 'src/core/layout/graphemes.dart';
export 'src/core/layout/mat2d.dart';
export 'src/core/layout/mock_shaper.dart';
export 'src/core/layout/text_measurer.dart';
export 'src/core/layout/text_intrinsic.dart';
export 'src/core/layout/hyphenator.dart';
export 'src/core/layout/liang_hyphenator.dart';
export 'src/core/layout/hyphenation_en_us.dart';
export 'src/core/layout/hyphenation_pt_br.dart';
export 'src/core/layout/hyphenator_registry.dart';
export 'src/core/layout/text_shaper.dart';
export 'src/core/layout/text_spacing.dart';
export 'src/core/layout/text_clusters.dart';
export 'src/core/layout/text_tokenize.dart';
export 'src/core/layout/text_transform.dart';
export 'src/core/layout/uax14/index.dart';
export 'src/core/layout/uax9/index.dart';

// ---------------------------------------------------------------------------
// Geometry-free editor state, Editor shell, extensions & proposals
// ---------------------------------------------------------------------------
export 'src/core/editor/anchors.dart';
export 'src/core/editor/atomic_marks.dart';
export 'src/core/editor/block_parent_lookup.dart';
export 'src/core/editor/document_change.dart';
export 'src/core/editor/document_io.dart';
export 'src/core/editor/edit.dart';
export 'src/core/editor/editor.dart';
export 'src/core/editor/editor_action.dart';
export 'src/core/editor/editor_state.dart';
export 'src/core/editor/page_layout_actions.dart';
export 'src/core/editor/extensions.dart';
export 'src/core/editor/find_session.dart';
export 'src/core/editor/foreign_change.dart';
export 'src/core/editor/inline_format_keys.dart';
export 'src/core/editor/mapping_log.dart';
export 'src/core/editor/proposals.dart';
export 'src/core/editor/reconcile_foreign_change.dart';
export 'src/core/editor/typing_attrs.dart';

// ---------------------------------------------------------------------------
// Print layout geometry & platform-agnostic adapters
// ---------------------------------------------------------------------------
export 'src/core/print/layout/layout_box.dart';
export 'src/core/print/layout/physicalize_vertical.dart';
export 'src/core/print/layout/page_box.dart';
export 'src/core/print/layout/page_config.dart';
export 'src/core/print/layout/ifc.dart';
export 'src/core/print/layout/ifc_bidi.dart';
export 'src/core/print/layout/ifc_state.dart';
export 'src/core/print/layout/wrap_incremental.dart';
export 'src/core/print/layout/fragmentation.dart';
export 'src/core/print/layout/layout_reuse.dart';
export 'src/core/print/layout/bfc.dart';
export 'src/core/print/layout/pagination.dart';
export 'src/core/print/layout/table_grid.dart';
export 'src/core/print/layout/table_column_sizing.dart';
export 'src/core/print/layout/table_layout.dart';
export 'src/core/print/layout/layout_driver.dart';
export 'src/core/print/layout/pdf_outline.dart';
export 'src/core/print/layout/resolve_goto_destination.dart';
export 'src/core/print/layout/ifc_align.dart';
export 'src/core/print/layout/table_cell_at_point.dart';
export 'src/core/print/layout/page_of_field_target.dart';
export 'src/core/print/layout/bfc_establishment.dart';
export 'src/core/print/layout/abs_pos_context.dart';
export 'src/core/print/layout/transform_matrix.dart';
export 'src/core/print/layout/stacking_order.dart';
export 'src/core/print/cursor/cursor_dev_mode.dart';
export 'src/core/print/key_handler.dart';
export 'src/core/print/decoration_geometry.dart';
export 'src/core/print/font_config.dart';
export 'src/core/print/dom_mirror_fingerprint.dart';
export 'src/core/print/decoration_overlay_model.dart';
export 'src/core/print/paint_cache.dart';
export 'src/core/print/canvas_export.dart';
export 'src/core/print/cursor/hit_test.dart';
export 'src/core/print/cursor/line_navigation.dart';
export 'src/core/print/cursor/visual_motion.dart';
export 'src/core/print/cursor/comment_rects.dart';
export 'src/core/print/cursor/suggestion_rects.dart';
export 'src/core/digital/computed_style_to_css.dart';
export 'src/core/digital/decorate_dom.dart';
export 'src/core/digital/html_parser.dart';
export 'src/core/digital/map_before_input.dart';
export 'src/core/digital/map_digital_key.dart';
export 'src/core/digital/editor_controller.dart';
export 'src/core/digital/dom_reconciler.dart';
export 'src/core/digital/rich_clipboard.dart';
export 'src/core/digital/selected_paragraphs.dart';
export 'src/core/digital/selection_bridge.dart';
export 'src/core/render/render.dart';
export 'src/core/render/resolve_cross_reference.dart';
export 'src/core/render/collect_cross_references.dart';
export 'src/core/render/footnote_numbering.dart';
export 'src/core/render/render_pipeline.dart';
export 'src/core/render/footnote_marker.dart';
export 'src/core/render/cross_reference_atom.dart';
export 'src/core/accessibility/accessibility.dart';
export 'src/core/cascade/attr_registry.dart';
export 'src/core/cascade/cascade_bodies.dart';
export 'src/core/cascade/cascade_embed_contents.dart';
export 'src/core/cascade/cascade_template_contents.dart';
export 'src/core/components/component_registry.dart';

// ---------------------------------------------------------------------------
// PDF Exporter (pure Dart)
// ---------------------------------------------------------------------------
export 'src/pdf/index.dart' hide PdfOutlineNode;

// ---------------------------------------------------------------------------
// Yjs-compatible shared types
// ---------------------------------------------------------------------------
export 'src/yjs/doc.dart';
export 'src/yjs/events.dart';
export 'src/yjs/types.dart';
export 'src/yjs/ids.dart';
export 'src/yjs/encoding.dart';
export 'src/yjs/id.dart';
export 'src/yjs/structs.dart';
export 'src/yjs/update_codec.dart';
export 'src/yjs/relative_position.dart';
export 'src/yjs/undo_manager.dart';
export 'src/yjs/snapshot.dart';
export 'src/yjs/awareness.dart';
export 'src/yjs/collaboration.dart';
export 'src/yjs/meta.dart';
export 'src/yjs/renderer.dart';
export 'src/yjs/diff_renderer.dart';
