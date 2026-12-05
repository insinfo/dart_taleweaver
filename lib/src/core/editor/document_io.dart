/// High-level document export & load helpers over [SerializerRegistry].
///
/// Port of `editor/document-io.ts`.
library;

import '../state/serialize/document_serializer.dart';
import '../state/serialize/serializer_registry.dart';
import 'editor.dart';
import 'editor_state.dart';

/// Serialize the editor's current document to the wire format [format] via
/// [registry]. Throws [UnknownSerializerFormatError] if [format] is not
/// registered.
Object exportDocument(
  Editor editor,
  String format,
  SerializerRegistry registry,
) {
  final serializer = registry.get(format);
  if (serializer == null) {
    throw UnknownSerializerFormatError(format);
  }
  return serializer.encode(editor.document) as Object;
}

/// Load a serialized document into a fresh [Editor] via [registry].
///
/// Throws [UnknownSerializerFormatError] for an unregistered format or
/// [MalformedDocumentError] for invalid wire data.
Editor loadDocument(
  Object source,
  String format,
  SerializerRegistry registry,
  EditorConfig config,
) {
  final serializer = registry.get(format);
  if (serializer == null) {
    throw UnknownSerializerFormatError(format);
  }
  final document = serializer.decode(source);
  return createEditor(config, document: document);
}
