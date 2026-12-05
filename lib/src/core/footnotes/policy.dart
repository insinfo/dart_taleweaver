/// Document-level footnote numbering policy (port of `footnotes/policy.ts`).
library;

import '../state/state.dart';
import 'types.dart';

const FootnoteNumberingPolicy defaultFootnoteNumberingPolicy =
    FootnoteNumberingPolicy(reset: 'continuous', format: 'decimal');

const Set<String> _validResets = {
  'continuous',
  'restart-per-section',
  'restart-per-page',
};

const Set<String> _validFormats = {
  'decimal',
  'lower-roman',
  'upper-roman',
  'lower-alpha',
  'upper-alpha',
  'symbol',
};

bool isValidFootnoteReset(Object? value) =>
    value is String && _validResets.contains(value);

bool isValidFootnoteFormat(Object? value) =>
    value is String && _validFormats.contains(value);

/// Reads the policy from the root block's raw attrs; invalid/absent fields
/// fall back to defaults.
FootnoteNumberingPolicy documentFootnotePolicy(State state) {
  final root = getBlock(state, state.rootId);
  if (root == null) return defaultFootnoteNumberingPolicy;
  final resetRaw = root.attrs['footnoteNumberingReset'];
  final formatRaw = root.attrs['footnoteNumberingFormat'];
  return FootnoteNumberingPolicy(
    reset: isValidFootnoteReset(resetRaw)
        ? resetRaw as String
        : defaultFootnoteNumberingPolicy.reset,
    format: isValidFootnoteFormat(formatRaw)
        ? formatRaw as String
        : defaultFootnoteNumberingPolicy.format,
  );
}
