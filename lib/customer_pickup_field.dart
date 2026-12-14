import 'package:flutter/material.dart';

import 'order_display.dart';

class CustomerPickupField extends FormField<DateTime> {
  CustomerPickupField({
    super.key,
    super.initialValue,
    super.enabled,
    required ValueChanged<DateTime> onChanged,
    DateTime Function() clock = DateTime.now,
  }) : super(
         autovalidateMode: AutovalidateMode.onUserInteraction,
         validator: (pickup) {
           if (pickup == null) return 'Choose a pickup date and time.';
           if (!pickup.isAfter(clock())) {
             return 'Choose a pickup time in the future.';
           }
           return null;
         },
         builder: (field) =>
             _PickupOptions(field: field, onChanged: onChanged, clock: clock),
       );
}

class _PickupOptions extends StatelessWidget {
  const _PickupOptions({
    required this.field,
    required this.onChanged,
    required this.clock,
  });

  final FormFieldState<DateTime> field;
  final ValueChanged<DateTime> onChanged;
  final DateTime Function() clock;

  bool get _enabled => field.widget.enabled;

  void _select(DateTime pickup) {
    if (!field.mounted || !_enabled) return;
    FocusManager.instance.primaryFocus?.unfocus();
    field.didChange(pickup);
    onChanged(pickup);
  }

  Future<void> _enterTime(
    BuildContext context, {
    bool chooseDate = false,
  }) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final now = clock().toLocal();
    final today = DateUtils.dateOnly(now);
    final firstDate = DateUtils.dateOnly(
      DateTime(now.year, now.month, now.day, now.hour, now.minute + 1),
    );
    final selected = field.value?.toLocal();
    final upcoming = selected != null && selected.isAfter(now)
        ? selected
        : null;
    var date = DateUtils.dateOnly(upcoming ?? today);

    if (chooseDate || date.isBefore(firstDate)) {
      final lastDate = DateTime(today.year + 1, today.month, today.day);
      final picked = await showDatePicker(
        context: context,
        currentDate: now,
        initialDate: date.isBefore(firstDate) || date.isAfter(lastDate)
            ? firstDate
            : date,
        firstDate: firstDate,
        lastDate: lastDate,
        helpText: 'Pickup date',
        confirmText: 'Next',
      );
      if (!context.mounted || picked == null) return;
      date = picked;
    }

    final suggested = upcoming ?? now.add(const Duration(minutes: 30));
    final initialTime =
        DateUtils.isSameDay(date, now) && !DateUtils.isSameDay(suggested, now)
        ? const TimeOfDay(hour: 23, minute: 59)
        : TimeOfDay.fromDateTime(suggested);
    final entered = await showTimePicker(
      context: context,
      initialTime: initialTime,
      initialEntryMode: TimePickerEntryMode.inputOnly,
      helpText: 'Pickup time',
      confirmText: 'Set time',
    );
    if (!context.mounted || entered == null) return;
    _select(
      DateTime(date.year, date.month, date.day, entered.hour, entered.minute),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = clock().toLocal();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final minute = now.subtract(
      Duration(
        seconds: now.second,
        milliseconds: now.millisecond,
        microseconds: now.microsecond,
      ),
    );
    final todayTimes = [
      minute.add(const Duration(minutes: 30)),
      minute.add(const Duration(hours: 1)),
    ].where((pickup) => DateUtils.isSameDay(now, pickup));
    final selected = field.value?.toLocal();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text('Preferred pickup', style: theme.textTheme.titleMedium),
        if (todayTimes.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Today', style: theme.textTheme.titleSmall),
              for (final pickup in todayTimes)
                ChoiceChip(
                  label: Text(TimeOfDay.fromDateTime(pickup).format(context)),
                  selected:
                      selected != null && pickup.isAtSameMomentAs(selected),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: _enabled ? (_) => _select(pickup) : null,
                ),
            ],
          ),
        Wrap(
          children: [
            TextButton.icon(
              onPressed: _enabled ? () => _enterTime(context) : null,
              icon: const Icon(Icons.schedule_outlined, size: 18),
              label: const Text('Custom time'),
            ),
            TextButton.icon(
              onPressed: _enabled
                  ? () => _enterTime(context, chooseDate: true)
                  : null,
              icon: const Icon(Icons.event_outlined, size: 18),
              label: const Text('Other date'),
            ),
          ],
        ),
        if (selected != null)
          Semantics(
            liveRegion: true,
            child: Text(
              DateUtils.isSameDay(now, selected)
                  ? 'Today · ${TimeOfDay.fromDateTime(selected).format(context)}'
                  : formatOrderDateTime(
                      context,
                      selected,
                      includeYear: now.year != selected.year,
                    ),
              style: theme.textTheme.titleSmall,
            ),
          ),
        if (field.errorText case final error?)
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ),
      ],
    );
  }
}
