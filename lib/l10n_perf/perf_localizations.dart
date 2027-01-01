// Strings for Phase 14 performance, encoder and GPU queue messages.
// Kept in their own folder because the main ARB files cannot be edited here.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class PerfLocalizations {
  const PerfLocalizations(this._values);

  final Map<String, String> _values;

  String _get(String key) => _values[key] ?? key;

  String get perfEncoderTitle => _get('perfEncoderTitle');
  String get perfEncoderNvenc => _get('perfEncoderNvenc');
  String get perfEncoderCpu => _get('perfEncoderCpu');
  String get perfEncoderNotProbed => _get('perfEncoderNotProbed');
  String get perfGpuWaiting => _get('perfGpuWaiting');

  /// One Arabic line that says which encoder the next export uses.
  String encoderLine({required String encoder, required bool nvenc, required bool probed}) {
    if (!probed) {
      return _get('perfEncoderNotProbed').replaceAll('{encoder}', encoder);
    }
    final key = nvenc ? 'perfEncoderNvenc' : 'perfEncoderCpu';
    return _get(key).replaceAll('{encoder}', encoder);
  }

  String get perfPresetFast => _get('perfPresetFast');
  String get perfPresetBalanced => _get('perfPresetBalanced');
  String get perfPresetQuality => _get('perfPresetQuality');

  static const LocalizationsDelegate<PerfLocalizations> delegate = _PerfDelegate();

  static PerfLocalizations of(BuildContext context) =>
      Localizations.of<PerfLocalizations>(context, PerfLocalizations) ??
      const PerfLocalizations(kPerfStringsAr);
}

class _PerfDelegate extends LocalizationsDelegate<PerfLocalizations> {
  const _PerfDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ar' || locale.languageCode == 'en';

  @override
  Future<PerfLocalizations> load(Locale locale) => SynchronousFuture<PerfLocalizations>(
        PerfLocalizations(locale.languageCode == 'ar' ? kPerfStringsAr : kPerfStringsEn),
      );

  @override
  bool shouldReload(covariant LocalizationsDelegate<PerfLocalizations> old) => false;
}

const Map<String, String> kPerfStringsEn = {
  'perfEncoderTitle': 'Video encoder',
  'perfEncoderNvenc': 'Hardware encoder in use (NVENC): {encoder}',
  'perfEncoderCpu': 'Software encoder in use (CPU): {encoder}',
  'perfEncoderNotProbed': 'Encoder not detected yet: {encoder} is used safely',
  'perfGpuWaiting': 'Waiting: another GPU job or export is running now. This job starts when it finishes.',
  'perfPresetFast': 'Fast',
  'perfPresetBalanced': 'Balanced',
  'perfPresetQuality': 'Quality',
};

const Map<String, String> kPerfStringsAr = {
  'perfEncoderTitle': 'مُرمِّز الفيديو',
  'perfEncoderNvenc': 'يُستخدم المُرمِّز العتادي (NVENC): {encoder}',
  'perfEncoderCpu': 'يُستخدم المُرمِّز البرمجي (المعالج): {encoder}',
  'perfEncoderNotProbed': 'لم يُفحص المُرمِّز بعد: يُستخدم {encoder} بأمان',
  'perfGpuWaiting': 'في الانتظار: مهمة رسوميات أو تصدير آخر يعمل الآن، وستبدأ هذه المهمة بعد انتهائه.',
  'perfPresetFast': 'سريع',
  'perfPresetBalanced': 'متوازن',
  'perfPresetQuality': 'جودة',
};
