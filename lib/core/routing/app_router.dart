import 'package:go_router/go_router.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/screens/editor_screen.dart';
import 'package:zeron_ai_video_studio/features/onboarding/presentation/onboarding_screen.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/screens/home_dashboard_screen.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/screens/media_import_screen.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/screens/new_project_screen.dart';
import 'package:zeron_ai_video_studio/features/export/presentation/export_screen.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/screens/project_detail_screen.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/screens/project_library_screen.dart';
import 'package:zeron_ai_video_studio/features/settings/presentation/settings_screen.dart';
import 'package:zeron_ai_video_studio/features/splash/presentation/splash_screen.dart';
import 'package:zeron_ai_video_studio/features/subtitles/presentation/subtitle_screen.dart';
import 'package:zeron_ai_video_studio/features/ai_director/presentation/ai_director_screen.dart';
import 'package:zeron_ai_video_studio/features/studio/presentation/studio_screens.dart';
import 'package:zeron_ai_video_studio/features/scenes/presentation/scenes_screen.dart';
import 'package:zeron_ai_video_studio/features/scenes/presentation/shorts_screen.dart';
import 'package:zeron_ai_video_studio/features/camera_switch/presentation/camera_switch_screen.dart';
import 'package:zeron_ai_video_studio/features/masks/presentation/masks_screen.dart';
import 'package:zeron_ai_video_studio/features/quality/presentation/quality_screen.dart';
import 'package:zeron_ai_video_studio/features/style/presentation/style_screen.dart';

GoRouter createAppRouter({String initialLocation = AppRoutes.splash}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: AppRoutes.splash,
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: AppRoutes.onboarding,
        builder: (context, state) => const OnboardingScreen(),
      ),
      GoRoute(
        path: AppRoutes.home,
        builder: (context, state) => const HomeDashboardScreen(),
      ),
      GoRoute(
        path: AppRoutes.library,
        builder: (context, state) => const ProjectLibraryScreen(),
      ),
      GoRoute(
        path: AppRoutes.settings,
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: AppRoutes.newProject,
        builder: (context, state) => const NewProjectScreen(),
      ),
      GoRoute(
        path: AppRoutes.projectMedia,
        builder: (context, state) =>
            MediaImportScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.editorWorkspace,
        builder: (context, state) =>
            EditorScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.export,
        builder: (context, state) =>
            ExportScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.subtitles,
        builder: (context, state) =>
            SubtitleScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.aiDirector,
        builder: (context, state) =>
            AiDirectorScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.audio,
        builder: (context, state) =>
            AudioStudioScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.effects,
        builder: (context, state) =>
            EffectsStudioScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.aiTools,
        builder: (context, state) =>
            GenerativeStudioScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.scenes,
        builder: (context, state) =>
            ScenesScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.shorts,
        builder: (context, state) =>
            ShortsScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.cameraSwitch,
        builder: (context, state) =>
            CameraSwitchScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.masks,
        builder: (context, state) =>
            MasksScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.quality,
        builder: (context, state) =>
            QualityScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.style,
        builder: (context, state) =>
            StyleScreen(projectId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: AppRoutes.projectDetail,
        builder: (context, state) =>
            ProjectDetailScreen(projectId: state.pathParameters['id']!),
      ),
    ],
  );
}
