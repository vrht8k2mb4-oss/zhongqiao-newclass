import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One recognized text line with its normalized bounding box.
/// Coordinates use a top-left origin, values are 0..1 relative to the image.
class OcrTextItem {
  const OcrTextItem({
    required this.text,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.confidence = 1.0,
  });

  final String text;
  final double x;
  final double y;
  final double width;
  final double height;

  /// Vision's confidence for the selected candidate, 0..1. Older call sites
  /// that build items manually can omit it.
  final double confidence;

  double get centerX => x + width / 2;
  double get centerY => y + height / 2;
  double get right => x + width;
  double get bottom => y + height;
}

class TimetableOcrException implements Exception {
  const TimetableOcrException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// On-device timetable screenshot recognition.
///
/// iOS opens the system photo picker and runs Vision text recognition
/// (`VNRecognizeTextRequest`, zh-Hans + en-US) inside the app process; the
/// picture never leaves the phone.
class TimetableOcr {
  const TimetableOcr._();

  static const _channel = MethodChannel('newclass/native');

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Lets the user pick a timetable image and returns the recognized lines.
  /// Returns null when the user cancels the picker.
  static Future<List<OcrTextItem>?> pickAndRecognize() async {
    if (!isSupported) {
      throw const TimetableOcrException('图片识别课表目前仅支持 iOS，其他平台请手动添加课程');
    }
    try {
      final data = await _channel.invokeMapMethod<String, dynamic>(
        'pickTimetableImage',
      );
      if (data == null) return null;
      final raw = data['items'];
      if (raw is! List) return const [];
      return [
        for (final entry in raw)
          if (entry is Map)
            OcrTextItem(
              text: '${entry['text'] ?? ''}',
              x: (entry['x'] as num?)?.toDouble() ?? 0,
              y: (entry['y'] as num?)?.toDouble() ?? 0,
              width: (entry['w'] as num?)?.toDouble() ?? 0,
              height: (entry['h'] as num?)?.toDouble() ?? 0,
              confidence:
                  ((entry['confidence'] as num?)?.toDouble() ?? 1.0).clamp(
                    0.0,
                    1.0,
                  ),
            ),
      ];
    } on PlatformException catch (error) {
      throw TimetableOcrException(error.message ?? '文字识别失败，请重试');
    } on MissingPluginException {
      throw const TimetableOcrException('当前设备不支持图片识别课表');
    }
  }
}
