import 'package:zeron_ai_video_studio/core/platform/desktop_support.dart';
import 'package:zeron_ai_video_studio/render/export_job_manager.dart';
import 'dart:io' show Directory, Platform;

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/cache/preview_cache.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_kit_runner.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/impl/ffmpeg_media_processing_engine.dart';
import 'package:zeron_ai_video_studio/engines/media_processing_engine.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/player/preview_player_adapter.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/player/video_player_adapter.dart';
import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_permission_gate.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_picker.dart';
import 'package:zeron_ai_video_studio/features/media/probe/image_header_probe.dart';
import 'package:zeron_ai_video_studio/features/media/probe/iso_bmff_probe.dart';
import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/media/probe/video_player_prober.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/media/thumbnails/thumbnail_generator.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/default_subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_transcription_service.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/translation_engine