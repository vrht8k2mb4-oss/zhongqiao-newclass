// Label centres on assets/campus_map.webp, measured from the top left.
// These are positions on the illustration, not room or GPS coordinates.
const campusMapWidth = 1280.0;
const campusMapHeight = 937.0;

class CampusPlace {
  const CampusPlace(
    this.name,
    double left,
    double top, [
    this.aliases = const [],
  ]) : x = left / campusMapWidth,
       y = top / campusMapHeight;

  final String name;
  final double x, y;
  final List<String> aliases;

  Iterable<String> get terms => [name, ...aliases];
}

const campusPlaces = [
  CampusPlace('一教', 756, 586, ['第一教学楼', '一号教学楼', '一教楼']),
  CampusPlace('二教', 756, 708, ['第二教学楼', '二号教学楼', '二教楼']),
  CampusPlace('三教', 568, 617, ['第三教学楼', '三号教学楼', '三教楼']),
  CampusPlace('四教', 558, 728, ['第四教学楼', '四号教学楼', '四教楼']),
  CampusPlace('笃行楼', 154, 516, ['笃行']),
  CampusPlace('敏行楼', 160, 651, ['敏行']),
  CampusPlace('躬行楼', 245, 830, ['躬行']),
  CampusPlace('图书馆', 654, 149, ['图书馆大楼']),
  CampusPlace('大学生活动中心', 522, 238, ['大活', '学生活动中心']),
  CampusPlace('明达礼堂', 757, 516, ['明达', '礼堂']),
  CampusPlace('远航报告厅', 152, 752, ['远航', '报告厅']),
  CampusPlace('第一田径场', 997, 299, ['第一运动场', '一号操场', '一田']),
  CampusPlace('第二田径场', 909, 554, ['第二运动场', '二号操场', '二田']),
  CampusPlace('一食堂', 1097, 528, ['第一食堂', '一号食堂', '一餐厅']),
  CampusPlace('二食堂', 1138, 388, ['第二食堂', '二号食堂', '二餐厅']),
  CampusPlace('宿一', 1020, 635, ['一号宿舍', '宿舍一', '一舍']),
  CampusPlace('宿二', 990, 743, ['二号宿舍', '宿舍二', '二舍']),
  CampusPlace('宿三', 841, 689, ['三号宿舍', '宿舍三', '三舍']),
  CampusPlace('宿四', 890, 775, ['四号宿舍', '宿舍四', '四舍']),
  CampusPlace('宿五', 1022, 853, ['五号宿舍', '宿舍五', '五舍']),
  CampusPlace('宿六', 870, 854, ['六号宿舍', '宿舍六', '六舍']),
  CampusPlace('宿七', 1137, 281, ['七号宿舍', '宿舍七', '七舍']),
  CampusPlace('宿八', 1181, 187, ['八号宿舍', '宿舍八', '八舍']),
  CampusPlace('东门', 1195, 504, ['东校门']),
  CampusPlace('南门', 408, 865, ['南校门']),
];

String _normalize(String text) => text
    .replaceAllMapped(
      RegExp('[０-９Ａ-Ｚａ-ｚ]'),
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
    )
    .replaceAll(RegExp(r'[\s\-－—_·]'), '')
    .replaceAllMapped(
      RegExp(r'(?<!\d)[1-8](?!\d)'),
      (m) => '一二三四五六七八'[int.parse(m[0]!) - 1],
    );

final _roomNumber = RegExp(r'^[A-Za-z]{0,3}\d{2,4}[A-Za-z]?(?:教室|室)?$');

// Only a complete building name (or alias) and an optional room number
// can trigger a jump. A unique substring is still just a suggestion.
CampusPlace? matchCampusRoom(String room) {
  final query = _normalize(room);
  for (final place in campusPlaces) {
    for (final term in place.terms) {
      if (query == term ||
          (query.startsWith(term) &&
              _roomNumber.hasMatch(query.substring(term.length)))) {
        return place;
      }
    }
  }
  return null;
}

List<CampusPlace> searchCampusPlaces(String text) {
  final query = _normalize(text);
  if (query.isEmpty) return campusPlaces;
  final exact = matchCampusRoom(text);
  if (exact != null) return [exact];
  // A room code alone doesn't identify a building on the map.
  if (_roomNumber.hasMatch(query)) {
    return campusPlaces
        .where((p) => p.name.endsWith('教') || p.name.endsWith('楼'))
        .toList();
  }
  return [
    for (final place in campusPlaces)
      if (place.terms.any(
        (term) => term.contains(query) || query.contains(term),
      ))
        place,
  ];
}
