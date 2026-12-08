import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'l10n.dart';

void toast(BuildContext context, String msg) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
}

Future<void> copyText(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) toast(context, tr(context, 'تم النسخ ✅', 'Copied ✅'));
}

/// يشارك نصًا كملف .txt
Future<void> shareTextFile(BuildContext context, String fileName, String text) async {
  try {
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/$fileName');
    await f.writeAsString(text);
    await Share.shareXFiles([XFile(f.path)]);
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

/// يشارك ملفًا ثنائيًا (مثل PDF)
Future<void> shareBytesFile(
    BuildContext context, String fileName, List<int> bytes) async {
  try {
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/$fileName');
    await f.writeAsBytes(bytes);
    await Share.shareXFiles([XFile(f.path)]);
  } catch (e) {
    if (context.mounted) toast(context, '$e');
  }
}

/// بطاقة بتدرج لوني للعناوين
class GradientCard extends StatelessWidget {
  final Widget child;
  final List<Color>? colors;
  final EdgeInsets padding;
  const GradientCard({
    super.key,
    required this.child,
    this.colors,
    this.padding = const EdgeInsets.all(18),
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: colors ?? [cs.primary, cs.secondary],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: (colors?.first ?? cs.primary).withAlpha(70),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// زر إجراء مربع ملوّن
class ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  const ActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withAlpha(32),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: color,
                child: Icon(icon, color: Colors.white),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ResultBlock {
  final String title;
  final String text;
  const ResultBlock(this.title, this.text);
}

/// شاشة عرض نتيجة نصية (ملخص/برومبت/...) مع نسخ ومشاركة
class ResultScreen extends StatelessWidget {
  final String title;
  final List<ResultBlock> blocks;
  final String fileName;
  final String? hint;
  const ResultScreen({
    super.key,
    required this.title,
    required this.blocks,
    this.fileName = 'result.txt',
    this.hint,
  });

  String get _all => blocks
      .map((b) => b.title.isEmpty ? b.text : '===== ${b.title} =====\n${b.text}')
      .join('\n\n');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (hint != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(hint!, style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  for (final b in blocks)
                    Card(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (b.title.isNotEmpty)
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(b.title,
                                        style: const TextStyle(fontWeight: FontWeight.bold)),
                                  ),
                                  IconButton(
                                    tooltip: tr(context, 'نسخ', 'Copy'),
                                    icon: const Icon(Icons.copy_rounded, size: 20),
                                    onPressed: () => copyText(context, b.text),
                                  ),
                                ],
                              ),
                            SelectableText(b.text, style: const TextStyle(height: 1.7)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => copyText(context, _all),
                      icon: const Icon(Icons.copy_all_rounded),
                      label: Text(tr(context, 'نسخ الكل', 'Copy all')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => shareTextFile(context, fileName, _all),
                      icon: const Icon(Icons.ios_share_rounded),
                      label: Text(tr(context, 'مشاركة', 'Share')),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// شارة التوثيق الزرقاء
class VerifiedBadge extends StatelessWidget {
  final double size;
  const VerifiedBadge({super.key, this.size = 16});

  @override
  Widget build(BuildContext context) =>
      Icon(Icons.verified_rounded, size: size, color: const Color(0xFF1D9BF0));
}

/// اسم مع شارة توثيق اختيارية
class NameWithBadge extends StatelessWidget {
  final String name;
  final bool verified;
  final TextStyle? style;
  const NameWithBadge({super.key, required this.name, required this.verified, this.style});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(name, overflow: TextOverflow.ellipsis, style: style)),
        if (verified) ...[const SizedBox(width: 4), const VerifiedBadge()],
      ],
    );
  }
}

ImageProvider? avatarProvider({String? b64, String? path, String? asset}) {
  try {
    if (b64 != null && b64.isNotEmpty) return MemoryImage(base64Decode(b64));
    if (path != null && path.isNotEmpty && File(path).existsSync()) return FileImage(File(path));
    if (asset != null && asset.isNotEmpty) return AssetImage(asset);
  } catch (_) {}
  return null;
}

/// يعرض الصورة بملء الشاشة (تكبير/تصغير بالأصابع) — دون أي تغيير للصورة
void showImageViewer(BuildContext context, ImageProvider image, {String? title}) {
  Navigator.of(context).push(PageRouteBuilder(
    opaque: false,
    barrierColor: Colors.black87,
    pageBuilder: (ctx, _, __) => Scaffold(
      backgroundColor: Colors.black87,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text(title ?? ''),
      ),
      body: GestureDetector(
        onTap: () => Navigator.of(ctx).pop(),
        child: Center(
          child: InteractiveViewer(
            minScale: 0.8,
            maxScale: 5,
            child: Image(image: image, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image, color: Colors.white, size: 64)),
          ),
        ),
      ),
    ),
  ));
}

/// صورة دائرية: الضغط عليها يعرض الصورة كاملة ولا يغيّرها
class UserAvatar extends StatelessWidget {
  final double radius;
  final String name;
  final String? b64;
  final String? path;
  final String? asset;
  final bool verified;
  final bool viewOnTap;
  const UserAvatar({
    super.key,
    required this.name,
    this.radius = 22,
    this.b64,
    this.path,
    this.asset,
    this.verified = false,
    this.viewOnTap = true,
  });

  @override
  Widget build(BuildContext context) {
    final provider = avatarProvider(b64: b64, path: path, asset: asset);
    final cs = Theme.of(context).colorScheme;
    final letter = name.trim().isEmpty ? '?' : name.trim().substring(0, 1);
    Widget avatar = CircleAvatar(
      radius: radius,
      backgroundColor: cs.primaryContainer,
      foregroundImage: provider,
      onForegroundImageError: provider == null ? null : (_, __) {},
      child: Text(letter, style: TextStyle(fontSize: radius * 0.8, fontWeight: FontWeight.bold, color: cs.onPrimaryContainer)),
    );
    if (verified) {
      avatar = Stack(
        clipBehavior: Clip.none,
        children: [
          avatar,
          PositionedDirectional(
            end: -2,
            bottom: -2,
            child: Container(
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              child: VerifiedBadge(size: radius * 0.7),
            ),
          ),
        ],
      );
    }
    if (provider != null && viewOnTap) {
      return GestureDetector(
        onTap: () => showImageViewer(context, provider, title: name),
        child: avatar,
      );
    }
    return avatar;
  }
}


/// يفتح رابطًا خارج التطبيق (فيسبوك / إنستغرام / واتساب ...)
Future<void> openLink(BuildContext context, String url) async {
  try {
    final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      toast(context, tr(context, 'تعذر فتح الرابط', 'Could not open the link'));
    }
  } catch (_) {
    if (context.mounted) toast(context, tr(context, 'تعذر فتح الرابط', 'Could not open the link'));
  }
}
