import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_pal/print_pal_layout.dart';
import 'package:print_pal/print_pal_theme.dart';

void main() {
  testWidgets('Only the enabled primary action paints the gradient', (
    tester,
  ) async {
    var submissions = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: printPalTheme(),
        home: Scaffold(
          body: Column(
            children: [
              PrintPalPrimaryButton.icon(
                onPressed: () => submissions++,
                icon: const Icon(Icons.check),
                label: const Text('Place order'),
              ),
              const PrintPalPrimaryButton(
                onPressed: null,
                child: Text('Review order'),
              ),
              FilledButton.tonal(
                onPressed: () {},
                child: const Text('View PDF'),
              ),
            ],
          ),
        ),
      ),
    );

    final gradient = find.byWidgetPredicate((widget) {
      final decoration = widget is Ink ? widget.decoration : null;
      return decoration is BoxDecoration &&
          decoration.gradient == PrintPalGradients.primaryAction;
    });
    expect(gradient, findsOneWidget);
    expect(
      find.ancestor(of: gradient, matching: find.byType(PrintPalPrimaryButton)),
      findsOneWidget,
    );
    await tester.tap(find.text('Place order'));
    expect(submissions, 1);
  });
}
