import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../l10n.dart';
import '../main.dart';
import '../services/local_db.dart';
import '../services/sync_service.dart';
import '../widgets.dart';
import 'home_shell.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool isLogin = false;
  int _qIndex = 0;
  final _answerCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  String? _coverPath;
  bool _loading = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _answerCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickCover() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked != null) {
      setState(() => _coverPath = picked.path);
    }
  }

  Future<void> _submit() async {
    final ar = isAr(context);
    final email = _emailCtrl.text.trim();
    final pass = _passCtrl.text.trim();
    setState(() => _loading = true);
    try {
      if (!email.contains('@') || pass.length < 4) {
        throw Exception(ar
            ? 'أدخل بريدًا صحيحًا وكلمة مرور من 4 أحرف على الأقل'
            : 'Enter a valid email and a password of at least 4 characters');
      }
      if (isLogin) {
        final user = await LocalDB.instance.loginUser(email, pass);
        if (user == null) {
          throw Exception(ar
              ? 'بيانات الدخول غير صحيحة (الحسابات محفوظة على هذا الهاتف)'
              : 'Wrong credentials (accounts are stored on this phone)');
        }
      } else {
        if (_nameCtrl.text.trim().isEmpty) {
          throw Exception(ar ? 'يرجى إدخال الاسم' : 'Please enter your name');
        }
        if (_answerCtrl.text.trim().length < 2) {
          throw Exception(ar
              ? 'اكتب إجابة سؤال الأمان (تحتاجها لاسترجاع كلمة المرور)'
              : 'Enter your security answer (needed to recover your password)');
        }
        final user = await LocalDB.instance.registerUser(
          name: _nameCtrl.text.trim(),
          email: email,
          password: pass,
          coverPath: _coverPath,
          securityQuestion: ar ? kSecurityQuestions[_qIndex][0] : kSecurityQuestions[_qIndex][1],
          securityAnswer: _answerCtrl.text,
        );
        await OnlineSyncService.registerOnlineProfile(
          uniqueCode: user['unique_code'],
          name: user['name'],
        );
      }
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const HomeShell()),
      );
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      final dup = msg.contains('UNIQUE');
      if (mounted) {
        toast(context, dup ? (ar ? 'هذا البريد مسجل من قبل' : 'This email is already registered') : msg);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// استرجاع كلمة المرور بسؤال الأمان
  Future<void> _forgotPassword() async {
    final emailCtrl = TextEditingController(text: _emailCtrl.text.trim());
    final ansCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    String? question;
    String? error;
    bool noQuestion = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final ar = isAr(ctx);
          return AlertDialog(
            title: Text(ar ? 'استرجاع كلمة المرور' : 'Recover password'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: emailCtrl,
                    enabled: question == null,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(labelText: ar ? 'البريد الإلكتروني' : 'Email'),
                  ),
                  if (question != null) ...[
                    const SizedBox(height: 12),
                    Text(question!, style: const TextStyle(fontWeight: FontWeight.bold)),
                    TextField(
                      controller: ansCtrl,
                      decoration: InputDecoration(labelText: ar ? 'إجابتك' : 'Your answer'),
                    ),
                    TextField(
                      controller: newCtrl,
                      obscureText: true,
                      decoration: InputDecoration(labelText: ar ? 'كلمة المرور الجديدة' : 'New password'),
                    ),
                  ],
                  if (noQuestion)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        ar
                            ? 'هذا الحساب غير موجود على هذا الهاتف أو لا يحتوي على سؤال أمان، فلا يمكن استرجاعه. سجّل حسابًا جديدًا.'
                            : 'This account is not on this phone or has no security question, so it cannot be recovered. Create a new account.',
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(error!, style: const TextStyle(color: Colors.red)),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ar ? 'إلغاء' : 'Cancel')),
              FilledButton(
                onPressed: () async {
                  if (question == null) {
                    final q = await LocalDB.instance.getSecurityQuestion(emailCtrl.text);
                    setD(() {
                      question = q;
                      noQuestion = q == null;
                      error = null;
                    });
                  } else {
                    if (newCtrl.text.trim().length < 4) {
                      setD(() => error = ar ? 'كلمة المرور 4 أحرف على الأقل' : 'At least 4 characters');
                      return;
                    }
                    final ok = await LocalDB.instance
                        .resetPasswordWithAnswer(emailCtrl.text, ansCtrl.text, newCtrl.text.trim());
                    if (ok) {
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) {
                        _emailCtrl.text = emailCtrl.text.trim();
                        _passCtrl.clear();
                        toast(context, tr(context, 'تم تغيير كلمة المرور ✅ سجّل الدخول الآن', 'Password changed ✅ sign in now'));
                      }
                    } else {
                      setD(() => error = ar ? 'الإجابة غير صحيحة' : 'Wrong answer');
                    }
                  }
                },
                child: Text(question == null ? (ar ? 'التالي' : 'Next') : (ar ? 'تغيير' : 'Change')),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [cs.primary, cs.tertiary, cs.secondary],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      onPressed: () => StudySparkApp.of(context)
                          ?.setLocale(Locale(isAr(context) ? 'en' : 'ar')),
                      icon: const Icon(Icons.language),
                      label: Text(isAr(context) ? 'English' : 'العربية'),
                    ),
                  ),
                  Card(
                    elevation: 12,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Image.asset(
                            'assets/app_icon.png',
                            height: 72,
                            errorBuilder: (_, __, ___) => Icon(Icons.auto_awesome_rounded, size: 54, color: cs.primary),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            isLogin
                                ? tr(context, 'تسجيل الدخول', 'Sign in')
                                : tr(context, 'إنشاء حساب جديد', 'Create an account'),
                            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            tr(context, 'منصتك المتكاملة للدراسة والتلخيص والتحديات وتنظيم الوقت',
                                'Your all-in-one platform for study, summaries, challenges and planning'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.grey),
                          ),
                          const SizedBox(height: 20),
                          if (!isLogin) ...[
                            GestureDetector(
                              onTap: _pickCover,
                              child: Container(
                                height: 110,
                                width: double.infinity,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(18),
                                  color: cs.primaryContainer,
                                  image: _coverPath != null
                                      ? DecorationImage(image: FileImage(File(_coverPath!)), fit: BoxFit.cover)
                                      : null,
                                ),
                                child: _coverPath == null
                                    ? Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          const Icon(Icons.add_photo_alternate_rounded, size: 32),
                                          const SizedBox(height: 4),
                                          Text(tr(context, 'اختر صورة الغلاف الشخصية', 'Choose your cover photo')),
                                        ],
                                      )
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _nameCtrl,
                              decoration: InputDecoration(
                                labelText: tr(context, 'الاسم الكامل', 'Full name'),
                                prefixIcon: const Icon(Icons.person_outline),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                          TextField(
                            controller: _emailCtrl,
                            keyboardType: TextInputType.emailAddress,
                            decoration: InputDecoration(
                              labelText: tr(context, 'البريد الإلكتروني', 'Email'),
                              prefixIcon: const Icon(Icons.email_outlined),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _passCtrl,
                            obscureText: true,
                            decoration: InputDecoration(
                              labelText: tr(context, 'كلمة المرور', 'Password'),
                              prefixIcon: const Icon(Icons.lock_outline),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                            ),
                          ),
                          if (!isLogin) ...[
                            const SizedBox(height: 12),
                            InputDecorator(
                              decoration: InputDecoration(
                                labelText: tr(context, 'سؤال الأمان (لاسترجاع كلمة المرور)', 'Security question (to recover your password)'),
                                prefixIcon: const Icon(Icons.shield_outlined),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<int>(
                                  isExpanded: true,
                                  value: _qIndex,
                                  items: [
                                    for (var i = 0; i < kSecurityQuestions.length; i++)
                                      DropdownMenuItem<int>(
                                        value: i,
                                        child: Text(isAr(context) ? kSecurityQuestions[i][0] : kSecurityQuestions[i][1],
                                            overflow: TextOverflow.ellipsis),
                                      ),
                                  ],
                                  onChanged: (v) => setState(() => _qIndex = v ?? 0),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _answerCtrl,
                              decoration: InputDecoration(
                                labelText: tr(context, 'إجابة سؤال الأمان', 'Security answer'),
                                prefixIcon: const Icon(Icons.key_outlined),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                            ),
                          ],
                          if (isLogin)
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: TextButton(
                                onPressed: _forgotPassword,
                                child: Text(tr(context, 'نسيت كلمة المرور؟', 'Forgot password?')),
                              ),
                            ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: FilledButton(
                              onPressed: _loading ? null : _submit,
                              style: FilledButton.styleFrom(
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                              child: _loading
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                                  : Text(
                                      isLogin
                                          ? tr(context, 'دخول', 'Sign in')
                                          : tr(context, 'تسجيل والحصول على رقمي الخاص', 'Sign up & get my personal number'),
                                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                    ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => setState(() => isLogin = !isLogin),
                            child: Text(isLogin
                                ? tr(context, 'ليس لديك حساب؟ سجّل الآن', "Don't have an account? Sign up")
                                : tr(context, 'لديك حساب بالفعل؟ تسجيل الدخول', 'Already have an account? Sign in')),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
