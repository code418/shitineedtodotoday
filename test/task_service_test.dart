import 'package:flutter_test/flutter_test.dart';
import 'package:snitd/features/tasks/application/task_service.dart';
import 'package:snitd/features/tasks/data/occurrence_repository.dart';
import 'package:snitd/features/tasks/data/task_repository.dart';
import 'package:snitd/features/tasks/domain/scheduling/recurrence.dart';
import 'package:snitd/features/tasks/domain/scheduling/task_occurrence.dart';
import 'package:snitd/features/tasks/domain/task.dart';
import 'package:snitd/features/tasks/domain/task_suggestion.dart';

import 'occurrence_service_test.dart' show FakeOccurrenceRepository;

/// An occurrence repo whose cascade delete fails — to prove ordering.
class _CascadeThrowsOccurrenceRepository implements OccurrenceRepository {
  @override
  Stream<List<TaskOccurrence>> watchOccurrences(String ownerId) =>
      Stream.value(const <TaskOccurrence>[]);

  @override
  Future<void> upsert(String ownerId, TaskOccurrence occurrence) async {}

  @override
  Future<void> delete(String ownerId, String occurrenceId) async {}

  @override
  Future<void> deleteForTask(String ownerId, String taskId) async =>
      throw Exception('cascade failed');
}

class FakeTaskRepository implements TaskRepository {
  final Map<String, Task> store = {};
  int _seq = 0;

  @override
  Stream<List<Task>> watchTasks(String ownerId) =>
      Stream.value(store.values.where((t) => t.ownerId == ownerId).toList());

  @override
  Future<void> upsert(Task task) async => store[task.id] = task;

  @override
  Future<void> delete(String ownerId, String taskId) async =>
      store.remove(taskId);

  @override
  String newId(String ownerId) => 'task-${_seq++}';

  @override
  Future<List<Task>> fetchTasksFromServer(String ownerId) =>
      watchTasks(ownerId).first;
}

void main() {
  late FakeTaskRepository repo;
  late FakeOccurrenceRepository occRepo;
  late TaskService service;
  final clock = DateTime(2026, 6, 29, 9);

  setUp(() {
    repo = FakeTaskRepository();
    occRepo = FakeOccurrenceRepository();
    service = TaskService(
      repository: repo,
      occurrences: occRepo,
      ownerId: 'u1',
      now: () => clock,
    );
  });

  test('addTask persists a trimmed, owned, timestamped task', () async {
    final task = await service.addTask(
      title: '  Wash bedding  ',
      recurrence: const Recurrence.strict(weekdays: [DateTime.wednesday]),
      category: 'Kitchen & Bedding',
      estimatedEffortMinutes: 10,
    );
    expect(task.id, 'task-0');
    expect(task.title, 'Wash bedding');
    expect(task.ownerId, 'u1');
    expect(task.category, 'Kitchen & Bedding');
    expect(task.estimatedEffortMinutes, 10);
    expect(task.createdAt, clock);
    expect(task.updatedAt, clock);
    expect(repo.store['task-0'], task);
  });

  test('addFromSuggestion materialises a starter into a real task', () async {
    const suggestion = TaskSuggestion(
      key: 'wed-wash-bedding',
      title: 'Wash bedding',
      category: 'Kitchen & Bedding',
      weekday: DateTime.wednesday,
      estimatedEffortMinutes: 10,
    );
    final task = await service.addFromSuggestion(suggestion);
    expect(task.title, 'Wash bedding');
    expect(task.recurrence, isA<StrictRecurrence>());
    expect(repo.store.values, contains(task));
  });

  test('updateTask re-stamps updatedAt and persists', () async {
    final created = await service.addTask(
      title: 'Vacuum',
      recurrence: const Recurrence.flexible(),
    );
    final later = DateTime(2026, 6, 30, 9);
    final s2 = TaskService(
      repository: repo,
      occurrences: occRepo,
      ownerId: 'u1',
      now: () => later,
    );
    final updated = await s2.updateTask(
      created.copyWith(title: 'Vacuum lounge'),
    );
    expect(updated.title, 'Vacuum lounge');
    expect(updated.updatedAt, later);
    expect(repo.store[created.id]!.title, 'Vacuum lounge');
  });

  group('updateTask with a changed recurrence', () {
    // A Monday task whose instances were acted on: one dragged to Wednesday
    // (rescheduled, pinned), one un-ticked back to pending, one done, one
    // skipped — plus another task's open occurrence that must be left alone.
    late Task bins;
    setUp(() async {
      bins = await service.addTask(
        title: 'Bins',
        recurrence: const Recurrence.strict(weekdays: [DateTime.monday]),
      );
      for (final o in [
        TaskOccurrence(
          id: '${bins.id}_2026-06-29',
          taskId: bins.id,
          scheduledDate: DateTime(2026, 7, 1),
          status: OccurrenceStatus.rescheduled,
          originalDate: DateTime(2026, 6, 29),
          pinned: true,
        ),
        TaskOccurrence(
          id: '${bins.id}_2026-07-06',
          taskId: bins.id,
          scheduledDate: DateTime(2026, 7, 6),
        ),
        TaskOccurrence(
          id: '${bins.id}_2026-06-22',
          taskId: bins.id,
          scheduledDate: DateTime(2026, 6, 22),
          status: OccurrenceStatus.done,
          completedAt: DateTime(2026, 6, 22, 9),
          actualDurationMinutes: 5,
        ),
        TaskOccurrence(
          id: '${bins.id}_2026-06-15',
          taskId: bins.id,
          scheduledDate: DateTime(2026, 6, 15),
          status: OccurrenceStatus.skipped,
        ),
        TaskOccurrence(
          id: 'other_2026-06-29',
          taskId: 'other',
          scheduledDate: DateTime(2026, 6, 29),
        ),
      ]) {
        occRepo.store[o.id] = o;
      }
    });

    test('drops the old schedule\'s OPEN instances, keeps history', () async {
      await service.updateTask(
        bins.copyWith(
          recurrence: const Recurrence.strict(weekdays: [DateTime.tuesday]),
        ),
        previous: bins,
        history: occRepo.store.values.toList(),
      );

      // The dragged-to-Wednesday and un-ticked Monday instances belonged to
      // the Monday schedule: left alone they'd keep showing (and carrying
      // forward, and nudging) beside the new Tuesday ones.
      expect(occRepo.store.keys, {
        '${bins.id}_2026-06-22',
        '${bins.id}_2026-06-15',
        'other_2026-06-29',
      });
      expect(
        repo.store[bins.id]!.recurrence,
        const Recurrence.strict(weekdays: [DateTime.tuesday]),
      );
      expect(repo.store[bins.id]!.recurrenceSince, clock);
    });

    test('an edit that keeps the recurrence touches no occurrences', () async {
      final before = Map.of(occRepo.store);
      await service.updateTask(
        bins.copyWith(title: 'Put the bins out'),
        previous: bins,
        history: occRepo.store.values.toList(),
      );
      expect(occRepo.store, before);
      expect(repo.store[bins.id]!.title, 'Put the bins out');
      expect(repo.store[bins.id]!.recurrenceSince, isNull);
    });
  });

  test('deleteTask removes the task and cascades its occurrences', () async {
    final created = await service.addTask(
      title: 'Bins',
      recurrence: const Recurrence.flexible(),
    );
    // Seed two occurrences for this task and one for an unrelated task.
    occRepo.store['o1'] = TaskOccurrence(
      id: 'o1',
      taskId: created.id,
      scheduledDate: clock,
    );
    occRepo.store['o2'] = TaskOccurrence(
      id: 'o2',
      taskId: created.id,
      scheduledDate: clock,
    );
    occRepo.store['other'] = TaskOccurrence(
      id: 'other',
      taskId: 'keep-me',
      scheduledDate: clock,
    );

    await service.deleteTask(created.id);

    expect(repo.store, isEmpty);
    expect(occRepo.store.keys, [
      'other',
    ], reason: 'the task\'s occurrences are cascaded; others remain');
  });

  test(
    'deleteTask removes occurrences before the task (cascade-first)',
    () async {
      final created = await service.addTask(
        title: 'Bins',
        recurrence: const Recurrence.flexible(),
      );

      final svc = TaskService(
        repository: repo,
        occurrences: _CascadeThrowsOccurrenceRepository(),
        ownerId: 'u1',
        now: () => clock,
      );

      await expectLater(svc.deleteTask(created.id), throwsException);
      // Occurrences are removed first, so a failed cascade leaves the task
      // intact (retryable) rather than deleting it and orphaning its occurrences.
      expect(repo.store.containsKey(created.id), isTrue);
    },
  );
}
