/// Bounded log of recent document transitions and their [PositionMapping]s.
///
/// Port of `editor/mapping-log.ts`.
library;

import '../state/position_mapping.dart';
import '../state/state.dart';

export '../state/position_mapping.dart' show composeMappings;

/// A bounded log of a controller's recent document transitions and their
/// position mappings, so work computed against an older [Document] (an async
/// decoration pass, a debounced host computation) can be mapped onto the
/// current one.
///
/// [mappingFrom] composes every logged mapping since `document`; it returns
/// `null` when `document` is unknown or has aged out of the log — callers must
/// then treat their positions as unmappable.
abstract class MappingLog {
  /// Record the transition `from → to` (a no-op when the Documents are identical).
  void record(Document from, Document to, PositionMapping mapping);

  /// The mapping from [document] to the latest recorded Document;
  /// [identityMapping] when [document] is the latest; `null` when [document]
  /// is not in the log.
  PositionMapping? mappingFrom(Document document);

  /// Start (or restart) the log at [document] — e.g. on mount or when the
  /// document is replaced.
  void reset(Document document);

  /// The latest [Document] the log knows (`null` before the first record/reset).
  Document? get latest;
}

class _MappingLogEntry {
  final Document from;
  final Document to;
  final PositionMapping mapping;

  const _MappingLogEntry({
    required this.from,
    required this.to,
    required this.mapping,
  });
}

/// Default number of transitions kept (a few seconds of fast typing plus async
/// latency).
const int defaultMappingLogCapacity = 512;

class _MappingLogImpl implements MappingLog {
  final int _capacity;
  final List<_MappingLogEntry> _entries = [];
  Document? _latest;

  _MappingLogImpl(this._capacity);

  @override
  Document? get latest => _latest;

  @override
  void reset(Document document) {
    _entries.clear();
    _latest = document;
  }

  @override
  void record(Document from, Document to, PositionMapping mapping) {
    if (identical(from, to)) return;
    // A record that doesn't continue the chain (document replaced) restarts it.
    if (_latest != null && !identical(from, _latest)) {
      _entries.clear();
    }
    _entries.add(_MappingLogEntry(from: from, to: to, mapping: mapping));
    if (_entries.length > _capacity) {
      _entries.removeRange(0, _entries.length - _capacity);
    }
    _latest = to;
  }

  @override
  PositionMapping? mappingFrom(Document document) {
    if (identical(document, _latest)) return identityMapping;
    final start = _entries.indexWhere((e) => identical(e.from, document));
    if (start < 0) return null;
    return composeMappings(
      [for (var i = start; i < _entries.length; i++) _entries[i].mapping],
    );
  }
}

/// Create a [MappingLog] with the given [capacity].
MappingLog createMappingLog([int capacity = defaultMappingLogCapacity]) =>
    _MappingLogImpl(capacity);
