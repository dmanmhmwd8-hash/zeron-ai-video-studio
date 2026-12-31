import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// A cancellable background job handle for Phase 9 scene/shorts work.
class SceneJobController extends ChangeNotifier {
  SceneJobController();

  bool _running = false;
  bool _cancelled = false;
  double _progress = 0;
  String _message = '';
  String? _error;

  bool get isRunning => _running;
  bool get isCancelled => _cancelled;
  double get progress => _progress;
  String get message => _message;
  String? get error => _error;

  void _setProgress(double v, {String? message}) {
    _progress = v.clamp(0.0, 1.0);
    if (message != null) _message = message;
    notifyListeners();
  }

  Future<void> run(Future<void> Function(SceneJobController job) work) async {
    _running = true;
    _cancelled = false;
    _progress = 0;
    _message = '';
    _error = null;
    notifyListeners();
    try {
      await work(this);
      if (_cancelled) {
        _message = 'cancelled';
      } else {
        _progress = 1.0;
        _message = 'done';
      }
    } catch (e) {
      _error = e.toString();
      _message = 'failed';
    } finally {
      _running = false;
      notifyListeners();
    }
  }

  void cancel() {
    if (!_running) return;
    _cancelled = true;
    _message = 'cancelling';
    notifyListeners();
  }

  void setProgress(double value, {String? message}) => _setProgress(value, message: message);

  Future<void> cleanupPartial(List<String> paths) async {
    for (final p in paths) {
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }
}
