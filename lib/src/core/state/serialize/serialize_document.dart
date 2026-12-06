/// Format-dispatching (de)serialization entry points.
///
/// Port of `serialize/serialize-document.ts`.
library;

import '../state.dart';
import 'document_serializer.dart';
import 'serializer_registry.dart';

/// Serialize [document] with the serializer registered for [format].
///
/// Throws [UnknownSerializerFormatError] when none is registered.
Object serializeDocument(
  Document document,
  String format,
  SerializerRegistry registry,
) {
  final serializer = registry.get(format);
  if (serializer == null) throw UnknownSerializerFormatError(format);
  return serializer.encode(document) as Object;
}

/// Reconstruct a document from [source] with the serializer registered for
/// [format].
///
/// Throws [UnknownSerializerFormatError] when none is registered.
Document deserializeDocument(
  Object source,
  String format,
  SerializerRegistry registry,
) {
  final serializer = registry.get(format);
  if (serializer == null) throw UnknownSerializerFormatError(format);
  return serializer.decode(source);
}
