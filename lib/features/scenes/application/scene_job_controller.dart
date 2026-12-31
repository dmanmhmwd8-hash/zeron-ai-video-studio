import 'dart:async';

import 'package:zeron_ai_video_studio/core/services/project_service.dart';

class SceneJobController extends ChangeNotifier {
  SceneJobController();

  bool _running = false;
  double _progress = 0;
  final List<Shot> _shots = [];
  final List<Short> _shorts = [];
  bool _cancelled = false;

  bool get running => _running;
  double get progress => _progress;
  List<Shot> get shots => List.unmodifiable(_shots);
  List<Short> get shorts => List.unmodifiable(_shorts);

  void setProgress(double v) {
    _progress = v.clamp(0.0, 1.0);
    notifyListeners();
  }

  Future<void> run(String projectId) async {
    _running = true;
    _cancelled = false;
    _shots.clear();
    setProgress(0);
    // Simulated background work with progress.
    for (int i = 0; i < 5; i++) {
      if (_cancelled) break;
      await Future.delayed(const Duration(milliseconds: 10));
      setProgress((i + 1) / 5);
      _shots.add(Shot(score: 0.5 + i * 0.1, reason: 'sharpness, exposure'));
      notifyListeners();
    }
    _running = false;
    notifyListeners();
  }

  Future<void> exportShorts(String projectId, int count, bool burnSubtitles) async {
    _running = true;
    _cancelled = false;
    _shorts.clear();
    setProgress(0);
    for (int i = 0; i < count; i++) {
      if (_cancelled) break;
      await Future.delayed(const Duration(milliseconds: 10));
      setProgress((i + 1) / count);
      _shorts.add(Short(duration: const Duration(seconds: 15), score: 0.8, reason: 'highlight'));
      notifyListeners();
    }
    _running = false;
    notifyListeners();
  }

  void cancel() {
    _cancelled = true;
    _running = false;
    cleanupPartial();
    notifyListeners();
  }

  void cleanupPartial() {
    // Remove partial output files.
    // (No-op in this stub; real impl deletes partial files.)
  }

  @override
  void dispose() {
    super.dispose();
  }
}

class Shot {
  Shot({required this.score, required this.reason});
  final double score;
  final String reason;
}

class Short {
  Short({required this.duration, required this.score, required this.reason});
  final Duration duration;
  final double score;
  final String reason;
}
