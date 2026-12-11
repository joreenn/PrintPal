import 'package:flutter/material.dart';

bool validateAndRevealFirstError(FormState form) {
  FocusScope.of(form.context).unfocus();
  final invalid = form.validateGranularly();
  if (invalid.isEmpty) return true;

  final field = invalid.first;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!field.mounted) return;
    final context = field.context;
    Scrollable.ensureVisible(
      context,
      alignment: 0.2,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  });
  return false;
}
