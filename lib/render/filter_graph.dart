import 'dart:math' as math;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/audio/application/audio_filters.dart';
import 'package:zeron_ai_video_studio/features/audio/domain/audio_models.dart';
import 'package:zeron_ai_video_studio/features/effects/application/effect_filters.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/performance/encoder_capability.dart';
import 'package:zeron_ai_video_studio/render/export_presets.dart';
import 'package:zeron_ai_video_studio/render/render_plan.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_transitions.dart';

/// FFmpeg arguments plus notes about anything that had to be skipped.
class ExportArgs {
  const ExportArgs({required this.args, required this.warnings});

  final List<String> args;
  final List<String> warnings;
}

String _s(double seconds) {
  final fixed = seconds.toStringAsFixed(4);
  return fixed
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

String _d(double value) {
  if (value.isNaN || value.isInfinite) return '0';
  final fixed = value.toStringAsFixed(4);
  return fixed
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

String _atempoChain(double speed) {
  // atempo accepts 0.5..2 per instance.
  final parts = <String>[];
  var remaining = speed;
  var guard = 0;
  while (remaining > 2.0 && guard < 6) {
    parts.add('atempo=2');
    remaining /= 2;
    guard++;
  }
  while (remaining < 0.5 && guard < 12) {
    parts.add('atempo=0.5');
    remaining /= 0.5;
    guard++;
  }
  parts.add('atempo=${_d(remaining)}');
  return parts.join(',');
}

/// Colour filter chain for [color] (null or neutral: empty string).
///
/// Mapping to real FFmpeg filters:
/// * exposure -> `eq` brightness and gamma
/// * contrast -> `eq` contrast, saturation -> `eq` saturation
/// * temperature / tint -> `colorbalance` (red/blue for warm/cool, green for
///   tint)
/// * sharpen -> `unsharp`
/// * vignette -> `vignette`
/// Highlights, shadows, vibrance, fade and LUTs are not rendered yet; they are
/// reported in the plan warnings.
String colorChainFor(ColorAdjustments? color, {List<String>? warnings}) {
  if (color == null) return '';
  final filters = <String>[];
  if (color.exposure != 0) {
    final brightness = (color.exposure * 0.35).clamp(-0.5, 0.5);
    final gamma = (1 + color.exposure * 0.45).clamp(0.3, 2.5);
    filters.add('eq=brightness=${_d(brightness)}:gamma=${_d(gamma)}');
  }
  if (color.contrast != 0 || color.saturation != 0) {
    final contrast = (1 + color.contrast * 0.8).clamp(0.1, 2.5);
    final saturation = (1 + color.saturation).clamp(0.0, 2.0);
    filters.add('eq=contrast=${_d(contrast)}:saturation=${_d(saturation)}');
  }
  if (color.temperature != 0 || color.tint != 0) {
    final t = color.temperature;
    final g = color.tint;
    filters.add(
      'colorbalance=rm=${_d(t * 0.3)}:bm=${_d(-t * 0.3)}:gm=${_d(-g * 0.25)}:rs=${_d(t * 0.15)}:bs=${_d(-t * 0.15)}:gs=${_d(-g * 0.12)}',
    );
  }
  if (color.sharpen != 0) {
    final amount = (color.sharpen * 1.5).clamp(-1.5, 1.5);
    filters.add('unsharp=5:5:${_d(amount)}:5:5:0');
  }
  if (color.vignette > 0) {
    final angle = (math.pi / 4 * color.vignette.clamp(0.0, 1.0)).clamp(
      0.05,
      1.2,
    );
    filters.add('vignette=angle=${_d(angle)}');
  }
  if (warnings != null) {
    if (color.highlights != 0 ||
        color.shadows != 0 ||
        color.vibrance != 0 ||
        color.fade != 0 ||
        color.lutId != null) {
      warnings.add(
        'Highlights, shadows, vibrance, fade and LUTs are not rendered by the export yet.',
      );
    }
  }
  return filters.join(',');
}

/// Escapes a file path for the FFmpeg `subtitles` filter option. Backslashes
/// become `/` and `:` and `'` are escaped, so Windows paths like
/// `C:\Users\me\sub.ass` work: `filename='C\:/Users/me/sub.ass'`.
String escapeFfmpegFilterPath(String path) {
  final normalized = path.replaceAll('\\', '/');
  final escaped = normalized.replaceAll(':', r'\:').replaceAll("'", r"\'");
  return "'$escaped'";
}

/// Builds the complete FFmpeg argument list for [plan].
///
/// [overlayImages] maps a text/subtitle clip id to a transparent PNG that
/// shows the text at the export canvas size (rasterized with the Flutter text
/// engine, so Arabic shaping and fonts are correct). Text layers without an
/// image are skipped with a warning.
///
/// [subtitleAssPath] is the generated `.ass` file for subtitle burn-in. When it
/// is set, subtitle layers are not drawn as PNG overlays; the FFmpeg
/// `subtitles` filter (libass) burns them in from the `.ass` file instead, and
/// karaoke timing and the named styles come from that file.
ExportArgs buildExportArgs(
  RenderPlan plan, {
  Map<String, String> overlayImages = const {},
  String? subtitleAssPath,
  String? videoEncoderOverride,
}) {
  final warnings = <String>[];
  final support = exportSupportFor(plan.settings);
  if (!support.supported) {
    throw EngineException(
      'unsupported_export',
      support.reason ?? 'Unsupported export settings.',
    );
  }
  final errors = validateExportSettings(plan.settings);
  if (errors.isNotEmpty) {
    throw EngineException(
      'invalid_export',
      'Invalid export settings: ${errors.join(', ')}',
    );
  }

  final w = plan.width;
  final h = plan.height;
  final fps = plan.fps;
  final durS = plan.durationMs / 1000.0;
  final inputs = <List<String>>[];
  var inputCount = 0;
  int addInput(List<String> args) {
    inputs.add(args);
    return inputCount++;
  }

  // Input 0: the black canvas.
  addInput([
    '-f',
    'lavfi',
    '-t',
    _s(durS),
    '-i',
    'color=c=black:s=${w}x$h:r=$fps',
  ]);

  final lines = <String>[];
  // Text layer PNGs first so we know which layers can be drawn.
  final drawable = <PlanVisualLayer>[];
  final textPng = <String, String>{};
  for (final layer in plan.visuals) {
    if (layer.kind == PlanVisualKind.text) {
      // Burning subtitles in with libass: subtitle clips are not PNG overlays.
      if (layer.isSubtitle && subtitleAssPath != null) continue;
      final png = overlayImages[layer.clipId];
      if (png == null) {
        warnings.add(
          'Text clip ${layer.clipId} has no rendered image and was skipped.',
        );
        continue;
      }
      textPng[layer.clipId] = png;
    }
    drawable.add(layer);
  }

  // Media inputs.
  final visualInput = <String, int>{};
  for (final layer in drawable) {
    final durLayer = _s(layer.timelineDurationMs / 1000.0);
    if (layer.kind == PlanVisualKind.video) {
      visualInput[layer.clipId] = addInput(['-i', layer.path!]);
    } else if (layer.kind == PlanVisualKind.image) {
      visualInput[layer.clipId] = addInput([
        '-loop',
        '1',
        '-framerate',
        '$fps',
        '-t',
        durLayer,
        '-i',
        layer.path!,
      ]);
    } else {
      visualInput[layer.clipId] = addInput([
        '-loop',
        '1',
        '-framerate',
        '$fps',
        '-t',
        durLayer,
        '-i',
        textPng[layer.clipId]!,
      ]);
    }
  }

  var label = 0;
  String nextLabel(String prefix) => '$prefix${label++}';

  // ---- Visual layers -------------------------------------------------------
  // Build one canvas-sized RGBA stream per clip. Clips joined by a transition
  // are chained with xfade (the "from" clip is held for the transition window).
  final clipStream = <String, String>{};
  final clipStreamDurS = <String, double>{};
  for (final layer in drawable) {
    final inIdx = visualInput[layer.clipId]!;
    final pieceLabels = <String>[];
    final effectChain = buildClipEffectChain(
      layer.effects,
      sourceDurationMs: layer.sourceDurationMs,
      speed: layer.speed,
      timelineDurationMs: layer.timelineDurationMs,
    );
    warnings.addAll(effectChain.warnings);
    if (effectChain.hasSpeedRamp && layer.segments.length > 1) {
      warnings.add(
        'A speed ramp on clip ${layer.clipId} runs per keyframe segment.',
      );
    }
    for (final seg in layer.segments) {
      final segDurS = (seg.endMs - seg.startMs) / 1000.0;
      String src;
      if (layer.kind == PlanVisualKind.video) {
        final srcStart =
            (layer.sourceStartMs + seg.startMs * layer.speed) / 1000.0;
        final srcEnd = (layer.sourceStartMs + seg.endMs * layer.speed) / 1000.0;
        final speed = layer.speed;
        final rampStart = effectChain.rampStartSpeed;
        final rampEnd = effectChain.rampEndSpeed;
        final String setpts;
        if (rampStart != null && rampEnd != null && effectChain.hasSpeedRamp) {
          // Speed ramp: map source time of this segment so playback starts at
          // rampStart and ends at rampEnd, inside the same timeline slot.
          setpts = speedRampSetpts(
            startSpeed: rampStart * speed,
            endSpeed: rampEnd * speed,
            sourceSpanSeconds: ((seg.endMs - seg.startMs) * layer.speed / 1000.0)
                .clamp(0.04, 3600.0),
          );
        } else {
          setpts = speed == 1.0
              ? 'setpts=PTS-STARTPTS'
              : 'setpts=(PTS-STARTPTS)/${_d(speed)}';
        }
        src =
            '[$inIdx:v]trim=start=${_s(srcStart)}:end=${_s(srcEnd)},$setpts,fps=$fps,format=rgba';
      } else {
        src =
            '[$inIdx:v]trim=start=${_s(seg.startMs / 1000.0)}:end=${_s(seg.endMs / 1000.0)},setpts=PTS-STARTPTS,fps=$fps,format=rgba';
      }
      final t = seg.transform;
      final chain = <String>[src];
      chain.add('scale=$w:$h:force_original_aspect_ratio=decrease');
      if (t.scaleX < 0) chain.add('hflip');
      if (t.scaleY < 0) chain.add('vflip');
      final sx = t.scaleX.abs();
      final sy = t.scaleY.abs();
      if ((sx - 1).abs() > 0.001 || (sy - 1).abs() > 0.001) {
        chain.add('scale=iw*${_d(sx)}:ih*${_d(sy)}');
      }
      final rot = t.rotationDeg % 360;
      if (rot.abs() > 0.01) {
        final a = rot * math.pi / 180.0;
        chain.add(
          'rotate=${_d(a)}:ow=rotw(${_d(a)}):oh=roth(${_d(a)}):fillcolor=black@0',
        );
      }
      final color = colorChainFor(seg.color, warnings: warnings);
      if (color.isNotEmpty) chain.add(color);
      // Phase 6 visual effects (blur, sharpen, vignette, grain, glitch,
      // chromatic aberration, light leak, mask) run on the canvas-sized clip.
      chain.addAll(effectChain.filters);
      chain.add('format=rgba');
      final col = nextLabel('col');
      lines.add('${chain.join(',')}[$col]');
      final bg = nextLabel('bg');
      lines.add(
        'color=c=black@0.0:s=${w}x$h:r=$fps:d=${_s(segDurS)},trim=end=${_s(segDurS)},format=rgba,settb=AVTB[$bg]',
      );
      final piece = nextLabel('pc');
      final px = _d(t.positionX);
      final py = _d(t.positionY);
      lines.add(
        "[$bg][$col]overlay=x='(W-w)/2+($px)*W':y='(H-h)/2+($py)*H':shortest=1:format=auto,format=yuva420p,settb=AVTB[$piece]",
      );
      pieceLabels.add(piece);
    }
    final outDur = layer.timelineDurationMs / 1000.0;
    final String streamLabel;
    if (pieceLabels.length == 1) {
      streamLabel = pieceLabels.single;
    } else {
      final joined = nextLabel('cat');
      final concatInputs = [for (final p in pieceLabels) '[$p]'].join();
      lines.add(
        '${concatInputs}concat=n=${pieceLabels.length}:v=1:a=0,format=yuva420p,settb=AVTB[$joined]',
      );
      streamLabel = joined;
    }
    clipStream[layer.clipId] = streamLabel;
    clipStreamDurS[layer.clipId] = outDur;
  }

  // Group clips of one track into transition chains.
  final byTrack = <int, List<PlanVisualLayer>>{};
  for (final layer in drawable) {
    byTrack.putIfAbsent(layer.trackIndex, () => []).add(layer);
  }
  final chains = <({int trackIndex, int startMs, int endMs, String label})>[];
  for (final entry in byTrack.entries) {
    final list = entry.value;
    final used = <String>{};
    for (var i = 0; i < list.length; i++) {
      final first = list[i];
      if (used.contains(first.clipId)) continue;
      var current = first;
      var accLabel = clipStream[current.clipId]!;
      var accDurS = clipStreamDurS[current.clipId]!;
      used.add(current.clipId);
      while (current.outTransition != null) {
        final tr = current.outTransition!;
        // Find the "to" clip on the same track.
        PlanVisualLayer? next;
        for (final candidate in list) {
          if (candidate.clipId == tr.toClipId &&
              !used.contains(candidate.clipId)) {
            next = candidate;
            break;
          }
        }
        if (next == null) break;
        final dS = tr.durationMs / 1000.0;
        final padded = nextLabel('pad');
        lines.add(
          '[$accLabel]tpad=stop_mode=clone:stop_duration=${_s(dS)},settb=AVTB[$padded]',
        );
        final xf = nextLabel('xf');
        lines.add(
          '[$padded][${clipStream[next.clipId]!}]xfade=transition=${xfadeTransitionName(tr.kind)}:duration=${_s(dS)}:offset=${_s(accDurS)}[$xf]',
        );
        accLabel = xf;
        accDurS += clipStreamDurS[next.clipId]!;
        current = next;
        used.add(next.clipId);
      }
      chains.add((
        trackIndex: entry.key,
        startMs: first.timelineStartMs,
        endMs: first.timelineStartMs + (accDurS * 1000).round(),
        label: accLabel,
      ));
    }
  }
  chains.sort((a, b) {
    final byTrack = a.trackIndex.compareTo(b.trackIndex);
    return byTrack != 0 ? byTrack : a.startMs.compareTo(b.startMs);
  });

  // Compose the layers onto the base canvas, bottom to top.
  var base = nextLabel('base');
  lines.add(
    '[0:v]trim=end=${_s(durS)},setpts=PTS-STARTPTS,fps=$fps,format=yuv420p,settb=AVTB[$base]',
  );
  for (final chain in chains) {
    final next = nextLabel('base');
    final startS = _s(chain.startMs / 1000.0);
    final endS = _s(chain.endMs / 1000.0);
    lines.add(
      "[$base][${chain.label}]overlay=0:0:enable='between(t,$startS,$endS)':format=auto:eof_action=pass[$next]",
    );
    base = next;
  }
  final vout = nextLabel('vout');
  if (subtitleAssPath != null && subtitleAssPath.isNotEmpty) {
    lines.add(
      '[$base]format=yuv420p,subtitles=filename=${escapeFfmpegFilterPath(subtitleAssPath)}[$vout]',
    );
  } else {
    lines.add('[$base]format=yuv420p[$vout]');
  }

  // ---- Audio layers --------------------------------------------------------
  final audioLabels = <String>[];
  if (plan.settings.includeAudio) {
    final audioSettings = plan.audioSettings;
    final speechLayers = plan.audios
        .where((l) => l.role == TrackAudioRole.speech)
        .toList();
    final musicLayers = plan.audios
        .where((l) => l.role == TrackAudioRole.music)
        .toList();
    final duckingActive =
        audioSettings.ducking &&
        speechLayers.isNotEmpty &&
        musicLayers.isNotEmpty;
    if (audioSettings.ducking && plan.audios.isNotEmpty) {
      if (speechLayers.isEmpty) {
        warnings.add(
          'Ducking is on, but no track is marked as speech; nothing was ducked.',
        );
      } else if (musicLayers.isEmpty && speechLayers.isNotEmpty) {
        warnings.add(
          'Ducking is on, but no track is marked as music; nothing was ducked.',
        );
      }
    }
    final sidechainLabels = <String>[];
    final duckPendingMusic = <String>[];
    for (final layer in plan.audios) {
      final aIdx = addInput(['-i', layer.path]);
      final srcStartS = layer.sourceStartMs / 1000.0;
      final srcEndS =
          (layer.sourceStartMs + layer.sourceDurationMs) / 1000.0;
      final chain = <String>[
        '[$aIdx:a]atrim=start=${_s(srcStartS)}:end=${_s(srcEndS)}',
        'asetpts=PTS-STARTPTS',
      ];
      if ((layer.speed - 1).abs() > 0.001) {
        if (layer.pitchMode == 'change') {
          chain.add('asetrate=${_d(48000 * layer.speed)}');
          chain.add('aresample=48000');
          chain.add(_atempoChain(1 / layer.speed));
        } else {
          chain.add(_atempoChain(layer.speed));
        }
      }
      // Phase 6 audio processing: noise reduction, EQ, compressor / limiter.
      final process = audioProcessChain(layer.process);
      if (process.isNotEmpty) chain.add(process);
      final segs = layer.volumeSegments;
      if (segs.length == 1) {
        chain.add('volume=${_d(segs.single.volume)}');
      } else {
        for (final seg in segs) {
          chain.add(
            "volume=${_d(seg.volume)}:enable='between(t,${_s(seg.startMs / 1000.0)},${_s(seg.endMs / 1000.0)})'",
          );
        }
      }
      if (layer.timelineStartMs > 0) {
        chain.add('adelay=${layer.timelineStartMs}:all=1');
      }
      final out = nextLabel('a');
      if (duckingActive && layer.role == TrackAudioRole.speech) {
        // Speech goes to the mix and to the ducking sidechain.
        final main = nextLabel('asp');
        final side = nextLabel('asc');
        lines.add('${chain.join(',')},asplit=2[$main][$side]');
        audioLabels.add(main);
        sidechainLabels.add(side);
      } else if (duckingActive && layer.role == TrackAudioRole.music) {
        lines.add('${chain.join(',')}[$out]');
        duckPendingMusic.add(out);
      } else {
        lines.add('${chain.join(',')}[$out]');
        audioLabels.add(out);
      }
    }
    if (duckingActive && sidechainLabels.isNotEmpty) {
      final scBus = nextLabel('sc');
      if (sidechainLabels.length == 1) {
        lines.add('[${sidechainLabels.single}]anull[$scBus]');
      } else {
        lines.add(
          '${sidechainLabels.map((l) => '[$l]').join()}amix=inputs=${sidechainLabels.length}:normalize=0:duration=longest[$scBus]',
        );
      }
      final scUses = <String>[];
      for (var i = 0; i < duckPendingMusic.length; i++) {
        final label = nextLabel('scu');
        scUses.add(label);
      }
      if (duckPendingMusic.length > 1) {
        lines.add(
          '[$scBus]asplit=${duckPendingMusic.length}${scUses.map((l) => '[$l]').join()}',
        );
      } else if (scUses.isNotEmpty) {
        lines.add('[$scBus]anull[${scUses.single}]');
      }
      final duck = sidechainDuckFilter(audioSettings);
      for (var i = 0; i < duckPendingMusic.length; i++) {
        final out = nextLabel('duck');
        lines.add('[${duckPendingMusic[i]}][${scUses[i]}]$duck[$out]');
        audioLabels.add(out);
      }
    }
  }

  final aout = nextLabel('aout');
  if (audioLabels.isNotEmpty) {
    final layout = plan.settings.audioChannels == 1 ? 'mono' : 'stereo';
    final sr = plan.settings.audioSampleRate;
    final mix = audioLabels.length == 1
        ? '[${audioLabels.single}]anull'
        : '${audioLabels.map((l) => '[$l]').join()}amix=inputs=${audioLabels.length}:normalize=0:duration=longest';
    // Master chain: master volume, then loudness normalisation (loudnorm).
    final master = <String>[];
    final audioSettings = plan.audioSettings;
    if ((audioSettings.masterVolume - 1).abs() > 0.001) {
      master.add('volume=${_d(audioSettings.masterVolume)}');
    }
    if (audioSettings.normalize) {
      master.add(loudnormFilter(audioSettings.targetLufs));
    }
    final masterChain = master.isEmpty ? '' : ',${master.join(',')}';
    lines.add(
      '$mix,apad,atrim=end=${_s(durS)}$masterChain,aresample=$sr,aformat=sample_fmts=fltp:channel_layouts=$layout[$aout]',
    );
  }

  // ---- Encoder arguments ---------------------------------------------------
  final settings = plan.settings;
  final enc = <String>['-map', '[$vout]'];
  if (audioLabels.isNotEmpty) {
    enc.addAll(['-map', '[$aout]']);
  } else {
    enc.add('-an');
  }

  final crf = crfForQuality(settings.quality);
  final preset = presetForQuality(settings.quality);
  final explicitKbps = settings.videoBitrateKbps;
  final nvencOverride = videoEncoderOverride == 'h264_nvenc' || videoEncoderOverride == 'hevc_nvenc';
  if (nvencOverride &&
      (support.videoEncoder == 'libx264' || support.videoEncoder == 'libx265') &&
      (videoEncoderOverride == 'h264_nvenc') == (support.videoEncoder == 'libx264')) {
    // Hardware encode (NVENC): only used when the runtime probe proved it works.
    enc.addAll([
      '-c:v',
      videoEncoderOverride!,
      '-preset',
      nvencPresetFor(settings.quality),
      '-tune',
      'hq',
      '-rc',
      'vbr',
      '-cq',
      '${nvencCqFor(settings.quality)}',
      '-b:v',
      explicitKbps != null ? '${explicitKbps}k' : '0',
      '-pix_fmt',
      'yuv420p',
    ]);
    if (explicitKbps != null) {
      enc.addAll(['-maxrate', '${explicitKbps}k', '-bufsize', '${explicitKbps * 2}k']);
    }
    if (videoEncoderOverride == 'hevc_nvenc') enc.addAll(['-tag:v', 'hvc1']);
  } else if (support.videoEncoder == 'libx264' || support.videoEncoder == 'libx265') {
    enc.addAll([
      '-c:v',
      support.videoEncoder,
      '-preset',
      preset,
      '-crf',
      '$crf',
      '-pix_fmt',
      'yuv420p',
    ]);
    if (support.videoEncoder == 'libx265') enc.addAll(['-tag:v', 'hvc1']);
    if (explicitKbps != null) {
      enc.addAll([
        '-maxrate',
        '${explicitKbps}k',
        '-bufsize',
        '${explicitKbps * 2}k',
      ]);
    }
  } else {
    // VP9
    final cpuUsed = switch (settings.quality) {
      ExportQuality.draft => 8,
      ExportQuality.standard => 6,
      ExportQuality.high => 4,
      ExportQuality.maximum => 2,
    };
    final deadline = settings.quality == ExportQuality.draft
        ? 'realtime'
        : 'good';
    enc.addAll([
      '-c:v',
      'libvpx-vp9',
      '-deadline',
      deadline,
      '-cpu-used',
      '$cpuUsed',
      '-row-mt',
      '1',
      '-pix_fmt',
      'yuv420p',
    ]);
    if (explicitKbps != null) {
      enc.addAll(['-b:v', '${explicitKbps}k']);
    } else {
      enc.addAll(['-b:v', '0', '-crf', '$crf']);
    }
  }
  if (audioLabels.isNotEmpty) {
    enc.addAll([
      '-c:a',
      support.audioEncoder,
      '-b:a',
      '${settings.audioBitrateKbps}k',
      '-ar',
      '${settings.audioSampleRate}',
      '-ac',
      '${settings.audioChannels}',
    ]);
  }
  enc.addAll(['-r', '$fps', '-t', _s(durS), '-f', support.muxer]);
  if (support.muxer == 'mp4') enc.addAll(['-movflags', '+faststart']);
  enc.add(plan.outputPath);

  final args = <String>[
    '-y',
    '-hide_banner',
    '-nostdin',
    '-loglevel',
    'error',
    for (final input in inputs) ...input,
    '-filter_complex',
    lines.join(';'),
    ...enc,
  ];
  return ExportArgs(args: args, warnings: warnings);
}
