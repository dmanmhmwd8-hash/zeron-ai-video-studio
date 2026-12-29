import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:zeron_ai_video_studio/engines/engine_types.dart';

/// Outcome of one trim/transcode job.
class TranscodeResult {
  const TranscodeResult({
    required this.outputPath,
    required this.state,
    this.durationMs,
    this.errorCode,
    this.errorMessage,
  });

  final String outputPath;

  /// `completed`, `cancelled` or `failed`.
  final EngineJobState state;

  /// Requested duration, when known.
  final int? durationMs;
  final String? errorCode;
  final String? errorMessage;

  bool get isSuccess => state == EngineJobState.completed;
}

/// A running trim/transcode job.
///
/// Progress is a fraction between 0 and 1 derived from ffmpeg's reported
/// output timestamp divided by the requested duration; it is never faked.
/// [cancel] stops ffmpeg and removes the partial output file.
class TranscodeJob extends ChangeNotifier {
  TranscodeJob({
    required this.inputPath,
    required this.outputPath,
    required this.startMs,
    required this.durationMs,
  });

  final String inputPath;
  final String outputPath;
  final int startMs;
  final int? durationMs;

  EngineJobState _state = EngineJobState.queued;
  double _progress = 0;
  String? _errorMessage;
  final Completer<TranscodeResult> _completer = Completer<TranscodeResult>();

  /// Implemented by the engine; requests ffmpeg to stop.
  void Function()? onCancel;

  EngineJobState get state => _state;
  double get progress => _progress;
  String? get errorMessage => _errorMessage;

  /// Completes when the job finishes, is cancelled or fails.
  Future<TranscodeResult> get done => _completer.future;

  bool get isRunning => _state == EngineJobState.queued || _state == EngineJobState.running;

  /// Requests cancellation. Does nothing when the job already finished.
  void cancel() {
    if (!isRunning) return;
    onCancel?.call();
  }

  /// Called by the engine when the job starts running. Not for UI use.
  void markRunning() {
    if (_state == EngineJobState.queued) {
      _state = EngineJobState.running;
      notifyListeners();
    }
  }

  /// Called by the engine with a measured fraction in 0..1. Not for UI use.
  void reportProgress(double fraction) {
    if (!fraction.isFinite) return;
    final clamped = fraction.clamp(0.0, 1.0);
    if (clamped <= _progress) return;
    _progress = clamped;
    if (_state == EngineJobState.queued) _state = EngineJobState.running;
    notifyListeners();
  }

  /// Called by the engine once the job reached a terminal state. Not for UI
  /// use.
  void finish(TranscodeResult result) {
    if (_completer.isCompleted) return;
    _state = result.state;
    if (result.isSuccess) _progress = 1;
    _errorMessage = result.errorMessage;
    _completer.complete(result);
    notifyListeners();
  }
}
