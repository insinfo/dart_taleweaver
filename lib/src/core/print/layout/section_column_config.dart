/// Section-level multi-column configuration resolution.
///
/// Port of `packages/print/src/layout/section-column-config.ts` and
/// `packages/print/src/layout/column-config.ts`.
library;

import '../../render/layout_metadata.dart';
import '../../styles/column_config.dart';
import '../../styles/style.dart';

export '../../styles/column_config.dart'
    show
        ColumnConfig,
        ColumnRule,
        columnConfigsEqual,
        columnRulesEqual,
        defaultColumnConfig,
        defaultColumnGap;

bool _isNonNegative(Object? value) =>
    value is num && value.isFinite && value >= 0;

BorderStyle? _parseBorderStyle(Object? raw) {
  if (raw is BorderStyle) return raw;
  if (raw is String) {
    return switch (raw) {
      'none' => BorderStyle.none,
      'solid' => BorderStyle.solid,
      'dashed' => BorderStyle.dashed,
      'dotted' => BorderStyle.dotted,
      _ => null,
    };
  }
  return null;
}

/// Sentinel returned when a raw `columnRule` override is invalid and should
/// keep the doc default's rule.
class _InvalidRule {
  const _InvalidRule();
}

const _invalidRule = _InvalidRule();

Object? _resolveColumnRule(Object? raw) {
  if (raw == null) return null;
  if (raw is ColumnRule) {
    if (_isNonNegative(raw.width)) return raw;
    return _invalidRule;
  }
  if (raw is Map) {
    final width = raw['width'];
    final style = _parseBorderStyle(raw['style']);
    final color = raw['color'];
    if (!_isNonNegative(width) || style == null || color is! String) {
      return _invalidRule;
    }
    return ColumnRule(
      width: (width as num).toDouble(),
      style: style,
      color: color,
    );
  }
  return _invalidRule;
}

/// Resolve a section's effective [ColumnConfig] from [docDefault] plus stamped
/// [sectionMetadata].
///
/// Invalid values are ignored so [docDefault] wins:
/// - `columnCount`: finite number with `floor() >= 1`.
/// - `columnGap`: finite number `>= 0`.
/// - `columnRule`: valid [ColumnRule] or map `{width, style, color}`, or
///   explicit `null` (when key is present in attrs).
ColumnConfig resolveColumnConfig(
  ColumnConfig docDefault,
  LayoutBoxMetadata? sectionMetadata,
) {
  if (sectionMetadata == null) return docDefault;

  var columnCount = docDefault.columnCount;
  final rawCount = sectionMetadata.columnCount;
  if (rawCount is num && rawCount.isFinite) {
    final floored = rawCount.floor();
    if (floored >= 1) {
      columnCount = floored;
    }
  }

  final columnGap = _isNonNegative(sectionMetadata.columnGap)
      ? (sectionMetadata.columnGap as num).toDouble()
      : docDefault.columnGap;

  final rawRule = sectionMetadata.columnRule;
  final ColumnRule? columnRule;
  if (rawRule == null) {
    columnRule = docDefault.columnRule;
  } else {
    final parsed = _resolveColumnRule(rawRule);
    columnRule = identical(parsed, _invalidRule)
        ? docDefault.columnRule
        : parsed as ColumnRule?;
  }

  return ColumnConfig(
    columnCount: columnCount,
    columnGap: columnGap,
    columnRule: columnRule,
  );
}

/// Resolve a section's effective [ColumnConfig] directly from a section block's
/// open-schema [attrs] map.
ColumnConfig resolveColumnConfigFromAttrs(
  ColumnConfig docDefault,
  Map<String, dynamic> attrs,
) {
  if (attrs.isEmpty) return docDefault;

  var columnCount = docDefault.columnCount;
  final rawCount = attrs['columnCount'];
  if (rawCount is num && rawCount.isFinite) {
    final floored = rawCount.floor();
    if (floored >= 1) {
      columnCount = floored;
    }
  }

  final columnGap = _isNonNegative(attrs['columnGap'])
      ? (attrs['columnGap'] as num).toDouble()
      : docDefault.columnGap;

  final ColumnRule? columnRule;
  if (!attrs.containsKey('columnRule')) {
    columnRule = docDefault.columnRule;
  } else {
    final parsed = _resolveColumnRule(attrs['columnRule']);
    columnRule = identical(parsed, _invalidRule)
        ? docDefault.columnRule
        : parsed as ColumnRule?;
  }

  return ColumnConfig(
    columnCount: columnCount,
    columnGap: columnGap,
    columnRule: columnRule,
  );
}

/// Compute the per-column inline size (track width) for [contentInlineSize]
/// divided into [config.columnCount] tracks separated by [config.columnGap].
double computeTrackInlineSize(double contentInlineSize, ColumnConfig config) {
  final count = config.columnCount < 1 ? 1 : config.columnCount;
  if (count == 1) return contentInlineSize;
  final totalGaps = (count - 1) * config.columnGap;
  final track = (contentInlineSize - totalGaps) / count;
  return track > 0 ? track : 0.0;
}
