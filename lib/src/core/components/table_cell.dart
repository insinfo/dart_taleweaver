/// Table cell component.
///
/// Port of `components/table-cell.ts`.
library;

import '../render/block_view.dart';
import '../render/layout_metadata.dart';
import '../render/render_node.dart';
import '../state/table_cell_span.dart';
import '../styles/length.dart';
import '../styles/style.dart';
import 'component_definition.dart';

class TableCellComponent implements ContainerComponentDefinition {
  @override
  final String type = 'table-cell';
  @override
  final String kind = 'container';

  const TableCellComponent();

  @override
  RenderNode render(
    covariant ContainerBlockView view,
    RenderContext context,
    List<RenderNode> childRenderNodes,
  ) {
    final rowSpan = spanValue(view.attrs['rowSpan']);
    final colSpan = spanValue(view.attrs['colSpan']);

    final metadata = (rowSpan != null || colSpan != null)
        ? LayoutBoxMetadata(rowSpan: rowSpan, colSpan: colSpan)
        : null;

    return createElementBox(
      view.id.value,
      tableCellStyleFor(view.attrs),
      childRenderNodes,
      metadata,
    );
  }
}

const tableCellComponent = TableCellComponent();

const double _defaultBorderWidth = 1.0;
const String _defaultBorderColor = '#dadce0';
final RegExp _cellHex = RegExp(r'^#[0-9a-fA-F]{6}$');

/// The cell's box style: the default light grid plus Word cell formatting
/// stored on the block (`shading`, `borders`, `verticalAlign`, `cellWidth`;
/// see `state/ops/table_formatting.dart`). Border widths are stored in points
/// and rendered in CSS px.
Style tableCellStyleFor(Map<String, dynamic> attrs) {
  ({double width, BorderStyle style, String color}) side(String name) {
    final raw = attrs['borders'];
    final value = raw is Map ? raw[name] : null;
    if (value is! Map) {
      return (
        width: _defaultBorderWidth,
        style: BorderStyle.solid,
        color: _defaultBorderColor
      );
    }
    if (value['style'] == 'none') {
      return (width: 0, style: BorderStyle.none, color: _defaultBorderColor);
    }
    final width = value['width'];
    final color = value['color'];
    return (
      width: width is num && width.isFinite && width > 0
          ? (width * 96 / 72 * 100).roundToDouble() / 100
          : _defaultBorderWidth,
      style: BorderStyle.solid,
      color: color is String && _cellHex.hasMatch(color)
          ? color
          : _defaultBorderColor,
    );
  }

  final top = side('top');
  final bottom = side('bottom');
  final left = side('left');
  final right = side('right');
  final shading = attrs['shading'];
  final align = switch (attrs['verticalAlign']) {
    'middle' => VerticalAlign.middle,
    'bottom' => VerticalAlign.bottom,
    _ => null,
  };
  final width = attrs['cellWidth'];
  return Style(
    display: Display.tableCell,
    inlineSize: width is num && width.isFinite && width > 0 && width <= 100
        ? Length.percent(width.toDouble())
        : null,
    backgroundColor:
        shading is String && _cellHex.hasMatch(shading) ? shading : null,
    verticalAlign: align,
    borderBlockStartWidth: top.width,
    borderBlockEndWidth: bottom.width,
    borderInlineStartWidth: left.width,
    borderInlineEndWidth: right.width,
    borderBlockStartStyle: top.style,
    borderBlockEndStyle: bottom.style,
    borderInlineStartStyle: left.style,
    borderInlineEndStyle: right.style,
    borderBlockStartColor: top.color,
    borderBlockEndColor: bottom.color,
    borderInlineStartColor: left.color,
    borderInlineEndColor: right.color,
    paddingBlockStart: Length.px(4),
    paddingBlockEnd: Length.px(4),
    paddingInlineStart: Length.px(8),
    paddingInlineEnd: Length.px(8),
  );
}
