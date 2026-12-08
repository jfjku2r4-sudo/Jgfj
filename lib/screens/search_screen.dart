import 'package:flutter/material.dart';
import '../l10n.dart';
import '../services/session.dart';
import '../services/text_utils.dart';
import '../widgets.dart';
import 'tool_hub_screen.dart';

/// بحث ذكي في المحتوى: عدد المرات + أماكن الظهور (دقائق أو صفحات) + مقتطفات
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _ctrl = TextEditingController();
  final _ss = StudySession.I;
  String _report = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _search() {
    final q = _ctrl.text.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    final r = searchReport(_ss.units, _ss.content, _ss.unitKind, q.length > 100 ? q.substring(0, 100) : q, isAr(context));
    setState(() => _report = r);
    saveTextOutput('search', q.length > 60 ? q.substring(0, 60) : q, [ResultBlock('', r)]);
  }

  @override
  Widget build(BuildContext context) {
    final where = _ss.unitKind == 'video'
        ? tr(context, 'الدقائق في الفيديو', 'minutes in the video')
        : tr(context, 'الصفحة أو الصورة في الملف', 'page or image in the file');
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'بحث في المحتوى', 'Search the content'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            tr(context, 'اكتب الكلمة أو القانون (عربي أو إنجليزي). سأخبرك كم مرة ظهر وفي أي موضع ($where).',
                'Type a word or formula. I will tell you how many times it appears and where ($where).'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: tr(context, 'ابحث...', 'Search...'),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: _search, child: Text(tr(context, 'بحث', 'Go'))),
            ],
          ),
          const SizedBox(height: 16),
          if (_report.isNotEmpty)
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SelectableText(_report, style: const TextStyle(height: 1.7)),
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton.icon(
                        onPressed: () => copyText(context, _report),
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: Text(tr(context, 'نسخ', 'Copy')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
