import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n.dart';
import '../main.dart';
import '../services/ai_service.dart';
import '../services/local_db.dart';
import '../services/notification_service.dart';
import '../services/session.dart';
import '../services/sync_service.dart';
import '../widgets.dart';
import 'auth_screen.dart';
import 'comments_screen.dart';

const String kDeveloperName = 'محمد عبد الله';
const String kDeveloperNameEn = 'Mohamed Abdullah';
const String kWhatsApp = '01156595034';
const String kWhatsAppLink = 'https://wa.me/201156595034';
const String kFacebookLink = 'https://www.facebook.com/share/1EEp7TzfLT/';
const String kInstagramLink = 'https://www.instagram.com/mohammed2751794';
const String kDeveloperPhoto = 'assets/developer.jpg';

class SettingsDeveloperScreen extends StatefulWidget {
  const SettingsDeveloperScreen({super.key});

  @override
  State<SettingsDeveloperScreen> createState() => _SettingsDeveloperScreenState();
}

class _SettingsDeveloperScreenState extends State<SettingsDeveloperScreen> {
  Map<String, dynamic>? _user;
  final _keyCtrl = TextEditingController();
  String _selectedModel = 'gemini-2.5-flash';
  List<String> _models = ['gemini-2.5-flash', 'gemini-2.5-pro', 'gemini-2.0-flash'];
  bool _checking = false;
  bool _hasDevPhoto = false;
  bool _nMsg = true;
  bool _nStudy = true;
  bool _nFocus = true;

  @override
  void initState() {
    super.initState();
    _load();
    OnlineSyncService.refreshVerified();
    OnlineSyncService.changes.addListener(_onSync);
    _loadNotif();
    rootBundle.load(kDeveloperPhoto).then((_) {
      if (mounted) setState(() => _hasDevPhoto = true);
    }).catchError((_) {});
  }

  Future<void> _loadNotif() async {
    final m = await NotificationService.isEnabled(NotificationService.kMessages);
    final st = await NotificationService.isEnabled(NotificationService.kStudy);
    final f = await NotificationService.isEnabled(NotificationService.kFocus);
    if (mounted) {
      setState(() {
        _nMsg = m;
        _nStudy = st;
        _nFocus = f;
      });
    }
  }

  Widget _notifSwitch(String key, String ar, String en, bool value, void Function(bool) set) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(tr(context, ar, en)),
      value: value,
      onChanged: (v) async {
        setState(() => set(v));
        await NotificationService.setEnabled(key, v);
        if (v) await NotificationService.requestPermission();
      },
    );
  }

  void _onSync() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    OnlineSyncService.changes.removeListener(_onSync);
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final u = await LocalDB.instance.getCurrentUser();
    List<String> saved = [];
    try {
      final p = await SharedPreferences.getInstance();
      saved = List<String>.from(jsonDecode(p.getString('models') ?? '[]') as List);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _user = u;
      _keyCtrl.text = (u?['api_key'] ?? '').toString();
      _selectedModel = (u?['model'] ?? 'gemini-2.5-flash').toString();
      if (saved.isNotEmpty) _models = saved;
      if (!_models.contains(_selectedModel)) _models = [_selectedModel, ..._models];
    });
  }

  Future<void> _changeCover() async {
    final img = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (img != null) {
      await LocalDB.instance.updateUserConfig(coverPath: img.path);
      await _load();
      // نرفع نسخة مصغّرة ليراها الأصدقاء
      OnlineSyncService.syncMyAvatar();
    }
  }

  Future<void> _changePasswordDialog() async {
    final oldCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final ar = isAr(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'تغيير كلمة المرور' : 'Change password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: oldCtrl,
              obscureText: true,
              decoration: InputDecoration(labelText: ar ? 'كلمة المرور الحالية' : 'Current password'),
            ),
            TextField(
              controller: newCtrl,
              obscureText: true,
              decoration: InputDecoration(labelText: ar ? 'كلمة المرور الجديدة' : 'New password'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ar ? 'إلغاء' : 'Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ar ? 'تغيير' : 'Change')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (newCtrl.text.trim().length < 4) {
      toast(context, tr(context, 'كلمة المرور 4 أحرف على الأقل', 'At least 4 characters'));
      return;
    }
    final done = await LocalDB.instance.changePassword(oldCtrl.text.trim(), newCtrl.text.trim());
    if (!mounted) return;
    toast(context, done
        ? tr(context, 'تم تغيير كلمة المرور ✅', 'Password changed ✅')
        : tr(context, 'كلمة المرور الحالية غير صحيحة', 'Current password is wrong'));
  }

  Future<void> _securityDialog() async {
    final ansCtrl = TextEditingController();
    int qi = 0;
    final ar = isAr(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(ar ? 'سؤال الأمان' : 'Security question'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButton<int>(
                isExpanded: true,
                value: qi,
                items: [
                  for (var i = 0; i < kSecurityQuestions.length; i++)
                    DropdownMenuItem<int>(
                      value: i,
                      child: Text(ar ? kSecurityQuestions[i][0] : kSecurityQuestions[i][1], overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setD(() => qi = v ?? 0),
              ),
              TextField(
                controller: ansCtrl,
                decoration: InputDecoration(labelText: ar ? 'الإجابة' : 'Answer'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ar ? 'إلغاء' : 'Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ar ? 'حفظ' : 'Save')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    if (ansCtrl.text.trim().length < 2) {
      toast(context, tr(context, 'اكتب الإجابة', 'Enter an answer'));
      return;
    }
    await LocalDB.instance.setSecurity(ar ? kSecurityQuestions[qi][0] : kSecurityQuestions[qi][1], ansCtrl.text);
    if (mounted) toast(context, tr(context, 'تم حفظ سؤال الأمان ✅', 'Security question saved ✅'));
  }

  /// يتحقق من المفتاح ويجلب قائمة الموديلات المتاحة له
  Future<void> _verifyKey() async {
    final ar = isAr(context);
    final key = _keyCtrl.text.trim();
    if (key.isEmpty) {
      toast(context, tr(context, 'اكتب مفتاح API أولاً', 'Enter your API key first'));
      return;
    }
    setState(() => _checking = true);
    try {
      final list = await ContentEngine.listModels(key);
      if (list.isEmpty) throw Exception(ar ? 'لا توجد موديلات متاحة لهذا المفتاح' : 'No models available for this key');
      try {
        final p = await SharedPreferences.getInstance();
        await p.setString('models', jsonEncode(list));
      } catch (_) {}
      await LocalDB.instance.updateUserConfig(apiKey: key);
      if (!mounted) return;
      setState(() {
        _models = list;
        if (!list.contains(_selectedModel)) {
          _selectedModel = list.contains('gemini-2.5-flash') ? 'gemini-2.5-flash' : list.first;
        }
      });
      toast(context, ar ? '✅ المفتاح صالح (${list.length} موديل)' : '✅ Key is valid (${list.length} models)');
    } catch (e) {
      if (mounted) {
        toast(context, ContentEngine.errText(e, ar));
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _save() async {
    await LocalDB.instance.updateUserConfig(apiKey: _keyCtrl.text.trim(), model: _selectedModel);
    if (mounted) toast(context, tr(context, 'تم حفظ الإعدادات بنجاح ✅', 'Settings saved ✅'));
  }

  Future<void> _logout() async {
    OnlineSyncService.stop();
    StudySession.I.clear();
    await LocalDB.instance.logout();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const AuthScreen()),
      (_) => false,
    );
  }

  Widget _card(Widget child) => Card(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      );

  @override
  Widget build(BuildContext context) {
    final cover = (_user?['cover_path'] ?? '').toString();
    final ar = isAr(context);
    final cs = Theme.of(context).colorScheme;
    final app = StudySparkApp.of(context);
    final themeId = app?.themeId ?? 'violet';

    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'الإعدادات', 'Settings'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // صورة الغلاف الشخصية: الضغط عليها يعرضها، وزر الكاميرا لتغييرها
          Builder(builder: (context) {
            final hasCover = cover.isNotEmpty && File(cover).existsSync();
            final myCode = (_user?['unique_code'] ?? '').toString();
            return Stack(
              children: [
                GestureDetector(
                  onTap: hasCover
                      ? () => showImageViewer(context, FileImage(File(cover)), title: (_user?['name'] ?? '').toString())
                      : _changeCover,
                  child: Container(
                    height: 170,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      gradient: LinearGradient(colors: [cs.primary, cs.secondary]),
                      image: hasCover ? DecorationImage(image: FileImage(File(cover)), fit: BoxFit.cover) : null,
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black.withAlpha(150)],
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  (_user?['name'] ?? '').toString(),
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                                ),
                              ),
                              if (OnlineSyncService.isVerified(myCode)) ...[
                                const SizedBox(width: 6),
                                const VerifiedBadge(size: 20),
                              ],
                            ],
                          ),
                          Text(
                            '${tr(context, 'رقمي الخاص', 'My number')}: $myCode',
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                PositionedDirectional(
                  top: 10,
                  end: 10,
                  child: IconButton.filledTonal(
                    tooltip: tr(context, 'تغيير الصورة', 'Change photo'),
                    onPressed: _changeCover,
                    icon: const Icon(Icons.photo_camera_rounded),
                  ),
                ),
              ],
            );
          }),
          const SizedBox(height: 12),
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            child: ListTile(
              leading: const Icon(Icons.forum_rounded, color: Colors.deepPurple),
              title: Text(tr(context, '💬 التعليقات', '💬 Comments'),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(tr(context, 'اكتب رأيك ويراه جميع المستخدمين', 'Write your opinion — everyone can see it')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CommentsScreen())),
            ),
          ),
          const SizedBox(height: 16),

          // المظهر واللغة
          _card(Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr(context, '🎨 المظهر واللغة', '🎨 Appearance & language'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in kPalettes)
                    ChoiceChip(
                      avatar: CircleAvatar(backgroundColor: p.primary, radius: 8),
                      label: Text(ar ? p.ar : p.en),
                      selected: themeId == p.id,
                      onSelected: (_) {
                        app?.setTheme(p.id);
                        setState(() {});
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr(context, 'الوضع الداكن', 'Dark mode')),
                value: app?.darkMode ?? false,
                onChanged: (_) {
                  app?.toggleDark();
                  setState(() {});
                },
              ),
              OutlinedButton.icon(
                onPressed: () => app?.setLocale(Locale(ar ? 'en' : 'ar')),
                icon: const Icon(Icons.language),
                label: Text(ar ? 'Switch to English' : 'التبديل إلى العربية'),
              ),
            ],
          )),
          const SizedBox(height: 14),

          // المفتاح والموديل
          _card(Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr(context, '🔑 مفتاح الذكاء والموديل', '🔑 AI key & model'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(
                tr(context, 'احصل على مفتاح مجاني من aistudio.google.com', 'Get a free key from aistudio.google.com'),
                style: const TextStyle(color: Colors.grey, fontSize: 12),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _keyCtrl,
                obscureText: true,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: 'API Key',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _checking ? null : _verifyKey,
                icon: _checking
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.verified_outlined),
                label: Text(tr(context, 'تحقق من المفتاح وحمّل الموديلات', 'Verify key & load models')),
              ),
              const SizedBox(height: 10),
              InputDecorator(
                decoration: InputDecoration(
                  labelText: tr(context, 'الموديل النشط', 'Active model'),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: _selectedModel,
                    items: [
                      for (final m in _models) DropdownMenuItem<String>(value: m, child: Text(m)),
                    ],
                    onChanged: (v) => setState(() => _selectedModel = v ?? _selectedModel),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(onPressed: _save, child: Text(tr(context, 'حفظ الإعدادات', 'Save settings'))),
            ],
          )),
          const SizedBox(height: 14),

          // بيانات الإدارة والدعم
          _card(Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr(context, '📌 بيانات الإدارة والدعم', '📌 Admin & support'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.person, color: Colors.deepPurple),
                title: Text(tr(context, 'الاسم', 'Name')),
                subtitle: Text(ar ? kDeveloperName : kDeveloperNameEn,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.chat, color: Colors.green),
                title: Text(tr(context, 'واتساب التواصل', 'WhatsApp')),
                subtitle: const Text(kWhatsApp,
                    textDirection: TextDirection.ltr, style: TextStyle(fontWeight: FontWeight.bold)),
                onTap: () => openLink(context, kWhatsAppLink),
                trailing: IconButton(
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: () => copyText(context, kWhatsApp),
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.facebook, color: Color(0xFF1877F2)),
                title: const Text('Facebook'),
                subtitle: Text(tr(context, 'اضغط للانتقال إلى الصفحة', 'Tap to open')),
                onTap: () => openLink(context, kFacebookLink),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFFE1306C)),
                title: const Text('Instagram'),
                subtitle: Text(tr(context, 'اضغط للانتقال إلى الحساب', 'Tap to open')),
                onTap: () => openLink(context, kInstagramLink),
              ),
            ],
          )),
          const SizedBox(height: 14),

          // الإشعارات
          _card(Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr(context, '🔔 الإشعارات', '🔔 Notifications'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              _notifSwitch(NotificationService.kMessages, 'رسائل وتحديات الأصدقاء', 'Friend messages & challenges',
                  _nMsg, (v) => _nMsg = v),
              _notifSwitch(NotificationService.kFocus, 'انتهاء جلسة التركيز (بومودورو)', 'Pomodoro session end',
                  _nFocus, (v) => _nFocus = v),
              _notifSwitch(NotificationService.kStudy, 'تذكير بمواعيد الجدول الدراسي', 'Study timetable reminders',
                  _nStudy, (v) => _nStudy = v),
              Text(
                tr(context,
                    'رسائل الأصدقاء تصلك كإشعار ما دام التطبيق مفتوحًا أو في الخلفية. أما التذكيرات والبومودورو فتعمل حتى والتطبيق مغلق.',
                    'Friend messages notify you while the app is open or in the background. Reminders and Pomodoro work even when the app is closed.'),
                style: const TextStyle(color: Colors.grey, fontSize: 12),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  await NotificationService.requestPermission();
                  await NotificationService.showTest();
                },
                icon: const Icon(Icons.notifications_active_outlined),
                label: Text(tr(context, 'اختبار الإشعارات', 'Test notification')),
              ),
            ],
          )),
          const SizedBox(height: 14),

          // الأمان
          _card(Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr(context, '🔒 الأمان', '🔒 Security'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _changePasswordDialog,
                icon: const Icon(Icons.password_rounded),
                label: Text(tr(context, 'تغيير كلمة المرور', 'Change password')),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _securityDialog,
                icon: const Icon(Icons.shield_outlined),
                label: Text(tr(context, 'تعيين / تغيير سؤال الأمان', 'Set / change security question')),
              ),
            ],
          )),
          const SizedBox(height: 14),

          // صفحة المطور
          Card(
            color: cs.primaryContainer,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  UserAvatar(
                    name: ar ? kDeveloperName : kDeveloperNameEn,
                    radius: 48,
                    asset: _hasDevPhoto ? kDeveloperPhoto : null,
                    verified: true,
                  ),
                  const SizedBox(height: 10),
                  Text(tr(context, 'صفحة المطور', 'Developer'),
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          tr(context, 'تصميم وتطوير: $kDeveloperName', 'Designed & developed by: $kDeveloperNameEn'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 4),
                      const VerifiedBadge(size: 18),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(tr(context, 'حساب موثّق', 'Verified account'), style: const TextStyle(fontSize: 12)),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton.filled(
                        tooltip: 'Facebook',
                        style: IconButton.styleFrom(backgroundColor: const Color(0xFF1877F2)),
                        onPressed: () => openLink(context, kFacebookLink),
                        icon: const Icon(Icons.facebook),
                      ),
                      const SizedBox(width: 10),
                      IconButton.filled(
                        tooltip: 'Instagram',
                        style: IconButton.styleFrom(backgroundColor: const Color(0xFFE1306C)),
                        onPressed: () => openLink(context, kInstagramLink),
                        icon: const Icon(Icons.camera_alt_rounded),
                      ),
                      const SizedBox(width: 10),
                      IconButton.filled(
                        tooltip: 'WhatsApp',
                        style: IconButton.styleFrom(backgroundColor: const Color(0xFF25D366)),
                        onPressed: () => openLink(context, kWhatsAppLink),
                        icon: const Icon(Icons.chat),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(tr(context, 'جميع الحقوق محفوظة © 2026', 'All rights reserved © 2026'),
                      style: const TextStyle(fontSize: 13)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _logout,
            icon: const Icon(Icons.logout, color: Colors.red),
            label: Text(tr(context, 'تسجيل الخروج', 'Sign out'), style: const TextStyle(color: Colors.red)),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
