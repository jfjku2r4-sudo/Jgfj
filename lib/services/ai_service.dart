import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'text_utils.dart';

/// ملف مرفوع (صورة أو PDF) محفوظ في الذاكرة
class FileItem {
  final Uint8List data;
  final String mime;
  final String name;
  const FileItem(this.data, this.mime, this.name);
  bool get isImage => mime.startsWith('image/');
}

/// إعدادات الاتصال بالموديل
class AiCfg {
  final String apiKey;
  final String model;
  const AiCfg(this.apiKey, this.model);
}

class ApiException implements Exception {
  final int status;
  final String body;
  ApiException(this.status, this.body);
  @override
  String toString() => 'API $status: $body';
}

class GenResult {
  final String text;
  final String reason;
  const GenResult(this.text, this.reason);
}

Uint8List _prepareJpeg(Uint8List data) {
  try {
    var im = img.decodeImage(data);
    if (im == null) return data;
    im = img.bakeOrientation(im);
    const maxSide = 3000;
    if (im.width > maxSide || im.height > maxSide) {
      im = im.width >= im.height
          ? img.copyResize(im, width: maxSide)
          : img.copyResize(im, height: maxSide);
    }
    return Uint8List.fromList(img.encodeJpg(im, quality: 88));
  } catch (_) {
    return data;
  }
}

class ContentEngine {
  static const String _base = 'https://generativelanguage.googleapis.com/v1beta';
  static const String _uploadBase = 'https://generativelanguage.googleapis.com/upload/v1beta/files';

  static Map<String, String> _headers(String apiKey) =>
      {'Content-Type': 'application/json', 'x-goog-api-key': apiKey};

  // ------------------------------------------------------------ أخطاء مفهومة للمستخدم

  static String errText(Object e, bool ar) {
    final s = e.toString();
    if (e is SocketException || s.contains('SocketException') || s.contains('ClientException')) {
      final d = s.length > 170 ? s.substring(0, 170) : s;
      return ar
          ? '⚠️ تعذّر الاتصال بالخادم. تأكد من الإنترنت ثم أعد المحاولة.\n($d)'
          : '⚠️ Could not reach the server. Check your internet and retry.\n($d)';
    }
    if (e is TimeoutException) {
      return ar ? '⚠️ انتهت مهلة الاتصال. حاول مرة أخرى.' : '⚠️ Request timed out. Try again.';
    }
    if (s.contains('429') || s.contains('RESOURCE_EXHAUSTED')) {
      return ar
          ? '⚠️ تجاوزت حد الاستخدام المجاني لهذا الموديل. جرّب موديلاً آخر أو انتظر قليلاً.'
          : '⚠️ Free-tier limit reached for this model. Try another model or wait a bit.';
    }
    if (s.contains('API_KEY_INVALID') || s.contains('API key not valid')) {
      return ar ? '⚠️ مفتاح API غير صالح.' : '⚠️ Invalid API key.';
    }
    if (s.contains('503') || s.contains('UNAVAILABLE')) {
      return ar
          ? '⚠️ الموديل مزدحم الآن. حاول بعد قليل أو غيّر الموديل.'
          : '⚠️ The model is overloaded. Try again shortly or change model.';
    }
    final clean = s.replaceFirst('Exception: ', '');
    return (ar ? '⚠️ حدث خطأ: ' : '⚠️ Error: ') + (clean.length > 300 ? clean.substring(0, 300) : clean);
  }

  // ------------------------------------------------------------ الاتصال الأساسي

  static Future<GenResult> _generate({
    required String apiKey,
    required String model,
    List<Map<String, dynamic>>? contents,
    List<Map<String, dynamic>>? parts,
    double temperature = 0.4,
    bool jsonMode = false,
    String? system,
    bool lowRes = false,
  }) async {
    final body = <String, dynamic>{
      'contents': contents ??
          [
            {'role': 'user', 'parts': parts ?? []}
          ],
      'generationConfig': {
        'temperature': temperature,
        if (jsonMode) 'responseMimeType': 'application/json',
        if (lowRes) 'mediaResolution': 'MEDIA_RESOLUTION_LOW',
      },
      if (system != null)
        'systemInstruction': {
          'parts': [
            {'text': system}
          ]
        },
    };
    final encoded = jsonEncode(body);
    http.Response? res;
    for (var attempt = 0; attempt < 3; attempt++) {
      res = await http
          .post(Uri.parse('$_base/models/$model:generateContent'),
              headers: _headers(apiKey), body: encoded)
          .timeout(const Duration(minutes: 15));
      if (res.statusCode != 503) break;
      await Future.delayed(Duration(seconds: 3 * (attempt + 1)));
    }
    final r = res!;
    final raw = utf8.decode(r.bodyBytes);
    if (r.statusCode != 200) throw ApiException(r.statusCode, raw);
    final data = jsonDecode(raw);
    final cands = data['candidates'];
    if (cands is! List || cands.isEmpty) {
      throw Exception('Blocked or empty response: ${data['promptFeedback'] ?? ''}');
    }
    final cand = cands[0];
    final sb = StringBuffer();
    final ps = cand['content']?['parts'];
    if (ps is List) {
      for (final p in ps) {
        final t = p['text'];
        if (t is String) sb.write(t);
      }
    }
    return GenResult(sb.toString(), (cand['finishReason'] ?? '').toString());
  }

  static Map<String, dynamic> textPart(String t) => {'text': t};

  static Map<String, dynamic> filePart(FileItem f) => {
        'inline_data': {'mime_type': f.mime, 'data': base64Encode(f.data)}
      };

  static Future<String> ask(AiCfg c, List<Map<String, dynamic>> parts,
      {double temp = 0.7, bool json = false}) async {
    final r = await _generate(
        apiKey: c.apiKey, model: c.model, parts: parts, temperature: temp, jsonMode: json);
    return r.text;
  }

  // ------------------------------------------------------------ المفتاح والموديلات

  /// قائمة موديلات Gemini المتاحة لهذا المفتاح (تفشل إذا كان المفتاح غير صالح)
  static Future<List<String>> listModels(String apiKey) async {
    final res = await http
        .get(Uri.parse('$_base/models?pageSize=1000'), headers: _headers(apiKey))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw ApiException(res.statusCode, utf8.decode(res.bodyBytes));
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    const bad = ['embedding', 'tts', 'image', 'live', 'audio', 'aqa'];
    final out = <String>{};
    final list = data['models'];
    if (list is List) {
      for (final m in list) {
        final name = (m['name'] ?? '').toString().replaceFirst('models/', '');
        final methods = m['supportedGenerationMethods'];
        final ok = methods is List && methods.contains('generateContent');
        if (ok &&
            name.toLowerCase().contains('gemini') &&
            !bad.any((b) => name.toLowerCase().contains(b))) {
          out.add(name);
        }
      }
    }
    final sorted = out.toList()..sort((a, b) => b.compareTo(a));
    return sorted;
  }

  // ------------------------------------------------------------ رفع الملفات الكبيرة (Files API)

  static Future<Map<String, String>> _uploadStream(
      String apiKey, Stream<List<int>> stream, int length, String mime, String name) async {
    final start = await http.post(
      Uri.parse(_uploadBase),
      headers: {
        'x-goog-api-key': apiKey,
        'X-Goog-Upload-Protocol': 'resumable',
        'X-Goog-Upload-Command': 'start',
        'X-Goog-Upload-Header-Content-Length': '$length',
        'X-Goog-Upload-Header-Content-Type': mime,
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'file': {'display_name': name}
      }),
    );
    if (start.statusCode != 200) throw ApiException(start.statusCode, start.body);
    final url = start.headers['x-goog-upload-url'];
    if (url == null || url.isEmpty) throw Exception('Upload URL missing');

    final req = http.StreamedRequest('POST', Uri.parse(url));
    req.headers['X-Goog-Upload-Offset'] = '0';
    req.headers['X-Goog-Upload-Command'] = 'upload, finalize';
    req.contentLength = length;
    stream.listen(req.sink.add, onError: req.sink.addError, onDone: req.sink.close);
    final resp = await http.Response.fromStream(await req.send());
    if (resp.statusCode != 200) throw ApiException(resp.statusCode, resp.body);

    final file = jsonDecode(utf8.decode(resp.bodyBytes))['file'];
    final fileName = (file['name'] ?? '').toString();
    var state = (file['state'] ?? 'ACTIVE').toString();
    var uri = (file['uri'] ?? '').toString();
    for (var i = 0; i < 200 && state == 'PROCESSING'; i++) {
      await Future.delayed(const Duration(seconds: 3));
      final st = await http.get(Uri.parse('$_base/$fileName'), headers: _headers(apiKey));
      if (st.statusCode != 200) continue;
      final j = jsonDecode(utf8.decode(st.bodyBytes));
      state = (j['state'] ?? '').toString();
      uri = (j['uri'] ?? uri).toString();
    }
    if (state == 'FAILED') throw Exception('File processing failed');
    return {'uri': uri, 'mime': mime};
  }

  // ------------------------------------------------------------ استخراج النص من الملفات

  /// يصغّر الصور الكبيرة (صور الموبايل) لتخف وتُرسل بسرعة
  static Future<List<FileItem>> prepareImages(List<FileItem> files) async {
    final out = <FileItem>[];
    for (final f in files) {
      if (f.isImage) {
        final jpg = await compute(_prepareJpeg, f.data);
        out.add(FileItem(jpg, 'image/jpeg', f.name));
      } else {
        out.add(f);
      }
    }
    return out;
  }

  static Future<String> extractFiles(AiCfg c, List<FileItem> files) async {
    final n = files.length;
    final what = n > 1 ? 'these files (consecutive pages of ONE document, in order)' : 'this file';
    final prompt = 'Transcribe ALL the text and content of $what, in the original order. $verbatimRule '
        'Some images may be photographed rotated or at an angle: read them in their correct orientation. '
        'For non-text visuals (diagrams, pictures) write a very short description inside [square '
        'brackets]. Start the text of each PDF page (or of each image, in the order given) with a '
        'separator line exactly like === PAGE 1 === (then === PAGE 2 === and so on) and nothing else on '
        'that line. Output ONLY the transcription: no comments and no other headings that are not in the file.';
    final total = files.fold<int>(0, (a, f) => a + f.data.length);
    final parts = <Map<String, dynamic>>[];
    for (final f in files) {
      if (total > 14 * 1024 * 1024) {
        final up = await _uploadStream(
            c.apiKey, Stream<List<int>>.value(f.data), f.data.length, f.mime, f.name);
        parts.add({
          'file_data': {'mime_type': up['mime'], 'file_uri': up['uri']}
        });
      } else {
        parts.add(filePart(f));
      }
    }
    parts.add(textPart(prompt));
    return delatex(await ask(c, parts, temp: 0.0));
  }

  // ------------------------------------------------------------ الفيديو

  static String _videoPrompt(String? resume) {
    var p = 'Transcribe everything that is SAID in this video, word for word, in the ORIGINAL spoken language: '
        'do not summarize, rephrase, translate or skip anything; keep Arabic as Arabic and English as '
        'English; write numbers as digits and formulas/laws as plain text (no LaTeX). Also add any important '
        'text shown on screen as [on-screen: ...]. Write one line per segment of about 10-20 seconds, each '
        'line starting with its start time as [MM:SS] (use [H:MM:SS] after one hour), then the text. '
        'Output only these lines and nothing else.';
    if (resume != null) {
      p += ' The transcription so far stops before [$resume]: continue starting AT [$resume] and do not '
          'repeat earlier segments. If the video has already ended, write exactly: END';
    }
    return p;
  }

  /// يستخرج الكلام من فيديو (رابط يوتيوب أو ملف مرفوع) ويكمل تلقائيًا لو انقطع الرد لطوله
  static Future<List<Unit>> transcribeVideo(AiCfg c, Map<String, dynamic> videoPart,
      {void Function(int round)? onRound}) async {
    final units = <Unit>[];
    final seen = <String>{};
    String? resume;
    for (var round = 0; round < 8; round++) {
      onRound?.call(round + 1);
      final r = await _generate(
        apiKey: c.apiKey,
        model: c.model,
        parts: [videoPart, textPart(_videoPrompt(resume))],
        temperature: 0.0,
        lowRes: true,
      );
      if (resume != null && r.text.trim().toUpperCase() == 'END') break;
      var fresh = parseTimed(delatex(r.text))
          .where((u) => u.label.isEmpty || !seen.contains(u.label))
          .toList();
      final truncated = r.reason.contains('MAX_TOKENS');
      if (truncated && fresh.isNotEmpty) {
        if (fresh.last.label.isNotEmpty) resume = fresh.last.label;
        if (fresh.length > 1) fresh = fresh.sublist(0, fresh.length - 1); // آخر مقطع قد يكون مبتورًا
      }
      for (final u in fresh) {
        if (u.label.isNotEmpty) seen.add(u.label);
        units.add(u);
      }
      if (!truncated || fresh.isEmpty || resume == null) break;
    }
    return units;
  }

  static Future<List<Unit>> extractYoutube(AiCfg c, String url, {void Function(int)? onRound}) {
    return transcribeVideo(
        c,
        {
          'file_data': {'file_uri': url}
        },
        onRound: onRound);
  }

  static Future<List<Unit>> extractUploadedVideo(AiCfg c, String path, String mime,
      {void Function(int)? onRound}) async {
    final f = File(path);
    final len = await f.length();
    final up = await _uploadStream(c.apiKey, f.openRead(), len, mime, f.uri.pathSegments.last);
    return transcribeVideo(
        c,
        {
          'file_data': {'mime_type': up['mime'], 'file_uri': up['uri']}
        },
        onRound: onRound);
  }

  // ------------------------------------------------------------ التلخيص والبرومبتات

  static Future<String> summarize(AiCfg c, String content) {
    return ask(
        c,
        [
          textPart('Write a well-organized summary (headings + bullet points) of this content, '
              'keeping all important laws and formulas. $langRule\n\nCONTENT:\n$content')
        ],
        temp: 0.3);
  }

  static Future<String> writePrompt(AiCfg c, String request, {double temp = 0.5}) {
    return ask(c, [textPart(request)], temp: temp);
  }

  // ------------------------------------------------------------ المحادثة عن الملف (بذاكرة)

  static Future<String> chatReply(
      AiCfg c, String content, List<Map<String, String>> hist, String question) async {
    hist.add({'role': 'user', 'text': question});
    try {
      var slice = hist.length > 20
          ? hist.sublist(hist.length - 20)
          : List<Map<String, String>>.from(hist);
      while (slice.isNotEmpty && slice.first['role'] != 'user') {
        slice = slice.sublist(1);
      }
      final contents = <Map<String, dynamic>>[];
      for (final m in slice) {
        contents.add({
          'role': m['role'],
          'parts': [
            {'text': m['text']}
          ]
        });
      }
      final system = "You are a helpful tutor. Answer the user's questions about the file content below. "
          'Base your answers on the file; if something is not in it, say so, then help generally. '
          'Reply in the language the user writes in. Write math in plain text/Unicode, no LaTeX. '
          'Be clear and concise.\n\nFILE CONTENT:\n$content';
      final r = await _generate(
          apiKey: c.apiKey, model: c.model, contents: contents, system: system, temperature: 0.5);
      final text = r.text.isEmpty ? '...' : r.text;
      hist.add({'role': 'model', 'text': text});
      return text;
    } catch (e) {
      hist.removeLast();
      rethrow;
    }
  }

  // ------------------------------------------------------------ الاختبارات

  static Future<List<Map<String, dynamic>>> genQuiz(
      AiCfg c, String content, String level, int n, List<String> history) async {
    const desc = {
      'full': 'a COMPREHENSIVE exam covering all parts of the content with mixed difficulty',
      'easy': 'EASY level (direct recall and simple understanding)',
      'medium': 'MEDIUM level (application and understanding)',
      'hard': 'HARD level (analysis, multi-step reasoning, tricky distractors)',
    };
    final recent = history.length > 60 ? history.sublist(history.length - 60) : history;
    final avoid = recent.map((q) => '- $q').join('\n');
    final prompt =
        'Based ONLY on the content below, create $n multiple-choice questions, ${desc[level] ?? desc['full']}.\n'
        '$langRule\n'
        'Write math in plain text/Unicode (e.g. x², √, ÷, ×, a/b). NEVER use LaTeX or backslashes.\n'
        'Return ONLY a JSON array. Each item: '
        '{"question": str, "options": [4 strings, no letters prefix], "answer": int 0-3, '
        '"hints": [3 progressive hints, from vague to more specific, NEVER stating the answer outright], '
        '"explanation": str}.\n'
        'Questions must be NEW and different from these previous questions:\n'
        '${avoid.isEmpty ? '(none)' : avoid}\n\nCONTENT:\n$content';
    final raw = await ask(c, [textPart(prompt)], temp: 1.0, json: true);
    dynamic data = parseJson(raw);
    if (data is Map) {
      data = data.values.firstWhere((v) => v is List, orElse: () => <dynamic>[]);
    }
    final out = <Map<String, dynamic>>[];
    for (final it in (data as List)) {
      if (it is! Map) continue;
      final opts = it['options'];
      final ans = it['answer'];
      if (opts is List && opts.length == 4 && ans is int && ans >= 0 && ans <= 3) {
        final hints = it['hints'] is List ? List<dynamic>.from(it['hints'] as List) : <dynamic>[];
        out.add({
          'question': delatex((it['question'] ?? '').toString()),
          'options': opts.map((o) => delatex(o.toString())).toList(),
          'answer': ans,
          'hints': hints.take(3).map((h) => delatex(h.toString())).toList(),
          'explanation': delatex((it['explanation'] ?? '').toString()),
        });
      }
    }
    if (out.isEmpty) throw Exception('Could not create valid questions, try again.');
    return out;
  }

  // ------------------------------------------------------------ الجدول الدراسي

  static Future<List<Map<String, dynamic>>> organizeSchedule(AiCfg c, String subjects) async {
    final raw = await ask(
        c,
        [
          textPart('Organize the student subjects below into a smart balanced weekly study timetable. '
              'Write the day names and priority in the same language the student used. Return ONLY a JSON array of objects with keys: '
              '{"subject": str, "day": str, "time": str, "duration_mins": int, "priority": str}.\n\nSUBJECTS:\n$subjects')
        ],
        temp: 0.4,
        json: true);
    dynamic data = parseJson(raw);
    if (data is Map) {
      data = data.values.firstWhere((v) => v is List, orElse: () => <dynamic>[]);
    }
    final out = <Map<String, dynamic>>[];
    for (final it in (data as List)) {
      if (it is Map) out.add(Map<String, dynamic>.from(it));
    }
    return out;
  }

  // ------------------------------------------------------------ أسئلة الصور

  static Future<List<QItem>> _extractOnce(AiCfg c, FileItem file) async {
    final part = filePart(file);
    final prompt = 'List ALL the questions that appear in this image, from the first to the last, none skipped. '
        '$verbatimRule NEVER solve, invent or complete anything yourself. The page may have several '
        "columns or blocks: each question's options (أ)(ب)(ج)(د) belong ONLY to the stem printed in the "
        'same block, right next to its number badge; NEVER move options from one question to another and '
        'NEVER merge two questions. $qFormat';
    var items = parseAny(await ask(c, [part, textPart(prompt)], temp: 0.0));
    if (items.isEmpty) return [];
    try {
      // مراجعة ثانية: قارن النص بالصورة وأصلح أخطاء النقل فقط
      final check = 'Below is a transcription of the questions in this image. Compare it with the image character '
          'by character and output the corrected COMPLETE list in the SAME format. Fix ONLY real '
          'transcription errors: missing or changed words, letters, digits or symbols; options attached '
          'to the wrong question; merged or missing questions. Do NOT rephrase or improve anything. '
          'Write nothing but the list.\n\n${formatBlocks(items)}';
      final fixed = parseAny(await ask(c, [part, textPart(check)], temp: 0.0));
      if (fixed.length >= 0.8 * items.length &&
          checkItems(fixed, true).length <= checkItems(items, true).length) {
        items = fixed;
      }
    } catch (_) {}
    return items;
  }

  /// أسئلة كل صورة (والتنبيهات تُضاف إلى [warnings] بنفس الترتيب)
  static Future<List<List<QItem>>> extractQuestions(AiCfg c, List<FileItem> images, bool ar,
      {void Function(int k, int n)? progress, List<String>? warnings}) async {
    final all = <List<QItem>>[];
    for (var k = 0; k < images.length; k++) {
      progress?.call(k + 1, images.length);
      var items = await _extractOnce(c, images[k]);
      if (items.length > 30) items = items.sublist(0, 30);
      final issues = checkItems(items, ar);
      warnings?.add(issues.isEmpty
          ? ''
          : '⚠️ ${issues.join(' | ')}\n${ar ? 'راجع الصورة.' : 'Please review the image.'}');
      if (items.isNotEmpty && items.every((it) => printedNum(it) != null)) {
        items.sort((a, b) => printedNum(a)!.compareTo(printedNum(b)!));
      }
      all.add(items);
    }
    return all;
  }
}
