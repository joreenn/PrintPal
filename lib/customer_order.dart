import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:pdfx/pdfx.dart';

import 'order_display.dart';
import 'order_models.dart';
import 'order_pdf_preview.dart';
import 'order_store.dart' show OrderActionException;

class NewPrintOrderScreen extends StatefulWidget {
  const NewPrintOrderScreen({
    super.key,
    required this.rates,
    required this.onSubmit,
    required this.onPlaced,
    this.pdfLimit = maxPdfBytes,
    this.previousOrder,
    this.readOriginalPdf,
  });

  final RateTable rates;
  final int pdfLimit;
  final Future<String> Function(OrderDraft, Uint8List) onSubmit;
  final void Function(String) onPlaced;
  final PrintOrder? previousOrder;
  final Future<Uint8List> Function()? readOriginalPdf;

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
  bool _customPages = false;
  bool _doubleSided = false;
  DateTime? _preferredPickup;

  bool get _isReorder => widget.previousOrder != null;
  int get _pdfLimitMb => (widget.pdfLimit / 1000000).floor();

  @override
  void initState() {
    super.initState();
    final draft = widget.previousOrder?.draft;
    if (draft == null) return;
    _paperSize = draft.paperSize;
    _mode = draft.mode;
    _doubleSided = draft.doubleSided;
    _customPages = draft.pages.length != draft.pageCount;
    if (_customPages) _pages.text = formatPageRanges(draft.pages);
    if (draft.mode == PrintMode.mixed) {
      _colorPages.text = formatPageRanges(draft.colorPages);
    }
    _copies.text = draft.copies.toString();
    _instructions.text = draft.instructions;
    _name.text = draft.customerName;
    _phone.text = draft.phone;
  }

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

  Future<void> _choosePdf() => _loadPdf(
    _pickPdf,
    failureMessage: _pdf == null
        ? 'Choose a readable PDF that opens without a password.'
        : 'Could not open that PDF. Your previous PDF is still selected.',
  );

  Future<({String name, Uint8List bytes})?> _pickPdf() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (result == null || !mounted) return null;
      final picked = result.files.single;
      _checkPdfSize(picked.size);
      final path = picked.path;
      if (path == null || !picked.name.toLowerCase().endsWith('.pdf')) {
        throw const FormatException(
          'Choose a readable PDF that opens without a password.',
        );
      }
      return (name: picked.name, bytes: await File(path).readAsBytes());
    } finally {
      if (Platform.isAndroid) {
        try {
          await FilePicker.clearTemporaryFiles();
        } catch (_) {
          debugPrint('PrintPal could not clear the file picker cache.');
        }
      }
    }
  }

  void _checkPdfSize(int bytes) {
    if (bytes > widget.pdfLimit) {
      throw FormatException('Choose a PDF that is $_pdfLimitMb MB or smaller.');
    }
  }

  Future<void> _useOriginalPdf(
    PrintOrder order,
    Future<Uint8List> Function() read,
  ) => _loadPdf(
    () async => (name: order.draft.fileName, bytes: await read()),
    failureMessage:
        'Could not open the original PDF. Choose a PDF from your device.',
  );

  Future<void> _loadPdf(
    Future<({String name, Uint8List bytes})?> Function() load, {
    required String failureMessage,
  }) async {
    if (_selectingFile) return;
    setState(() {
      _selectingFile = true;
      _fileError = null;
    });
    try {
      final file = await load();
      if (!mounted || file == null) return;
      _checkPdfSize(file.bytes.lengthInBytes);
      if (file.bytes.isEmpty) {
        throw const FormatException('This PDF has no printable pages.');
      }
      final document = await PdfDocument.openData(file.bytes);
      final int pageCount;
      try {
        pageCount = document.pagesCount;
      } finally {
        await document.close();
      }
      if (pageCount < 1) {
        throw const FormatException('This PDF has no printable pages.');
      }
      if (!mounted) return;
      setState(() {
        _pdf = file.bytes;
        _fileName = file.name;
        _pageCount = pageCount;
        if (!_isReorder) {
          _customPages = false;
          _pages.clear();
          _colorPages.clear();
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _fileError = error is FormatException ? error.message : failureMessage;
      });
    } finally {
      if (mounted) setState(() => _selectingFile = false);
    }
  }

  List<int> _selectedPages() {
    if (!_customPages) {
      if (_pageCount > maxPrintPages) {
        throw const FormatException(printPagesError);
      }
      return List.generate(_pageCount, (index) => index + 1);
    }
    if (_pages.text.trim().isEmpty) {
      throw const FormatException('Enter the pages to print.');
    }
    return _parsePageRanges(_pages.text, _pageCount);
  }

  List<int>? _previewPages() {
    try {
      return _selectedPages();
    } on FormatException {
      // Keep the document available while a page range is being edited.
      return null;
    }
  }

  void _changeCopies(int copies) {
    setState(() => _copies.text = copies.toString());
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
    if (pdf == null) return;
    if (!_form.currentState!.validate()) {
      _showValidationMessage(context, 'Check your print settings.');
      return;
    }
    if (!_customPages && _pageCount > maxPrintPages) {
      _showValidationMessage(context, printPagesError);
      return;
    }
    final quote = _estimate();
    if (quote == null) return;

    final pages = _selectedPages();
    final colorPages = _selectedColorPages(pages);
    final fileName = _fileName!;
    final allPagesLabel = _pageCount == 1 ? '1 page' : '$_pageCount pages';
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _ReviewOrderScreen(
          fileName: fileName,
          pdf: pdf,
          selectedPages: pages,
          paperSize: _paperSize,
          mode: _mode,
          pages: _customPages ? _pages.text.trim() : 'All ($allPagesLabel)',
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
    final quote = _estimate();
    final copies = int.tryParse(_copies.text);
    final rate = widget.rates[_paperSize];
    final previous = widget.previousOrder;
    final readOriginal = widget.readOriginalPdf;
    final pageValidation = _isReorder && _pdf != null
        ? AutovalidateMode.always
        : AutovalidateMode.onUserInteraction;

    return _OrderScaffold(
      title: _isReorder ? 'Fix and reorder' : 'New print order',
      summaryLabel: 'Estimated total',
      summaryAmount: quote?.total,
      action: FilledButton.icon(
        onPressed: _selectingFile || _pdf == null ? null : _review,
        label: const Text('Review order'),
        icon: const Icon(Icons.arrow_forward_rounded),
        iconAlignment: IconAlignment.end,
      ),
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 24,
          children: [
            if (previous != null)
              OrderRejectionFeedback(reason: previous.rejectionReason),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                _PdfSelection(
                  fileName: _fileName,
                  pageCount: _pageCount,
                  maxMegabytes: _pdfLimitMb,
                  selecting: _selectingFile,
                  onChoose: _choosePdf,
                ),
                if (_pdf case final pdf?)
                  OrderPdfPreviewButton(
                    fileName: _fileName!,
                    pdf: pdf,
                    readSelectedPages: _previewPages,
                    enabled: !_selectingFile,
                  ),
                if (previous != null && readOriginal != null && _pdf == null)
                  OutlinedButton.icon(
                    onPressed: _selectingFile
                        ? null
                        : () => _useOriginalPdf(previous, readOriginal),
                    icon: const Icon(Icons.history),
                    label: const Text('Use original PDF'),
                  ),
                if (_fileError case final error?) _FormError(message: error),
              ],
            ),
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
                _OrderOptions<PrintMode>(
                  label: 'Print mode',
                  value: _mode,
                  options: const {
                    PrintMode.blackAndWhite: 'Black & white',
                    PrintMode.color: 'Color',
                    PrintMode.mixed: 'Mixed',
                  },
                  onChanged: (mode) => setState(() => _mode = mode),
                ),
                _ReviewDetail(
                  label: 'Per side',
                  value:
                      '${_peso(rate.blackAndWhite)} B&W · ${_peso(rate.color)} color',
                ),
                _OrderOptions<bool>(
                  label: 'Sides',
                  value: _doubleSided,
                  options: const {false: 'Single-sided', true: 'Double-sided'},
                  onChanged: (value) => setState(() => _doubleSided = value),
                ),
              ],
            ),
            _OrderSection(
              title: 'Pages and copies',
              children: [
                _OrderOptions<bool>(
                  label: 'Pages to print',
                  value: _customPages,
                  options: const {false: 'All pages', true: 'Custom range'},
                  onChanged: _pdf == null
                      ? null
                      : (value) => setState(() => _customPages = value),
                ),
                if (_customPages)
                  TextFormField(
                    controller: _pages,
                    autovalidateMode: pageValidation,
                    validator: _validatePages,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Page range',
                      hintText: 'e.g. 1-5, 9',
                    ),
                  ),
                if (_mode == PrintMode.mixed && _pdf != null)
                  TextFormField(
                    controller: _colorPages,
                    autovalidateMode: pageValidation,
                    validator: _validateColorPages,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Color pages',
                      hintText: 'e.g. 9, 10',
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
                  textAlign: TextAlign.center,
                  decoration: InputDecoration(
                    labelText: 'Copies',
                    prefixIcon: IconButton(
                      onPressed:
                          copies != null &&
                              copies > 1 &&
                              copies <= maxPrintCopies
                          ? () => _changeCopies(copies - 1)
                          : null,
                      tooltip: 'One fewer copy',
                      icon: const Icon(Icons.remove_rounded),
                    ),
                    suffixIcon: IconButton(
                      onPressed:
                          copies != null &&
                              copies >= 1 &&
                              copies < maxPrintCopies
                          ? () => _changeCopies(copies + 1)
                          : null,
                      tooltip: 'One more copy',
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ),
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
          ],
        ),
      ),
    );
  }
}

class _ReviewOrderScreen extends StatefulWidget {
  const _ReviewOrderScreen({
    required this.fileName,
    required this.pdf,
    required this.selectedPages,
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
  final Uint8List pdf;
  final List<int> selectedPages;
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
  final _contact = GlobalKey();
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
      FocusScope.of(context).unfocus();
      if (_contact.currentContext case final contact?) {
        await Scrollable.ensureVisible(
          contact,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      }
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
        summaryLabel: 'Estimated total',
        summaryAmount: quote.total,
        action: FilledButton.icon(
          onPressed: _submitting ? null : _placeOrder,
          icon: _submitting
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.check_rounded),
          label: Text(_submitting ? 'Placing order…' : 'Place order'),
        ),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 24,
            children: [
              _OrderSection(
                title: 'Print summary',
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.outlineVariant),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        spacing: 12,
                        children: [
                          Icon(
                            Icons.picture_as_pdf_outlined,
                            color: colors.primary,
                          ),
                          Expanded(
                            child: Text(
                              widget.fileName,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  OrderPdfPreviewButton(
                    fileName: widget.fileName,
                    pdf: widget.pdf,
                    readSelectedPages: () => widget.selectedPages,
                    enabled: !_submitting,
                  ),
                  _ReviewDetail(label: 'Paper', value: widget.paperSize.label),
                  _ReviewDetail(
                    label: 'Layout',
                    value: '$copiesLabel · $sidesLabel',
                  ),
                  _ReviewDetail(label: 'Print mode', value: widget.mode.label),
                  _ReviewDetail(label: 'Pages', value: widget.pages),
                  if (widget.mode == PrintMode.mixed)
                    _ReviewDetail(
                      label: 'Color pages',
                      value: widget.colorPages,
                    ),
                  if (widget.instructions.isNotEmpty)
                    _ReviewDetail(
                      label: 'Instructions',
                      value: widget.instructions,
                    ),
                ],
              ),
              _OrderSection(
                title: 'Price breakdown',
                children: [
                  if (quote.blackAndWhitePages > 0)
                    _PriceLine(
                      label: 'Black & white',
                      sides: quote.blackAndWhitePages,
                      copies: quote.copies,
                      rate: quote.rate.blackAndWhite,
                      subtotal: quote.blackAndWhiteSubtotal,
                    ),
                  if (quote.colorPages > 0)
                    _PriceLine(
                      label: 'Color',
                      sides: quote.colorPages,
                      copies: quote.copies,
                      rate: quote.rate.color,
                      subtotal: quote.colorSubtotal,
                    ),
                ],
              ),
              _OrderSection(
                key: _contact,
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
                        canRequestFocus: !_submitting,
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
                  const _ReviewDetail(label: 'Payment', value: 'At pickup'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PdfSelection extends StatelessWidget {
  const _PdfSelection({
    required this.fileName,
    required this.pageCount,
    required this.maxMegabytes,
    required this.selecting,
    required this.onChoose,
  });

  final String? fileName;
  final int pageCount;
  final int maxMegabytes;
  final bool selecting;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = fileName ?? 'Choose PDF';
    final detail = fileName == null
        ? 'Up to $maxMegabytes MB'
        : '$pageCount ${pageCount == 1 ? 'page' : 'pages'}';
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        enabled: !selecting,
        hint: fileName == null ? null : 'Replace PDF',
        child: InkWell(
          onTap: selecting ? null : onChoose,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              spacing: 12,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Icon(
                      fileName == null
                          ? Icons.upload_file_outlined
                          : Icons.picture_as_pdf_outlined,
                      size: 24,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        selecting ? 'Checking PDF…' : title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(detail, style: theme.textTheme.bodyMedium),
                    ],
                  ),
                ),
                if (selecting)
                  const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (fileName == null)
                  Icon(Icons.add_rounded, color: colors.primary)
                else
                  Text(
                    'Replace',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.primary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FormError extends StatelessWidget {
  const _FormError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Icon(Icons.error_outline_rounded, color: colors.error, size: 18),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.error),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewDetail extends StatelessWidget {
  const _ReviewDetail({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          flex: 2,
          child: Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _OrderScaffold extends StatelessWidget {
  const _OrderScaffold({
    required this.title,
    required this.summaryLabel,
    required this.summaryAmount,
    required this.action,
    required this.child,
  });

  final String title;
  final String summaryLabel;
  final int? summaryAmount;
  final Widget action;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final total = Text(
      summaryAmount == null ? '—' : _peso(summaryAmount!),
      style: theme.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w800,
        color: colors.onSurface,
      ),
    );
    final label = Text(summaryLabel, style: theme.textTheme.labelLarge);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        top: false,
        bottom: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: child,
            ),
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
          minimum: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Align(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact =
                      constraints.maxWidth >= 340 &&
                      MediaQuery.textScalerOf(context).scale(16) <= 18;
                  if (compact) {
                    return Row(
                      spacing: 16,
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [label, total],
                          ),
                        ),
                        Expanded(flex: 2, child: action),
                      ],
                    );
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Row(
                        spacing: 12,
                        children: [
                          Expanded(child: label),
                          Flexible(child: total),
                        ],
                      ),
                      action,
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OrderSection extends StatelessWidget {
  const _OrderSection({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        const Divider(height: 1),
        Semantics(
          header: true,
          child: Text(title, style: theme.textTheme.titleLarge),
        ),
        ...children,
      ],
    );
  }
}

class _OrderOptions<T> extends StatelessWidget {
  const _OrderOptions({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleSmall),
      Wrap(
        spacing: 8,
        children: [
          for (final option in options.entries)
            ChoiceChip(
              label: Text(option.value),
              selected: value == option.key,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: onChanged == null
                  ? null
                  : (_) => onChanged!(option.key),
            ),
        ],
      ),
    ],
  );
}

class _PriceLine extends StatelessWidget {
  const _PriceLine({
    required this.label,
    required this.sides,
    required this.copies,
    required this.rate,
    required this.subtotal,
  });

  final String label;
  final int sides;
  final int copies;
  final int rate;
  final int subtotal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sidesLabel = sides == 1 ? '1 side' : '$sides sides';
    final copiesLabel = copies == 1 ? '1 copy' : '$copies copies';
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.titleSmall),
              Text(
                '$sidesLabel × $copiesLabel × ${_peso(rate)}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Text(
              _peso(subtotal),
              textAlign: TextAlign.end,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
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
