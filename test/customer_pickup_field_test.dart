import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_pal/customer_pickup_field.dart';
import 'package:print_pal/print_pal_theme.dart';

void main() {
  testWidgets('chooses a pickup today without opening a picker', (
    tester,
  ) async {
    final field = GlobalKey<FormFieldState<DateTime>>();
    DateTime? chosen;
    await _showPickup(
      tester,
      field: field,
      now: DateTime(2026, 12, 12, 10),
      onChanged: (pickup) => chosen = pickup,
    );

    expect(field.currentState!.validate(), isFalse);
    await tester.pumpAndSettle();
    expect(find.text('Choose a pickup date and time.'), findsOneWidget);
    await tester.tap(find.text('10:30 AM'));
    await tester.pumpAndSettle();

    expect(chosen, DateTime(2026, 12, 12, 10, 30));
    expect(field.currentState!.validate(), isTrue);
    expect(find.text('Today · 10:30 AM'), findsOneWidget);
    expect(find.byType(DatePickerDialog), findsNothing);
    expect(find.byType(TimePickerDialog), findsNothing);
  });

  testWidgets('opens typed time entry and validates past pickups', (
    tester,
  ) async {
    final field = GlobalKey<FormFieldState<DateTime>>();
    final now = DateTime(2026, 12, 12, 10);
    await _showPickup(tester, field: field, now: now, use24HourTime: true);

    await tester.tap(find.text('Custom time'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsNothing);
    await _enterTime(tester, hour: '09', minute: '45');
    expect(field.currentState!.validate(), isFalse);
    await tester.pumpAndSettle();
    expect(find.text('Choose a pickup time in the future.'), findsOneWidget);

    await tester.tap(find.text('Custom time'));
    await tester.pumpAndSettle();
    await _enterTime(tester, hour: '14', minute: '25');
    expect(field.currentState!.value, DateTime(2026, 12, 12, 14, 25));
    expect(field.currentState!.validate(), isTrue);
    expect(find.text('Today · 14:25'), findsOneWidget);
  });

  testWidgets('accepts a different date and a typed afternoon time', (
    tester,
  ) async {
    final field = GlobalKey<FormFieldState<DateTime>>();
    await _showPickup(tester, field: field, now: DateTime(2026, 12, 12, 10));

    await tester.tap(find.text('Other date'));
    await tester.pumpAndSettle();
    final calendar = find.byType(DatePickerDialog);
    await tester.tap(find.descendant(of: calendar, matching: find.text('14')));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await _enterTime(tester, hour: '2', minute: '15', afternoon: true);

    expect(field.currentState!.value, DateTime(2026, 12, 14, 14, 15));
    expect(field.currentState!.validate(), isTrue);
  });

  testWidgets('Today shortcuts never suggest a time after midnight', (
    tester,
  ) async {
    final field = GlobalKey<FormFieldState<DateTime>>();
    await _showPickup(
      tester,
      field: field,
      now: DateTime(2026, 12, 12, 23, 10),
    );

    expect(find.byType(ChoiceChip), findsOneWidget);
    expect(find.text('11:40 PM'), findsOneWidget);
    expect(find.text('12:10 AM'), findsNothing);
    expect(find.text('Other date'), findsOneWidget);
  });

  testWidgets('Custom time starts on the next date at 11:59 PM', (
    tester,
  ) async {
    final field = GlobalKey<FormFieldState<DateTime>>();
    await _showPickup(
      tester,
      field: field,
      now: DateTime(2026, 12, 31, 23, 59, 30),
      use24HourTime: true,
    );

    await tester.tap(find.text('Custom time'));
    await tester.pumpAndSettle();
    final calendar = tester.widget<DatePickerDialog>(
      find.byType(DatePickerDialog),
    );
    expect(calendar.firstDate, DateTime(2027, 1, 1));
    expect(calendar.initialDate, DateTime(2027, 1, 1));

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await _enterTime(tester, hour: '09', minute: '15');
    expect(field.currentState!.value, DateTime(2027, 1, 1, 9, 15));
    expect(field.currentState!.validate(), isTrue);
  });
}

Future<void> _showPickup(
  WidgetTester tester, {
  required GlobalKey<FormFieldState<DateTime>> field,
  required DateTime now,
  bool use24HourTime = false,
  ValueChanged<DateTime>? onChanged,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: printPalTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(alwaysUse24HourFormat: use24HourTime),
        child: child!,
      ),
      home: Scaffold(
        body: Form(
          child: CustomerPickupField(
            key: field,
            clock: () => now,
            onChanged: onChanged ?? (_) {},
          ),
        ),
      ),
    ),
  );
}

Future<void> _enterTime(
  WidgetTester tester, {
  required String hour,
  required String minute,
  bool afternoon = false,
}) async {
  final dialog = find.byType(TimePickerDialog);
  expect(
    tester.widget<TimePickerDialog>(dialog).initialEntryMode,
    TimePickerEntryMode.inputOnly,
  );
  final fields = find.descendant(
    of: dialog,
    matching: find.byType(TextFormField),
  );
  expect(fields, findsNWidgets(2));
  await tester.enterText(fields.at(0), hour);
  await tester.enterText(fields.at(1), minute);
  if (afternoon) await tester.tap(find.text('PM'));
  await tester.tap(find.text('Set time'));
  await tester.pumpAndSettle();
}
