/// Section-level page-geometry resolution.
///
/// Port of `packages/print/src/layout/section-page-config.ts`.
library;

import '../../render/layout_metadata.dart';
import '../../state/page_config.dart';
import 'page_config.dart';

bool _isPositiveSize(Object? value) =>
    value is num && value.isFinite && value > 0;

bool _isNonNegative(Object? value) =>
    value is num && value.isFinite && value >= 0;

/// Converts a state-level [PageConfig] to a print-level [PrintLayoutConfig].
PrintLayoutConfig printLayoutConfigFromPageConfig(
  PageConfig config, {
  double pageGap = 24,
}) {
  return PrintLayoutConfig(
    pageSize: PrintPageSize(config.width, config.height),
    margins: PrintPageMargins(
      top: config.margins.top,
      right: config.margins.right,
      bottom: config.margins.bottom,
      left: config.margins.left,
    ),
    pageGap: pageGap,
  );
}

/// Deep-equal two [PrintLayoutConfig]s over their scalar and margin fields.
bool pageConfigsEqual(PrintLayoutConfig a, PrintLayoutConfig b) {
  return a.pageSize.width == b.pageSize.width &&
      a.pageSize.height == b.pageSize.height &&
      a.pageGap == b.pageGap &&
      a.margins.top == b.margins.top &&
      a.margins.right == b.margins.right &&
      a.margins.bottom == b.margins.bottom &&
      a.margins.left == b.margins.left;
}

PrintPageMargins _mergeMargins(PrintPageMargins base, Object? rawMargins) {
  if (rawMargins is PrintPageMargins) {
    return PrintPageMargins(
      top: _isNonNegative(rawMargins.top) ? rawMargins.top : base.top,
      right: _isNonNegative(rawMargins.right) ? rawMargins.right : base.right,
      bottom:
          _isNonNegative(rawMargins.bottom) ? rawMargins.bottom : base.bottom,
      left: _isNonNegative(rawMargins.left) ? rawMargins.left : base.left,
    );
  }
  if (rawMargins is PageMargins) {
    return PrintPageMargins(
      top: _isNonNegative(rawMargins.top) ? rawMargins.top : base.top,
      right: _isNonNegative(rawMargins.right) ? rawMargins.right : base.right,
      bottom:
          _isNonNegative(rawMargins.bottom) ? rawMargins.bottom : base.bottom,
      left: _isNonNegative(rawMargins.left) ? rawMargins.left : base.left,
    );
  }
  if (rawMargins is Map) {
    final top = rawMargins['top'] ?? rawMargins['blockStart'];
    final bottom = rawMargins['bottom'] ?? rawMargins['blockEnd'];
    final left = rawMargins['left'] ?? rawMargins['inlineStart'];
    final right = rawMargins['right'] ?? rawMargins['inlineEnd'];
    return PrintPageMargins(
      top: _isNonNegative(top) ? (top as num).toDouble() : base.top,
      right: _isNonNegative(right) ? (right as num).toDouble() : base.right,
      bottom: _isNonNegative(bottom) ? (bottom as num).toDouble() : base.bottom,
      left: _isNonNegative(left) ? (left as num).toDouble() : base.left,
    );
  }
  return base;
}

/// Resolve a section's effective [PrintLayoutConfig] from [docWide] plus
/// stamped [sectionMetadata].
///
/// Invalid values are ignored (falling back to [docWide]). If the resolved
/// content width or height would be `<= 0`, returns [docWide] unchanged.
PrintLayoutConfig resolveSectionPageConfig(
  PrintLayoutConfig docWide,
  LayoutBoxMetadata? sectionMetadata, {
  bool? landscape,
}) {
  if (sectionMetadata == null && landscape == null) {
    return docWide;
  }

  var width = _isPositiveSize(sectionMetadata?.pageInlineSize)
      ? (sectionMetadata!.pageInlineSize as num).toDouble()
      : docWide.pageSize.width;
  var height = _isPositiveSize(sectionMetadata?.pageBlockSize)
      ? (sectionMetadata!.pageBlockSize as num).toDouble()
      : docWide.pageSize.height;

  if (landscape == true && width < height) {
    final tmp = width;
    width = height;
    height = tmp;
  } else if (landscape == false && width > height) {
    final tmp = width;
    width = height;
    height = tmp;
  }

  final gap = _isNonNegative(sectionMetadata?.pageGap)
      ? (sectionMetadata!.pageGap as num).toDouble()
      : docWide.pageGap;

  final margins = _mergeMargins(docWide.margins, sectionMetadata?.pageMargins);

  final resolved = PrintLayoutConfig(
    pageSize: PrintPageSize(width, height),
    margins: margins,
    pageGap: gap,
  );
  if (resolved.contentWidth <= 0 || resolved.contentHeight <= 0) {
    return docWide;
  }
  return resolved;
}

/// Resolve a section's effective [PrintLayoutConfig] directly from a section
/// block's open-schema [attrs] map (supporting `pageInlineSize`/`pageWidth`,
/// `pageBlockSize`/`pageHeight`, `landscape`, `pageMargins`, and `pageGap`).
PrintLayoutConfig resolveSectionPageConfigFromAttrs(
  PrintLayoutConfig docWide,
  Map<String, dynamic> attrs,
) {
  if (attrs.isEmpty) return docWide;

  final rawWidth =
      attrs['pageInlineSize'] ?? attrs['pageWidth'] ?? attrs['width'];
  final rawHeight =
      attrs['pageBlockSize'] ?? attrs['pageHeight'] ?? attrs['height'];
  final rawGap = attrs['pageGap'];
  final rawMargins = attrs['pageMargins'] ?? attrs['margins'];
  final rawLandscape = attrs['landscape'];

  var width = _isPositiveSize(rawWidth)
      ? (rawWidth as num).toDouble()
      : docWide.pageSize.width;
  var height = _isPositiveSize(rawHeight)
      ? (rawHeight as num).toDouble()
      : docWide.pageSize.height;

  if (rawLandscape is bool) {
    if (rawLandscape && width < height) {
      final tmp = width;
      width = height;
      height = tmp;
    } else if (!rawLandscape && width > height) {
      final tmp = width;
      width = height;
      height = tmp;
    }
  }

  final gap =
      _isNonNegative(rawGap) ? (rawGap as num).toDouble() : docWide.pageGap;
  final margins = _mergeMargins(docWide.margins, rawMargins);

  final resolved = PrintLayoutConfig(
    pageSize: PrintPageSize(width, height),
    margins: margins,
    pageGap: gap,
  );
  if (resolved.contentWidth <= 0 || resolved.contentHeight <= 0) {
    return docWide;
  }
  return resolved;
}
