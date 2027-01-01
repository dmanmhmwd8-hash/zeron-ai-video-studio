/// Local, deletable style profile learned from the owner's own projects
/// (Phase 13). No network is used anywhere in this feature.
///
/// Every number below comes from real project JSON on disk: timelines, tracks,
/// clips, transitions, subtitle styles, colour choices, speed, transforms,
/// audio settings and title clips. Nothing is uploaded and nothing leaves the
/// device.
library;

class StyleCuts {
  const StyleCuts({
    required this.shotCount,
    required this.minMs,
    required this.meanMs,
    required this.maxMs,
    required this.cutRatePerMin,
    required this.histogram,
  });

  final int shotCount;
  final int minMs;
  final int meanMs;
  final int maxMs;

  /// Cuts per minute of finished timeline.
  final double cutRatePerMin;

  /// Buckets: [<2 s, 2-4 s, 4-8 s, >=8 s].
  final List<int> histogram;

  Map<String, dynamic> toJson() => {
    'shotCount': shotCount,
    'minMs': minMs,
    'meanMs': meanMs,
    'maxMs': maxMs,
    'cutRatePerMin': cutRatePerMin,
    'histogram': histogram,
  };

  factory StyleCuts.fromJson(Map<String, dynamic> j) => StyleCuts(
    shotCount: _int(j['shotCount']),
    minMs: _int(j['minMs']),
    meanMs: _int(j['meanMs']),
    maxMs: _int(j['maxMs']),
    cutRatePerMin: _dbl(j['cutRatePerMin']),
    histogram: [
      for (final v in (j['histogram'] as List? ?? const [])) _int(v),
    ],
  );
}

class StyleTransitions {
  const StyleTransitions({
    required this.total,
    required this.counts,
    required this.meanDurationMs,
    required this.dominantType,
  });

  final int total;
  final Map<String, int> counts;
  final double meanDurationMs;
  final String? dominantType;

  Map<String, dynamic> toJson() => {
    'total': total,
    'counts': counts,
    'meanDurationMs': meanDurationMs,
    'dominantType': dominantType,
  };

  factory StyleTransitions.fromJson(Map<String, dynamic> j) =>
      StyleTransitions(
        total: _int(j['total']),
        counts: {
          for (final e in (j['counts'] as Map? ?? const {}).entries)
            '${e.key}': _int(e.value),
        },
        meanDurationMs: _dbl(j['meanDurationMs']),
        dominantType: j['dominantType'] as String?,
      );
}

class StyleTrims {
  const StyleTrims({
    required this.samples,
    required this.meanHeadPadMs,
    required this.meanTailPadMs,
  });

  final int samples;
  final double meanHeadPadMs;
  final double meanTailPadMs;

  Map<String, dynamic> toJson() => {
    'samples': samples,
    'meanHeadPadMs': meanHeadPadMs,
    'meanTailPadMs': meanTailPadMs,
  };

  factory StyleTrims.fromJson(Map<String, dynamic> j) => StyleTrims(
    samples: _int(j['samples']),
    meanHeadPadMs: _dbl(j['meanHeadPadMs']),
    meanTailPadMs: _dbl(j['meanTailPadMs']),
  );
}

class StyleSubtitles {
  const StyleSubtitles({
    required this.samples,
    required this.meanFontSize,
    required this.position,
    required this.maxLines,
    required this.karaoke,
    required this.karaokeFraction,
    required this.meanCueDurationMs,
    required this.meanCharsPerLine,
  });

  final int samples;
  final double meanFontSize;
  final String position;
  final int maxLines;
  final bool karaoke;
  final double karaokeFraction;
  final double meanCueDurationMs;
  final double meanCharsPerLine;

  Map<String, dynamic> toJson() => {
    'samples': samples,
    'meanFontSize': meanFontSize,
    'position': position,
    'maxLines': maxLines,
    'karaoke': karaoke,
    'karaokeFraction': karaokeFraction,
    'meanCueDurationMs': meanCueDurationMs,
    'meanCharsPerLine': meanCharsPerLine,
  };

  factory StyleSubtitles.fromJson(Map<String, dynamic> j) => StyleSubtitles(
    samples: _int(j['samples']),
    meanFontSize: _dbl(j['meanFontSize']),
    position: (j['position'] as String?) ?? 'bottom',
    maxLines: _int(j['maxLines']),
    karaoke: j['karaoke'] == true,
    karaokeFraction: _dbl(j['karaokeFraction']),
    meanCueDurationMs: _dbl(j['meanCueDurationMs']),
    meanCharsPerLine: _dbl(j['meanCharsPerLine']),
  );
}

class StyleColor {
  const StyleColor({
    required this.gradedClips,
    required this.lutClips,
    required this.luts,
    required this.meanExposure,
    required this.meanContrast,
    required this.meanSaturation,
    required this.meanTemperature,
    required this.meanTint,
  });

  final int gradedClips;
  final int lutClips;
  final List<String> luts;
  final double meanExposure;
  final double meanContrast;
  final double meanSaturation;
  final double meanTemperature;
  final double meanTint;

  Map<String, dynamic> toJson() => {
    'gradedClips': gradedClips,
    'lutClips': lutClips,
    'luts': luts,
    'meanExposure': meanExposure,
    'meanContrast': meanContrast,
    'meanSaturation': meanSaturation,
    'meanTemperature': meanTemperature,
    'meanTint': meanTint,
  };

  factory StyleColor.fromJson(Map<String, dynamic> j) => StyleColor(
    gradedClips: _int(j['gradedClips']),
    lutClips: _int(j['lutClips']),
    luts: [for (final v in (j['luts'] as List? ?? const [])) '$v'],
    meanExposure: _dbl(j['meanExposure']),
    meanContrast: _dbl(j['meanContrast']),
    meanSaturation: _dbl(j['meanSaturation']),
    meanTemperature: _dbl(j['meanTemperature']),
    meanTint: _dbl(j['meanTint']),
  );
}

class StyleSpeed {
  const StyleSpeed({required this.changedClips, required this.meanSpeed});

  final int changedClips;
  final double meanSpeed;

  Map<String, dynamic> toJson() => {
    'changedClips': changedClips,
    'meanSpeed': meanSpeed,
  };

  factory StyleSpeed.fromJson(Map<String, dynamic> j) =>
      StyleSpeed(changedClips: _int(j['changedClips']), meanSpeed: _dbl(j['meanSpeed']));
}

class StyleReframe {
  const StyleReframe({required this.reframedClips, required this.meanScale});

  final int reframedClips;
  final double meanScale;

  Map<String, dynamic> toJson() => {
    'reframedClips': reframedClips,
    'meanScale': meanScale,
  };

  factory StyleReframe.fromJson(Map<String, dynamic> j) => StyleReframe(
    reframedClips: _int(j['reframedClips']),
    meanScale: _dbl(j['meanScale']),
  );
}

class StyleAudio {
  const StyleAudio({
    required this.projectSamples,
    required this.normalizeFraction,
    required this.meanTargetLufs,
    required this.duckingFraction,
    required this.meanDuckingDb,
    required this.audioClips,
    required this.meanAudioClipVolume,
  });

  final int projectSamples;

  /// Share of projects with loudness normalisation on (0..1).
  final double normalizeFraction;

  /// Mean target LUFS over the projects that normalise.
  final double meanTargetLufs;

  /// Share of projects with ducking on (0..1).
  final double duckingFraction;

  /// Mean ducking amount in dB over the projects that duck.
  final double meanDuckingDb;

  /// Audio-track clips counted for [meanAudioClipVolume].
  final int audioClips;
  final double meanAudioClipVolume;

  Map<String, dynamic> toJson() => {
    'projectSamples': projectSamples,
    'normalizeFraction': normalizeFraction,
    'meanTargetLufs': meanTargetLufs,
    'duckingFraction': duckingFraction,
    'meanDuckingDb': meanDuckingDb,
    'audioClips': audioClips,
    'meanAudioClipVolume': meanAudioClipVolume,
  };

  factory StyleAudio.fromJson(Map<String, dynamic> j) => StyleAudio(
    projectSamples: _int(j['projectSamples']),
    normalizeFraction: _dbl(j['normalizeFraction']),
    meanTargetLufs: _dbl(j['meanTargetLufs']),
    duckingFraction: _dbl(j['duckingFraction']),
    meanDuckingDb: _dbl(j['meanDuckingDb']),
    audioClips: _int(j['audioClips']),
    meanAudioClipVolume: _dbl(j['meanAudioClipVolume']),
  );
}

class StyleTitles {
  const StyleTitles({
    required this.titleCount,
    required this.meanFirstTitleStartMs,
    required this.meanTitleDurationMs,
  });

  final int titleCount;
  final double meanFirstTitleStartMs;
  final double meanTitleDurationMs;

  Map<String, dynamic> toJson() => {
    'titleCount': titleCount,
    'meanFirstTitleStartMs': meanFirstTitleStartMs,
    'meanTitleDurationMs': meanTitleDurationMs,
  };

  factory StyleTitles.fromJson(Map<String, dynamic> j) => StyleTitles(
    titleCount: _int(j['titleCount']),
    meanFirstTitleStartMs: _dbl(j['meanFirstTitleStartMs']),
    meanTitleDurationMs: _dbl(j['meanTitleDurationMs']),
  );
}

/// A named, versioned local style profile. Stored on disk as JSON in
/// `<app data>/style/style_profile.json`.
class StyleProfile {
  const StyleProfile({
    required this.version,
    required this.name,
    required this.createdAt,
    required this.projectCount,
    required this.projectNames,
    required this.cuts,
    required this.transitions,
    required this.trims,
    required this.subtitles,
    required this.color,
    required this.speed,
    required this.reframe,
    required this.audio,
    required this.titles,
  });

  static const int currentVersion = 1;

  /// Minimum data needed before the profile may drive a plan. With less, the
  /// app falls back to the rule-based director and says so in the UI.
  static const int minProjects = 1;
  static const int minShots = 2;

  final int version;
  final String name;
  final DateTime createdAt;
  final int projectCount;
  final List<String> projectNames;
  final StyleCuts cuts;
  final StyleTransitions transitions;
  final StyleTrims trims;
  final StyleSubtitles subtitles;
  final StyleColor color;
  final StyleSpeed speed;
  final StyleReframe reframe;
  final StyleAudio audio;
  final StyleTitles titles;

  /// Stable id stored in settings while this profile exists.
  String get id => 'local_style_v$version-$name';

  bool get hasEnoughData =>
      projectCount >= minProjects && cuts.shotCount >= minShots;

  /// What the learner cannot infer from project JSON. Shown in the Arabic
  /// preview so the owner knows the limits.
  List<String> get limitationsAr => const [
    'توقيت الصورة المصغّرة: ملف المشروع لا يخزّن وقت التقاط الصورة المصغّرة، لذلك لم يُتعلَّم.',
    'ملفات التصدير: الملف المصدَّر لا يحمل نسخة من الخط الزمني، لذلك تُقرأ الإشارات من ملفات المشاريع المحفوظة فقط.',
    'الحشو حول الكلام يُقدَّر من نقطة بداية المقطع في المصدر ومن مدته، وليس من كشف الكلام.',
  ];

  /// Arabic preview lines with the real learned numbers. Used by the screen
  /// and checked by the tests.
  List<String> previewLinesAr() {
    final h = cuts.histogram.length == 4 ? cuts.histogram : const [0, 0, 0, 0];
    final lutText = color.luts.isEmpty ? 'لا يوجد' : color.luts.join('، ');
    return [
      'تم التعلم من $projectCount مشروعًا و ${cuts.shotCount} لقطة فيديو.',
      'طول اللقطة: الأدنى ${cuts.minMs} مللي ثانية، المتوسط ${cuts.meanMs} مللي ثانية، الأقصى ${cuts.maxMs} مللي ثانية.',
      'معدل القطع: ${cuts.cutRatePerMin.toStringAsFixed(2)} قطع في الدقيقة.',
      'توزيع أطوال اللقطات: أقل من ثانيتين ${h[0]}، من 2 إلى 4 ثوانٍ ${h[1]}، من 4 إلى 8 ثوانٍ ${h[2]}، 8 ثوانٍ أو أكثر ${h[3]}.',
      'الانتقالات: ${transitions.total} انتقالًا، النوع الأكثر استخدامًا: ${transitions.dominantType ?? 'لا يوجد'}، ومتوسط المدة ${transitions.meanDurationMs.toStringAsFixed(0)} مللي ثانية.',
      'الحشو حول الكلام (تقدير من نقاط القطع): البداية ${trims.meanHeadPadMs.toStringAsFixed(0)} مللي ثانية، النهاية ${trims.meanTailPadMs.toStringAsFixed(0)} مللي ثانية.',
      'الترجمة: حجم الخط ${subtitles.meanFontSize.toStringAsFixed(1)}، الموضع ${subtitles.position}، أقصى عدد أسطر ${subtitles.maxLines}، الكاريوكي ${subtitles.karaoke ? 'مفعّل' : 'غير مفعّل'}، متوسط مدة العرض ${subtitles.meanCueDurationMs.toStringAsFixed(0)} مللي ثانية، متوسط الأحرف في السطر ${subtitles.meanCharsPerLine.toStringAsFixed(1)}.',
      'اللون: ${color.gradedClips} لقطة مصححة اللون، ${color.lutClips} لقطة بملف LUT ($lutText)، ومتوسط التعريض ${color.meanExposure.toStringAsFixed(2)} والتباين ${color.meanContrast.toStringAsFixed(2)} والتشبع ${color.meanSaturation.toStringAsFixed(2)}.',
      'السرعة: ${speed.changedClips} لقطة بسرعة معدلة، ومتوسط السرعة ${speed.meanSpeed.toStringAsFixed(2)} ضعفًا.',
      'إعادة التأطير: ${reframe.reframedClips} لقطة بمقياس أو موضع مختلف، ومتوسط المقياس ${reframe.meanScale.toStringAsFixed(2)}.',
      'الصوت: الجهر مستهدف في ${(audio.normalizeFraction * 100).toStringAsFixed(0)}% من المشاريع بمتوسط ${audio.meanTargetLufs.toStringAsFixed(1)} LUFS، وتخفيض الموسيقى تحت الكلام في ${(audio.duckingFraction * 100).toStringAsFixed(0)}% منها بمقدار ${audio.meanDuckingDb.toStringAsFixed(1)} ديسيبل، ومتوسط مستوى مقاطع الصوت ${audio.meanAudioClipVolume.toStringAsFixed(2)}.',
      'العناوين: ${titles.titleCount} عنوانًا، وأول عنوان يبدأ عند ${titles.meanFirstTitleStartMs.toStringAsFixed(0)} مللي ثانية، ومتوسط مدة العنوان ${titles.meanTitleDurationMs.toStringAsFixed(0)} مللي ثانية.',
    ];
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    'name': name,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'projectCount': projectCount,
    'projectNames': projectNames,
    'cuts': cuts.toJson(),
    'transitions': transitions.toJson(),
    'trims': trims.toJson(),
    'subtitles': subtitles.toJson(),
    'color': color.toJson(),
    'speed': speed.toJson(),
    'reframe': reframe.toJson(),
    'audio': audio.toJson(),
    'titles': titles.toJson(),
  };

  factory StyleProfile.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> m(Object? v) =>
        v is Map ? Map<String, dynamic>.from(v) : const {};
    return StyleProfile(
      version: _int(j['version'], fallback: currentVersion),
      name: (j['name'] as String?) ?? 'style',
      createdAt:
          DateTime.tryParse('${j['createdAt']}')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      projectCount: _int(j['projectCount']),
      projectNames: [
        for (final v in (j['projectNames'] as List? ?? const [])) '$v',
      ],
      cuts: StyleCuts.fromJson(m(j['cuts'])),
      transitions: StyleTransitions.fromJson(m(j['transitions'])),
      trims: StyleTrims.fromJson(m(j['trims'])),
      subtitles: StyleSubtitles.fromJson(m(j['subtitles'])),
      color: StyleColor.fromJson(m(j['color'])),
      speed: StyleSpeed.fromJson(m(j['speed'])),
      reframe: StyleReframe.fromJson(m(j['reframe'])),
      audio: StyleAudio.fromJson(m(j['audio'])),
      titles: StyleTitles.fromJson(m(j['titles'])),
    );
  }
}

int _int(Object? v, {int fallback = 0}) {
  if (v is int) return v;
  if (v is num) return v.round();
  return int.tryParse('$v') ?? fallback;
}

double _dbl(Object? v, {double fallback = 0}) {
  if (v is num) return v.toDouble();
  return double.tryParse('$v') ?? fallback;
}
