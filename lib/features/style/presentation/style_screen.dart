import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/settings/application/settings_controller.dart';
import 'package:zeron_ai_video_studio/features/style/application/style_service.dart';
import 'package:zeron_ai_video_studio/features/style/data/style_profile_store.dart';
import 'package:zeron_ai_video_studio/features/style/domain/style_profile.dart';
import 'package:zeron_ai_video_studio/l10n_style/style_localizations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

/// Arabic RTL screen for Phase 13: learn a local style profile, read what was
/// learned, propose an approvable plan and delete the profile from disk.
class StyleScreen extends StatefulWidget {
  const StyleScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<StyleScreen> createState() => _StyleScreenState();
}

class _StyleScreenState extends State<StyleScreen> {
  final StyleJobController _job = StyleJobController();

  static const StyleDirector _director = StyleDirector();

  Project? _project;
  TimelineHistory? _history;
  StyleProfile? _profile;
  StylePlan? _plan;
  final Set<String> _accepted = <String>{};
  bool _loading = true;
  bool _oldProfile = false;
  String? _error;
  String? _message;
  int _done = 0;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_load);
  }

  Future<void> _load() async {
    try {
      final repository = context.read<ProjectRepository>();
      final storage = context.read<StorageManager>();
      final settings = context.read<SettingsController>().settings;
      final store = StyleProfileStore(storage);
      final project = await repository.load(widget.projectId);
      final profile = await store.load();
      if (!mounted) return;
      setState(() {
        _project = project;
        _history = TimelineHistory(project);
        _profile = profile;
        _oldProfile = profile != null && settings.styleProfileId == null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = StyleLocalizations.of(context).styleError;
      });
    }
  }

  Future<void> _learn() async {
    final l10n = StyleLocalizations.of(context);
    final repository = context.read<ProjectRepository>();
    final storage = context.read<StorageManager>();
    final settings = context.read<SettingsController>();
    final store = StyleProfileStore(storage);
    setState(() {
      _error = null;
      _message = null;
      _plan = null;
      _done = 0;
      _total = 0;
      _job.begin();
    });
    try {
      final summaries = await repository.list();
      final ids = [for (final s in summaries) if (!s.isCorrupted) s.id];
      _total = ids.length;
      final projects = <Project>[];
      for (final id in ids) {
        if (_job.isCancelled) break;
        try {
          projects.add(await repository.load(id));
        } catch (_) {
          // Skip a project that cannot be read; say so by not counting it.
        }
        _done++;
        _job.setProgress(ids.isEmpty ? 1 : _done / (ids.length + 1));
        if (mounted) setState(() {});
      }
      if (_job.isCancelled) {
        _job.end();
        if (mounted) {
          setState(() {
            _message = l10n.styleCancelled;
            _job.setProgress(0);
          });
        }
        return;
      }
      if (projects.isEmpty) {
        _job.end();
        if (mounted) setState(() => _error = l10n.styleError);
        return;
      }
      final profile = const StyleTrainer().train(projects);
      _job.setProgress(0.95);
      await store.save(profile);
      await settings.setStyleProfile(profile.id);
      _job.setProgress(1.0);
      _job.end();
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _oldProfile = false;
        _message = l10n.styleLearned;
      });
    } catch (_) {
      _job.end();
      if (mounted) setState(() => _error = l10n.styleError);
    }
  }

  Future<void> _buildPlan() async {
    final l10n = StyleLocalizations.of(context);
    final project = _project;
    if (project == null) return;
    setState(() {
      _error = null;
      _message = null;
    });
    try {
      final plan = await _director.buildPlan(project: project, profile: _profile);
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _accepted
          ..clear()
          ..addAll(plan.items.map((i) => i.id));
        if (plan.source == StylePlanSource.ruleBased) {
          _message = l10n.styleFallback;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _error = l10n.styleError);
    }
  }

  Future<void> _applyPlan() async {
    final l10n = StyleLocalizations.of(context);
    final plan = _plan;
    final history = _history;
    final repository = context.read<ProjectRepository>();
    if (plan == null || history == null) return;
    try {
      final command = _director.buildApplyCommand(plan, _accepted);
      history.execute(command);
      final saved = await repository.save(history.project);
      history.reset(saved);
      if (!mounted) return;
      setState(() {
        _project = saved;
        _plan = null;
        _accepted.clear();
        _error = null;
        _message = l10n.styleApplied;
      });
    } catch (_) {
      if (mounted) setState(() => _error = l10n.styleError);
    }
  }

  Future<void> _deleteProfile() async {
    final l10n = StyleLocalizations.of(context);
    final storage = context.read<StorageManager>();
    final settings = context.read<SettingsController>();
    final store = StyleProfileStore(storage);
    try {
      await store.delete();
      await settings.setStyleProfile(null);
      if (!mounted) return;
      setState(() {
        _profile = null;
        _oldProfile = false;
        _plan = null;
        _accepted.clear();
        _error = null;
        _message = l10n.styleDeleted;
      });
    } catch (_) {
      if (mounted) setState(() => _error = l10n.styleError);
    }
  }

  Future<void> _confirmDelete() async {
    final l10n = StyleLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.styleDeleteConfirmTitle),
        content: Text(l10n.styleDeleteConfirmBody),
        actions: [
          TextButton(
            key: const ValueKey('styleCancelDelete'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.styleCancel),
          ),
          FilledButton(
            key: const ValueKey('styleConfirmDelete'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.styleDeleteConfirm),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _deleteProfile();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = StyleLocalizations.of(context);
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.styleTitle)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final profile = _profile;
    final plan = _plan;
    final running = _job.isRunning;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.styleTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.styleIntro),
          const SizedBox(height: 6),
          Text(l10n.styleEngineNote, key: const ValueKey('styleEngineNote')),
          const SizedBox(height: 12),
          if (profile == null)
            Column(
              key: const ValueKey('styleEmptyState'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.styleEmptyTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(l10n.styleEmptyHint),
                const SizedBox(height: 4),
                Text(
                  l10n.styleNeverLearned,
                  key: const ValueKey('styleNeverLearned'),
                ),
              ],
            )
          else ...[
            Text(
              '${l10n.styleProfileName}: ${profile.name} • ${l10n.styleVersion}: ${profile.version} • '
              '${l10n.styleProjects}: ${profile.projectCount} • ${l10n.styleShots}: ${profile.cuts.shotCount}',
              key: const ValueKey('styleProfileMeta'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (_oldProfile)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(l10n.styleOldProfileNote),
              ),
            const SizedBox(height: 8),
            Text(
              l10n.stylePreviewTitle,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            for (var i = 0; i < profile.previewLinesAr().length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  profile.previewLinesAr()[i],
                  key: ValueKey('stylePreviewLine_$i'),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              l10n.styleLimitsTitle,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            for (final line in profile.limitationsAr)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(line),
              ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                key: const ValueKey('styleLearnButton'),
                onPressed: running ? null : _learn,
                icon: const Icon(Symbols.school_rounded),
                label: Text(l10n.styleLearn),
              ),
              if (profile != null) ...[
                OutlinedButton.icon(
                  key: const ValueKey('stylePlanButton'),
                  onPressed: running ? null : _buildPlan,
                  icon: const Icon(Symbols.auto_awesome_rounded),
                  label: Text(l10n.styleBuildPlan),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('styleDeleteButton'),
                  onPressed: running ? null : _confirmDelete,
                  icon: const Icon(Symbols.delete_forever_rounded),
                  label: Text(l10n.styleDelete),
                ),
              ],
              if (running)
                TextButton(
                  key: const ValueKey('styleCancelButton'),
                  onPressed: _job.cancel,
                  child: Text(l10n.styleCancel),
                ),
            ],
          ),
          if (running) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              key: const ValueKey('styleLearnProgress'),
              value: _job.progress,
            ),
            const SizedBox(height: 4),
            Text(
              _total == 0
                  ? l10n.styleLearning
                  : l10n.styleLearnProgress(done: _done, total: _total),
            ),
          ],
          if (plan != null) ...[
            const SizedBox(height: 16),
            Text(
              '${l10n.stylePlanTitle}: ${plan.titleAr}',
              key: const ValueKey('stylePlanTitle'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(plan.summaryAr),
            if (plan.source == StylePlanSource.ruleBased)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l10n.styleFallback,
                  key: const ValueKey('styleFallbackNote'),
                ),
              ),
            const SizedBox(height: 4),
            for (final item in plan.items)
              CheckboxListTile(
                key: ValueKey('styleItem_${item.id}'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(item.titleAr),
                subtitle: Text(
                  '${item.detailAr}\n${_accepted.contains(item.id) ? l10n.styleAccept : l10n.styleSkip}',
                ),
                value: _accepted.contains(item.id),
                onChanged: running
                    ? null
                    : (v) => setState(() {
                        if (v == true) {
                          _accepted.add(item.id);
                        } else {
                          _accepted.remove(item.id);
                        }
                      }),
              ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              key: const ValueKey('styleApplyButton'),
              onPressed: running ? null : _applyPlan,
              icon: const Icon(Symbols.save_rounded),
              label: Text(l10n.styleApply),
            ),
          ],
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _message!,
                key: const ValueKey('styleMessage'),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _error!,
                key: const ValueKey('styleError'),
              ),
            ),
        ],
      ),
    );
  }
}
