import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n.dart';
import '../services/ai_service.dart';
import '../services/local_db.dart';
import '../services/notification_service.dart';
import '../services/session.dart';
import '../widgets.dart';

class PomodoroScheduleScreen extends StatefulWidget {
  const PomodoroScheduleScreen({super.key});

  @override
  State<PomodoroScheduleScreen> createState() => _PomodoroScheduleScreenState();
}

class _PomodoroScheduleScreenState extends State<PomodoroScheduleScreen> {
  int _workMins = 25;
  int _breakMins = 5;
  int _secondsLeft = 25 * 60;
  bool _isRunning = false;
  bool _isBreak = false;
  int _sessions = 0;
  Timer? _timer;

  final _subjectsCtrl = TextEditingController();
  List<Map<String, dynamic>> _schedule = [];
  bool _organizing = false;

  @override
  void initState() {
    super.initState();
    _loadSchedule();
  }

  Future<void> _loadSchedule() async {
    final items = await LocalDB.instance.getSchedule();
    if (!mounted) return;
    setState(() => _schedule = items);
  }

  void _toggleTimer() {
    if (_isRunning) {
      _timer?.cancel();
      NotificationService.cancelPomodoro();
      setState(() => _isRunning = false);
      return;
    }
    setState(() => _isRunning = true);
    // إشعار حقيقي عند انتهاء الوقت حتى لو أغلقت الشاشة أو خرجت من التطبيق
    NotificationService.schedulePomodoro(Duration(seconds: _secondsLeft), finishedWork: !_isBreak);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_secondsLeft > 1) {
        setState(() => _secondsLeft--);
      } else {
        t.cancel();
        HapticFeedback.heavyImpact();
        SystemSound.play(SystemSoundType.alert);
        final finishedWork = !_isBreak;
        setState(() {
          _isRunning = false;
          if (finishedWork) _sessions++;
          _isBreak = !_isBreak;
          _secondsLeft = (_isBreak ? _breakMins : _workMins) * 60;
        });
        if (mounted) {
          toast(context, finishedWork
              ? tr(context, '🎉 أنهيت جلسة تركيز! خذ استراحة.', '🎉 Focus session done! Take a break.')
              : tr(context, '⏰ انتهت الاستراحة، هيا نكمل!', '⏰ Break over, let us continue!'));
        }
      }
    });
  }

  void _resetTimer() {
    _timer?.cancel();
    NotificationService.cancelPomodoro();
    setState(() {
      _isRunning = false;
      _isBreak = false;
      _secondsLeft = _workMins * 60;
    });
  }

  void _setDurations(int work, int brk) {
    _timer?.cancel();
    NotificationService.cancelPomodoro();
    setState(() {
      _workMins = work;
      _breakMins = brk;
      _isRunning = false;
      _isBreak = false;
      _secondsLeft = work * 60;
    });
  }

  Future<void> _generateSmartSchedule() async {
    final ar = isAr(context);
    final input = _subjectsCtrl.text.trim();
    if (input.isEmpty) {
      toast(context, tr(context, 'اكتب موادك وأوقات فراغك أولاً', 'Write your subjects and free time first'));
      return;
    }
    final cfg = await StudySession.cfg();
    if (!mounted) return;
    if (cfg == null) {
      toast(context, tr(context, 'أدخل مفتاح API من صفحة الإعدادات أولاً', 'Add your API key in Settings first'));
      return;
    }
    setState(() => _organizing = true);
    try {
      final list = await ContentEngine.organizeSchedule(cfg, input);
      for (final item in list) {
        await LocalDB.instance.addScheduleItem(
          (item['subject'] ?? '').toString(),
          (item['day'] ?? '').toString(),
          (item['time'] ?? '').toString(),
          int.tryParse(item['duration_mins'].toString()) ?? 60,
          (item['priority'] ?? '').toString(),
        );
      }
      _subjectsCtrl.clear();
      await _loadSchedule();
      NotificationService.rescheduleStudyReminders();
    } catch (e) {
      if (mounted) toast(context, ContentEngine.errText(e, ar));
    } finally {
      if (mounted) setState(() => _organizing = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _subjectsCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mins = (_secondsLeft ~/ 60).toString().padLeft(2, '0');
    final secs = (_secondsLeft % 60).toString().padLeft(2, '0');
    final cs = Theme.of(context).colorScheme;
    final total = (_isBreak ? _breakMins : _workMins) * 60;

    return Scaffold(
      appBar: AppBar(
        title: Text(tr(context, 'التركيز وتنظيم الجدول', 'Focus & Study Plan')),
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          GradientCard(
            colors: _isBreak ? [Colors.teal, Colors.green] : [cs.primary, cs.tertiary],
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Text(
                  _isBreak
                      ? tr(context, '☕ وقت الاستراحة', '☕ Break time')
                      : tr(context, '🔥 جلسة تركيز بومودورو', '🔥 Pomodoro focus session'),
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: 190,
                  height: 190,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox(
                        width: 190,
                        height: 190,
                        child: CircularProgressIndicator(
                          value: total == 0 ? 0 : _secondsLeft / total,
                          strokeWidth: 9,
                          backgroundColor: Colors.white24,
                          valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      ),
                      Text(
                        '$mins:$secs',
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(color: Colors.white, fontSize: 46, fontWeight: FontWeight.w900),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: _toggleTimer,
                      style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: cs.primary),
                      icon: Icon(_isRunning ? Icons.pause : Icons.play_arrow),
                      label: Text(_isRunning ? tr(context, 'إيقاف مؤقت', 'Pause') : tr(context, 'ابدأ', 'Start')),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      onPressed: _resetTimer,
                      style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white, side: const BorderSide(color: Colors.white)),
                      icon: const Icon(Icons.refresh),
                      label: Text(tr(context, 'إعادة', 'Reset')),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  tr(context, 'جلسات مكتملة اليوم: $_sessions 🍅', 'Completed sessions: $_sessions 🍅'),
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.center,
            children: [
              for (final d in const [[25, 5], [30, 5], [45, 10], [50, 10]])
                ChoiceChip(
                  label: Text('${d[0]} / ${d[1]} ${tr(context, 'د', 'min')}'),
                  selected: _workMins == d[0] && _breakMins == d[1],
                  onSelected: _isRunning ? null : (_) => _setDurations(d[0], d[1]),
                ),
            ],
          ),
          const SizedBox(height: 22),
          Text(tr(context, '📅 تنظيم جدول الطالب الدراسي', '📅 Organize your study timetable'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          TextField(
            controller: _subjectsCtrl,
            maxLines: 3,
            decoration: InputDecoration(
              hintText: tr(
                  context,
                  'اكتب موادك الدراسية وأوقات فراغك (مثال: فيزياء، كيمياء، رياضيات، إنجليزي - متاح يومياً من 4 إلى 9 مساءً)...',
                  'Write your subjects and free time (e.g. Physics, Chemistry, Math - free daily 4 to 9 PM)...'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
            ),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _organizing ? null : _generateSmartSchedule,
            icon: const Icon(Icons.auto_fix_high),
            label: Text(_organizing
                ? tr(context, 'جارٍ تنظيم الجدول...', 'Organizing...')
                : tr(context, 'تنظيم الجدول تلقائياً', 'Organize automatically')),
          ),
          if (_schedule.isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: () async {
                  await LocalDB.instance.clearSchedule();
                  await _loadSchedule();
                  NotificationService.rescheduleStudyReminders();
                },
                icon: const Icon(Icons.delete_sweep_outlined, color: Colors.red),
                label: Text(tr(context, 'مسح الجدول', 'Clear all'), style: const TextStyle(color: Colors.red)),
              ),
            ),
          const SizedBox(height: 8),
          for (final item in _schedule)
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: cs.primaryContainer,
                  child: Text(item['subject'].toString().isEmpty ? '?' : item['subject'].toString().substring(0, 1)),
                ),
                title: Text('${item['subject']} — ${item['day_name']}'),
                subtitle: Text(
                    '⏰ ${item['start_time']} | ${tr(context, 'المدة', 'Duration')}: ${item['duration_mins']} ${tr(context, 'دقيقة', 'min')} | ${tr(context, 'الأولوية', 'Priority')}: ${item['priority']}'),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  onPressed: () async {
                    await LocalDB.instance.deleteScheduleItem(item['id'] as int);
                    await _loadSchedule();
                    NotificationService.rescheduleStudyReminders();
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}
