import 'dart:async';

import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

/// Debounces project saves.
///
/// Screens call [schedule] after every small edit (a rename, a toggle, a
/// property change). Only the newest project is written, once edits pause for
/// [debounce]. [flush] forces a save right away, for example when a screen
/// closes or the app goes to the background.
class ProjectAutosaver {
  ProjectAutosaver({
    required this.repository,
    this.debounce = const Duration(milliseconds: 700),
    this.onSaved,
    this.onError,
  });

  final ProjectRepository repository;
  final Duration debounce;

  /// Called after a scheduled or flushed save succeeds.
  final void Function(Project saved)? onSaved;

  /// Called when a save fails. The pending project is dropped and the next
  /// edit schedules a new attempt.
  final void Function(Object error)? onError;

  Timer? _timer;
  Project? _pending;
  bool _disposed = false;

  /// The save loop that is running right now, if any. A second timer or a
  /// flush waits for it instead of writing the same project file twice at
  /// the same time (which could delete the other write's temp file).
  Future<void>? _activeDrain;

  /// True while a save is waiting for the debounce timer or running.
  bool get hasPendingWork => _pending != null || (_timer?.isActive ?? false);

  /// Queues [project] to be saved after [debounce].
  void schedule(Project project) {
    if (_disposed) return;
    _pending = project;
    _timer?.cancel();
    _timer = Timer(debounce, () {
      _timer = null;
      unawaited(_drain());
    });
  }

  /// Saves any pending project now and waits until it is written.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    await _drain();
  }

  /// Stops timers and drops unsaved work. Call [flush] first to save it.
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }

  Future<void> _drain() async {
    while (_activeDrain != null) {
      await _activeDrain;
    }
    final completer = Completer<void>();
    _activeDrain = completer.future;
    try {
      while (_pending != null) {
        final next = _pending!;
        _pending = null;
        try {
          final saved = await repository.save(next);
          onSaved?.call(saved);
        } catch (error) {
          onError?.call(error);
        }
      }
    } finally {
      _activeDrain = null;
      completer.complete();
    }
  }
}
