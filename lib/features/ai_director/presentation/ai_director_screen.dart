import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/engines/ai_director.dart';
import 'package:zeron_ai_video_studio/engines/ai_director_mode.dart';
import 'package:zeron_ai_video_studio/engines/arabic_command_interpreter.dart';
import 'package:zeron_ai_video_studio/engines/local_ai_director.dart';
import 'package:zeron_ai_video_studio/engines/local_model_provider.dart';
import 'package:zeron_ai_video_studio/engines/rule_based_director.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

class AiDirectorScreen extends StatefulWidget {
  const AiDirectorScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<AiDirectorScreen> createState() => _AiDirectorScreenState();
}

class _AiDirectorScreenState extends State<AiDirectorScreen> {
  Project? _project;
  bool _loading = true;
  String? _error;
  DirectorPlan? _plan;
  bool _running = false;
  final TextEditingController _commandController = TextEditingController();
  String? _commandReply;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_project != null || !_loading) return;
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = context.read<ProjectRepository>();
      final p = await repo.load(widget.projectId);
      if (!mounted) return;
      setState(() {
        _project = p;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _runAuto() async {
    final project = _project;
    if (project == null) return;
    setState(() => _running = true);
    try {
      final director = LocalAiDirector(provider: const UnavailableModelProvider());
      final plan = await director.plan(
        project,
        const DirectorBrief(goal: 'auto', localeCode: 'ar'),
      );
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _running = false;
      });
    }
  }

  Future<void> _applyPlan() async {
    final project = _project;
    final plan = _plan;
    if (project == null || plan == null) return;
    final director = RuleBasedDirector();
    final after = await director.applyPlan(project, plan);
    final repo = context.read<ProjectRepository>();
    await repo.save(after);
    if (!mounted) return;
    setState(() {
      _project = after;
      _plan = null;
    });
  }

  Future<void> _runCommand() async {
    final project = _project;
    if (project == null) return;
    final text = _commandController.text.trim();
    if (text.isEmpty) return;
    final interp = ArabicCommandInterpreter();
    try {
      final cmd = await interp.parse(text, localeCode: 'ar', project: project);
      final outcome = await interp.execute(cmd, project);
      final repo = context.read<ProjectRepository>();
      await repo.save(outcome.project);
      if (!mounted) return;
      setState(() {
        _project = outcome.project;
        _commandReply = outcome.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _commandReply = e.toString());
    }
  }

  Future<void> _leave() async {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.project(widget.projectId));
    }
  }

  @override
  void dispose() {
    _commandController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_loading) {
      return Scaffold(appBar: AppBar(title: Text('المخرج الذكي')), body: const Center(child: CircularProgressIndicator()));
    }
    if (_error != null && _project == null) {
      return Scaffold(appBar: AppBar(title: Text('المخرج الذكي')), body: Center(child: Text(_error!)));
    }
    final project = _project!;
    final plan = _plan;
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: _leave),
        title: Text('المخرج الذكي'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Text(project.name, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          FilledButton.icon(
            onPressed: _running ? null : _runAuto,
            icon: const Icon(Icons.auto_awesome),
            label: Text(_running ? 'جارٍ التحليل…' : 'مونتاج تلقائي'),
          ),
          if (plan != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text('الوضع: ${plan.directorMode == DirectorMode.localModel ? "نموذج محلي" : "قواعد (احتياطي)"}'),
            Text(plan.summary),
            for (final s in plan.steps)
              ListTile(
                title: Text(s.description),
                subtitle: Text('${s.startMs} - ${s.endMs} ms'),
              ),
            Row(
              children: [
                FilledButton(onPressed: _applyPlan, child: const Text('تطبيق')),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: () => setState(() => _plan = null), child: Text(l10n.actionCancel)),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          TextField(
            controller: _commandController,
            decoration: const InputDecoration(labelText: 'تعديل من النص'),
            onSubmitted: (_) => _runCommand(),
          ),
          FilledButton(onPressed: _runCommand, child: const Text('تنفيذ')),
          if (_commandReply != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(_commandReply!),
            ),
        ],
      ),
    );
  }
}