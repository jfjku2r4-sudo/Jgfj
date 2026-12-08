import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n.dart';
import '../services/ai_service.dart';
import '../services/local_db.dart';
import '../services/session.dart';
import '../services/sync_service.dart';
import '../widgets.dart';
import 'quiz_screens.dart';

class FriendsChallengeScreen extends StatefulWidget {
  const FriendsChallengeScreen({super.key});

  @override
  State<FriendsChallengeScreen> createState() => _FriendsChallengeScreenState();
}

class _FriendsChallengeScreenState extends State<FriendsChallengeScreen> {
  Map<String, dynamic>? _me;
  List<Map<String, dynamic>> _friends = [];
  List<Map<String, dynamic>> _challenges = [];
  final _codeCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    OnlineSyncService.changes.addListener(_refresh);
    OnlineSyncService.refreshVerified();
    OnlineSyncService.refreshFriendAvatars().then((changed) {
      if (changed) _refresh();
    });
  }

  @override
  void dispose() {
    OnlineSyncService.changes.removeListener(_refresh);
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final u = await LocalDB.instance.getCurrentUser();
    final f = await LocalDB.instance.getFriends();
    final c = await LocalDB.instance.getChallenges();
    if (!mounted) return;
    setState(() {
      _me = u;
      _friends = f;
      _challenges = c;
    });
  }

  String get _myCode => (_me?['unique_code'] ?? '').toString();

  Future<void> _confirmDeleteFriend(Map<String, dynamic> f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(ctx, 'حذف الصديق؟', 'Remove friend?')),
        content: Text(tr(ctx, 'سيتم حذف المحادثة من هاتفك فقط.', 'The chat will be deleted from your phone only.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(ctx, 'إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr(ctx, 'حذف', 'Delete'))),
        ],
      ),
    );
    if (ok == true) {
      await LocalDB.instance.deleteFriend(f['friend_code'].toString());
      await _refresh();
    }
  }

  Future<void> _addFriend() async {
    final code = _codeCtrl.text.trim().toUpperCase();
    var name = _nameCtrl.text.trim();

    if (!OnlineSyncService.codePattern.hasMatch(code)) {
      toast(context, tr(context, 'الرقم غير صحيح. الصيغة: حرفان ثم شرطة ثم 6 أرقام (مثال: AB-492011)',
          'Invalid number. Format: two letters, a dash, 6 digits (e.g. AB-492011)'));
      return;
    }
    if (code == _myCode) {
      toast(context, tr(context, 'ده رقمك أنت 😄', 'That is your own number 😄'));
      return;
    }

    if (OnlineSyncService.isConfigured) {
      try {
        final profile = await OnlineSyncService.lookupUserByCode(code);
        if (!mounted) return;
        if (profile == null) {
          toast(context, tr(context, 'هذا الرقم غير مسجل. تأكد منه مع صديقك.', 'This number is not registered. Check it with your friend.'));
          return;
        }
        if (name.isEmpty) name = (profile['name'] ?? code).toString();
      } catch (_) {
        if (mounted) toast(context, tr(context, 'تعذر الاتصال بالإنترنت، حاول مرة أخرى.', 'No connection, please try again.'));
        return;
      }
    } else if (name.isEmpty) {
      toast(context, tr(context, 'اكتب اسم الصديق', "Enter your friend's name"));
      return;
    }

    await LocalDB.instance.addFriend(code, name);
    _codeCtrl.clear();
    _nameCtrl.clear();
    await _refresh();
  }

  /// يسأل عن عدد أسئلة التحدي
  Future<int?> _askCount({required int max, required int initial}) async {
    if (max <= 1) return 1;
    var n = initial.clamp(1, max).toDouble();
    return showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(tr(ctx, 'عدد أسئلة التحدي', 'Number of questions')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${n.round()}', style: const TextStyle(fontSize: 34, fontWeight: FontWeight.bold)),
              Slider(
                value: n,
                min: 1,
                max: max.toDouble(),
                divisions: max - 1,
                label: '${n.round()}',
                onChanged: (v) => setD(() => n = v),
              ),
              Text(tr(ctx, 'من 1 إلى $max', 'From 1 to $max'), style: const TextStyle(color: Colors.grey)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr(ctx, 'إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, n.round()), child: Text(tr(ctx, 'متابعة', 'Continue'))),
          ],
        ),
      ),
    );
  }

  /// يختار أسئلة التحدي: آخر اختبار تم إنشاؤه، أو إنشاء أسئلة جديدة من المحتوى الحالي
  Future<List<Map<String, dynamic>>?> _pickChallengeQuestions() async {
    final ss = StudySession.I;
    final hasQuiz = ss.quizzes.isNotEmpty;
    final hasContent = ss.hasContent;
    if (!hasQuiz && !hasContent) {
      toast(context, tr(context, 'أنشئ اختبارًا أو استخرج محتوى من الاستوديو أولاً', 'Create a quiz or extract content in the Studio first'));
      return null;
    }
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              enabled: hasQuiz,
              leading: const Icon(Icons.history_edu_rounded),
              title: Text(tr(ctx, 'من آخر اختبار أنشأته', 'From the last quiz I created')),
              onTap: hasQuiz ? () => Navigator.pop(ctx, 'quiz') : null,
            ),
            ListTile(
              enabled: hasContent,
              leading: const Icon(Icons.auto_awesome_rounded),
              title: Text(tr(ctx, 'أسئلة جديدة من المحتوى الحالي', 'New questions from current content')),
              onTap: hasContent ? () => Navigator.pop(ctx, 'new') : null,
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return null;
    if (choice == 'quiz') {
      final all = ss.quizzes.values.expand((x) => x).toList();
      final maxN = all.length > 30 ? 30 : all.length;
      final n = await _askCount(max: maxN, initial: maxN < 5 ? maxN : 5);
      if (n == null) return null;
      final pool = List<Map<String, dynamic>>.from(all)..shuffle();
      return pool.take(n).toList();
    }
    final n = await _askCount(max: 30, initial: 5);
    if (n == null || !mounted) return null;
    final cfg = await StudySession.cfg();
    if (!mounted) return null;
    if (cfg == null) {
      toast(context, tr(context, 'أدخل مفتاح API من صفحة الإعدادات أولاً', 'Add your API key in Settings first'));
      return null;
    }
    return ContentEngine.genQuiz(cfg, ss.content, 'medium', n, ss.history);
  }

  Future<void> _createChallenge(String friendCode) async {
    final ar = isAr(context);
    setState(() => _busy = true);
    try {
      final qs = await _pickChallengeQuestions();
      if (qs == null || qs.isEmpty || !mounted) return;
      final challengeCode = 'CH-${1000 + Random().nextInt(9000)}';
      final payload = jsonEncode(qs);
      final title = ar ? 'تحدي مراجعة' : 'Review challenge';
      final body = ar
          ? '⚔️ أرسلت لك تحدياً في الاختبارات! كود التحدي: $challengeCode'
          : '⚔️ I sent you a quiz challenge! Challenge code: $challengeCode';
      try {
        await OnlineSyncService.pushMessage(
          toCode: friendCode,
          fromCode: _myCode,
          body: body,
          type: 'challenge',
          payload: payload,
          challengeCode: challengeCode,
          title: title,
        );
      } catch (_) {
        if (mounted) toast(context, tr(context, 'تعذر إرسال التحدي. تأكد من الإنترنت وحاول مرة أخرى.', 'Could not send the challenge. Check your connection.'));
        return;
      }
      await LocalDB.instance.saveChallenge(challengeCode, title, payload, 0, friendCode);
      await LocalDB.instance.sendMessage(
        friendCode: friendCode,
        senderCode: _myCode,
        body: body,
        msgType: 'challenge',
        challengePayload: payload,
      );
      await _refresh();
      if (mounted) toast(context, tr(context, 'تم إرسال التحدي ($challengeCode) إلى الصديق!', 'Challenge ($challengeCode) sent!'));
    } catch (e) {
      if (mounted) toast(context, ContentEngine.errText(e, ar));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _playChallenge(Map<String, dynamic> ch) async {
    final ar = isAr(context);
    final decoded = jsonDecode(ch['quiz_json'].toString()) as List;
    final qs = decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final code = ch['challenge_code'].toString();
    final opponent = ch['opponent_code'].toString();
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => QuizPlayerScreen(
        questions: qs,
        title: ch['title'].toString(),
        maxHints: 1,
        onFinished: (score) async {
          await LocalDB.instance.updateChallenge(code, myScore: score, status: 'played');
          try {
            await OnlineSyncService.pushMessage(
              toCode: opponent,
              fromCode: _myCode,
              body: ar
                  ? '🏁 أنهيت التحدي $code بنتيجة $score/${qs.length}'
                  : '🏁 I finished challenge $code with $score/${qs.length}',
              type: 'challenge_result',
              payload: '$score',
              challengeCode: code,
            );
          } catch (_) {}
          await _refresh();
        },
      ),
    ));
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final myCode = _myCode.isEmpty ? '---' : _myCode;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'الأصدقاء والتحديات', 'Friends & Challenges'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!OnlineSyncService.isConfigured) const _OfflineBanner(),
          GradientCard(
            colors: [cs.secondary, cs.primary],
            child: Row(
              children: [
                const Icon(Icons.qr_code_2, color: Colors.white, size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr(context, 'رقمك الفريد للتواصل مع الأصدقاء:', 'Your unique number for friends:'),
                          style: const TextStyle(color: Colors.white70)),
                      Text(
                        myCode,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold, letterSpacing: 1.5),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: myCode));
                    toast(context, tr(context, 'تم نسخ رقمك الخاص', 'Your number was copied'));
                  },
                  icon: const Icon(Icons.copy, color: Colors.white),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(tr(context, '➕ إضافة صديق عبر رقمه الخاص', '➕ Add a friend by their number'),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _codeCtrl,
                          textCapitalization: TextCapitalization.characters,
                          textDirection: TextDirection.ltr,
                          decoration: const InputDecoration(hintText: 'AB-492011'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _nameCtrl,
                          decoration: InputDecoration(hintText: tr(context, 'الاسم (اختياري)', 'Name (optional)')),
                        ),
                      ),
                      IconButton.filled(onPressed: _addFriend, icon: const Icon(Icons.person_add)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(tr(context, '💬 قائمة الأصدقاء', '💬 Friends'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          if (_friends.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(tr(context, 'أضف صديقك برقمه وابدأ المحادثة والتحدي.', 'Add a friend by number to chat and challenge.'),
                  textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey)),
            ),
          for (final f in _friends)
            Card(
              child: ListTile(
                onLongPress: () => _confirmDeleteFriend(f),
                leading: UserAvatar(
                  name: f['friend_name'].toString(),
                  b64: (f['avatar'] ?? '').toString(),
                  verified: OnlineSyncService.isVerified(f['friend_code'].toString()),
                ),
                title: NameWithBadge(
                  name: f['friend_name'].toString(),
                  verified: OnlineSyncService.isVerified(f['friend_code'].toString()),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text('${f['friend_code']}', textDirection: TextDirection.ltr),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    IconButton(
                      tooltip: tr(context, 'محادثة', 'Chat'),
                      icon: const Icon(Icons.chat, color: Colors.teal),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => FriendChatScreen(
                            friendCode: f['friend_code'].toString(),
                            friendName: f['friend_name'].toString(),
                            friendAvatar: (f['avatar'] ?? '').toString(),
                            myCode: _myCode,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: tr(context, 'تحدي اختبار', 'Quiz challenge'),
                      icon: const Icon(Icons.sports_esports, color: Colors.deepOrange),
                      onPressed: _busy ? null : () => _createChallenge(f['friend_code'].toString()),
                    ),
                  ],
                ),
              ),
            ),
          if (_busy) const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator()),
          const SizedBox(height: 16),
          Text(tr(context, '🏆 سجل التحديات', '🏆 Challenges'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          for (final ch in _challenges)
            Card(
              child: ListTile(
                onLongPress: () => copyText(context, ch['challenge_code'].toString()),
                leading: const Icon(Icons.emoji_events, color: Colors.amber),
                title: Text('${ch['title']} (${ch['challenge_code']})'),
                subtitle: Text(
                    '${tr(context, 'ضد', 'vs')}: ${ch['opponent_code']}\n${tr(context, 'نتيجتك', 'You')}: ${ch['my_score']}  |  ${tr(context, 'نتيجته', 'Them')}: ${ch['status'] == 'done' || ch['opponent_score'] > 0 ? ch['opponent_score'] : '—'}'),
                isThreeLine: true,
                trailing: FilledButton(
                  onPressed: () => _playChallenge(ch),
                  child: Text(tr(context, 'ابدأ', 'Play')),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.withAlpha(70),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(tr(
        context,
        '⚠️ الاتصال الأونلاين غير مفعّل في هذه النسخة، فالرسائل لن تصل للأصدقاء. راجع README_AR.md لإعداد السيرفر.',
        '⚠️ Online mode is not enabled in this build, so messages will not reach friends. See README_AR.md to set up the server.',
      )),
    );
  }
}

class _ChatTheme {
  final String id;
  final String ar;
  final String en;
  final List<Color>? bg;
  final Color? mine;
  final Color? theirs;
  final Color? mineText;
  final Color? theirsText;
  const _ChatTheme(this.id, this.ar, this.en, this.bg, this.mine, this.theirs, this.mineText, this.theirsText);
}

const List<_ChatTheme> _chatThemes = [
  _ChatTheme('default', 'الافتراضي', 'Default', null, null, null, null, null),
  _ChatTheme('ocean', '🌊 محيط', '🌊 Ocean', [Color(0xFFE0F2FE), Color(0xFFBAE6FD)], Color(0xFF0EA5E9),
      Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0xFF0F172A)),
  _ChatTheme('sunset', '🌅 غروب', '🌅 Sunset', [Color(0xFFFFEDD5), Color(0xFFFECACA)], Color(0xFFF97316),
      Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0xFF1F2937)),
  _ChatTheme('forest', '🌿 غابة', '🌿 Forest', [Color(0xFFDCFCE7), Color(0xFFBBF7D0)], Color(0xFF16A34A),
      Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0xFF14532D)),
  _ChatTheme('rose', '🌸 وردي', '🌸 Rose', [Color(0xFFFCE7F3), Color(0xFFFBCFE8)], Color(0xFFDB2777),
      Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0xFF500724)),
  _ChatTheme('night', '🌙 ليلي', '🌙 Night', [Color(0xFF0F172A), Color(0xFF1E1B4B)], Color(0xFF6366F1),
      Color(0xFF334155), Color(0xFFFFFFFF), Color(0xFFF8FAFC)),
];

class FriendChatScreen extends StatefulWidget {
  final String friendCode;
  final String friendName;
  final String friendAvatar;
  final String myCode;
  const FriendChatScreen({
    super.key,
    required this.friendCode,
    required this.friendName,
    this.friendAvatar = '',
    required this.myCode,
  });

  @override
  State<FriendChatScreen> createState() => _FriendChatScreenState();
}

class _FriendChatScreenState extends State<FriendChatScreen> {
  final _msgCtrl = TextEditingController();
  final _scroll = ScrollController();
  List<Map<String, dynamic>> _msgs = [];
  bool _sending = false;
  String _themeId = 'default';

  _ChatTheme get _theme => _chatThemes.firstWhere((t) => t.id == _themeId, orElse: () => _chatThemes.first);

  @override
  void initState() {
    super.initState();
    _load();
    OnlineSyncService.changes.addListener(_load);
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    try {
      final p = await SharedPreferences.getInstance();
      final id = p.getString('chat_theme_${widget.friendCode}');
      if (id != null && mounted) setState(() => _themeId = id);
    } catch (_) {}
  }

  Future<void> _setTheme(String id) async {
    setState(() => _themeId = id);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('chat_theme_${widget.friendCode}', id);
    } catch (_) {}
  }

  void _pickTheme() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr(ctx, 'ثيم المحادثة', 'Chat theme'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in _chatThemes)
                    ChoiceChip(
                      avatar: CircleAvatar(
                        radius: 9,
                        backgroundColor: t.mine ?? Theme.of(ctx).colorScheme.primary,
                      ),
                      label: Text(isAr(ctx) ? t.ar : t.en),
                      selected: _themeId == t.id,
                      onSelected: (_) {
                        _setTheme(t.id);
                        Navigator.pop(ctx);
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _messageMenu(Map<String, dynamic> m) {
    final text = m['body'].toString();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: Text(tr(ctx, 'نسخ النص', 'Copy text')),
              onTap: () {
                Navigator.pop(ctx);
                copyText(context, text);
              },
            ),
            ListTile(
              leading: const Icon(Icons.select_all_rounded),
              title: Text(tr(ctx, 'تحديد جزء من النص', 'Select part of the text')),
              onTap: () {
                Navigator.pop(ctx);
                showDialog<void>(
                  context: context,
                  builder: (dctx) => AlertDialog(
                    content: SingleChildScrollView(child: SelectableText(text)),
                    actions: [
                      TextButton(
                        onPressed: () {
                          Navigator.pop(dctx);
                          copyText(context, text);
                        },
                        child: Text(tr(dctx, 'نسخ الكل', 'Copy all')),
                      ),
                      TextButton(onPressed: () => Navigator.pop(dctx), child: Text(tr(dctx, 'إغلاق', 'Close'))),
                    ],
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: Colors.red),
              title: Text(tr(ctx, 'حذف من عندي', 'Delete for me'), style: const TextStyle(color: Colors.red)),
              onTap: () async {
                Navigator.pop(ctx);
                await LocalDB.instance.deleteMessage(m['id'] as int);
                await _load();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    OnlineSyncService.changes.removeListener(_load);
    _msgCtrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final m = await LocalDB.instance.getMessages(widget.friendCode);
    if (!mounted) return;
    setState(() => _msgs = m);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _send() async {
    final txt = _msgCtrl.text.trim();
    if (txt.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      // نرسل أونلاين أولاً؛ لو فشل نترك النص في الخانة ليعيد المحاولة
      await OnlineSyncService.pushMessage(
        toCode: widget.friendCode,
        fromCode: widget.myCode,
        body: txt,
      );
      _msgCtrl.clear();
      await LocalDB.instance.sendMessage(
        friendCode: widget.friendCode,
        senderCode: widget.myCode,
        body: txt,
      );
      await _load();
    } catch (_) {
      if (mounted) {
        toast(context, tr(context, 'تعذر إرسال الرسالة. تأكد من الإنترنت وحاول مرة أخرى.', 'Could not send. Check your connection and try again.'));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = _theme;
    final verified = OnlineSyncService.isVerified(widget.friendCode);
    final content = Column(
      children: [
        if (!OnlineSyncService.isConfigured)
          const Padding(padding: EdgeInsets.all(12), child: _OfflineBanner()),
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.all(12),
            itemCount: _msgs.length,
            itemBuilder: (_, i) {
              final m = _msgs[i];
              final isMine = m['sender_code'] == widget.myCode;
              final bubble = isMine ? (t.mine ?? cs.primaryContainer) : (t.theirs ?? cs.surfaceContainerHighest);
              final fg = isMine ? t.mineText : t.theirsText;
              return Align(
                alignment: isMine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                child: GestureDetector(
                  onLongPress: () => _messageMenu(m),
                  child: Container(
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: bubble,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(m['body'].toString(), style: fg == null ? null : TextStyle(color: fg)),
                  ),
                ),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Container(
            color: t.bg == null ? null : cs.surface.withAlpha(t.id == 'night' ? 0 : 200),
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _msgCtrl,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                      hintText: tr(context, 'اكتب رسالتك...', 'Type a message...'),
                      filled: t.bg != null,
                      fillColor: t.id == 'night' ? const Color(0xFF334155) : Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                    ),
                    style: t.id == 'night' ? const TextStyle(color: Colors.white) : null,
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _sending ? null : _send,
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            UserAvatar(name: widget.friendName, b64: widget.friendAvatar, radius: 17, verified: verified),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NameWithBadge(name: widget.friendName, verified: verified, style: const TextStyle(fontSize: 17)),
                  Text(widget.friendCode,
                      textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.normal)),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: tr(context, 'ثيم المحادثة', 'Chat theme'),
            onPressed: _pickTheme,
            icon: const Icon(Icons.palette_outlined),
          ),
        ],
      ),
      body: t.bg == null
          ? content
          : Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: t.bg!, begin: Alignment.topCenter, end: Alignment.bottomCenter),
              ),
              child: content,
            ),
    );
  }
}
