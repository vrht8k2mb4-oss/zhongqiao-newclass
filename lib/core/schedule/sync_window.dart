/// The academic system (jw.shzq.edu.cn) stays reachable at night: during
/// testing the login page, captcha, public key and login POST all answered
/// normally around 23:44 Beijing time, and the school publishes no nightly
/// maintenance window. Syncing is therefore allowed at any hour instead of
/// keeping NUSTTI's 21:00–06:00 pause.
abstract final class ScheduleWindow {
  static const _offset = Duration(hours: 8);
  static const message = '教务同步暂时不可用，请稍后重试';

  static bool paused(DateTime instant) => false;

  static Duration untilMorning(DateTime instant) {
    final local = instant.toUtc().add(_offset);
    final day = local.day + (local.hour >= 6 ? 1 : 0);
    return DateTime.utc(local.year, local.month, day, 6).difference(local);
  }
}
