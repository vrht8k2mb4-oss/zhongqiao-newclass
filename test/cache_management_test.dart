import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/features/calendar/calendar_data.dart';
import 'package:newclass/features/calendar/calendar_store.dart';
import 'package:newclass/features/settings/cache_management.dart';
import 'package:newclass/features/settings/temporary_exports.dart';
import 'package:newclass/features/weather/weather_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'campus_calendar_test.dart' show feed;
import 'weather/campus_weather_test.dart' show cache, monday;

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('newclass/native');
  final personal = {
    CalendarStore.customKey: jsonEncode([
      CalendarEvent(EventKind.custom, '答辩', monday).toItem(),
    ]),
    SettingsStore.scheduleKey: '课程',
    SettingsStore.balanceKey: '读数',
    'cache.power_history': '用电历史',
    'settings.password': '密码',
    'cookies': '登录态',
    'tasks': '作业附件',
    'background': '背景',
    'cache.personal': '其他数据',
    'campus_weather_v1.extra': '个人偏好',
    'calendar.feed.v1.user': '自定义',
  };
  setUp(
    () => SharedPreferences.setMockInitialValues({
      ...personal,
      WeatherService.cacheKey: cache(monday),
      'campus_weather_v1.request': 42,
      CalendarStore.cacheKey: feed().replaceFirst('2027-08-28', '2027-08-30'),
      'calendar.attempt.v1': 41,
      'calendar.success.v1': 41,
    }),
  );
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('天气校历仅移除白名单键并重置内存，保留个人数据和倒计时投影', () async {
    final prefs = await SharedPreferences.getInstance();
    final weather = WeatherService(
      createClient: () => throw StateError('unexpected request'),
    );
    addTearDown(weather.dispose);
    await weather.update(monday);
    expect(weather.forecastAt(monday), isNotNull);
    await weather.clearCache();
    expect(weather.forecastAt(monday), isNull);
    expect(prefs.containsKey(CalendarStore.cacheKey), isTrue);
    final sent = <List<Map<String, dynamic>>>[];
    final calendar = CalendarStore(
      clock: () => monday,
      publish: (items) async => sent.add(items),
    );
    addTearDown(calendar.dispose);
    await calendar.load();
    expect(calendar.vacation(DateTime(2027, 8, 30)), isTrue);
    await calendar.clearCache();
    expect(calendar.vacation(DateTime(2027, 8, 30)), isFalse);
    expect(calendar.updated, isNull);
    expect(sent.last.any((e) => e['title'] == '答辩'), isTrue);
    await prefs.reload();
    expect({for (final key in prefs.getKeys()) key: prefs.get(key)}, personal);
  });

  test('不打断正在刷新的校历或天气', () async {
    final response = Completer<String>();
    final calendar = CalendarStore(
      download: () => response.future,
      publish: (_) async {},
    );
    addTearDown(calendar.dispose);
    final refresh = calendar.refresh(force: true);
    await expectLater(calendar.clearCache(), throwsStateError);
    response.complete(feed(day: 3));
    await refresh;
    final pending = Completer<http.Response>();
    final weather = WeatherService(
      createClient: () => MockClient((_) => pending.future),
    );
    addTearDown(weather.dispose);
    final updating = weather.update(monday, force: true);
    await expectLater(weather.clearCache(), throwsStateError);
    pending.complete(http.Response('', 503));
    await updating;
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(WeatherService.cacheKey), isTrue);
    expect(prefs.containsKey(CalendarStore.cacheKey), isTrue);
  });

  test('临时文件仅清已过期的指定副本，保留新文件、背景、附件、下载和其他目录', () async {
    final root = await Directory('build').createTemp('cache-test-');
    addTearDown(() => root.delete(recursive: true));
    final now = DateTime(2026, 10, 20);
    Future<File> put(String path, {int hours = 25}) async {
      final file = File.fromUri(root.uri.resolve(path));
      await file.create(recursive: true);
      await file.writeAsString('abcd');
      await file.setLastModified(now.subtract(Duration(hours: hours)));
      return file;
    }

    const uuid = '12345678-1234-1234-1234-123456789abc';
    final stale = await put('semester-reports/report-123.png');
    final ios = await put('$uuid/newclass-diagnostics.txt');
    final keep = [
      await put('semester-reports/report-4.png', hours: 24),
      await put('semester-reports/portrait.png'),
      await put('report-123.png'),
      await put('task_images/attachment.part'),
      await put('updates/download.part'),
      await put('background123.part'),
      await put('semester-reports/nested/report-1.png'),
      await put('$uuid/portrait.png'),
      await put('other/newclass-diagnostics.txt'),
    ];
    expect(await temporaryExports(ios: false, root: root, now: now), (
      total: 8,
      expired: 4,
    ));
    expect(stale.existsSync(), isTrue);
    await temporaryExports(
      ios: false,
      root: root,
      now: now,
      clearExpired: true,
    );
    expect(stale.existsSync(), isFalse);
    expect(ios.existsSync(), isTrue);
    expect(
      await temporaryExports(
        ios: true,
        root: root,
        now: now,
        clearExpired: true,
      ),
      (total: 4, expired: 4),
    );
    expect(ios.existsSync(), isFalse);
    for (final file in keep) {
      expect(file.readAsStringSync(), 'abcd');
    }
  });

  testWidgets('移除更新包项后仅保留临时文件、天气与校历，且不调用原生更新通道', (tester) async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      throw PlatformException(code: 'private-error');
    });
    SharedPreferences.setMockInitialValues({
      ...personal,
      WeatherService.cacheKey: '天气',
      CalendarStore.cacheKey: '校历',
    });
    await tester.pumpWidget(const MaterialApp(home: CacheManagementPage()));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.textContaining('private-error'), findsNothing);
    expect(find.byKey(const ValueKey('update')), findsNothing);
    expect(find.text('更新包'), findsNothing);
    expect(find.textContaining('更新'), findsNothing);
    expect(find.byKey(const ValueKey('temporary')), findsOneWidget);
    expect(find.byKey(const ValueKey('weather')), findsOneWidget);
    expect(find.byKey(const ValueKey('calendar')), findsOneWidget);
    // 测试宿主没有移动端临时目录：临时文件项安全降级为大小不可用。
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('temporary')))
          .onPressed,
      isNull,
    );
    expect(find.textContaining('private-error'), findsNothing);
  });

  testWidgets('取消不清理，确认后天气可单独清理并刷新大小', (tester) async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    SharedPreferences.setMockInitialValues({
      ...personal,
      WeatherService.cacheKey: '天气',
      CalendarStore.cacheKey: '校历',
    });
    await tester.pumpWidget(const MaterialApp(home: CacheManagementPage()));
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('weather'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    expect(find.text('约 6 B · 可清理 6 B'), findsWidgets);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(WeatherService.cacheKey), '天气');
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清理'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(button).onPressed, isNull);
    expect(prefs.getString(CalendarStore.cacheKey), '校历');
    expect(prefs.containsKey(WeatherService.cacheKey), isFalse);
    expect(calls, isEmpty);
  });
}
