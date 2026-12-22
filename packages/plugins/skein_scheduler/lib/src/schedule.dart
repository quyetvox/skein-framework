/// Pure-Dart 5-field UTC cron expression parser (`minute hour dom month dow`).
///
/// Supports `*`, single values (`5`), ranges (`1-5`), steps (`*/15`, `1-10/2`),
/// and comma-separated lists (`0,30`). Day-of-week uses `0`–`6` (Sunday=`0`,
/// also accepting `7` as Sunday).
class CronSchedule {
  CronSchedule._({
    required this.expression,
    required this.minutes,
    required this.hours,
    required this.daysOfMonth,
    required this.months,
    required this.daysOfWeek,
  });

  /// Parses a standard 5-field cron [expression].
  factory CronSchedule.parse(String expression) {
    final trimmed = expression.trim();
    final fields = trimmed.split(RegExp(r'\s+'));
    if (fields.length != 5) {
      throw ArgumentError.value(
        expression,
        'expression',
        'Cron expression must have exactly 5 fields: minute hour dom month dow.',
      );
    }

    return CronSchedule._(
      expression: trimmed,
      minutes: _parseField(fields[0], 0, 59, 'minute'),
      hours: _parseField(fields[1], 0, 23, 'hour'),
      daysOfMonth: _parseField(fields[2], 1, 31, 'day-of-month'),
      months: _parseField(fields[3], 1, 12, 'month'),
      daysOfWeek: _parseField(fields[4], 0, 7, 'day-of-week', wrapSunday: true),
    );
  }

  /// Original normalized expression.
  final String expression;

  /// Allowed minutes (`0`–`59`).
  final Set<int> minutes;

  /// Allowed hours (`0`–`23`).
  final Set<int> hours;

  /// Allowed days of month (`1`–`31`).
  final Set<int> daysOfMonth;

  /// Allowed months (`1`–`12`).
  final Set<int> months;

  /// Allowed days of week (`0`–`6`, Sunday=`0`).
  final Set<int> daysOfWeek;

  /// Returns `true` if [utc] matches all 5 cron fields (seconds ignored).
  bool matches(DateTime utc) {
    final t = utc.toUtc();
    final dow = t.weekday % 7; // DateTime.sunday == 7 -> 0
    return minutes.contains(t.minute) &&
        hours.contains(t.hour) &&
        daysOfMonth.contains(t.day) &&
        months.contains(t.month) &&
        daysOfWeek.contains(dow);
  }

  /// Computes the next UTC [DateTime] strictly after [from] matching this
  /// schedule (rounded to the start of the minute).
  ///
  /// Searches up to 4 years ahead before throwing [StateError] for impossible
  /// calendar combinations (such as February 31).
  DateTime nextAfter(DateTime from) {
    final utc = from.toUtc();
    var candidate = DateTime.utc(
      utc.year,
      utc.month,
      utc.day,
      utc.hour,
      utc.minute,
    ).add(const Duration(minutes: 1));

    final maxYear = utc.year + 4;
    while (candidate.year <= maxYear) {
      if (!months.contains(candidate.month)) {
        candidate = DateTime.utc(candidate.year, candidate.month + 1, 1);
        continue;
      }
      if (!daysOfMonth.contains(candidate.day) ||
          !daysOfWeek.contains(candidate.weekday % 7)) {
        candidate = DateTime.utc(
          candidate.year,
          candidate.month,
          candidate.day + 1,
        );
        continue;
      }
      if (!hours.contains(candidate.hour)) {
        candidate = DateTime.utc(
          candidate.year,
          candidate.month,
          candidate.day,
          candidate.hour + 1,
        );
        continue;
      }
      if (!minutes.contains(candidate.minute)) {
        candidate = candidate.add(const Duration(minutes: 1));
        continue;
      }
      return candidate;
    }

    throw StateError(
      'Cron expression "$expression" has no matching UTC occurrence within 4 years.',
    );
  }

  static Set<int> _parseField(
    String raw,
    int min,
    int max,
    String label, {
    bool wrapSunday = false,
  }) {
    final result = <int>{};
    for (final part in raw.split(',')) {
      if (part.isEmpty) {
        throw ArgumentError('Invalid empty segment in $label field "$raw".');
      }
      final stepSplit = part.split('/');
      if (stepSplit.length > 2) {
        throw ArgumentError('Invalid step syntax in $label field "$part".');
      }
      final rangePart = stepSplit[0];
      final step = stepSplit.length == 2 ? int.tryParse(stepSplit[1]) : 1;
      if (step == null || step <= 0) {
        throw ArgumentError('Invalid step in $label field "$part".');
      }

      int start;
      int end;
      if (rangePart == '*') {
        start = min;
        end = max;
      } else if (rangePart.contains('-')) {
        final bounds = rangePart.split('-');
        if (bounds.length != 2) {
          throw ArgumentError('Invalid range in $label field "$part".');
        }
        final s = int.tryParse(bounds[0]);
        final e = int.tryParse(bounds[1]);
        if (s == null || e == null || s < min || e > max || s > e) {
          throw ArgumentError(
            'Range out of bounds ($min-$max) in $label field "$part".',
          );
        }
        start = s;
        end = e;
      } else {
        final value = int.tryParse(rangePart);
        if (value == null || value < min || value > max) {
          throw ArgumentError(
            'Value out of bounds ($min-$max) in $label field "$part".',
          );
        }
        start = value;
        end = stepSplit.length == 2 ? max : value;
      }

      for (var v = start; v <= end; v += step) {
        result.add(wrapSunday && v == 7 ? 0 : v);
      }
    }
    return result;
  }
}
