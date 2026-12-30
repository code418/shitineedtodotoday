import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snitd/core/firebase/error_reporting.dart';
import 'package:snitd/core/firebase/firebase_providers.dart';
import 'package:snitd/features/notifications/application/notification_permission.dart';
import 'package:snitd/features/notifications/data/push_messaging.dart';
import 'package:snitd/features/settings/application/settings_providers.dart';

import '../../push_registrar_test.dart' show FakePushMessaging;

void main() {
  late FakePushMessaging messaging;

  Future<ProviderContainer> build({required bool onboarded}) async {
    SharedPreferences.setMockInitialValues({'onboarding_complete': onboarded});
    final prefs = await SharedPreferences.getInstance();
    messaging = FakePushMessaging('tok');
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        firebaseReadyProvider.overrideWithValue(true),
        pushMessagingProvider.overrideWithValue(messaging),
      ],
    );
    addTearDown(container.dispose);
    container.listen(onboardingPermissionPromptProvider, (_, _) {});
    return container;
  }

  test('asks when onboarding finishes, not before', () async {
    final container = await build(onboarded: false);
    await pumpEventQueue();
    expect(messaging.permissionRequested, isFalse);
    await container
        .read(settingsControllerProvider.notifier)
        .setOnboardingComplete(true);
    await pumpEventQueue();
    expect(messaging.permissionRequested, isTrue);
  });

  test('does not ask on a launch after onboarding', () async {
    final container = await build(onboarded: true);
    await container
        .read(settingsControllerProvider.notifier)
        .setProfanityEnabled(true);
    await pumpEventQueue();
    expect(messaging.permissionRequested, isFalse);
  });

  test('being offline is not reported as an error', () {
    expect(isExpectedOffline(TimeoutException('slow')), isTrue);
    expect(
      isExpectedOffline(
        FirebaseException(plugin: 'firestore', code: 'unavailable'),
      ),
      isTrue,
    );
    expect(
      isExpectedOffline(
        FirebaseException(plugin: 'firestore', code: 'permission-denied'),
      ),
      isFalse,
    );
    expect(isExpectedOffline(StateError('bug')), isFalse);
  });
}
