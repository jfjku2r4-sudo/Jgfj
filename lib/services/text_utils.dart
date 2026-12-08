import 'dart:convert';

// ---------------------------------------------------------------- نماذج بسيطة

/// مقطع من المحتوى: رقم الصفحة/الصورة أو الدقيقة + نصه
class Unit {
  final String label;
  String text;
  Unit(this.label, this.text);
}

/// سؤال مستخرج من صورة
class QItem {
  String n;
  String q;
  String a;
  String e;
  QItem({this.n = '', this.q = '', this.a = '', this.e = ''});
}

// ---------------------------------------------------------------- قواعد البرومبت

const String langRule =
    'Detect the language of the source content (Arabic or English) and write your ENTIRE '
    'output in that same language. If the content is Arabic, everything must be Arabic, '
    'including mathematical laws and formulas that are written in Arabic words/letters in the file. '
    'If it is English, keep English. Never translate. Keep numbers in the same digit script as the '
    'source (never convert Arabic-Indic digits ٠-٩ to Western 0-9 or the reverse) and keep every '
    'law/formula exactly as written, Arabic or English.';

const String verbatimRule =
    'Act as a perfect OCR / copy-paste transcriber. Copy the text EXACTLY as it appears in the file, '
    'character by character: do NOT skip any word, letter, number, symbol or punctuation mark; do NOT '
    'swap, reorder, replace or "fix" any letter or word; do NOT translate anything (Arabic stays Arabic, '
    'English stays English, mixed text stays mixed); do NOT convert digits (Arabic-Indic ٠١٢٣٤٥٦٧٨٩ stay '
    'Arabic-Indic, Western 0123456789 stay Western); do NOT rephrase, summarize, correct or add anything; '
    'keep the original order, line breaks, numbering, lists, tables and every law/formula exactly as '
    'written (Arabic and English). If a part is unreadable write [?] instead of guessing. '
    'Math must be PLAIN Unicode text exactly as seen: NEVER use LaTeX, backslashes, \$ or curly braces; '
    'write a fraction as (numerator)/(denominator) keeping the symbols in the order they appear '
    '(coefficient before π, e.g. (٣π)/٤), roots with √, angles with °, and a bar over a letter '
    '(conjugate) as the letter followed by the combining overline U+0305. Arabic letters used as math '
    'symbols (ع, ت, س, ص ...) must stay Arabic letters and must NEVER be replaced by look-alike Greek or '
    'Latin letters. Write each question\'s stem completely first, then its options (أ) (ب) (ج) (د), each '
    'on its own line, in the same order as the file; if one numbered question has several parts with '
    'their own options, keep all the parts in the order of the file.';

const List<String> letters = ['A', 'B', 'C', 'D'];

String levelLabel(String lvl, bool ar) {
  const arMap = {'full': 'شامل', 'easy': 'سهل', 'medium': 'متوسط', 'hard': 'صعب'};
  const enMap = {'full': 'Comprehensive', 'easy': 'Easy', 'medium': 'Medium', 'hard': 'Hard'};
  return (ar ? arMap[lvl] : enMap[lvl]) ?? lvl;
}

/// أنماط برومبت الصور: المفتاح -> (الاسم العربي، الاسم الإنجليزي، وصف النمط)
const Map<String, List<String>> imgStyles = {
  'hand': [
    '✍️ بخط اليد',
    '✍️ Handwritten notes',
    'a HANDWRITTEN study-notes page: realistic notebook paper, neat handwriting, '
        'highlighters, underlines, small doodles, boxed key formulas, arrows',
  ],
  'info': [
    '📊 إنفوجرافيك',
    '📊 Infographic',
    'a professional educational INFOGRAPHIC: clear sections, icons, color-coded blocks, '
        'strong visual hierarchy, charts or flows where useful',
  ],
  'mind': [
    '🧠 مخطط ذهني',
    '🧠 Mind map',
    'a colorful MIND MAP: central topic, main branches, sub-branches with short keywords, '
        'icons, color-coded branches',
  ],
  'motion': [
    '🎬 موشن ديزاين',
    '🎬 Motion design',
    'a single STATIC IMAGE (not a video) in a beautiful modern MOTION DESIGN aesthetic: '
        'bold kinetic typography, dynamic diagonal composition, 3D shapes and icons, vibrant '
        'gradients, glow, motion-blur streaks and speed lines that give a feeling of movement, '
        'layered depth, polished and eye-catching',
  ],
  'mgraph': [
    '🎞️ موشن جرافيك',
    '🎞️ Motion graphic',
    'a single professional STATIC image (not a video) in a premium MOTION GRAPHIC style that '
        'packs a huge amount of information in a simple, clean and beautiful way: a well-organized '
        'modular grid of sections, numbered steps, icons, mini charts and diagrams, key terms and '
        'formulas highlighted in boxes, strong color coding, clear visual hierarchy, dynamic arrows '
        'and flows with subtle motion-blur accents; very information-dense but easy to scan',
  ],
};

/// أنماط ملف الـ PDF: المفتاح -> (عربي، إنجليزي، وصف)
const Map<String, List<String>> fileStyles = {
  'info': [
    '📊 ملف بتصميم إنفوجرافيك',
    '📊 Infographic-style PDF',
    'an INFOGRAPHIC-style layout: color-coded sections, icons, key numbers/formulas highlighted '
        'in boxes, clear visual hierarchy, flow arrows where useful, looking like a professional '
        'infographic (it may span several pages)',
  ],
  'mind': [
    '🧠 ملف بتصميم مخطط ذهني',
    '🧠 Mind-map-style PDF',
    'a MIND MAP layout: the main topic in the center, main branches, sub-branches with short '
        'keywords, color-coded branches with icons; if the content is long, make one mind map per '
        'major section on separate pages',
  ],
};

// ---------------------------------------------------------------- أدوات عامة

List<String> chunks(String s, [int n = 3500]) {
  if (s.isEmpty) return [''];
  final out = <String>[];
  for (var i = 0; i < s.length; i += n) {
    out.add(s.substring(i, i + n > s.length ? s.length : i + n));
  }
  return out;
}

String toWestern(String s) {
  const ar = '٠١٢٣٤٥٦٧٨٩';
  final sb = StringBuffer();
  for (final ch in s.split('')) {
    final i = ar.indexOf(ch);
    sb.write(i >= 0 ? '$i' : ch);
  }
  return sb.toString();
}

String toArabicDigits(String s) {
  const ar = '٠١٢٣٤٥٦٧٨٩';
  final sb = StringBuffer();
  for (final ch in s.split('')) {
    final d = int.tryParse(ch);
    sb.write(d != null && ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57 ? ar[d] : ch);
  }
  return sb.toString();
}

const Map<String, String> _syms = {
  'pi': 'π', 'theta': 'θ', 'alpha': 'α', 'beta': 'β', 'gamma': 'γ', 'delta': 'δ', 'phi': 'φ',
  'varphi': 'φ', 'omega': 'ω', 'lambda': 'λ', 'mu': 'μ', 'sigma': 'σ', 'Delta': 'Δ', 'Sigma': 'Σ',
  'Omega': 'Ω', 'pm': '±', 'mp': '∓', 'times': '×', 'div': '÷', 'cdot': '·', 'leq': '≤', 'le': '≤',
  'geq': '≥', 'ge': '≥', 'neq': '≠', 'ne': '≠', 'infty': '∞', 'circ': '°', 'degree': '°',
  'to': '→', 'rightarrow': '→', 'approx': '≈', 'angle': '∠', 'sqrt': '√', 'ldots': '…', 'dots': '…',
};

/// يحوّل أي LaTeX متبقٍ إلى رموز Unicode عادية.
String delatex(String t) {
  if (t.isEmpty || !t.contains('\\')) return t;
  final ar = RegExp('[\u0600-\u06FF]').hasMatch(t);
  t = t.replaceAll(r'$', '');
  t = t.replaceAll(RegExp(r'\\(?:left|right|displaystyle)'), '');
  t = t.replaceAll(RegExp(r'\\[,;!]'), ' ');
  t = t.replaceAll(RegExp(r'\\(?:varepsilon|epsilon)'), ar ? 'ع' : 'ε');
  for (var i = 0; i < 4; i++) {
    t = t.replaceAllMapped(
        RegExp(r'\\d?frac\s*\{([^{}]*)\}\s*\{([^{}]*)\}'), (m) => '(${m[1]})/(${m[2]})');
    t = t.replaceAllMapped(RegExp(r'\\sqrt\s*\{([^{}]*)\}'), (m) => '√(${m[1]})');
    t = t.replaceAllMapped(RegExp(r'\\(?:bar|overline)\s*\{([^{}]*)\}'),
        (m) => (m[1] ?? '').split('').map((c) => '$c\u0305').join());
    t = t.replaceAllMapped(
        RegExp(r'\\(?:text|mathrm|mathbf|operatorname)\s*\{([^{}]*)\}'), (m) => m[1] ?? '');
  }
  t = t.replaceAllMapped(RegExp(r'\\([A-Za-z]+)'), (m) => _syms[m[1]] ?? (m[1] ?? ''));
  return t.replaceAll('\\', '').replaceAll('{', '').replaceAll('}', '');
}

/// يقرأ JSON حتى لو أحاط به ```json أو كان فيه backslashes غير صالحة.
dynamic parseJson(String text) {
  final t = text.trim().replaceAll(RegExp(r'^```(?:json)?|```$', multiLine: true), '').trim();
  try {
    return jsonDecode(t);
  } catch (_) {
    final fixed = t.replaceAllMapped(
        RegExp(r'(\\\\)|\\(?!")'), (m) => m[1] != null ? (m[0] ?? '') : r'\\');
    return jsonDecode(fixed);
  }
}

String fmtTime(int sec) {
  final h = sec ~/ 3600;
  final m = (sec % 3600) ~/ 60;
  final s = sec % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// رابط يوتيوب صالح من نص، أو null
String? ytUrl(String text) {
  final m = RegExp(
    r'(?:https?://)?(?:www\.|m\.|music\.)?(?:youtube\.com/(?:watch\?[^\s]*?v=|shorts/|live/|embed/)|youtu\.be/)([A-Za-z0-9_-]{11})',
  ).firstMatch(text);
  return m == null ? null : 'https://www.youtube.com/watch?v=${m[1]}';
}

// ---------------------------------------------------------------- مقاطع الفيديو والصفحات

/// نص الفيديو ← مقاطع (الوقت، النص). إن لم توجد أوقات: مقطع واحد بدون وقت.
List<Unit> parseTimed(String text) {
  final re = RegExp(r'^\s*\[(?:(\d+):)?(\d{1,2}):(\d{2})\]\s*(.*)$');
  final units = <Unit>[];
  Unit? cur;
  var found = false;
  final pre = <String>[];
  for (final line in text.split('\n')) {
    final m = re.firstMatch(line);
    if (m != null) {
      found = true;
      final sec = (int.tryParse(m[1] ?? '') ?? 0) * 3600 +
          (int.tryParse(m[2] ?? '') ?? 0) * 60 +
          (int.tryParse(m[3] ?? '') ?? 0);
      cur = Unit(fmtTime(sec), m[4] ?? '');
      units.add(cur);
    } else if (cur != null && line.trim().isNotEmpty) {
      cur.text += '\n$line';
    } else if (line.trim().isNotEmpty) {
      pre.add(line);
    }
  }
  if (!found) {
    return text.trim().isEmpty ? <Unit>[] : [Unit('', text.trim())];
  }
  if (pre.isNotEmpty) units.insert(0, Unit('00:00', pre.join('\n')));
  for (final u in units) {
    u.text = u.text.trim();
  }
  return units;
}

/// نص الملف ← مقاطع اعتمادًا على فواصل === PAGE n ===
List<Unit> parsePages(String text, String kindLabel) {
  final re = RegExp(r'^[ \t]*={2,}[ \t]*PAGE[ \t]+(\d+)[ \t]*={2,}[ \t]*$',
      multiLine: true, caseSensitive: false);
  final ms = re.allMatches(text).toList();
  if (ms.isEmpty) return [Unit('', text.trim())];
  final units = <Unit>[];
  for (var i = 0; i < ms.length; i++) {
    final end = i + 1 < ms.length ? ms[i + 1].start : text.length;
    units.add(Unit('$kindLabel ${ms[i].group(1)}', text.substring(ms[i].end, end).trim()));
  }
  final pre = text.substring(0, ms.first.start).trim();
  if (pre.isNotEmpty) units.first.text = '$pre\n${units.first.text}';
  return units;
}

// ---------------------------------------------------------------- البحث المرن

class _Norm {
  final String s;
  final List<int> idx;
  _Norm(this.s, this.idx);
}

final Map<String, String> _fold = _buildFold();

Map<String, String> _buildFold() {
  final m = <String, String>{'أ': 'ا', 'إ': 'ا', 'آ': 'ا', 'ٱ': 'ا', 'ى': 'ي'};
  const arabicIndic = '٠١٢٣٤٥٦٧٨٩';
  const persian = '۰۱۲۳۴۵۶۷۸۹';
  for (var i = 0; i < 10; i++) {
    m[arabicIndic[i]] = '$i';
    m[persian[i]] = '$i';
  }
  return m;
}

/// تطبيع للبحث: يتجاهل التشكيل والتطويل وشكل الألف والأرقام العربية/الإنجليزية والحروف الكبيرة
_Norm _normMap(String t) {
  final out = StringBuffer();
  final idx = <int>[];
  var prevSpace = true;
  for (var i = 0; i < t.length; i++) {
    final o = t.codeUnitAt(i);
    if ((o >= 0x064B && o <= 0x065F) || o == 0x0670 || o == 0x0640 || o == 0x0305) continue;
    var ch = t[i];
    ch = _fold[ch] ?? ch;
    ch = ch.toLowerCase();
    for (final c in ch.split('')) {
      if (c.trim().isEmpty) {
        if (prevSpace) continue;
        out.write(' ');
        idx.add(i);
        prevSpace = true;
      } else {
        out.write(c);
        idx.add(i);
        prevSpace = false;
      }
    }
  }
  return _Norm(out.toString(), idx);
}

_Norm _prep(String t, bool squash) {
  final n = _normMap(t);
  if (!squash) return n;
  final sb = StringBuffer();
  final ix = <int>[];
  for (var i = 0; i < n.s.length; i++) {
    if (n.s[i] != ' ') {
      sb.write(n.s[i]);
      ix.add(n.idx[i]);
    }
  }
  return _Norm(sb.toString(), ix);
}

/// كل مواضع الكلمة في النص (بداية، نهاية) في النص الأصلي
List<List<int>> findAll(String text, String query, {bool squash = false}) {
  final nt = _prep(text, squash);
  final nq = _prep(query, squash).s.trim();
  if (nq.isEmpty) return [];
  final res = <List<int>>[];
  var pos = 0;
  while (true) {
    final k = nt.s.indexOf(nq, pos);
    if (k < 0) break;
    res.add([nt.idx[k], nt.idx[k + nq.length - 1]]);
    pos = k + nq.length;
  }
  return res;
}

String timesLabel(int n, bool ar) {
  if (!ar) return n == 1 ? 'once' : '$n times';
  if (n == 1) return 'مرة واحدة';
  if (n == 2) return 'مرتين';
  return n <= 10 ? '$n مرات' : '$n مرة';
}

String searchReport(List<Unit> unitsIn, String content, String kind, String query, bool ar) {
  final units = unitsIn.isEmpty ? [Unit('', content)] : unitsIn;
  var total = 0;
  var flex = false;
  var hits = <List<Object>>[]; // [label, text, matches]
  final nq = _normMap(query).s;
  final symbolic = nq.split('').any((c) => !RegExp(r'[\p{L}\p{N}\s]', unicode: true).hasMatch(c));
  for (final squash in symbolic ? [true, false] : [false, true]) {
    hits = [];
    total = 0;
    for (final u in units) {
      final ms = findAll(u.text, query, squash: squash);
      if (ms.isNotEmpty) {
        hits.add([u.label, u.text, ms]);
        total += ms.length;
      }
    }
    if (total > 0) {
      flex = squash && !symbolic;
      break;
    }
  }
  final head = '🔎 «$query»\n';
  if (total == 0) {
    return head +
        (ar
            ? '❌ لم أجد هذه الكلمة/القانون في المحتوى.\nجرّب كتابة مختلفة أو جزءًا أقصر.'
            : '❌ Not found in the content.\nTry a different spelling or a shorter part.');
  }
  final where = kind == 'video'
      ? (ar ? '⏱ الدقائق (بداية المقطع)' : '⏱ Minutes (segment start)')
      : kind == 'page'
          ? (ar ? '📄 الصفحات' : '📄 Pages')
          : kind == 'image'
              ? (ar ? '🖼️ الصور' : '🖼️ Images')
              : (ar ? '📍 المواضع' : '📍 Locations');
  final unknown = ar ? 'غير محدد' : 'unspecified';
  final locs = hits.map((h) {
    final lab = (h[0] as String).isEmpty ? unknown : h[0] as String;
    final n = (h[2] as List<List<int>>).length;
    return n > 1 ? '$lab (×$n)' : lab;
  }).join(' · ');
  final out = <String>[
    head +
        (ar ? '✅ ظهرت ${timesLabel(total, true)}' : '✅ Found ${timesLabel(total, false)}') +
        (flex ? (ar ? ' (بحث مرن بتجاهل المسافات)' : ' (flexible, ignoring spaces)') : ''),
    '$where: $locs',
    '',
    ar ? 'المقتطفات:' : 'Snippets:',
  ];
  var shown = 0;
  for (final h in hits) {
    final lab = h[0] as String;
    final text = h[1] as String;
    for (final m in h[2] as List<List<int>>) {
      if (shown >= 6) break;
      final a = m[0];
      final b = m[1];
      final pre = text.substring(a - 30 < 0 ? 0 : a - 30, a).replaceAll('\n', ' ');
      final mid = text.substring(a, b + 1).replaceAll('\n', ' ');
      final post = text.substring(b + 1, b + 31 > text.length ? text.length : b + 31).replaceAll('\n', ' ');
      out.add('• ${lab.isEmpty ? '—' : lab}: …$pre«$mid»$post…');
      shown++;
    }
  }
  if (total > shown) {
    out.add(ar ? '… و${total - shown} موضع آخر' : '… and ${total - shown} more');
  }
  return out.join('\n');
}

// ---------------------------------------------------------------- تقسيم لصفحات PDF

List<String> splitPages(List<Unit> units, String kind, String content, int n) {
  if ((kind == 'page' || kind == 'image') &&
      units.length == n &&
      units.every((u) => u.text.trim().isNotEmpty)) {
    return units.map((u) => u.text.trim()).toList();
  }
  final lines = content.split('\n');
  var total = 0;
  for (final l in lines) {
    total += l.length + 1;
  }
  if (total == 0) total = 1;
  final pages = <String>[];
  var cur = <String>[];
  var acc = 0;
  var k = 1;
  for (final l in lines) {
    cur.add(l);
    acc += l.length + 1;
    if (k < n && acc >= total * k / n) {
      pages.add(cur.join('\n').trim());
      cur = <String>[];
      k++;
      while (k < n && acc >= total * k / n) {
        k++;
      }
    }
  }
  pages.add(cur.join('\n').trim());
  return pages.where((p) => p.isNotEmpty).toList();
}

String pagePrompt(int k, int n, String text) {
  return 'Create page $k of $n of a PDF document (give it to me as a downloadable PDF file that contains '
      'this ONE page only). Use code to typeset it so the text is exact. The page must contain EXACTLY the '
      'text below, character by character: keep every letter, digit (same digit script), symbol, law and '
      'formula; do not paraphrase, translate, correct or omit anything, and add no extra text except the '
      'page number $k at the bottom. Use the SAME design for all $n pages (fonts, sizes, margins, '
      'colors, heading style) so the pages can be merged into one document. If the text is Arabic use a '
      'right-to-left layout with correct Arabic shaping and an Arabic font; typeset fractions as stacked '
      'fractions, roots with a root sign and conjugates with an overline.\n\nPAGE TEXT:\n$text';
}

String pdfPrompt(String content) {
  return 'Create a professional, well-formatted PDF document (give it to me as a downloadable file) '
      'containing ALL of the text below, organized with clear headings, tables where appropriate, '
      'and keeping every formula and law exactly as written. Do not omit or shorten anything. '
      'Keep the original language, and right-to-left direction if the text is Arabic.\n\nTEXT:\n$content';
}

String filePrompt(String content, String desc) {
  return 'Create a downloadable PDF file (give it to me as a file) designed as $desc. '
      'It must contain ALL of the content below: do not omit anything, and keep every formula and law '
      'exactly as written. Keep the original language; if the text is Arabic use right-to-left '
      'direction, correct Arabic letter shaping and a font that supports Arabic.\n\nCONTENT:\n$content';
}

String imagePromptRequest(String desc, String content, {required bool dense}) {
  return 'Write a ready-to-paste prompt for an AI image generator to create $desc '
      'from the content below. The prompt must include: layout/design instructions '
      'AND the exact text to appear (title, key points, definitions, laws, formulas), '
      '${dense ? 'comprehensive (include as much of the content as possible, densely but simply organized) so that it fits in ONE image. ' : 'concise and organized so it fits in ONE image. '}'
      '$langRule Output ONLY the prompt.\n\nCONTENT:\n$content';
}

String videoExplainPrompt(String content) {
  return 'Create a detailed, ready-to-use VIDEO GENERATION PROMPT that explains the educational content below '
      'as an engaging animated explainer video. Include: 1) Visual style & color palette, '
      '2) Scene-by-scene breakdown with camera motion and on-screen graphics/formulas, '
      '3) Voiceover narration script synchronized with scenes, 4) Pacing and transitions. '
      '$langRule\n\nCONTENT:\n$content';
}

String examPrompt(List<String> blocks) {
  return 'Generate an IMAGE of a clean printed exam page (A4 portrait, white background, plain black text, '
      'neat spacing between questions). Put ALL the questions on ONE single page: reduce the font size '
      'and the spacing if needed, but NEVER split them across several pages or images and NEVER drop a '
      'question or an option. Write EXACTLY the text below, character by character: every question '
      'number, word, letter, digit (keep the same digit script, Arabic-Indic or Western), symbol and '
      'formula, with NO paraphrasing, NO corrections and NO omissions. EVERY question must be followed '
      'by ALL of its options, each option on its own line exactly as listed, such as (أ) (ب) (ج) (د): '
      'never omit, merge or reorder options. Do NOT add any text that is not listed below: no title, no '
      'school/subject/chapter name, no name or date fields, no instructions, no answers, no answer key, '
      'no explanations. If the text is Arabic use a right-to-left layout. Draw fractions as stacked '
      'fractions, square roots with a root sign and conjugates with an overline, as clean typeset math '
      '(never as raw code).\n\nQUESTIONS:\n${blocks.join('\n')}';
}

const String examPdfHeader =
    'Create a downloadable PDF file of a printed exam paper. Use code to typeset it (do NOT use image '
    'generation) so that the text is exact. Copy the text below EXACTLY, character by character, keeping '
    'every number, letter, digit script, symbol and formula. Every question must keep ALL of its options, '
    'each on its own line. Add NO extra text (no title, no name/date fields, no instructions, no answers). '
    'If the text is Arabic use a right-to-left layout with correct Arabic letter shaping and an Arabic '
    'font; typeset fractions as stacked fractions, roots with a root sign and conjugates with an overline.'
    '\n\nQUESTIONS:\n';

// ---------------------------------------------------------------- الأسئلة المستخرجة من الصور

const String qFormat =
    'Use EXACTLY this plain-text format for every question, one block after another, and write nothing '
    'else (no markdown, no code fences, no comments):\n'
    '<<Q>>\n'
    '[N] the question\'s own number exactly as printed (often inside a circle or badge; digits only, same '
    'digit script, no punctuation), or empty if it is not numbered\n'
    '[Q] the full question exactly as written: the stem first, then its options, each option on its own line\n'
    '[A] the answer exactly as written in the file (with its own label), or empty if the file has none\n'
    '[E] the explanation exactly as written in the file (with its own label), or empty if none\n';

final RegExp _numRe = RegExp(
    r'^\s*(?:(?:[Qq]|Question|س|السؤال)\s*[0-9٠-٩]+\s*[)\].:\-–]?|[(\[]?[0-9٠-٩]+\s*[)\].:])\s+');
final RegExp _optRe = RegExp(r'\(\s*([أبجدabcdABCD])\s*\)');

QItem _cleanItem(Map<String, String> f) {
  String g(String k) => delatex(f[k] ?? '').trim();
  return QItem(
    n: g('n').replaceAll(RegExp(r'[^0-9٠-٩]'), ''),
    q: g('q'),
    a: g('a'),
    e: g('e'),
  );
}

List<QItem> parseBlocks(String text) {
  final items = <QItem>[];
  final parts = text.split('<<Q>>');
  final tagRe = RegExp(r'\[(N|Q|A|E)\]');
  for (var bi = 1; bi < parts.length; bi++) {
    final blk = parts[bi];
    final tags = tagRe.allMatches(blk).toList();
    final fields = <String, String>{};
    for (var k = 0; k < tags.length; k++) {
      final end = k + 1 < tags.length ? tags[k + 1].start : blk.length;
      fields[(tags[k].group(1) ?? '').toLowerCase()] = blk.substring(tags[k].end, end);
    }
    final it = _cleanItem(fields);
    if (it.q.isNotEmpty) items.add(it);
  }
  return items;
}

/// الصيغة النصية أولًا، وإن لم تنجح جرّب JSON (لبعض الموديلات الضعيفة)
List<QItem> parseAny(String text) {
  final items = parseBlocks(text);
  if (items.isNotEmpty) return items;
  try {
    dynamic data = parseJson(text);
    if (data is Map) {
      data = data.values.firstWhere((v) => v is List, orElse: () => <dynamic>[]);
    }
    final flat = <dynamic>[];
    for (final x in (data as List)) {
      if (x is List) {
        flat.addAll(x);
      } else {
        flat.add(x);
      }
    }
    final out = <QItem>[];
    for (final x in flat) {
      final f = <String, String>{};
      if (x is Map) {
        for (final k in ['n', 'q', 'a', 'e']) {
          f[k] = (x[k] ?? '').toString();
        }
      } else {
        f['q'] = x.toString();
      }
      final it = _cleanItem(f);
      if (it.q.isNotEmpty) out.add(it);
    }
    return out;
  } catch (_) {
    return [];
  }
}

String formatBlocks(List<QItem> items) {
  return items.map((it) => '<<Q>>\n[N] ${it.n}\n[Q] ${it.q}\n[A] ${it.a}\n[E] ${it.e}').join('\n');
}

/// رقم السؤال المطبوع كعدد صحيح (أو null)
int? printedNum(QItem it) {
  var lab = it.n;
  if (lab.isEmpty) {
    final m = _numRe.firstMatch(it.q);
    final d = m == null ? null : RegExp(r'[0-9٠-٩]+').firstMatch(m[0] ?? '');
    lab = d?.group(0) ?? '';
  }
  return int.tryParse(toWestern(lab));
}

/// رقم السؤال كما هو مطبوع في الصورة (وإلا ترتيبه)
String qLabel(QItem it, int j) {
  if (it.n.isNotEmpty) return it.n;
  final m = _numRe.firstMatch(it.q);
  final d = m == null ? null : RegExp(r'[0-9٠-٩]+').firstMatch(m[0] ?? '');
  return d?.group(0) ?? '${j + 1}';
}

String stripNum(String text) => text.trim().replaceFirst(_numRe, '').trim();

bool leadIsArabicDigits(String text) {
  final m = _numRe.firstMatch(text);
  return m != null && RegExp(r'[٠-٩]').hasMatch(m[0] ?? '');
}

/// ضع كل اختيار (أ) (ب) (ج) (د) في سطر مستقل
String formatOptions(String text) {
  final t = text.replaceAllMapped(RegExp(r'[ \t]*(\(\s*[أبجد]\s*\))'), (m) => '\n${m[1]}');
  return t.replaceAll(RegExp(r'\n{2,}'), '\n').trim();
}

/// فحص الجودة: أرقام ناقصة/مكررة أو أسئلة اختياراتها ناقصة
List<String> checkItems(List<QItem> items, bool ar) {
  final issues = <String>[];
  final nums = items.map(printedNum).toList();
  final known = nums.whereType<int>().toSet().toList()..sort();
  if (known.isNotEmpty) {
    final missing = <String>[];
    for (var x = known.first; x <= known.last; x++) {
      if (!known.contains(x)) missing.add('$x');
    }
    if (missing.isNotEmpty) {
      issues.add('${ar ? 'أرقام ناقصة' : 'Missing numbers'}: ${missing.join(ar ? '، ' : ', ')}');
    }
    final dup = known.where((v) => nums.where((n) => n == v).length > 1).map((v) => '$v').toList();
    if (dup.isNotEmpty) {
      issues.add('${ar ? 'أرقام مكررة' : 'Duplicate numbers'}: ${dup.join(ar ? '، ' : ', ')}');
    }
  }
  final full = items.map((it) => _optRe.allMatches(it.q).map((m) => m[1]).toSet().length >= 2).toList();
  final okCount = full.where((x) => x).length;
  if (okCount >= (items.length ~/ 2 < 2 ? 2 : items.length ~/ 2)) {
    final bad = <String>[];
    for (var j = 0; j < items.length; j++) {
      if (!full[j]) bad.add(qLabel(items[j], j));
    }
    if (bad.isNotEmpty) {
      issues.add('${ar ? 'اختيارات ناقصة في' : 'Incomplete options in'}: ${bad.join(ar ? '، ' : ', ')}');
    }
  }
  return issues;
}
