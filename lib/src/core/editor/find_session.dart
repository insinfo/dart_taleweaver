/// Geometry-free find / replace session shared by every backend.
///
/// Port of `editor/find-session.ts`.
library;

import 'dart:math' as math;

import '../state/block_compare.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/find_matches.dart';
import '../state/position_mapping.dart';
import '../state/state.dart';
import 'editor_action.dart';

/// "n of N" for a find UI: [activeIndex] is `-1` when there is no active match.
class FindStatus {
  final int total;
  final int activeIndex;

  const FindStatus({required this.total, required this.activeIndex});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FindStatus &&
          total == other.total &&
          activeIndex == other.activeIndex;

  @override
  int get hashCode => Object.hash(total, activeIndex);

  @override
  String toString() => 'FindStatus(total: $total, activeIndex: $activeIndex)';
}

const FindStatus _noMatch = FindStatus(total: 0, activeIndex: -1);

/// What a refresh changed: the blocks whose matches (or active flag) must be
/// redrawn, or `null` when everything may have changed.
class FindRefresh {
  final FindStatus status;
  final Set<BlockId>? changedBlocks;

  const FindRefresh({required this.status, required this.changedBlocks});
}

/// A geometry-free find / replace session (Ctrl+F) shared by every backend.
abstract class FindSession {
  bool get active;

  FindStatus start(
    Document document,
    Position caret,
    String query, [
    FindMatchesOptions? options,
  ]);

  FindStatus next();
  FindStatus prev();
  void close();

  FindRefresh refresh(Document document, [PositionMapping? mapping]);

  FindStatus status();
  List<TextMatch> matches();
  int activeIndex();

  EditorAction? replaceActiveAction(String replacement);
  EditorAction? replaceAllAction(String replacement);
}

class _FindSessionImpl implements FindSession {
  ({String text, FindMatchesOptions options})? _query;
  List<TextMatch> _matches = const [];
  int _active = -1;
  ({Position at, int length})? _pendingReplace;

  @override
  bool get active => _query != null;

  @override
  FindStatus status() => _matches.isEmpty
      ? _noMatch
      : FindStatus(total: _matches.length, activeIndex: _active);

  int? _compare(Document document, Position a, Position b) {
    if (a.blockId == b.blockId) return a.offset - b.offset;
    try {
      if (selectionContextOf(document, a.blockId) !=
          selectionContextOf(document, b.blockId)) {
        return null;
      }
      return comparePositions(document, a, b);
    } catch (_) {
      return null;
    }
  }

  int _firstAtOrAfter(Document document, Position pos) {
    var lo = 0;
    var hi = _matches.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      final m = _matches[mid];
      final c = _compare(
          document, Position(blockId: m.blockId, offset: m.start), pos);
      if (c == null) {
        for (var i = 0; i < _matches.length; i++) {
          final x = _matches[i];
          final cmp = _compare(
              document, Position(blockId: x.blockId, offset: x.start), pos);
          if (cmp != null && cmp >= 0) return i;
        }
        return 0;
      }
      if (c >= 0) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return lo < _matches.length ? lo : 0;
  }

  Set<BlockId>? _refreshBlocks(Document document, Set<BlockId> dirty) {
    final q = _query;
    if (q == null) return <BlockId>{};
    final changed = <BlockId>{};
    for (final m in _matches) {
      if (dirty.contains(m.blockId)) changed.add(m.blockId);
    }
    final kept = _matches.where((m) => !dirty.contains(m.blockId)).toList();
    final leaves = <BlockId>[];
    for (final id in dirty) {
      if (getBlock(document, id)?.inlineContent != null) leaves.add(id);
    }
    final found = leaves.isEmpty
        ? const <TextMatch>[]
        : findMatches(
            document,
            q.text,
            FindMatchesOptions(
              caseSensitive: q.options.caseSensitive,
              wholeWord: q.options.wholeWord,
              blockIds: leaves,
            ),
          );
    for (final m in found) {
      changed.add(m.blockId);
    }
    final byBlock = <BlockId, List<TextMatch>>{};
    for (final m in found) {
      (byBlock[m.blockId] ??= <TextMatch>[]).add(m);
    }
    var merged = kept;
    for (final entry in byBlock.entries) {
      final blockId = entry.key;
      final run = entry.value;
      if (run.isEmpty) continue;
      final pos = Position(blockId: blockId, offset: run.first.start);
      var lo = 0;
      var hi = merged.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        final m = merged[mid];
        final c = _compare(
            document, Position(blockId: m.blockId, offset: m.start), pos);
        if (c == null) return null; // cannot order → caller re-finds everything
        if (c < 0) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      merged = [...merged.sublist(0, lo), ...run, ...merged.sublist(lo)];
    }
    _matches = merged;
    return changed;
  }

  @override
  FindStatus start(
    Document document,
    Position caret,
    String text, [
    FindMatchesOptions? options,
  ]) {
    final opts = options ?? const FindMatchesOptions();
    _query = (text: text, options: opts);
    _matches = findMatches(document, text, opts);
    _pendingReplace = null;
    _active = _matches.isEmpty ? -1 : _firstAtOrAfter(document, caret);
    return status();
  }

  @override
  FindStatus next() {
    if (_matches.isEmpty) return _noMatch;
    _active = (_active + 1) % _matches.length;
    return status();
  }

  @override
  FindStatus prev() {
    if (_matches.isEmpty) return _noMatch;
    _active = (_active - 1 + _matches.length) % _matches.length;
    return status();
  }

  @override
  void close() {
    _query = null;
    _matches = const [];
    _active = -1;
    _pendingReplace = null;
  }

  @override
  FindRefresh refresh(Document document, [PositionMapping? mapping]) {
    final q = _query;
    if (q == null) {
      return const FindRefresh(status: _noMatch, changedBlocks: <BlockId>{});
    }
    final prevActive =
        (_active >= 0 && _active < _matches.length) ? _matches[_active] : null;
    Position? target;
    final replaced = _pendingReplace;
    _pendingReplace = null;
    if (mapping != null) {
      if (replaced != null) {
        final p = mapping.map(replaced.at, Assoc.before).position;
        target = p == null
            ? null
            : Position(blockId: p.blockId, offset: p.offset + replaced.length);
      } else if (prevActive != null) {
        target = mapping
            .map(
              Position(blockId: prevActive.blockId, offset: prevActive.start),
              Assoc.before,
            )
            .position;
      }
    }
    Set<BlockId>? changed;
    if (mapping != null && mapping.dirty != null) {
      changed = _refreshBlocks(document, mapping.dirty!);
    }
    if (changed == null) {
      _matches = findMatches(document, q.text, q.options);
    }
    if (_matches.isEmpty) {
      _active = -1;
    } else if (target != null) {
      _active = _firstAtOrAfter(document, target);
    } else {
      _active = math.min(math.max(_active, 0), _matches.length - 1);
    }
    final nowActive =
        (_active >= 0 && _active < _matches.length) ? _matches[_active] : null;
    if (changed != null) {
      if (prevActive != null) changed.add(prevActive.blockId);
      if (nowActive != null) changed.add(nowActive.blockId);
    }
    return FindRefresh(status: status(), changedBlocks: changed);
  }

  @override
  List<TextMatch> matches() => _matches;

  @override
  int activeIndex() => _active;

  @override
  EditorAction? replaceActiveAction(String replacement) {
    if (_active < 0 || _active >= _matches.length) return null;
    final m = _matches[_active];
    _pendingReplace = (
      at: Position(blockId: m.blockId, offset: m.start),
      length: replacement.length,
    );
    return ReplaceMatchAction(m, replacement);
  }

  @override
  EditorAction? replaceAllAction(String replacement) {
    if (_matches.isEmpty) return null;
    return ReplaceAllAction(List<TextMatch>.of(_matches), replacement);
  }
}

/// Create a new [FindSession].
FindSession createFindSession() => _FindSessionImpl();
