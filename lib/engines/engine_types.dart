/// Shared value types used by the engine contracts in this folder.
///
/// Phase 1 only defines the contracts. Each engine gets its real
/// implementation in a later phase, behind the same interface.
library;

/// A half-open time range `[startMs, endMs)` on the timeline.
class TimeRangeMs {
  const TimeRangeMs({required this.startMs, required this.endMs})
    : assert(startMs >= 0),
      assert(endMs >= startMs);

  final int startMs;
  final int endMs;

  int get durationMs => endMs - startMs;

  bool contains(int timeMs) => timeMs >= startMs && timeMs < endMs;

  @override
  bool operator ==(Object other) =>
      other is TimeRangeMs && other.startMs == startMs && other.endMs == endMs;

  @override
  int get hashCode => Object.hash(startMs, endMs);
}

/// Lifecycle state of a long-running engine job.
enum EngineJobState { queued, running, paused, completed, cancelled, failed }

/// Progress report of a long-running engine job.
class EngineJobProgress {
  const EngineJobProgress({
    required this.state,
    this.fraction,
    this.stage,
    this.etaMs,
    this.message,
  });

  final EngineJobState state;

  /// Completion between 0 and 1, or null when the total is unknown.
  final double? fraction;

  /// Short machine-readable stage name, for example `analyze` or `encode`.
  final String? stage;
  final int? etaMs;

  /// Optional detail, usually for logs and diagnostics.
  final String? message;
}

/// Error raised by an engine implementation.
class EngineException implements Exception {
  const EngineException(this.code, this.message, {this.cause});

  /// Stable machine-readable code, for example `media_not_found`.
  final String code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'EngineException($code): $message';
}
