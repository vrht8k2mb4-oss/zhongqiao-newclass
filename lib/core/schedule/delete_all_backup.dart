import '../models/schedule_data.dart';
import 'schedule_edits.dart';

/// Local, self-contained snapshot taken immediately before deleting every
/// course. It stores the raw school snapshot and all local edits separately so
/// restoring does not lose modified names, moves, hidden lessons or manual
/// additions.
class DeleteAllBackup {
  const DeleteAllBackup({
    required this.createdAt,
    required this.courseCount,
    required this.originalSchedule,
    required this.edits,
    this.semesterStart,
    this.semesterEnd,
    this.importedSemesterId,
    this.semesterTotalWeeks,
  });

  final DateTime createdAt;
  final int courseCount;
  final ScheduleData? originalSchedule;
  final ScheduleEdits edits;
  final DateTime? semesterStart;
  final DateTime? semesterEnd;
  final String? importedSemesterId;
  final int? semesterTotalWeeks;

  String get semester =>
      originalSchedule?.semester ?? importedSemesterId ?? '';

  Map<String, dynamic> toJson() => {
    'version': 1,
    'createdAt': createdAt.toIso8601String(),
    'courseCount': courseCount,
    'originalSchedule': originalSchedule?.toJson(),
    'edits': edits.toJson(),
    if (semesterStart != null) 'semesterStart': semesterStart!.toIso8601String(),
    if (semesterEnd != null) 'semesterEnd': semesterEnd!.toIso8601String(),
    if (importedSemesterId != null) 'importedSemesterId': importedSemesterId,
    if (semesterTotalWeeks != null) 'semesterTotalWeeks': semesterTotalWeeks,
  };

  factory DeleteAllBackup.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) throw const FormatException('备份版本无效');
    final original = json['originalSchedule'];
    final edits = json['edits'];
    if (original != null && original is! Map) {
      throw const FormatException('课表备份无效');
    }
    if (edits is! Map) throw const FormatException('修改备份无效');
    final count = (json['courseCount'] as num?)?.toInt() ?? 0;
    final createdAt = DateTime.tryParse('${json['createdAt'] ?? ''}');
    if (createdAt == null || count < 0) {
      throw const FormatException('备份时间无效');
    }
    return DeleteAllBackup(
      createdAt: createdAt,
      courseCount: count,
      originalSchedule: original == null
          ? null
          : ScheduleData.fromJson(Map<String, dynamic>.from(original)),
      edits: ScheduleEdits.fromJson(Map<String, dynamic>.from(edits)),
      semesterStart: DateTime.tryParse('${json['semesterStart'] ?? ''}'),
      semesterEnd: DateTime.tryParse('${json['semesterEnd'] ?? ''}'),
      importedSemesterId: json['importedSemesterId'] as String?,
      semesterTotalWeeks: (json['semesterTotalWeeks'] as num?)?.toInt(),
    );
  }
}
