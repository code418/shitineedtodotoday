import '../task.dart';
import 'recurrence.dart';
import 'scheduler.dart';
import 'task_occurrence.dart';

/// Strips a [DateTime] to its local calendar day (midnight).
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Adds [days] calendar days to [day] via the date constructor.
///
/// DST-safe: `Duration(days:)` shifts a fixed 24h, so across a daylight-saving
/// transition it lands at 23:00/01:00 on the wrong calendar day, which then
/// fails exact-equality and map-key comparisons against local-midnight dates.
/// The constructor normalises to local midnight on the correct calendar day
/// (and rolls month/year boundaries).
DateTime addDays(DateTime day, int days) =>
    DateTime(day.year, day.month, day.day + days);

/// Deterministic id for the occurrence of [taskId] on [day] — lets us
/// regenerate the same checklist idempotently and dedupe against persisted
/// occurrences.
String occurrenceId(String taskId, DateTime day) {
  final d = dateOnly(day);
  final y = d.year.toString().padLeft(4, '0');
  final m = d.month.toString().padLeft(2, '0');
  final dd = d.day.toString().padLeft(2, '0');
  return '${taskId}_$y-$m-$dd';
}

/// The forgiving scheduling engine — the real implementation of [Scheduler].
///
/// Pure and deterministic (no clock or randomness of its own): every method
/// takes the dates it needs, so the whole engine is trivially testable.
///
/// - **Strict** recurrences materialise on their exact days (weekdays, the Nth
///   of the month — clamped to the last day for short months, or a one-off
///   date).
/// - **Flexible** recurrences float within their period: the occurrence is
///   anchored to evenly-spaced day(s) inside the current period and may slide
///   within that window (see [rescheduleMissed]) before it is considered
///   overdue. Seasonal anchors ("every summer") land on the first day of the
///   season (northern-hemisphere months).
/// - A **new** flexible task is also due on the day it's added, so it shows up
///   straight away instead of waiting for the next period's anchor.
/// - A **missed** day is carried onto today until the task is done, skipped or
///   next due. Only the latest missed day counts, so nothing stacks up.
///
/// `functions/src/reminder.ts` mirrors these rules: change both together.
class ForgivingScheduler implements Scheduler {
  const ForgivingScheduler();

  @override
  List<TaskOccurrence> buildToday({
    required List<Task> tasks,
    required DateTime today,
    List<TaskOccurrence> existing = const <TaskOccurrence>[],
    bool carryOverdue = false,
  }) {
    final day = dateOnly(today);
    final result = <TaskOccurrence>[];
    final claimed = <String>{};

    // 1. Keep occurrences already persisted for today in the claimed set so we
    //    never regenerate them; only add to result if not skipped (skipped =
    //    "not today" → hidden from checklist but not re-created).
    for (final occ in existing) {
      if (dateOnly(occ.scheduledDate) == day) {
        claimed.add(occ.taskId);
        if (occ.status != OccurrenceStatus.skipped) {
          result.add(occ);
        }
      }
    }

    // 1b. Forgiving carry-forward: open occurrences (pending/rescheduled) left
    //     on past days resurface on today instead of being stranded — the
    //     "neatly reschedules instead of letting work pile up" promise. Only
    //     when building the *actual* today ([carryOverdue]); the week agenda
    //     leaves past days where they are. Earliest-first so the oldest slip is
    //     the one carried, and only one per task (claimed) to avoid stacking.
    if (carryOverdue) {
      final overdue =
          existing
              .where((o) => o.isOpen && dateOnly(o.scheduledDate).isBefore(day))
              .toList()
            ..sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));
      for (final occ in overdue) {
        if (claimed.contains(occ.taskId)) continue;
        claimed.add(occ.taskId);
        result.add(
          occ.copyWith(
            scheduledDate: day,
            status: OccurrenceStatus.rescheduled,
            originalDate: occ.originalDate ?? occ.scheduledDate,
            windowEnd: occ.windowEnd ?? _dayBeforeNextDue(tasks, occ, day),
          ),
        );
      }
    }

    // Build a set of all existing occurrence ids so we can skip regeneration for
    // tasks whose cycle-occurrence was moved to another day (same id, different
    // scheduledDate).  The claimed set above only catches same-day occurrences.
    final existingIds = {for (final o in existing) o.id};

    // 2. Materialise fresh, pending occurrences for active tasks that fall on
    //    today and aren't already represented.
    for (final task in tasks) {
      if (!task.isActive) continue;
      if (claimed.contains(task.id)) continue;
      if (!_isDue(task, day)) continue;
      // If this cycle's deterministic occurrence already exists (possibly on a
      // different day after a reschedule), don't regenerate it here.
      final id = occurrenceId(task.id, day);
      if (existingIds.contains(id)) continue;
      final window = _windowFor(task.recurrence, day);
      result.add(
        TaskOccurrence(
          id: id,
          taskId: task.id,
          scheduledDate: day,
          originalDate: day,
          windowStart: window?.$1,
          windowEnd: window?.$2,
        ),
      );
    }

    // 3. Carry forward the latest day a task was due and nobody touched. Those
    //    were never persisted (rows exist only once acted on), so step 1b can't
    //    see them; without this an ignored chore would vanish until next due.
    if (carryOverdue) {
      final rowsByTask = <String, List<TaskOccurrence>>{};
      for (final o in existing) {
        (rowsByTask[o.taskId] ??= []).add(o);
      }
      for (final task in tasks) {
        if (!task.isActive || claimed.contains(task.id)) continue;
        if (_isDue(task, day)) continue;
        final missed = _lastDueBefore(task, day);
        if (missed == null) continue;
        final id = occurrenceId(task.id, missed);
        final rows = rowsByTask[task.id] ?? const <TaskOccurrence>[];
        if (rows.any((o) => o.id == id || _covers(o, missed, day))) continue;
        result.add(
          TaskOccurrence(
            id: id,
            taskId: task.id,
            scheduledDate: day,
            originalDate: missed,
            status: OccurrenceStatus.rescheduled,
            windowStart: missed,
            windowEnd: _dayBefore(_nextDueAfter(task, day)),
          ),
        );
      }
    }

    return result;
  }

  @override
  TaskOccurrence rescheduleMissed({
    required Task task,
    required TaskOccurrence missed,
    required DateTime now,
  }) {
    final today = dateOnly(now);
    final original = missed.originalDate ?? missed.scheduledDate;
    final recurrence = task.recurrence;

    final DateTime next;
    if (recurrence is FlexibleRecurrence) {
      // Slide forward a day, never into the past; clamp at the window end so an
      // overdue task settles on its last allowed day rather than stacking.
      final slid = addDays(dateOnly(missed.scheduledDate), 1);
      var candidate = slid.isAfter(today) ? slid : today;
      final end = missed.windowEnd;
      if (end != null && candidate.isAfter(dateOnly(end))) {
        candidate = dateOnly(end);
      }
      next = candidate;
    } else {
      // Strict: roll forward to the next matching day strictly after today,
      // so we don't stack a duplicate on a day that already has this task.
      next =
          _nextStrictOnOrAfter(recurrence, addDays(today, 1)) ??
          addDays(today, 1);
    }

    return missed.copyWith(
      scheduledDate: next,
      status: OccurrenceStatus.rescheduled,
      originalDate: original,
    );
  }

  // ── due days ───────────────────────────────────────────────────────────────

  /// Whether [task] is due on [day]: its recurrence lands there, or it's a
  /// flexible task on the day it was added. Never before the schedule began.
  bool _isDue(Task task, DateTime day) {
    final created = dateOnly(task.createdAt);
    final since = _scheduleStart(task);
    if (day.isBefore(since)) return false;
    if (_occursOn(task.recurrence, day)) return true;
    return day == created && _startsOnDayAdded(task.recurrence, day);
  }

  DateTime _scheduleStart(Task task) {
    final created = dateOnly(task.createdAt);
    final changed = task.recurrenceSince;
    if (changed == null) return created;
    final since = dateOnly(changed);
    return since.isAfter(created) ? since : created;
  }

  /// Flexible tasks start at once, except a seasonal one added out of season.
  bool _startsOnDayAdded(Recurrence recurrence, DateTime day) {
    if (recurrence is! FlexibleRecurrence) return false;
    final season = recurrence.season;
    if (season == null) return true;
    final (start, end) = _seasonBounds(season, day);
    return !day.isBefore(start) && !day.isAfter(end);
  }

  /// The latest day before [day] that [task] was due, or null. Looks back a
  /// year, which covers every repeating pattern; a one-off has just one day.
  DateTime? _lastDueBefore(Task task, DateTime day) {
    if (task.recurrence case StrictRecurrence(:final exactDate?)) {
      final due = dateOnly(exactDate);
      return due.isBefore(day) && _isDue(task, due) ? due : null;
    }
    final since = _scheduleStart(task);
    var cursor = addDays(day, -1);
    for (var i = 0; i < 366 && !cursor.isBefore(since); i++) {
      if (_isDue(task, cursor)) return cursor;
      cursor = addDays(cursor, -1);
    }
    return null;
  }

  DateTime? _nextDueAfter(Task task, DateTime day) {
    if (task.recurrence case StrictRecurrence(:final exactDate?)) {
      final due = dateOnly(exactDate);
      return due.isAfter(day) ? due : null;
    }
    var cursor = addDays(day, 1);
    for (var i = 0; i < 366; i++) {
      if (_isDue(task, cursor)) return cursor;
      cursor = addDays(cursor, 1);
    }
    return null;
  }

  DateTime? _dayBefore(DateTime? day) => day == null ? null : addDays(day, -1);

  DateTime? _dayBeforeNextDue(
    List<Task> tasks,
    TaskOccurrence occurrence,
    DateTime day,
  ) {
    for (final task in tasks) {
      if (task.id == occurrence.taskId) {
        return _dayBefore(_nextDueAfter(task, day));
      }
    }
    return null;
  }

  /// Whether [row], from another cycle, already stands in for the one missed on
  /// [missed]: it was dealt with since then, or an older slip is still planned.
  /// A *later* cycle dragged about in the future doesn't count.
  bool _covers(TaskOccurrence row, DateTime missed, DateTime today) {
    final scheduled = dateOnly(row.scheduledDate);
    if (scheduled.isBefore(missed)) return false;
    if (!scheduled.isAfter(today)) return true;
    return !dateOnly(row.originalDate ?? row.scheduledDate).isAfter(today);
  }

  // ── recurrence evaluation ──────────────────────────────────────────────────

  bool _occursOn(Recurrence recurrence, DateTime day) {
    switch (recurrence) {
      case StrictRecurrence(
        :final weekdays,
        :final dayOfMonth,
        :final exactDate,
      ):
        if (exactDate != null) return dateOnly(exactDate) == day;
        if (dayOfMonth != null) {
          final dim = _daysInMonth(day.year, day.month);
          final target = dayOfMonth > dim ? dim : dayOfMonth;
          return day.day == target;
        }
        return weekdays.contains(day.weekday);
      case FlexibleRecurrence():
        return _flexibleOccursOn(recurrence, day);
    }
  }

  bool _flexibleOccursOn(FlexibleRecurrence r, DateTime day) {
    if (r.season != null) return _isSeasonStart(r.season!, day);
    final (start, end) = _periodBounds(r.period, day);
    // Round hours/24 rather than inDays: a span between two local midnights that
    // crosses a DST change is 23h or 25h short/long, which would truncate.
    final lengthDays = (end.difference(start).inHours / 24).round() + 1;
    final times = r.timesPerPeriod.clamp(1, lengthDays);
    for (var i = 0; i < times; i++) {
      final offset = (i * lengthDays / times).floor();
      if (addDays(start, offset) == day) return true;
    }
    return false;
  }

  /// The slide window for a freshly-materialised occurrence, or null for strict
  /// recurrences (which don't float).
  (DateTime, DateTime)? _windowFor(Recurrence recurrence, DateTime day) {
    if (recurrence is! FlexibleRecurrence) return null;
    if (recurrence.season != null) {
      return _seasonBounds(recurrence.season!, day);
    }
    final (start, end) = _periodBounds(recurrence.period, day);
    if (recurrence.windowDays > 0) {
      final capped = addDays(day, recurrence.windowDays);
      return (day, capped.isBefore(end) ? capped : end);
    }
    return (day, end);
  }

  DateTime? _nextStrictOnOrAfter(Recurrence recurrence, DateTime from) {
    if (recurrence is! StrictRecurrence) return null;
    var cursor = dateOnly(from);
    // Bounded search: covers a full year for weekday/day-of-month patterns and
    // any future one-off date within range.
    for (var i = 0; i < 366; i++) {
      if (_occursOn(recurrence, cursor)) return cursor;
      cursor = addDays(cursor, 1);
    }
    return null;
  }

  // ── period maths ───────────────────────────────────────────────────────────

  /// Inclusive [start, end] day bounds of the [period] containing [day].
  (DateTime, DateTime) _periodBounds(FrequencyPeriod period, DateTime day) {
    switch (period) {
      case FrequencyPeriod.day:
        return (day, day);
      case FrequencyPeriod.week:
        final start = addDays(day, -(day.weekday - 1)); // Monday
        return (start, addDays(start, 6));
      case FrequencyPeriod.month:
        final start = DateTime(day.year, day.month);
        final end = DateTime(
          day.year,
          day.month,
          _daysInMonth(day.year, day.month),
        );
        return (start, end);
      case FrequencyPeriod.year:
        return (DateTime(day.year), DateTime(day.year, 12, 31));
    }
  }

  /// Northern-hemisphere season month ranges; seasonal tasks anchor to the
  /// first day of the season and may slide across it.
  (DateTime, DateTime) _seasonBounds(Season season, DateTime day) {
    final (startMonth, endMonth) = switch (season) {
      Season.spring => (3, 5),
      Season.summer => (6, 8),
      Season.autumn => (9, 11),
      Season.winter => (12, 2),
    };
    if (season == Season.winter) {
      // December through February; January and February belong to the winter
      // that began the year before.
      final year = day.month <= 2 ? day.year - 1 : day.year;
      final start = DateTime(year, 12);
      final end = DateTime(year + 1, 2, _daysInMonth(year + 1, 2));
      return (start, end);
    }
    final start = DateTime(day.year, startMonth);
    final end = DateTime(day.year, endMonth, _daysInMonth(day.year, endMonth));
    return (start, end);
  }

  bool _isSeasonStart(Season season, DateTime day) {
    final startMonth = switch (season) {
      Season.spring => 3,
      Season.summer => 6,
      Season.autumn => 9,
      Season.winter => 12,
    };
    return day.month == startMonth && day.day == 1;
  }

  int _daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;
}
