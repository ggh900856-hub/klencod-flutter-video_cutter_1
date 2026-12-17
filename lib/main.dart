import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_flutter_new_video/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_video/return_code.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

const kBg = Color(0xFF0A1128);
const kSurface = Color(0xFF1C2541);
const kAccent = Color(0xFF00B4D8);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();
  runApp(const SplitterApp());
}

// ───────────────────────── App ─────────────────────────

class SplitterApp extends StatelessWidget {
  const SplitterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'مجزئ الفيديو',
      locale: const Locale('ar'),
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: kBg,
        colorScheme: const ColorScheme.dark(primary: kAccent, surface: kSurface),
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const HomePage(),
    );
  }
}

// ───────────────────── Helpers / Models ─────────────────────

class FolderInfo {
  final Directory dir;
  final String name;
  final int count;
  final File? cover;
  final DateTime modified;

  FolderInfo({
    required this.dir,
    required this.name,
    required this.count,
    required this.cover,
    required this.modified,
  });
}

String cleanFolderName(String path) {
  final raw = path.split('/').last;
  final i = raw.lastIndexOf('_');
  return i > 0 ? raw.substring(0, i) : raw;
}

/// ينضّف اسم المجلد من الرموز اللي بتبوّظ المسار
String sanitizeName(String input) {
  var s = input.replaceAll(RegExp(r'[\\/:*?"<>|%]'), '');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  s = s.replaceAll(RegExp(r'^\.+'), '');
  return s;
}

bool isArabicText(String s) => RegExp(r'[\u0600-\u06FF]').hasMatch(s);

String formatSize(int bytes) {
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(1)} MB';
}

Future<Directory> watermarkDir() async {
  final base = await getApplicationDocumentsDirectory();
  final d = Directory('${base.path}/watermark');
  if (!await d.exists()) await d.create(recursive: true);
  return d;
}

/// يحوّل النص (عربي أو إنجليزي) لصورة PNG شفافة عشان تتركب على الفيديو
Future<String> renderTextWatermark(String text, Color color, bool bold) async {
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: 96,
        fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        shadows: const [Shadow(color: Colors.black87, blurRadius: 8, offset: Offset(3, 3))],
      ),
    ),
    textDirection: isArabicText(text) ? TextDirection.rtl : TextDirection.ltr,
    textAlign: TextAlign.center,
  )..layout();

  const pad = 20.0;
  final w = (tp.width + pad * 2).ceil();
  final h = (tp.height + pad * 2).ceil();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  tp.paint(canvas, const Offset(pad, pad));
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();

  final dir = await watermarkDir();
  final path = '${dir.path}/wm_text_${DateTime.now().millisecondsSinceEpoch}.png';
  await File(path).writeAsBytes(data!.buffer.asUint8List());
  return path;
}

// ───────────────────── Watermark settings ─────────────────────

class WatermarkSettings {
  bool enabled;
  String type; // 'text' أو 'image'
  String text;
  int colorValue;
  bool bold;
  String imagePath;
  String textPngPath;
  double sizePct; // نسبة عرض العلامة من عرض الفيديو
  double opacity;
  String position; // tl / tr / bl / br / c

  WatermarkSettings({
    this.enabled = false,
    this.type = 'text',
    this.text = '',
    this.colorValue = 0xFFFFFFFF,
    this.bold = true,
    this.imagePath = '',
    this.textPngPath = '',
    this.sizePct = 0.25,
    this.opacity = 0.85,
    this.position = 'br',
  });

  static Future<WatermarkSettings> load() async {
    final p = await SharedPreferences.getInstance();
    return WatermarkSettings(
      enabled: p.getBool('wm_enabled') ?? false,
      type: p.getString('wm_type') ?? 'text',
      text: p.getString('wm_text') ?? '',
      colorValue: p.getInt('wm_color') ?? 0xFFFFFFFF,
      bold: p.getBool('wm_bold') ?? true,
      imagePath: p.getString('wm_image') ?? '',
      textPngPath: p.getString('wm_text_png') ?? '',
      sizePct: p.getDouble('wm_size') ?? 0.25,
      opacity: p.getDouble('wm_opacity') ?? 0.85,
      position: p.getString('wm_pos') ?? 'br',
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('wm_enabled', enabled);
    await p.setString('wm_type', type);
    await p.setString('wm_text', text);
    await p.setInt('wm_color', colorValue);
    await p.setBool('wm_bold', bold);
    await p.setString('wm_image', imagePath);
    await p.setString('wm_text_png', textPngPath);
    await p.setDouble('wm_size', sizePct);
    await p.setDouble('wm_opacity', opacity);
    await p.setString('wm_pos', position);
  }

  String get overlayPath => type == 'text' ? textPngPath : imagePath;

  bool get configured => overlayPath.isNotEmpty && File(overlayPath).existsSync();

  String get summary {
    if (!configured) return 'لم يتم إعدادها بعد';
    final what = type == 'text' ? 'نص: $text' : 'صورة';
    return '${enabled ? 'مفعّلة' : 'متوقفة'} • $what';
  }
}

const Map<String, String> kPositions = {
  'tl': 'أعلى اليسار',
  'tr': 'أعلى اليمين',
  'bl': 'أسفل اليسار',
  'br': 'أسفل اليمين',
  'c': 'المنتصف',
};

/// طبقة العلامة المائية (للمعاينة فقط)
class WatermarkLayer extends StatelessWidget {
  final WatermarkSettings s;
  final double boxWidth;
  final bool live;
  const WatermarkLayer({super.key, required this.s, required this.boxWidth, this.live = false});

  Alignment _align() {
    switch (s.position) {
      case 'tl':
        return Alignment.topLeft;
      case 'tr':
        return Alignment.topRight;
      case 'bl':
        return Alignment.bottomLeft;
      case 'br':
        return Alignment.bottomRight;
      default:
        return Alignment.center;
    }
  }

  @override
  Widget build(BuildContext context) {
    final wmW = boxWidth * s.sizePct;
    final m = boxWidth * 0.03;
    Widget child;

    if (live && s.type == 'text') {
      final t = s.text.isEmpty ? 'علامتك' : s.text;
      child = SizedBox(
        width: wmW,
        child: FittedBox(
          fit: BoxFit.contain,
          child: Text(
            t,
            textDirection: isArabicText(t) ? TextDirection.rtl : TextDirection.ltr,
            style: TextStyle(
              color: Color(s.colorValue),
              fontSize: 96,
              fontWeight: s.bold ? FontWeight.bold : FontWeight.normal,
              shadows: const [Shadow(color: Colors.black87, blurRadius: 8, offset: Offset(3, 3))],
            ),
          ),
        ),
      );
    } else {
      final path = s.overlayPath;
      if (path.isEmpty || !File(path).existsSync()) {
        child = SizedBox(
          width: wmW,
          child: const AspectRatio(
            aspectRatio: 2,
            child: Icon(Icons.image_outlined, color: Colors.white54),
          ),
        );
      } else {
        child = Image.file(File(path), width: wmW, fit: BoxFit.contain);
      }
    }

    return Positioned.fill(
      child: IgnorePointer(
        child: Align(
          alignment: _align(),
          child: Padding(
            padding: EdgeInsets.all(m),
            child: Opacity(opacity: s.opacity, child: child),
          ),
        ),
      ),
    );
  }
}

// ───────────────────── Thumbnails ─────────────────────

/// يولّد صور مصغرة للمقاطع عن طريق FFmpeg ويخزنها في مجلد .thumbs
class ThumbService {
  static final Map<String, Future<File?>> _cache = {};
  static Future<void> _queue = Future.value();

  static File thumbFileFor(File video) {
    final name = video.path.split('/').last.replaceAll('.mp4', '.jpg');
    return File('${video.parent.path}/.thumbs/$name');
  }

  static Future<File?> get(File video) {
    return _cache.putIfAbsent(video.path, () => _generate(video));
  }

  static void forget(File video) {
    _cache.remove(video.path);
    try {
      final t = thumbFileFor(video);
      if (t.existsSync()) t.deleteSync();
    } catch (_) {}
  }

  static Future<File?> _generate(File video) {
    final completer = Completer<File?>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await _run(video));
      } catch (_) {
        completer.complete(null);
      }
    });
    return completer.future;
  }

  static Future<File?> _run(File video) async {
    final out = thumbFileFor(video);
    final dir = out.parent;
    if (!await dir.exists()) await dir.create(recursive: true);
    if (await out.exists() && await out.length() > 0) return out;

    for (final ss in ['0.5', '0']) {
      final session = await FFmpegKit.execute(
        '-y -ss $ss -i "${video.path}" -frames:v 1 -vf scale=360:-2 -q:v 4 "${out.path}"',
      );
      final code = await session.getReturnCode();
      if (ReturnCode.isSuccess(code) && await out.exists() && await out.length() > 0) {
        return out;
      }
    }
    return null;
  }
}

class VideoThumb extends StatelessWidget {
  final File video;
  const VideoThumb({super.key, required this.video});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: ThumbService.get(video),
      builder: (context, snap) {
        final f = snap.data;
        if (f != null) {
          return Image.file(f, fit: BoxFit.cover, gaplessPlayback: true);
        }
        return Container(
          color: Colors.black26,
          child: Center(
            child: snap.connectionState == ConnectionState.done
                ? const Icon(Icons.movie, color: Colors.white24, size: 32)
                : const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: kAccent),
                  ),
          ),
        );
      },
    );
  }
}

// ───────────────────────── Home ─────────────────────────

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _picker = ImagePicker();
  List<FolderInfo> _folders = [];
  WatermarkSettings _wm = WatermarkSettings();

  @override
  void initState() {
    super.initState();
    _initForegroundTask();
    _requestNotificationPermission();
    _loadSavedFolders();
    _loadWm();
  }

  void _initForegroundTask() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'splitter_background_channel',
        channelName: 'خدمة تجزئة الفيديو',
        channelDescription: 'تضمن استمرار التقسيم في الخلفية على أندرويد 15',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: false,
        allowWakeLock: true,
      ),
    );
  }

  Future<void> _requestNotificationPermission() async {
    final perm = await FlutterForegroundTask.checkNotificationPermission();
    if (perm != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
  }

  Future<void> _loadWm() async {
    final s = await WatermarkSettings.load();
    if (mounted) setState(() => _wm = s);
  }

  Future<void> _loadSavedFolders() async {
    final dir = await getApplicationDocumentsDirectory();
    final root = Directory('${dir.path}/SplitVideos');
    if (!await root.exists()) {
      if (mounted) setState(() => _folders = []);
      return;
    }

    final infos = <FolderInfo>[];
    await for (final e in root.list()) {
      if (e is! Directory) continue;
      final files = e
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.mp4'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      infos.add(FolderInfo(
        dir: e,
        name: cleanFolderName(e.path),
        count: files.length,
        cover: files.isEmpty ? null : files.first,
        modified: e.statSync().modified,
      ));
    }
    infos.sort((a, b) => b.modified.compareTo(a.modified));

    if (!mounted) return;
    setState(() => _folders = infos);
  }

  Future<void> _pickAndCut() async {
    final XFile? video = await _picker.pickVideo(source: ImageSource.gallery);
    if (video == null || !mounted) return;

    final result = await Navigator.push<Directory>(
      context,
      MaterialPageRoute(builder: (_) => CutSetupPage(video: video)),
    );
    await _loadSavedFolders();
    await _loadWm();
    if (result != null && mounted) {
      _showFolderContents(result, cleanFolderName(result.path));
    }
  }

  Future<void> _editWatermark() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const WatermarkPage()));
    _loadWm();
  }

  void _showFolderContents(Directory folder, String title) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => FolderDetailsPage(folder: folder, title: title)),
    ).then((_) => _loadSavedFolders());
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _renameFolder(FolderInfo f) async {
    final ctrl = TextEditingController(text: f.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('تغيير اسم المجلد', style: TextStyle(fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'اسم المجلد',
            focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: kAccent)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kAccent),
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('حفظ', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    final clean = sanitizeName(newName ?? '');
    if (clean.isEmpty || clean == f.name) return;

    final raw = f.dir.path.split('/').last;
    final i = raw.lastIndexOf('_');
    final suffix = i > 0 ? raw.substring(i) : '_${DateTime.now().millisecondsSinceEpoch}';
    final target = '${f.dir.parent.path}/$clean$suffix';
    try {
      await f.dir.rename(target);
    } catch (e) {
      _toast('تعذر تغيير الاسم: $e');
    }
    _loadSavedFolders();
  }

  Future<void> _deleteFolder(FolderInfo f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('حذف المجلد', style: TextStyle(fontSize: 16)),
        content: Text('هتتحذف كل مقاطع "${f.name}" نهائياً. متأكد؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await f.dir.delete(recursive: true);
    } catch (_) {}
    await _loadSavedFolders();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('مجزئ الفيديو الاحترافي'),
        centerTitle: true,
        backgroundColor: kBg,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'العلامة المائية',
            icon: const Icon(Icons.branding_watermark),
            onPressed: _editWatermark,
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: _pickAndCut,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 26),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  gradient: const LinearGradient(colors: [Color(0xFF0077B6), kAccent]),
                ),
                child: const Column(
                  children: [
                    Icon(Icons.content_cut, size: 42, color: Colors.white),
                    SizedBox(height: 8),
                    Text(
                      'اختر فيديو وابدأ التقطيع',
                      style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              color: kSurface,
              margin: EdgeInsets.zero,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: ListTile(
                leading: const Icon(Icons.branding_watermark, color: kAccent),
                title: const Text('العلامة المائية', style: TextStyle(fontSize: 14)),
                subtitle: Text(_wm.summary, style: const TextStyle(fontSize: 12, color: Colors.grey)),
                trailing: const Text('تعديل', style: TextStyle(color: kAccent)),
                onTap: _editWatermark,
              ),
            ),
            const Divider(height: 36, color: Colors.white12),
            const Text(
              'مكتبة المجلدات المحفوظة:',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: kAccent),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _folders.isEmpty
                  ? const Center(
                      child: Text(
                        'المكتبة فارغة، قم بتجزئة فيديو لتظهر ملفاتك هنا.',
                        style: TextStyle(color: Colors.grey, fontSize: 13),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _folders.length,
                      itemBuilder: (context, index) => _buildFolderCard(_folders[index]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFolderCard(FolderInfo f) {
    return Card(
      color: kSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showFolderContents(f.dir, f.name),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 76,
                  height: 76,
                  child: f.cover != null
                      ? VideoThumb(video: f.cover!)
                      : Container(
                          color: Colors.black26,
                          child: const Icon(Icons.folder, color: Colors.amber, size: 32),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.name,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text('${f.count} مقطع', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, color: Colors.white54),
                color: kSurface,
                onSelected: (v) {
                  if (v == 'rename') _renameFolder(f);
                  if (v == 'delete') _deleteFolder(f);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('تغيير الاسم')),
                  PopupMenuItem(value: 'delete', child: Text('حذف المجلد')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────── Watermark page ─────────────────────

class WatermarkPage extends StatefulWidget {
  const WatermarkPage({super.key});

  @override
  State<WatermarkPage> createState() => _WatermarkPageState();
}

class _WatermarkPageState extends State<WatermarkPage> {
  final _picker = ImagePicker();
  final _textCtrl = TextEditingController();
  WatermarkSettings? _s;
  bool _saving = false;

  static const _colors = [
    0xFFFFFFFF,
    0xFF000000,
    0xFFFFEB3B,
    0xFFFF5252,
    0xFF00B4D8,
    0xFF69F0AE,
    0xFFFF80AB,
    0xFFFFA726,
  ];

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final s = await WatermarkSettings.load();
    _textCtrl.text = s.text;
    if (mounted) setState(() => _s = s);
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _pickImage() async {
    final x = await _picker.pickImage(source: ImageSource.gallery);
    if (x == null) return;
    final dir = await watermarkDir();
    final ext = x.path.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
    final dest = '${dir.path}/wm_logo_${DateTime.now().millisecondsSinceEpoch}.$ext';
    await File(x.path).copy(dest);
    if (!mounted) return;
    setState(() => _s!.imagePath = dest);
  }

  Future<void> _save() async {
    final s = _s!;
    s.text = _textCtrl.text.trim();

    if (s.type == 'text') {
      if (s.text.isEmpty) {
        _toast('اكتب نص العلامة المائية');
        return;
      }
    } else {
      if (s.imagePath.isEmpty || !File(s.imagePath).existsSync()) {
        _toast('اختار صورة العلامة المائية');
        return;
      }
    }

    setState(() => _saving = true);
    try {
      if (s.type == 'text') {
        s.textPngPath = await renderTextWatermark(s.text, Color(s.colorValue), s.bold);
      }
      await s.save();

      // تنظيف الملفات القديمة
      final dir = await watermarkDir();
      for (final e in dir.listSync()) {
        if (e is File && e.path != s.imagePath && e.path != s.textPngPath) {
          try {
            e.deleteSync();
          } catch (_) {}
        }
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _toast('حدث خطأ أثناء الحفظ: $e');
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: const Text('العلامة المائية'), backgroundColor: kBg),
      body: s == null
          ? const Center(child: CircularProgressIndicator(color: kAccent))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _buildPreview(s),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  activeColor: kAccent,
                  title: const Text('تفعيل العلامة المائية'),
                  subtitle: const Text(
                    'هتتحط تلقائياً على كل جزء بعد التقطيع',
                    style: TextStyle(fontSize: 11, color: Colors.white38),
                  ),
                  value: s.enabled,
                  onChanged: (v) => setState(() => s.enabled = v),
                ),
                const Divider(color: Colors.white12),
                _title('نوع العلامة'),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('كتابة'),
                      selected: s.type == 'text',
                      selectedColor: kAccent,
                      onSelected: (_) => setState(() => s.type = 'text'),
                    ),
                    ChoiceChip(
                      label: const Text('صورة / لوجو'),
                      selected: s.type == 'image',
                      selectedColor: kAccent,
                      onSelected: (_) => setState(() => s.type = 'image'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (s.type == 'text') ...[
                  _title('النص'),
                  TextField(
                    controller: _textCtrl,
                    onChanged: (v) => setState(() => s.text = v),
                    decoration: const InputDecoration(
                      hintText: 'مثال: @اسمك أو اسم قناتك',
                      focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: kAccent)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _title('لون النص'),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: _colors
                        .map((c) => GestureDetector(
                              onTap: () => setState(() => s.colorValue = c),
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: Color(c),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: s.colorValue == c ? kAccent : Colors.white24,
                                    width: s.colorValue == c ? 3 : 1,
                                  ),
                                ),
                              ),
                            ))
                        .toList(),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: kAccent,
                    title: const Text('خط عريض'),
                    value: s.bold,
                    onChanged: (v) => setState(() => s.bold = v),
                  ),
                ] else ...[
                  _title('الصورة'),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: const BorderSide(color: kAccent),
                    ),
                    onPressed: _pickImage,
                    icon: const Icon(Icons.image, color: kAccent),
                    label: Text(s.imagePath.isEmpty ? 'اختيار صورة من المعرض' : 'تغيير الصورة'),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'الأفضل صورة PNG بخلفية شفافة.',
                    style: TextStyle(fontSize: 11, color: Colors.white38),
                  ),
                ],
                const SizedBox(height: 16),
                _title('الحجم: ${(s.sizePct * 100).round()}% من عرض الفيديو'),
                Slider(
                  min: 0.05,
                  max: 0.5,
                  value: s.sizePct,
                  activeColor: kAccent,
                  onChanged: (v) => setState(() => s.sizePct = v),
                ),
                _title('الشفافية: ${(s.opacity * 100).round()}%'),
                Slider(
                  min: 0.2,
                  max: 1.0,
                  value: s.opacity,
                  activeColor: kAccent,
                  onChanged: (v) => setState(() => s.opacity = v),
                ),
                _title('المكان'),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: kPositions.entries
                      .map((e) => ChoiceChip(
                            label: Text(e.value),
                            selected: s.position == e.key,
                            selectedColor: kAccent,
                            onSelected: (_) => setState(() => s.position = e.key),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 90),
              ],
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: kAccent,
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: (_s == null || _saving) ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.check, color: Colors.white),
            label: const Text(
              'حفظ العلامة المائية',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            ),
          ),
        ),
      ),
    );
  }

  Widget _title(String t) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(t, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: kAccent)),
    );
  }

  Widget _buildPreview(WatermarkSettings s) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: LayoutBuilder(
          builder: (context, cons) {
            return Stack(
              children: [
                Positioned.fill(
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF355C7D), Color(0xFF6C5B7B), Color(0xFFC06C84)],
                      ),
                    ),
                    child: const Center(
                      child: Icon(Icons.play_circle_outline, size: 54, color: Colors.white24),
                    ),
                  ),
                ),
                WatermarkLayer(s: s, boxWidth: cons.maxWidth, live: true),
              ],
            );
          },
        ),
      ),
    );
  }
}

// ───────────────────── Cut setup + processing ─────────────────────

class CutSetupPage extends StatefulWidget {
  final XFile video;
  const CutSetupPage({super.key, required this.video});

  @override
  State<CutSetupPage> createState() => _CutSetupPageState();
}

class _CutSetupPageState extends State<CutSetupPage> {
  late VideoPlayerController _c;
  bool _ready = false;
  bool _failed = false;

  WatermarkSettings _wm = WatermarkSettings();
  bool _wmConfigured = false;
  bool _useWm = false;

  double _sat = 1.0;
  double _con = 1.0;
  double _bri = 0.0;

  final _nameCtrl = TextEditingController();
  final _customCtrl = TextEditingController();
  int _preset = 30; // 15 / 30 / 60 أو 0 = مخصص
  bool _highQuality = true;
  String _resPreset = '1080'; // orig / 1080 / 720

  bool _busy = false;
  bool _cancelled = false;
  double _progress = 0;
  String _status = '';
  String? _errorLog;
  int _lastPct = -1;

  List<String> _encList = [];
  String _encId = 'mpeg4';

  bool get _colorChanged => (_sat - 1).abs() > 0.005 || (_con - 1).abs() > 0.005 || _bri.abs() > 0.005;
  bool get _wmActive => _useWm && _wmConfigured;
  bool get _reencode => _wmActive || _colorChanged;

  @override
  void initState() {
    super.initState();
    final n = widget.video.name;
    _nameCtrl.text = n.contains('.') ? n.substring(0, n.lastIndexOf('.')) : n;

    _c = VideoPlayerController.file(File(widget.video.path));
    _c.initialize().then((_) {
      if (!mounted) return;
      _c.setLooping(true);
      setState(() => _ready = true);
    }).catchError((_) {
      if (mounted) setState(() => _failed = true);
    });
    _c.addListener(() {
      if (mounted) setState(() {});
    });
    _loadWm();
  }

  @override
  void dispose() {
    _c.dispose();
    _nameCtrl.dispose();
    _customCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadWm() async {
    final s = await WatermarkSettings.load();
    if (!mounted) return;
    setState(() {
      _wm = s;
      _wmConfigured = s.configured;
      _useWm = s.enabled && s.configured;
    });
  }

  Future<void> _editWm() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const WatermarkPage()));
    _loadWm();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  int _seconds() {
    if (_preset > 0) return _preset;
    return int.tryParse(_customCtrl.text.trim()) ?? 0;
  }

  List<double> _colorMatrix() {
    const lr = 0.2126, lg = 0.7152, lb = 0.0722;
    final s = _sat;
    final c = _con;
    final off = 127.5 * (1 - c) + 255 * _bri;
    final sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
    return [
      c * (sr + s), c * sg, c * sb, 0, off,
      c * sr, c * (sg + s), c * sb, 0, off,
      c * sr, c * sg, c * (sb + s), 0, off,
      0, 0, 0, 1, 0,
    ];
  }

  // ───── الترميز ─────

  Future<bool> _exec(String cmd) async {
    final c = Completer<bool>();
    await FFmpegKit.executeAsync(cmd, (session) async {
      final code = await session.getReturnCode();
      c.complete(ReturnCode.isSuccess(code));
    });
    return c.future;
  }

  /// يجرب المُرمِّزات المتاحة بالترتيب: هاردوير (الأسرع) ثم x264 ثم mpeg4
  Future<void> _detectEncoders() async {
    if (_encList.isNotEmpty) return;
    final tests = <List<String>>[
      ['mc', '-c:v h264_mediacodec -b:v 4000k -pix_fmt yuv420p'],
      ['x264', '-c:v libx264 -preset ultrafast -pix_fmt yuv420p'],
      ['mpeg4', '-c:v mpeg4 -q:v 4 -pix_fmt yuv420p'],
    ];
    for (final t in tests) {
      final ok = await _exec('-y -f lavfi -i color=c=black:s=640x360:r=30:d=0.4 ${t[1]} -f null -');
      if (ok) _encList.add(t[0]);
    }
    if (_encList.isEmpty) _encList.add('mpeg4');
  }

  String _encArgs(int outW, int outH) {
    final hi = _highQuality;
    switch (_encId) {
      case 'mc':
        final mbps = (outW * outH / (1920 * 1080) * (hi ? 12.0 : 6.0)).clamp(2.0, 30.0).toDouble();
        final kbps = (mbps * 1000).round();
        return '-c:v h264_mediacodec -b:v ${kbps}k -g 30 -pix_fmt yuv420p';
      case 'x264':
        return '-c:v libx264 -preset superfast -crf ${hi ? 20 : 25} -pix_fmt yuv420p';
      default:
        return '-c:v mpeg4 -q:v ${hi ? 3 : 6} -g 30 -pix_fmt yuv420p';
    }
  }

  String _xy(String pos, int m) {
    switch (pos) {
      case 'tl':
        return 'x=$m:y=$m';
      case 'tr':
        return 'x=W-w-$m:y=$m';
      case 'bl':
        return 'x=$m:y=H-h-$m';
      case 'br':
        return 'x=W-w-$m:y=H-h-$m';
      default:
        return 'x=(W-w)/2:y=(H-h)/2';
    }
  }

  /// تعديل الألوان بفلتر lutyuv (موجود في أي نسخة FFmpeg)
  String _colorFilter() {
    if (!_colorChanged) return '';
    final s = _sat.toStringAsFixed(3);
    final c = _con.toStringAsFixed(3);
    final b = (_bri * 255).toStringAsFixed(1);
    return "lutyuv=y='clip((val-128)*$c+128+($b),16,235)'"
        ":u='clip((val-128)*$s+128,16,240)'"
        ":v='clip((val-128)*$s+128,16,240)'";
  }

  String _buildCopyCmd(String input, String pattern, int seconds) {
    return '-y -i "$input" -c copy -map 0 -f segment -segment_time $seconds '
        '-reset_timestamps 1 "$pattern"';
  }

  String _buildReencodeCmd(String input, String pattern, int seconds) {
    final srcW = _c.value.size.width;
    final srcH = _c.value.size.height;
    var outW = srcW.round();
    var outH = srcH.round();
    final target = _resPreset == '720' ? 720 : (_resPreset == '1080' ? 1080 : 0);
    final shortSide = min(srcW, srcH);

    // التصغير الأول (قبل الألوان والعلامة) عشان السرعة
    final chain = <String>['format=yuv420p'];
    if (target > 0 && shortSide > target) {
      if (srcH > srcW) {
        chain.add('scale=$target:-2');
        outW = target;
        outH = ((srcH * target / srcW) / 2).round() * 2;
      } else {
        chain.add('scale=-2:$target');
        outH = target;
        outW = ((srcW * target / srcH) / 2).round() * 2;
      }
    }
    final colorF = _colorFilter();
    if (colorF.isNotEmpty) chain.add(colorF);
    final base = chain.join(',');

    String fc;
    String wmInput = '';
    if (_wmActive) {
      final wmW = max(16, ((outW * _wm.sizePct) / 2).round() * 2);
      final m = (outW * 0.03).round();
      final op = _wm.opacity.toStringAsFixed(2);
      final xy = _xy(_wm.position, m);
      fc = '[0:v]$base[b];'
          '[1:v]format=rgba,scale=$wmW:-1,colorchannelmixer=aa=$op[wm];'
          '[b][wm]overlay=$xy,format=yuv420p[v]';
      wmInput = ' -i "${_wm.overlayPath}"';
    } else {
      fc = '[0:v]$base[v]';
    }

    return '-y -i "$input"$wmInput -filter_complex "$fc" -map "[v]" -map 0:a? '
        '${_encArgs(outW, outH)} -c:a aac -b:a 192k '
        '-f segment -segment_time $seconds -reset_timestamps 1 '
        '-force_key_frames "expr:gte(t,n_forced*$seconds)" "$pattern"';
  }

  /// تشغيل أمر التقطيع مع تحديث التقدم (في الشاشة وفي الإشعار)
  Future<bool> _runCut(String cmd, int totalMs) async {
    final c = Completer<bool>();
    _lastPct = -1;
    await FFmpegKit.executeAsync(
      cmd,
      (session) async {
        final code = await session.getReturnCode();
        final ok = ReturnCode.isSuccess(code);
        if (!ok && !_cancelled) {
          final logs = await session.getAllLogsAsString() ?? '';
          _errorLog = logs.length > 2500 ? logs.substring(logs.length - 2500) : logs;
        }
        c.complete(ok);
      },
      null,
      (stats) {
        if (totalMs <= 0 || !mounted) return;
        final p = (stats.getTime() / totalMs).clamp(0.0, 1.0).toDouble();
        final pct = (p * 100).floor();
        setState(() {
          _progress = p;
          _status = 'جاري التقطيع… $pct%';
        });
        if (pct != _lastPct) {
          _lastPct = pct;
          FlutterForegroundTask.updateService(notificationText: 'التقدم: $pct%');
        }
      },
    );
    return c.future;
  }

  void _clearFolder(Directory d) {
    try {
      for (final e in d.listSync()) {
        e.deleteSync(recursive: true);
      }
    } catch (_) {}
  }

  /// يطلب مرة واحدة استثناء التطبيق من توفير البطارية (مهم عشان يكمل في الخلفية)
  Future<void> _askBattery() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (p.getBool('battery_asked') ?? false) return;
      if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
        await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      }
      await p.setBool('battery_asked', true);
    } catch (_) {}
  }

  Future<void> _start() async {
    final seconds = _seconds();
    if (seconds <= 0) {
      _toast('اختار مدة صحيحة أكبر من صفر');
      return;
    }
    final name = sanitizeName(_nameCtrl.text);
    final folderBase = name.isEmpty ? 'video' : name;

    await _c.pause();
    final totalMs = _c.value.duration.inMilliseconds;

    setState(() {
      _busy = true;
      _cancelled = false;
      _progress = 0;
      _status = 'جاري التجهيز…';
      _errorLog = null;
    });

    if (_reencode) await _askBattery();

    await FlutterForegroundTask.startService(
      notificationTitle: 'جاري تجزئة الفيديو الآن',
      notificationText: 'يرجى الانتظار، المعالجة مستمرة في الخلفية...',
    );

    Directory? folder;
    var ok = false;
    try {
      final appDir = await getApplicationDocumentsDirectory();
      folder = Directory('${appDir.path}/SplitVideos/${folderBase}_${DateTime.now().millisecondsSinceEpoch}');
      await folder.create(recursive: true);
      final pattern = '${folder.path}/part_%03d.mp4';

      if (_reencode) {
        if (mounted) setState(() => _status = 'تجهيز المُرمِّز…');
        await _detectEncoders();
        for (final id in _encList) {
          if (_cancelled) break;
          _encId = id;
          _clearFolder(folder);
          if (mounted) {
            setState(() {
              _progress = 0;
              _status = 'جاري التقطيع…';
            });
          }
          ok = await _runCut(_buildReencodeCmd(widget.video.path, pattern, seconds), totalMs);
          if (ok) break;
        }
      } else {
        if (mounted) setState(() => _status = 'جاري التقطيع…');
        ok = await _runCut(_buildCopyCmd(widget.video.path, pattern, seconds), totalMs);
      }
    } catch (e) {
      _errorLog = '$e';
    } finally {
      await FlutterForegroundTask.stopService();
    }

    if (ok && folder != null) {
      if (mounted) Navigator.pop(context, folder);
      return;
    }

    try {
      await folder?.delete(recursive: true);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = _cancelled ? 'تم الإلغاء' : 'فشلت عملية التقطيع';
    });
  }

  void _cancel() {
    _cancelled = true;
    FFmpegKit.cancel();
  }

  void _showErrorDetails() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('تفاصيل الخطأ', style: TextStyle(fontSize: 16)),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              _errorLog ?? '',
              textDirection: TextDirection.ltr,
              style: const TextStyle(fontSize: 10),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _errorLog ?? ''));
              Navigator.pop(ctx);
              _toast('تم نسخ التفاصيل');
            },
            child: const Text('نسخ', style: TextStyle(color: kAccent)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إغلاق', style: TextStyle(color: Colors.grey)),
          ),
        ],
      ),
    );
  }

  // ───── الواجهة ─────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('إعداد التقطيع'), backgroundColor: kBg),
        body: _failed
            ? const Center(child: Text('تعذر فتح الفيديو', style: TextStyle(color: Colors.grey)))
            : !_ready
                ? const Center(child: CircularProgressIndicator(color: kAccent))
                : Column(
                    children: [
                      if (_busy || _status.isNotEmpty) _buildStatusCard(),
                      Expanded(
                        child: IgnorePointer(
                          ignoring: _busy,
                          child: Opacity(
                            opacity: _busy ? 0.4 : 1,
                            child: ListView(
                              padding: const EdgeInsets.all(16),
                              children: [
                                _buildPreview(),
                                _buildPlayControls(),
                                const SizedBox(height: 14),
                                _title('اسم المجلد'),
                                TextField(
                                  controller: _nameCtrl,
                                  decoration: InputDecoration(
                                    hintText: 'اكتب اسم المجلد اللي هيتحفظ فيه التقطيع',
                                    suffixIcon: IconButton(
                                      icon: const Icon(Icons.clear, size: 18),
                                      onPressed: () => _nameCtrl.clear(),
                                    ),
                                    focusedBorder: const UnderlineInputBorder(
                                      borderSide: BorderSide(color: kAccent),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 18),
                                _title('مدة كل جزء'),
                                Wrap(
                                  spacing: 8,
                                  children: [15, 30, 60, 0]
                                      .map((v) => ChoiceChip(
                                            label: Text(v == 0 ? 'مخصص' : '$v ثانية'),
                                            selected: _preset == v,
                                            selectedColor: kAccent,
                                            onSelected: (_) => setState(() => _preset = v),
                                          ))
                                      .toList(),
                                ),
                                if (_preset == 0)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: TextField(
                                      controller: _customCtrl,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        hintText: 'عدد الثواني (مثال: 45)',
                                        focusedBorder: UnderlineInputBorder(
                                          borderSide: BorderSide(color: kAccent),
                                        ),
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: 18),
                                _buildColorSection(),
                                const SizedBox(height: 18),
                                _buildWmSection(),
                                if (_reencode) ...[
                                  const SizedBox(height: 18),
                                  _title('دقة الإخراج (أقل = أسرع)'),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      ['orig', 'الأصلية'],
                                      ['1080', '1080p'],
                                      ['720', '720p (الأسرع)'],
                                    ]
                                        .map((e) => ChoiceChip(
                                              label: Text(e[1]),
                                              selected: _resPreset == e[0],
                                              selectedColor: kAccent,
                                              onSelected: (_) => setState(() => _resPreset = e[0]),
                                            ))
                                        .toList(),
                                  ),
                                  const SizedBox(height: 14),
                                  _title('جودة الإخراج'),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      ChoiceChip(
                                        label: const Text('عالية'),
                                        selected: _highQuality,
                                        selectedColor: kAccent,
                                        onSelected: (_) => setState(() => _highQuality = true),
                                      ),
                                      ChoiceChip(
                                        label: const Text('متوسطة (حجم أصغر)'),
                                        selected: !_highQuality,
                                        selectedColor: kAccent,
                                        onSelected: (_) => setState(() => _highQuality = false),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    'هيتم إعادة معالجة الفيديو عشان العلامة أو الألوان، فالتقطيع هياخد وقت أطول. '
                                    'مع المعالجة بالهاردوير ممكن تتفاوت مدة الأجزاء حوالي ثانية.',
                                    style: TextStyle(fontSize: 11, color: Colors.white38),
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    'عشان يكمّل والشاشة مقفولة: من إعدادات الجهاز > التطبيقات > التطبيق > '
                                    'توفير الطاقة، اختار "بدون قيود"، وفعّل التشغيل التلقائي.',
                                    style: TextStyle(fontSize: 11, color: Colors.white38),
                                  ),
                                ] else ...[
                                  const SizedBox(height: 10),
                                  const Text(
                                    'من غير علامة أو تعديل ألوان، التقطيع سريع جداً (من غير إعادة معالجة).',
                                    style: TextStyle(fontSize: 11, color: Colors.white38),
                                  ),
                                ],
                                const SizedBox(height: 80),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: kAccent,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: (_busy || !_ready) ? null : _start,
              icon: const Icon(Icons.content_cut, color: Colors.white),
              label: const Text(
                'ابدأ التقطيع',
                style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _title(String t) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(t, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: kAccent)),
    );
  }

  Widget _buildStatusCard() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: kSurface, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_status, style: const TextStyle(fontSize: 13)),
          if (_busy) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: _progress > 0 ? _progress : null,
              color: kAccent,
              backgroundColor: Colors.white12,
              minHeight: 6,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _cancel,
                child: const Text('إلغاء', style: TextStyle(color: Colors.redAccent)),
              ),
            ),
          ],
          if (!_busy && _errorLog != null && _errorLog!.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _showErrorDetails,
                icon: const Icon(Icons.bug_report, size: 18, color: Colors.amber),
                label: const Text('تفاصيل الخطأ', style: TextStyle(color: Colors.amber)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPreview() {
    final ar = _c.value.aspectRatio == 0 ? 16 / 9 : _c.value.aspectRatio;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 340),
        child: AspectRatio(
          aspectRatio: ar,
          child: LayoutBuilder(
            builder: (context, cons) {
              return ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ColoredBox(
                        color: Colors.black,
                        child: ColorFiltered(
                          colorFilter: ColorFilter.matrix(_colorMatrix()),
                          child: VideoPlayer(_c),
                        ),
                      ),
                    ),
                    if (_wmActive) WatermarkLayer(s: _wm, boxWidth: cons.maxWidth),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPlayControls() {
    final total = _c.value.duration.inMilliseconds.toDouble();
    final pos = _c.value.position.inMilliseconds.toDouble().clamp(0.0, total <= 0 ? 1.0 : total).toDouble();
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        children: [
          IconButton(
            icon: Icon(_c.value.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled, size: 34),
            color: kAccent,
            onPressed: () => _c.value.isPlaying ? _c.pause() : _c.play(),
          ),
          Expanded(
            child: Slider(
              min: 0,
              max: total <= 0 ? 1 : total,
              value: pos,
              activeColor: kAccent,
              inactiveColor: Colors.white24,
              onChanged: (v) => _c.seekTo(Duration(milliseconds: v.toInt())),
            ),
          ),
        ],
      ),
    );
  }

  Widget _slider(String label, String valueText, double value, double min, double max, void Function(double) onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: const TextStyle(fontSize: 13)),
            const Spacer(),
            Text(valueText, style: const TextStyle(fontSize: 12, color: Colors.white54)),
          ],
        ),
        Slider(
          min: min,
          max: max,
          value: value.clamp(min, max).toDouble(),
          activeColor: kAccent,
          inactiveColor: Colors.white24,
          onChanged: (v) => setState(() => onChanged(v)),
        ),
      ],
    );
  }

  Widget _buildColorSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _title('تعديل الألوان'),
            const Spacer(),
            TextButton(
              onPressed: _colorChanged
                  ? () => setState(() {
                        _sat = 1.0;
                        _con = 1.0;
                        _bri = 0.0;
                      })
                  : null,
              child: const Text('إعادة ضبط'),
            ),
          ],
        ),
        _slider('التشبع', '${(_sat * 100).round()}%', _sat, 0.0, 2.0, (v) => _sat = v),
        _slider('التباين', '${(_con * 100).round()}%', _con, 0.5, 1.5, (v) => _con = v),
        _slider('السطوع', '${(_bri * 100).round()}', _bri, -0.3, 0.3, (v) => _bri = v),
        const Text(
          'المعاينة فوق تقريبية، والنتيجة النهائية تكون قريبة جداً منها.',
          style: TextStyle(fontSize: 11, color: Colors.white38),
        ),
      ],
    );
  }

  Widget _buildWmSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title('العلامة المائية'),
        if (!_wmConfigured)
          const Text(
            'لسه ما جهزتش علامة مائية. اضغط تعديل لإعدادها مرة واحدة.',
            style: TextStyle(fontSize: 12, color: Colors.white54),
          )
        else
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            activeColor: kAccent,
            title: const Text('تطبيق العلامة على كل الأجزاء'),
            subtitle: Text(_wm.summary, style: const TextStyle(fontSize: 11, color: Colors.white38)),
            value: _useWm,
            onChanged: (v) => setState(() => _useWm = v),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _editWm,
            icon: const Icon(Icons.edit, size: 16, color: kAccent),
            label: const Text('تعديل العلامة المائية', style: TextStyle(color: kAccent)),
          ),
        ),
      ],
    );
  }
}

// ───────────────────── Folder details ─────────────────────

class FolderDetailsPage extends StatefulWidget {
  final Directory folder;
  final String title;
  const FolderDetailsPage({super.key, required this.folder, required this.title});

  @override
  State<FolderDetailsPage> createState() => _FolderDetailsPageState();
}

class _FolderDetailsPageState extends State<FolderDetailsPage> {
  List<File> _files = [];
  final Map<String, int> _sizes = {};
  final Set<String> _selected = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _files = _readFiles();
    _selected.addAll(_files.map((f) => f.path));
  }

  List<File> _readFiles() {
    final list = widget.folder
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.mp4'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    _sizes.clear();
    for (final f in list) {
      try {
        _sizes[f.path] = f.lengthSync();
      } catch (_) {}
    }
    return list;
  }

  List<File> get _selectedFiles => _files.where((f) => _selected.contains(f.path)).toList();

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _toggle(String path) {
    setState(() {
      if (!_selected.add(path)) _selected.remove(path);
    });
  }

  void _toggleAll() {
    setState(() {
      if (_selected.length == _files.length) {
        _selected.clear();
      } else {
        _selected.addAll(_files.map((f) => f.path));
      }
    });
  }

  Future<void> _saveSelectedToGallery() async {
    final selected = _selectedFiles;
    if (selected.isEmpty) {
      _snack('يرجى تحديد مقطع واحد على الأقل');
      return;
    }

    setState(() => _busy = true);
    try {
      if (!await Gal.hasAccess(toAlbum: true)) {
        final granted = await Gal.requestAccess(toAlbum: true);
        if (!granted) {
          _snack('لازم توافق على إذن الوصول للمعرض عشان نحفظ المقاطع');
          return;
        }
      }
      for (final f in selected) {
        await Gal.putVideo(f.path, album: 'VideoSplitter');
      }
      _snack('تم حفظ ${selected.length} مقطع في المعرض (ألبوم VideoSplitter)');
    } catch (e) {
      _snack('حدث خطأ أثناء الحفظ: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareSelectedFiles() async {
    final selected = _selectedFiles;
    if (selected.isEmpty) {
      _snack('يرجى تحديد مقطع واحد على الأقل للمشاركة');
      return;
    }
    await Share.shareXFiles(
      selected.map((f) => XFile(f.path)).toList(),
      text: 'المقاطع المقسمة الخاصة بي',
    );
  }

  Future<void> _deleteSelected() async {
    final selected = _selectedFiles;
    if (selected.isEmpty) {
      _snack('يرجى تحديد مقطع واحد على الأقل للحذف');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('حذف المقاطع', style: TextStyle(fontSize: 16)),
        content: Text('هتتحذف ${selected.length} مقطع نهائياً. متأكد؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;

    for (final f in selected) {
      try {
        ThumbService.forget(f);
        await f.delete();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _files = _readFiles();
      _selected.removeWhere((p) => !_files.any((f) => f.path == p));
    });
  }

  void _openPlayer(int index) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => VideoPlayerPage(files: _files, index: index)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allSelected = _files.isNotEmpty && _selected.length == _files.length;
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        backgroundColor: kBg,
        actions: [
          IconButton(
            tooltip: allSelected ? 'إلغاء التحديد' : 'تحديد الكل',
            icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
            onPressed: _files.isEmpty ? null : _toggleAll,
          ),
          IconButton(
            tooltip: 'حذف المحدد',
            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
            onPressed: _files.isEmpty ? null : _deleteSelected,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _files.isEmpty
                ? const Center(child: Text('لا توجد مقاطع', style: TextStyle(color: Colors.grey)))
                : GridView.builder(
                    padding: const EdgeInsets.all(12),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 0.9,
                    ),
                    itemCount: _files.length,
                    itemBuilder: (context, index) => _buildTile(index),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.amber,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _busy ? null : _saveSelectedToGallery,
                    icon: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                          )
                        : const Icon(Icons.save_alt, color: Colors.black),
                    label: const Text(
                      'حفظ بالمعرض',
                      style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kAccent,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _busy ? null : _shareSelectedFiles,
                    icon: const Icon(Icons.share, color: Colors.white),
                    label: const Text(
                      'مشاركة المحدَد',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTile(int index) {
    final file = _files[index];
    final name = file.path.split('/').last;
    final selected = _selected.contains(file.path);

    return GestureDetector(
      onTap: () => _openPlayer(index),
      onLongPress: () => _toggle(file.path),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: kSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? kAccent : Colors.transparent, width: 2),
        ),
        child: Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  VideoThumb(video: file),
                  Container(color: Colors.black26),
                  const Center(
                    child: Icon(Icons.play_circle_fill, size: 46, color: Colors.white70),
                  ),
                  Positioned(
                    top: 2,
                    right: 2,
                    child: Checkbox(
                      value: selected,
                      activeColor: kAccent,
                      side: const BorderSide(color: Colors.white, width: 1.5),
                      onChanged: (_) => _toggle(file.path),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      style: const TextStyle(fontSize: 12),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: TextDirection.ltr,
                    ),
                  ),
                  Text(
                    formatSize(_sizes[file.path] ?? 0),
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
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

// ───────────────────── Advanced player ─────────────────────

class VideoPlayerPage extends StatefulWidget {
  final List<File> files;
  final int index;
  const VideoPlayerPage({super.key, required this.files, required this.index});

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  VideoPlayerController? _c;
  late int _index;
  bool _ready = false;
  bool _error = false;
  bool _showControls = true;
  bool _advancing = false;
  bool _landscape = false;
  double _speed = 1.0;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _index = widget.index;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load(_index));
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _c?.removeListener(_onTick);
    _c?.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  Future<void> _load(int i) async {
    final old = _c;
    old?.removeListener(_onTick);
    if (mounted) {
      setState(() {
        _c = null;
        _ready = false;
        _error = false;
        _index = i;
      });
    }
    await old?.dispose();

    final c = VideoPlayerController.file(widget.files[i]);
    try {
      await c.initialize();
    } catch (_) {
      await c.dispose();
      if (mounted) setState(() => _error = true);
      return;
    }
    if (!mounted) {
      await c.dispose();
      return;
    }
    await c.setPlaybackSpeed(_speed);
    c.addListener(_onTick);
    await c.play();
    setState(() {
      _c = c;
      _ready = true;
    });
    _scheduleHide();
  }

  void _onTick() {
    final c = _c;
    if (c == null || !mounted) return;
    final v = c.value;
    if (v.isInitialized &&
        v.duration > Duration.zero &&
        v.position >= v.duration &&
        !v.isPlaying &&
        _index < widget.files.length - 1 &&
        !_advancing) {
      _advancing = true;
      _load(_index + 1).whenComplete(() => _advancing = false);
      return;
    }
    setState(() {});
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && (_c?.value.isPlaying ?? false)) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _scheduleHide();
  }

  Future<void> _togglePlay() async {
    final c = _c;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      if (c.value.position >= c.value.duration) await c.seekTo(Duration.zero);
      await c.play();
    }
    _scheduleHide();
  }

  Future<void> _seekBy(int seconds) async {
    final c = _c;
    if (c == null) return;
    final target = c.value.position + Duration(seconds: seconds);
    final maxD = c.value.duration;
    await c.seekTo(target < Duration.zero ? Duration.zero : (target > maxD ? maxD : target));
    _scheduleHide();
  }

  void _toggleOrientation() {
    _landscape = !_landscape;
    SystemChrome.setPreferredOrientations(
      _landscape
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : [DeviceOrientation.portraitUp],
    );
    setState(() {});
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final name = widget.files[_index].path.split('/').last;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Positioned.fill(
              child: Center(
                child: _error
                    ? const Text('تعذر تشغيل المقطع', style: TextStyle(color: Colors.white70))
                    : (_ready && c != null)
                        ? AspectRatio(
                            aspectRatio: c.value.aspectRatio == 0 ? 16 / 9 : c.value.aspectRatio,
                            child: VideoPlayer(c),
                          )
                        : const CircularProgressIndicator(color: kAccent),
              ),
            ),
            Positioned.fill(
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _toggleControls,
                      onDoubleTap: () => _seekBy(-10),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _toggleControls,
                      onDoubleTap: () => _seekBy(10),
                    ),
                  ),
                ],
              ),
            ),
            if (_showControls) ...[
              _buildTopBar(name),
              if (_ready && c != null) _buildCenterControls(c),
              if (_ready && c != null) _buildBottomBar(c),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(String name) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black87, Colors.transparent],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: () => Navigator.pop(context),
              ),
              Expanded(
                child: Text(
                  '$name  •  ${_index + 1}/${widget.files.length}',
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              PopupMenuButton<double>(
                tooltip: 'السرعة',
                color: kSurface,
                initialValue: _speed,
                onSelected: (s) async {
                  _speed = s;
                  await _c?.setPlaybackSpeed(s);
                  if (mounted) setState(() {});
                },
                itemBuilder: (_) => [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
                    .map((s) => PopupMenuItem(value: s, child: Text('${s}x')))
                    .toList(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    '${_speed}x',
                    style: const TextStyle(color: kAccent, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              IconButton(
                icon: Icon(
                  _landscape ? Icons.stay_current_portrait : Icons.screen_rotation,
                  color: Colors.white,
                ),
                onPressed: _toggleOrientation,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCenterControls(VideoPlayerController c) {
    final hasPrev = _index > 0;
    final hasNext = _index < widget.files.length - 1;
    return Positioned.fill(
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              iconSize: 36,
              icon: Icon(Icons.skip_previous, color: hasPrev ? Colors.white : Colors.white24),
              onPressed: hasPrev ? () => _load(_index - 1) : null,
            ),
            IconButton(
              iconSize: 36,
              icon: const Icon(Icons.replay_10, color: Colors.white),
              onPressed: () => _seekBy(-10),
            ),
            IconButton(
              iconSize: 68,
              icon: Icon(
                c.value.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
                color: Colors.white,
              ),
              onPressed: _togglePlay,
            ),
            IconButton(
              iconSize: 36,
              icon: const Icon(Icons.forward_10, color: Colors.white),
              onPressed: () => _seekBy(10),
            ),
            IconButton(
              iconSize: 36,
              icon: Icon(Icons.skip_next, color: hasNext ? Colors.white : Colors.white24),
              onPressed: hasNext ? () => _load(_index + 1) : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar(VideoPlayerController c) {
    final total = c.value.duration.inMilliseconds.toDouble();
    final pos = c.value.position.inMilliseconds.toDouble().clamp(0.0, total <= 0 ? 1.0 : total).toDouble();

    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Colors.black87, Colors.transparent],
          ),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(
              children: [
                Text(_fmt(c.value.position), style: const TextStyle(color: Colors.white, fontSize: 12)),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      activeTrackColor: kAccent,
                      inactiveTrackColor: Colors.white24,
                      thumbColor: kAccent,
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                    ),
                    child: Slider(
                      min: 0,
                      max: total <= 0 ? 1 : total,
                      value: pos,
                      onChangeStart: (_) => _hideTimer?.cancel(),
                      onChanged: (v) => c.seekTo(Duration(milliseconds: v.toInt())),
                      onChangeEnd: (_) => _scheduleHide(),
                    ),
                  ),
                ),
                Text(_fmt(c.value.duration), style: const TextStyle(color: Colors.white, fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}