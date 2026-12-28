import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router.dart';
import '../../../core/analytics/analytics_service.dart';
import '../../../core/design/design.dart';
import '../../../core/firebase/firebase_providers.dart';
import '../../../core/links/app_links.dart';
import '../../../core/strings/app_strings.dart';
import '../../../features/settings/application/settings_providers.dart';
import '../../notifications/application/device_registration.dart';
import '../../notifications/application/push_registrar.dart';
import '../../tasks/application/tasks_providers.dart';
import '../application/account_deletion_service.dart';
import '../application/sign_in_service.dart';
import '../data/auth_repository.dart';
import '../data/google_sign_in_service.dart';
import '../domain/account_validation.dart';
import 'auth_field_decoration.dart';
import 'sign_in_screen.dart';

class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({super.key});

  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  String? _emailError;
  String? _passwordError;
  bool _loading = false;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _upgrade() async {
    final strings = ref.read(appStringsProvider);
    final emailErr = validateEmail(_emailCtrl.text);
    final passErr = validatePassword(_passwordCtrl.text);
    if (emailErr != null || passErr != null) {
      setState(() {
        _emailError = emailErr;
        _passwordError = passErr;
      });
      return;
    }
    setState(() {
      _emailError = null;
      _passwordError = null;
      _loading = true;
    });
    try {
      await ref
          .read(authRepositoryProvider)
          .linkEmailPassword(
            email: _emailCtrl.text.trim(),
            password: _passwordCtrl.text,
          );
      ref.read(analyticsServiceProvider).log(AnalyticsEvent.accountSaved);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.accountUpgraded)));
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      if (e.code == 'email-already-in-use' ||
          e.code == 'credential-already-in-use') {
        // Most likely a returning user on a new device: offer the way in,
        // with their email carried over.
        final email = _emailCtrl.text.trim();
        _showInUse(
          strings,
          onSignIn: () => context.push(
            '${Routes.signIn}?email=${Uri.encodeQueryComponent(email)}',
          ),
        );
        return;
      }
      final msg = e.code == 'weak-password'
          ? strings.weakPassword
          : strings.upgradeFailed;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.upgradeFailed)));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _continueWithGoogle() async {
    final strings = ref.read(appStringsProvider);
    setState(() => _loading = true);
    try {
      final linked = await ref.read(authRepositoryProvider).linkGoogle();
      if (!mounted) return;
      // linked == false → the user dismissed the Google picker; stay quiet.
      if (linked) {
        ref.read(analyticsServiceProvider).log(AnalyticsEvent.accountSaved);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(strings.accountUpgraded)));
      }
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      if (e.code == 'credential-already-in-use' ||
          e.code == 'email-already-in-use') {
        // That Google account already has its own SINTDT account. The error
        // carries the credential, so "sign in instead" needs no second picker.
        final credential = e.credential;
        _showInUse(
          strings,
          onSignIn: credential != null
              ? () => _signInWith(credential)
              : () => context.push(Routes.signIn),
        );
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.upgradeFailed)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.upgradeFailed)));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// "That email is already in use", with a way into that account.
  void _showInUse(AppStrings strings, {required VoidCallback onSignIn}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(strings.emailInUse),
        action: SnackBarAction(
          label: strings.signInInstead,
          onPressed: () {
            if (mounted) onSignIn();
          },
        ),
      ),
    );
  }

  /// Signs in to the account that already owns [credential] (merging this
  /// guest's chores), then lands on Today — as the sign-in screen does.
  Future<void> _signInWith(AuthCredential credential) async {
    if (_loading) return;
    final strings = ref.read(appStringsProvider);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _loading = true);
    try {
      final result = await ref
          .read(signInServiceProvider)
          .signInWithCredential(credential);
      if (!mounted) return;
      context.go(Routes.today);
      messenger.showSnackBar(
        SnackBar(content: Text(signedInMessage(result, strings))),
      );
    } on FirebaseAuthException catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(signInErrorMessage(e.code, strings))),
      );
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(strings.signInFailed)));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _signOut() async {
    final strings = ref.read(appStringsProvider);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(strings.signOutConfirmTitle),
        content: Text(strings.signOutConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(strings.cancel),
          ),
          TextButton(
            // Destructive: it leaves this device on a fresh, empty account.
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(strings.signOut),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    // Re-entrancy guard, matching _upgrade / _continueWithGoogle: the button is
    // `_loading ? null : _signOut`, so a second confirm can't launch a
    // concurrent sign-out (a second signOut → ensureSignedIn race) while the
    // async chain below is in flight.
    setState(() => _loading = true);
    try {
      final auth = ref.read(authRepositoryProvider);
      // Detach this device from the current owner first, so the dispatcher stops
      // pushing their reminders here once we've signed out. Best-effort — token
      // cleanup must never block sign-out.
      final ownerId = ref.read(currentOwnerIdProvider);
      if (ownerId != null) {
        try {
          await ref
              .read(pushRegistrarProvider)
              .unregister(ownerId)
              .timeout(SignInService.detachTimeout);
        } catch (_) {
          // Ignore (incl. a timeout: the delete waits for the server, so
          // offline it would spin forever); sign out regardless.
        }
      }
      await auth.signOut();
      // Anonymous-first: immediately re-establish a fresh anonymous session so
      // the app stays usable. Without an owner the user can't add tasks and the
      // upgrade form breaks, and there's no sign-in screen to recover — they'd
      // be stuck until the next app launch re-creates an anonymous user. The
      // fresh uid then needs the same device registration start-up does (push
      // token + time zone), or the dispatcher can't reach it / nudges it on
      // London time until the next cold start.
      try {
        final fresh = await auth.ensureSignedIn();
        await ref.read(deviceRegistrationProvider).registerFor(fresh.uid);
      } catch (_) {
        // Best-effort; a failed re-sign-in self-heals on the next app launch.
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _deleteAccount({required bool guest}) async {
    final strings = ref.read(appStringsProvider);
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(strings.deleteConfirmTitle),
        content: Text(
          guest
              ? strings.deleteGuestConfirmBody
              : strings.deleteAccountConfirmBody,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(strings.cancel),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(strings.deleteConfirmCta),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _loading) return;
    setState(() => _loading = true);
    try {
      await ref.read(accountDeletionServiceProvider).deleteAccount();
      messenger.showSnackBar(SnackBar(content: Text(strings.deleteDone)));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(strings.deleteFailed)));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final status = ref.watch(accountStatusProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(strings.accountTitle)),
      body: ListView(
        padding: const EdgeInsets.all(AppLayout.screenPad),
        children: [
          if (status.isAnonymous || !status.signedIn) ...[
            // Guest card
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(strings.guestTitle, style: theme.textTheme.titleMedium),
                  const SizedBox(height: AppSpacing.x2),
                  Text(strings.guestBody, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.x4),

            // Email field
            Text(strings.emailLabel, style: theme.textTheme.labelMedium),
            const SizedBox(height: AppSpacing.x1),
            TextField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: authFieldDecoration(
                context,
                'you@example.com',
                _emailError,
              ),
            ),
            const SizedBox(height: AppSpacing.x4),

            // Password field
            Text(strings.passwordLabel, style: theme.textTheme.labelMedium),
            const SizedBox(height: AppSpacing.x1),
            TextField(
              controller: _passwordCtrl,
              obscureText: true,
              decoration: authFieldDecoration(
                context,
                '••••••••',
                _passwordError,
              ),
            ),
            const SizedBox(height: AppSpacing.x5),

            AppButton(
              label: strings.upgradeCta,
              block: true,
              pill: true,
              onPressed: _loading ? null : _upgrade,
            ),

            // Google sign-in: a second one-tap way to upgrade the anonymous
            // account in place (kept off the web build, which doesn't wire up
            // the interactive flow).
            if (googleSignInAvailable()) ...[
              const SizedBox(height: AppSpacing.x5),
              Row(
                children: [
                  const Expanded(child: Divider()),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.x3,
                    ),
                    child: Text(
                      strings.orSeparator,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: context.palette.textMuted,
                      ),
                    ),
                  ),
                  const Expanded(child: Divider()),
                ],
              ),
              const SizedBox(height: AppSpacing.x5),
              AppButton(
                label: strings.continueWithGoogle,
                variant: AppButtonVariant.tonal,
                block: true,
                pill: true,
                onPressed: _loading ? null : _continueWithGoogle,
              ),
            ],
            if (ref.watch(firebaseReadyProvider)) ...[
              const SizedBox(height: AppSpacing.x4),
              Center(
                child: TextButton(
                  onPressed: _loading
                      ? null
                      : () => context.push(Routes.signIn),
                  child: Text(strings.haveAccountSignIn),
                ),
              ),
            ],
          ] else ...[
            // Signed-in card
            AppCard(
              child: Row(
                children: [
                  AppAvatar(name: status.email ?? ''),
                  const SizedBox(width: AppSpacing.x4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.signedInAs,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: context.palette.textMuted,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          status.email ?? '',
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.x4),
            AppButton(
              label: strings.signOut,
              variant: AppButtonVariant.ghost,
              onPressed: _loading ? null : _signOut,
            ),
          ],
          const SizedBox(height: AppSpacing.x4),
          Center(
            child: TextButton(
              onPressed: () => openLink(
                context,
                ref,
                AppLinks.privacy,
                fallback: '${AppLinks.privacy}',
              ),
              child: Text(strings.privacyPolicy),
            ),
          ),
          // Guests too: their data is on our servers as well.
          if (status.signedIn) ...[
            const SizedBox(height: AppSpacing.x5),
            Center(
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                ),
                onPressed: _loading
                    ? null
                    : () => _deleteAccount(guest: status.isAnonymous),
                child: Text(
                  status.isAnonymous
                      ? strings.deleteGuestCta
                      : strings.deleteAccountCta,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
