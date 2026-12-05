/// Lossless clipboard codec for fragment Documents.
///
/// Port of `serialize/fragment-clip.ts`.
library;

import '../../cascade/attr_registry.dart';
import '../mark_attrs.dart';
import '../state.dart';
import 'base64.dart';
import 'binary_serializer.dart';

/// Private MIME type for the Taleweaver lossless clipboard flavor.
const String taleweaverClipMime = 'application/x-taleweaver-clip';

/// Encode a fragment [Document] to a base64 string suitable for storage under
/// [taleweaverClipMime].
String encodeFragmentClip(Document fragment) {
  final bytes = createBinaryDocumentSerializer().encode(fragment);
  return bytesToBase64(bytes);
}

/// Decode a base64 clip string back to a fragment [Document], or `null` on any
/// malformed input (never throws).
Document? decodeFragmentClip(
  String clip, {
  AttrRegistry? attrRegistry,
}) {
  final bytes = base64ToBytes(clip);
  if (bytes == null) return null;
  try {
    final doc = createBinaryDocumentSerializer().decode(bytes);
    if (attrRegistry != null) {
      bindAttrRegistry(doc.doc, attrRegistry);
    }
    return doc;
  } catch (_) {
    return null;
  }
}
