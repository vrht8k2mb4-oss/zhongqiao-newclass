import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/features/settings/about_page.dart';

void main() {
  const channel = MethodChannel('newclass/native');

  Future<void> tallView(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets(
    'about page only keeps the author entry and never reads a version',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'appVersion') {
          return <String, dynamic>{'name': '1.8.0', 'code': 37};
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(const MaterialApp(home: AboutPage()));
      await tester.pumpAndSettle();

      expect(find.text('关于 NewClass'), findsOneWidget);
      expect(find.text(aboutAuthorTitle), findsOneWidget);
      expect(find.text(aboutAuthorDescription), findsOneWidget);
      expect(aboutAuthorDescription, '作者Feinex（基于adnogpu的开源修改）');
      // 页面只剩一个入口，没有版本 FutureBuilder，也不再读取原生版本号。
      expect(find.byType(ListTile), findsOneWidget);
      expect(find.byType(FutureBuilder<String>), findsNothing);
      expect(calls.where((call) => call.method == 'appVersion'), isEmpty);
      for (final stale in [
        '应用版本',
        '检查更新',
        '关于这个应用',
        '开发者',
        '面向学校',
        '项目性质',
        '南京理工大学泰州科技学院',
        '上海中侨职业技术大学',
        '学生独立开发 · 第三方应用',
        '校园课表与生活助手',
        'newclass 1.8.0 (37)',
        '1.8.0',
        '1.9.0',
      ]) {
        expect(find.textContaining(stale), findsNothing, reason: stale);
      }
      expect(find.text('adnogpu'), findsNothing);
    },
  );

  testWidgets('author entry opens the attribution and upstream MIT license', (
    tester,
  ) async {
    await tallView(tester);
    await tester.pumpWidget(const MaterialApp(home: AboutPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.text(aboutAuthorTitle));
    await tester.pumpAndSettle();

    expect(find.byType(AboutAuthorPage), findsOneWidget);
    expect(find.text(aboutAuthorTitle), findsOneWidget);
    expect(find.text(aboutAuthorDescription), findsOneWidget);
    expect(find.textContaining('Copyright (c) 2026 adnogpu'), findsOneWidget);
    expect(find.textContaining('Permission is hereby granted'), findsOneWidget);
    expect(
      find.textContaining('THE SOFTWARE IS PROVIDED "AS IS"'),
      findsOneWidget,
    );
    expect(find.text('查看开源许可'), findsOneWidget);
    expect(find.textContaining('1.9.0'), findsNothing);
    expect(find.textContaining('1.8.0'), findsNothing);
  });

  testWidgets('license page keeps the upstream copyright and full MIT text', (
    tester,
  ) async {
    await tallView(tester);
    await tester.pumpWidget(const MaterialApp(home: AboutAuthorPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('查看开源许可'));
    await tester.pumpAndSettle();

    expect(find.byType(LicensePage), findsOneWidget);
    expect(find.text('NewClass'), findsOneWidget);
    expect(find.text('Powered by Flutter'), findsOneWidget);
    expect(find.textContaining('Copyright (c) 2026 adnogpu'), findsWidgets);
    expect(find.textContaining('Permission is hereby granted'), findsWidgets);
    expect(
      find.textContaining('THE SOFTWARE IS PROVIDED "AS IS"'),
      findsWidgets,
    );
    // 未传入 applicationVersion，许可页不应展示任何应用版本号。
    expect(find.textContaining('1.9.0'), findsNothing);
    expect(find.textContaining('1.8.0'), findsNothing);
  });
}
