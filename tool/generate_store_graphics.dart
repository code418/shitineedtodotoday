// Tooling (NOT a unit test): renders the Play listing's icon and feature
// graphic from the in-app brand mark and fonts, into docs/store/graphics/.
//
//   flutter test tool/generate_store_graphics.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snitd/core/design/design.dart';

import 'generate_app_icon.dart' show BrandForegroundPainter;

const _outDir = 'docs/store/graphics';
const _gradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [AppColors.blue400, AppColors.blue600],
);

Future<void> _export(
  WidgetTester tester,
  Size size,
  Widget child,
  String file,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(key: key, child: child),
    ),
  );
  await tester.pump();
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(_outDir).createSync(recursive: true);
    File('$_outDir/$file').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  testWidgets('export Play Store graphics', (tester) async {
    await tester.runAsync(
      () => (FontLoader(
        AppTypography.fontSans,
      )..addFont(rootBundle.load('assets/fonts/Nunito-Variable.ttf'))).load(),
    );

    // Play rounds the icon's corners itself, so it gets the bare mark on a full
    // square rather than the brand mark's rounded tile.
    await _export(
      tester,
      const Size(512, 512),
      DecoratedBox(
        decoration: const BoxDecoration(gradient: _gradient),
        child: CustomPaint(painter: BrandForegroundPainter()),
      ),
      'icon-512.png',
    );

    await _export(
      tester,
      const Size(1024, 500),
      const DecoratedBox(
        decoration: BoxDecoration(gradient: _gradient),
        child: Row(
          children: [
            SizedBox(width: 72),
            AppBrandMark(size: 260),
            SizedBox(width: 48),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Stuff I Need\nTo Do Today',
                    style: TextStyle(
                      fontFamily: AppTypography.fontSans,
                      fontSize: 76,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      color: AppColors.white,
                    ),
                  ),
                  SizedBox(height: 20),
                  Text(
                    'Chores, without the guilt pile',
                    style: TextStyle(
                      fontFamily: AppTypography.fontSans,
                      fontSize: 34,
                      fontWeight: FontWeight.w600,
                      color: AppColors.white,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      'feature-1024x500.png',
    );
  });
}
