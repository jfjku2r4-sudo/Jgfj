import 'dart:convert';
import 'package:flutter/material.dart';
import '../l10n.dart';
import '../services/ai_service.dart';
import '../services/local_db.dart';
import '../services/session.dart';
import '../services/text_utils.dart';
import '../widgets.dart';

/// إعدادات إنشاء الاختبار
class QuizSettings {
  String mode; // full | custom | three
  String level; // easy | medium | hard (للمخصص)
  int n;
  int hints;
  QuizSettings({this.mode = 'full', this.level = 'medium', this.n = 10, this.hints = 2});

  List<String> get levels {
    if (mode == 'three') return ['easy', 'medium', 'hard'];
    if (mode == 'custom') return [level];
    return ['full'];
  }
}

/// يولّد الأسئلة ويخزنها في الجلسة
Future<void> generateQuizSet(AiCfg cfg, QuizSettings s) async {
  final ss = StudySession.I;
  final levels = s.levels;
  final res = await Future.wait(
      levels.map((lv) => ContentEngine.genQuiz(cfg, ss.content, lv, s.n, ss.history)));
  final map = <String, List<Map<String, dynamic>>>{};
  for (var i = 0; i < levels.length; i++) {
    map[levels[i]] = res[i];
    ss.history.addAll(res[i].map((x) => x['question'].toString()));
  }
  if (ss.history.length > 120) ss.history = ss.history.sublist(ss.history.length - 120);
  ss.quizzes = map;
  ss.scores = {};
  ss.quizHints = s.hints;
  ss.quizOutputId = null;
  await persistQuiz(s);
}

String _quizBody(QuizSettings s) => jsonEncode({
      'quizzes': StudySession.I.quizzes,
      'scores': StudySession.I.scores,
      'hints': s.hints,
      'mode': s.mode,
      'level': s.level,
      'n': s.n,
    });

/// يحفظ الاختبار الحالي (وتحدَّث نتائجه لاحقًا في نفس الصف)
Future<void> persistQuiz(QuizSettings s) async {
  final ss = StudySession.I;
  try {
    final total = ss.quizzes.values.fold<int>(0, (a, l) => a + l.length);
    final id = ss.quizOutputId;
    if (id == null) {
      final n = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      ss.quizOutputId = await LocalDB.instance.saveOutput(
        tool: 'quiz',
        title: '📝 $total ❓ • ${n.day}/${n.month}  ${two(n.hour)}:${two(n.minute)}',
        body: _quizBody(s),
        contentId: ss.contentId,
        contentTitle: ss.contentTitle,
      );
    } else {
      await LocalDB.instance.updateOutput(id, body: _quizBody(s));
    }
  } catch (_) {}
}

/// يفتح اختبارًا محفوظًا ليلعبه المستخدم من جديد
void openSavedQuiz(BuildContext context, Map<String, dynamic> row) {
  final ss = StudySession.I;
  final d = jsonDecode(row['body'].toString()) as Map;
  final qs = <String, List<Map<String, dynamic>>>{};
  (d['quizzes'] as Map).forEach((k, v) {
    qs[k.toString()] = [for (final e in (v as List)) Map<String, dynamic>.from(e as Map)];
  });
  final sc = <String, int>{};
  ((d['scores'] ?? {}) as Map).forEach((k, v) => sc[k.toString()] = (v as num).toInt());
  final s = QuizSettings(
    mode: (d['mode'] ?? 'full').toString(),
    level: (d['level'] ?? 'medium').toString(),
    n: (d['n'] as num?)?.toInt() ?? 10,
    hints: (d['hints'] as num?)?.toInt() ?? 2,
  );
  ss.quizzes = qs;
  ss.scores = sc;
  ss.quizHints = s.hints;
  ss.quizOutputId = row['id'] as int;
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => QuizHubScreen(settings: s)));
}

// ================================================================ شاشة الإعداد

class QuizConfigScreen extends StatefulWidget {
  const QuizConfigScreen({super.key});

  @override
  State<QuizConfigScreen> createState() => _QuizConfigScreenState();
}

class _QuizConfigScreenState extends State<QuizConfigScreen> {
  final _s = QuizSettings();
  bool _busy = false;

  Future<void> _generate() async {
    final ar = isAr(context);
    final cfg = await StudySession.cfg();
    if (!mounted) return;
    if (cfg == null) {
      toast(context, tr(context, 'أدخل مفتاح API من صفحة الإعدادات أولاً', 'Add your API key in Settings first'));
      return;
    }
    setState(() => _busy = true);
    try {
      await generateQuizSet(cfg, _s);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => QuizHubScreen(settings: _s)));
    } catch (e) {
      if (mounted) toast(context, ContentEngine.errText(e, ar));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _section(String title, Widget child) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'إنشاء اختبار', 'Create a quiz'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _section(
            tr(context, '📝 نوع الاختبار', '📝 Quiz type'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in {
                  'full': tr(context, '📚 امتحان شامل', '📚 Comprehensive'),
                  'custom': tr(context, '🎯 مخصص', '🎯 Custom level'),
                  'three': tr(context, '3️⃣ ثلاثة مستويات', '3️⃣ Three levels'),
                }.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: _s.mode == e.key,
                    onSelected: (_) => setState(() => _s.mode = e.key),
                  ),
              ],
            ),
          ),
          if (_s.mode == 'custom')
            _section(
              tr(context, '⚙️ المستوى', '⚙️ Level'),
              Wrap(
                spacing: 8,
                children: [
                  for (final lv in ['easy', 'medium', 'hard'])
                    ChoiceChip(
                      label: Text(levelLabel(lv, isAr(context))),
                      selected: _s.level == lv,
                      onSelected: (_) => setState(() => _s.level = lv),
                    ),
                ],
              ),
            ),
          _section(
            tr(context, '🔢 عدد الأسئلة: ${_s.n}', '🔢 Number of questions: ${_s.n}'),
            Slider(
              value: _s.n.toDouble(),
              min: 1,
              max: 30,
              divisions: 29,
              label: '${_s.n}',
              onChanged: (v) => setState(() => _s.n = v.round()),
            ),
          ),
          _section(
            tr(context, '💡 عدد التلميحات لكل سؤال', '💡 Hints per question'),
            Wrap(
              spacing: 8,
              children: [
                for (final h in [0, 1, 2, 3])
                  ChoiceChip(
                    label: Text(h == 0 ? tr(context, 'بدون', 'None') : '$h'),
                    selected: _s.hints == h,
                    onSelected: (_) => setState(() => _s.hints = h),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 54,
            child: FilledButton.icon(
              onPressed: _busy ? null : _generate,
              icon: _busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                  : const Icon(Icons.auto_awesome_rounded),
              label: Text(
                _busy ? tr(context, 'جارٍ إنشاء الأسئلة...', 'Generating questions...') : tr(context, 'إنشاء الاختبار', 'Generate quiz'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ================================================================ شاشة الاختبارات الجاهزة

class QuizHubScreen extends StatefulWidget {
  final QuizSettings settings;
  const QuizHubScreen({super.key, required this.settings});

  @override
  State<QuizHubScreen> createState() => _QuizHubScreenState();
}

class _QuizHubScreenState extends State<QuizHubScreen> {
  final _ss = StudySession.I;
  bool _busy = false;

  Future<void> _start(String lvl) async {
    final score = await Navigator.of(context).push<int>(MaterialPageRoute(
      builder: (_) => QuizPlayerScreen(
        questions: _ss.quizzes[lvl] ?? [],
        title: levelLabel(lvl, isAr(context)),
        maxHints: widget.settings.hints,
        onFinished: (s) => _ss.scores[lvl] = s,
      ),
    ));
    if (score != null) _ss.scores[lvl] = score;
    await persistQuiz(widget.settings);
    if (mounted) setState(() {});
  }

  Future<void> _again() async {
    final ar = isAr(context);
    final cfg = await StudySession.cfg();
    if (cfg == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await generateQuizSet(cfg, widget.settings);
    } catch (e) {
      if (mounted) toast(context, ContentEngine.errText(e, ar));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _promptImage() {
    final blocks = <ResultBlock>[];
    final ar = isAr(context);
    for (final e in _ss.quizzes.entries) {
      final lines = <String>[];
      for (var n = 0; n < e.value.length; n++) {
        final it = e.value[n];
        final opts = <String>[];
        final list = it['options'] as List;
        for (var i = 0; i < list.length; i++) {
          opts.add('(${letters[i]}) ${list[i]}');
        }
        lines.add('${n + 1}. ${it['question']}\n${opts.join('\n')}\n');
      }
      blocks.add(ResultBlock('🖼️ ${levelLabel(e.key, ar)}', examPrompt(lines)));
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ResultScreen(
        title: tr(context, 'برومبت صفحة الامتحان', 'Exam page prompt'),
        blocks: blocks,
        fileName: 'exam_prompt.txt',
        hint: tr(context, 'انسخ البرومبت والصقه في أداة توليد الصور.', 'Copy the prompt into an image generator.'),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ar = isAr(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'الاختبارات الجاهزة', 'Your quizzes'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final e in _ss.quizzes.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: GradientCard(
                colors: e.key == 'easy'
                    ? [const Color(0xFF10B981), const Color(0xFF0EA5E9)]
                    : e.key == 'hard'
                        ? [const Color(0xFFEF4444), const Color(0xFFF97316)]
                        : [cs.primary, cs.secondary],
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(levelLabel(e.key, ar),
                              style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 4),
                          Text(
                            tr(context, '${e.value.length} سؤال', '${e.value.length} questions') +
                                (_ss.scores.containsKey(e.key)
                                    ? '  •  ${tr(context, 'آخر نتيجة', 'Last')}: ${_ss.scores[e.key]}/${e.value.length}'
                                    : ''),
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ],
                      ),
                    ),
                    FilledButton(
                      onPressed: _busy ? null : () => _start(e.key),
                      style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: cs.primary),
                      child: Text(tr(context, 'ابدأ', 'Start')),
                    ),
                  ],
                ),
              ),
            ),
          if (_busy) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _again,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(tr(context, 'أسئلة جديدة (تتجدد)', 'New questions')),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _promptImage,
            icon: const Icon(Icons.image_outlined),
            label: Text(tr(context, 'برومبت صورة الأسئلة', 'Questions image prompt')),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy
                ? null
                : () => Navigator.of(context).pushReplacement(
                    MaterialPageRoute(builder: (_) => const QuizConfigScreen())),
            icon: const Icon(Icons.tune_rounded),
            label: Text(tr(context, 'إعدادات مختلفة', 'Different settings')),
          ),
        ],
      ),
    );
  }
}

// ================================================================ لاعب الاختبار

class QuizPlayerScreen extends StatefulWidget {
  final List<Map<String, dynamic>> questions;
  final String title;
  final int maxHints;
  final void Function(int score)? onFinished;
  const QuizPlayerScreen({
    super.key,
    required this.questions,
    required this.title,
    this.maxHints = 3,
    this.onFinished,
  });

  @override
  State<QuizPlayerScreen> createState() => _QuizPlayerScreenState();
}

class _QuizPlayerScreenState extends State<QuizPlayerScreen> {
  int _idx = 0;
  int _score = 0;
  int _hintsUsed = 0;
  int? _selected;
  bool _finished = false;

  void _next() {
    if (_idx + 1 < widget.questions.length) {
      setState(() {
        _idx++;
        _selected = null;
        _hintsUsed = 0;
      });
    } else {
      setState(() => _finished = true);
      widget.onFinished?.call(_score);
    }
  }

  void _restart() {
    setState(() {
      _idx = 0;
      _score = 0;
      _hintsUsed = 0;
      _selected = null;
      _finished = false;
    });
  }

  Widget _result(BuildContext context) {
    final total = widget.questions.length;
    final pct = total == 0 ? 0 : (100 * _score / total).round();
    final stars = total == 0 ? 0 : (5 * _score / total).round();
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('🏁', style: TextStyle(fontSize: 56)),
            const SizedBox(height: 8),
            Text(tr(context, 'انتهى الاختبار', 'Quiz finished'),
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 5; i++)
                  Icon(i < stars ? Icons.star_rounded : Icons.star_border_rounded,
                      color: Colors.amber, size: 38),
              ],
            ),
            const SizedBox(height: 12),
            Text('$_score / $total  ($pct%)',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: cs.primary)),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, _score),
              icon: const Icon(Icons.check_rounded),
              label: Text(tr(context, 'تم', 'Done')),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _restart,
              icon: const Icon(Icons.replay_rounded),
              label: Text(tr(context, 'إعادة الاختبار', 'Retry')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.questions.isEmpty) {
      return Scaffold(appBar: AppBar(title: Text(widget.title)), body: const SizedBox());
    }
    if (_finished) {
      return Scaffold(appBar: AppBar(title: Text(widget.title)), body: _result(context));
    }
    final q = widget.questions[_idx];
    final List opts = q['options'] as List? ?? [];
    final List hints = q['hints'] as List? ?? [];
    final int ans = q['answer'] as int? ?? 0;
    final allowed = widget.maxHints < hints.length ? widget.maxHints : hints.length;
    final cs = Theme.of(context).colorScheme;
    final answered = _selected != null;

    return Scaffold(
      appBar: AppBar(title: Text('${widget.title} (${_idx + 1}/${widget.questions.length})')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              minHeight: 8,
              value: (_idx + (answered ? 1 : 0)) / widget.questions.length,
            ),
          ),
          const SizedBox(height: 18),
          Text(q['question'].toString(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, height: 1.6)),
          const SizedBox(height: 16),
          for (var i = 0; i < opts.length; i++)
            Card(
              color: answered
                  ? (i == ans
                      ? Colors.green.withAlpha(60)
                      : (i == _selected ? Colors.red.withAlpha(60) : null))
                  : null,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: ListTile(
                leading: CircleAvatar(
                  radius: 16,
                  backgroundColor: cs.primaryContainer,
                  child: Text(letters[i], style: TextStyle(color: cs.primary, fontWeight: FontWeight.bold)),
                ),
                title: Text(opts[i].toString()),
                onTap: answered
                    ? null
                    : () => setState(() {
                          _selected = i;
                          if (i == ans) _score++;
                        }),
              ),
            ),
          for (var h = 0; h < _hintsUsed && h < hints.length; h++)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('💡 ${tr(context, 'تلميح', 'Hint')} ${h + 1}: ${hints[h]}',
                  style: const TextStyle(color: Colors.orange, fontWeight: FontWeight.w600)),
            ),
          if (answered) ...[
            const SizedBox(height: 12),
            Text(
              _selected == ans
                  ? '✅ ${tr(context, 'إجابة صحيحة', 'Correct')}'
                  : '❌ ${tr(context, 'إجابة خاطئة — الصحيحة', 'Wrong — the correct answer is')}: ${letters[ans]}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 6),
            Text('📖 ${q['explanation'] ?? ''}', style: const TextStyle(height: 1.6)),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              if (!answered && _hintsUsed < allowed)
                OutlinedButton.icon(
                  onPressed: () => setState(() => _hintsUsed++),
                  icon: const Icon(Icons.lightbulb_outline),
                  label: Text(tr(context, 'تلميح (${allowed - _hintsUsed})', 'Hint (${allowed - _hintsUsed})')),
                ),
              const Spacer(),
              if (answered)
                FilledButton(
                  onPressed: _next,
                  child: Text(_idx + 1 < widget.questions.length
                      ? tr(context, 'التالي', 'Next')
                      : tr(context, 'النتيجة', 'Result')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
