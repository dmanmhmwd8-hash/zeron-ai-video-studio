import 'dart:io';
import 'dart:typed_data';

import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Pixel size read from an image header.
class ImageDimensions {
  const ImageDimensions({
    required this.width,
    required this.height,
    required this.format,
  });

  final int width;
  final int height;
  final String format;
}

/// Reads image dimensions from the file header only (PNG, JPEG, GIF, BMP,
/// WebP). It never decodes the image, so even very large photos cost only a
/// few kilobytes of reads.
class ImageHeaderProbe implements MediaProber {
  const ImageHeaderProbe({this.maxHeaderBytes = 256 * 1024});

  final int maxHeaderBytes;

  @override
  Future<MediaProbeResult> probe(String filePath, MediaType type) async {
    final file = File(filePath);
    final handle = await file.open();
    try {
      final bytes = await handle.read(maxHeaderBytes);
      final dimensions = parse(bytes);
      if (dimensions == null) {
        return const MediaProbeResult(hasAudio: false);
      }
      return MediaProbeResult(
        width: dimensions.width,
        height: dimensions.height,
        hasAudio: false,
        codec: dimensions.format,
      );
    } finally {
      await handle.close();
    }
  }

  /// Parses the header bytes, or returns null when the format is not
  /// recognized or the header is incomplete.
  static ImageDimensions? parse(Uint8List bytes) {
    if (bytes.length < 16) return null;
    return _parsePng(bytes) ?? _parseGif(bytes) ?? _parseBmp(bytes) ?? _parseWebp(bytes) ?? _parseJpeg(bytes);
  }

  static bool _matches(Uint8List bytes, int offset, List<int> signature) {
    if (offset + signature.length > bytes.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[offset + i] != signature[i]) return false;
    }
    return true;
  }

  static int _u16be(Uint8List b, int offset) => (b[offset] << 8) | b[offset + 1];
  static int _u16le(Uint8List b, int offset) => b[offset] | (b[offset + 1] << 8);
  static int _u32be(Uint8List b, int offset) =>
      (b[offset] << 24) | (b[offset + 1] << 16) | (b[offset + 2] << 8) | b[offset + 3];
  static int _u32le(Uint8List b, int offset) =>
      b[offset] | (b[offset + 1] << 8) | (b[offset + 2] << 16) | (b[offset + 3] << 24);

  static ImageDimensions? _parsePng(Uint8List bytes) {
    const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    if (!_matches(bytes, 0, signature)) return null;
    if (bytes.length < 24) return null;
    // The first chunk must be IHDR: length (4) + type (4) + width (4) + height (4).
    if (!_matches(bytes, 12, [0x49, 0x48, 0x44, 0x52])) return null;
    final width = _u32be(bytes, 16);
    final height = _u32be(bytes, 20);
    if (width <= 0 || height <= 0) return null;
    return ImageDimensions(width: width, height: height, format: 'png');
  }

  static ImageDimensions? _parseGif(Uint8List bytes) {
    final isGif = _matches(bytes, 0, [0x47, 0x49, 0x46, 0x38]); // "GIF8"
    if (!isGif) return null;
    final width = _u16le(bytes, 6);
    final height = _u16le(bytes, 8);
    if (width <= 0 || height <= 0) return null;
    return ImageDimensions(width: width, height: height, format: 'gif');
  }

  static ImageDimensions? _parseBmp(Uint8List bytes) {
    if (!_matches(bytes, 0, [0x42, 0x4D])) return null; // "BM"
    if (bytes.length < 26) return null;
    final width = _u32le(bytes, 18).toSigned(32);
    final rawHeight = _u32le(bytes, 22).toSigned(32);
    final height = rawHeight.abs();
    if (width <= 0 || height <= 0) return null;
    return ImageDimensions(width: width, height: height, format: 'bmp');
  }

  static ImageDimensions? _parseWebp(Uint8List bytes) {
    if (!_matches(bytes, 0, [0x52, 0x49, 0x46, 0x46])) return null; // "RIFF"
    if (!_matches(bytes, 8, [0x57, 0x45, 0x42, 0x50])) return null; // "WEBP"
    if (bytes.length < 30) return null;
    final chunk = String.fromCharCodes(bytes.sublist(12, 16));
    switch (chunk) {
      case 'VP8X':
        final width = 1 + bytes[24] + (bytes[25] << 8) + (bytes[26] << 16);
        final height = 1 + bytes[27] + (bytes[28] << 8) + (bytes[29] << 16);
        return ImageDimensions(width: width, height: height, format: 'webp');
      case 'VP8 ':
        if (bytes[23] != 0x9D || bytes[24] != 0x01 || bytes[25] != 0x2A) return null;
        final width = _u16le(bytes, 26) & 0x3FFF;
        final height = _u16le(bytes, 28) & 0x3FFF;
        if (width <= 0 || height <= 0) return null;
        return ImageDimensions(width: width, height: height, format: 'jpeg');
      case 'VP8L':
        if (bytes[20] != 0x2F) return null;
        final bits = _u32le(bytes, 21);
        final width = (bits & 0x3FFF) + 1;
        final height = ((bits >> 14) & 0x3FFF) + 1;
        return ImageDimensions(width: width, height: height, format: 'webp');
      default:
        return null;
    }
  }

  static ImageDimensions? _parseJpeg(Uint8List bytes) {
    if (bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
    var offset = 2;
    while (offset + 4 <= bytes.length) {
      // Markers start with 0xFF; fill bytes may repeat.
      if (bytes[offset] != 0xFF) {
        offset++;
        continue;
      }
      var marker = bytes[offset + 1];
      while (marker == 0xFF && offset + 2 < bytes.length) {
        offset++;
        marker = bytes[offset + 1];
      }
      offset += 2;
      // Standalone markers without a length field.
      if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        continue;
      }
      if (marker == 0xD9 || marker == 0xDA) return null; // End of image / start of scan.
      if (offset + 2 > bytes.length) return null;
      final segmentLength = _u16be(bytes, offset);
      if (segmentLength < 2) return null;
      final isStartOfFrame = const {
        0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7,
        0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF,
      }.contains(marker);
      if (isStartOfFrame) {
        if (offset + 7 > bytes.length) return null;
        final height = _u16be(bytes, offset + 3);
        final width = _u16be(bytes, offset + 5);
        if (width <= 0 || height <= 0) return null;
        return ImageDimensions(width: width, height: height, format: 'jpeg');
      }
      offset += segmentLength;
    }
    return null;
  }
}
