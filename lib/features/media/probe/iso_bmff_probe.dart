import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Pure Dart probe for ISO base media files: MP4, MOV, M4V, M4A, 3GP.
///
/// It walks the top-level boxes, reads only the `moov` box (metadata, usually
/// a few kilobytes) and skips `mdat` (the media data) by seeking over it.
/// That gives duration, coded size (with rotation applied), frame rate,
/// codecs and audio presence without touching the frames themselves.
class IsoBmffProbe implements MediaProber {
  const IsoBmffProbe({this.maxMoovBytes = 64 * 1024 * 1024});

  static const Set<String> supportedExtensions = {
    'mp4',
    'm4v',
    'mov',
    'm4a',
    '3gp',
    '3g2',
    'qt',
  };

  /// Upper bound for the `moov` box. Real metadata is far smaller; a bigger
  /// box means a damaged file.
  final int maxMoovBytes;

  static bool supportsFile(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return false;
    return supportedExtensions.contains(fileName.substring(dot + 1).toLowerCase());
  }

  @override
  Future<MediaProbeResult> probe(String filePath, MediaType type) async {
    final handle = await File(filePath).open();
    try {
      final fileLength = await handle.length();
      _FileBox? moov;
      var offset = 0;
      while (offset + 8 <= fileLength) {
        final header = await _readFileBox(handle, offset, fileLength);
        if (header == null) break;
        if (header.type == 'moov') {
          moov = header;
          break;
        }
        if (header.end <= offset) break;
        offset = header.end;
      }
      if (moov == null) {
        throw const FormatException('No moov box found');
      }
      final payloadLength = moov.end - moov.payloadOffset;
      if (payloadLength <= 0) {
        throw const FormatException('Empty moov box');
      }
      if (payloadLength > maxMoovBytes) {
        throw const FormatException('moov box is too large');
      }
      await handle.setPosition(moov.payloadOffset);
      final bytes = await handle.read(payloadLength);
      return _parseMoov(bytes, type);
    } finally {
      await handle.close();
    }
  }

  Future<_FileBox?> _readFileBox(RandomAccessFile handle, int offset, int fileLength) async {
    await handle.setPosition(offset);
    final head = await handle.read(8);
    if (head.length < 8) return null;
    final view = ByteData.sublistView(head);
    var size = view.getUint32(0);
    final type = latin1.decode(head.sublist(4, 8));
    var payloadOffset = offset + 8;

    if (size == 1) {
      final extended = await handle.read(8);
      if (extended.length < 8) return null;
      final size64 = ByteData.sublistView(extended).getUint64(0);
      if (size64 < 16) return null;
      payloadOffset = offset + 16;
      size = size64 > fileLength - offset ? fileLength - offset : size64;
    } else if (size == 0) {
      size = fileLength - offset;
    } else if (size < 8) {
      return null;
    }

    var end = offset + size;
    if (end > fileLength || end < offset) end = fileLength;
    return _FileBox(type: type, payloadOffset: payloadOffset, end: end);
  }

  MediaProbeResult _parseMoov(Uint8List bytes, MediaType type) {
    int? movieTimescale;
    int? movieDuration;
    final videoTracks = <_TrackInfo>[];
    final audioTracks = <_TrackInfo>[];

    for (final box in _childBoxes(bytes, 0, bytes.length)) {
      switch (box.type) {
        case 'mvhd':
          final header = _readMovieHeader(bytes, box);
          movieTimescale = header.$1;
          movieDuration = header.$2;
        case 'trak':
          final track = _readTrack(bytes, box);
          if (track == null) continue;
          if (track.handler == 'vide') {
            videoTracks.add(track);
          } else if (track.handler == 'soun') {
            audioTracks.add(track);
          }
      }
    }

    double? durationMs;
    if (movieTimescale != null && movieTimescale > 0 && movieDuration != null && movieDuration > 0) {
      durationMs = movieDuration * 1000 / movieTimescale;
    } else {
      for (final track in [...videoTracks, ...audioTracks]) {
        if (track.timescale <= 0 || track.duration <= 0) continue;
        final candidate = track.duration * 1000 / track.timescale;
        if (durationMs == null || candidate > durationMs) durationMs = candidate;
      }
    }

    final video = videoTracks.isEmpty ? null : videoTracks.first;
    final audio = audioTracks.isEmpty ? null : audioTracks.first;

    int? width;
    int? height;
    double? fps;
    String? codec;

    if (video != null && type != MediaType.audio) {
      width = video.width > 0 ? video.width : null;
      height = video.height > 0 ? video.height : null;
      if (video.rotatedQuarterTurn) {
        final swap = width;
        width = height;
        height = swap;
      }
      fps = video.fps;
      codec = video.codec;
    } else if (audio != null) {
      codec = audio.codec;
    }

    return MediaProbeResult(
      durationMs: durationMs != null && durationMs > 0 ? durationMs.round() : null,
      width: width,
      height: height,
      fps: fps,
      hasAudio: audioTracks.isNotEmpty,
      codec: codec,
    );
  }

  (int?, int?) _readMovieHeader(Uint8List bytes, _MemBox box) {
    final p = box.payloadStart;
    if (p + 4 > box.end) return (null, null);
    final version = bytes[p];
    if (version == 1) {
      if (p + 32 > box.end) return (null, null);
      final view = ByteData.sublistView(bytes, p + 20, p + 32);
      return (view.getUint32(0), view.getUint64(4));
    }
    if (p + 20 > box.end) return (null, null);
    final view = ByteData.sublistView(bytes, p + 12, p + 20);
    return (view.getUint32(0), view.getUint32(4));
  }

  _TrackInfo? _readTrack(Uint8List bytes, _MemBox trak) {
    String? handler;
    var timescale = 0;
    var duration = 0;
    var width = 0;
    var height = 0;
    var rotated = false;
    String? codec;
    var sttsSamples = 0;
    var sttsDuration = 0;
    var stszSamples = 0;

    for (final child in _childBoxes(bytes, trak.payloadStart, trak.end)) {
      if (child.type == 'tkhd') {
        final p = child.payloadStart;
        if (p + 4 > child.end) continue;
        final version = bytes[p];
        // Width and height are 16.16 fixed-point values at the end of tkhd.
        final sizeOffset = version == 1 ? p + 88 : p + 76;
        if (sizeOffset + 8 <= child.end) {
          final view = ByteData.sublistView(bytes, sizeOffset, sizeOffset + 8);
          width = (view.getUint32(0) / 65536).round();
          height = (view.getUint32(4) / 65536).round();
        }
        // The transformation matrix follows the volume/reserved fields.
        final matrixOffset = version == 1 ? p + 52 : p + 40;
        if (matrixOffset + 36 <= child.end) {
          final matrix = ByteData.sublistView(bytes, matrixOffset, matrixOffset + 36);
          final a = matrix.getInt32(0);
          final b = matrix.getInt32(4);
          final c = matrix.getInt32(12);
          // A 90 or 270 degree rotation has a = d = 0 and b, c with opposite signs.
          if (a == 0 && b != 0 && c != 0 && b.sign != c.sign) {
            rotated = true;
          }
        }
      } else if (child.type == 'mdia') {
        for (final mdiaChild in _childBoxes(bytes, child.payloadStart, child.end)) {
          if (mdiaChild.type == 'mdhd') {
            final p = mdiaChild.payloadStart;
            if (p + 4 > mdiaChild.end) continue;
            final version = bytes[p];
            if (version == 1) {
              if (p + 32 <= mdiaChild.end) {
                final view = ByteData.sublistView(bytes, p + 20, p + 32);
                timescale = view.getUint32(0);
                duration = view.getUint64(4);
              }
            } else if (p + 20 <= mdiaChild.end) {
              final view = ByteData.sublistView(bytes, p + 12, p + 20);
              timescale = view.getUint32(0);
              duration = view.getUint32(4);
            }
          } else if (mdiaChild.type == 'hdlr') {
            final p = mdiaChild.payloadStart;
            if (p + 12 <= mdiaChild.end) {
              handler = latin1.decode(bytes.sublist(p + 8, p + 12));
            }
          } else if (mdiaChild.type == 'minf') {
            for (final minfChild in _childBoxes(bytes, mdiaChild.payloadStart, mdiaChild.end)) {
              if (minfChild.type != 'stbl') continue;
              for (final stblChild in _childBoxes(bytes, minfChild.payloadStart, minfChild.end)) {
                switch (stblChild.type) {
                  case 'stsd':
                    final p = stblChild.payloadStart;
                    if (p + 16 <= stblChild.end) {
                      codec = latin1.decode(bytes.sublist(p + 12, p + 16));
                    }
                  case 'stts':
                    final p = stblChild.payloadStart;
                    if (p + 8 > stblChild.end) continue;
                    final count = ByteData.sublistView(bytes, p + 4, p + 8).getUint32(0);
                    final maxEntries = (stblChild.end - p - 8) ~/ 8;
                    final entries = math.min(count, maxEntries);
                    for (var i = 0; i < entries; i++) {
                      final view = ByteData.sublistView(bytes, p + 8 + i * 8, p + 16 + i * 8);
                      final sampleCount = view.getUint32(0);
                      final sampleDelta = view.getUint32(4);
                      sttsSamples += sampleCount;
                      sttsDuration += sampleCount * sampleDelta;
                    }
                  case 'stsz':
                    final p = stblChild.payloadStart;
                    if (p + 12 <= stblChild.end) {
                      stszSamples = ByteData.sublistView(bytes, p + 8, p + 12).getUint32(0);
                    }
                }
              }
            }
          }
        }
      }
    }

    if (handler == null) return null;

    double? fps;
    if (handler == 'vide' && timescale > 0) {
      if (sttsDuration > 0 && sttsSamples > 0) {
        fps = sttsSamples * timescale / sttsDuration;
      } else if (stszSamples > 0 && duration > 0) {
        fps = stszSamples * timescale / duration;
      }
      if (fps != null && (fps <= 0 || fps > 240)) {
        fps = null;
      } else if (fps != null) {
        fps = (fps * 1000).round() / 1000;
      }
    }

    return _TrackInfo(
      handler: handler,
      timescale: timescale,
      duration: duration,
      width: width,
      height: height,
      rotatedQuarterTurn: rotated,
      codec: codec ?? (handler == 'vide' ? 'video' : 'audio'),
      fps: fps,
    );
  }

  static List<_MemBox> _childBoxes(Uint8List bytes, int start, int end) {
    final boxes = <_MemBox>[];
    var offset = start;
    while (offset + 8 <= end) {
      final view = ByteData.sublistView(bytes, offset, end);
      var size = view.getUint32(0);
      final type = latin1.decode(bytes.sublist(offset + 4, offset + 8));
      var payloadStart = offset + 8;
      if (size == 1) {
        if (offset + 16 > end) break;
        final size64 = view.getUint64(8);
        if (size64 < 16) break;
        payloadStart = offset + 16;
        size = size64 > end - offset ? end - offset : size64;
      } else if (size == 0) {
        size = end - offset;
      } else if (size < 8) {
        break;
      }
      final boxEnd = offset + size > end ? end : offset + size;
      boxes.add(_MemBox(type: type, payloadStart: payloadStart, end: boxEnd));
      offset = boxEnd;
    }
    return boxes;
  }
}

class _FileBox {
  const _FileBox({required this.type, required this.payloadOffset, required this.end});

  final String type;
  final int payloadOffset;
  final int end;
}

class _MemBox {
  const _MemBox({required this.type, required this.payloadStart, required this.end});

  final String type;
  final int payloadStart;
  final int end;
}

class _TrackInfo {
  const _TrackInfo({
    required this.handler,
    required this.timescale,
    required this.duration,
    required this.width,
    required this.height,
    required this.rotatedQuarterTurn,
    required this.codec,
    required this.fps,
  });

  final String handler;
  final int timescale;
  final int duration;
  final int width;
  final int height;
  final bool rotatedQuarterTurn;
  final String codec;
  final double? fps;
}
