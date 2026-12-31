// GENERATED from lib/l10n_masks/masks_en.arb and masks_ar.arb.
// Edit the ARB files and update the two maps below to change the text.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Arabic and English strings for the Phase 11 masks screens, compiled from
/// the ARB files `lib/l10n_masks/masks_en.arb` and `masks_ar.arb`.
class MaskLocalizations {
  const MaskLocalizations(this._values);

  final Map<String, String> _values;

  String _get(String key) => _values[key] ?? key;

  String get editMasks => _get('editMasks');
  String get masksTitle => _get('masksTitle');
  String get masksOpen => _get('masksOpen');
  String get masksMode => _get('masksMode');
  String get masksModeErase => _get('masksModeErase');
  String get masksModeBackground => _get('masksModeBackground');
  String get masksModeFaceBlur => _get('masksModeFaceBlur');
  String get masksModeMagicMask => _get('masksModeMagicMask');
  String get masksRectX => _get('masksRectX');
  String get masksRectY => _get('masksRectY');
  String get masksRectW => _get('masksRectW');
  String get masksRectH => _get('masksRectH');
  String get masksStartMs => _get('masksStartMs');
  String get masksEndMs => _get('masksEndMs');
  String get masksReferenceMs => _get('masksReferenceMs');
  String get masksTrack => _get('masksTrack');
  String get masksDetectFaces => _get('masksDetectFaces');
  String get masksApply => _get('masksApply');
  String get masksApplied => _get('masksApplied');
  String get masksExport => _get('masksExport');
  String get masksExported => _get('masksExported');
  String get masksCancel => _get('masksCancel');
  String get masksRunning => _get('masksRunning');
  String get masksUndo => _get('masksUndo');
  String get masksRedo => _get('masksRedo');
  String get masksNoMedia => _get('masksNoMedia');
  String get masksError => _get('masksError');
  String get masksClassicalNote => _get('masksClassicalNote');
  String get masksMissingModel => _get('masksMissingModel');
  String get masksKeyframes => _get('masksKeyframes');

  String masksFacesFound(int count) => _get('masksFacesFound').replaceAll('{count}', '$count');
  String masksTrackedFrames(int count) => _get('masksTrackedFrames').replaceAll('{count}', '$count');

  static const LocalizationsDelegate<MaskLocalizations> delegate = _MaskDelegate();

  static MaskLocalizations of(BuildContext context) =>
      Localizations.of<MaskLocalizations>(context, MaskLocalizations)!;
}

class _MaskDelegate extends LocalizationsDelegate<MaskLocalizations> {
  const _MaskDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ar' || locale.languageCode == 'en';

  @override
  Future<MaskLocalizations> load(Locale locale) => SynchronousFuture<MaskLocalizations>(
        MaskLocalizations(locale.languageCode == 'ar' ? kMaskStringsAr : kMaskStringsEn),
      );

  @override
  bool shouldReload(covariant LocalizationsDelegate<MaskLocalizations> old) => false;
}

const Map<String, String> kMaskStringsEn = {
  'editMasks': 'Edit masks',
  'masksTitle': 'Masks & privacy',
  'masksOpen': 'Masks',
  'masksMode': 'Operation',
  'masksModeErase': 'Object erase',
  'masksModeBackground': 'Remove background',
  'masksModeFaceBlur': 'Face blur',
  'masksModeMagicMask': 'Magic mask (track)',
  'masksRectX': 'X %',
  'masksRectY': 'Y %',
  'masksRectW': 'Width %',
  'masksRectH': 'Height %',
  'masksStartMs': 'Start (ms)',
  'masksEndMs': 'End (ms)',
  'masksReferenceMs': 'Reference frame time (ms)',
  'masksTrack': 'Track mask',
  'masksDetectFaces': 'Detect faces',
  'masksApply': 'Apply to timeline',
  'masksApplied': 'Mask applied to the timeline.',
  'masksExport': 'Export',
  'masksExported': 'Export finished.',
  'masksCancel': 'Cancel',
  'masksRunning': 'Working…',
  'masksUndo': 'Undo',
  'masksRedo': 'Redo',
  'masksNoMedia': 'Add at least one video to the project first.',
  'masksError': 'The mask operation failed.',
  'masksClassicalNote': 'No machine-learning model is used: colour tracking, temporal fill from a reference frame, border-colour background removal, and skin-colour face detection. Results are good on simple backgrounds and a static camera, and weaker on complex backgrounds and camera motion.',
  'masksMissingModel': 'No machine-learning model is installed for this operation; the local classical path is used.',
  'masksKeyframes': 'Mask keyframes',
  'masksFacesFound': 'Faces found: {count}',
  'masksTrackedFrames': 'Tracked frames: {count}',
};

const Map<String, String> kMaskStringsAr = {
  'editMasks': 'تعديل الأقنعة',
  'masksTitle': 'الأقنعة والخصوصية',
  'masksOpen': 'الأقنعة',
  'masksMode': 'العملية',
  'masksModeErase': 'مسح كائن',
  'masksModeBackground': 'إزالة الخلفية',
  'masksModeFaceBlur': 'تمويه الوجوه',
  'masksModeMagicMask': 'قناع سحري (تتبع)',
  'masksRectX': 'س %',
  'masksRectY': 'ص %',
  'masksRectW': 'العرض %',
  'masksRectH': 'الارتفاع %',
  'masksStartMs': 'البداية (ملّي ثانية)',
  'masksEndMs': 'النهاية (ملّي ثانية)',
  'masksReferenceMs': 'زمن الإطار المرجعي (ملّي ثانية)',
  'masksTrack': 'تتبّع القناع',
  'masksDetectFaces': 'كشف الوجوه',
  'masksApply': 'تطبيق على الخط الزمني',
  'masksApplied': 'تم تطبيق القناع على الخط الزمني.',
  'masksExport': 'تصدير',
  'masksExported': 'تم التصدير.',
  'masksCancel': 'إلغاء',
  'masksRunning': 'جارٍ العمل…',
  'masksUndo': 'تراجع',
  'masksRedo': 'إعادة',
  'masksNoMedia': 'أضف فيديو واحدًا على الأقل إلى المشروع أولًا.',
  'masksError': 'فشلت عملية القناع.',
  'masksClassicalNote': 'لا يُستخدم نموذج تعلّم آلي: تتبّع لوني، ومسح زمني من إطار مرجعي، وإزالة خلفية بمطابقة لون الحدود، وكشف وجوه بألوان البشرة. النتائج جيدة على الخلفيات البسيطة والكاميرا الثابتة، وتضعف مع الخلفيات المعقدة وحركة الكاميرا.',
  'masksMissingModel': 'لا يوجد نموذج تعلّم آلي مثبت لهذه العملية؛ يُستخدم المسار الكلاسيكي المحلي.',
  'masksKeyframes': 'الإطارات المفتاحية للقناع',
  'masksFacesFound': 'الوجوه المكتشفة: {count}',
  'masksTrackedFrames': 'الإطارات المتتبعة: {count}',
};
