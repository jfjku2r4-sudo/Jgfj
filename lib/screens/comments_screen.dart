import 'dart:async';
import 'package:flutter/material.dart';
import '../l10n.dart';
import '../services/local_db.dart';
import '../services/sync_service.dart';
import '../widgets.dart';

/// التعليقات العامة: يكتب أي مستخدم تعليقًا ويراه الجميع.
class CommentsScreen extends StatefulWidget {
  const CommentsScreen({super.key});

  @override
  State<CommentsScreen> createState() => _CommentsScreenState();
}

class _CommentsScreenState extends State<CommentsScreen> {
  final _ctrl = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  Map<String, dynamic>? _me;
  bool _loading = true;
  bool _sending = false;
  bool _failed = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _init();
    OnlineSyncService.changes.addListener(_onSync);
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _load(silent: true));
  }

  void _onSync() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    OnlineSyncService.changes.removeListener(_onSync);
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    _me = await LocalDB.instance.getCurrentUser();
    OnlineSyncService.refreshVerified(force: true);
    await _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final list = await OnlineSyncService.fetchComments();
      if (!mounted) return;
      setState(() {
        _items = list;
        _failed = false;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending || _me == null) return;
    setState(() => _sending = true);
    try {
      await OnlineSyncService.postComment(
        code: (_me!['unique_code'] ?? '').toString(),
        name: (_me!['name'] ?? '').toString(),
        text: text.length > 600 ? text.substring(0, 600) : text,
      );
      _ctrl.clear();
      await _load(silent: true);
    } catch (_) {
      if (mounted) {
        toast(context, tr(context, 'تعذر إرسال التعليق. تأكد من الإنترنت.', 'Could not post. Check your connection.'));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _when(String iso) {
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}  ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(context, 'التعليقات', 'Comments')),
        actions: [
          IconButton(onPressed: () => _load(), icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: Column(
        children: [
          if (!OnlineSyncService.isConfigured)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(tr(context, 'الأونلاين غير مفعّل في هذه النسخة.', 'Online mode is not enabled in this build.')),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: () => _load(silent: true),
                    child: _items.isEmpty
                        ? ListView(
                            children: [
                              const SizedBox(height: 120),
                              Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    _failed
                                        ? tr(context, 'تعذر تحميل التعليقات. اسحب للتحديث.', 'Could not load comments. Pull to refresh.')
                                        : tr(context, 'لا توجد تعليقات بعد. كن أول من يكتب 👋', 'No comments yet. Be the first 👋'),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: Colors.grey),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.all(12),
                            itemCount: _items.length,
                            itemBuilder: (_, i) {
                              final c = _items[i];
                              final code = (c['code'] ?? '').toString();
                              final name = (c['name'] ?? '').toString();
                              final text = (c['text'] ?? '').toString();
                              final isMe = code == (_me?['unique_code'] ?? '');
                              final verified = OnlineSyncService.isVerified(code);
                              return Card(
                                color: verified ? cs.primaryContainer : (isMe ? cs.secondaryContainer : null),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(16),
                                  onLongPress: () => copyText(context, text),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: NameWithBadge(
                                                name: name.isEmpty ? code : name,
                                                verified: verified,
                                                style: const TextStyle(fontWeight: FontWeight.bold),
                                              ),
                                            ),
                                            Text(_when((c['ts'] ?? '').toString()),
                                                style: const TextStyle(fontSize: 11, color: Colors.grey)),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        SelectableText(text),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      maxLength: 600,
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: tr(context, 'اكتب تعليقك...', 'Write a comment...'),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                      ),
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
      ),
    );
  }
}
