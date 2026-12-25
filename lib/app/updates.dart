import 'dart:async';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

const releases = 'https://github.com/jedzqer/qingxu/releases';

String? newerRelease(String location, String installed) {
  if (location == releases) return null;
  const prefix = '$releases/tag/v';
  if (!location.startsWith(prefix)) throw const FormatException();
  final tag = location.substring(prefix.length);
  final version = Version.parse(tag);
  final current = Version.parse(installed.split('+').first);
  return !version.isPreRelease && version.build.isEmpty && version > current
      ? tag
      : null;
}

Future<String?> fetchRelease(String installed) async {
  final client = HttpClient();
  try {
    final request = await client
        .headUrl(Uri.parse('$releases/latest'))
        .timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 10));
    if (!response.isRedirect) {
      throw const HttpException('Unexpected GitHub response');
    }
    return newerRelease(response.headers.value('location') ?? '', installed);
  } finally {
    client.close(force: true);
  }
}

bool checkDue(int? last, DateTime now) {
  if (last == null) return true;
  final elapsed = now.difference(DateTime.fromMillisecondsSinceEpoch(last));
  return elapsed.isNegative || elapsed >= const Duration(days: 1);
}

class UpdateHost extends StatefulWidget {
  const UpdateHost({
    super.key,
    required this.navigator,
    required this.child,
    this.fetch = fetchRelease,
  });
  final GlobalKey<NavigatorState> navigator;
  final Widget child;
  final Future<String?> Function(String) fetch;
  @override
  State<UpdateHost> createState() => _UpdateHostState();
}

class _UpdateHostState extends State<UpdateHost> {
  late final _prefs = SharedPreferencesAsync();
  final _busy = ValueNotifier(false);
  final _automatic = ValueNotifier<bool?>(null);
  String _installed = '';
  int? _last;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _last = await _prefs.getInt('lastUpdateCheck');
      final enabled = await _prefs.getBool('autoUpdateCheck') ?? true;
      if (!mounted) return;
      _automatic.value = enabled;
      _schedule();
    } catch (_) {
      /* Keep manual checks available if preferences cannot be read. */
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (_automatic.value != true || _busy.value) return;
    final now = DateTime.now();
    final delay = checkDue(_last, now)
        ? Duration.zero
        : DateTime.fromMillisecondsSinceEpoch(_last!)
              .add(const Duration(days: 1))
              .difference(now);
    final due = now.add(delay);
    _timer = Timer(delay, () {
      // Skip a missed timer if the OS suspended the app.
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          DateTime.now().difference(due) < const Duration(minutes: 1)) {
        _check(manual: false);
      } else {
        _timer = Timer(const Duration(days: 1), _schedule);
      }
    });
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _toggle(bool enabled) async {
    final previous = _automatic.value;
    _automatic.value = null;
    _timer?.cancel();
    try {
      await _prefs.setBool('autoUpdateCheck', enabled);
      if (!mounted) return;
      _automatic.value = enabled;
    } catch (_) {
      if (!mounted) return;
      _automatic.value = previous;
      _message('无法保存自动检查设置');
    }
    _schedule();
  }

  Future<void> _check({required bool manual}) async {
    if (_busy.value) return;
    _busy.value = true;
    _timer?.cancel();
    _last = DateTime.now().millisecondsSinceEpoch;
    try {
      try {
        await _prefs.setInt('lastUpdateCheck', _last!);
      } catch (_) {
        /* Use the in-memory timestamp. */
      }
      _installed = (await PackageInfo.fromPlatform()).version.split('+').first;
      if (!mounted || !manual && _automatic.value != true) return;
      final version = await widget.fetch(_installed);
      if (!mounted || !manual && _automatic.value != true) return;
      if (version == null) {
        if (manual) _message('当前已是最新版本（$_installed）');
        return;
      }
      if (manual) {
        _show(version);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('发现轻叙新版本 $version'),
            action: SnackBarAction(
              label: '查看更新',
              onPressed: () => _show(version),
            ),
          ),
        );
      }
    } catch (_) {
      if (manual) _message('检查更新失败，请检查网络后重试');
    } finally {
      if (mounted) {
        _busy.value = false;
        _schedule();
      }
    }
  }

  Future<void> _open(String url) async {
    try {
      if (await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {}
    _message('无法打开 GitHub，请检查默认浏览器');
  }

  void _show(String version) {
    if (!mounted) return;
    showDialog<void>(
      context: widget.navigator.currentState!.overlay!.context,
      builder: (dialog) {
        Widget download(String label, String suffix) => FilledButton(
          onPressed: () {
            Navigator.pop(dialog);
            _open('$releases/download/v$version/Qingxu-$version-$suffix');
          },
          child: Text(label),
        );
        return AlertDialog(
          title: Text('发现新版本 $version'),
          content: Text('当前版本 $_installed。将通过浏览器从 GitHub 下载。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('稍后'),
            ),
            TextButton(
              onPressed: () => _open('$releases/tag/v$version'),
              child: const Text('发布说明'),
            ),
            if (Platform.isWindows) ...[
              download('便携版', 'Windows-x64-Portable.zip'),
              download('安装版', 'Windows-x64-Setup.exe'),
            ] else
              download('下载 APK', 'Android.apk'),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _busy.dispose();
    _automatic.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class UpdateSettings extends StatelessWidget {
  const UpdateSettings({super.key});
  @override
  Widget build(BuildContext context) {
    final host = context.findAncestorStateOfType<_UpdateHostState>();
    if (host == null) return const SizedBox.shrink();
    return Column(
      children: [
        ValueListenableBuilder(
          valueListenable: host._automatic,
          builder: (_, enabled, child) => SwitchListTile(
            title: const Text('每天自动检查更新'),
            subtitle: const Text('应用运行时从 GitHub 检查正式版'),
            value: enabled ?? false,
            onChanged: enabled == null ? null : host._toggle,
          ),
        ),
        ValueListenableBuilder(
          valueListenable: host._busy,
          builder: (_, busy, child) => ListTile(
            leading: const Icon(Icons.system_update_alt),
            title: Text(busy ? '正在检查更新…' : '检查更新'),
            onTap: busy ? null : () => host._check(manual: true),
          ),
        ),
      ],
    );
  }
}
