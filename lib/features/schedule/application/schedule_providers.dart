import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../tasks/application/tasks_providers.dart';
import '../../tasks/domain/scheduling/forgiving_scheduler.dart' show dateOnly;
import '../../tasks/domain/scheduling/task_occurrence.dart';
import '../../tasks/domain/task.dart';
import '../domain/agenda.dart';

/// The current week's agenda: 7 [AgendaDay]s from Monday to Sunday.
final weekAgendaProvider = Provider<List<AgendaDay>>((ref) {
  final tasks = ref.watch(tasksProvider).value ?? const <Task>[];
  final existing =
      ref.watch(occurrencesProvider).value ?? const <TaskOccurrence>[];
  final now = ref.watch(clockProvider)();
  return buildWeekAgenda(
    scheduler: ref.watch(schedulerProvider),
    tasks: tasks,
    existing: existing,
    weekStart: weekStartFor(now),
  );
});

/// The open chores "spread it out" may move, over the week starting today:
/// today's checklist, including anything missed and carried onto it, then the
/// following six days so the balancer can see the load already on them.
final spreadableOccurrencesProvider = Provider<List<TaskOccurrence>>((ref) {
  final checklist = ref.watch(todayChecklistProvider);
  final upcoming = buildWeekAgenda(
    scheduler: ref.watch(schedulerProvider),
    tasks: ref.watch(tasksProvider).value ?? const <Task>[],
    existing: ref.watch(occurrencesProvider).value ?? const <TaskOccurrence>[],
    weekStart: dateOnly(ref.watch(clockProvider)()),
  ).skip(1);
  return [
    ...checklist.where((o) => o.isOpen),
    for (final day in upcoming) ...day.occurrences.where((o) => o.isOpen),
  ];
});
