import 'dart:convert';
import 'package:flutter/material.dart';
import '../l10n.dart';
import '../services/local_db.dart';
import '../services/session.dart';
import '../widgets.dart';

// ------------------------------------------------------------------ حفظ النواتج النصية

String encodeBlocks(List<ResultBlock> blocks) =>
    jsonEncode([for (final b in blocks) {'t': b.title, 'x': b.text}]);

List<ResultBlock> decodeBlocks(String body) {
  try {
    final d = jsonDecode(body) as List;
    return [for (final e in d) ResultBlock((e['t'] ?? '').toString(), (e['x'] ?? '').toString())];
  } catch (_) {
    return [ResultBlock('', body)];
  }
}

/// يحفظ ناتجًا نصيًا (ملخص/برومبت/بحث...) تحت أداته، مربوطًا بالمحتوى الحالي
Future<int> saveTextOutput(String tool, String title, List<ResultBlock> blocks) {
  final ss = StudySession.I;
  return LocalDB.instance.saveOutput(
    tool: tool,
    title: title,
    body: encodeBlocks(blocks),
    contentId: ss.contentId,
    contentTitle: ss.contentTitle,
  );
}

/// يحمّل المحتوى المحفوظ المرتبط بناتج قديم ليتمكن المستخدم من المتابعة عليه
Future<void> bindOutputContent(Map<String, dynamic> row, void Function(Map<String, dynamic> content) load) async {
  final cid = row['content_id'];
  if (cid is! int) return;
  if (StudySession.I.contentId == cid && StudySession.I.hasContent) return;
  final c = await LocalDB.instance.getContentById(cid);
  if (c != null) load(c);
}

// ------------------------------------------------------------------ شاشة الأداة (الجديد + القديم)

/// تظهر عند الضغط على زر أداة: زر لإنشاء ناتج جديد، وقائمة بكل النواتج القديمة المحفوظة.
class ToolHubScreen extends StatefulWidget {
  final String tool;
  final String title;
  final IconData icon;
  final Color color;
  final String newLabel;
  final bool needsContent;
  final Future<void> Function() onCreate;
  final Future<void> Function(Map<String, dynamic> row) onOpen;

  const ToolHubScreen({
    super.key,
    required this.tool,
    required this.title,
    required this.icon,
    required this.color,
    required this.newLabel,
    required this.onCreate,
    required this.onOpen,
    this.needsContent = true,
  });

  @override
  State<ToolHubScreen> createState() => _ToolHubScreenState();
}

class _ToolHubScreenState extends State<ToolHubScreen> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    LocalDB.outputsChanged.addListener(_load);
    StudySession.I.addListener(_onSession);
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    LocalDB.outputsChanged.removeListener(_load);
    StudySession.I.removeListener(_onSession);
    super.dispose();
  }

  Future<void> _load() async {
    final r = await LocalDB.instance.getOutputs(widget.tool);
    if (!mounted) return;
    setState(() {
      _rows = r;
      _loading = false;
    });
  }

  Future<void> _create() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onCreate();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  Future<void> _open(Map<String, dynamic> row) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onOpen(row);
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(Map<String, dynamic> row) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(ctx, 'حذف هذا الناتج؟', 'Delete this item?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(ctx, 'إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr(ctx, 'حذف', 'Delete'))),
        ],
      ),
    );
    if (ok == true) await LocalDB.instance.deleteOutput(row['id'] as int);
  }

  String _when(String iso) {
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}  ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final canCreate = !widget.needsContent || StudySession.I.hasContent;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton.icon(
            onPressed: (_busy || !canCreate) ? null : _create,
            style: FilledButton.styleFrom(
              backgroundColor: widget.color,
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            icon: const Icon(Icons.add_rounded),
            label: Text(widget.newLabel, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
          if (!canCreate)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                tr(context, 'لإنشاء ناتج جديد استخرج محتوى أو حمّل محتوى محفوظًا أولًا. ويمكنك فتح القديم أدناه.',
                    'To create a new one, extract or load content first. You can still open old ones below.'),
                style: const TextStyle(color: Colors.grey),
              ),
            ),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
          const SizedBox(height: 16),
          Text(tr(context, '📚 المحفوظات (${_rows.length})', '📚 Saved (${_rows.length})'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          if (_loading)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          else if (_rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                tr(context, 'لا يوجد شيء محفوظ بعد. كل ما تنشئه هنا يُحفظ تلقائيًا ويبقى لك.',
                    'Nothing saved yet. Everything you create here is saved automatically.'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.grey),
              ),
            ),
          for (final r in _rows)
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: widget.color.withAlpha(35),
                  child: Icon(widget.icon, color: widget.color),
                ),
                title: Text(r['title'].toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  [
                    if ((r['content_title'] ?? '').toString().isNotEmpty) r['content_title'].toString(),
                    _when(r['created_at'].toString()),
                  ].join('\n'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                isThreeLine: (r['content_title'] ?? '').toString().isNotEmpty,
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  onPressed: () => _delete(r),
                ),
                onTap: () => _open(r),
              ),
            ),
        ],
      ),
    );
  }
}
