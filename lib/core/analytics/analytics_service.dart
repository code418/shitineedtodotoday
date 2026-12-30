import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/settings/application/settings_providers.dart';
import '../firebase/firebase_providers.dart';

/// Everything the app ever reports. Names only, with no parameters, so a task
/// title or a person's name can't be sent by accident.
enum AnalyticsEvent {
  onboardingFinished('onboarding_finished'),
  taskAdded('task_added'),
  taskCompleted('task_completed'),
  overwhelmReset('overwhelm_reset'),
  accountSaved('account_saved');

  const AnalyticsEvent(this.id);

  final String id;
}

/// Seam over the Firebase Analytics SDK — its only caller.
abstract interface class AnalyticsBackend {
  Future<void> setCollectionEnabled(bool enabled);

  /// Forgets this device's analytics identity and any unsent events.
  Future<void> reset();
  Future<void> log(String name);
}

class FirebaseAnalyticsBackend implements AnalyticsBackend {
  FirebaseAnalyticsBackend(this._analytics);

  final FirebaseAnalytics _analytics;

  @override
  Future<void> setCollectionEnabled(bool enabled) =>
      _analytics.setAnalyticsCollectionEnabled(enabled);

  @override
  Future<void> reset() => _analytics.resetAnalyticsData();

  @override
  Future<void> log(String name) => _analytics.logEvent(name: name);
}

/// Null when Firebase isn't configured.
final analyticsBackendProvider = Provider<AnalyticsBackend?>(
  (ref) => ref.watch(firebaseReadyProvider)
      ? FirebaseAnalyticsBackend(ref.watch(firebaseAnalyticsProvider))
      : null,
);

/// Opt-in usage statistics. Collection is off in the native manifest and stays
/// off until the user turns it on (Settings or onboarding).
class AnalyticsService {
  AnalyticsService(this._ref);

  final Ref _ref;

  bool get _enabled => _ref.read(settingsControllerProvider).analyticsEnabled;

  /// Records the user's choice and applies it to the SDK straight away.
  Future<void> setEnabled(bool enabled) async {
    await _ref
        .read(settingsControllerProvider.notifier)
        .setAnalyticsEnabled(enabled);
    await applyChoice();
  }

  /// Makes the SDK match the stored choice. Run at start-up too: the SDK
  /// remembers its own flag, which must never outlive a withdrawn consent.
  Future<void> applyChoice() => _guard((backend) async {
    final enabled = _enabled;
    await backend.setCollectionEnabled(enabled);
    if (!enabled) await backend.reset();
  });

  /// Reports [event] if the user opted in. Never throws or delays the caller.
  void log(AnalyticsEvent event) {
    if (!_enabled) return;
    unawaited(_guard((backend) => backend.log(event.id)));
  }

  Future<void> _guard(Future<void> Function(AnalyticsBackend) action) async {
    try {
      final backend = _ref.read(analyticsBackendProvider);
      if (backend != null) await action(backend);
    } catch (error) {
      debugPrint('Analytics failed: $error');
    }
  }
}

final analyticsServiceProvider = Provider<AnalyticsService>(
  AnalyticsService.new,
);
