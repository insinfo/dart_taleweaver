/// Thrown at image RESOLVE time when an image of a supported format is
/// malformed, or uses a variant we recognize but cannot embed (e.g. arithmetic
/// JPEG; 16-bit or interlaced PNG). Distinct from returning `null` for an
/// absent or unrecognized format (which yields a grey placeholder).
class MalformedImageError extends Error {
  final String message;
  MalformedImageError(this.message);

  String get name => 'MalformedImageError';

  @override
  String toString() => 'MalformedImageError: $message';
}
