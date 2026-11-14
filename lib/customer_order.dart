import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:pdfx/pdfx.dart';

import 'order_models.dart';
import 'order_store.dart' show OrderActionException;

class NewPrintOrderScreen extends StatefulWidget {
  const NewPrintOrderScreen({
    super.key,
    required this.rates,
    required this.onSubmit,
    required this.onPlaced,
  });

  final RateTable rates;
  final Future<String> Function(OrderDraft, Uint8List) onSubmit;
  final void Function(String) onPlaced;

  @override
  State<NewPrintOrderScreen> createState() => _NewPrintOrderScreenState();
}

class _NewPrintOrderScreenState extends State<NewPrintOrderScreen> {
  final _form = GlobalKey<FormState>();
  final _pages = TextEditingController();
  final _colorPages = TextEditingController();
  final _copies = TextEditingController(text: '1');
  final _instructions = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  Uint8List? _pdf;
  String? _fileName;
  String? _fileError;
  int _pageCount = 0;
  bool _selectingFile = false;
  PaperSize _paperSize = PaperSize.a4;
  PrintMode _mode = PrintMode.blackAndWhite;
  bool _doubleSided = false;
  DateTime? _preferredPickup;

  @override
  void dispose() {
    _pages.dispose();
    _colorPages.dispose();
    _copies.dispose();
    _instructions.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _choosePdf() async {
    setState(() {
      _selectingFile = true;
      _fileError = null;
    });
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (result == null || !mounted) return;
      final picked = result.files.single;
      if (picked.size > maxPdfBytes) {
        throw const FormatException(pdfSizeError);
      }
      final path = picked.path;
      if (path == null || !picked.name.toLowerCase().endsWith('.pdf')) {
        throw const FormatException(
          'Choose a readable PDF that opens without a password.',
        );
      }
      final document = await PdfDocument.openFile(path);
      final count = document.pagesCount;
      await document.close();
      final bytes = await File(path).readAsBytes();
      if (count < 1 || bytes.isEmpty) {
        throw const FormatException('This PDF has no printable pages.');
      }
      if (!mounted) return;
      setState(() {
        _pdf = bytes;
        _fileName = picked.name;
        _pageCount = count;
        _pages.clear();
        _colorPages.clear();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _fileError = error is FormatException
            ? error.message
            : _pdf == null
            ? 'Choose a readable PDF that opens without a password.'
            : 'Could not open that PDF. Your previous PDF is still selected.';
      });
    } finally {
      if (Platform.isAndroid) {
        try {
          await FilePicker.clearTemporaryFiles();
        } catch (_) {
          debugPrint('PrintPal could not clear the file picker cache.');
        }
      }
      if (mounted) setState(() => _selectingFile = false);
    }
  }

  List<int> _selectedPages() {
    if (_pages.text.trim().isEmpty) {
      if (_pageCount > maxPrintPages) {
        throw const FormatException(printPagesError);
      }
      return List.generate(_pageCount, (index) => index + 1);
    }
    return _parsePageRanges(_pages.text, _pageCount);
  }

  List<int> _selectedColorPages(List<int> pages) {
    return switch (_mode) {
      PrintMode.blackAndWhite => [],
      PrintMode.color => pages,
      PrintMode.mixed => _parsePageRanges(_colorPages.text, _pageCount),
    };
  }

  PrintQuote? _estimate() {
    final copies = int.tryParse(_copies.text);
    if (_pdf == null ||
        copies == null ||
        copies < 1 ||
        copies > maxPrintCopies) {
      return null;
    }
    try {
      final pages = _selectedPages();
      final color = _selectedColorPages(pages);
      if (pages.isEmpty || !pages.toSet().containsAll(color)) return null;
      return PrintQuote(
        rate: widget.rates[_paperSize],
        blackAndWhitePages: pages.length - color.length,
        colorPages: color.length,
        copies: copies,
      );
    } on FormatException {
      return null;
    }
  }

  String? _validatePages(String? value) {
    if (_pdf == null) return null;
    try {
      _selectedPages();
      return null;
    } on FormatException catch (error) {
      return error.message;
    }
  }

  String? _validateColorPages(String? value) {
    if (_pdf == null) return null;
    if ((value ?? '').trim().isEmpty) {
      return 'Enter the pages to print in color.';
    }
    final List<int> color;
    try {
      color = _selectedColorPages([]);
    } on FormatException catch (error) {
      return error.message;
    }
    try {
      final selected = _selectedPages().toSet();
      if (!selected.containsAll(color)) {
        return 'Color pages must be included in the pages to print.';
      }
    } on FormatException {
      // The page range field already displays this validation error.
    }
    return null;
  }

  Future<void> _review() async {
    FocusScope.of(context).unfocus();
    final pdf = _pdf;
    if (pdf == null) {
      setState(() => _fileError = 'Choose a PDF to continue.');
    }
    if (!_form.currentState!.validate() || pdf == null) {
      _showValidationMessage(
        context,
        pdf == null
            ? 'Choose a PDF to continue.'
            : 'Check your print settings.',
      );
      return;
    }
    final quote = _estimate();
    if (quote == null) return;

    final pages = _selectedPages();
    final colorPages = _selectedColorPages(pages);
    final fileName = _fileName!;
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _ReviewOrderScreen(
          fileName: fileName,
          paperSize: _paperSize,
          mode: _mode,
          pages: _pages.text.trim().isEmpty
              ? 'All ($_pageCount pages)'
              : _pages.text.trim(),
          colorPages: _colorPages.text.trim(),
          doubleSided: _doubleSided,
          instructions: _instructions.text.trim(),
          quote: quote,
          name: _name,
          phone: _phone,
          preferredPickup: _preferredPickup,
          onPickupChanged: (value) => _preferredPickup = value,
          onSubmit: (pickup) => widget.onSubmit(
            OrderDraft(
              fileName: fileName,
              pageCount: _pageCount,
              pages: pages,
              colorPages: colorPages,
              paperSize: _paperSize,
              mode: _mode,
              doubleSided: _doubleSided,
              copies: quote.copies,
              instructions: _instructions.text.trim(),
              customerName: _name.text.trim(),
              phone: _phone.text.trim(),
              preferredPickup: pickup,
            ),
            pdf,
          ),
        ),
      ),
    );
    if (mounted && id != null) widget.onPlaced(id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rate = widget.rates[_paperSize];
    final quote = _estimate();

    return _OrderScaffold(
      title: 'New print order',
      action: FilledButton.icon(
        onPressed: _selectingFile ? null : _review,
        label: const Text('Review order'),
        icon: const Icon(Icons.arrow_forward_rounded),
        iconAlignment: IconAlignment.end,
      ),
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _OrderSection(
              title: 'Document',
              children: [
                Material(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    onTap: _selectingFile ? null : _choosePdf,
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Icon(
                            Icons.picture_as_pdf_outlined,
                            color: colors.onPrimaryContainer,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _fileName ?? 'Choose PDF',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: colors.onPrimaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _pdf == null
                                      ? 'Select a file from your device'
                                      : '$_pageCount ${_pageCount == 1 ? 'page' : 'pages'} · Tap to replace',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onPrimaryContainer,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          if (_selectingFile)
                            const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          else
                            Icon(
                              _pdf == null
                                  ? Icons.upload_file_outlined
                                  : Icons.check_circle_outline_rounded,
                              color: colors.onPrimaryContainer,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_fileError case final error?)
                  Text(
                    error,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.error,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _OrderSection(
              title: 'Print settings',
              children: [
                DropdownButtonFormField<PaperSize>(
                  initialValue: _paperSize,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Paper size'),
                  items: [
                    for (final size in PaperSize.values)
                      DropdownMenuItem(value: size, child: Text(size.label)),
                  ],
                  onChanged: (size) => setState(() => _paperSize = size!),
                ),
                DropdownButtonFormField<PrintMode>(
                  initialValue: _mode,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Print mode'),
                  items: [
                    for (final mode in PrintMode.values)
                      DropdownMenuItem(value: mode, child: Text(mode.label)),
                  ],
                  onChanged: (mode) => setState(() => _mode = mode!),
                ),
                TextFormField(
                  enabled: _pdf != null,
                  controller: _pages,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: _validatePages,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Pages to print',
                    hintText: 'All pages',
                    helperText: _pdf == null
                        ? 'Choose a PDF to select pages.'
                        : 'Leave blank for all pages, or enter ranges like 1-5, 9.',
                    helperMaxLines: 2,
                  ),
                ),
                if (_mode == PrintMode.mixed)
                  TextFormField(
                    enabled: _pdf != null,
                    controller: _colorPages,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    validator: _validateColorPages,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Color pages',
                      hintText: 'e.g. 9, 10',
                      helperText:
                          'Other selected pages use the black-and-white rate.',
                      helperMaxLines: 2,
                    ),
                  ),
                TextFormField(
                  controller: _copies,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: (value) {
                    final copies = int.tryParse(value ?? '');
                    if (copies == null ||
                        copies < 1 ||
                        copies > maxPrintCopies) {
                      return printCopiesError;
                    }
                    return null;
                  },
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Copies'),
                ),
                DropdownButtonFormField<bool>(
                  initialValue: _doubleSided,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Sides'),
                  items: const [
                    DropdownMenuItem(value: false, child: Text('Single-sided')),
                    DropdownMenuItem(value: true, child: Text('Double-sided')),
                  ],
                  onChanged: (value) => setState(() => _doubleSided = value!),
                ),
                TextFormField(
                  controller: _instructions,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Printing instructions (optional)',
                    alignLabelWithHint: true,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _OrderSection(
              title: 'Estimated total',
              children: [
                Text(
                  quote == null ? '—' : _peso(quote.total),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  'Per printed side · B&W ${_peso(rate.blackAndWhite)} · Color ${_peso(rate.color)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ReviewOrderScreen extends StatefulWidget {
  const _ReviewOrderScreen({
    required this.fileName,
    required this.paperSize,
    required this.mode,
    required this.pages,
    required this.colorPages,
    required this.doubleSided,
    required this.instructions,
    required this.quote,
    required this.name,
    required this.phone,
    required this.preferredPickup,
    required this.onPickupChanged,
    required this.onSubmit,
  });

  final String fileName;
  final PaperSize paperSize;
  final PrintMode mode;
  final String pages;
  final String colorPages;
  final bool doubleSided;
  final String instructions;
  final PrintQuote quote;
  final TextEditingController name;
  final TextEditingController phone;
  final DateTime? preferredPickup;
  final ValueChanged<DateTime> onPickupChanged;
  final Future<String> Function(DateTime) onSubmit;

  @override
  State<_ReviewOrderScreen> createState() => _ReviewOrderScreenState();
}

class _ReviewOrderScreenState extends State<_ReviewOrderScreen> {
  final _form = GlobalKey<FormState>();
  final _pickupField = GlobalKey<FormFieldState<DateTime>>();
  bool _submitting = false;

  Future<void> _choosePickup() async {
    FocusScope.of(context).unfocus();
    final now = DateTime.now();
    final existing = _pickupField.currentState?.value;
    final initial = existing != null && existing.isAfter(now)
        ? existing
        : now.add(const Duration(hours: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateUtils.dateOnly(now),
      lastDate: DateTime(now.year + 1, now.month, now.day),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null || !mounted) return;
    final pickup = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    _pickupField.currentState!.didChange(pickup);
    widget.onPickupChanged(pickup);
  }

  Future<void> _placeOrder() async {
    if (_submitting) return;
    if (!_form.currentState!.validate()) {
      _showValidationMessage(
        context,
        'Check your contact details and pickup time.',
      );
      return;
    }
    final pickup = _pickupField.currentState!.value!;
    FocusScope.of(context).unfocus();
    setState(() => _submitting = true);
    try {
      final id = await widget.onSubmit(pickup);
      if (mounted) Navigator.of(context).pop(id);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is OrderActionException
                ? error.message
                : 'Could not save the order. Please try again.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final quote = widget.quote;
    final copiesLabel = quote.copies == 1 ? '1 copy' : '${quote.copies} copies';
    final sidesLabel = widget.doubleSided ? 'Double-sided' : 'Single-sided';

    return PopScope(
      canPop: !_submitting,
      child: _OrderScaffold(
        title: 'Review order',
        action: FilledButton(
          onPressed: _submitting ? null : _placeOrder,
          child: Text(_submitting ? 'Placing order…' : 'Place order'),
        ),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _OrderSection(
                title: widget.fileName,
                children: [
                  Text(
                    '${widget.paperSize.label} · $copiesLabel · $sidesLabel',
                  ),
                  Text('${widget.mode.label} · Pages ${widget.pages}'),
                  if (widget.mode == PrintMode.mixed)
                    Text('Color pages: ${widget.colorPages}'),
                  if (widget.instructions.isNotEmpty) Text(widget.instructions),
                  const Divider(),
                  if (quote.blackAndWhitePages > 0)
                    _PriceLine(
                      label: 'Black & white',
                      calculation:
                          '${quote.blackAndWhitePages} × ${quote.copies} × ${_peso(quote.rate.blackAndWhite)}',
                      subtotal: quote.blackAndWhiteSubtotal,
                    ),
                  if (quote.colorPages > 0)
                    _PriceLine(
                      label: 'Color',
                      calculation:
                          '${quote.colorPages} × ${quote.copies} × ${_peso(quote.rate.color)}',
                      subtotal: quote.colorSubtotal,
                    ),
                  const Divider(),
                  _PriceLine(
                    label: 'Estimated total',
                    calculation: 'Charged per printed side',
                    subtotal: quote.total,
                    total: true,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _OrderSection(
                title: 'Contact and pickup',
                children: [
                  TextFormField(
                    enabled: !_submitting,
                    controller: widget.name,
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.name],
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Customer name',
                    ),
                    validator: (value) => (value ?? '').trim().isEmpty
                        ? 'Enter your name.'
                        : null,
                  ),
                  TextFormField(
                    enabled: !_submitting,
                    controller: widget.phone,
                    keyboardType: TextInputType.phone,
                    autofillHints: const [AutofillHints.telephoneNumber],
                    decoration: const InputDecoration(
                      labelText: 'Contact number',
                    ),
                    validator: _validatePhone,
                  ),
                  FormField<DateTime>(
                    key: _pickupField,
                    initialValue: widget.preferredPickup,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    validator: (value) {
                      if (value == null) {
                        return 'Choose a pickup date and time.';
                      }
                      if (!value.isAfter(DateTime.now())) {
                        return 'Choose a pickup time in the future.';
                      }
                      return null;
                    },
                    builder: (field) {
                      final pickup = field.value;
                      final date = pickup == null
                          ? null
                          : MaterialLocalizations.of(
                              context,
                            ).formatMediumDate(pickup);
                      final time = pickup == null
                          ? null
                          : TimeOfDay.fromDateTime(pickup).format(context);
                      return InkWell(
                        onTap: _submitting ? null : _choosePickup,
                        borderRadius: BorderRadius.circular(12),
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'Preferred pickup',
                            suffixIcon: const Icon(Icons.event_outlined),
                            errorText: field.errorText,
                            enabled: !_submitting,
                          ),
                          child: Text(
                            pickup == null
                                ? 'Choose date and time'
                                : '$date · $time',
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _OrderSection(
                title: 'Pay at pickup',
                children: [
                  Text(
                    'The shop will confirm the pickup time and total. If the price changes, you’ll approve the new total before printing.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OrderScaffold extends StatelessWidget {
  const _OrderScaffold({
    required this.title,
    required this.action,
    required this.child,
  });

  final String title;
  final Widget action;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: child,
          ),
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(top: BorderSide(color: colors.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Align(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: SizedBox(width: double.infinity, child: action),
            ),
          ),
        ),
      ),
    );
  }
}

class _OrderSection extends StatelessWidget {
  const _OrderSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _PriceLine extends StatelessWidget {
  const _PriceLine({
    required this.label,
    required this.calculation,
    required this.subtotal,
    this.total = false,
  });

  final String label;
  final String calculation;
  final int subtotal;
  final bool total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.titleSmall),
              Text(
                calculation,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Text(
          _peso(subtotal),
          style: total
              ? theme.textTheme.titleLarge?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w800,
                )
              : theme.textTheme.titleSmall,
        ),
      ],
    );
  }
}

List<int> _parsePageRanges(String text, int pageCount) {
  final syntax = RegExp(r'^(\d+)\s*(?:[-–—]\s*(\d+))?$');
  final pages = <int>{};
  for (final token in text.split(',')) {
    final match = syntax.firstMatch(token.trim());
    if (match == null) {
      throw const FormatException('Use page ranges like 1-5, 9.');
    }
    final start = int.tryParse(match.group(1)!);
    final last = match.group(2);
    final end = last == null ? start : int.tryParse(last);
    if (start == null || end == null || start < 1 || end > pageCount) {
      throw FormatException('Enter page numbers between 1 and $pageCount.');
    }
    if (start > end) {
      throw const FormatException(
        'Write ranges from the first page to the last.',
      );
    }
    for (var page = start; page <= end; page++) {
      pages.add(page);
      if (pages.length > maxPrintPages) {
        throw const FormatException(printPagesError);
      }
    }
  }
  return pages.toList()..sort();
}

String? _validatePhone(String? value) {
  final phone = (value ?? '').trim();
  if (phone.isEmpty) return 'Enter your contact number.';
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  if (!RegExp(r'^\+?[\d ()-]+$').hasMatch(phone) ||
      digits.length < 7 ||
      digits.length > 15) {
    return 'Enter a valid contact number.';
  }
  return null;
}

String _peso(int value) => '₱$value';

void _showValidationMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
