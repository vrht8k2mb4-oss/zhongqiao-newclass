import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:newclass/core/models/course.dart';
import 'package:newclass/core/models/schedule_data.dart';
import 'package:newclass/core/storage/settings_store.dart';
import 'package:newclass/core/widgets/widget_data.dart';
import 'package:newclass/features/backup/backup.dart';
import 'package:newclass/features/backup/backup_data.dart';
import 'package:newclass/features/backup/backup_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

const _bridge = MethodChannel('newclass/backup');

ScheduleData _schedule(List<Course> courses) => ScheduleData(
  semester: '2026-2027-1',
  timeModeId: '',
  weekdays: ScheduleData.weekdayNames,
  slots: ScheduleSlot.defaults,
  courses: courses,
  notes: const [],
  fetchedAt: DateTime(2026, 9, 1),
);

const _serverCourses = [
  Course(
    name: '教务课程',
    day: 1,
    sections: [1, 2],
    weeks: [1, 2],
    timeRange: '08:35-09:55',
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('course restore previews counts and asks before replacing local edits', (
    tester,
  ) async {
    // 源设备：带手动课程的设置码。
    SharedPreferences.setMockInitialValues({});
    final sourcePrefs = await SharedPreferences.getInstance();
    final sourceCredentials = FakeCredentialStore()
      ..account = 'example-user'
      ..password = 'test-login';
    final source = SettingsStore(sourcePrefs, sourceCredentials);
    await source.load();
    await source.saveSetup(
      account: 'example-user',
      password: 'test-login',
      roomNo: '1001',
    );
    await source.saveSchedule(_schedule(_serverCourses));
    var edits = source.edits.add(
      const Course(
        name: '备份活动',
        day: 5,
        sections: [5, 6],
        weeks: [1],
        timeRange: '12:35-13:55',
      ),
    );
    edits = edits.hide(
      source.schedule!.courses.first.editId,
    );
    await source.saveEdits(edits);
    final document = (await BackupService(source).capture(
      {BackupItem.courses},
      includeCredentials: false,
    )).encode();
    source.dispose();

    // 目标设备：相同学期，本机已有一门手动课程。
    SharedPreferences.setMockInitialValues({});
    final targetPrefs = await SharedPreferences.getInstance();
    final targetCredentials = FakeCredentialStore()
      ..account = 'example-user'
      ..password = 'test-login';
    final target = SettingsStore(targetPrefs, targetCredentials);
    await target.load();
    await target.saveSetup(
      account: 'example-user',
      password: 'test-login',
      roomNo: '1001',
    );
    await target.saveSchedule(_schedule(_serverCourses));
    await target.saveEdits(
      target.edits.add(
        const Course(
          name: '本机手动',
          day: 3,
          sections: [1, 2],
          weeks: [1],
          timeRange: '08:35-09:55',
        ),
      ),
    );
    addTearDown(target.dispose);
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _bridge,
        null,
      ),
    );
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_bridge, (
      call,
    ) async {
      if (call.method == 'image') return 'NCS1:test';
      expect(call.method, 'decode');
      return document;
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: target),
          Provider.value(value: WidgetPublisher(enabled: false)),
        ],
        child: const MaterialApp(home: BackupPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('课程与活动数据'), findsOneWidget);
    expect(find.textContaining('可迁移个人设置、节次时间表与手动课程数据'), findsOneWidget);

    Future<void> openPreview() async {
      final button = find.text('从图片恢复');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('恢复预览'), findsOneWidget);
    }

    await openPreview();
    expect(
      find.textContaining('备份含课程数据：手动课程 1 门、修改 0 项、隐藏 1 门'),
      findsOneWidget,
    );
    expect(
      find.textContaining('勾选「课程与活动数据」将替换本机的手动课程与修改'),
      findsOneWidget,
    );

    // 第一次选择取消：本机课程保持不变。
    await tester.tap(find.text('确认恢复'));
    await tester.pumpAndSettle();
    expect(find.text('本机已有课程改动'), findsOneWidget);
    expect(find.textContaining('本机现有：1 门手动课程、0 项修改/调课、0 门隐藏课程'), findsOneWidget);
    expect(find.textContaining('备份包含：1 门手动课程、0 项修改/调课、1 门隐藏课程'), findsOneWidget);
    expect(find.textContaining('继续恢复将替换本机的手动课程与修改，不影响教务同步的原始课表'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('本机已有课程改动'), findsNothing);
    expect(target.edits.added.values.single.name, '本机手动');
    expect(target.schedule!.courses.map((c) => c.name).toSet(), {'教务课程', '本机手动'});

    // 第二次明确选择「替换并恢复」。
    await openPreview();
    await tester.tap(find.text('确认恢复'));
    await tester.pumpAndSettle();
    expect(find.text('本机已有课程改动'), findsOneWidget);
    await tester.tap(find.text('替换并恢复'));
    await tester.pumpAndSettle();
    expect(find.text('个人设置已恢复'), findsOneWidget);
    expect(target.edits.added.values.single.name, '备份活动');
    expect(target.schedule!.courses.map((c) => c.name).toSet(), {'备份活动'});
    expect(
      target.schedule!.courses.firstWhere((c) => c.name == '备份活动').sections,
      [5, 6],
    );
    expect(target.schedule!.courses.firstWhere((c) => c.name == '备份活动').timeRange, '12:35-13:55');
  });
}
