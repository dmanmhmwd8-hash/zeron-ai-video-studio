import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/engines/ai_director.dart';
import 'package:zeron_ai_video_studio/engines/ai_director_mode.dart';
import 'package:zeron_ai_video_studio/engines/arabic_command_interpreter.dart';
import 'package:zeron_ai_video_studio/engines/local_ai_director.dart';
import 'package:zeron_ai_video_studio/core/platform/desktop_support.dart';
import 'package:zeron_ai_video_studio/engines/local_model_provider.dart';
import 'package:path/path.dart' as p;
import 'package:zeron_ai_video_studio/engines/rule_based_director.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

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
  Set<String> _acceptedIds = <String>{};
  bool _running = false;
  final TextEditingController _commandController = TextEditingController();
  String? _commandReply;

  late final LocalModelProvider _provider;
  StreamSubscription<ModelDownloadProgress>? _downloadSub;
  ModelDownloadProgress? _downloadProgress;
  bool _downloading = false;
  String? _downloadError;

  @override
  void initState() {
    super.initState();
    final exe = currentExecutablePath();
    final modelPath = p.join(Directory.systemTemp.path, 'qwen3.5-4b.gguf');
    _provider = QwenModelProvider(
      modelFilePath: modelPath,
      executablePath: exe,
      windows: Platform.isWindows,
    );
  }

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
        _error = 'تعذّر تحميل المشروع: $e';
        _loading = false;
      });
    }
  }

  Future<void> _runAuto() async {
    final project = _project;
    if (project == null) return;
    if (project.mediaSources.isEmpty) {
      setState(() => _error = 'لا توجد وسائط. أضف مقاطع في المشروع أولاً.');
      return;
    }
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final director = LocalAiDirector(provider: _provider);
      final plan = await director.plan(
        project,
        const DirectorBrief(goal: 'auto', localeCode: 'ar'),
      );
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _acceptedIds = plan.steps.map((s) => s.id).toSet();
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'فشل التحليل: $e';
        _running = false;
      });
    }
  }

  Future<void> _applyPlan() async {
    final project = _project;
    final plan = _plan;
    if (project == null || plan == null) return;
    try {
      final director = RuleBasedDirector();
      final after = await director.applyPlan(project, plan, acceptedStepIds: _acceptedIds);
      if (!mounted) return;
      final repo = context.read<ProjectRepository>();
      await repo.save(after);
      if (!mounted) return;
      setState(() {
        _project = after;
        _plan = null;
        _acceptedIds = <String>{};
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'فشل تطبيق الخطة: $e');
    }
  }

  Future<void> _editStep(DirectorStep step) async {
    final startCtrl = TextEditingController(text: '${step.startMs ?? 0}');
    final endCtrl = TextEditingController(text: '${step.endMs ?? 0}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعديل'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: startCtrl, decoration: const InputDecoration(labelText: 'startMs')),
            TextField(controller: endCtrl, decoration: const InputDecoration(labelText: 'endMs')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok != true) return;
    final newStart = int.tryParse(startCtrl.text);
    final newEnd = int.tryParse(endCtrl.text);
    final plan = _plan;
    if (plan == null) return;
    final updatedSteps = plan.steps.map((s) {
      if (s.id != step.id) return s;
      return DirectorStep(
        id: s.id,
        kind: s.kind,
        description: s.description,
        trackId: s.trackId,
        clipId: s.clipId,
        startMs: newStart ?? s.startMs,
        endMs: newEnd ?? s.endMs,
        parameters: s.parameters,
      );
    }).toList();
    setState(() {
      _plan = DirectorPlan(
        id: plan.id,
        title: plan.title,
        summary: plan.summary,
        steps: updatedSteps,
        createdAt: plan.createdAt,
        localeCode: plan.localeCode,
        estimatedDurationMs: plan.estimatedDurationMs,
        directorMode: plan.directorMode,
      );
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
      if (!mounted) return;
      final repo = context.read<ProjectRepository>();
      await repo.save(outcome.project);
      if (!mounted) return;
      setState(() {
        _project = outcome.project;
        _commandReply = outcome.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _commandReply = 'لم يتم فهم الأمر: $e');
    }
  }

  Future<void> _startDownload() async {
    final size = _provider.modelSizeBytes;
    final mb = (size / (1024 * 1024)).toStringAsFixed(0);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تنزيل النموذج'),
        content: Text('سيتم تنزيل $mb MB. هل تريد المتابعة؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تنزيل')),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() {
      _downloading = true;
      _downloadError = null;
      _downloadProgress = null;
    });
    _downloadSub?.cancel();
    _downloadSub = _provider.downloadModel().listen(
      (p) {
        if (!mounted) return;
        setState(() => _downloadProgress = p);
      },
      onError: (e) {
        if (!mounted) return;
        setState(() {
          _downloading = false;
          _downloadError = 'فشل التنزيل: $e';
        });
      },
      onDone: () {
        if (!mounted) return;
        setState(() => _downloading = false);
      },
    );
  }

  Future<void> _cancelDownload() async {
    await _provider.cancelDownload();
    if (!mounted) return;
    setState(() => _downloading = false);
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
    _downloadSub?.cancel();
    _commandController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('المخرج الذكي')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null && _project == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('المخرج الذكي')),
        body: Center(child: Text(_error!)),
      );
    }
    final project = _project!;
    final plan = _plan;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _leave),
          title: const Text('المخرج الذكي'),
        ),
        body: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            Text(project.name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppSpacing.sm),
            // Model card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('النموذج: ${_provider.modelName}',
                        style: Theme.of(context).textTheme.titleSmall),
                    Text(
                      'الحجم: ${( _provider.modelSizeBytes / (1024 * 1024)).toStringAsFixed(0)} MB',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'يمكن للنموذج: قطع، ترتيب، ترجمة، موسيقى. لا يمكنه إنشاء لقطات جديدة أو تغيير الوجوه.',
                      style: TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    if (_downloading) ...[
                      LinearProgressIndicator(
                        value: _downloadProgress?.fraction,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _downloadProgress == null
                            ? 'جارٍ التحضير…'
                            : '${(_downloadProgress!.fraction * 100).toStringAsFixed(0)}%',
                      ),
                      TextButton(onPressed: _cancelDownload, child: const Text('إلغاء')),
                    ] else ...[
                      FutureBuilder<bool>(
                        future: _provider.isAvailable(),
                        builder: (ctx, snap) {
                          final isAvail = snap.data == true;
                          if (isAvail) {
                            return const Text('النموذج متاح على الجهاز.');
                          }
                          return FilledButton.icon(
                            onPressed: _startDownload,
                            icon: const Icon(Icons.download),
                            label: const Text('تنزيل النموذج'),
                          );
                        },
                      ),
                    ],
                    if (_downloadError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(_downloadError!, style: const TextStyle(color: Colors.red)),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (project.mediaSources.isEmpty)
              const Padding(
                padding: EdgeInsets.all(AppSpacing.md),
                child: Text('لا توجد وسائط. أضف مقاطع في المشروع أولاً.'),
              )
            else
              FilledButton.icon(
                onPressed: _running ? null : _runAuto,
                icon: const Icon(Icons.auto_awesome),
                label: Text(_running ? 'جارٍ التحليل…' : 'مونتاج تلقائي'),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            if (plan != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text('الوضع: ${plan.directorMode == DirectorMode.localModel ? "نموذج محلي" : "قواعد (احتياطي)"}'),
              Text(plan.summary),
              if (plan.steps.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(AppSpacing.sm),
                  child: Text('لم تُنتج الخطة أي خطوات صالحة.'),
                ),
              for (final s in plan.steps)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: Row(
                      children: [
                        Checkbox(
                          value: _acceptedIds.contains(s.id),
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              _acceptedIds.add(s.id);
                            } else {
                              _acceptedIds.remove(s.id);
                            }
                          }),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.description),
                              Text('${s.startMs} - ${s.endMs} ms',
                                  style: Theme.of(context).textTheme.bodySmall),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit),
                          onPressed: () => _editStep(s),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(() {
                            _acceptedIds.remove(s.id);
                            _plan = DirectorPlan(
                              id: plan.id,
                              title: plan.title,
                              summary: plan.summary,
                              steps: plan.steps.where((x) => x.id != s.id).toList(),
                              createdAt: plan.createdAt,
                              localeCode: plan.localeCode,
                              estimatedDurationMs: plan.estimatedDurationMs,
                              directorMode: plan.directorMode,
                            );
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
              Row(
                children: [
                  FilledButton(onPressed: _applyPlan, child: const Text('تطبيق')),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => setState(() {
                      _plan = null;
                      _acceptedIds = <String>{};
                    }),
                    child: Text(l10n.actionCancel),
                  ),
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
      ),
    );
  }
}
