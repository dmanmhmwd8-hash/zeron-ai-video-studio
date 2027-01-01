// GENERATED from lib/l10n_style/style_en.arb and style_ar.arb.
// Do not edit by hand: edit the ARB files and update this file.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Arabic and English strings for the Phase 13 local style screen.
class StyleLocalizations {
  const StyleLocalizations(this._values);

  final Map<String, String> _values;

  String _get(String key) => _values[key] ?? key;

  String get editStyle => _get('editStyle');
  String get styleOpen => _get('styleOpen');
  String get styleTitle => _get('styleTitle');
  String get styleIntro => _get('styleIntro');
  String get styleEmptyTitle => _get('styleEmptyTitle');
  String get styleEmptyHint => _get('styleEmptyHint');
  String get styleNeverLearned => _get('styleNeverLearned');
  String get styleLearn => _get('styleLearn');
  String get styleLearning => _get('styleLearning');
  String get styleCancel => _get('styleCancel');
  String get styleLearned => _get('styleLearned');
  String get styleCancelled => _get('styleCancelled');
  String get styleDeleted => _get('styleDeleted');
  String get styleProfileName => _get('styleProfileName');
  String get styleVersion => _get('styleVersion');
  String get styleProjects => _get('styleProjects');
  String get styleShots => _get('styleShots');
  String get stylePreviewTitle => _get('stylePreviewTitle');
  String get styleLimitsTitle => _get('styleLimitsTitle');
  String get styleBuildPlan => _get('styleBuildPlan');
  String get stylePlanTitle => _get('stylePlanTitle');
  String get styleAccept => _get('styleAccept');
  String get styleSkip => _get('styleSkip');
  String get styleApply => _get('styleApply');
  String get styleApplied => _get('styleApplied');
  String get styleDelete => _get('styleDelete');
  String get styleDeleteConfirmTitle => _get('styleDeleteConfirmTitle');
  String get styleDeleteConfirmBody => _get('styleDeleteConfirmBody');
  String get styleDeleteConfirm => _get('styleDeleteConfirm');
  String get styleFallback => _get('styleFallback');
  String get styleError => _get('styleError');
  String get styleNoMedia => _get('styleNoMedia');
  String get styleEngineNote => _get('styleEngineNote');
  String get styleOldProfileNote => _get('styleOldProfileNote');

  String styleLearnProgress({required int done, required int total}) =>
      _get('styleLearnProgress').replaceAll('{done}', '$done').replaceAll('{total}', '$total');

  static const LocalizationsDelegate<StyleLocalizations> delegate = _StyleDelegate();

  static StyleLocalizations of(BuildContext context) =>
      Localizations.of<StyleLocalizations>(context, StyleLocalizations)!;
}

class _StyleDelegate extends LocalizationsDelegate<StyleLocalizations> {
  const _StyleDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ar' || locale.languageCode == 'en';

  @override
  Future<StyleLocalizations> load(Locale locale) => SynchronousFuture<StyleLocalizations>(
        StyleLocalizations(locale.languageCode == 'ar' ? kStyleStringsAr : kStyleStringsEn),
      );

  @override
  bool shouldReload(covariant LocalizationsDelegate<StyleLocalizations> old) => false;
}

const Map<String, String> kStyleStringsEn = {
  'editStyle': 'Style',
  'styleOpen': 'Editing style',
  'styleTitle': 'Local editing style',
  'styleIntro': 'The app can learn your editing habits from your saved projects on this device only. Nothing is uploaded. You can delete the profile at any time.',
  'styleEmptyTitle': 'Your style has not been learned yet.',
  'styleEmptyHint': 'Press the learn button to analyse the projects saved on this device. Everything stays local.',
  'styleNeverLearned': 'Never learned',
  'styleLearn': 'Learn my style from my projects',
  'styleLearning': 'Learning…',
  'styleLearnProgress': 'Learning: {done} of {total} projects',
  'styleCancel': 'Cancel',
  'styleLearned': 'The style was learned and saved on disk.',
  'styleCancelled': 'Learning was cancelled. Nothing was saved.',
  'styleDeleted': 'The style profile was deleted from disk and from settings.',
  'styleProfileName': 'Profile name',
  'styleVersion': 'Version',
  'styleProjects': 'Projects',
  'styleShots': 'Shots',
  'stylePreviewTitle': 'What was learned',
  'styleLimitsTitle': 'What learning cannot know',
  'styleBuildPlan': 'Propose an edit plan',
  'stylePlanTitle': 'Proposed plan',
  'styleAccept': 'Accept',
  'styleSkip': 'Skip',
  'styleApply': 'Apply accepted items',
  'styleApplied': 'The accepted items were applied to the timeline. You can undo.',
  'styleDelete': 'Delete style profile',
  'styleDeleteConfirmTitle': 'Delete the style profile?',
  'styleDeleteConfirmBody': 'The file is deleted from disk and its settings key is removed. The screen returns to the never-learned state.',
  'styleDeleteConfirm': 'Yes, delete',
  'styleFallback': 'No style profile exists, or its data is too small. The rule-based director was used instead.',
  'styleError': 'The operation failed.',
  'styleNoMedia': 'Add a video clip to the project first.',
  'styleEngineNote': 'Learning reads saved project files on this device only. Nothing is sent to the network. The profile can be deleted at any time.',
  'styleOldProfileNote': 'A style profile file was found without a settings entry. It is shown here and can be deleted.',
};

const Map<String, String> kStyleStringsAr = {
  'editStyle': 'الأسلوب',
  'styleOpen': 'أسلوب المونتاج',
  'styleTitle': 'أسلوب المونتاج المحلي',
  'styleIntro': 'يتعلم التطبيق عادات المونتاج من مشاريعك المحفوظة على هذا الجهاز فقط. لا يُرسل أي شيء إلى الشبكة، ويمكنك حذف الملف في أي وقت.',
  'styleEmptyTitle': 'لم يتم تعلم أسلوبك بعد.',
  'styleEmptyHint': 'اضغط زر التعلم لتحليل المشاريع المحفوظة على هذا الجهاز. كل شيء يبقى محليًا.',
  'styleNeverLearned': 'لم يتم التعلم',
  'styleLearn': 'تعلّم أسلوبي من مشاريعي',
  'styleLearning': 'جارٍ التعلم…',
  'styleLearnProgress': 'جارٍ التعلم: {done} من {total} مشروعًا',
  'styleCancel': 'إلغاء',
  'styleLearned': 'تم تعلم الأسلوب وحفظه على القرص.',
  'styleCancelled': 'تم إلغاء التعلم، ولم يُحفظ شيء.',
  'styleDeleted': 'تم حذف ملف الأسلوب من القرص ومن الإعدادات.',
  'styleProfileName': 'اسم الملف',
  'styleVersion': 'الإصدار',
  'styleProjects': 'عدد المشاريع',
  'styleShots': 'عدد اللقطات',
  'stylePreviewTitle': 'ما تعلمه التطبيق',
  'styleLimitsTitle': 'ما لا يستطيع التعلم معرفته',
  'styleBuildPlan': 'اقترح خطة مونتاج',
  'stylePlanTitle': 'الخطة المقترحة',
  'styleAccept': 'اقبل',
  'styleSkip': 'تجاوز',
  'styleApply': 'طبّق البنود المقبولة',
  'styleApplied': 'تم تطبيق البنود المقبولة على الخط الزمني، ويمكن التراجع.',
  'styleDelete': 'احذف ملف الأسلوب',
  'styleDeleteConfirmTitle': 'حذف ملف الأسلوب؟',
  'styleDeleteConfirmBody': 'سيُحذف الملف من القرص وتُزال إشارته من الإعدادات، وتعود الشاشة إلى حالة «لم يتم تعلم أسلوبك بعد».',
  'styleDeleteConfirm': 'نعم، احذف',
  'styleFallback': 'لا يوجد ملف أسلوب أو بياناته غير كافية؛ استُخدم المخرج القاعدي بدلًا منه.',
  'styleError': 'فشلت العملية.',
  'styleNoMedia': 'أضف مقطع فيديو إلى المشروع أولًا.',
  'styleEngineNote': 'التعلم يقرأ ملفات المشاريع المحفوظة على هذا الجهاز فقط. لا يُرسل أي شيء إلى الشبكة، ويمكن حذف الملف في أي وقت.',
  'styleOldProfileNote': 'وُجد ملف أسلوب بدون إشارة في الإعدادات. يظهر هنا ويمكن حذفه.',
};
