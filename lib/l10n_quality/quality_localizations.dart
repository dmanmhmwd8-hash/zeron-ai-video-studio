// GENERATED from lib/l10n_quality/quality_en.arb and quality_ar.arb.
// Do not edit by hand: edit the ARB files and update this file.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Arabic and English strings for the Phase 12 colour and quality screen.
class QualityLocalizations {
  const QualityLocalizations(this._values);

  final Map<String, String> _values;

  String _get(String key) => _values[key] ?? key;

  String get editQuality => _get('editQuality');
  String get qualityOpen => _get('qualityOpen');
  String get qualityTitle => _get('qualityTitle');
  String get qualityTool => _get('qualityTool');
  String get qualityToolColorGrade => _get('qualityToolColorGrade');
  String get qualityToolColorMatch => _get('qualityToolColorMatch');
  String get qualityToolUpscale => _get('qualityToolUpscale');
  String get qualityToolSlowMotion => _get('qualityToolSlowMotion');
  String get qualityToolStabilize => _get('qualityToolStabilize');
  String get qualityToolDenoise => _get('qualityToolDenoise');
  String get qualityToolVoiceBalance => _get('qualityToolVoiceBalance');
  String get qualityExposure => _get('qualityExposure');
  String get qualityContrast => _get('qualityContrast');
  String get qualitySaturation => _get('qualitySaturation');
  String get qualityTemperature => _get('qualityTemperature');
  String get qualityTint => _get('qualityTint');
  String get qualityHighlights => _get('qualityHighlights');
  String get qualityShadows => _get('qualityShadows');
  String get qualityGamma => _get('qualityGamma');
  String get qualitySCurve => _get('qualitySCurve');
  String get qualityWbRed => _get('qualityWbRed');
  String get qualityWbGreen => _get('qualityWbGreen');
  String get qualityWbBlue => _get('qualityWbBlue');
  String get qualityLutPath => _get('qualityLutPath');
  String get qualityReferencePath => _get('qualityReferencePath');
  String get qualityReferenceMs => _get('qualityReferenceMs');
  String get qualityHistogram => _get('qualityHistogram');
  String get qualityUpscaleFactor => _get('qualityUpscaleFactor');
  String get qualitySharpen => _get('qualitySharpen');
  String get qualitySlowFactor => _get('qualitySlowFactor');
  String get qualitySlowInterpolated => _get('qualitySlowInterpolated');
  String get qualitySlowDuplicate => _get('qualitySlowDuplicate');
  String get qualitySmoothing => _get('qualitySmoothing');
  String get qualityCropPercent => _get('qualityCropPercent');
  String get qualityDenoiseFilter => _get('qualityDenoiseFilter');
  String get qualityStrength => _get('qualityStrength');
  String get qualityNoiseFloor => _get('qualityNoiseFloor');
  String get qualityReduction => _get('qualityReduction');
  String get qualityMusicPath => _get('qualityMusicPath');
  String get qualityVoiceGain => _get('qualityVoiceGain');
  String get qualityMusicGain => _get('qualityMusicGain');
  String get qualityTargetLufs => _get('qualityTargetLufs');
  String get qualityPreview => _get('qualityPreview');
  String get qualityBefore => _get('qualityBefore');
  String get qualityAfter => _get('qualityAfter');
  String get qualityApply => _get('qualityApply');
  String get qualityApplied => _get('qualityApplied');
  String get qualityExport => _get('qualityExport');
  String get qualityExported => _get('qualityExported');
  String get qualityCancel => _get('qualityCancel');
  String get qualityRunning => _get('qualityRunning');
  String get qualityUndo => _get('qualityUndo');
  String get qualityRedo => _get('qualityRedo');
  String get qualityNoMedia => _get('qualityNoMedia');
  String get qualityError => _get('qualityError');
  String get qualityEngineNote => _get('qualityEngineNote');
  String get qualityModelNote => _get('qualityModelNote');
  String get qualityMissingModel => _get('qualityMissingModel');

  String qualityMeasured(String text) => _get('qualityMeasured').replaceAll('{text}', text);

  static const LocalizationsDelegate<QualityLocalizations> delegate = _QualityDelegate();

  static QualityLocalizations of(BuildContext context) =>
      Localizations.of<QualityLocalizations>(context, QualityLocalizations)!;
}

class _QualityDelegate extends LocalizationsDelegate<QualityLocalizations> {
  const _QualityDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ar' || locale.languageCode == 'en';

  @override
  Future<QualityLocalizations> load(Locale locale) => SynchronousFuture<QualityLocalizations>(
        QualityLocalizations(locale.languageCode == 'ar' ? kQualityStringsAr : kQualityStringsEn),
      );

  @override
  bool shouldReload(covariant LocalizationsDelegate<QualityLocalizations> old) => false;
}

const Map<String, String> kQualityStringsEn = {
  'editQuality': 'Edit colour and quality',
  'qualityOpen': 'Colour & quality',
  'qualityTitle': 'Colour and image/audio quality',
  'qualityTool': 'Tool',
  'qualityToolColorGrade': 'Colour correction',
  'qualityToolColorMatch': 'Colour match to reference',
  'qualityToolUpscale': 'Upscale',
  'qualityToolSlowMotion': 'Slow motion',
  'qualityToolStabilize': 'Stabilisation',
  'qualityToolDenoise': 'Denoise (video and audio)',
  'qualityToolVoiceBalance': 'Voice isolation and balance',
  'qualityExposure': 'Exposure (stops)',
  'qualityContrast': 'Contrast',
  'qualitySaturation': 'Saturation',
  'qualityTemperature': 'Temperature',
  'qualityTint': 'Tint',
  'qualityHighlights': 'Highlights',
  'qualityShadows': 'Shadows',
  'qualityGamma': 'Gamma',
  'qualitySCurve': 'S-curve',
  'qualityWbRed': 'White balance red',
  'qualityWbGreen': 'White balance green',
  'qualityWbBlue': 'White balance blue',
  'qualityLutPath': 'LUT .cube file path (optional)',
  'qualityReferencePath': 'Reference clip or still path',
  'qualityReferenceMs': 'Reference time (ms)',
  'qualityHistogram': 'Histogram matching',
  'qualityUpscaleFactor': 'Upscale factor',
  'qualitySharpen': 'Sharpen',
  'qualitySlowFactor': 'Slow-down factor',
  'qualitySlowInterpolated': 'Motion interpolation (minterpolate)',
  'qualitySlowDuplicate': 'Frame duplication (safe fallback)',
  'qualitySmoothing': 'Smoothing',
  'qualityCropPercent': 'Crop per side %',
  'qualityDenoiseFilter': 'Video denoise filter',
  'qualityStrength': 'Strength',
  'qualityNoiseFloor': 'Noise floor (dB)',
  'qualityReduction': 'Reduction (dB)',
  'qualityMusicPath': 'Music track path (optional)',
  'qualityVoiceGain': 'Voice gain (dB)',
  'qualityMusicGain': 'Music gain (dB)',
  'qualityTargetLufs': 'Target loudness (LUFS)',
  'qualityPreview': 'Preview on first frame',
  'qualityBefore': 'Before',
  'qualityAfter': 'After',
  'qualityApply': 'Apply to timeline',
  'qualityApplied': 'Effect applied to the timeline.',
  'qualityExport': 'Export',
  'qualityExported': 'Export finished.',
  'qualityCancel': 'Cancel',
  'qualityRunning': 'Working…',
  'qualityUndo': 'Undo',
  'qualityRedo': 'Redo',
  'qualityNoMedia': 'Add at least one video to the project first.',
  'qualityError': 'The operation failed.',
  'qualityEngineNote': 'Engines: colour grade and colour match run in Dart on every frame; upscale uses FFmpeg lanczos + unsharp, or Real-ESRGAN (BSD-3) when its model package is installed; slow motion uses FFmpeg minterpolate or frame duplication; stabilisation uses FFmpeg vidstab; denoise uses hqdn3d/nlmeans and afftdn; voice isolation is a DSP band-limit plus spectral gate; balance uses loudnorm.',
  'qualityModelNote': 'Real-ESRGAN is not downloaded automatically. Without its model the FFmpeg lanczos path is used; the export engine line says which engine ran.',
  'qualityMissingModel': 'The Real-ESRGAN model is not installed. The local FFmpeg upscale path is used instead.',
  'qualityMeasured': 'Measured: {text}',
};

const Map<String, String> kQualityStringsAr = {
  'editQuality': 'تعديل اللون والجودة',
  'qualityOpen': 'اللون والجودة',
  'qualityTitle': 'تصحيح اللون وجودة الصورة والصوت',
  'qualityTool': 'الأداة',
  'qualityToolColorGrade': 'تصحيح الألوان',
  'qualityToolColorMatch': 'مطابقة اللون مع مرجع',
  'qualityToolUpscale': 'تكبير الدقة',
  'qualityToolSlowMotion': 'الحركة البطيئة',
  'qualityToolStabilize': 'التثبيت',
  'qualityToolDenoise': 'تقليل الضوضاء (فيديو وصوت)',
  'qualityToolVoiceBalance': 'عزل الصوت وموازنة المستويات',
  'qualityExposure': 'التعريض (درجات)',
  'qualityContrast': 'التباين',
  'qualitySaturation': 'التشبع',
  'qualityTemperature': 'درجة الحرارة',
  'qualityTint': 'الصبغة',
  'qualityHighlights': 'الإضاءات العالية',
  'qualityShadows': 'الظلال',
  'qualityGamma': 'غاما',
  'qualitySCurve': 'منحنى S',
  'qualityWbRed': 'توازن الأبيض: الأحمر',
  'qualityWbGreen': 'توازن الأبيض: الأخضر',
  'qualityWbBlue': 'توازن الأبيض: الأزرق',
  'qualityLutPath': 'مسار ملف LUT ‏(.cube) اختياري',
  'qualityReferencePath': 'مسار المقطع أو الصورة المرجعية',
  'qualityReferenceMs': 'زمن المرجع (ملّي ثانية)',
  'qualityHistogram': 'مطابقة المدرّج التكراري',
  'qualityUpscaleFactor': 'معامل التكبير',
  'qualitySharpen': 'الحدة',
  'qualitySlowFactor': 'معامل الإبطاء',
  'qualitySlowInterpolated': 'استيفاء الحركة (minterpolate)',
  'qualitySlowDuplicate': 'تكرار الإطارات (بديل آمن)',
  'qualitySmoothing': 'التنعيم',
  'qualityCropPercent': 'القص من كل جانب %',
  'qualityDenoiseFilter': 'مرشّح تقليل ضوضاء الفيديو',
  'qualityStrength': 'القوة',
  'qualityNoiseFloor': 'أرضية الضوضاء (ديسيبل)',
  'qualityReduction': 'التقليل (ديسيبل)',
  'qualityMusicPath': 'مسار مقطع الموسيقى (اختياري)',
  'qualityVoiceGain': 'كسب الصوت (ديسيبل)',
  'qualityMusicGain': 'كسب الموسيقى (ديسيبل)',
  'qualityTargetLufs': 'الجهر المستهدف (LUFS)',
  'qualityPreview': 'معاينة على الإطار الأول',
  'qualityBefore': 'قبل',
  'qualityAfter': 'بعد',
  'qualityApply': 'تطبيق على الخط الزمني',
  'qualityApplied': 'تم تطبيق التأثير على الخط الزمني.',
  'qualityExport': 'تصدير',
  'qualityExported': 'تم التصدير.',
  'qualityCancel': 'إلغاء',
  'qualityRunning': 'جارٍ العمل…',
  'qualityUndo': 'تراجع',
  'qualityRedo': 'إعادة',
  'qualityNoMedia': 'أضف فيديو واحدًا على الأقل إلى المشروع أولًا.',
  'qualityError': 'فشلت العملية.',
  'qualityEngineNote': 'المحركات: تصحيح اللون والمطابقة يعملان في Dart على كل إطار؛ التكبير يستخدم FFmpeg lanczos مع زيادة الحدة، أو Real-ESRGAN ‏(BSD-3) عند تثبيت حزمة النموذج؛ الحركة البطيئة تستخدم FFmpeg minterpolate أو تكرار الإطارات؛ التثبيت يستخدم FFmpeg vidstab؛ تقليل الضوضاء يستخدم hqdn3d/nlmeans وafftdn؛ عزل الصوت هو تحديد نطاق صوتي مع بوابة طيفية؛ والموازنة تستخدم loudnorm.',
  'qualityModelNote': 'لا يُنزَّل نموذج Real-ESRGAN تلقائيًا. بدون النموذج يُستخدم مسار FFmpeg ‏lanczos، وسطر المحرك في نتيجة التصدير يوضح أي محرك عمل.',
  'qualityMissingModel': 'نموذج Real-ESRGAN غير مثبت. يُستخدم مسار FFmpeg المحلي للتكبير بدلًا منه.',
  'qualityMeasured': 'القياس: {text}',
};
