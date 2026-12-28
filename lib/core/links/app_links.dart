import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// Public pages and contact details. The pages live in `hosting/`.
abstract final class AppLinks {
  static final privacy = Uri.parse('https://sintdt.web.app/privacy');
  static const supportEmail = 'richard@agilepixel.io';
  static final support = Uri(
    scheme: 'mailto',
    path: supportEmail,
    query: 'subject=Stuff%20I%20Need%20To%20Do%20Today',
  );
}

/// Opens a link outside the app; false if nothing could open it.
typedef LinkOpener = Future<bool> Function(Uri uri);

final linkOpenerProvider = Provider<LinkOpener>(
  (ref) => (uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  },
);

/// Opens [uri], or shows [fallback] (the address itself, so it's still usable)
/// when the device has no app for it.
Future<void> openLink(
  BuildContext context,
  WidgetRef ref,
  Uri uri, {
  required String fallback,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  if (!await ref.read(linkOpenerProvider)(uri)) {
    messenger.showSnackBar(SnackBar(content: Text(fallback)));
  }
}
