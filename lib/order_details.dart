import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';

import 'order_models.dart';
import 'order_store.dart';

class OrderDetailsScreen extends StatefulWidget {
  const OrderDetailsScreen({
    super.key,
    required this.store,
    required this.orderId,
    required this.isStaff,
  });

  final OrderStore store;
  final String orderId;
  final bool isStaff;

  @override
  State<OrderDetailsScreen> createState() => _OrderDetailsScreenState();
}

class _OrderDetailsScreenState extends State<OrderDetailsScreen> {
  bool _busy = false;

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on OrderActionException catch (error) {
      if (mounted) _message(error.message);
    } catch (_) {
      if (mounted) {
        _message('The action could not be completed. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPdf(PrintOrder order) async {
    await _run(() async {
      final bytes = await widget.store.readPdf(order.id);
      if (!mounted) return;
      final cache = await getTemporaryDirectory();
      final folder = await cache.createTemp('printpal_preview_');
      final file = File.fromUri(folder.uri.resolve('document.pdf'));
      try {
        await file.writeAsBytes(bytes);
        final document = await PdfDocument.openFile(file.path);
        try {
          if (!mounted) return;
          final route = MaterialPageRoute<void>(
            builder: (_) =>
                _PdfPreview(fileName: order.draft.fileName, document: document),
          );
          await Navigator.of(context).push(route);
          await route.completed;
        } finally {
          await document.close();
        }
      } finally {
        try {
          if (await file.exists()) await file.delete();
          await folder.delete();
        } on FileSystemException {
          debugPrint('PrintPal could not clear a PDF preview from the cache.');
        }
      }
    });
  }

  Future<void> _savePdf(PrintOrder order) async {
    await _run(() async {
      final bytes = await widget.store.readPdf(order.id);
      if (!mounted) return;
      final path = await FilePicker.saveFile(
        dialogTitle: 'Save the print order PDF',
        fileName: order.draft.fileName,
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        bytes: bytes,
        lockParentWindow: true,
      );
      if (mounted && path != null) _message('PDF saved.');
    });
  }

  Future<void> _confirmPickup(PrintOrder order) async {
    final pickup = await showDialog<DateTime>(
      context: context,
      builder: (_) => _PickupDialog(preferred: order.draft.preferredPickup),
    );
    if (!mounted || pickup == null) return;
    await _run(() => widget.store.accept(order.id, pickup));
  }

  Future<void> _revise(PrintOrder order) async {
    final result = await showDialog<({int total, String reason})>(
      context: context,
      builder: (_) => _RevisionDialog(currentTotal: order.total),
    );
    if (!mounted || result == null) return;
    await _run(
      () => widget.store.revise(
        order.id,
        total: result.total,
        reason: result.reason,
      ),
    );
  }

  Future<void> _reject(PrintOrder order) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => const _RejectDialog(),
    );
    if (!mounted || reason == null) return;
    await _run(() => widget.store.reject(order.id, reason));
  }

  Future<void> _delete(PrintOrder order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete order?'),
        content: Text(
          'Order ${order.id} and its PDF will be permanently removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete order'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _run(() async {
      await widget.store.delete(order.id);
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Order details')),
      body: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final order = widget.store.order(widget.orderId);
          if (order == null) {
            return const Center(child: Text('This order could not be found.'));
          }
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  _OrderHeader(order: order),
                  if (_busy) const LinearProgressIndicator(),
                  if (order.revisedTotal != null &&
                      order.status != OrderStatus.rejected) ...[
                    const SizedBox(height: 16),
                    _RevisionCard(
                      order: order,
                      approve: widget.isStaff || order.revisionApproved || _busy
                          ? null
                          : () => _run(
                              () => widget.store.approveRevision(
                                order.id,
                                order.revisedTotal!,
                              ),
                            ),
                    ),
                  ],
                  if (!widget.isStaff &&
                      order.status != OrderStatus.rejected) ...[
                    const SizedBox(height: 16),
                    _ProgressCard(order: order),
                  ],
                  if (widget.isStaff &&
                      !order.deleting &&
                      order.status != OrderStatus.rejected) ...[
                    const SizedBox(height: 16),
                    _staffActions(order),
                  ],
                  if (widget.isStaff &&
                      (order.status == OrderStatus.completed ||
                          order.status == OrderStatus.rejected)) ...[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _busy ? null : () => _delete(order),
                        style: TextButton.styleFrom(
                          foregroundColor: Theme.of(context).colorScheme.error,
                        ),
                        icon: const Icon(Icons.delete_outline),
                        label: Text(
                          order.deleting ? 'Retry deletion' : 'Delete order',
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  _Section(
                    title: 'Pickup and payment',
                    icon: Icons.storefront_outlined,
                    children: [
                      _Detail(
                        label: 'Customer',
                        value: order.draft.customerName,
                      ),
                      _Detail(
                        label: 'Contact number',
                        value: order.draft.phone,
                      ),
                      _Detail(
                        label: 'Preferred pickup',
                        value: _dateTime(context, order.draft.preferredPickup),
                      ),
                      if (order.confirmedPickup case final confirmed?)
                        _Detail(
                          label: 'Confirmed pickup',
                          value: _dateTime(context, confirmed),
                        ),
                      _Detail(
                        label: 'Payment',
                        value: order.paid ? 'Paid at pickup' : 'Pay at pickup',
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _DocumentCard(
                    order: order,
                    isStaff: widget.isStaff && !order.deleting,
                    open: _busy ? null : () => _openPdf(order),
                    save: _busy ? null : () => _savePdf(order),
                  ),
                  const SizedBox(height: 16),
                  _PriceCard(order: order),
                  if (widget.isStaff &&
                      order.status != OrderStatus.rejected) ...[
                    const SizedBox(height: 16),
                    _ProgressCard(order: order),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _staffActions(PrintOrder order) {
    final awaitingApproval = order.awaitsApproval;
    final canRevise =
        order.status == OrderStatus.pending ||
        order.status == OrderStatus.accepted;
    final children = <Widget>[
      switch (order.status) {
        OrderStatus.pending => FilledButton.icon(
          onPressed: _busy ? null : () => _confirmPickup(order),
          icon: const Icon(Icons.event_available_outlined),
          label: const Text('Confirm pickup and accept'),
        ),
        OrderStatus.accepted => FilledButton.icon(
          onPressed: _busy || awaitingApproval
              ? null
              : () => _run(
                  () => widget.store.advance(
                    order.id,
                    expectedStatus: OrderStatus.accepted,
                  ),
                ),
          icon: const Icon(Icons.print_outlined),
          label: const Text('Start printing'),
        ),
        OrderStatus.printing => FilledButton.icon(
          onPressed: _busy
              ? null
              : () => _run(
                  () => widget.store.advance(
                    order.id,
                    expectedStatus: OrderStatus.printing,
                  ),
                ),
          icon: const Icon(Icons.inventory_2_outlined),
          label: const Text('Mark ready for pickup'),
        ),
        OrderStatus.readyForPickup => FilledButton.icon(
          onPressed: _busy
              ? null
              : () => _run(() => widget.store.complete(order.id)),
          icon: const Icon(Icons.payments_outlined),
          label: Text('Record ${_pesos(order.total)} payment and complete'),
        ),
        OrderStatus.completed => const Text(
          'Payment received. This order is complete.',
        ),
        OrderStatus.rejected => const Text('This order has been rejected.'),
      },
      if (canRevise)
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _revise(order),
          icon: const Icon(Icons.edit_outlined),
          label: Text(
            awaitingApproval ? 'Update revised total' : 'Propose revised total',
          ),
        ),
      if (order.status == OrderStatus.pending)
        TextButton(
          onPressed: _busy ? null : () => _reject(order),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          child: const Text('Reject order'),
        ),
    ];
    return _Section(
      title: 'Shop actions',
      icon: Icons.assignment_outlined,
      children: [
        if (awaitingApproval)
          const Text(
            'The customer must approve the revised total before you can print.',
          ),
        Wrap(spacing: 8, runSpacing: 8, children: children),
      ],
    );
  }
}

class RatesScreen extends StatefulWidget {
  const RatesScreen({super.key, required this.store});

  final OrderStore store;

  @override
  State<RatesScreen> createState() => _RatesScreenState();
}

class _RatesScreenState extends State<RatesScreen> {
  final _formKey = GlobalKey<FormState>();
  final _blackAndWhite = <PaperSize, int>{};
  final _color = <PaperSize, int>{};
  bool _busy = false;

  Future<void> _saveRates() async {
    if (_busy) return;
    final form = _formKey.currentState!;
    if (!form.validate()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Check the rates for each paper size.')),
      );
      return;
    }
    form.save();
    setState(() => _busy = true);
    try {
      await widget.store.updateRates(
        RateTable({
          for (final paper in PaperSize.values)
            paper: PrintRate(
              blackAndWhite: _blackAndWhite[paper]!,
              color: _color[paper]!,
            ),
        }),
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Rates could not be saved. Please try again.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final rates = widget.store.rates;
    return Scaffold(
      appBar: AppBar(title: const Text('Shop rates')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Form(
            key: _formKey,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Set the rate per printed side. New orders use these rates.',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 16),
                  for (final paper in PaperSize.values) ...[
                    _Section(
                      title: paper.label,
                      icon: Icons.description_outlined,
                      children: [
                        TextFormField(
                          enabled: !_busy,
                          initialValue: rates[paper].blackAndWhite.toString(),
                          decoration: const InputDecoration(
                            labelText: 'Black-and-white per side',
                            prefixText: '₱ ',
                          ),
                          keyboardType: TextInputType.number,
                          validator: _validateAmount,
                          onSaved: (value) =>
                              _blackAndWhite[paper] = int.parse(value!.trim()),
                        ),
                        TextFormField(
                          enabled: !_busy,
                          initialValue: rates[paper].color.toString(),
                          decoration: const InputDecoration(
                            labelText: 'Color per side',
                            prefixText: '₱ ',
                          ),
                          keyboardType: TextInputType.number,
                          validator: _validateAmount,
                          onSaved: (value) =>
                              _color[paper] = int.parse(value!.trim()),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  FilledButton.icon(
                    onPressed: _busy ? null : _saveRates,
                    icon: const Icon(Icons.save_outlined),
                    label: Text(_busy ? 'Saving rates…' : 'Save rates'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OrderHeader extends StatelessWidget {
  const _OrderHeader({required this.order});

  final PrintOrder order;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              order.id,
              style: theme.textTheme.headlineSmall?.copyWith(
                color: colors.onPrimaryContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Placed ${_dateTime(context, order.createdAt)}',
              style: TextStyle(color: colors.onPrimaryContainer),
            ),
            const SizedBox(height: 12),
            Chip(
              label: Text(order.status.label),
              avatar: const Icon(Icons.circle, size: 10),
              backgroundColor: colors.surface,
              side: BorderSide.none,
            ),
            if (order.rejectionReason case final reason?) ...[
              const SizedBox(height: 8),
              Text(reason, style: TextStyle(color: colors.onPrimaryContainer)),
            ],
          ],
        ),
      ),
    );
  }
}

class _RevisionCard extends StatelessWidget {
  const _RevisionCard({required this.order, required this.approve});

  final PrintOrder order;
  final VoidCallback? approve;

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: order.revisionApproved
          ? 'Revised total approved'
          : 'Revised total awaiting approval',
      icon: order.revisionApproved
          ? Icons.verified_outlined
          : Icons.receipt_long_outlined,
      children: [
        _Detail(label: 'Original estimate', value: _pesos(order.quote.total)),
        _Detail(label: 'Revised total', value: _pesos(order.total)),
        if (order.revisionReason case final reason?) Text(reason),
        if (approve != null)
          FilledButton.icon(
            onPressed: approve,
            icon: const Icon(Icons.check),
            label: Text('Approve ${_pesos(order.total)} total'),
          ),
      ],
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({
    required this.order,
    required this.isStaff,
    required this.open,
    required this.save,
  });

  final PrintOrder order;
  final bool isStaff;
  final VoidCallback? open;
  final VoidCallback? save;

  @override
  Widget build(BuildContext context) {
    final draft = order.draft;
    return _Section(
      title: 'Print settings',
      icon: Icons.print_outlined,
      children: [
        _Detail(label: 'PDF', value: draft.fileName),
        _Detail(label: 'Paper size', value: draft.paperSize.label),
        _Detail(label: 'Print mode', value: draft.mode.label),
        _Detail(
          label: 'Pages to print',
          value: draft.pages.length == draft.pageCount
              ? 'All (${draft.pageCount})'
              : _pageRanges(draft.pages),
        ),
        if (draft.mode == PrintMode.mixed)
          _Detail(label: 'Color pages', value: _pageRanges(draft.colorPages)),
        _Detail(label: 'Copies', value: draft.copies.toString()),
        _Detail(
          label: 'Sides',
          value: draft.doubleSided ? 'Double-sided' : 'Single-sided',
        ),
        if (draft.instructions.isNotEmpty)
          _Detail(label: 'Instructions', value: draft.instructions),
        if (isStaff)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: open,
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('View PDF'),
              ),
              TextButton.icon(
                onPressed: save,
                icon: const Icon(Icons.download_outlined),
                label: const Text('Save PDF'),
              ),
            ],
          ),
      ],
    );
  }
}

class _PriceCard extends StatelessWidget {
  const _PriceCard({required this.order});

  final PrintOrder order;

  @override
  Widget build(BuildContext context) {
    final quote = order.quote;
    return _Section(
      title: 'Price breakdown',
      icon: Icons.receipt_long_outlined,
      children: [
        if (quote.blackAndWhitePages > 0)
          _Detail(
            label: 'Black-and-white',
            value:
                '${quote.blackAndWhitePages} × ${quote.copies} × '
                '${_pesos(quote.rate.blackAndWhite)} = ${_pesos(quote.blackAndWhiteSubtotal)}',
          ),
        if (quote.colorPages > 0)
          _Detail(
            label: 'Color',
            value:
                '${quote.colorPages} × ${quote.copies} × '
                '${_pesos(quote.rate.color)} = ${_pesos(quote.colorSubtotal)}',
          ),
        const Divider(height: 8),
        _Detail(label: 'Original estimate', value: _pesos(quote.total)),
        if (order.status != OrderStatus.rejected && order.revisionApproved)
          _Detail(label: 'Approved total', value: _pesos(order.total)),
      ],
    );
  }
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({required this.order});

  final PrintOrder order;

  static const steps = [
    OrderStatus.pending,
    OrderStatus.accepted,
    OrderStatus.printing,
    OrderStatus.readyForPickup,
    OrderStatus.completed,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = steps.indexOf(order.status);
    return _Section(
      title: 'Order progress',
      icon: Icons.route_outlined,
      children: [
        for (final step in steps.indexed)
          Row(
            children: [
              Icon(
                switch (step.$1.compareTo(current)) {
                  -1 => Icons.check_circle_outline,
                  0 => Icons.radio_button_checked,
                  _ => Icons.radio_button_unchecked,
                },
                color: step.$1 <= current
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                size: 20,
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  step.$2.label,
                  style: step.$1 == current
                      ? const TextStyle(fontWeight: FontWeight.bold)
                      : null,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            for (final child in children)
              Padding(padding: const EdgeInsets.only(top: 12), child: child),
          ],
        ),
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 2,
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 3,
          child: Text(value, style: theme.textTheme.bodyMedium),
        ),
      ],
    );
  }
}

class _PickupDialog extends StatefulWidget {
  const _PickupDialog({required this.preferred});

  final DateTime preferred;

  @override
  State<_PickupDialog> createState() => _PickupDialogState();
}

class _PickupDialogState extends State<_PickupDialog> {
  late DateTime _pickup = widget.preferred;

  Future<void> _selectPickup() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _pickup.isBefore(now) ? now : _pickup,
      firstDate: DateUtils.dateOnly(now),
      lastDate: DateUtils.dateOnly(
        _pickup.isAfter(now) ? _pickup : now,
      ).add(const Duration(days: 365)),
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_pickup),
    );
    if (!mounted || time == null) return;
    setState(
      () => _pickup = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canAccept = _pickup.isAfter(DateTime.now());
    return AlertDialog(
      title: const Text('Confirm pickup'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_dateTime(context, _pickup)),
          if (!canAccept) const Text('Choose a pickup time in the future.'),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _selectPickup,
            icon: const Icon(Icons.calendar_month_outlined),
            label: const Text('Choose date and time'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: canAccept ? () => Navigator.pop(context, _pickup) : null,
          child: const Text('Accept order'),
        ),
      ],
    );
  }
}

class _RevisionDialog extends StatefulWidget {
  const _RevisionDialog({required this.currentTotal});

  final int currentTotal;

  @override
  State<_RevisionDialog> createState() => _RevisionDialogState();
}

class _RevisionDialogState extends State<_RevisionDialog> {
  final _formKey = GlobalKey<FormState>();
  int _total = 0;
  String _reason = '';

  void _submit() {
    final form = _formKey.currentState!;
    if (!form.validate()) return;
    form.save();
    Navigator.pop(context, (total: _total, reason: _reason));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Propose revised total'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Current total: ${_pesos(widget.currentTotal)}'),
            const SizedBox(height: 12),
            TextFormField(
              decoration: const InputDecoration(
                labelText: 'Revised total',
                prefixText: '₱ ',
              ),
              keyboardType: TextInputType.number,
              validator: (value) {
                final error = _validateAmount(value);
                if (error != null) return error;
                if (int.parse(value!.trim()) == widget.currentTotal) {
                  return 'Enter a different total.';
                }
                return null;
              },
              onSaved: (value) => _total = int.parse(value!.trim()),
            ),
            const SizedBox(height: 12),
            TextFormField(
              decoration: const InputDecoration(
                labelText: 'Reason for the change',
              ),
              maxLines: 2,
              validator: _validateReason,
              onSaved: (value) => _reason = value!.trim(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Request approval')),
      ],
    );
  }
}

class _RejectDialog extends StatefulWidget {
  const _RejectDialog();

  @override
  State<_RejectDialog> createState() => _RejectDialogState();
}

class _RejectDialogState extends State<_RejectDialog> {
  final _formKey = GlobalKey<FormState>();
  String _reason = '';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Reject this order?'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          decoration: const InputDecoration(labelText: 'Reason for rejection'),
          maxLines: 3,
          validator: _validateReason,
          onSaved: (value) => _reason = value!.trim(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () {
            final form = _formKey.currentState!;
            if (!form.validate()) return;
            form.save();
            Navigator.pop(context, _reason);
          },
          child: const Text('Reject order'),
        ),
      ],
    );
  }
}

class _PdfPreview extends StatefulWidget {
  const _PdfPreview({required this.fileName, required this.document});

  final String fileName;
  final PdfDocument document;

  @override
  State<_PdfPreview> createState() => _PdfPreviewState();
}

class _PdfPreviewState extends State<_PdfPreview> {
  late final _controller = PdfController(
    document: Future.value(widget.document),
  );
  int _page = 1;

  static Future<PdfPageImage?> _renderPage(PdfPage page) {
    final scale = math.min(2.0, 1600 / math.max(page.width, page.height));
    return page.render(
      width: math.max(1.0, page.width * scale),
      height: math.max(1.0, page.height * scale),
      format: PdfPageImageFormat.jpeg,
      backgroundColor: '#ffffff',
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.document.pagesCount;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.fileName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: PdfView(
              controller: _controller,
              renderer: _renderPage,
              onPageChanged: (page) {
                if (mounted) setState(() => _page = page);
              },
              builders: PdfViewBuilders<DefaultBuilderOptions>(
                options: const DefaultBuilderOptions(),
                documentLoaderBuilder: (_) =>
                    const Center(child: CircularProgressIndicator()),
                pageLoaderBuilder: (_) =>
                    const Center(child: CircularProgressIndicator()),
                errorBuilder: (_, _) => const Center(
                  child: Text('This PDF could not be displayed.'),
                ),
              ),
            ),
          ),
          if (count > 1)
            SafeArea(
              top: false,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Previous page',
                    onPressed: _page <= 1
                        ? null
                        : () => _controller.previousPage(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOut,
                          ),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('Page $_page of $count'),
                  IconButton(
                    tooltip: 'Next page',
                    onPressed: _page >= count
                        ? null
                        : () => _controller.nextPage(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOut,
                          ),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String? _validateAmount(String? text) {
  final digits = text?.trim() ?? '';
  final amount = int.tryParse(digits);
  if (!RegExp(r'^\d+$').hasMatch(digits) ||
      amount == null ||
      amount <= 0 ||
      amount > maxPrintRate) {
    return 'Enter a whole peso amount from 1 to $maxPrintRate.';
  }
  return null;
}

String? _validateReason(String? text) {
  return (text?.trim() ?? '').isEmpty
      ? 'Enter a reason for the customer.'
      : null;
}

String _pesos(int amount) => '₱$amount';

String _dateTime(BuildContext context, DateTime value) {
  final time = value.toLocal();
  final localizations = MaterialLocalizations.of(context);
  return '${localizations.formatMediumDate(time)} · '
      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(time))}';
}

String _pageRanges(List<int> pages) {
  if (pages.isEmpty) return 'None';
  final ranges = <String>[];
  var first = pages.first;
  var last = first;
  for (final page in pages.skip(1)) {
    if (page == last + 1) {
      last = page;
    } else {
      ranges.add(first == last ? '$first' : '$first–$last');
      first = last = page;
    }
  }
  ranges.add(first == last ? '$first' : '$first–$last');
  return ranges.join(', ');
}
