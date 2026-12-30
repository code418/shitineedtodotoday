import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snitd/app/theme.dart';
import 'package:snitd/core/design/design.dart';

void main() {
  testWidgets('stays as wide as its label in a wide column', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
          body: Column(children: [AppBadge(label: '~20m')]),
        ),
      ),
    );
    expect(tester.getSize(find.byType(AppBadge)).width, lessThan(100));
    expect(tester.getSize(find.byType(AppBadge)).height, 24);
  });
}
