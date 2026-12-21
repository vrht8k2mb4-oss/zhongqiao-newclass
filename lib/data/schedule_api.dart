import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/models/schedule_data.dart';
import '../core/schedule/schedule_parser.dart';
import '../core/schedule/sync_window.dart';
import 'cas_crypto.dart';
import 'cookie_session.dart';
import 'zf_crypto.dart';

class ScheduleException implements Exception {
  const ScheduleException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SchedulePausedException extends ScheduleException {
  const SchedulePausedException() : super(ScheduleWindow.message);
}

class ScheduleNetworkException extends ScheduleException {
  const ScheduleNetworkException(super.message);
}

class ScheduleSessionExpiredException extends ScheduleException {
  const ScheduleSessionExpiredException([super.message = '登录状态已失效']);
}

class LoginException extends ScheduleException {
  const LoginException(super.message);
}

class PasswordRejectedException extends LoginException {
  const PasswordRejectedException() : super('账号或密码错误，请在设置中核对后再同步');
}

class ScheduleMaintenanceException extends ScheduleException {
  const ScheduleMaintenanceException() : super('教务系统维护或暂不可用，请稍后再试');
}

class ScheduleBusyException extends ScheduleException {
  const ScheduleBusyException() : super('课表正在同步，请稍后查看');
}

class CaptchaRejectedException extends LoginException {
  const CaptchaRejectedException() : super('验证码错误');
}

class CaptchaChallenge {
  const CaptchaChallenge({required this.uid, required this.imageBytes});

  final String uid;
  final Uint8List imageBytes;
}

/// Timetable client for Shanghai Zhongqiao Vocational and Technical University
/// (上海中侨职业技术大学).
///
/// The school's academic system is the Zhengfang (正方) new-generation
/// platform at https://jw.shzq.edu.cn/jwglxt. Login uses the local account form
/// (RSA encrypted password + image captcha); the timetable is read from the
/// personal timetable JSON endpoint `kbcx/xskbcx_cxXsgrkb.html`.
class ScheduleApi {
  ScheduleApi({
    CookieSession? session,
    this.clock = DateTime.now,
  }) : session = session ?? CookieSession() {
    // A login or redirect chain can straddle the start of the night window.
    this.session.beforeSend = () {
      if (ScheduleWindow.paused(clock())) throw const SchedulePausedException();
    };
  }

  // Kept for the legacy CAS-based classroom client and existing tests.
  static const casBase = 'https://cas.nustti.edu.cn';
  static const legacyJwBase = 'https://jwgl.nustti.edu.cn';
  static const casService = '$legacyJwBase/sso.jsp';

  static const jwOrigin = 'https://jw.shzq.edu.cn';
  static const jwBase = '$jwOrigin/jwglxt';
  static const loginPageUrl = '$jwBase/xtgl/login_slogin.html';
  static const publicKeyUrl = '$jwBase/xtgl/login_getPublicKey.html';
  static const captchaUrl = '$jwBase/kaptcha';
  static const scheduleIndexUrl =
      '$jwBase/kbcx/xskbcx_cxXskbcxIndex.html?gnmkdm=N2151&layout=default';
  static const scheduleDataUrl = '$jwBase/kbcx/xskbcx_cxXsgrkb.html?gnmkdm=N2151';
  static const bellScheduleUrl = '$jwBase/kbcx/xskbcx_cxRjc.html';
  static const weeksUrl = '$jwBase/kbcx/xskbcxZccx_cxZcByXnxq.html?gnmkdm=N2154';
  static const _indexReferer = '$jwBase/xtgl/index_initMenu.html';

  final CookieSession session;
  final DateTime Function() clock;
  String _csrfToken = '';

  bool get hasCookies => session.exportCookies().isNotEmpty;

  void close() => session.close();

  String exportCookiesJson() => jsonEncode(session.exportCookies());

  void importCookiesJson(String raw) {
    if (raw.trim().isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        session.importCookies(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
  }

  static final _maintenance = RegExp(
    r'系统正在维护|系统维护中|系统维护页面|正在升级维护|系统升级中|服务暂停|暂停服务|维护期间|系统维护公告|service unavailable|under maintenance|scheduled maintenance',
    caseSensitive: false,
  );

  static final _captchaRejected = RegExp(
    r'验证码[^<]{0,12}(错误|不正确|失效|过期|为空|不能为空)',
  );

  static final _passwordRejected = RegExp(
    r'(用户名|账号|用户|密码)[^<]{0,16}(错误|不正确|不存在|为空|不能为空)',
  );

  String _decodeText(http.Response response) =>
      utf8.decode(response.bodyBytes, allowMalformed: true);

  void _ensureServer(http.Response response, String body) {
    if (response.statusCode >= 500 ||
        response.statusCode == 429 ||
        _maintenance.hasMatch(body)) {
      throw const ScheduleMaintenanceException();
    }
  }

  Future<void> _prepareLogin() async {
    final response = await session.get(
      Uri.parse(loginPageUrl),
      headers: const {'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8'},
    );
    final body = _decodeText(response);
    _ensureServer(response, body);
    if (response.statusCode >= 400) {
      throw const LoginException('登录页面加载失败，请稍后重试');
    }
    final token = _extractCsrf(body);
    if (token.isEmpty) {
      throw const LoginException('登录页面异常，请稍后重试');
    }
    _csrfToken = token;
  }

  static String _extractCsrf(String html) {
    final patterns = [
      RegExp(r'name="csrftoken"[^>]*?value="([^"]+)"'),
      RegExp(r'value="([^"]+)"[^>]*?name="csrftoken"'),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(html);
      if (match != null && match.group(1)!.trim().isNotEmpty) {
        return match.group(1)!.trim();
      }
    }
    return '';
  }

  Future<CaptchaChallenge> fetchCaptcha() async {
    try {
      await _prepareLogin();
      final uri = Uri.parse(captchaUrl).replace(
        queryParameters: {'time': '${clock().millisecondsSinceEpoch}'},
      );
      final response = await session.get(
        uri,
        headers: const {
          'Referer': loginPageUrl,
          'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
        },
      );
      if (response.statusCode >= 500) {
        throw const ScheduleMaintenanceException();
      }
      final contentType = (response.headers['content-type'] ?? '').toLowerCase();
      if (response.statusCode >= 400 ||
          response.bodyBytes.isEmpty ||
          contentType.contains('json') ||
          contentType.contains('html')) {
        throw const ScheduleException('验证码加载失败');
      }
      return CaptchaChallenge(uid: _csrfToken, imageBytes: response.bodyBytes);
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (_) {
      throw const ScheduleNetworkException('网络连接失败，请稍后重试');
    }
  }

  Future<void> login({
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    try {
      var csrf = captchaUid.trim();
      if (csrf.isEmpty) csrf = _csrfToken;
      if (csrf.isEmpty) {
        await _prepareLogin();
        csrf = _csrfToken;
      }

      final now = clock().millisecondsSinceEpoch;
      final keyResponse = await session.get(
        Uri.parse(publicKeyUrl).replace(queryParameters: {'time': '$now'}),
        headers: const {
          'Referer': loginPageUrl,
          'X-Requested-With': 'XMLHttpRequest',
          'Accept': 'application/json, text/javascript, */*; q=0.01',
        },
      );
      final keyBody = _decodeText(keyResponse);
      _ensureServer(keyResponse, keyBody);
      if (keyResponse.statusCode >= 400) {
        throw const LoginException('登录服务暂不可用，请稍后重试');
      }
      final decodedKey = jsonDecode(keyBody);
      final modulus = decodedKey is Map ? '${decodedKey['modulus'] ?? ''}' : '';
      final exponent =
          decodedKey is Map ? '${decodedKey['exponent'] ?? ''}' : '';
      if (modulus.isEmpty || exponent.isEmpty) {
        throw const LoginException('登录服务返回异常');
      }
      final encrypted = ZfCrypto.encryptPassword(
        password,
        modulus: modulus,
        exponent: exponent,
      );

      final response = await session.post(
        Uri.parse(loginPageUrl).replace(
          queryParameters: {'time': '${clock().millisecondsSinceEpoch}'},
        ),
        followRedirects: true,
        headers: const {'Origin': jwOrigin, 'Referer': loginPageUrl},
        form: {
          'csrftoken': csrf,
          'language': 'zh_CN',
          'ydType': '',
          'yhm': username.trim(),
          'mm': encrypted,
          'yzm': answer.trim(),
        },
      );
      final body = _decodeText(response);
      _ensureServer(response, body);

      final path = (session.lastUri?.path ?? '').toLowerCase();
      if (!path.contains('login_slogin') &&
          (path.contains('index_initmenu') ||
              path.contains('index_cxmenu') ||
              body.contains('index_initMenu'))) {
        final latest = _extractCsrf(body);
        if (latest.isNotEmpty) _csrfToken = latest;
        return;
      }
      if (_captchaRejected.hasMatch(body)) {
        throw const CaptchaRejectedException();
      }
      if (_passwordRejected.hasMatch(body)) {
        throw const PasswordRejectedException();
      }
      if (_maintenance.hasMatch(body)) {
        throw const ScheduleMaintenanceException();
      }
      // Never display a server-supplied message or retry an unknown rejection.
      throw const LoginException('登录失败，请稍后重试');
    } on ScheduleException {
      rethrow;
    } on FormatException {
      throw const LoginException('登录服务返回异常');
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (_) {
      throw const ScheduleNetworkException('网络连接失败，请稍后重试');
    }
  }

  Future<ScheduleData> fetchSchedule() async {
    try {
      final indexResponse = await session.get(
        Uri.parse(scheduleIndexUrl),
        headers: const {'Referer': _indexReferer},
      );
      final indexBody = _decodeText(indexResponse);
      final indexPath = (session.lastUri?.path ?? '').toLowerCase();
      if (indexResponse.statusCode == 901 ||
          indexResponse.statusCode == 401 ||
          indexResponse.statusCode == 403 ||
          indexPath.contains('login_slogin') ||
          (indexBody.contains('id="csrftoken"') &&
              indexBody.contains('login_slogin'))) {
        throw const ScheduleSessionExpiredException();
      }
      _ensureServer(indexResponse, indexBody);
      if (indexResponse.statusCode >= 400) {
        throw const ScheduleException('课表请求失败');
      }

      final term = _readTerm(indexBody);
      final response = await session.post(
        Uri.parse(scheduleDataUrl),
        headers: const {
          'Referer': scheduleIndexUrl,
          'Origin': jwOrigin,
          'X-Requested-With': 'XMLHttpRequest',
          'Accept': 'application/json, text/javascript, */*; q=0.01',
        },
        form: {
          'xnm': term.xnm,
          'xqm': term.xqm,
          'kzlx': 'ck',
          'xsdm': '',
          'kclbdm': '',
          'kclxdm': '',
        },
      );
      final body = _decodeText(response);
      final path = (session.lastUri?.path ?? '').toLowerCase();
      if (response.statusCode == 901 ||
          response.statusCode == 401 ||
          response.statusCode == 403 ||
          path.contains('login_slogin')) {
        throw const ScheduleSessionExpiredException();
      }
      _ensureServer(response, body);
      if (response.statusCode >= 400) {
        throw const ScheduleException('课表请求失败');
      }

      Object? decoded;
      try {
        decoded = jsonDecode(body);
      } on FormatException {
        if (body.contains('login_slogin') || body.contains('统一身份认证')) {
          throw const ScheduleSessionExpiredException();
        }
        throw const ScheduleException('课表页面异常，请稍后重试');
      }
      if (decoded is String) {
        if (decoded.contains('权限')) {
          throw const ScheduleException('当前账号没有课表查询权限');
        }
        if (_maintenance.hasMatch(decoded)) {
          throw const ScheduleMaintenanceException();
        }
        if (decoded.contains('登录') || decoded.contains('login')) {
          throw const ScheduleSessionExpiredException();
        }
        throw const ScheduleException('课表页面异常，请稍后重试');
      }
      if (decoded is! Map) {
        throw const ScheduleException('课表页面异常，请稍后重试');
      }
      final data = Map<String, dynamic>.from(decoded);

      if (_isTrue(data['xnxqsfkz'])) {
        throw const ScheduleException('当前学年学期暂未开放课表查询');
      }
      if (data['xkkg'] == false) {
        throw const ScheduleException('本学期课表尚未开放查询');
      }
      if (data['jfckbkg'] == false) {
        throw const ScheduleException('教务系统暂未开放课表查询');
      }
      final xsxx = data['xsxx'];
      if (xsxx is! Map || xsxx.isEmpty) {
        throw const ScheduleException('未查询到学籍信息，请确认教务账号是否可登录教务系统');
      }

      final campusId = _firstCampusId(data['kbList']);
      final slots = await _fetchSlots(term, campusId);
      final weekCount = await _fetchWeekCount(term);
      final semester = ScheduleParser.zhengfangSemester(xsxx);
      return ScheduleParser.parseZhengfang(
        data,
        slots: slots,
        semester: semester.isNotEmpty ? semester : _guessSemester(term),
        weekCount: weekCount,
        fetchedAt: clock(),
      );
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } on ScheduleParseException catch (error) {
      throw ScheduleException(error.message);
    } catch (_) {
      throw const ScheduleNetworkException('网络连接失败，请稍后重试');
    }
  }

  static bool _isTrue(Object? value) =>
      value == true || '$value'.toLowerCase() == 'true' || '$value' == '1';

  static String _firstCampusId(Object? kbList) {
    if (kbList is List) {
      for (final raw in kbList) {
        if (raw is Map) {
          final id = '${raw['xqh_id'] ?? ''}'.trim();
          if (id.isNotEmpty) return id;
        }
      }
    }
    return '1';
  }

  ({String xnm, String xqm}) _readTerm(String html) {
    final xnm = _selectedOption(html, 'xnm');
    final xqm = _selectedOption(html, 'xqm');
    if (xnm.isNotEmpty && xqm.isNotEmpty) return (xnm: xnm, xqm: xqm);
    final now = clock();
    final year = now.month >= 8 ? now.year : now.year - 1;
    final fallbackTerm = now.month >= 8 || now.month == 1 ? '3' : '12';
    return (
      xnm: xnm.isNotEmpty ? xnm : '$year',
      xqm: xqm.isNotEmpty ? xqm : fallbackTerm,
    );
  }

  static String _selectedOption(String html, String id) {
    final select = RegExp(
      '<select[^>]*id="$id"[^>]*>([\\s\\S]*?)</select>',
      caseSensitive: false,
    ).firstMatch(html);
    if (select == null) return '';
    final inner = select.group(1)!;
    final selected =
        RegExp(
          r'<option[^>]*selected[^>]*value="([^"]*)"',
          caseSensitive: false,
        ).firstMatch(inner) ??
        RegExp(
          r'<option[^>]*value="([^"]*)"[^>]*selected',
          caseSensitive: false,
        ).firstMatch(inner);
    if (selected != null) return selected.group(1)!.trim();
    final first = RegExp(
      r'<option[^>]*value="([^"]*)"',
      caseSensitive: false,
    ).firstMatch(inner);
    return first?.group(1)?.trim() ?? '';
  }

  static String _guessSemester(({String xnm, String xqm}) term) {
    final year = int.tryParse(
      RegExp(r'\d{4}').firstMatch(term.xnm)?.group(0) ?? '',
    );
    if (year == null) return '';
    final index = switch (term.xqm) {
      '3' || '1' => 1,
      '12' || '2' => 2,
      '16' || '3' => 3,
      _ => 1,
    };
    return '$year-${year + 1}-$index';
  }

  Future<List<ScheduleSlot>> _fetchSlots(
    ({String xnm, String xqm}) term,
    String campusId,
  ) async {
    try {
      final response = await session.post(
        Uri.parse(bellScheduleUrl),
        headers: const {
          'Referer': scheduleIndexUrl,
          'Origin': jwOrigin,
          'X-Requested-With': 'XMLHttpRequest',
        },
        form: {'xnm': term.xnm, 'xqm': term.xqm, 'xqh_id': campusId},
      );
      if (response.statusCode >= 400) return const [];
      final decoded = jsonDecode(_decodeText(response));
      if (decoded is! List) return const [];
      final slots = <ScheduleSlot>[];
      var index = 0;
      for (final raw in decoded) {
        if (raw is! Map) continue;
        index++;
        final qssj = '${raw['qssj'] ?? ''}'.trim();
        final jssj = '${raw['jssj'] ?? ''}'.trim();
        final rawLabel = '${raw['jcmc'] ?? ''}'.trim();
        final label = rawLabel.isEmpty
            ? '第$index节'
            : RegExp(r'^\d+$').hasMatch(rawLabel)
            ? '第$rawLabel节'
            : rawLabel;
        slots.add(
          ScheduleSlot(
            label: label,
            sections: [index],
            timeRange: qssj.isNotEmpty && jssj.isNotEmpty
                ? '$qssj-$jssj'
                : '',
          ),
        );
      }
      return slots;
    } catch (_) {
      return const [];
    }
  }

  Future<int> _fetchWeekCount(({String xnm, String xqm}) term) async {
    try {
      final response = await session.post(
        Uri.parse(weeksUrl),
        headers: const {
          'Referer': scheduleIndexUrl,
          'Origin': jwOrigin,
          'X-Requested-With': 'XMLHttpRequest',
        },
        form: {'xnm': term.xnm, 'xqm': term.xqm},
      );
      if (response.statusCode >= 400) return 0;
      final decoded = jsonDecode(_decodeText(response));
      return decoded is List ? decoded.length : 0;
    } catch (_) {
      return 0;
    }
  }

  // ---------------------------------------------------------------------------
  // Legacy CAS helpers. Only the original NUSTTI classroom client still calls
  // requestServiceTicket; the Zhongqiao app does not expose that feature.
  // ---------------------------------------------------------------------------

  Future<String> requestServiceTicket({
    required String service,
    required String username,
    required String password,
    required String captchaUid,
    required String answer,
  }) async {
    try {
      final serverMs = await _serverMilliseconds();
      final token = CasCrypto.rawRsaHex('lyasp$serverMs');
      final referer =
          '$casBase/lyuapServer/login?service=${Uri.encodeComponent(service)}';
      final response = await session.post(
        Uri.parse('$casBase/lyuapServer/v1/tickets'),
        followRedirects: false,
        headers: {
          'Origin': casBase,
          'Referer': referer,
          'X-Requested-With': 'XMLHttpRequest',
          'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8',
          'loginUserToken': token,
        },
        form: {
          'username': username,
          'password': CasCrypto.rawRsaHex(password),
          'service': service,
          'loginType': '',
          'id': captchaUid,
          'code': answer,
        },
      );
      final body = _decodeText(response);
      if (response.statusCode >= 500) {
        throw const ScheduleMaintenanceException();
      }
      Map<String, dynamic> decoded;
      try {
        final raw = jsonDecode(body);
        if (raw is! Map) throw const FormatException();
        decoded = Map<String, dynamic>.from(raw);
      } catch (_) {
        throw const LoginException('登录服务返回异常');
      }
      final ticket = '${decoded['ticket'] ?? ''}';
      final tgt = '${decoded['tgt'] ?? ''}';
      if (ticket.isNotEmpty) return ticket;
      if (tgt.isNotEmpty) return await _exchangeTicket(tgt, referer, service);
      final data = decoded['data'];
      final code = (data is Map ? data['code'] : null) ?? decoded['code'];
      final meta = decoded['meta'];
      final message =
          '${(meta is Map ? meta['message'] : null) ?? decoded['message'] ?? ''}';
      if (code == 'PASSERROR' ||
          RegExp(r'密码.{0,5}(错误|不正确)').hasMatch(message)) {
        throw const PasswordRejectedException();
      }
      if (code == 'CODEFALSE' ||
          RegExp(r'验证码.{0,5}(错误|失效|过期|不正确)').hasMatch(message)) {
        throw const CaptchaRejectedException();
      }
      if (message.contains('维护') || code == 'MAINTENANCE') {
        throw const ScheduleMaintenanceException();
      }
      throw const LoginException('登录失败，请稍后重试');
    } on ScheduleException {
      rethrow;
    } on TimeoutException {
      throw const ScheduleNetworkException('连接超时，请稍后重试');
    } catch (_) {
      throw const ScheduleNetworkException('网络连接失败，请稍后重试');
    }
  }

  Future<String> _exchangeTicket(
    String tgt,
    String referer,
    String service,
  ) async {
    final response = await session.post(
      Uri.parse('$casBase/lyuapServer/v1/tickets/${Uri.encodeComponent(tgt)}'),
      followRedirects: false,
      headers: {'Referer': referer},
      form: {'service': service},
    );
    final body = _decodeText(response);
    final location = response.headers['location'] ?? '';
    final match =
        RegExp(r'ST-[A-Za-z0-9._-]+').firstMatch(location) ??
        RegExp(r'ST-[A-Za-z0-9._-]+').firstMatch(body);
    if (match == null) {
      throw const LoginException('换取登录票据失败');
    }
    return match.group(0)!;
  }

  Future<int> _serverMilliseconds() async {
    final response = await session.get(Uri.parse('$casBase/'));
    final date = parseHttpDate(response.headers['date']);
    return (date ?? DateTime.now()).millisecondsSinceEpoch;
  }
}
