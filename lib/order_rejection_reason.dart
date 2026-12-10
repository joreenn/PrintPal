enum OrderRejectionReason {
  unreadablePdf(
    'Unreadable PDF',
    'The shop could not open your PDF. Export a readable copy and upload it again.',
  ),
  paperUnavailable(
    'Paper size unavailable',
    'The requested paper size is unavailable. Choose a different paper size and reorder.',
  ),
  pickupUnavailable(
    'Pickup time unavailable',
    'The shop cannot meet the requested pickup time. Choose a different pickup time and reorder.',
  ),
  other('Other');

  const OrderRejectionReason(this.label, [this.feedback]);

  final String label;
  final String? feedback;

  static OrderRejectionReason fromFeedback(String? feedback) {
    final message = feedback?.trim() ?? '';
    for (final reason in values) {
      final preset = reason.feedback;
      // The rejection dialog adds staff notes after a blank line.
      if (preset != null &&
          (message == preset || message.startsWith('$preset\n\n'))) {
        return reason;
      }
    }
    return other;
  }
}
