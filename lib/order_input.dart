import 'order_models.dart';

const maxPrintingInstructionsLength = 1000;

final _nameLetter = RegExp(r'\p{L}', unicode: true);
final _contactSeparators = RegExp(r'[ ()-]');
final _contactNumber = RegExp(r'^[0-9]{11}$');
final _wholeNumber = RegExp(r'^[0-9]+$');

String? validateCustomerName(String? value) {
  final name = value?.trim() ?? '';
  if (name.isEmpty) return 'Enter your name.';
  return _nameLetter.hasMatch(name)
      ? null
      : 'Enter a name with at least one letter.';
}

String contactNumberDigits(String value) =>
    value.trim().replaceAll(_contactSeparators, '');

String? validateContactNumber(String? value) {
  final number = value?.trim() ?? '';
  if (number.isEmpty) return 'Enter your contact number.';
  return _contactNumber.hasMatch(contactNumberDigits(number))
      ? null
      : 'Enter an 11-digit contact number.';
}

int? parseCopyCount(String? value) {
  final text = value?.trim() ?? '';
  final count = _wholeNumber.hasMatch(text) ? int.tryParse(text) : null;
  return count != null && count >= 1 && count <= maxPrintCopies ? count : null;
}

String? validatePrintingInstructions(String? value) =>
    (value?.trim().runes.length ?? 0) > maxPrintingInstructionsLength
    ? 'Use up to $maxPrintingInstructionsLength characters for printing instructions.'
    : null;
