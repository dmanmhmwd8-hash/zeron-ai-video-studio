import 'dart:math' as math;

import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/style/domain/style_profile.dart';

export 'style_plan.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';

/// Learns a [StyleProfile] from real project documents. Deterministic, local
/// and read-only: it never changes the projects it reads.
class StyleTrainer {
  const StyleTrainer();

  StyleProfile train(List<Project> projects, {String name = 'أسلوبي', DateTime? now}) {
    final shots = <int>[];
    var totalCuts = 0;
    var totalTimelineMs = 0;

    final transitionCounts = <String, int>{};
    var transitionTotal = 0;
    var transitionDurationSum = 0;

    var trimSamples = 0;
    var headPadSum = 0;
    var tailPadSum = 0;

    // Subtitles: style samples (project sheet or clip style) and cue samples.
    final fontSizes = <double>[];
    final positions = <String, int>{};
    final maxLines = <int, int>{};
    var karaokeOn = 0;
    var karaokeSamples = 0;
    final cueDurations = <int>[];
    final charsPerLine = <double>[];

    var gradedClips = 0;
    var lutClips = 0;
    final luts = <String>{};
    final exposure = <double>[];
    final contrast = <double>[];
    final saturation = <double>[];
    final temperature = <double>[];
    final tint = <double>[];

    var speedChanged = 0;
    var speedSum = 0.0;
    var speedCount = 0;

    var reframedClips = 0;
    var reframeScaleSum = 0.0;
    var reframeScaleCount = 0;

    var normalizeProjects = 0;
    var targetSum = 0.0;
    var duckingProjects = 0;
    var duckingSum = 0.0;
    var audioClips = 0;
    var audioVolumeSum = 0.0;

    var titleCount = 0;
    final firstTitleStarts = <int>[];
    var titleDurationSum = 0;

    for (final project in projects) {
      var projectShots = 0;
      var videoTracksWithClips = 0;
      for (final track in project.tracks) {
        if (track.type == TrackType.video && track.clips.isNotEmpty) {
          videoTracksWithClips++;
        }
      }
      totalTimelineMs += project.durationMs;

      for (final track in project.tracks) {
        for (final clip in track.clips) {
          if (track.type == TrackType.video) {
            projectShots++;
            shots.add(clip.durationMs);

            // Trim padding estimate: source in-point and remaining tail.
            final media = clip.sourceRef == null ? null : project.mediaById(clip.sourceRef!);
            final mediaDur = media?.durationMs;
            if (mediaDur != null && mediaDur > 0) {
              final sourceUsed = (clip.durationMs * clip.speed).round();
              final tail = mediaDur - clip.startInSourceMs - sourceUsed;
              if (clip.startInSourceMs >= 0 && tail >= 0) {
                trimSamples++;
                headPadSum += clip.startInSourceMs;
                tailPadSum += tail;
              }
            }

            if ((clip.speed - 1.0).abs() > 1e-6) speedChanged++;
            speedSum += clip.speed;
            speedCount++;

            final t = clip.transform;
            final isReframed = (t.scaleX - 1.0).abs() > 1e-6 ||
                (t.scaleY - 1.0).abs() > 1e-6 ||
                t.positionX.abs() > 1e-6 ||
                t.positionY.abs() > 1e-6;
            if (isReframed) {
              reframedClips++;
              final scale = (t.scaleX + t.scaleY) / 2;
              if (scale > 0) {
                reframeScaleSum += scale;
                reframeScaleCount++;
              }
            }

            final c = clip.color;
            if (c != null) {
              gradedClips++;
              if (c.lutId != null && c.lutId!.isNotEmpty) {
                lutClips++;
                luts.add(c.lutId!);
              }
            }
          }

          if (track.type == TrackType.audio) {
            audioClips++;
            audioVolumeSum += clip.volume;
          }

          if (track.type == TrackType.text) {
            titleCount++;
            titleDurationSum += clip.durationMs;
          } else if (track.type == TrackType.subtitle) {
            cueDurations.add(clip.durationMs);
            final text = '${clip.label ?? clip.extensions['text'] ?? ''}'.trim();
            if (text.isNotEmpty) {
              final lines = text.split('\n').where((l) => l.trim().isNotEmpty).toList();
              final lineCount = math.max(1, lines.length);
              charsPerLine.add(text.replaceAll('\n', '').length / lineCount);
            }
          }

          // Subtitle style: clip style, or the project's default sheet.
          final SubtitleStyleSpec? style =
              clip.subtitleStyle ??
              project.extensions.subtitleStyles[kDefaultSubtitleStyleId] ??
              (project.extensions.subtitleStyles.isEmpty
                  ? null
                  : project.extensions.subtitleStyles.values.first);
          if (style != null && (track.type == TrackType.subtitle || clip.subtitleStyle != null)) {
            fontSizes.add(style.fontSize);
            positions.update(style.position.name, (v) => v + 1, ifAbsent: () => 1);
            maxLines.update(style.maxLines, (v) => v + 1, ifAbsent: () => 1);
            karaokeSamples++;
            if (style.karaoke) karaokeOn++;
          }
        }

        for (final tr in track.transitions) {
          transitionTotal++;
          transitionCounts.update(tr.transitionType, (v) => v + 1, ifAbsent: () => 1);
          transitionDurationSum += tr.durationMs;
        }
      }

      final projectTitles = <int>[];
      for (final track in project.tracks) {
        if (track.type != TrackType.text) continue;
        for (final c in track.clips) {
          projectTitles.add(c.timelineStartMs);
        }
      }
      if (projectTitles.isNotEmpty) {
        firstTitleStarts.add(projectTitles.reduce(math.min));
      }

      for (final tr in project.extensions.transitions) {
        transitionTotal++;
        transitionCounts.update(tr.transitionType, (v) => v + 1, ifAbsent: () => 1);
        transitionDurationSum += tr.durationMs;
      }

      final master = project.extensions.color.master;
      exposure.add(master.exposure);
      contrast.add(master.contrast);
      saturation.add(master.saturation);
      temperature.add(master.temperature);
      tint.add(master.tint);
      if (master.lutId != null && master.lutId!.isNotEmpty) luts.add(master.lutId!);

      final audio = project.extensions.audio;
      if (audio.normalize) {
        normalizeProjects++;
        targetSum += audio.targetLufs;
      }
      if (audio.ducking) {
        duckingProjects++;
        duckingSum += audio.duckingAmountDb;
      }

      totalCuts += math.max(0, projectShots - videoTracksWithClips);
    }

    double mean(List<double> values, {double fallback = 0}) =>
        values.isEmpty ? fallback : values.reduce((a, b) => a + b) / values.length;

    int modeInt(Map<int, int> counts, int fallback) {
      if (counts.isEmpty) return fallback;
      var best = fallback;
      var bestCount = -1;
      for (final e in counts.entries) {
        if (e.value > bestCount) {
          best = e.key;
          bestCount = e.value;
        }
      }
      return best;
    }

    String modeString(Map<String, int> counts, String fallback) {
      if (counts.isEmpty) return fallback;
      var best = fallback;
      var bestCount = -1;
      for (final e in counts.entries) {
        if (e.value > bestCount) {
          best = e.key;
          bestCount = e.value;
        }
      }
      return best;
    }

    String? dominantTransition;
    var dominantCount = 0;
    for (final e in transitionCounts.entries) {
      if (e.value > dominantCount) {
        dominantCount = e.value;
        dominantTransition = e.key;
      }
    }

    final sortedShots = [...shots]..sort();
    final meanShot = shots.isEmpty ? 0 : (shots.reduce((a, b) => a + b) / shots.length).round();
    final histogram = [0, 0, 0, 0];
    for (final d in shots) {
      if (d < 2000) {
        histogram[0]++;
      } else if (d < 4000) {
        histogram[1]++;
      } else if (d < 8000) {
        histogram[2]++;
      } else {
        histogram[3]++;
      }
    }
    final totalMinutes = totalTimelineMs / 60000.0;
    final projectNames = [for (final p in projects) p.name];

    return StyleProfile(
      version: StyleProfile.currentVersion,
      name: name,
      createdAt: (now ?? DateTime.now()).toUtc(),
      projectCount: projects.length,
      projectNames: projectNames,
      cuts: StyleCuts(
        shotCount: shots.length,
        minMs: sortedShots.isEmpty ? 0 : sortedShots.first,
        meanMs: meanShot,
        maxMs: sortedShots.isEmpty ? 0 : sortedShots.last,
        cutRatePerMin: totalMinutes > 0 ? totalCuts / totalMinutes : 0,
        histogram: histogram,
      ),
      transitions: StyleTransitions(
        total: transitionTotal,
        counts: transitionCounts,
        meanDurationMs: transitionTotal == 0 ? 0 : transitionDurationSum / transitionTotal,
        dominantType: dominantTransition,
      ),
      trims: StyleTrims(
        samples: trimSamples,
        meanHeadPadMs: trimSamples == 0 ? 0 : headPadSum / trimSamples,
        meanTailPadMs: trimSamples == 0 ? 0 : tailPadSum / trimSamples,
      ),
      subtitles: StyleSubtitles(
        samples: karaokeSamples,
        meanFontSize: mean(fontSizes, fallback: SubtitleStyleSpec.standard.fontSize),
        position: modeString(positions, 'bottom'),
        maxLines: modeInt(maxLines, SubtitleStyleSpec.standard.maxLines),
        karaoke: karaokeSamples > 0 && karaokeOn * 2 > karaokeSamples,
        karaokeFraction: karaokeSamples == 0 ? 0 : karaokeOn / karaokeSamples,
        meanCueDurationMs:
            cueDurations.isEmpty ? 0 : cueDurations.reduce((a, b) => a + b) / cueDurations.length,
        meanCharsPerLine: mean(charsPerLine),
      ),
      color: StyleColor(
        gradedClips: gradedClips,
        lutClips: lutClips,
        luts: luts.toList()..sort(),
        meanExposure: mean(exposure),
        meanContrast: mean(contrast),
        meanSaturation: mean(saturation),
        meanTemperature: mean(temperature),
        meanTint: mean(tint),
      ),
      speed: StyleSpeed(
        changedClips: speedChanged,
        meanSpeed: speedCount == 0 ? 1 : speedSum / speedCount,
      ),
      reframe: StyleReframe(
        reframedClips: reframedClips,
        meanScale: reframeScaleCount == 0 ? 1 : reframeScaleSum / reframeScaleCount,
      ),
      audio: StyleAudio(
        projectSamples: projects.length,
        normalizeFraction: projects.isEmpty ? 0 : normalizeProjects / projects.length,
        meanTargetLufs: normalizeProjects == 0 ? 0 : targetSum / normalizeProjects,
        duckingFraction: projects.isEmpty ? 0 : duckingProjects / projects.length,
        meanDuckingDb: duckingProjects == 0 ? 0 : duckingSum / duckingProjects,
        audioClips: audioClips,
        meanAudioClipVolume: audioClips == 0 ? 0 : audioVolumeSum / audioClips,
      ),
      titles: StyleTitles(
        titleCount: titleCount,
        meanFirstTitleStartMs: firstTitleStarts.isEmpty
            ? 0
            : firstTitleStarts.reduce((a, b) => a + b) / firstTitleStarts.length,
        meanTitleDurationMs: titleCount == 0 ? 0 : titleDurationSum / titleCount,
      ),
    );
  }
}
