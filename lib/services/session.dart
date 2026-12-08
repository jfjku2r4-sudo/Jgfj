import 'package:flutter/foundation.dart';
import 'ai_service.dart';
import 'local_db.dart';
import 'text_utils.dart';

/// حالة المحتوى الحالي (الملف/الفيديو المستخرج) المشتركة بين شاشات التطبيق.
class StudySession extends ChangeNotifier {
  static final StudySession I = StudySession._();
  StudySession._();

  String content = '';
  List<Unit> units = [];

  /// المحتوى المحفوظ في قاعدة البيانات الذي تُربط به النواتج
  int? contentId;
  String contentTitle = '';

  /// صفوف النواتج الجارية (لتحديثها بدل إنشاء نسخة جديدة كل مرة)
  int? quizOutputId;
  int? chatOutputId;

  /// 'video' | 'page' | 'image'
  String unitKind = '';

  /// 'video' | 'files'
  String source = '';
  List<FileItem> files = [];

  /// أسئلة سابقة لتجنب تكرارها
  List<String> history = [];
  List<Map<String, String>> chat = [];

  /// المستوى -> الأسئلة
  Map<String, List<Map<String, dynamic>>> quizzes = {};
  Map<String, int> scores = {};
  int quizHints = 2;

  bool get hasContent => content.trim().isNotEmpty;
  bool get hasImages => files.any((f) => f.isImage);

  void setContent({
    required List<Unit> newUnits,
    required String kind,
    required String src,
    List<FileItem> newFiles = const [],
  }) {
    units = newUnits;
    unitKind = kind;
    source = src;
    files = List<FileItem>.from(newFiles);
    content = newUnits.map((u) => u.text).where((t) => t.isNotEmpty).join('\n\n').trim();
    history = [];
    chat = [];
    quizzes = {};
    scores = {};
    contentId = null;
    contentTitle = '';
    quizOutputId = null;
    chatOutputId = null;
    notifyListeners();
  }

  /// النص كما يُخزَّن في قاعدة البيانات (مع الدقائق أو فواصل الصفحات ليمكن إعادة تحميله)
  String get storageText {
    if (unitKind == 'video') {
      return units.map((u) => u.label.isEmpty ? u.text : '[${u.label}] ${u.text}').join('\n');
    }
    final sb = StringBuffer();
    for (var i = 0; i < units.length; i++) {
      sb.writeln('=== PAGE ${i + 1} ===');
      sb.writeln(units[i].text);
    }
    return sb.toString().trim();
  }

  void clear() {
    content = '';
    units = [];
    unitKind = '';
    source = '';
    files = [];
    history = [];
    chat = [];
    quizzes = {};
    scores = {};
    contentId = null;
    contentTitle = '';
    quizOutputId = null;
    chatOutputId = null;
    notifyListeners();
  }

  /// يربط المحتوى الحالي بصفّه المحفوظ
  void bind(int? id, String title) {
    contentId = id;
    contentTitle = title;
  }

  /// يقرأ مفتاح API والموديل الحاليين من حساب المستخدم
  static Future<AiCfg?> cfg() async {
    final u = await LocalDB.instance.getCurrentUser();
    final key = (u?['api_key'] ?? '').toString().trim();
    if (key.isEmpty) return null;
    return AiCfg(key, (u?['model'] ?? 'gemini-2.5-flash').toString());
  }
}
