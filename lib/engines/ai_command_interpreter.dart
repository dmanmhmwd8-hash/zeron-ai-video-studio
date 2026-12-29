import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

/// A natural-language command after parsing.
class AiCommand {
  const AiCommand({
    required this.id,
    required this.utterance,
    required this.intent,
    required this.localeCode,
    this.parameters = const {},
  });

  final String id;

  /// The original sentence, kept so the UI can show what was understood.
  final String utterance;

  /// Stable intent name, for example `trim_clip`, `add_title` or `set_speed`.
  final String intent;

  /// Language of [utterance] (`ar` or `en`).
  final String localeCode;

  /// Intent parameters extracted from the sentence.
  final Map<String, dynamic> parameters;
}

/// Outcome of running one command against the project.
class AiCommandOutcome {
  const AiCommandOutcome({
    required this.commandId,
    required this.project,
    required this.message,
    this.applied = true,
    this.createdClipIds = const [],
  });

  final String commandId;

  /// The project after the command. Identical to the input when
  /// [applied] is false.
  final Project project;

  /// Reply shown to the owner, in the command's language.
  final String message;

  /// False when the command was understood but not applied, for example
  /// because a target clip was not found.
  final bool applied;
  final List<String> createdClipIds;
}

/// An intercom-style command bar: the owner types or says an edit ("cut the
/// first clip to five seconds"), the interpreter maps it to a structured
/// command and runs it through the timeline engine.
///
/// Phase 1 defines the contract only.
abstract interface class AiCommandInterpreter {
  /// Parses [utterance] into a structured command. Throws
  /// `EngineException(code: 'not_understood')` when no intent matches.
  Future<AiCommand> parse(String utterance, {required String localeCode, Project? project});

  /// Runs [command] against [project]. Never throws for user errors; returns
  /// an outcome with `applied = false` and an explanatory message instead.
  Future<AiCommandOutcome> execute(AiCommand command, Project project);

  /// Example commands for the command bar, in [localeCode].
  Future<List<String>> suggestions(Project project, {required String localeCode});
}
