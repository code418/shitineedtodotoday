# CLAUDE.md

Guidance for working in this repository.

## What this is

**Stuff I Need To Do Today** (SINTDT) — a Flutter + Firebase app for managing
recurring chores without getting overwhelmed. The user composes a task and sets how often
it needs doing; the app builds a manageable **daily checklist** and, when
something is missed, **neatly reschedules** it instead of letting work pile up.
Recurrence ranges from strict (every Monday) to fuzzy (once a week, every
summer).

Current state: **P1–P5 feature-complete** — the forgiving scheduling engine,
task CRUD + daily checklist with complete-with-duration + effort learning,
energy-budget load balancing + overwhelm reset + onboarding, server-driven FCM
reminders (settings + Cloud Function dispatcher), account upgrade + shared
households, and insights + drag-to-reschedule agenda, all behind a Today /
Schedule / Insights / You bottom-nav shell. See `docs/ROADMAP.md` for the
phased plan (P6's accessibility and the Android home-screen widget are
done; WearOS remains).

## Stack & key decisions

- **Flutter**, Android-first (iOS / web / desktop are generated and build, but
  Android is the priority platform and CI's primary build).
- **Riverpod** (plain providers, no codegen) for state; **go_router** for nav.
- **Freezed** + **json_serializable** for immutable models (requires codegen).
- **Firebase**: anonymous-first Auth, Cloud Firestore, FCM, Analytics,
  Crashlytics, Cloud Functions — all in **europe-west2 (London)**.
- **Reminders are server-driven (FCM only)** via a scheduled Cloud Function —
  no on-device local notifications. The dispatcher must agree with what the
  Today screen actually shows, in *both* directions: staying silent on visible
  work and nudging for work the checklist hides are equally wrong. That rule
  lives in `outstandingTaskIds` (`functions/src/reminder.ts`), which mirrors
  every step of `ForgivingScheduler.buildToday` — change one, change the other.
  The tick is at-least-once, so a send claims `users/{uid}/reminderLog/{day}`
  with `create()` first (TTL-expired; see `firestore.indexes.json`). Each user
  is evaluated in **their own IANA time zone** (captured from the device into
  `NotificationPrefs.timeZone` at startup; the device lookup is behind the
  `DeviceTimeZone` seam — the only importer of `flutter_timezone`), falling back
  to `Europe/London` for a missing/unknown zone (`resolveZone`).
- `riverpod_lint` / `custom_lint` are intentionally omitted (version clash with
  current Riverpod/Freezed). Re-add when constraints align.
- **Naming** (per Google Play's store-listing best practices): the Play title
  and in-app name are the clean **"Stuff I Need To Do Today"** (24 of Play's 30
  chars; acronym SINTDT, never used in the listing). The label under the icon
  is **"Stuff To Do"** — `android:label`, iOS `CFBundleDisplayName`, web
  `short_name` / `apple-mobile-web-app-title` — because launchers truncate at
  ~12–15 chars, and it still sorts under "S" next to the store name. The whole
  Play listing (text, screenshots, graphics, translations) must stay clean:
  shoot screenshots with profanity mode off. The internal Dart package `snitd`
  and application id `io.agilepixel.snitd` predate the rename; the id shows in
  every Play URL and is permanent from the first upload.
- **Profanity mode** (`features/settings`): an opt-in toggle (off by default,
  persisted via `shared_preferences`) swaps app-chrome text from
  `AppStrings.clean` to `AppStrings.profane`. All user-facing chrome strings go
  through `appStringsProvider` (`lib/core/strings/app_strings.dart`); the native
  OS launcher label stays clean regardless.

## Commands

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # regenerate *.freezed.dart / *.g.dart
flutter run                                                 # Android by default
flutter analyze                                             # must be clean
flutter test                                                # unit + widget
dart format .                                               # CI enforces formatting

flutter build apk --debug                                   # priority target
flutter build web --release

# Cloud Functions (Node 22)
cd functions && npm install && npm run build                # tsc -> lib/
```

**After editing any Freezed/JSON model, re-run `build_runner`** or analysis/tests
will fail on stale generated files. Generated `*.freezed.dart` / `*.g.dart`
files are committed and excluded from analysis (see `analysis_options.yaml`).

`build.yaml` sets `json_serializable: explicit_to_json: true` — **required** for
Firestore: `DocumentReference.set(map)` uses a binary codec that only accepts
primitives / `List` / `Map` and throws on a raw nested object (e.g. a `Task`'s
`Recurrence`). Without it, generated `toJson()` emits the live object and every
write of a model with a nested model field fails at runtime. Keep it on, and
make sure any new persisted nested model round-trips (see
`test/features/tasks/firestore_serialization_test.dart`).

## Architecture

Feature-first, layered. The `core/` and each feature's `domain/` + `data/`
layers are deliberately **UI-agnostic and platform-agnostic** so future
surfaces (Android widgets, WearOS) can reuse them with only a thin
`presentation/` swapped in. Don't import `presentation/` or Flutter widgets from
`domain/`.

```
lib/
  main.dart                 # bootstrap: Firebase init + Crashlytics + anon sign-in,
                            #   degrades to offline mode if Firebase isn't configured
  app/                      # MaterialApp.router (app.dart), router.dart, theme.dart
  core/firebase/            # firebase_providers.dart (instances + firebaseReadyProvider),
                            #   firebase_options.dart (real generated config; committed)
  features/
    auth/data/              # AuthRepository (anonymous-first) + providers
    tasks/
      domain/task.dart      # Task model
      domain/scheduling/    # THE CORE:
        recurrence.dart     #   sealed Recurrence: StrictRecurrence | FlexibleRecurrence
        task_occurrence.dart#   TaskOccurrence (+ status, actualDurationMinutes)
        scheduler.dart      #   Scheduler interface
        forgiving_scheduler.dart # ForgivingScheduler — the live engine
        load_balancer.dart  #   energy-budget spread / rebalance
      data/                 # FirestoreTaskRepository (users/{uid}/tasks/{id})
      application/          # schedulerProvider, todayChecklistProvider
      presentation/         # today_screen.dart (daily checklist)
functions/src/index.ts      # scheduled reminder dispatcher (FCM) — Firestore I/O only
functions/src/reminder.ts   #   its pure logic (timing, recurrence, "is anything
                            #   outstanding?"), hand-mirroring the Dart engine.
                            #   Unit-tested in reminder.test.ts — put decisions
                            #   HERE, not in index.ts, so they stay testable.
firestore.rules             # owner-only: a user only touches users/{their uid}/**
firestore.indexes.json      # composite index + TTL the dispatcher needs (deploy it)
```

### Implemented, and where the next milestone goes
P1–P5 are live:
- `ForgivingScheduler` (+ `load_balancer.dart`) is the engine behind
  `schedulerProvider`; swap implementations there and nothing else changes.
- `todayChecklistProvider` (`tasks_providers.dart`) builds the checklist from the
  owner's tasks + persisted occurrences, carrying overdue work forward.
  Occurrences are persisted only once acted on, so a missed chore is *derived*
  from its latest due day; it stays until done, skipped or next due. A new
  flexible task is also due the day it's added. `Task.recurrenceSince` stops a
  schedule edit from inventing missed days.
- `Task`/`TaskOccurrence` persist via `toJson`/`fromJson` as **ISO-8601 strings**
  (no Firestore `Timestamp`s), so the Dart client and the Cloud Function agree on
  shape; day maths uses `addDays`/`dateOnly` to stay DST-safe.

The remaining milestone is **P6**'s WearOS companion (and later iOS widgets)
— see `docs/ROADMAP.md`. Its accessibility half is done and guarded by
`test/a11y/accessibility_guidelines_test.dart` (touch targets, labels and text
contrast on every screen, both themes, plus a 200% text-scale walk): add new
screens and sheets to it.

### Release, privacy and deletion

- **Releasing:** `docs/RELEASE.md`. Build with `tool/build_release.sh`. Without
  `android/key.properties` a release is left unsigned, never debug-signed.
  `tool/check_release_manifest.sh` (also in CI) fails if a plugin merges the
  advertising ID back in. Play copy and form answers are in `docs/store/`.
- **Deletion:** `AccountDeletionService` → the `deleteAccount` callable
  (`functions/src/account.ts`), for guests and accounts. New per-user data must
  live under `users/{uid}` or it won't be deleted.
- **Analytics is opt-in** (`core/analytics/`): off in the manifest, and events
  have no parameters by design. A new kind of data collected means updating
  `hosting/privacy.html` and the Data safety form.
- **Handled errors** go through `reportHandledError`, which sends non-fatals to
  Crashlytics in release builds. Never put user content in the label.
- **Notification permission** is asked by `NotificationPermission` (onboarding
  done, or reminders switched on), not by push registration.
- **Hosting** deploys to the `sintdt` site; the default site's URL contains the
  project id, which must not appear anywhere public.

## Conventions

- Single quotes, trailing commas, ordered imports (enforced by
  `analysis_options.yaml`). Run `dart format .` before committing.
- New `TODO`s for deferred work use `// TODO(upcoming): ...` and should point at
  the relevant roadmap phase.
- Firestore writes go through `queuedWrite` (`core/firebase/`). A bare
  `await ref.set(...)` never completes offline and hangs the UI.
- Keep Firebase reads behind the providers in `core/firebase/`; only read them
  when `firebaseReadyProvider` is true (accessing a Firebase singleton before
  `Firebase.initializeApp` throws).

## Firebase / secrets

- `lib/firebase_options.dart` holds the **real** generated config (the project's
  public client identifiers — app ids and browser/mobile API keys, which are
  access-controlled by `firestore.rules`, not by being secret). It started as a
  committed placeholder that threw; `flutterfire configure` replaced it.
  `firebase_options.dart.example` still shows the placeholder shape.
- `google-services.json`, `GoogleService-Info.plist`, `.firebaserc`,
  `functions/node_modules`, `.env*` are git-ignored. Don't commit real values.
- `flutterfire configure` **does** apply the `google-services` and
  `firebase-crashlytics` Gradle plugins (see `android/app/build.gradle.kts`), so
  the Android build now requires `android/app/google-services.json` to exist —
  and that file is git-ignored. CI therefore copies
  `tool/ci_google_services_placeholder.json` into place before
  `flutter build apk`. Nothing reads it at runtime: FlutterFire is initialised
  explicitly from `firebase_options.dart`, so the placeholder only has to
  satisfy the build-time plugin. If you re-run `flutterfire configure`, check
  that step still holds.
- Firestore location must be **europe-west2 (London)** — chosen once at project
  creation, permanent. Functions are already pinned to that region.

### First-time Firebase setup

Prerequisites: `npm i -g firebase-tools` and
`dart pub global activate flutterfire_cli`.

1. **Create the Firebase project** and, when creating the Firestore database,
   choose location **`europe-west2` (London)**. This is permanent — set it
   correctly up front.
2. **Generate the Flutter config** (overwrites the placeholder
   `lib/firebase_options.dart`; `firebase_options.dart.example` shows the
   shape):
   ```bash
   flutterfire configure --project=<your-firebase-project-id>
   ```
3. **Point the CLI at the project:** `cp .firebaserc.example .firebaserc` then
   set the project id.
4. In the console, **enable** Anonymous sign-in, Firestore, Cloud Messaging,
   Analytics and Crashlytics.
5. **Deploy** rules, indexes & functions — **indexes before functions**, or the
   reminder dispatcher's overdue scan fails until the index finishes building:
   ```bash
   firebase deploy --only firestore:rules,firestore:indexes,hosting
   cd functions && npm install && npm run deploy
   ```
   Index builds are asynchronous; check the console shows them *Enabled* before
   relying on a nudge. Deploying indexes also prompts to delete any index or
   field override that exists in the project but is absent from
   `firestore.indexes.json` — read that prompt rather than forcing it.

   The functions **predeploy** (`firebase.json`) calls `functions/`'s own `tsc`
   directly rather than `npm run build`: the *standalone* `firebase` binary runs
   npm scripts through a script-shell wrapper that mangles npm's `-c -- <cmd>`
   (`/bin/sh: 0: Illegal option --`), so any `npm run` predeploy fails there.
   `functions/tsconfig.json` pins `typeRoots` to its own `node_modules/@types`
   so a stray `@types/*` in a parent directory can't break the build (TS walks
   ancestor `node_modules/@types` by default). `firebase deploy --only
   functions --dry-run` checks the whole pipeline without deploying.

#### Google sign-in (account upgrade)

The Account screen offers "Continue with Google" to upgrade the anonymous
account in place (via `linkGoogle()` → `linkWithCredential`, keeping the uid +
all data). It's wired behind the `GoogleSignInService` seam
(`features/auth/data/google_sign_in_service.dart`, the only file importing
`google_sign_in`). To make it work on a device:

1. In the console, **enable the Google sign-in provider** (Authentication →
   Sign-in method → Google).
2. **Android:** register the app's signing **SHA-1 and SHA-256** fingerprints
   (debug *and* release) in Project Settings, then re-download
   `google-services.json`. Google Sign-In needs these or it returns no token.
3. **Pass the Web client id at build time** so Android gets an `idToken`
   (the audience Firebase verifies):
   ```bash
   flutter run --dart-define=GOOGLE_SERVER_CLIENT_ID=<web-client-id>.apps.googleusercontent.com
   ```
   Find it under Google → *Web SDK configuration*, or in
   `google-services.json` (`oauth_client` entry with `client_type: 3`).
4. **iOS:** add the reversed-client-id URL scheme from `GoogleService-Info.plist`
   to the Runner's URL Types (per the `google_sign_in_ios` setup).

The button is hidden on web (`googleSignInAvailable()` — the interactive flow
isn't wired there). End-to-end Google sign-in can only be verified on a real
device with the above configured; the Dart logic + UI flow are unit/widget
tested with a fake `GoogleSignInService`.

#### Signing in to an existing account

`/sign-in` (`SignInScreen`) signs a guest in to an existing email/password or
Google account — reached from onboarding's welcome page (the router's one
pre-onboarding exception; signing in completes onboarding) and from the Account
screen, including the "Sign in instead" action when an upgrade finds the
email/Google account taken. Every path goes through **`SignInService`**, which
switches in a fixed order: snapshot the guest's tasks + occurrences → detach the
push token from the outgoing owner (if that fails or stalls, abandon the switch
— it's the only chance) → sign in (re-register the old owner on failure) →
merge (`planGuestMerge`: re-own, clear assignees, skip chores the account
already has by title + recurrence, checked against
`fetchTasksFromServer` — never the cache, which can hold a stale copy of an
account last used on this device) → `DeviceRegistration`. Owner-only
rules are why the order matters: the guest's data can only be read — and its
push token only removed — *before* the switch, so the merge is a copy and the
guest's docs are left behind, unreachable. Password reset uses Firebase's
built-in email; the Email/Password provider must be enabled in the console.

### Android home-screen widget

`lib/features/home_widget/` + `android/.../TodayWidgetProvider.kt`. The app
publishes a self-contained **snapshot** (`WidgetSnapshot`: today's chores, open
first, counts, labels in the active string set, the day and owner, and each
row's full occurrence JSON — most of today is never persisted) whenever Today
changes (`widgetSyncProvider`, listened to from the app root). The native
widget only draws that snapshot; it never computes anything, and it shows
"open the app" for a snapshot from an earlier day. A tick runs
`onHomeWidgetTap` in a **background isolate** (the app may not be running):
`WidgetCompleter` refuses a stale day, another owner, or a chore not on the
widget, redraws optimistically, then completes via the normal
`OccurrenceService.complete` with the estimate, `estimated: true`
(`TaskOccurrence.durationEstimated`), which the app flags ("~15m · est.") and
lets the user correct (`updateDuration`). `home_widget` is only imported by
`home_widget_bridge.dart` (no-op off Android). Both receivers are
`exported="false"`. Firebase init is shared with `main.dart`
(`initializeFirebaseCore`) because the native Firestore instance is per
process. Verify native changes on a device/emulator — widget tests can't.

## Git workflow

The initial scaffold was committed to `main`. **Future work uses feature
branches + PRs** — don't commit straight to `main` going forward.
