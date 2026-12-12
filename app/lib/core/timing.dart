/// Opt in with --dart-define=DASHBOARD_TIMINGS=true. Only fixed stage names,
/// command types and elapsed times belong here. Never log paths or payloads.
class DashboardTiming {
  static const enabled = bool.fromEnvironment('DASHBOARD_TIMINGS');
  static final _clock = Stopwatch()..start();

  static void mark(String stage, [Stopwatch? duration]) {
    if (!enabled) return;
    final elapsed = _clock.elapsedMilliseconds;
    final detail = duration == null
        ? ''
        : ' durationUs=${duration.elapsedMicroseconds}';
    // ignore: avoid_print
    print('DashboardTiming tMs=$elapsed $stage$detail');
  }
}
