import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import 'local_db.dart';
import 'text_utils.dart';

/// الإشعارات الحقيقية للتطبيق:
///  - انتهاء جلسة البومودورو (تعمل والتطبيق مغلق)
///  - تذكير بمواعيد الجدول الدراسي قبل البدء بـ 10 دقائق (تعمل والتطبيق مغلق)
///  - رسائل وتحديات الأصدقاء: فورًا ما دام التطبيق مفتوحًا أو في الخلفية (لحين يوقفه النظام)
class NotificationService {
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  static const int _pomodoroId = 100;
  static const int _studyBase = 2000;
  static const int _studyMax = 2999;

  // مفاتيح الإعدادات
  static const String kMessages = 'notif_messages';
  static const String kStudy = 'notif_study';
  static const String kFocus = 'notif_focus';

  static Future<void> init() async {
    if (_ready) return;
    try {
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _plugin.initialize(settings: const InitializationSettings(android: android));
      _ready = true;
    } catch (_) {}
  }

  static Future<void> requestPermission() async {
    try {
      final impl = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await impl?.requestNotificationsPermission();
    } catch (_) {}
  }

  static Future<bool> isEnabled(String key) async {
    try {
      final p = await SharedPreferences.getInstance();
      return p.getBool(key) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> setEnabled(String key, bool v) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(key, v);
    } catch (_) {}
    if (key == kStudy) {
      if (v) {
        await rescheduleStudyReminders();
      } else {
        await _cancelStudy();
      }
    }
    if (key == kFocus && !v) await cancelPomodoro();
  }

  static Future<bool> _ar() async {
    try {
      final p = await SharedPreferences.getInstance();
      return (p.getString('lang') ?? 'ar') == 'ar';
    } catch (_) {
      return true;
    }
  }

  static NotificationDetails _details(String channelId, String channelName, {bool high = true}) {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        importance: high ? Importance.high : Importance.defaultImportance,
        priority: high ? Priority.high : Priority.defaultPriority,
      ),
    );
  }

  // ------------------------------------------------------------ اختبار

  static Future<void> showTest() async {
    await init();
    final ar = await _ar();
    try {
      await _plugin.show(
        id: 1,
        title: ar ? 'الإشعارات تعمل ✅' : 'Notifications work ✅',
        body: ar ? 'ستصلك رسائل أصدقائك وتذكيرات المذاكرة هنا.' : 'You will get friend messages and study reminders here.',
        notificationDetails: _details('messages', ar ? 'الرسائل' : 'Messages'),
      );
    } catch (_) {}
  }

  // ------------------------------------------------------------ الرسائل

  static Future<void> showMessage({required String title, required String body, required int id}) async {
    if (!await isEnabled(kMessages)) return;
    await init();
    try {
      final ar = await _ar();
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: _details('messages', ar ? 'الرسائل' : 'Messages'),
      );
    } catch (_) {}
  }

  // ------------------------------------------------------------ البومودورو

  static Future<void> schedulePomodoro(Duration after, {required bool finishedWork}) async {
    if (!await isEnabled(kFocus)) return;
    await init();
    final ar = await _ar();
    final title = finishedWork
        ? (ar ? '🎉 انتهت جلسة التركيز' : '🎉 Focus session finished')
        : (ar ? '⏰ انتهت الاستراحة' : '⏰ Break is over');
    final body = finishedWork
        ? (ar ? 'أحسنت! خذ استراحة قصيرة.' : 'Well done! Take a short break.')
        : (ar ? 'هيا نكمل المذاكرة.' : 'Let us get back to studying.');
    final when = tz.TZDateTime.from(DateTime.now().add(after), tz.UTC);
    final d = _details('focus', ar ? 'التركيز' : 'Focus');
    try {
      await _plugin.zonedSchedule(
        id: _pomodoroId,
        title: title,
        body: body,
        scheduledDate: when,
        notificationDetails: d,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      );
    } catch (_) {
      try {
        await _plugin.zonedSchedule(
          id: _pomodoroId,
          title: title,
          body: body,
          scheduledDate: when,
          notificationDetails: d,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      } catch (_) {}
    }
  }

  static Future<void> cancelPomodoro() async {
    try {
      await _plugin.cancel(id: _pomodoroId);
    } catch (_) {}
  }

  // ------------------------------------------------------------ تذكير الجدول الدراسي

  static int? _weekday(String day) {
    final d = day.toLowerCase();
    const table = <String, int>{
      'الاثنين': 1, 'الإثنين': 1, 'monday': 1, 'mon': 1,
      'الثلاثاء': 2, 'tuesday': 2, 'tue': 2,
      'الأربعاء': 3, 'الاربعاء': 3, 'wednesday': 3, 'wed': 3,
      'الخميس': 4, 'thursday': 4, 'thu': 4,
      'الجمعة': 5, 'friday': 5, 'fri': 5,
      'السبت': 6, 'saturday': 6, 'sat': 6,
      'الأحد': 7, 'الاحد': 7, 'sunday': 7, 'sun': 7,
    };
    for (final e in table.entries) {
      if (d.contains(e.key)) return e.value;
    }
    return null;
  }

  /// يستخرج (ساعة، دقيقة) من نص مثل "4:30 PM" أو "٠٤:٣٠ م" أو "16:00"
  static List<int>? _time(String raw) {
    final t = toWestern(raw).toLowerCase();
    final m = RegExp(r'(\d{1,2})\s*[:.٫]\s*(\d{2})').firstMatch(t) ?? RegExp(r'(\d{1,2})()').firstMatch(t);
    if (m == null) return null;
    var h = int.tryParse(m.group(1) ?? '');
    final min = int.tryParse(m.group(2) ?? '') ?? 0;
    if (h == null || h > 23 || min > 59) return null;
    final pm = t.contains('pm') || t.contains('مساء') || RegExp(r'(^|\s)م($|\s)').hasMatch(t);
    final am = t.contains('am') || t.contains('صباح') || RegExp(r'(^|\s)ص($|\s)').hasMatch(t);
    if (pm && h < 12) h += 12;
    if (am && h == 12) h = 0;
    return [h, min];
  }

  static Future<void> _cancelStudy() async {
    try {
      final pending = await _plugin.pendingNotificationRequests();
      for (final p in pending) {
        if (p.id >= _studyBase && p.id <= _studyMax) {
          await _plugin.cancel(id: p.id);
        }
      }
    } catch (_) {}
  }

  /// يعيد جدولة تذكيرات الأسبوعين القادمين لكل مادة في الجدول (10 دقائق قبل الموعد)
  static Future<void> rescheduleStudyReminders() async {
    if (!await isEnabled(kStudy)) return;
    await init();
    await _cancelStudy();
    try {
      final ar = await _ar();
      final items = await LocalDB.instance.getSchedule();
      final now = DateTime.now();
      var id = _studyBase;
      for (final it in items) {
        final wd = _weekday((it['day_name'] ?? '').toString());
        final hm = _time((it['start_time'] ?? '').toString());
        if (wd == null || hm == null) continue;
        final subject = (it['subject'] ?? '').toString();
        final mins = it['duration_mins'];
        for (var add = 0; add < 14; add++) {
          final day = DateTime(now.year, now.month, now.day).add(Duration(days: add));
          if (day.weekday != wd) continue;
          final start = DateTime(day.year, day.month, day.day, hm[0], hm[1]);
          final remind = start.subtract(const Duration(minutes: 10));
          if (!remind.isAfter(now)) continue;
          if (id > _studyMax) return;
          final d = _details('study', ar ? 'تذكير المذاكرة' : 'Study reminders');
          final title = ar ? '📚 موعد مذاكرة: $subject' : '📚 Study time: $subject';
          final body = ar
              ? 'تبدأ بعد 10 دقائق${mins != null ? ' • المدة $mins دقيقة' : ''}'
              : 'Starts in 10 minutes${mins != null ? ' • $mins min' : ''}';
          final when = tz.TZDateTime.from(remind, tz.UTC);
          try {
            await _plugin.zonedSchedule(
              id: id++,
              title: title,
              body: body,
              scheduledDate: when,
              notificationDetails: d,
              androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            );
          } catch (_) {}
        }
      }
    } catch (_) {}
  }
}
