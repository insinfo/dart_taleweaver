/// Comment models.
library;

import 'block_position.dart';
import 'document_order.dart';
import 'inline_content.dart';
import 'state.dart';
import 'tw_doc.dart';

class CommentId {
  final String value;
  const CommentId(this.value);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CommentId &&
          runtimeType == other.runtimeType &&
          value == other.value;

  @override
  int get hashCode => value.hashCode;
}

const commentStartEmbedType = 'comment-start';
const commentEndEmbedType = 'comment-end';

class CommentReply {
  final String id;
  final String author;
  final String body;
  final int createdAt;

  const CommentReply({
    required this.id,
    required this.author,
    required this.body,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'author': author,
        'body': body,
        'createdAt': createdAt,
      };
}

class CommentRecord {
  final CommentId id;
  final String author;
  final String body;
  final int createdAt;
  final List<CommentReply> replies;
  final bool resolved;

  const CommentRecord({
    required this.id,
    required this.author,
    required this.body,
    required this.createdAt,
    required this.replies,
    required this.resolved,
  });
}

void writeCommentRecordInTx(TwDoc doc, CommentRecord record) {
  doc.comments[record.id.value] = {
    'id': record.id.value,
    'author': record.author,
    'body': record.body,
    'createdAt': record.createdAt,
    'replies': [],
    'resolved': record.resolved,
  };
}

/// A comment thread combined with its RANGE, resolved from the marker scan
/// (upstream `ResolvedComment`). For an orphaned comment the positions are
/// still concrete (defensive fill — consumers skip them).
class ResolvedComment extends CommentRecord {
  final CommentRange range;

  const ResolvedComment({
    required super.id,
    required super.author,
    required super.body,
    required super.createdAt,
    required super.replies,
    required super.resolved,
    required this.range,
  });
}

/// Every comment record with its resolved range, in the `comments` map's
/// order. A record whose markers are entirely absent gets the degenerate
/// orphaned range pinned at the document origin.
List<ResolvedComment> getComments(State state) {
  final rangeIndex = buildCommentRangeIndex(state);
  final out = <ResolvedComment>[];
  for (final entry in state.doc.comments.entries) {
    final raw = entry.value;
    final id = CommentId(entry.key);
    final range = rangeIndex[id] ??
        CommentRange(
          start: Position(blockId: state.rootId, offset: 0),
          end: Position(blockId: state.rootId, offset: 0),
          orphaned: true,
        );
    out.add(ResolvedComment(
      id: id,
      author: raw['author'],
      body: raw['body'],
      createdAt: raw['createdAt'],
      replies: List<CommentReply>.unmodifiable(
          ((raw['replies'] as List?) ?? const []).map((r) => CommentReply(
                id: r['id'],
                author: r['author'],
                body: r['body'],
                createdAt: r['createdAt'],
              ))),
      resolved: raw['resolved'] == true,
      range: range,
    ));
  }
  return List<ResolvedComment>.unmodifiable(out);
}

/// Scanned anchored range of a comment.
class CommentRange {
  final Position start;
  final Position end;
  final bool orphaned;

  const CommentRange({
    required this.start,
    required this.end,
    this.orphaned = false,
  });
}

/// Scan all trees once to resolve every comment's start/end marker range.
Map<CommentId, CommentRange> buildCommentRangeIndex(Document document) {
  final tallies = <String, _MarkerTally>{};

  // `seq` numbers every comment marker in document order, so the
  // start-before-end check of a pair needs no cross-block position compare.
  var seq = 0;
  for (final block in iterateAllBlocksInDocumentOrder(document)) {
    final content = block.inlineContent;
    if (content == null) continue;
    var offset = 0;
    for (final item in content.items) {
      if (item is EmbedItem) {
        final cid = item.properties['commentId'];
        if (cid is String) {
          final isStart = item.embedType == commentStartEmbedType;
          if (isStart || item.embedType == commentEndEmbedType) {
            final tally = tallies.putIfAbsent(cid, _MarkerTally.new);
            if (isStart) {
              tally.startCount++;
              if (tally.start == null) {
                tally.start = Position(blockId: block.id, offset: offset);
                tally.startSeq = seq;
              }
            } else {
              tally.endCount++;
              if (tally.end == null) {
                tally.end = Position(blockId: block.id, offset: offset);
                tally.endSeq = seq;
              }
            }
            seq++;
          }
        }
        offset += 1;
      } else if (item is TextItem) {
        offset += item.text.length;
      }
    }
  }

  final out = <CommentId, CommentRange>{};
  for (final MapEntry(key: id, value: tally) in tallies.entries) {
    final s = tally.start;
    final e = tally.end;
    // A well-formed pair (exactly one start + exactly one end, the start
    // marker strictly before the end marker) is live; a one-sided,
    // duplicated or INVERTED pair is orphaned (port of `deriveRange`). The
    // positions that survive are still reported so callers stay total.
    if (s != null && e != null) {
      final wellFormed = tally.startCount == 1 &&
          tally.endCount == 1 &&
          tally.startSeq < tally.endSeq;
      out[CommentId(id)] =
          CommentRange(start: s, end: e, orphaned: !wellFormed);
    } else if (s != null) {
      out[CommentId(id)] = CommentRange(start: s, end: s, orphaned: true);
    } else if (e != null) {
      out[CommentId(id)] = CommentRange(start: e, end: e, orphaned: true);
    }
  }
  return out;
}

/// Per-comment marker tally of [buildCommentRangeIndex]'s scan.
class _MarkerTally {
  Position? start;
  int startSeq = -1;
  int startCount = 0;
  Position? end;
  int endSeq = -1;
  int endCount = 0;
}
