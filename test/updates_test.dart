// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:qingxu/app/updates.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  test('正式版按语义版本比较，忽略构建号和预发布', () {
    expect(newerRelease('$releases/tag/v1.10.0', '1.9.0+5'), '1.10.0');
    for (final tag in ['1.0.0', '1.9.0', '2.0.0-beta.1']) {
      expect(newerRelease('$releases/tag/v$tag', '1.9.0'), isNull);
    }
    expect(newerRelease(releases, '1.0.0'), isNull);
    expect(
      () => newerRelease('https://example.com/tag/v2.0.0', '1.0.0'),
      throwsFormatException,
    );
  });
  test('自动检查间隔为 24 小时', () {
    final now = DateTime(2026, 12, 25);
    expect(checkDue(null, now), isTrue);
    expect(
      checkDue(
        now.subtract(const Duration(hours: 23)).millisecondsSinceEpoch,
        now,
      ),
      isFalse,
    );
    expect(
      checkDue(
        now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
        now,
      ),
      isTrue,
    );
  });
  testWidgets('关闭自动检查后仍可手动检查，回到前台不会补查', (tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    PackageInfo.setMockInitialValues(
      appName: '轻叙',
      packageName: 'qingxu',
      version: '1.1.0',
      buildNumber: '5',
      buildSignature: '',
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final prefs = SharedPreferencesAsync();
    final key = GlobalKey<NavigatorState>();
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        builder: (_, child) => UpdateHost(
          navigator: key,
          fetch: (installed) async {
            requests++;
            return '1.2.0';
          },
          child: child!,
        ),
        home: const Scaffold(body: UpdateSettings()),
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(days: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(requests, 1);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(await prefs.getBool('autoUpdateCheck'), false);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(find.text('发现新版本 1.2.0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
