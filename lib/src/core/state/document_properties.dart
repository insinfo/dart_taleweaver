/// Document properties (Word **Arquivo › Informações › Propriedades**).
///
/// Stored as plain JSON on the document root under `documentProperties`, so
/// they travel with undo/redo, collaboration and every serializer; DOCX maps
/// them to the `docProps/core.xml` package part (Dublin Core).
library;

import 'block_schema.dart';
import 'state.dart';

const String documentPropertiesAttr = 'documentProperties';

/// The core properties Word shows in the document-properties panel.
class DocumentProperties {
  final String title;
  final String author;
  final String subject;
  final String keywords;
  final String description;
  final String lastModifiedBy;
  final String created;
  final String modified;

  const DocumentProperties({
    this.title = '',
    this.author = '',
    this.subject = '',
    this.keywords = '',
    this.description = '',
    this.lastModifiedBy = '',
    this.created = '',
    this.modified = '',
  });

  static const DocumentProperties empty = DocumentProperties();

  bool get isEmpty => toJson().isEmpty;

  factory DocumentProperties.fromJson(Object? raw) {
    if (raw is! Map) return empty;
    String read(String key) {
      final value = raw[key];
      return value is String ? value : '';
    }

    return DocumentProperties(
      title: read('title'),
      author: read('author'),
      subject: read('subject'),
      keywords: read('keywords'),
      description: read('description'),
      lastModifiedBy: read('lastModifiedBy'),
      created: read('created'),
      modified: read('modified'),
    );
  }

  /// Only non-empty fields are stored.
  Map<String, String> toJson() => {
        if (title.isNotEmpty) 'title': title,
        if (author.isNotEmpty) 'author': author,
        if (subject.isNotEmpty) 'subject': subject,
        if (keywords.isNotEmpty) 'keywords': keywords,
        if (description.isNotEmpty) 'description': description,
        if (lastModifiedBy.isNotEmpty) 'lastModifiedBy': lastModifiedBy,
        if (created.isNotEmpty) 'created': created,
        if (modified.isNotEmpty) 'modified': modified,
      };

  DocumentProperties copyWith({
    String? title,
    String? author,
    String? subject,
    String? keywords,
    String? description,
    String? lastModifiedBy,
    String? created,
    String? modified,
  }) =>
      DocumentProperties(
        title: title ?? this.title,
        author: author ?? this.author,
        subject: subject ?? this.subject,
        keywords: keywords ?? this.keywords,
        description: description ?? this.description,
        lastModifiedBy: lastModifiedBy ?? this.lastModifiedBy,
        created: created ?? this.created,
        modified: modified ?? this.modified,
      );

  @override
  bool operator ==(Object other) =>
      other is DocumentProperties &&
      other.title == title &&
      other.author == author &&
      other.subject == subject &&
      other.keywords == keywords &&
      other.description == description &&
      other.lastModifiedBy == lastModifiedBy &&
      other.created == created &&
      other.modified == modified;

  @override
  int get hashCode => Object.hash(title, author, subject, keywords, description,
      lastModifiedBy, created, modified);
}

/// The properties stored on [state]'s root.
DocumentProperties documentPropertiesOf(State state) =>
    DocumentProperties.fromJson(
        getBlock(state, state.rootId)?.attrs[documentPropertiesAttr]);

/// Replaces the root's properties (empty properties remove the attribute).
OperationResult setDocumentProperties(
    State state, DocumentProperties properties) {
  if (documentPropertiesOf(state) == properties) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  final root = getBlock(state, state.rootId);
  if (root == null) return OperationResult(state: state, dirtyIds: const {});
  final json = properties.toJson();
  return applyOperation(state, (doc) {
    final map = doc.getBlockMap(state.rootId.value);
    if (map == null) return;
    final attrs = Map<String, dynamic>.of(root.attrs);
    if (json.isEmpty) {
      attrs.remove(documentPropertiesAttr);
    } else {
      attrs[documentPropertiesAttr] = json;
    }
    map[BlockFields.attrs] = attrs;
    doc.markDirty(state.rootId.value);
  });
}
