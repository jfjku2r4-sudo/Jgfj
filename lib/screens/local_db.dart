import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';

class LocalDB {
  static final LocalDB instance = LocalDB._();
  LocalDB._();
  Database? _db;

  /// يزيد كلما حُفظ/حُذف ناتج، لتحدّث الشاشات قوائمها
  static final ValueNotifier<int> outputsChanged = ValueNotifier<int>(0);

  Future<void> init() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'studyspark_local.db');
    _db = await openDatabase(
      path,
      version: 4,
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          // معرّف الرسالة القادمة من السحابة لمنع تكرارها
          await db.execute('ALTER TABLE messages ADD COLUMN remote_id TEXT');
          await db.execute(
              'CREATE UNIQUE INDEX IF NOT EXISTS idx_messages_remote ON messages(remote_id)');
        }
        if (oldVersion < 3) {
          await db.execute('ALTER TABLE users ADD COLUMN security_q TEXT');
          await db.execute('ALTER TABLE users ADD COLUMN security_a TEXT');
          await db.execute('ALTER TABLE friends ADD COLUMN avatar TEXT');
          await db.execute('ALTER TABLE friends ADD COLUMN avatar_checked INTEGER DEFAULT 0');
        }
        if (oldVersion < 4) {
          await _createOutputs(db);
        }
      },
      onCreate: (db, version) async {
        await _createOutputs(db);
        await db.execute('''
          CREATE TABLE users (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            unique_code TEXT UNIQUE NOT NULL,
            name TEXT NOT NULL,
            email TEXT UNIQUE NOT NULL,
            password TEXT NOT NULL,
            cover_path TEXT,
            api_key TEXT,
            model TEXT DEFAULT 'gemini-2.5-flash',
            is_logged_in INTEGER DEFAULT 1,
            security_q TEXT,
            security_a TEXT
          )
        ''');

        await db.execute('''
          CREATE TABLE contents (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            source_type TEXT NOT NULL,
            raw_text TEXT NOT NULL,
            summary TEXT,
            created_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE schedule (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            subject TEXT NOT NULL,
            day_name TEXT NOT NULL,
            start_time TEXT NOT NULL,
            duration_mins INTEGER NOT NULL,
            priority TEXT DEFAULT 'عالية'
          )
        ''');

        await db.execute('''
          CREATE TABLE friends (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            friend_code TEXT UNIQUE NOT NULL,
            friend_name TEXT NOT NULL,
            status TEXT DEFAULT 'متصل',
            avatar TEXT,
            avatar_checked INTEGER DEFAULT 0
          )
        ''');

        await db.execute('''
          CREATE TABLE messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            friend_code TEXT NOT NULL,
            sender_code TEXT NOT NULL,
            body TEXT NOT NULL,
            msg_type TEXT DEFAULT 'text',
            challenge_payload TEXT,
            created_at TEXT NOT NULL,
            remote_id TEXT
          )
        ''');
        await db.execute(
            'CREATE UNIQUE INDEX IF NOT EXISTS idx_messages_remote ON messages(remote_id)');

        await db.execute('''
          CREATE TABLE challenges (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            challenge_code TEXT UNIQUE NOT NULL,
            title TEXT NOT NULL,
            quiz_json TEXT NOT NULL,
            my_score INTEGER DEFAULT 0,
            opponent_code TEXT,
            opponent_score INTEGER DEFAULT 0,
            status TEXT DEFAULT 'pending'
          )
        ''');
      },
    );
  }

  static Future<void> _createOutputs(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS outputs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        tool TEXT NOT NULL,
        title TEXT NOT NULL,
        body TEXT NOT NULL,
        content_id INTEGER,
        content_title TEXT,
        created_at TEXT NOT NULL
      )
    ''');
  }

  // ---------------------------------------------------------------- نواتج الأدوات (محفوظة دائمًا)

  Future<int> saveOutput({
    required String tool,
    required String title,
    required String body,
    int? contentId,
    String contentTitle = '',
  }) async {
    final id = await _db!.insert('outputs', {
      'tool': tool,
      'title': title,
      'body': body,
      'content_id': contentId,
      'content_title': contentTitle,
      'created_at': DateTime.now().toIso8601String(),
    });
    outputsChanged.value++;
    return id;
  }

  Future<void> updateOutput(int id, {String? title, String? body}) async {
    final u = <String, dynamic>{};
    if (title != null) u['title'] = title;
    if (body != null) u['body'] = body;
    if (u.isEmpty) return;
    await _db!.update('outputs', u, where: 'id = ?', whereArgs: [id]);
    outputsChanged.value++;
  }

  Future<List<Map<String, dynamic>>> getOutputs(String tool) async {
    return List<Map<String, dynamic>>.from(
        await _db!.query('outputs', where: 'tool = ?', whereArgs: [tool], orderBy: 'id DESC'));
  }

  Future<void> deleteOutput(int id) async {
    await _db!.delete('outputs', where: 'id = ?', whereArgs: [id]);
    outputsChanged.value++;
  }

  Future<Map<String, dynamic>?> getContentById(int id) async {
    final r = await _db!.query('contents', where: 'id = ?', whereArgs: [id], limit: 1);
    return r.isEmpty ? null : r.first;
  }

  String _generateUniqueUserCode() {
    final rng = Random.secure();
    final numPart = 100000 + rng.nextInt(900000);
    final chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
    final prefix = '${chars[rng.nextInt(chars.length)]}${chars[rng.nextInt(chars.length)]}';
    return '$prefix-$numPart';
  }

  /// تشفير أحادي الاتجاه (SHA-256 مع ملح من البريد) — كلمة المرور لا تُخزَّن كنص.
  static String hashSecret(String email, String secret) =>
      sha256.convert(utf8.encode('ss1|${email.trim().toLowerCase()}|${secret.trim()}')).toString();

  static String _normAnswer(String a) => a.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  Future<Map<String, dynamic>> registerUser({
    required String name,
    required String email,
    required String password,
    String? coverPath,
    String securityQuestion = '',
    String securityAnswer = '',
  }) async {
    final mail = email.trim().toLowerCase();
    final dup = await _db!.query('users', where: 'LOWER(email) = ?', whereArgs: [mail]);
    if (dup.isNotEmpty) throw Exception('UNIQUE email');
    await _db!.update('users', {'is_logged_in': 0});
    String code = _generateUniqueUserCode();
    for (var i = 0; i < 5; i++) {
      final existing = await _db!.query('users', where: 'unique_code = ?', whereArgs: [code]);
      if (existing.isEmpty) break;
      code = _generateUniqueUserCode();
    }
    final id = await _db!.insert('users', {
      'unique_code': code,
      'name': name,
      'email': mail,
      'password': hashSecret(mail, password),
      'cover_path': coverPath ?? '',
      'api_key': '',
      'model': 'gemini-2.5-flash',
      'is_logged_in': 1,
      'security_q': securityQuestion,
      'security_a': securityAnswer.trim().isEmpty ? '' : hashSecret(mail, _normAnswer(securityAnswer)),
    });
    return (await _db!.query('users', where: 'id = ?', whereArgs: [id])).first;
  }

  Future<Map<String, dynamic>?> loginUser(String email, String password) async {
    final mail = email.trim().toLowerCase();
    final res = await _db!.query('users', where: 'LOWER(email) = ?', whereArgs: [mail]);
    if (res.isEmpty) return null;
    final u = res.first;
    final stored = (u['password'] ?? '').toString();
    final hashed = hashSecret(mail, password);
    if (stored != hashed) {
      // حسابات قديمة كانت تخزّن كلمة المرور كنص: نقبلها مرة ونحوّلها لتشفير
      if (stored != password) return null;
      await _db!.update('users', {'password': hashed}, where: 'id = ?', whereArgs: [u['id']]);
    }
    await _db!.update('users', {'is_logged_in': 0});
    await _db!.update('users', {'is_logged_in': 1}, where: 'id = ?', whereArgs: [u['id']]);
    return u;
  }

  /// سؤال الأمان لحساب (أو null لو الحساب غير موجود / بلا سؤال)
  Future<String?> getSecurityQuestion(String email) async {
    final res = await _db!.query('users',
        where: 'LOWER(email) = ?', whereArgs: [email.trim().toLowerCase()], limit: 1);
    if (res.isEmpty) return null;
    final q = (res.first['security_q'] ?? '').toString();
    final a = (res.first['security_a'] ?? '').toString();
    return (q.isEmpty || a.isEmpty) ? null : q;
  }

  /// إعادة تعيين كلمة المرور بالإجابة عن سؤال الأمان. يرجع true عند النجاح.
  Future<bool> resetPasswordWithAnswer(String email, String answer, String newPassword) async {
    final mail = email.trim().toLowerCase();
    final res = await _db!.query('users', where: 'LOWER(email) = ?', whereArgs: [mail], limit: 1);
    if (res.isEmpty) return false;
    final stored = (res.first['security_a'] ?? '').toString();
    if (stored.isEmpty || stored != hashSecret(mail, _normAnswer(answer))) return false;
    await _db!.update('users', {'password': hashSecret(mail, newPassword)},
        where: 'id = ?', whereArgs: [res.first['id']]);
    return true;
  }

  /// تغيير كلمة المرور للمستخدم الحالي بعد التأكد من القديمة
  Future<bool> changePassword(String oldPassword, String newPassword) async {
    final u = await getCurrentUser();
    if (u == null) return false;
    final mail = (u['email'] ?? '').toString();
    final stored = (u['password'] ?? '').toString();
    if (stored != hashSecret(mail, oldPassword) && stored != oldPassword) return false;
    await _db!.update('users', {'password': hashSecret(mail, newPassword)},
        where: 'id = ?', whereArgs: [u['id']]);
    return true;
  }

  /// يحفظ/يحدّث سؤال وإجابة الأمان للمستخدم الحالي
  Future<void> setSecurity(String question, String answer) async {
    final u = await getCurrentUser();
    if (u == null) return;
    final mail = (u['email'] ?? '').toString();
    await _db!.update(
        'users',
        {'security_q': question, 'security_a': hashSecret(mail, _normAnswer(answer))},
        where: 'id = ?',
        whereArgs: [u['id']]);
  }

  Future<Map<String, dynamic>?> getCurrentUser() async {
    final res = await _db!.query('users', where: 'is_logged_in = 1', limit: 1);
    return res.isEmpty ? null : res.first;
  }

  Future<void> updateUserConfig({String? apiKey, String? model, String? coverPath}) async {
    final user = await getCurrentUser();
    if (user == null) return;
    final updates = <String, dynamic>{};
    if (apiKey != null) updates['api_key'] = apiKey;
    if (model != null) updates['model'] = model;
    if (coverPath != null) updates['cover_path'] = coverPath;
    if (updates.isNotEmpty) {
      await _db!.update('users', updates, where: 'id = ?', whereArgs: [user['id']]);
    }
  }

  Future<void> logout() async {
    await _db!.update('users', {'is_logged_in': 0});
  }

  // Contents
  Future<int> saveContent(String title, String sourceType, String rawText, {String? summary}) async {
    return await _db!.insert('contents', {
      'title': title,
      'source_type': sourceType,
      'raw_text': rawText,
      'summary': summary ?? '',
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> getAllContents() async {
    return await _db!.query('contents', orderBy: 'id DESC');
  }

  // Schedule
  Future<void> addScheduleItem(String subject, String day, String time, int mins, String priority) async {
    await _db!.insert('schedule', {
      'subject': subject,
      'day_name': day,
      'start_time': time,
      'duration_mins': mins,
      'priority': priority,
    });
  }

  Future<List<Map<String, dynamic>>> getSchedule() async {
    return await _db!.query('schedule', orderBy: 'id DESC');
  }

  Future<void> deleteScheduleItem(int id) async {
    await _db!.delete('schedule', where: 'id = ?', whereArgs: [id]);
  }

  // Friends & Chat
  Future<void> addFriend(String code, String name) async {
    final c = code.trim().toUpperCase();
    final ex = await _db!.query('friends', where: 'friend_code = ?', whereArgs: [c], limit: 1);
    if (ex.isEmpty) {
      await _db!.insert('friends', {'friend_code': c, 'friend_name': name.trim(), 'status': 'متصل'});
    } else {
      await _db!.update('friends', {'friend_name': name.trim()}, where: 'friend_code = ?', whereArgs: [c]);
    }
  }

  Future<List<Map<String, dynamic>>> getFriends() async {
    return await _db!.query('friends', orderBy: 'id DESC');
  }

  Future<void> setFriendAvatar(String code, String? avatarB64) async {
    await _db!.update(
      'friends',
      {'avatar': avatarB64 ?? '', 'avatar_checked': DateTime.now().millisecondsSinceEpoch},
      where: 'friend_code = ?',
      whereArgs: [code.trim().toUpperCase()],
    );
  }

  Future<void> deleteMessage(int id) async {
    await _db!.delete('messages', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteFriend(String code) async {
    final c = code.trim().toUpperCase();
    await _db!.delete('friends', where: 'friend_code = ?', whereArgs: [c]);
    await _db!.delete('messages', where: 'friend_code = ?', whereArgs: [c]);
  }

  Future<Map<String, dynamic>?> getFriendByCode(String code) async {
    final res = await _db!.query(
      'friends',
      where: 'friend_code = ?',
      whereArgs: [code.trim().toUpperCase()],
      limit: 1,
    );
    return res.isEmpty ? null : res.first;
  }

  /// حفظ رسالة وصلت من السحابة. تتجاهل الرسالة لو كانت محفوظة من قبل (نفس remote_id).
  Future<bool> receiveRemoteMessage({
    required String remoteId,
    required String fromCode,
    required String body,
    String msgType = 'text',
    String? challengePayload,
    String? createdAt,
  }) async {
    final id = await _db!.insert(
      'messages',
      {
        'friend_code': fromCode,
        'sender_code': fromCode,
        'body': body,
        'msg_type': msgType,
        'challenge_payload': challengePayload ?? '',
        'created_at': createdAt ?? DateTime.now().toIso8601String(),
        'remote_id': remoteId,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return id > 0;
  }

  Future<void> sendMessage({
    required String friendCode,
    required String senderCode,
    required String body,
    String msgType = 'text',
    String? challengePayload,
  }) async {
    await _db!.insert('messages', {
      'friend_code': friendCode,
      'sender_code': senderCode,
      'body': body,
      'msg_type': msgType,
      'challenge_payload': challengePayload ?? '',
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> getMessages(String friendCode) async {
    return await _db!.query(
      'messages',
      where: 'friend_code = ?',
      whereArgs: [friendCode],
      orderBy: 'id ASC',
    );
  }

  // Challenges
  Future<void> saveChallenge(
    String code,
    String title,
    String quizJson,
    int myScore,
    String opponentCode, {
    String status = 'sent',
  }) async {
    await _db!.insert(
      'challenges',
      {
        'challenge_code': code,
        'title': title,
        'quiz_json': quizJson,
        'my_score': myScore,
        'opponent_code': opponentCode,
        'opponent_score': 0,
        'status': status,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getChallenges() async {
    return await _db!.query('challenges', orderBy: 'id DESC');
  }

  Future<void> updateChallenge(String code, {int? myScore, int? opponentScore, String? status}) async {
    final u = <String, dynamic>{};
    if (myScore != null) u['my_score'] = myScore;
    if (opponentScore != null) u['opponent_score'] = opponentScore;
    if (status != null) u['status'] = status;
    if (u.isEmpty) return;
    await _db!.update('challenges', u, where: 'challenge_code = ?', whereArgs: [code]);
  }

  Future<void> deleteContent(int id) async {
    await _db!.delete('contents', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearSchedule() async {
    await _db!.delete('schedule');
  }
}
