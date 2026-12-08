import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'local_db.dart';
import 'notification_service.dart';

/// خدمة الشات والتحديات الأونلاين بين الأصدقاء (Firebase Realtime Database عبر REST).
///
/// الرابط يُمرَّر وقت البناء:
///   flutter build apk --release --dart-define=CLOUD_URL=https://اسم-مشروعك-default-rtdb.firebaseio.com
/// أو يمكنك تغيير القيمة الافتراضية أدناه مباشرة.
///
/// هيكل البيانات في السحابة:
///   users/{CODE}          -> {code, name}
///   inbox/{CODE}/{pushId} -> {from, body, type, payload, ts, ...}
///   avatars/{CODE}        -> نص base64 لصورة مصغّرة (JPEG)
///   verified/{CODE}       -> true  (يضيفها المطور يدويًا من لوحة Firebase فقط)
///   comments/{pushId}     -> {name, code, text, ts}
/// المرسل يضيف الرسالة في صندوق وارد المستلم، والمستلم يسحبها كل ثوانٍ قليلة،
/// يحفظها على جهازه، ثم يحذفها من السحابة.
class OnlineSyncService {
  static const String _rawUrl = String.fromEnvironment(
    'CLOUD_URL',
    defaultValue: 'https://YOUR-FIREBASE-OR-SUPABASE-URL.firebaseio.com',
  );

  static String get cloudBaseUrl => _rawUrl.trim().replaceAll(RegExp(r'/+$'), '');

  static bool get isConfigured =>
      cloudBaseUrl.startsWith('https://') && !cloudBaseUrl.contains('YOUR-');

  static const Duration _timeout = Duration(seconds: 15);
  static const Duration _pollEvery = Duration(seconds: 3);

  /// صيغة كود المستخدم: حرفان إنجليزيان ثم شرطة ثم 6 أرقام (مثال: AB-492011)
  static final RegExp codePattern = RegExp(r'^[A-Z]{2}-\d{6}$');

  /// يزيد كلما وصلت رسائل/أصدقاء/تحديات جديدة. الشاشات تستمع إليه لتحديث نفسها.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static Timer? _timer;
  static bool _avatarSent = false;

  /// هل التطبيق ظاهر أمام المستخدم الآن؟ (لو لا، نعرض إشعارًا بالرسائل الجديدة)
  static bool appForeground = true;
  static final List<Map<String, String>> _fresh = [];
  static Set<String> _verified = {};
  static DateTime? _verifiedAt;
  static bool _polling = false;
  static String? _myCode;

  static Uri _uri(String path) => Uri.parse('$cloudBaseUrl/$path.json');

  // ---------------------------------------------------------------- الملف الشخصي

  /// يسجّل المستخدم في السحابة إن لم يكن مسجلاً. لا يرمي أخطاء؛ يرجع false عند الفشل.
  static Future<bool> registerOnlineProfile({
    required String uniqueCode,
    required String name,
  }) async {
    if (!isConfigured) return false;
    try {
      final existing = await http.get(_uri('users/$uniqueCode')).timeout(_timeout);
      if (existing.statusCode == 200 && existing.body != 'null') return true;
      final res = await http
          .put(
            _uri('users/$uniqueCode'),
            body: jsonEncode({'code': uniqueCode, 'name': name}),
          )
          .timeout(_timeout);
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// يرجع بيانات المستخدم أو null إذا الكود غير موجود. يرمي Exception عند مشكلة اتصال.
  static Future<Map<String, dynamic>?> lookupUserByCode(String code) async {
    if (!isConfigured) return null;
    final res =
        await http.get(_uri('users/${code.trim().toUpperCase()}')).timeout(_timeout);
    if (res.statusCode != 200) {
      throw Exception('تعذر الاتصال بالسيرفر (${res.statusCode})');
    }
    if (res.body == 'null') return null;
    final decoded = jsonDecode(res.body);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  }

  // ---------------------------------------------------------------- الإرسال

  /// يرسل رسالة إلى صندوق وارد المستلم. يرمي Exception عند الفشل.
  static Future<void> pushMessage({
    required String toCode,
    required String fromCode,
    required String body,
    String type = 'text',
    String? payload,
    String? challengeCode,
    String? title,
  }) async {
    if (!isConfigured) return;
    final res = await http
        .post(
          _uri('inbox/${toCode.trim().toUpperCase()}'),
          body: jsonEncode({
            'from': fromCode,
            'body': body,
            'type': type,
            'payload': payload ?? '',
            'challenge_code': challengeCode ?? '',
            'title': title ?? '',
            'ts': DateTime.now().toUtc().toIso8601String(),
          }),
        )
        .timeout(_timeout);
    if (res.statusCode != 200) {
      throw Exception('فشل إرسال الرسالة (${res.statusCode})');
    }
  }

  // ---------------------------------------------------------------- الاستقبال

  /// يبدأ الاستقبال الدوري لصندوق وارد هذا المستخدم.
  static void start(String myCode, String myName) {
    if (!isConfigured) return;
    if (_myCode == myCode && _timer != null) return;
    stop();
    _myCode = myCode;
    registerOnlineProfile(uniqueCode: myCode, name: myName);
    refreshVerified();
    if (!_avatarSent) {
      _avatarSent = true;
      syncMyAvatar();
    }
    pollOnce();
    _timer = Timer.periodic(_pollEvery, (_) => pollOnce());
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    _myCode = null;
  }

  /// يسحب الرسائل الجديدة مرة واحدة (يُستدعى تلقائياً، ويمكن استدعاؤه عند فتح التطبيق).
  static Future<void> pollOnce() async {
    final me = _myCode;
    if (me == null || _polling) return;
    _polling = true;
    try {
      final res = await http.get(_uri('inbox/$me')).timeout(_timeout);
      if (res.statusCode != 200 || res.body == 'null') return;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) return;

      var changed = false;
      for (final entry in decoded.entries) {
        final key = entry.key.toString();
        final msg = entry.value;
        try {
          if (msg is Map) {
            changed = await _storeIncoming(key, msg) || changed;
          }
          // نحذف الرسالة من السحابة بعد حفظها (أو إذا كانت تالفة)
          await http.delete(_uri('inbox/$me/$key')).timeout(_timeout);
        } catch (_) {
          // لو فشل الحفظ/الحذف نترك الرسالة ونحاول في الدورة القادمة
          // (remote_id يمنع التكرار لو اتحفظت مرتين)
        }
      }
      if (changed) changes.value++;
      await _flushNotifications();
    } catch (_) {
      // مفيش إنترنت أو السيرفر مش متاح — نحاول لاحقاً
    } finally {
      _polling = false;
    }
  }

  /// يعرض إشعارات الرسائل الجديدة (فقط لو التطبيق ليس ظاهرًا)
  static Future<void> _flushNotifications() async {
    if (_fresh.isEmpty) return;
    final items = List<Map<String, String>>.from(_fresh);
    _fresh.clear();
    if (appForeground) return;
    try {
      final sp = await SharedPreferences.getInstance();
      final ar = (sp.getString('lang') ?? 'ar') == 'ar';
      // نجمع الرسائل حسب المرسل: إشعار واحد لكل صديق
      final byFrom = <String, List<Map<String, String>>>{};
      for (final m in items) {
        byFrom.putIfAbsent(m['from']!, () => []).add(m);
      }
      var n = 0;
      for (final e in byFrom.entries) {
        final last = e.value.last;
        final name = last['name']!;
        final count = e.value.length;
        String title;
        String body;
        if (last['type'] == 'challenge') {
          title = ar ? '⚔️ تحدي جديد من $name' : '⚔️ New challenge from $name';
          body = ar ? 'افتح التطبيق وابدأ التحدي' : 'Open the app and play';
        } else if (last['type'] == 'challenge_result') {
          title = ar ? '🏁 $name أنهى التحدي' : '🏁 $name finished the challenge';
          body = last['body']!;
        } else {
          title = name;
          body = count > 1 ? (ar ? '$count رسائل جديدة' : '$count new messages') : last['body']!;
        }
        await NotificationService.showMessage(title: title, body: body, id: 500 + (n++ % 50));
      }
    } catch (_) {}
  }

  /// يُستدعى من العمل الخلفي (التطبيق مغلق): يسحب الرسائل ويعرض إشعارًا بها
  static Future<void> backgroundPoll() async {
    if (!isConfigured) return;
    final u = await LocalDB.instance.getCurrentUser();
    if (u == null) return;
    appForeground = false;
    _myCode = (u['unique_code'] ?? '').toString();
    try {
      await pollOnce();
    } finally {
      _myCode = null;
    }
  }

  static Future<bool> _storeIncoming(String key, Map msg) async {
    final from = (msg['from'] ?? '').toString().toUpperCase();
    if (!codePattern.hasMatch(from)) return false;

    // مرسل جديد غير موجود في قائمة الأصدقاء: نضيفه تلقائياً باسمه من السحابة
    if (await LocalDB.instance.getFriendByCode(from) == null) {
      var name = from;
      try {
        final profile = await lookupUserByCode(from);
        final n = (profile?['name'] ?? '').toString().trim();
        if (n.isNotEmpty) name = n;
      } catch (_) {}
      await LocalDB.instance.addFriend(from, name);
    }

    final type = (msg['type'] ?? 'text').toString();
    final payload = (msg['payload'] ?? '').toString();

    final inserted = await LocalDB.instance.receiveRemoteMessage(
      remoteId: key,
      fromCode: from,
      body: (msg['body'] ?? '').toString(),
      msgType: type,
      challengePayload: payload,
      createdAt: (msg['ts'] ?? '').toString().isEmpty ? null : msg['ts'].toString(),
    );

    if (inserted) {
      final f = await LocalDB.instance.getFriendByCode(from);
      _fresh.add({
        'from': from,
        'name': (f?['friend_name'] ?? from).toString(),
        'type': type,
        'body': (msg['body'] ?? '').toString(),
      });
    }

    final challengeCode = (msg['challenge_code'] ?? '').toString();
    if (type == 'challenge' && challengeCode.isNotEmpty && payload.isNotEmpty) {
      final title = (msg['title'] ?? '').toString();
      await LocalDB.instance.saveChallenge(
        challengeCode,
        title.isEmpty ? 'تحدي من صديق' : title,
        payload,
        0,
        from,
        status: 'received',
      );
    }
    if (type == 'challenge_result' && challengeCode.isNotEmpty) {
      final score = int.tryParse(payload) ?? 0;
      await LocalDB.instance.updateChallenge(challengeCode, opponentScore: score, status: 'done');
    }
    return true;
  }

  // ---------------------------------------------------------------- الصور

  /// يحوّل صورة إلى مصغّرة JPEG (حوالي 200px) بصيغة base64 — تعمل في isolate
  static String? _thumbSync(String path) {
    try {
      final bytes = File(path).readAsBytesSync();
      var im = img.decodeImage(bytes);
      if (im == null) return null;
      im = img.bakeOrientation(im);
      final side = im.width < im.height ? im.width : im.height;
      im = img.copyCrop(im, x: (im.width - side) ~/ 2, y: (im.height - side) ~/ 2, width: side, height: side);
      im = img.copyResize(im, width: 200, height: 200);
      return base64Encode(img.encodeJpg(im, quality: 70));
    } catch (_) {
      return null;
    }
  }

  /// يرفع صورتي المصغّرة ليراها أصدقائي (يُستدعى عند تغيير الصورة وعند بدء التطبيق)
  static Future<void> syncMyAvatar() async {
    if (!isConfigured) return;
    try {
      final u = await LocalDB.instance.getCurrentUser();
      if (u == null) return;
      final code = (u['unique_code'] ?? '').toString();
      final path = (u['cover_path'] ?? '').toString();
      if (path.isEmpty || !File(path).existsSync()) return;
      final b64 = await compute(_thumbSync, path);
      if (b64 == null) return;
      await http.put(_uri('avatars/$code'), body: jsonEncode(b64)).timeout(_timeout);
    } catch (_) {}
  }

  /// يجلب صورة صديق (base64) أو null
  static Future<String?> fetchAvatar(String code) async {
    if (!isConfigured) return null;
    try {
      final res = await http.get(_uri('avatars/${code.trim().toUpperCase()}')).timeout(_timeout);
      if (res.statusCode != 200 || res.body == 'null') return null;
      final v = jsonDecode(res.body);
      return v is String && v.isNotEmpty ? v : null;
    } catch (_) {
      return null;
    }
  }

  /// يحدّث صور الأصدقاء المخزّنة محليًا (مرة كل 30 دقيقة لكل صديق)
  static Future<bool> refreshFriendAvatars() async {
    if (!isConfigured) return false;
    var changed = false;
    final friends = await LocalDB.instance.getFriends();
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final f in friends) {
      final checked = (f['avatar_checked'] ?? 0) as int;
      if (now - checked < 30 * 60 * 1000) continue;
      final code = f['friend_code'].toString();
      final b64 = await fetchAvatar(code);
      if (b64 != (f['avatar'] ?? '').toString() && !(b64 == null && (f['avatar'] ?? '').toString().isEmpty)) {
        changed = true;
      }
      await LocalDB.instance.setFriendAvatar(code, b64);
    }
    return changed;
  }

  // ---------------------------------------------------------------- التوثيق

  /// أرقام الحسابات الموثّقة (توثيقها يدويًا من لوحة Firebase تحت verified/)
  static Set<String> get verified => _verified;
  static bool isVerified(String code) => _verified.contains(code.trim().toUpperCase());

  static Future<void> refreshVerified({bool force = false}) async {
    if (!isConfigured) return;
    final at = _verifiedAt;
    if (!force && at != null && DateTime.now().difference(at).inMinutes < 10) return;
    try {
      final res = await http.get(_uri('verified')).timeout(_timeout);
      if (res.statusCode != 200) return;
      _verifiedAt = DateTime.now();
      if (res.body == 'null') {
        _verified = {};
      } else {
        final d = jsonDecode(res.body);
        if (d is Map) _verified = d.keys.map((e) => e.toString().toUpperCase()).toSet();
      }
      changes.value++;
    } catch (_) {}
  }

  // ---------------------------------------------------------------- التعليقات العامة

  /// آخر التعليقات (الأحدث أولاً). يرمي Exception عند مشكلة اتصال.
  static Future<List<Map<String, dynamic>>> fetchComments({int limit = 60}) async {
    if (!isConfigured) return [];
    final uri = Uri.parse('$cloudBaseUrl/comments.json?orderBy=%22%24key%22&limitToLast=$limit');
    final res = await http.get(uri).timeout(_timeout);
    if (res.statusCode != 200) {
      throw Exception('تعذر تحميل التعليقات (${res.statusCode})');
    }
    if (res.body == 'null') return [];
    final d = jsonDecode(res.body);
    if (d is! Map) return [];
    final list = <Map<String, dynamic>>[];
    d.forEach((k, v) {
      if (v is Map) list.add({...Map<String, dynamic>.from(v), 'id': k.toString()});
    });
    list.sort((a, b) => (b['id'] as String).compareTo(a['id'] as String));
    return list;
  }

  static Future<void> postComment({
    required String code,
    required String name,
    required String text,
  }) async {
    if (!isConfigured) throw Exception('offline');
    final res = await http
        .post(
          _uri('comments'),
          body: jsonEncode({
            'code': code,
            'name': name,
            'text': text,
            'ts': DateTime.now().toUtc().toIso8601String(),
          }),
        )
        .timeout(_timeout);
    if (res.statusCode != 200) {
      throw Exception('فشل إرسال التعليق (${res.statusCode})');
    }
  }
}
