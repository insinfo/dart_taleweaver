/// Runtime-agnostic base64 codec for binary clipboard clips.
///
/// Port of `serialize/base64.ts`.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Encode [bytes] into a standard RFC 4648 base64 string.
String bytesToBase64(Uint8List bytes) => base64Encode(bytes);

/// Decode a standard RFC 4648 base64 string into [Uint8List], or return `null`
/// on malformed input (never throws).
Uint8List? base64ToBytes(String input) {
  if (input.isEmpty) return Uint8List(0);
  // Reject whitespace or invalid length before decoding to match strict codec.
  final trimmed = input.trim();
  if (trimmed.length % 4 != 0) return null;
  try {
    return base64Decode(trimmed);
  } on FormatException {
    return null;
  }
}
