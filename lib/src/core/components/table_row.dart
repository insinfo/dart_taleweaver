/// Table row component.
///
/// Port of `components/table-row.ts`.
library;

import '../render/block_view.dart';
import '../render/render_node.dart';
import '../styles/length.dart';
import '../styles/style.dart';
import 'component_definition.dart';

class TableRowComponent implements ContainerComponentDefinition {
  @override
  final String type = 'table-row';
  @override
  final String kind = 'container';

  const TableRowComponent();

  @override
  RenderNode render(
    covariant ContainerBlockView view,
    RenderContext context,
    List<RenderNode> childRenderNodes,
  ) {
    return createElementBox(
      view.id.value,
      _rowStyle(view.attrs['rowHeight']),
      childRenderNodes,
    );
  }
}

const tableRowComponent = TableRowComponent();

/// Word row height "pelo menos" (`rowHeight`, points): a minimum block size.
/// Browsers treat a table row's `block-size` as a minimum; the print table FC
/// reads `min-block-size`.
Style _rowStyle(dynamic heightPt) {
  if (heightPt is! num || !heightPt.isFinite || heightPt <= 0) {
    return const Style(display: Display.tableRow);
  }
  final px = Length.px((heightPt * 96 / 72 * 100).roundToDouble() / 100);
  return Style(display: Display.tableRow, blockSize: px, minBlockSize: px);
}
