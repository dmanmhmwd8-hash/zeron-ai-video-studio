part of 'quality_service.dart';

/// Runs FFmpeg with optional progress (from `-progress pipe:1`) and cancel.
/// On cancel the process is killed and the partial output deleted.
Future<(bool, String)> _runFfmpeg({
  required String ffmpegPath,
  required List<String> args,
  required String outputPath,
  int totalMs = 0,
  String? workingDirectory,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) async {
  final full = [
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    ...args,
    '-progress',
    'pipe:1',
    '-nostats',
  ];
  final outFile = File(outputPath);
  if (await outFile.exists()) await outFile.delete();
  await outFile.parent.create(recursive: true);
  final process = await Process.start(ffmpegPath, full, workingDirectory: workingDirectory);
  final err = StringBuffer();
  var cancelled = false;
  final errDone = process.stderr.transform(utf8.decoder).listen(err.write).asFuture<void>();
  final outDone = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((line) {
    if (totalMs > 0 && line.startsWith('out_time_us=')) {
      final us = int.tryParse(line.substring('out_time_us='.length).trim());
      if (us != null) {
        onProgress?.call((us / 1000 / totalMs).clamp(0.0, 0.98));
      }
    }
    if (isCancelled?.call() ?? false) cancelled = true;
  }).asFuture<void>();
  final exit = process.exitCode.then<int?>((value) => value);
  while (true) {
    final code = await exit.timeout(
      const Duration(milliseconds: 150),
      onTimeout: () => null,
    );
    if (code != null) {
      await errDone;
      await outDone;
      if (cancelled || (isCancelled?.call() ?? false)) break;
      if (code != 0) {
        return (false, err.toString().trim());
      }
      onProgress?.call(1.0);
      return (await outFile.exists() && await outFile.length() > 0, err.toString().trim());
    }
    if (isCancelled?.call() ?? false) {
      cancelled = true;
      process.kill();
      await process.exitCode;
      break;
    }
  }
  try {
    if (await outFile.exists()) await outFile.delete();
  } catch (_) {}
  return (false, 'cancelled');
}

/// FFmpeg lanczos upscale with sharpening. This path always runs offline.
Future<bool> exportUpscaleLanczos({
  required String inputPath,
  required String outputPath,
  required String ffmpegPath,
  int factor = 2,
  double sharpen = 0.6,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) async {
  final probe = await probeQualityMedia(inputPath, ffmpegPath);
  final w = probe.width * factor;
  final h = probe.height * factor;
  final vf = 'scale=$w:$h:flags=lanczos,unsharp=5:5:$sharpen:5:5:0';
  final (ok, _) = await _runFfmpeg(
    ffmpegPath: ffmpegPath,
    outputPath: outputPath,
    totalMs: probe.durationMs,
    onProgress: onProgress,
    isCancelled: isCancelled,
    args: [
      '-i',
      inputPath,
      '-vf',
      vf,
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '16',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'copy',
      '-movflags',
      '+faststart',
      outputPath,
    ],
  );
  return ok;
}

/// Thrown when the Real-ESRGAN model or binary is not installed.
class QualityModelMissingException implements Exception {
  QualityModelMissingException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Result of an upscale operation, saying which engine really ran.
class UpscaleResult {
  const UpscaleResult({
    required this.ok,
    required this.engine,
    required this.width,
    required this.height,
    this.note = '',
  });

  final bool ok;

  /// 'real-esrgan' or 'ffmpeg-lanczos'.
  final String engine;
  final int width;
  final int height;
  final String note;
}

/// Real-ESRGAN (BSD-3, xinntao) ncnn-vulkan package, downloaded on request.
///
/// The zip contains `realesrgan-ncnn-vulkan(.exe)` and the model files
/// `realesrgan-x4plus.bin` / `.param`. Nothing is downloaded at app start.
/// One model runs on the GPU at a time: [upscale] calls are serialized with a
/// process-wide queue. When the binary or model is missing,
/// [QualityModelMissingException] is thrown so the UI can show the Arabic
/// message. When the binary exists but fails (for example no Vulkan GPU), the
/// FFmpeg lanczos path runs as the CPU fallback and the result says so.
class RealEsrganManager {
  RealEsrganManager({
    required this.installDirectory,
    String? downloadUrl,
  }) : downloadUrl = downloadUrl ??
            'https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesrgan-ncnn-vulkan-20220424-windows.zip';

  final String installDirectory;
  final String downloadUrl;

  static Future<void> _gpuQueue = Future<void>.value();

  String get binaryPath => p.join(
        installDirectory,
        Platform.isWindows ? 'realesrgan-ncnn-vulkan.exe' : 'realesrgan-ncnn-vulkan',
      );

  String get modelPath => p.join(installDirectory, 'realesrgan-x4plus.bin');

  bool get isModelInstalled => File(modelPath).existsSync();

  bool get isBinaryInstalled => File(binaryPath).existsSync();

  /// Downloads the Real-ESRGAN package into [installDirectory] with progress.
  /// Cancel deletes the partial `.part` file and returns false.
  Future<bool> downloadPackage({
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final dir = Directory(installDirectory);
    await dir.create(recursive: true);
    final part = File('$installDirectory/pkg.part');
    final target = File('$installDirectory/pkg.zip');
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(downloadUrl));
      req.followRedirects = true;
      final res = await req.close();
      if (res.statusCode != 200) {
        throw StateError('download failed: HTTP ${res.statusCode}');
      }
      final total = res.contentLength;
      final sink = part.openWrite();
      var received = 0;
      var cancelled = false;
      await for (final chunk in res) {
        if (isCancelled?.call() ?? false) {
          cancelled = true;
          break;
        }
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress?.call((received / total).clamp(0.0, 1.0));
        }
      }
      await sink.close();
      if (cancelled || (isCancelled?.call() ?? false)) {
        if (await part.exists()) await part.delete();
        return false;
      }
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      onProgress?.call(1.0);
      return true;
    } finally {
      client.close();
    }
  }

  /// Upscales [inputPath] with Real-ESRGAN when the binary and model exist,
  /// otherwise falls back to the FFmpeg lanczos path.
  Future<UpscaleResult> upscale({
    required String inputPath,
    required String outputPath,
    required String ffmpegPath,
    int factor = 2,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (!isBinaryInstalled || !isModelInstalled) {
      throw QualityModelMissingException(
        'Real-ESRGAN model is not installed in $installDirectory',
      );
    }
    final probe = await probeQualityMedia(inputPath, ffmpegPath);
    final tempDir = await Directory.systemTemp.createTemp('zeron_esrgan_');
    try {
      final inDir = Directory(p.join(tempDir.path, 'in'))..createSync();
      final outDir = Directory(p.join(tempDir.path, 'out'))..createSync();
      final extract = await Process.run(ffmpegPath, [
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-i',
        inputPath,
        '-vf',
        'fps=${probe.fps.toStringAsFixed(3)}',
        p.join(inDir.path, '%08d.png'),
      ]);
      if (extract.exitCode != 0) {
        throw StateError('frame extraction failed: ${extract.stderr}');
      }
      onProgress?.call(0.2);
      // One model on the GPU at a time: wait for the previous job.
      final completer = Completer<(int, String)>();
      final previous = _gpuQueue;
      _gpuQueue = completer.future.then((_) {});
      await previous;
      (int, String) run;
      try {
        if (isCancelled?.call() ?? false) {
          return const UpscaleResult(
              ok: false, engine: 'real-esrgan', width: 0, height: 0, note: 'cancelled');
        }
        final proc = await Process.run(binaryPath, [
          '-i',
          inDir.path,
          '-o',
          outDir.path,
          '-n',
          'realesrgan-x4plus',
          '-s',
          '$factor',
          '-g',
          '0',
        ], workingDirectory: installDirectory);
        run = (proc.exitCode, '${proc.stderr}');
        onProgress?.call(0.8);
      } finally {
        completer.complete((0, ''));
      }
      if (run.$1 != 0) {
        // CPU fallback when the GPU binary cannot run.
        onProgress?.call(0.0);
        final ok = await exportUpscaleLanczos(
          inputPath: inputPath,
          outputPath: outputPath,
          ffmpegPath: ffmpegPath,
          factor: factor,
          onProgress: (v) => onProgress?.call(0.5 + v * 0.5),
          isCancelled: isCancelled,
        );
        return UpscaleResult(
          ok: ok,
          engine: 'ffmpeg-lanczos',
          width: probe.width * factor,
          height: probe.height * factor,
          note: 'Real-ESRGAN binary failed (${run.$2.trim()}); CPU fallback used.',
        );
      }
      final encode = await Process.run(ffmpegPath, [
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-framerate',
        probe.fps.toStringAsFixed(3),
        '-i',
        p.join(outDir.path, '%08d.png'),
        '-i',
        inputPath,
        '-map',
        '0:v:0',
        '-map',
        '1:a?',
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '16',
        '-pix_fmt',
        'yuv420p',
        '-c:a',
        'copy',
        '-shortest',
        '-movflags',
        '+faststart',
        outputPath,
      ]);
      if (encode.exitCode != 0) {
        throw StateError('encode failed: ${encode.stderr}');
      }
      onProgress?.call(1.0);
      return UpscaleResult(
        ok: true,
        engine: 'real-esrgan',
        width: probe.width * factor,
        height: probe.height * factor,
      );
    } finally {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}

enum SlowMotionMode { interpolated, duplicate }

/// Slow motion: [SlowMotionMode.interpolated] uses FFmpeg `minterpolate`
/// (motion-compensated frame interpolation). It can show warping artefacts
/// around fast motion, occlusions and text. [SlowMotionMode.duplicate] simply
/// repeats frames (no artefacts, visibly less smooth). Both extend the
/// duration by [factor] and slow the audio with `atempo`.
Future<bool> exportSlowMotion({
  required String inputPath,
  required String outputPath,
  required String ffmpegPath,
  double factor = 2,
  SlowMotionMode mode = SlowMotionMode.interpolated,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) async {
  final probe = await probeQualityMedia(inputPath, ffmpegPath);
  final f = factor.clamp(1.25, 4.0);
  final newFps = probe.fps * f;
  final vf = mode == SlowMotionMode.interpolated
      ? 'setpts=${f.toStringAsFixed(3)}*PTS,minterpolate=fps=${newFps.toStringAsFixed(3)}:mi_mode=mci:mc_mode=aobmc:me_mode=bidir:vsbmc=1'
      : 'setpts=${f.toStringAsFixed(3)}*PTS,fps=${newFps.toStringAsFixed(3)}';
  final audioFilters = <String>[];
  var remaining = 1 / f;
  while (remaining < 0.5) {
    audioFilters.add('atempo=0.5');
    remaining /= 0.5;
  }
  audioFilters.add('atempo=${remaining.toStringAsFixed(4)}');
  final (ok, _) = await _runFfmpeg(
    ffmpegPath: ffmpegPath,
    outputPath: outputPath,
    totalMs: (probe.durationMs * f).round(),
    onProgress: onProgress,
    isCancelled: isCancelled,
    args: [
      '-i',
      inputPath,
      '-vf',
      vf,
      if (probe.hasAudio) ...['-af', audioFilters.join(',')],
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '18',
      '-pix_fmt',
      'yuv420p',
      if (probe.hasAudio) ...['-c:a', 'aac', '-b:a', '128k'],
      '-movflags',
      '+faststart',
      outputPath,
    ],
  );
  return ok;
}

/// Stabilisation with FFmpeg vidstab: `vidstabdetect` writes a transforms
/// file, `vidstabtransform` applies smoothed motion, then the frame is scaled
/// up and cropped back to the source size so the moving border is hidden.
/// The crop cost is [cropFraction] on each side: the visible pixel area drops
/// by 1 - (1 - 2 * crop)^2.
Future<bool> exportStabilized({
  required String inputPath,
  required String outputPath,
  required String ffmpegPath,
  double smoothing = 10,
  double cropFraction = 0.04,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) async {
  final probe = await probeQualityMedia(inputPath, ffmpegPath);
  final c = cropFraction.clamp(0.0, 0.15);
  final tempDir = await Directory.systemTemp.createTemp('zeron_stab_');
  final trf = p.join(tempDir.path, 'transforms.trf');
  // Pass relative file names with the working directory set to the temp
  // directory: a Windows path with a drive colon breaks the filter syntax.
  const trfName = 'transforms.trf';
  try {
    final pass1 = await _runFfmpeg(
      ffmpegPath: ffmpegPath,
      outputPath: p.join(tempDir.path, 'detect.mp4'),
      workingDirectory: tempDir.path,
      isCancelled: isCancelled,
      totalMs: probe.durationMs,
      onProgress: (v) => onProgress?.call(v * 0.3),
      args: [
        '-i',
        inputPath,
        '-an',
        '-vf',
        'vidstabdetect=shakiness=6:accuracy=9:result=$trfName',
        '-f',
        'null',
        p.join(tempDir.path, 'detect.log'),
      ],
    );
    if (!File(trf).existsSync()) {
      throw StateError('vidstabdetect failed: ${pass1.$2}');
    }
    final scaleW = (probe.width / (1 - 2 * c)).ceil();
    final scaleH = (probe.height / (1 - 2 * c)).ceil();
    final vf = 'vidstabtransform=input=$trfName:smoothing=${smoothing.toStringAsFixed(2)}:optzoom=1,'
        'scale=$scaleW:$scaleH:flags=lanczos,crop=${probe.width}:${probe.height}';
    final (ok, _) = await _runFfmpeg(
      ffmpegPath: ffmpegPath,
      outputPath: outputPath,
      workingDirectory: tempDir.path,
      totalMs: probe.durationMs,
      onProgress: (v) => onProgress?.call(0.3 + v * 0.7),
      isCancelled: isCancelled,
      args: [
        '-i',
        inputPath,
        '-vf',
        vf,
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '16',
        '-pix_fmt',
        'yuv420p',
        '-c:a',
        'copy',
        '-movflags',
        '+faststart',
        outputPath,
      ],
    );
    return ok;
  } finally {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

/// Mean frame-to-frame global shift in pixels, estimated by SAD search on
/// downsampled luma. Used to measure shake before and after stabilisation.
Future<double> measureShake(
  String videoPath,
  String ffmpegPath, {
  int maxFrames = 60,
}) async {
  final probe = await probeQualityMedia(videoPath, ffmpegPath);
  final result = await Process.run(ffmpegPath, [
    '-v',
    'error',
    '-i',
    videoPath,
    '-frames:v',
    '$maxFrames',
    '-f',
    'rawvideo',
    '-pix_fmt',
    'gray',
    '-',
  ], stdoutEncoding: null);
  final bytes = result.stdout as List<int>;
  final frameSize = probe.width * probe.height;
  if (result.exitCode != 0 || bytes.length < frameSize * 2) return 0;
  final frames = bytes.length ~/ frameSize;
  const step = 2;
  const range = 10;
  final margin = range * step;
  double sad(int aOff, int bOff, int dx, int dy) {
    var sum = 0;
    var count = 0;
    for (var y = margin; y < probe.height - margin; y += step * 2) {
      final ay = y * probe.width;
      final by = (y + dy) * probe.width + dx;
      for (var x = margin; x < probe.width - margin; x += step * 2) {
        final d = bytes[aOff + ay + x] - bytes[bOff + by + x];
        sum += d < 0 ? -d : d;
        count++;
      }
    }
    return count == 0 ? 0 : sum / count;
  }

  var total = 0.0;
  for (var i = 1; i < frames; i++) {
    final prev = (i - 1) * frameSize;
    final cur = i * frameSize;
    var best = -1.0;
    var bx = 0;
    var by = 0;
    for (var dy = -range; dy <= range; dy++) {
      for (var dx = -range; dx <= range; dx++) {
        final s = sad(cur, prev, dx, dy);
        if (best < 0 || s < best) {
          best = s;
          bx = dx;
          by = dy;
        }
      }
    }
    total += math.sqrt(bx * bx + by * by);
  }
  return frames <= 1 ? 0 : total / (frames - 1);
}

enum VideoDenoiseFilter { hqdn3d, nlmeans }

/// Video denoise. `hqdn3d` is a fast spatial+temporal low-pass; `nlmeans` is
/// a slower non-local means spatial filter. Both trade detail for less noise.
Future<bool> exportVideoDenoise({
  required String inputPath,
  required String outputPath,
  required String ffmpegPath,
  VideoDenoiseFilter filter = VideoDenoiseFilter.hqdn3d,
  double strength = 4,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) async {
  final probe = await probeQualityMedia(inputPath, ffmpegPath);
  final s = strength.clamp(1.0, 10.0);
  final vf = filter == VideoDenoiseFilter.hqdn3d
      ? 'hqdn3d=${s.toStringAsFixed(2)}:${(s * 0.75).toStringAsFixed(2)}:${(s * 1.5).toStringAsFixed(2)}:${(s * 1.125).toStringAsFixed(2)}'
      : 'nlmeans=s=${s.toStringAsFixed(2)}:p=7:r=15';
  final (ok, _) = await _runFfmpeg(
    ffmpegPath: ffmpegPath,
    outputPath: outputPath,
    totalMs: probe.durationMs,
    onProgress: onProgress,
    isCancelled: isCancelled,
    args: [
      '-i',
      inputPath,
      '-vf',
      vf,
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '16',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'copy',
      '-movflags',
      '+faststart',
      outputPath,
    ],
  );
  return ok;
}

/// Audio denoise: FFmpeg spectral denoise (`afftdn`) with a noise floor and
/// reduction amount in dB. Video, when present, is stream-copied.
Future<bool> exportAudioDenoise({
  required String inputPath,
  required String outputPath,
  required String ffmpegPath,
  double noiseFloorDb = -20,
  double reductionDb = 20,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) async {
  final probe = await probeQualityMedia(inputPath, ffmpegPath);
  final af = 'afftdn=nf=${noiseFloorDb.toStringAsFixed(1)}:nr=${reductionDb.toStringAsFixed(1)}';
  final (ok, _) = await _runFfmpeg(
    ffmpegPath: ffmpegPath,
    outputPath: outputPath,
    totalMs: probe.durationMs,
    onProgress: onProgress,
    isCancelled: isCancelled,
    args: [
      '-i',
      inputPath,
      '-map',
      '0:v?',
      '-map',
      '0:a:0',
      '-af',
      af,
      '-c:v',
      'copy',
      '-c:a',
      'aac',
      '-b:a',
      '160k',
      outputPath,
    ],
  );
  return ok;
}

/// Voice isolation (DSP, no neural model): band-limit to the voice range
/// (90 Hz - 7.5 kHz) and gate steady noise with `afftdn`. This reduces
/// hum, hiss and rumble; it does NOT remove music or another voice that
/// overlaps the voice band.
Future<bool> exportVoiceIsolation({
  required String inputPath,
  required String outputPath,
  required String ffmpegPath,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) async {
  final probe = await probeQualityMedia(inputPath, ffmpegPath);
  const af = 'highpass=f=100,lowpass=f=7500,afftdn=nf=-20:nr=20';
  final (ok, _) = await _runFfmpeg(
    ffmpegPath: ffmpegPath,
    outputPath: outputPath,
    totalMs: probe.durationMs,
    onProgress: onProgress,
    isCancelled: isCancelled,
    args: [
      '-i',
      inputPath,
      '-map',
      '0:v?',
      '-map',
      '0:a:0',
      '-af',
      af,
      '-c:v',
      'copy',
      '-c:a',
      'aac',
      '-b:a',
      '160k',
      outputPath,
    ],
  );
  return ok;
}

/// Voice vs music balance and loudness normalisation.
///
/// [voicePath] is the voice track and [musicPath] is an optional music track.
/// Both get a gain in dB, are mixed, then `loudnorm` brings the mix to
/// [targetLufs] (true peak [truePeakDb], LRA 11). When [musicPath] is null the
/// single input is gained and normalised.
Future<bool> exportBalance({
  required String voicePath,
  String? musicPath,
  required String outputPath,
  required String ffmpegPath,
  double voiceGainDb = 0,
  double musicGainDb = -12,
  double targetLufs = -16,
  double truePeakDb = -1.5,
  bool Function()? isCancelled,
  void Function(double progress)? onProgress,
}) async {
  final voiceProbe = await probeQualityMedia(voicePath, ffmpegPath);
  final totalMs = voiceProbe.durationMs;
  final loud = 'loudnorm=I=${targetLufs.toStringAsFixed(1)}:TP=${truePeakDb.toStringAsFixed(1)}:LRA=11';
  final String filter;
  if (musicPath != null) {
    filter = '[0:a]volume=${voiceGainDb.toStringAsFixed(1)}dB[v];'
        '[1:a]volume=${musicGainDb.toStringAsFixed(1)}dB[m];'
        '[v][m]amix=inputs=2:duration=longest:normalize=0,$loud[a]';
  } else {
    filter = '[0:a]volume=${voiceGainDb.toStringAsFixed(1)}dB,$loud[a]';
  }
  final (ok, _) = await _runFfmpeg(
    ffmpegPath: ffmpegPath,
    outputPath: outputPath,
    totalMs: totalMs,
    onProgress: onProgress,
    isCancelled: isCancelled,
    args: [
      '-i',
      voicePath,
      if (musicPath != null) ...['-i', musicPath],
      '-filter_complex',
      filter,
      '-map',
      '[a]',
      '-c:a',
      'aac',
      '-b:a',
      '160k',
      outputPath,
    ],
  );
  return ok;
}

/// Integrated loudness in LUFS of the first audio stream, measured by FFmpeg
/// `loudnorm` analysis (EBU R128).
Future<double> measureLufs(String path, String ffmpegPath) async {
  final result = await Process.run(ffmpegPath, [
    '-hide_banner',
    '-nostats',
    '-i',
    path,
    '-af',
    'loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json',
    '-f',
    'null',
    '-',
  ]);
  final text = '${result.stderr}';
  final match = RegExp(r'"input_i"\s*:\s*"(-?[\d.]+)"').firstMatch(text);
  if (match == null) throw StateError('could not read loudness: $text');
  return double.parse(match.group(1)!);
}

/// Replaces the project's quality track with one effect clip.
class ApplyQualityCommand extends TimelineCommand {
  ApplyQualityCommand({
    required this.tool,
    required this.params,
    this.trackId = 'track_quality',
  });

  final QualityTool tool;
  final Map<String, dynamic> params;
  final String trackId;

  @override
  String get labelKey => 'editQuality';

  @override
  Project apply(Project project) {
    final clip = TimelineClip(
      id: '${trackId}_clip_0',
      sourceRef: trackId,
      label: tool.name,
      timelineStartMs: 0,
      durationMs: 1000,
      extensions: {'qualityTool': tool.name, ...params},
    );
    final timelineTrack = TimelineTrack(
      id: trackId,
      type: TrackType.effect,
      name: 'quality',
      clips: [clip],
    );
    return project.copyWith(
      tracks: [
        timelineTrack,
        for (final t in project.tracks)
          if (t.id != trackId) t,
      ],
    );
  }
}

/// Reads the applied quality effects back from the project.
List<Map<String, dynamic>> readQualityEffects(
  Project project, {
  String trackId = 'track_quality',
}) {
  for (final t in project.tracks) {
    if (t.id != trackId) continue;
    return [for (final c in t.clips) Map<String, dynamic>.from(c.extensions)];
  }
  return const [];
}

/// Small job state: progress 0..1 and a cancel flag.
class QualityJobController {
  bool _running = false;
  bool _cancelled = false;
  double _progress = 0;

  bool get isRunning => _running;
  bool get isCancelled => _cancelled;
  double get progress => _progress;

  Future<void> run(Future<void> Function() body) async {
    if (_running) return;
    _running = true;
    _cancelled = false;
    _progress = 0;
    try {
      await body();
    } finally {
      _running = false;
    }
  }

  void setProgress(double value) {
    _progress = value.clamp(0.0, 1.0);
  }

  void cancel() {
    _cancelled = true;
  }

  void dispose() {}
}
