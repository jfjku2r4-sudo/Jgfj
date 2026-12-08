import 'package:flutter/material.dart';
import '../l10n.dart';
import '../services/ai_service.dart';
import '../services/session.dart';
import '../services/text_utils.dart';
import '../widgets.dart';
import 'tool_hub_screen.dart';

/// استخراج الأسئلة من صور الامتحانات، اختيار بعضها، وتجهيز برومبتات (صورة امتحان / PDF / أسئلة وإجابات)
class QuestionsScreen extends StatefulWidget {
  const QuestionsScreen({super.key});

  @override
  State<QuestionsScreen> createState() => _QuestionsScreenState();
}

class _QuestionsScreenState extends State<QuestionsScreen> {
  final _ss = StudySession.I;
  List<List<QItem>> _items = [];
  List<Set<int>> _sel = [];
  final List<String> _warn = [];
  bool _loading = true;
  String _status = '';
  String? _error;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _extract());
  }

  Future<void> _extract() async {
    final ar = isAr(context);
    final cfg = await StudySession.cfg();
    if (!mounted) return;
    if (cfg == null) {
      setState(() {
        _loading = false;
        _error = tr(context, 'أدخل مفتاح API من صفحة الإعدادات أولاً', 'Add your API key in Settings first');
      });
      return;
    }
    final images = _ss.files.where((f) => f.isImage).toList();
    try {
      final res = await ContentEngine.extractQuestions(cfg, images, ar, warnings: _warn,
          progress: (k, n) {
        if (mounted) {
          setState(() => _status = ar ? 'جارٍ استخراج الأسئلة وفحصها... صورة $k/$n' : 'Extracting and checking questions... image $k/$n');
        }
      });
      if (!mounted) return;
      setState(() {
        _items = res;
        _sel = res.map((_) => <int>{}).toList();
        _loading = false;
        if (!res.any((x) => x.isNotEmpty)) {
          _error = ar ? 'لم أجد أسئلة في الصور.' : 'No questions found in the images.';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = ContentEngine.errText(e, ar);
        });
      }
    }
  }

  int get _total => _sel.fold<int>(0, (a, s) => a + s.length);

  void _build(String kind) {
    if (_total == 0) {
      toast(context, tr(context, 'اختر سؤالًا واحدًا على الأقل', 'Select at least one question'));
      return;
    }
    var chosen = <QItem>[];
    for (var i = 0; i < _items.length; i++) {
      final idx = _sel[i].toList()..sort();
      for (final j in idx) {
        chosen.add(_items[i][j]);
      }
    }
    final nums = chosen.map(printedNum).toList();
    if (nums.every((v) => v != null)) {
      final paired = List<int>.generate(chosen.length, (i) => i);
      paired.sort((a, b) => nums[a]!.compareTo(nums[b]!));
      chosen = paired.map((i) => chosen[i]).toList();
    }
    final ar = leadIsArabicDigits(chosen.first.q) || RegExp(r'[٠-٩]').hasMatch(chosen.first.n);
    final lines = <String>[];
    for (var n = 0; n < chosen.length; n++) {
      final it = chosen[n];
      final numStr = ar ? toArabicDigits('${n + 1}') : '${n + 1}';
      var body = formatOptions(stripNum(it.q));
      if (kind == 'qa') {
        final extra = [it.a, it.e].where((x) => x.trim().isNotEmpty).join('\n');
        if (extra.isNotEmpty) body += '\n$extra';
      }
      lines.add('$numStr. $body\n');
    }
    String prompt;
    String title;
    if (kind == 'exam') {
      prompt = examPrompt(lines);
      title = tr(context, 'برومبت صفحة الامتحان', 'Exam page prompt');
    } else if (kind == 'pdf') {
      prompt = examPdfHeader + lines.join('\n');
      title = tr(context, 'برومبت ملف امتحان PDF', 'Exam PDF prompt');
    } else {
      prompt = 'Below are questions with their answers and explanations, copied EXACTLY from '
          'the source files. Use the text exactly as written: do not change, translate or '
          'correct any letter, number (keep the same digit script) or symbol.\n\n${lines.join('\n')}';
      title = tr(context, 'الأسئلة مع الإجابات والشرح', 'Questions with answers');
    }
    final outBlocks = [for (final c in chunks(prompt)) ResultBlock('', c)];
    saveTextOutput('questions', title, outBlocks);
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ResultScreen(
        title: title,
        blocks: outBlocks,
        fileName: 'questions_prompt.txt',
        hint: kind == 'exam' && lines.length > 8
            ? tr(context, '⚠️ عدد الأسئلة كبير وقد يصغر الخط داخل الصفحة.', '⚠️ Many questions: the font may get small.')
            : null,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'أسئلة الصور', 'Image questions'))),
      body: _loading
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(_status, textAlign: TextAlign.center),
                  ],
                ),
              ),
            )
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
              : _content(context),
    );
  }

  Widget _content(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = _items[_page];
    final sel = _sel[_page];
    final n = _items.length;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Text(
                tr(context, '🖼️ صورة ${_page + 1}/$n — اختر الأسئلة (برقمها في الصورة)', '🖼️ Image ${_page + 1}/$n — pick the questions'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              if (_page < _warn.length && _warn[_page].isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_warn[_page], style: const TextStyle(color: Colors.orange)),
                ),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(tr(context, 'لا توجد أسئلة في هذه الصورة.', 'No questions in this image.')),
                ),
              if (items.isNotEmpty)
                TextButton.icon(
                  onPressed: () => setState(() {
                    if (sel.length == items.length) {
                      sel.clear();
                    } else {
                      sel.addAll(List<int>.generate(items.length, (i) => i));
                    }
                  }),
                  icon: const Icon(Icons.select_all_rounded),
                  label: Text(tr(context, 'تحديد الكل / إلغاء', 'Select all / none')),
                ),
              for (var j = 0; j < items.length; j++)
                Card(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  child: CheckboxListTile(
                    value: sel.contains(j),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        sel.add(j);
                      } else {
                        sel.remove(j);
                      }
                    }),
                    title: Text(
                      '${qLabel(items[j], j)}) ${stripNum(items[j].q)}',
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            decoration: BoxDecoration(
              color: cs.surface,
              boxShadow: [BoxShadow(color: Colors.black.withAlpha(25), blurRadius: 10)],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (n > 1)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: _page > 0 ? () => setState(() => _page--) : null,
                        child: Text(tr(context, '◀ السابقة', '◀ Prev')),
                      ),
                      Text(tr(context, 'المحدد: $_total', 'Selected: $_total')),
                      TextButton(
                        onPressed: _page < n - 1 ? () => setState(() => _page++) : null,
                        child: Text(tr(context, 'التالية ▶', 'Next ▶')),
                      ),
                    ],
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton(
                      onPressed: () => _build('exam'),
                      child: Text(tr(context, 'صورة الامتحان ($_total)', 'Exam image ($_total)')),
                    ),
                    FilledButton.tonal(
                      onPressed: () => _build('pdf'),
                      child: Text(tr(context, 'ملف PDF ($_total)', 'PDF ($_total)')),
                    ),
                    FilledButton.tonal(
                      onPressed: () => _build('qa'),
                      child: Text(tr(context, 'مع الإجابات ($_total)', 'With answers ($_total)')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
