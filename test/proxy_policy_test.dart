import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/engines/preview/proxy_policy.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

import 'support/timeline_fixtures.dart';

void main() {
  const policy = ProxyPolicy();

  group('needsProxy', () {
    test('false when nothing is known', () {
      expect(policy.needsProxy(), isFalse);
      expect(policy.needsProxy(width: 0, height: 0), isFalse);
    });

    test('false at or below the default thresholds', () {
      expect(policy.needsProxy(width: 1280, height: 720), isFalse);
      expect(policy.needsProxy(width: 720, height: 1280), isFalse);
      expect(policy.needsProxy(width: 1280, height: 720, bitrateKbps: 6000), isFalse);
      expect(policy.needsProxy(width: 720, height: 1280, bitrateKbps: 6000), isFalse);
    });

    test('true above the edge threshold in either orientation', () {
      expect(policy.needsProxy(width: 1281, height: 720), isTrue);
      expect(policy.needsProxy(width: 720, height: 1281), isTrue);
      expect(policy.needsProxy(width: 1920, height: 1080), isTrue);
      expect(policy.needsProxy(width: 3840, height: 2160, bitrateKbps: 1000), isTrue);
    });

    test('true above the bitrate threshold even at a small size', () {
      expect(policy.needsProxy(width: 1280, height: 720, bitrateKbps: 6001), isTrue);
      expect(policy.needsProxy(bitrateKbps: 12000), isTrue);
    });

    test('custom thresholds are honoured', () {
      const strict = ProxyPolicy(maxEdge: 720, maxBitrateKbps: 2000, proxyMaxEdge: 640);
      expect(strict.needsProxy(width: 1280, height: 720), isTrue);
      expect(strict.needsProxy(width: 640, height: 360, bitrateKbps: 2500), isTrue);
      expect(strict.needsProxy(width: 640, height: 360, bitrateKbps: 1500), isFalse);
      expect(strict.proxyMaxEdge, 640);
    });
  });

  group('sourceNeedsProxy', () {
    MediaSource video({int width = 1280, int height = 720, int sizeBytes = 1000, int durationMs = 10000, Map<String, dynamic> extra = const {}}) {
      return videoMedia('v', durationMs: durationMs).copyWith(
        width: width,
        height: height,
        sizeBytes: sizeBytes,
        extra: extra,
      );
    }

    test('uses recorded dimensions', () {
      expect(policy.sourceNeedsProxy(video()), isFalse);
      expect(policy.sourceNeedsProxy(video(width: 1920, height: 1080)), isTrue);
      expect(policy.sourceNeedsProxy(video(width: 720, height: 1280)), isFalse);
      expect(policy.sourceNeedsProxy(video(width: 720, height: 1440)), isTrue);
    });

    test('falls back to the bitrate estimated from size and duration', () {
      // 9 MB over 10 s = 7200 kbps, above 6000, at 1280x720.
      final heavy = video(sizeBytes: 9 * 1000 * 1000);
      expect(ProxyPolicy.bitrateKbpsFor(heavy), 7200);
      expect(policy.sourceNeedsProxy(heavy), isTrue);

      // 1 MB over 10 s = 800 kbps: fine.
      final light = video(sizeBytes: 1000 * 1000);
      expect(ProxyPolicy.bitrateKbpsFor(light), 800);
      expect(policy.sourceNeedsProxy(light), isFalse);
    });

    test('prefers the bitrate recorded in extra by the prober', () {
      final recorded = video(width: 640, height: 360, sizeBytes: 100, durationMs: 1000, extra: const {'bitrateKbps': 9000});
      expect(ProxyPolicy.bitrateKbpsFor(recorded), 9000);
      expect(policy.sourceNeedsProxy(recorded), isTrue);
    });

    test('images and audio never need a proxy', () {
      final image = imageMedia('i').copyWith(width: 4000, height: 3000);
      final audio = audioMedia('a').copyWith(width: 4000, height: 3000);
      expect(policy.sourceNeedsProxy(image), isFalse);
      expect(policy.sourceNeedsProxy(audio), isFalse);
    });

    test('unknown bitrate and tiny duration do not crash', () {
      final odd = video(sizeBytes: 0, durationMs: 0);
      expect(ProxyPolicy.bitrateKbpsFor(odd), isNull);
      expect(policy.sourceNeedsProxy(odd), isFalse);
    });
  });
}
