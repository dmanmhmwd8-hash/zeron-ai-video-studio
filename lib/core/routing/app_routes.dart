/// Every route path of the app in one place.
///
/// Phase 1 registers only the routes listed under "Phase 1". The paths under
/// "Later phases" are reserved and deliberately NOT registered in the router:
/// no screen links to them, so nothing can look like a working feature
/// before it exists. When a phase lands, register its route in `app_router.dart`.
abstract final class AppRoutes {
  // Phase 1 — registered.
  static const String splash = '/';
  static const String onboarding = '/onboarding';
  static const String home = '/home';
  static const String library = '/library';
  static const String settings = '/settings';
  static const String newProject = '/projects/new';
  static const String projectDetail = '/projects/:id';
  static const String projectMedia = '/projects/:id/media';

  // Phase 2 — registered.
  static const String editorWorkspace = '/projects/:id/editor';

  // Phase 3 — registered.
  static const String export = '/projects/:id/export';

  // Phase 5 — registered.
  static const String subtitles = '/projects/:id/subtitles';

  // Phase 9 — registered.
  static const String scenes = '/projects/:id/scenes';
  static const String shorts = '/projects/:id/shorts';

  // Phase 10 — registered.
  static const String cameraSwitch = '/projects/:id/camera-switch';

  // Phase 11 — registered.
  static const String masks = '/projects/:id/masks';

  // Phase 12 — registered.
  static const String quality = '/projects/:id/quality';

  // Phase 13 — registered.
  static const String style = '/projects/:id/style';

  // Phase 6 — registered.
  static const String audio = '/projects/:id/audio';
  static const String effects = '/projects/:id/effects';
  static const String aiTools = '/projects/:id/ai-tools';

  static String project(String projectId) => '/projects/$projectId';
  static String projectMediaImport(String projectId) =>
      '/projects/$projectId/media';

  // Later phases — defined, not registered.
  static const String timelineEditor = '/projects/:id/timeline';
  static const String aiDirector = '/projects/:id/ai-director';
  static const String colorGrading = '/projects/:id/color';

  static String editorWorkspaceFor(String projectId) =>
      '/projects/$projectId/editor';
  static String timelineEditorFor(String projectId) =>
      '/projects/$projectId/timeline';
  static String aiDirectorFor(String projectId) =>
      '/projects/$projectId/ai-director';
  static String aiToolsFor(String projectId) => '/projects/$projectId/ai-tools';
  static String effectsFor(String projectId) => '/projects/$projectId/effects';
  static String audioFor(String projectId) => '/projects/$projectId/audio';
  static String subtitlesFor(String projectId) =>
      '/projects/$projectId/subtitles';
  static String scenesFor(String projectId) => '/projects/$projectId/scenes';
  static String shortsFor(String projectId) => '/projects/$projectId/shorts';
  static String cameraSwitchFor(String projectId) =>
      '/projects/$projectId/camera-switch';
  static String masksFor(String projectId) => '/projects/$projectId/masks';
  static String qualityFor(String projectId) => '/projects/$projectId/quality';
  static String styleFor(String projectId) => '/projects/$projectId/style';
  static String colorGradingFor(String projectId) =>
      '/projects/$projectId/color';
  static String exportFor(String projectId) => '/projects/$projectId/export';
}
