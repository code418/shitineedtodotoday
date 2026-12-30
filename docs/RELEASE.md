# Releasing to Google Play

## Once only

### Upload key

Create a key used by this app alone, outside the repo:

```bash
keytool -genkeypair -v -keystore ~/keys/sintdt-upload.jks -alias upload \
  -keyalg RSA -keysize 4096 -validity 10000
```

Then create `android/key.properties` (git-ignored; never commit it):

```properties
storeFile=/home/you/keys/sintdt-upload.jks
storePassword=...
keyAlias=upload
keyPassword=...
```

Back up the key and its password somewhere other than this machine. If it's
lost, Google can reset an upload key, but that takes days.

Without `key.properties`, release builds are **unsigned** on purpose. They never
fall back to the debug key.

### Google sign-in

Google only issues tokens to app signatures it knows about. In Firebase console
→ Project settings → the Android app, add the SHA-1 **and** SHA-256 of:

1. the debug key: `keytool -list -v -keystore ~/.android/debug.keystore -storepass android`
2. the upload key: `keytool -list -v -keystore ~/keys/sintdt-upload.jks`
3. **the Play App Signing key**, after the first upload: Play Console → the
   app's signing page. Miss this one and Google sign-in works in every local
   build but fails for everyone who installs from Play.

Enable Google under Authentication → Sign-in method, then download
`google-services.json` into `android/app/` again. `tool/build_release.sh` reads
the Web client id from it.

## Every release

1. On `main` with green CI, raise `version:` in `pubspec.yaml`, for example
   `1.0.1+2`. The number after `+` must be higher than any uploaded before.
2. Backend first, if it changed. Indexes must finish building before the
   functions that use them:
   ```bash
   firebase deploy --only firestore:rules,firestore:indexes
   firebase deploy --only functions
   firebase deploy --only hosting
   ```
3. Build: `tool/build_release.sh`. It checks the Flutter version, the key, the
   Google client id, the merged manifest and the signature. The Flutter version
   must match the one in `.github/workflows/ci.yml`. If yours is newer, use a
   separate checkout:
   ```bash
   git clone --depth 1 --branch 3.47.9 https://github.com/flutter/flutter.git ~/development/flutter-3.47.9
   PATH=~/development/flutter-3.47.9/bin:$PATH tool/build_release.sh
   ```
4. Upload `build/app/outputs/bundle/release/app-release.aab` to **Internal
   testing**, install it from Play, and run the checks below.
5. Promote to production as a staged rollout: 10%, then 50%, then 100%, with a
   day or two between. Look at Crashlytics, Play's Android vitals and the
   function logs before each step.
6. Tag it: `git tag v1.0.1 && git push origin v1.0.1`.

## Checks on the Play-installed build

- Fresh install: onboarding, then the notification prompt appears.
- Add, complete and reschedule tasks. Repeat in flight mode, then reconnect.
- Set the reminder a few minutes ahead. It arrives (ticks are every 15 minutes)
  with the tick icon, under "Reminders" in system settings.
- Add the widget, close the app, tick a chore.
- Email and Google: save account, sign out, sign in, reset the password.
- Delete my account: the app restarts empty, and the user is gone from Firebase
  Auth and Firestore.

## If a release goes wrong

Halt the rollout in Play Console. That stops new installs of it, but nobody is
moved back, because Play can't downgrade. Fix forward with a higher version
code. Functions can be redeployed from the previous tag.
