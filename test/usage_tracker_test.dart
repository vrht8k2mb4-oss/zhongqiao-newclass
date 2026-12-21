import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/usage_tracker.dart';
import 'package:newclass/features/settings/usage_preferences.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingPreferences extends Fake implements SharedPreferences {
  _FailingPreferences(this.delegate);
  final SharedPreferences delegate;
  bool fail = true;

  @override
  Object? get(String key) => delegate.get(key);

  @override
  bool containsKey(String key) => delegate.containsKey(key);

  @override
  Future<bool> setBool(String key, bool value) {
    if (fail) throw StateError('storage unavailable');
    return delegate.setBool(key, value);
  }

  @override
  Future<bool> remove(String key) => delegate.remove(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late DateTime now;
  late int elapsed;
  late int response;
  late List<Map<String, dynamic>> sent;
  late UsageTracker tracker;
  void pass(int seconds) {
    elapsed += seconds * 1000;
    now = now.add(Duration(seconds: seconds));
  }

  UsageTracker create({bool available = true}) => UsageTracker(
    prefs,
    available: available,
    clock: () => now,
    elapsedMs: () => elapsed,
    clientFactory: () => MockClient((request) async {
      expect(request.url.toString(), 'https://newclass.afsmc.cn/api/usage');
      expect(request.method, 'POST');
      expect(request.followRedirects, isFalse);
      final data = jsonDecode(request.body) as Map<String, dynamic>;
      expect(data.keys, unorderedEquals(['id', 'day', 'seconds']));
      expect(data['id'], matches(RegExp('^[0-9a-f]{32}\$')));
      sent.add(data);
      return http.Response('', response);
    }),
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'account': 'sample',
      'roomNo': 'demo',
    });
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2026, 12, 19, 2);
    elapsed = 0;
    response = 204;
    sent = [];
    tracker = create();
  });
  tearDown(() => tracker.dispose());

  Future<void> install(
    Map<String, Object> values, {
    bool available = true,
  }) async {
    tracker.dispose();
    SharedPreferences.setMockInitialValues(values);
    prefs = await SharedPreferences.getInstance();
    tracker = create(available: available);
  }

  const legacyId = '0123456789abcdef0123456789abcdef';
  final history = jsonEncode({
    '2026-12-19': [legacyId, 12900, 12],
  });

  test(
    'new installs and legacy users without consent start on automatically',
    () async {
      for (final values in <Map<String, Object>>[
        {},
        {'roomNo': 'demo'}, // v1 opt-out removed both usage keys.
        {'usage.optIn.v1': false, 'usage.days.v1': history},
      ]) {
        await install(values);
        expect(tracker.enabled, isTrue);
        expect(tracker.needsNotice, isTrue);
        tracker.foreground(true);
        await tracker.flush();
        expect(sent.last['seconds'], 0);
        expect(sent.last['id'], isNot(legacyId));
        expect(prefs.get('usage.optIn.v1'), isNull);
        expect(prefs.get('usage.enabled.v2'), isTrue);
      }
      expect(sent, hasLength(3));
    },
  );

  test(
    'v1 participants retain today’s ID, fractions and acknowledgement',
    () async {
      await install({'usage.optIn.v1': true, 'usage.days.v1': history});
      expect(tracker.needsNotice, isTrue);
      expect(tracker.todayConfirmed, isTrue);
      tracker.foreground(true);
      await tracker.flush();
      expect(sent, isEmpty);
      pass(3);
      tracker.foreground(false);
      await tracker.flush();
      expect(sent.single, {'day': '2026-12-19', 'id': legacyId, 'seconds': 15});
      expect(prefs.get('usage.days.v1'), contains('15900'));
      expect(prefs.get('usage.optIn.v1'), isNull);
      expect(prefs.get('usage.enabled.v2'), isTrue);
    },
  );

  test('disabled build never collects or consumes the first notice', () async {
    await install({}, available: false);
    expect(tracker.needsNotice, isFalse);
    await tracker.markNoticeShown();
    await tracker.setEnabled(true);
    tracker.foreground(true);
    pass(3);
    tracker.foreground(false);
    await tracker.flush();
    expect(sent, isEmpty);
    expect(prefs.getKeys(), isEmpty);
    tracker.dispose();
    tracker = create();
    expect(tracker.enabled, isTrue);
    expect(tracker.needsNotice, isTrue);
  });
  test('multiple visits and restarts keep one daily ID, exclude background and repeat events', () async {
    await tracker.setEnabled(true);
    tracker.foreground(true);
    pass(7);
    tracker.foreground(true);
    pass(4);
    tracker.foreground(false);
    tracker.foreground(false);
    await tracker.flush();
    expect(sent.single['seconds'], 11);
    pass(3600);
    tracker.dispose();
    tracker = create();
    tracker.foreground(true);
    pass(23);
    tracker.foreground(false);
    await tracker.flush();
    await tracker.flush();
    expect(sent.length, 2);
    expect(sent.last['seconds'], 34);
    expect(sent.first['id'], sent.last['id']);
  });
  test(
    'splits on Beijing midnight, rotates ID, clock adjustment adds no time',
    () async {
      now = DateTime.utc(2026, 12, 19, 15, 59, 52);
      await tracker.setEnabled(true);
      tracker.foreground(true);
      pass(20);
      tracker.foreground(false);
      await tracker.flush();
      expect(sent.map((s) => s['day']), ['2026-12-19', '2026-12-20']);
      expect(sent.map((s) => s['seconds']), [8, 12]);
      expect(sent.first['id'], isNot(sent.last['id']));
      tracker.foreground(true);
      now = now.add(const Duration(hours: 4));
      pass(2);
      tracker.foreground(false);
      await tracker.flush();
      expect(sent.last['seconds'], 14);
    },
  );
  test(
    'offline retries use cumulative data and opt out purges the queue',
    () async {
      response = 503;
      await tracker.setEnabled(true);
      tracker.foreground(true);
      pass(12);
      tracker.foreground(false);
      await tracker.flush();
      tracker.dispose();
      tracker = create();
      response = 204;
      await tracker.flush();
      expect(sent.length, 2);
      expect(sent.first, sent.last);
      tracker.foreground(true);
      pass(42);
      await tracker.setEnabled(false);
      tracker.foreground(false);
      await tracker.flush();
      expect(sent.length, 2);
      expect(prefs.get('usage.days.v1'), isNull);
      expect(prefs.get('account'), 'sample');
    },
  );
  test('a build without reporting drops queued data and old consent', () async {
    response = 503;
    await tracker.setEnabled(true);
    tracker.foreground(true);
    pass(12);
    tracker.foreground(false);
    await tracker.flush();
    expect(prefs.get('usage.days.v1'), isNotNull);
    tracker.dispose();
    tracker = create(available: false);
    await Future<void>.delayed(Duration.zero);
    expect(
      prefs.getKeys(),
      unorderedEquals(['account', 'roomNo', 'usage.enabled.v2']),
    );
    expect(tracker.enabled, isFalse);
    tracker.dispose();
    tracker = create();
    expect(tracker.enabled, isTrue);
    await tracker.flush();
    expect(sent, hasLength(1));
  });

  test('manual off overrides legacy opt-in, restarts and disabled builds until re-enabled', () async {
    tracker.foreground(true);
    final stop = tracker.setEnabled(false);
    expect(tracker.enabled, isFalse);
    expect(tracker.needsNotice, isFalse);
    await stop;
    await prefs.setBool('usage.optIn.v1', true);
    await prefs.setString('usage.days.v1', history);
    for (final available in [true, false, true]) {
      tracker.dispose();
      await prefs.reload();
      tracker = create(available: available);
      tracker.foreground(true);
      pass(42);
      await tracker.flush();
      expect(tracker.enabled, isFalse);
      expect(tracker.needsNotice, isFalse);
      expect(prefs.get('usage.enabled.v2'), isFalse);
      expect(prefs.get('usage.days.v1'), isNull);
      expect(sent, isEmpty);
    }
    await tracker.setEnabled(true);
    await tracker.flush();
    expect(sent.single['seconds'], 0);
    expect(sent.single['id'], isNot(legacyId));
    tracker.dispose();
    await prefs.reload();
    tracker = create();
    expect(tracker.enabled, isTrue);
  });

  test('leaving during an upload sends the final cumulative time', () async {
    final started = Completer<void>();
    final finish = Completer<void>();
    tracker.dispose();
    tracker = UsageTracker(
      prefs,
      available: true,
      clock: () => now,
      elapsedMs: () => elapsed,
      clientFactory: () => MockClient((request) async {
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (sent.length == 1) {
          started.complete();
          await finish.future;
        }
        return http.Response('', 204);
      }),
    );
    await tracker.setEnabled(true);
    tracker.foreground(true);
    final upload = tracker.flush();
    await started.future;
    pass(7);
    tracker.foreground(false);
    finish.complete();
    await upload;
    expect(sent.map((s) => s['seconds']), [0, 7]);
    expect(sent.first['id'], sent.last['id']);
  });

  test('only a 204 response acknowledges a report', () async {
    response = 200;
    await tracker.setEnabled(true);
    tracker.foreground(true);
    pass(15);
    tracker.foreground(false);
    await tracker.flush();
    response = 204;
    await tracker.flush();
    await tracker.flush();
    expect(sent.map((s) => s['seconds']), [15, 15]);
  });

  test('first foreground visit registers immediately and only once', () async {
    tracker.foreground(true);
    await tracker.flush();
    expect(sent.single['seconds'], 0);
    expect(tracker.todayConfirmed, isTrue);
    tracker.foreground(false);
    await tracker.flush();
    tracker.foreground(true);
    await tracker.flush();
    expect(sent, hasLength(1));
    await tracker.setEnabled(false);
    expect(tracker.todayConfirmed, isNull);
  });

  test(
    'failed first visit is confirmed only after a successful retry',
    () async {
      tracker.foreground(true);
      response = 503;
      await tracker.setEnabled(true);
      await tracker.flush();
      expect(tracker.todayConfirmed, isFalse);
      response = 204;
      pass(7);
      tracker.foreground(false);
      await tracker.flush();
      expect(tracker.todayConfirmed, isTrue);
      expect(sent.map((s) => s['seconds']), [0, 7]);
      expect(sent.first['id'], sent.last['id']);
    },
  );

  test('old failed uploads expire after two previous days', () async {
    response = 500;
    await tracker.setEnabled(true);
    tracker.foreground(true);
    pass(31);
    tracker.foreground(false);
    await tracker.flush();
    pass(3 * 86400);
    tracker.dispose();
    tracker = create();
    await tracker.flush();
    expect(sent.length, 1);
  });
  test('an outstanding upload cannot restore data after opt-out', () async {
    final started = Completer<void>();
    final finish = Completer<void>();
    tracker.dispose();
    tracker = UsageTracker(
      prefs,
      available: true,
      clock: () => now,
      clientFactory: () => MockClient((request) async {
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        started.complete();
        await finish.future;
        return http.Response('', 204);
      }),
    );
    tracker.foreground(true);
    final upload = tracker.flush();
    await started.future;
    tracker.foreground(false);
    await tracker.setEnabled(false);
    finish.complete();
    await upload;
    expect(sent, hasLength(1));
    expect(tracker.todayConfirmed, isNull);
    expect(prefs.get('usage.days.v1'), isNull);
    expect(prefs.get('usage.enabled.v2'), isFalse);
  });

  test(
    'invalid choices fail closed and malformed counters do not block startup',
    () async {
      await install({'usage.enabled.v2': 'bad', 'usage.days.v1': history});
      expect(tracker.enabled, isFalse);
      expect(prefs.get('usage.days.v1'), isNull);
      await install({'usage.optIn.v1': true, 'usage.days.v1': '{bad json'});
      tracker.foreground(true);
      await tracker.flush();
      expect(sent.single['seconds'], 0);
      expect(sent.single['id'], isNot(legacyId));
    },
  );

  test(
    'client creation failure does not break foreground or opt-out',
    () async {
      tracker.dispose();
      tracker = UsageTracker(
        prefs,
        available: true,
        clock: () => now,
        clientFactory: () => throw StateError('offline'),
      );
      tracker.foreground(true);
      await tracker.flush();
      expect(tracker.todayConfirmed, isFalse);
      await tracker.setEnabled(false);
      expect(prefs.get('usage.days.v1'), isNull);
    },
  );

  test('a storage error still stops collection and purges history, and can be retried', () async {
    tracker.dispose();
    await prefs.setString('usage.days.v1', history);
    final storage = _FailingPreferences(prefs);
    tracker = UsageTracker(
      storage,
      available: true,
      clock: () => now,
      clientFactory: () => throw StateError('unexpected upload'),
    );
    await tracker.markNoticeShown();
    expect(tracker.needsNotice, isTrue);
    await expectLater(tracker.setEnabled(false), throwsStateError);
    expect(tracker.enabled, isFalse);
    expect(prefs.get('usage.days.v1'), isNull);
    storage.fail = false;
    await tracker.setEnabled(false);
    expect(prefs.get('usage.enabled.v2'), isFalse);
    storage.fail = true;
    await expectLater(tracker.setEnabled(true), throwsStateError);
    expect(tracker.enabled, isFalse);
    expect(prefs.get('usage.enabled.v2'), isFalse);
  });

  Future<ScaffoldMessengerState> pumpSettings(WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: tracker,
        child: const MaterialApp(home: Scaffold(body: UsagePreferences())),
      ),
    );
    return ScaffoldMessenger.of(tester.element(find.byType(UsagePreferences)));
  }

  testWidgets(
    'settings disclose collection and toggle directly in either direction',
    (tester) async {
      // Create the write queue inside the widget test's fake async zone.
      await install({});
      await pumpSettings(tester);
      expect(find.textContaining('每日随机标识'), findsOneWidget);
      expect(find.textContaining('IP 地址'), findsOneWidget);
      for (final value in [false, true]) {
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(tracker.enabled, value);
        expect(prefs.get('usage.enabled.v2'), value);
      }
    },
  );

  testWidgets('first notice offers one-tap opt-out without a dialog', (
    tester,
  ) async {
    await install({});
    final messenger = await pumpSettings(tester);
    showUsageNotice(messenger, tracker);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('使用统计已默认开启'), findsOneWidget);
    expect(tracker.needsNotice, isFalse);
    await tester.tap(find.text('关闭统计'));
    await tester.pumpAndSettle();
    expect(tracker.enabled, isFalse);
    expect(prefs.get('usage.enabled.v2'), isFalse);
    expect(find.byType(SnackBar), findsNothing);
    showUsageNotice(messenger, tracker);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets(
    'upgrade notice times out, leaves settings usable and stays dismissed',
    (tester) async {
      await install({'usage.optIn.v1': true, 'usage.days.v1': history});
      final messenger = await pumpSettings(tester);
      showUsageNotice(messenger, tracker);
      await tester.pumpAndSettle();
      expect(find.byType(Switch).hitTestable(), findsOneWidget);
      expect(find.text('关闭统计'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(tracker.enabled, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      tracker.dispose();
      await prefs.reload();
      tracker = create();
      expect(tracker.needsNotice, isFalse);
      showUsageNotice(await pumpSettings(tester), tracker);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets('disabled build has neither a notice nor an actionable switch', (
    tester,
  ) async {
    await install({}, available: false);
    showUsageNotice(await pumpSettings(tester), tracker);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNull,
    );
    expect(find.textContaining('不收集数据'), findsOneWidget);
  });
}
