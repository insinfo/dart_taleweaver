/// The "Lista de vários níveis" gallery presets (Word's list library).
library;

import '../state/list_defs.dart';

/// One multilevel list format of the gallery.
class MultilevelListPreset {
  /// Stable id (`data-testid` suffix, tests).
  final String id;

  /// pt-BR label.
  final String label;

  /// A three-line sample of the markers (`1.`, `1.1.`, `1.1.1.`).
  final List<String> sample;

  /// The nine levels.
  final List<ListLevelConfig> levels;

  const MultilevelListPreset({
    required this.id,
    required this.label,
    required this.sample,
    required this.levels,
  });
}

List<ListLevelConfig> _levels(
  String Function(int level) style,
  String? Function(int level) text,
) =>
    List.unmodifiable([
      for (var i = 0; i < 9; i++)
        ListLevelConfig(
          style: style(i),
          start: 1,
          restart: 'after-break',
          text: text(i),
        ),
    ]);

String _cycle(List<String> styles, int level) => styles[level % styles.length];

/// The gallery, in display order.
final List<MultilevelListPreset> multilevelListPresets = List.unmodifiable([
  MultilevelListPreset(
    id: 'legal',
    label: '1. / 1.1. / 1.1.1.',
    sample: const ['1.', '1.1.', '1.1.1.'],
    levels: _levels(
      (_) => 'decimal',
      (i) => '${[for (var k = 1; k <= i + 1; k++) '%$k'].join('.')}.',
    ),
  ),
  MultilevelListPreset(
    id: 'parenthesis',
    label: '1) / a) / i)',
    sample: const ['1)', 'a)', 'i)'],
    levels: _levels(
      (i) => _cycle(const ['decimal', 'lower-alpha', 'lower-roman'], i),
      (i) => '%${i + 1})',
    ),
  ),
  MultilevelListPreset(
    id: 'outline',
    label: '1. / a. / i.',
    sample: const ['1.', 'a.', 'i.'],
    levels: _levels(
      (i) => _cycle(const ['decimal', 'lower-alpha', 'lower-roman'], i),
      (i) => '%${i + 1}.',
    ),
  ),
  MultilevelListPreset(
    id: 'roman',
    label: 'I. / A. / 1. / a)',
    sample: const ['I.', 'A.', '1.'],
    levels: _levels(
      (i) => _cycle(const [
        'upper-roman',
        'upper-alpha',
        'decimal',
        'lower-alpha',
        'lower-roman',
      ], i),
      (i) => i % 5 == 3 ? '%${i + 1})' : '%${i + 1}.',
    ),
  ),
  MultilevelListPreset(
    id: 'bullets',
    label: '• / ○ / ▪',
    sample: const ['•', '○', '▪'],
    levels: _levels(
      (i) => _cycle(const ['disc', 'circle', 'square'], i),
      (_) => null,
    ),
  ),
]);

/// The preset [id], if any.
MultilevelListPreset? multilevelListPreset(String id) {
  for (final p in multilevelListPresets) {
    if (p.id == id) return p;
  }
  return null;
}
