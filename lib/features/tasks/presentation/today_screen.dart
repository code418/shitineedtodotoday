import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router.dart';
import '../../../core/analytics/analytics_service.dart';
import '../../../core/design/design.dart';
import '../../../core/firebase/firebase_providers.dart';
import '../../../core/util/date_labels.dart';
import '../../schedule/application/schedule_providers.dart';
import '../../settings/application/settings_providers.dart';
import '../application/occurrence_service.dart';
import '../application/tasks_providers.dart';
import '../domain/scheduling/task_occurrence.dart';
import '../domain/task_suggestion.dart';
import 'log_duration_sheet.dart';
import 'task_composer_sheet.dart';
import 'widgets/task_item.dart';

/// Shows a brief snackbar — used for action feedback and gentle errors.
void _snack(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// The home screen: today's checklist + the add-task FAB.
class TodayScreen extends ConsumerWidget {
  const TodayScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checklist = ref.watch(todayChecklistProvider);
    final firebaseReady = ref.watch(firebaseReadyProvider);
    final strings = ref.watch(appStringsProvider);
    final todayLoad = ref.watch(todayLoadProvider);
    final budget = ref.watch(dailyEnergyBudgetProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(strings.todayTitle),
        actions: [
          // One chore at a time, for days when the whole list is too much.
          if (checklist.any((o) => o.isOpen))
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.x2),
              child: AppIconButton(
                icon: AppIcons.focus,
                tooltip: strings.focusAction,
                onPressed: () => context.push(Routes.focus),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          if (!firebaseReady)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppLayout.screenPad,
                0,
                AppLayout.screenPad,
                AppSpacing.x2,
              ),
              child: AppBanner(
                message: strings.firebaseNotConfigured,
                tone: AppBannerTone.offline,
              ),
            ),
          Expanded(
            child: checklist.isEmpty
                ? const _EmptyStateWithSuggestions()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppLayout.screenPad,
                          AppSpacing.x3,
                          AppLayout.screenPad,
                          0,
                        ),
                        child: AppProgressMeter(
                          value: todayLoad.toDouble(),
                          max: budget.toDouble(),
                          label: strings.todaysLoad,
                        ),
                      ),
                      if (todayLoad > budget)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppLayout.screenPad,
                            AppSpacing.x2,
                            AppLayout.screenPad,
                            0,
                          ),
                          child: AppBanner(
                            tone: AppBannerTone.gentle,
                            message: strings.overBudgetTitle,
                            action: AppButton(
                              label: strings.spreadAction,
                              variant: AppButtonVariant.tonal,
                              size: AppButtonSize.sm,
                              onPressed: () async {
                                final svc = ref.read(occurrenceServiceProvider);
                                if (svc == null) return;
                                // Pass the whole week's open occurrences so the
                                // rebalancer knows about existing load on future
                                // days and doesn't over-fill them.
                                final week = ref.read(weekAgendaProvider);
                                final open = [
                                  for (final d in week)
                                    ...d.occurrences.where((o) => o.isOpen),
                                ];
                                try {
                                  await svc.rebalanceOpen(
                                    open: open,
                                    tasks:
                                        ref.read(tasksProvider).value ??
                                        const [],
                                    dailyBudgetMinutes: budget,
                                  );
                                  ref
                                      .read(analyticsServiceProvider)
                                      .log(AnalyticsEvent.overwhelmReset);
                                  if (context.mounted) {
                                    _snack(context, strings.spreadDone);
                                  }
                                } catch (_) {
                                  if (context.mounted) {
                                    _snack(context, strings.actionFailed);
                                  }
                                }
                              },
                            ),
                          ),
                        ),
                      Expanded(
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(
                            AppLayout.screenPad,
                            AppSpacing.x2,
                            AppLayout.screenPad,
                            AppSpacing.x11,
                          ),
                          itemCount: checklist.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: AppSpacing.x2),
                          itemBuilder: (context, index) {
                            final occ = checklist[index];
                            final task = ref.watch(
                              taskByIdProvider(occ.taskId),
                            );
                            final isDone = occ.status == OccurrenceStatus.done;
                            final item = AppTaskItem(
                              title: task?.title ?? occ.taskId,
                              // A done chore shows the time actually logged —
                              // tappable, so an estimated one (a widget tick)
                              // or a mis-logged one can be corrected.
                              minutes: isDone
                                  ? occ.actualDurationMinutes ??
                                        task?.estimatedEffortMinutes
                                  : task?.estimatedEffortMinutes,
                              minutesNote: isDone && occ.durationEstimated
                                  ? strings.timeEstimatedShort
                                  : null,
                              onMinutesTap: isDone && task != null
                                  ? () => showLogDurationSheet(
                                      context,
                                      occurrence: occ,
                                      task: task,
                                    )
                                  : null,
                              minutesTapLabel: strings.editTime,
                              category: task?.category,
                              done: isDone,
                              movedFrom:
                                  (occ.status == OccurrenceStatus.rescheduled &&
                                      occ.originalDate != null)
                                  ? weekdayLong(occ.originalDate!)
                                  : null,
                              onTap: () => context.push(
                                Routes.taskDetailPath(occ.taskId),
                              ),
                              onToggle: (next) {
                                if (next && task != null) {
                                  showLogDurationSheet(
                                    context,
                                    occurrence: occ,
                                    task: task,
                                  );
                                } else if (!next) {
                                  final svc = ref.read(
                                    occurrenceServiceProvider,
                                  );
                                  if (svc == null) return;
                                  // Pass the task + its history so reopening
                                  // also reverts any estimate the completion
                                  // learned from this occurrence's duration.
                                  final history = ref.read(
                                    occurrencesForTaskProvider(occ.taskId),
                                  );
                                  svc
                                      .reopen(occ, task: task, history: history)
                                      .catchError((Object _) {
                                        if (context.mounted) {
                                          _snack(context, strings.actionFailed);
                                        }
                                        return CompletionResult(
                                          occurrence: occ,
                                        );
                                      });
                                }
                              },
                            );
                            // Completed chores stay put: "Not today" on a
                            // done row would erase the completion. Un-tick
                            // to reopen instead.
                            if (!occ.isOpen) return item;

                            Future<bool> skip() async {
                              final svc = ref.read(occurrenceServiceProvider);
                              if (svc == null) return false;
                              try {
                                await svc.skip(occ);
                                if (context.mounted) {
                                  _snack(context, strings.taskSkipped);
                                }
                                return true;
                              } catch (_) {
                                if (context.mounted) {
                                  _snack(context, strings.actionFailed);
                                }
                                return false;
                              }
                            }

                            // The swipe is invisible to a screen reader, so the
                            // same skip is also a named action on the row.
                            return Semantics(
                              container: true,
                              customSemanticsActions: {
                                CustomSemanticsAction(label: strings.notToday):
                                    skip,
                              },
                              child: Dismissible(
                                key: ValueKey(occ.id),
                                direction: DismissDirection.endToStart,
                                background: Container(
                                  alignment: Alignment.centerRight,
                                  padding: const EdgeInsets.only(
                                    right: AppSpacing.x5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: context.palette.rescheduleSoft,
                                    borderRadius: BorderRadius.circular(
                                      AppRadii.lg,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        AppIcons.eventRepeat,
                                        color: context.palette.reschedule,
                                      ),
                                      const SizedBox(width: AppSpacing.x2),
                                      Text(
                                        strings.notToday,
                                        style: TextStyle(
                                          fontFamily: AppTypography.fontSans,
                                          fontSize: AppTypography.sizeSm,
                                          fontWeight: AppTypography.semibold,
                                          color: context.palette.reschedule,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                confirmDismiss: (_) => skip(),
                                child: item,
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
      floatingActionButton: AppButton(
        label: strings.addTask,
        icon: AppIcons.add,
        pill: true,
        onPressed: () => showTaskComposer(context),
      ),
    );
  }
}

class _EmptyStateWithSuggestions extends ConsumerWidget {
  const _EmptyStateWithSuggestions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final strings = ref.watch(appStringsProvider);
    final grouped = ref.watch(starterSuggestionsByCategoryProvider);

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppLayout.screenPad,
        AppSpacing.x6,
        AppLayout.screenPad,
        AppSpacing.x11,
      ),
      children: [
        const Center(child: AppBrandMark(size: 72)),
        const SizedBox(height: AppSpacing.x4),
        Text(
          strings.emptyTitle,
          style: theme.textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.x2),
        Text(
          strings.emptyBody,
          style: theme.textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.x6),
        Text(strings.suggestionsHeader, style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(strings.suggestionsSubtitle, style: theme.textTheme.bodyMedium),
        const SizedBox(height: AppSpacing.x4),
        for (final entry in grouped.entries) ...[
          _SuggestionGroup(category: entry.key, suggestions: entry.value),
          const SizedBox(height: AppSpacing.x3),
        ],
      ],
    );
  }
}

class _SuggestionGroup extends ConsumerStatefulWidget {
  const _SuggestionGroup({required this.category, required this.suggestions});

  final String category;
  final List<TaskSuggestion> suggestions;

  @override
  ConsumerState<_SuggestionGroup> createState() => _SuggestionGroupState();
}

class _SuggestionGroupState extends ConsumerState<_SuggestionGroup> {
  /// Suggestion keys whose add is in flight. Guards against a rapid double-tap
  /// persisting the task twice (each [TaskService.addFromSuggestion] mints a
  /// fresh id, so two taps = two identical recurring tasks). Keyed per
  /// suggestion so tapping a different row stays responsive.
  final Set<String> _adding = <String>{};

  Future<void> _add(TaskSuggestion suggestion) async {
    if (_adding.contains(suggestion.key)) return;
    final strings = ref.read(appStringsProvider);
    final svc = ref.read(taskServiceProvider);
    if (svc == null) {
      _snack(context, strings.firebaseNotConfigured);
      return;
    }
    setState(() => _adding.add(suggestion.key));
    try {
      await svc.addFromSuggestion(suggestion);
      ref.read(analyticsServiceProvider).log(AnalyticsEvent.taskAdded);
      if (mounted) _snack(context, strings.taskAdded);
    } catch (_) {
      if (mounted) _snack(context, strings.actionFailed);
    } finally {
      if (mounted) {
        setState(() => _adding.remove(suggestion.key));
      } else {
        _adding.remove(suggestion.key);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final weekday = kWeekdayNamesLong[widget.suggestions.first.weekday - 1];
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.category,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              AppChip(label: weekday, tone: AppChipTone.today),
            ],
          ),
          const SizedBox(height: AppSpacing.x3),
          for (final suggestion in widget.suggestions)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.x2),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _add(suggestion),
                child: Row(
                  children: [
                    Icon(
                      AppIcons.addCircle,
                      size: 20,
                      color: context.palette.brand,
                    ),
                    const SizedBox(width: AppSpacing.x3),
                    Expanded(
                      child: Text(
                        suggestion.title,
                        style: theme.textTheme.bodyLarge,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.x2),
                    AppBadge(label: '~${suggestion.estimatedEffortMinutes}m'),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
