import 'pdf_writer.dart';

/// One resolved, embeddable image — the minimal contract the page emitter needs.
abstract interface class PdfImageHandle {
  /// Dedup identity + resource-name key.
  String get imageKey;
}

/// Plain [PdfImageHandle] implementation (identity-keyed by instance).
class SimplePdfImageHandle implements PdfImageHandle {
  @override
  final String imageKey;
  SimplePdfImageHandle(this.imageKey);
}

abstract interface class PdfImageProvider {
  /// Resolve a layout image `src` to an embeddable handle, or null when it
  /// can't be resolved (→ grey placeholder).
  PdfImageHandle? resolveImage(String src);

  /// Write the Image XObject stream objects for the used handles; returns a
  /// handle→objectId map (identity-keyed).
  Map<PdfImageHandle, int> writeImageObjects(
    List<PdfImageHandle> used,
    PdfWriter writer,
  );
}
