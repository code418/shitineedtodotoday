import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snitd/features/schedule/application/schedule_providers.dart';
import 'package:snitd/features/tasks/application/tasks_providers.dart';
import 'package:snitd/features/tasks/domain/scheduling/recurrence.dart';
import 'package:snitd/features/tasks/domain/scheduling/task_occurrence.dart';
import 'package:snitd/features/tasks/domain/task.dart';

void main() {
  test('offers missed chores once, as carried onto today', () async {
    // Friday 3 July 2026: Monday's chore was never touched.
    Task task(String id, int weekday, DateTime createdAt) => Task(
      id: id,
      ownerId: 'u1',
      title: id,
      recurrence: Recurrence.strict(weekdays: [weekday]),
      createdAt: createdAt,
      updatedAt: DateTime(2026),
    );
    final container = ProviderContainer(
      overrides: [
        clockProvider.overrideWithValue(() => DateTime(2026, 7, 3, 10)),
        tasksProvider.overrideWith(
          (ref) => Stream.value([
            task('missed', DateTime.monday, DateTime(2026)),
            task('tomorrow', DateTime.saturday, DateTime(2026, 7)),
          ]),
        ),
        occurrencesProvider.overrideWith(
          (ref) => Stream.value(const <TaskOccurrence>[]),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(spreadableOccurrencesProvider, (_, _) {});
    await container.read(tasksProvider.future);
    await container.read(occurrencesProvider.future);

    final offered = {
      for (final o in container.read(spreadableOccurrencesProvider))
        o.id: o.scheduledDate,
    };
    expect(offered, {
      'missed_2026-06-29': DateTime(2026, 7, 3),
      'tomorrow_2026-07-04': DateTime(2026, 7, 4),
      // Next Monday's own turn, inside the seven days.
      'missed_2026-07-06': DateTime(2026, 7, 6),
    });
  });
}
