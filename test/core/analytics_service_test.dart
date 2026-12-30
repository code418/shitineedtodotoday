import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snitd/core/analytics/analytics_service.dart';
import 'package:snitd/features/settings/application/settings_providers.dart';

class _Backend implements AnalyticsBackend {
  final calls = <String>[];
  Object? error;

  Future<void> _record(String call) async {
    if (error != null) throw error!;
    calls.add(call);
  }

  @override
  Future<void> setCollectionEnabled(bool enabled) =>
      _record('enabled=$enabled');

  @override
  Future<void> reset() => _record('reset');

  @override
  Future<void> log(String name) => _record(name);
}

void main() {
  late _Backend backend;

  Future<ProviderContainer> build([
    Map<String, Object> stored = const {},
  ]) async {
    SharedPreferences.setMockInitialValues(stored);
    final prefs = await SharedPreferences.getInstance();
    backend = _Backend();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        analyticsBackendProvider.overrideWithValue(backend),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('sends nothing until the user opts in', () async {
    final container = await build();
    final analytics = container.read(analyticsServiceProvider);
    await analytics.applyChoice();
    analytics.log(AnalyticsEvent.taskAdded);
    await pumpEventQueue();
    expect(backend.calls, ['enabled=false', 'reset']);
  });

  test('opting in turns collection on, then events flow', () async {
    final container = await build();
    final analytics = container.read(analyticsServiceProvider);
    await analytics.setEnabled(true);
    analytics.log(AnalyticsEvent.taskAdded);
    await pumpEventQueue();
    expect(backend.calls, ['enabled=true', 'task_added']);
    expect(
      container.read(settingsRepositoryProvider).load().analyticsEnabled,
      isTrue,
    );
  });

  test('opting out stops collection and forgets the device', () async {
    final container = await build({'analytics_enabled': true});
    final analytics = container.read(analyticsServiceProvider);
    await analytics.setEnabled(false);
    analytics.log(AnalyticsEvent.taskCompleted);
    await pumpEventQueue();
    expect(backend.calls, ['enabled=false', 'reset']);
  });

  test('an SDK failure never reaches the caller', () async {
    final container = await build({'analytics_enabled': true});
    backend.error = Exception('no play services');
    final analytics = container.read(analyticsServiceProvider);
    await analytics.setEnabled(true);
    analytics.log(AnalyticsEvent.taskAdded);
    await pumpEventQueue();
  });
}
