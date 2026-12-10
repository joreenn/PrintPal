import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';

import 'order_display.dart';
import 'order_models.dart';
import 'order_store.dart';

class OrderDetailsScreen extends StatefulWidget {
  const OrderDetailsScreen({
    super.key,
    required this.store,
    required this.orderId,
    required this.isStaff,
    this.onReorder,
  });

  final OrderStore store;
  final String orderId;
  final bool isStaff;
  final ValueChanged<PrintOrder>? onReorder;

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

  Future<void> _reject(PrintOrder order) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _RejectDialog(
      onReject: (reason) => widget.store.reject(order.id, reason),
    ),
  );

  Future<void> _delete(PrintOrder order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(
          Icons.delete_outline,
          color: Theme.of(context).colorScheme.error,
        ),
        scrollable: true,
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
              foregroundColor: Theme.of(context).colorScheme.onError,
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
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.search_off_outlined, size: 32),
                    SizedBox(height: 12),
                    Text('This order could not be found.'),
                  ],
                ),
              ),
            );
          }
          final document = _DocumentCard(
            order: order,
            isStaff: widget.isStaff && !order.deleting,
            open: _busy ? null : () => _openPdf(order),
            save: _busy ? null : () => _savePdf(order),
          );
          final rejected = order.status == OrderStatus.rejected;
          final reorder = widget.onReorder;
          return SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    _OrderHeader(order: order, isStaff: widget.isStaff),
                    if (rejected) ...[
                      const SizedBox(height: 16),
                      OrderRejectionFeedback(reason: order.rejectionReason),
                      if (!widget.isStaff &&
                          order.canReorder &&
                          reorder != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: FilledButton.icon(
                            onPressed: () => reorder(order),
                            icon: const Icon(Icons.refresh),
                            label: const Text('Fix and reorder'),
                          ),
                        ),
                    ],
                    if (_busy) ...[
                      const SizedBox(height: 12),
                      const LinearProgressIndicator(
                        semanticsLabel: 'Updating order',
                      ),
                    ],
                    if (order.revisedTotal != null && !rejected) ...[
                      const SizedBox(height: 16),
                      _RevisionCard(
                        order: order,
                        approve:
                            widget.isStaff || order.revisionApproved || _busy
                            ? null
                            : () => _run(
                                () => widget.store.approveRevision(
                                  order.id,
                                  order.revisedTotal!,
                                ),
                              ),
                      ),
                    ],
                    if (widget.isStaff &&
                        !order.deleting &&
                        order.status != OrderStatus.completed &&
                        !rejected) ...[
                      const SizedBox(height: 16),
                      _staffActions(order),
                    ],
                    if (!rejected && !order.deleting) ...[
                      const SizedBox(height: 16),
                      _ProgressCard(order: order),
                    ],
                    if (widget.isStaff) ...[
                      const SizedBox(height: 24),
                      document,
                    ],
                    const SizedBox(height: 24),
                    _Section(
                      title: rejected
                          ? 'Contact and request'
                          : 'Contact and payment',
                      children: [
                        _Detail(
                          label: 'Customer',
                          value: order.draft.customerName,
                        ),
                        _Detail(label: 'Phone', value: order.draft.phone),
                        if (rejected ||
                            (order.confirmedPickup != null &&
                                order.confirmedPickup !=
                                    order.draft.preferredPickup))
                          _Detail(
                            label: 'Requested pickup',
                            value: formatOrderDateTime(
                              context,
                              order.draft.preferredPickup,
                            ),
                          ),
                        if (!rejected)
                          _Detail(
                            label: 'Payment',
                            value: order.paid
                                ? 'Paid at pickup'
                                : 'Pay at pickup',
                          ),
                      ],
                    ),
                    if (!widget.isStaff) ...[
                      const SizedBox(height: 24),
                      document,
                    ],
                    const SizedBox(height: 24),
                    _PriceCard(order: order),
                    if (widget.isStaff &&
                        (order.status == OrderStatus.completed ||
                            order.status == OrderStatus.rejected)) ...[
                      const SizedBox(height: 16),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: _busy ? null : () => _delete(order),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            foregroundColor: Theme.of(
                              context,
                            ).colorScheme.error,
                          ),
                          icon: const Icon(Icons.delete_outline),
                          label: Text(
                            order.deleting ? 'Retry deletion' : 'Delete order',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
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
    final primaryAction = switch (order.status) {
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
        label: const Text('Record payment and complete'),
      ),
      OrderStatus.completed || OrderStatus.rejected => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?primaryAction,
        if (canRevise) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _revise(order),
                icon: const Icon(Icons.edit_outlined),
                label: Text(
                  awaitingApproval ? 'Edit proposed price' : 'Revise price',
                ),
              ),
              if (order.status == OrderStatus.pending)
                TextButton(
                  onPressed: _busy ? null : () => _reject(order),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  child: const Text('Reject order'),
                ),
            ],
          ),
        ],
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
      appBar: AppBar(title: const Text('Print rates')),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _saveRates,
                  icon: const Icon(Icons.check),
                  label: Text(_busy ? 'Saving rates…' : 'Save rates'),
                ),
              ),
            ),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Form(
              key: _formKey,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Price per printed side',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    for (final paper in PaperSize.values) ...[
                      _Section(
                        title: paper.label,
                        children: [
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final horizontal =
                                  constraints.maxWidth >= 280 &&
                                  MediaQuery.textScalerOf(context).scale(16) <=
                                      17;
                              final width = horizontal
                                  ? (constraints.maxWidth - 12) / 2
                                  : constraints.maxWidth;
                              return Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                children: [
                                  SizedBox(
                                    width: width,
                                    child: _rateField(
                                      'Black & white',
                                      rates[paper].blackAndWhite,
                                      (amount) =>
                                          _blackAndWhite[paper] = amount,
                                    ),
                                  ),
                                  SizedBox(
                                    width: width,
                                    child: _rateField(
                                      'Color',
                                      rates[paper].color,
                                      (amount) => _color[paper] = amount,
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                      if (paper != PaperSize.values.last)
                        const SizedBox(height: 16),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _rateField(String label, int amount, ValueChanged<int> save) {
    return TextFormField(
      enabled: !_busy,
      initialValue: amount.toString(),
      decoration: InputDecoration(labelText: label, prefixText: '₱ '),
      keyboardType: TextInputType.number,
      textInputAction: TextInputAction.next,
      validator: _validateAmount,
      onSaved: (value) => save(int.parse(value!.trim())),
    );
  }
}

class _OrderHeader extends StatelessWidget {
  const _OrderHeader({required this.order, required this.isStaff});

  final PrintOrder order;
  final bool isStaff;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rejected = order.status == OrderStatus.rejected;
    final confirmedPickup = order.confirmedPickup;
    final priceLabel = switch (order.status) {
      _ when order.paid => 'Paid',
      _ when order.awaitsApproval => 'Estimate',
      OrderStatus.pending => 'Estimate',
      OrderStatus.readyForPickup when isStaff => 'To collect',
      _ => 'Total',
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: rejected ? colors.surface : colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            OrderStatusBadge(order: order, announceChanges: true),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    order.id,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  'Placed ${formatOrderDateTime(context, order.createdAt)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (!rejected) ...[
              const Divider(height: 1),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 16,
                  runSpacing: 12,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Text(
                          confirmedPickup == null
                              ? 'Requested pickup'
                              : 'Confirmed pickup',
                          style: theme.textTheme.labelLarge,
                        ),
                        Text(
                          formatOrderDateTime(
                            context,
                            confirmedPickup ?? order.draft.preferredPickup,
                          ),
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Text(priceLabel, style: theme.textTheme.labelLarge),
                        Text(
                          _pesos(
                            order.awaitsApproval
                                ? order.quote.total
                                : order.total,
                          ),
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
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
          ? 'Price approved'
          : 'Price approval pending',
      children: [
        _Detail(label: 'Original estimate', value: _pesos(order.quote.total)),
        _Detail(
          label: 'Revised total',
          value: _pesos(order.total),
          emphasized: true,
        ),
        if (order.revisionReason case final reason?)
          _Detail(label: 'Reason', value: reason),
        if (approve != null)
          FilledButton.icon(
            onPressed: approve,
            icon: const Icon(Icons.check),
            label: Text('Approve ${_pesos(order.total)}'),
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
    final theme = Theme.of(context);
    final draft = order.draft;
    return _Section(
      title: 'Document and print settings',
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(
                  Icons.picture_as_pdf_outlined,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(draft.fileName, style: theme.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text(
                        '${draft.pageCount} ${draft.pageCount == 1 ? 'page' : 'pages'}',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (isStaff)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: open,
                icon: const Icon(Icons.visibility_outlined),
                label: const Text('View PDF'),
              ),
              TextButton.icon(
                onPressed: save,
                icon: const Icon(Icons.download_outlined),
                label: const Text('Save PDF'),
              ),
            ],
          ),
        const Divider(height: 1),
        _Detail(label: 'Paper size', value: draft.paperSize.label),
        _Detail(label: 'Print mode', value: draft.mode.label),
        _Detail(
          label: 'Pages to print',
          value: draft.pages.length == draft.pageCount
              ? 'All (${draft.pageCount})'
              : formatPageRanges(draft.pages),
        ),
        if (draft.mode == PrintMode.mixed)
          _Detail(
            label: 'Color pages',
            value: draft.colorPages.isEmpty
                ? 'None'
                : formatPageRanges(draft.colorPages),
          ),
        _Detail(label: 'Copies', value: draft.copies.toString()),
        _Detail(
          label: 'Sides',
          value: draft.doubleSided ? 'Double-sided' : 'Single-sided',
        ),
        if (draft.instructions.isNotEmpty)
          _Detail(label: 'Instructions', value: draft.instructions),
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
        const Divider(height: 1),
        _Detail(
          label: 'Original estimate',
          value: _pesos(quote.total),
          emphasized: !order.revisionApproved,
        ),
        if (order.status != OrderStatus.rejected && order.revisionApproved)
          _Detail(
            label: 'Approved total',
            value: _pesos(order.total),
            emphasized: true,
          ),
      ],
    );
  }
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({required this.order});

  final PrintOrder order;

  static const _milestones = [
    (OrderStatus.pending, 'Order placed'),
    (OrderStatus.accepted, 'Pickup confirmed'),
    (OrderStatus.printing, 'Printing'),
    (OrderStatus.readyForPickup, 'Ready for pickup'),
    (OrderStatus.completed, 'Picked up'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = _milestones.indexWhere((step) => step.$1 == order.status);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey('order-progress-${order.id}'),
        leading: const Icon(Icons.route_outlined),
        title: Text('Order progress', style: theme.textTheme.titleMedium),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Semantics(
            label: 'Step ${current + 1} of ${_milestones.length}',
            child: ExcludeSemantics(
              child: Row(
                spacing: 4,
                children: [
                  for (final (index, _) in _milestones.indexed)
                    Expanded(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: index <= current
                              ? colors.primary
                              : colors.outlineVariant,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const SizedBox(height: 4),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        shape: shape,
        collapsedShape: shape,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16),
        childrenPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        children: [
          for (final (index, (_, label)) in _milestones.indexed)
            Semantics(
              label: switch (index.compareTo(current)) {
                -1 => 'Completed',
                0 => 'Current step',
                _ => 'Upcoming',
              },
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 24,
                      child: Column(
                        children: [
                          Icon(
                            switch (index.compareTo(current)) {
                              -1 => Icons.check_circle,
                              0 => Icons.radio_button_checked,
                              _ => Icons.radio_button_unchecked,
                            },
                            color: index <= current
                                ? colors.primary
                                : colors.onSurfaceVariant,
                            size: 20,
                          ),
                          if (index < _milestones.length - 1)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 2,
                                ),
                                child: VerticalDivider(
                                  width: 1,
                                  thickness: 1,
                                  color: index < current
                                      ? colors.primary
                                      : colors.outlineVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          bottom: index < _milestones.length - 1 ? 16 : 0,
                        ),
                        child: Text(
                          label,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: index > current
                                ? colors.onSurfaceVariant
                                : colors.onSurface,
                            fontWeight: index == current
                                ? FontWeight.w700
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: theme.textTheme.titleLarge),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  children[i],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({
    required this.label,
    required this.value,
    this.emphasized = false,
  });

  final String label;
  final String value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fieldLabel = Text(
      label,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: emphasized
            ? theme.colorScheme.onSurface
            : theme.colorScheme.onSurfaceVariant,
        fontWeight: emphasized ? FontWeight.w600 : null,
      ),
    );
    final fieldValue = Text(
      value,
      style: emphasized
          ? theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w800,
            )
          : theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 250 ||
            MediaQuery.textScalerOf(context).scale(14) > 18) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [fieldLabel, const SizedBox(height: 4), fieldValue],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 2, child: fieldLabel),
            const SizedBox(width: 12),
            Expanded(flex: 3, child: fieldValue),
          ],
        );
      },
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
      scrollable: true,
      title: const Text('Confirm pickup'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            formatOrderDateTime(context, _pickup),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (!canAccept) ...[
            const SizedBox(height: 8),
            Text(
              'Choose a pickup time in the future.',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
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
            const SizedBox(height: 16),
            TextFormField(
              decoration: const InputDecoration(
                labelText: 'Revised total',
                prefixText: '₱ ',
              ),
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.next,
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
            const SizedBox(height: 16),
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

enum _RejectionReason {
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

  const _RejectionReason(this.label, [this.feedback]);

  final String label;
  final String? feedback;
}

class _RejectDialog extends StatefulWidget {
  const _RejectDialog({required this.onReject});

  final Future<void> Function(String reason) onReject;

  @override
  State<_RejectDialog> createState() => _RejectDialogState();
}

class _RejectDialogState extends State<_RejectDialog> {
  final _formKey = GlobalKey<FormState>();
  final _details = TextEditingController();
  _RejectionReason? _reason;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    final details = _details.text.trim();
    final feedback = [
      _reason!.feedback,
      if (details.isNotEmpty) details,
    ].nonNulls.join('\n\n');
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onReject(feedback);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error is OrderActionException
            ? error.message
            : 'Could not reject the order. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Reject this order?'),
        content: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              DropdownButtonFormField<_RejectionReason>(
                initialValue: _reason,
                isExpanded: true,
                itemHeight: null,
                decoration: const InputDecoration(labelText: 'Reason'),
                items: [
                  for (final reason in _RejectionReason.values)
                    DropdownMenuItem(value: reason, child: Text(reason.label)),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _reason = value),
                validator: (value) =>
                    value == null ? 'Choose a rejection reason.' : null,
              ),
              if (_reason case final reason?) ...[
                if (reason.feedback case final feedback?) Text(feedback),
                TextFormField(
                  controller: _details,
                  enabled: !_saving,
                  minLines: 2,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: reason == _RejectionReason.other
                        ? 'Message to customer'
                        : 'Details (optional)',
                    alignLabelWithHint: true,
                  ),
                  validator: reason == _RejectionReason.other
                      ? _validateReason
                      : null,
                ),
              ],
              if (_error case final error?)
                Semantics(
                  liveRegion: true,
                  child: Text(error, style: TextStyle(color: colors.error)),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colors.error,
              foregroundColor: colors.onError,
            ),
            onPressed: _saving ? null : _submit,
            child: Text(_saving ? 'Rejecting…' : 'Reject order'),
          ),
        ],
      ),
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
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.fileName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: ColoredBox(
        color: colors.surfaceContainerLow,
        child: PdfView(
          controller: _controller,
          renderer: _renderPage,
          onPageChanged: (page) {
            if (mounted) setState(() => _page = page);
          },
          builders: PdfViewBuilders<DefaultBuilderOptions>(
            options: const DefaultBuilderOptions(),
            documentLoaderBuilder: (_) => const Center(
              child: CircularProgressIndicator(semanticsLabel: 'Loading PDF'),
            ),
            pageLoaderBuilder: (_) => const Center(
              child: CircularProgressIndicator(semanticsLabel: 'Loading page'),
            ),
            errorBuilder: (_, _) => const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'This PDF could not be displayed.',
                  textAlign: TextAlign.center,
                ),
              ),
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
          minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: count == 1
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Text('1 page', textAlign: TextAlign.center),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      tooltip: 'Previous page',
                      onPressed: _page <= 1
                          ? null
                          : () => _controller.previousPage(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOut,
                            ),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Flexible(
                      child: Text(
                        'Page $_page of $count',
                        textAlign: TextAlign.center,
                      ),
                    ),
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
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
