import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'cloudinary_pdf_service.dart';
import 'customer_order.dart';
import 'customer_order_notifications.dart';
import 'firebase_session.dart';
import 'firebase_setup.dart';
import 'order_details.dart';
import 'order_display.dart';
import 'order_models.dart';
import 'order_notification.dart';
import 'order_repository.dart';
import 'order_store.dart';
import 'print_pal_layout.dart';
import 'print_pal_logo.dart';
import 'print_pal_theme.dart';
import 'shop_analytics.dart';
import 'shop_queue.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PrintPalApp());
}

class PrintPalApp extends StatelessWidget {
  const PrintPalApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PrintPal',
      debugShowCheckedModeBanner: false,
      theme: printPalTheme(),
      home: useFirebase ? const _CloudStart() : const _StartScreen(),
    );
  }
}

class _CloudStart extends StatefulWidget {
  const _CloudStart();

  @override
  State<_CloudStart> createState() => _CloudStartState();
}

class _CloudStartState extends State<_CloudStart> {
  late final Future<FirebaseApp> _initialization = initializePrintPalFirebase();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _initialization,
    builder: (context, snapshot) {
      if (snapshot.data case final app?) {
        return FirebaseSession(
          app: app,
          builder: (context, repository, isStaff, signOut, isGuest) =>
              _StartScreen(
                backend: repository,
                staffRole: isStaff,
                signOut: signOut,
                isGuest: isGuest,
              ),
        );
      }
      return Scaffold(
        body: Center(
          child: snapshot.hasError
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'PrintPal could not start Firebase. Check the project settings.',
                    textAlign: TextAlign.center,
                  ),
                )
              : const CircularProgressIndicator(),
        ),
      );
    },
  );
}

class _StartScreen extends StatefulWidget {
  const _StartScreen({
    this.backend,
    this.staffRole,
    this.signOut,
    this.isGuest = false,
  });

  final OrderBackend? backend;
  final bool? staffRole;
  final Future<void> Function()? signOut;
  final bool isGuest;

  @override
  State<_StartScreen> createState() => _StartScreenState();
}

class _StartScreenState extends State<_StartScreen> {
  OrderStore? _store;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final backend = widget.backend ?? await _localBackend();
      final store = await OrderStore.open(
        backend,
        currentOrderOnly: widget.isGuest,
      );
      if (mounted) {
        setState(() => _store = store);
      } else {
        store.dispose();
      }
    } catch (error) {
      debugPrint(
        'PrintPal storage could not be opened (${error.runtimeType}).',
      );
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<OrderBackend> _localBackend() async {
    final support = await getApplicationSupportDirectory();
    return OrderRepository(
      Directory('${support.path}${Platform.pathSeparator}printpal'),
    );
  }

  @override
  void dispose() {
    _store?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    if (store != null) {
      return _Home(
        store: store,
        staffRole: widget.staffRole,
        signOut: widget.signOut,
        isGuest: widget.isGuest,
      );
    }
    return Scaffold(
      body: Center(
        child: _failed
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('PrintPal could not open its saved orders.'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () {
                        setState(() => _failed = false);
                        _load();
                      },
                      child: const Text('Retry'),
                    ),
                    if (widget.signOut != null)
                      TextButton(
                        onPressed: widget.isGuest
                            ? () => _confirmGuestExit(context, widget.signOut!)
                            : widget.signOut,
                        child: Text(
                          widget.isGuest ? 'Exit guest mode' : 'Sign out',
                        ),
                      ),
                  ],
                ),
              )
            : const CircularProgressIndicator(),
      ),
    );
  }
}

enum _HomeTab {
  customer('My orders', Icons.receipt_long_outlined, Icons.receipt_long),
  shop('Shop queue', Icons.storefront_outlined, Icons.storefront),
  analytics('Analytics', Icons.bar_chart_outlined, Icons.bar_chart);

  const _HomeTab(this.label, this.icon, this.selectedIcon);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class _Home extends StatefulWidget {
  const _Home({
    required this.store,
    required this.isGuest,
    this.staffRole,
    this.signOut,
  });
  final OrderStore store;
  final bool? staffRole;
  final Future<void> Function()? signOut;
  final bool isGuest;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  CustomerOrderNotifications? _notifications;
  _HomeTab? _selection;
  _HomeTab get _tab => switch (widget.staffRole) {
    true =>
      _selection == _HomeTab.analytics ? _HomeTab.analytics : _HomeTab.shop,
    false => _HomeTab.customer,
    null => _selection ?? _HomeTab.customer,
  };
  bool get _isStaff => _tab != _HomeTab.customer;
  ShopQueueFilter _filter = ShopQueueFilter.active;
  final _orderSearch = TextEditingController();
  bool get _searching => _orderSearch.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (widget.staffRole != false ||
        !Platform.isAndroid ||
        cloudinaryServiceUri == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      _notifications = CustomerOrderNotifications(
        ownerId: user.uid,
        onOpened: _openNotificationOrder,
        onForeground: _showOrderNotification,
      )..start();
    });
  }

  @override
  void dispose() {
    _notifications?.dispose();
    _orderSearch.dispose();
    super.dispose();
  }

  void _openNotificationOrder(OrderNotification notice) {
    if (!mounted) return;
    if (widget.store.order(notice.orderId) == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This order is no longer available.')),
      );
      return;
    }
    Navigator.of(
      context,
    ).push<void>(_detailsRoute(notice.orderId, isStaff: false));
  }

  void _showOrderNotification(OrderNotification notice) {
    if (!mounted || widget.store.order(notice.orderId) == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(notice.kind.message),
        action: SnackBarAction(
          label: 'View order',
          onPressed: () => _openNotificationOrder(notice),
        ),
      ),
    );
  }

  Future<void> _newOrder({PrintOrder? previousOrder}) async {
    if (widget.isGuest && widget.store.orders.isNotEmpty) {
      final replace = await _confirmGuestReplacement();
      if (!mounted || !replace) return;
    }
    final navigator = Navigator.of(context);
    final home = ModalRoute.of(context);
    final rates = widget.store.rates;
    navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => NewPrintOrderScreen(
          rates: rates,
          pdfLimit: cloudinaryServiceUri == null
              ? maxPdfBytes
              : cloudinaryPdfLimit,
          previousOrder: previousOrder,
          readOriginalPdf: previousOrder == null || widget.isGuest
              ? null
              : () => widget.store.readPdf(previousOrder.id),
          onSubmit: (draft, bytes) => widget.store.place(
            draft,
            bytes,
            displayedRate: rates[draft.paperSize],
          ),
          onPlaced: (id) => navigator.pushAndRemoveUntil<void>(
            _detailsRoute(id, isStaff: false),
            (route) => route == home,
          ),
        ),
      ),
    );
  }

  MaterialPageRoute<void> _detailsRoute(String id, {required bool isStaff}) =>
      MaterialPageRoute(
        builder: (_) => OrderDetailsScreen(
          store: widget.store,
          orderId: id,
          isStaff: isStaff,
          onReorder: isStaff ? null : _reorder,
        ),
      );

  Future<void> _reorder(PrintOrder order) => _newOrder(previousOrder: order);

  void _openRates() => Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => RatesScreen(store: widget.store)),
  );

  Future<void> _leaveSession() async {
    final signOut = widget.signOut;
    if (signOut == null) return;
    Future<void> leave() async {
      await _notifications?.suspendForSignOut();
      try {
        await signOut();
      } finally {
        _notifications?.resumeIfSignedIn();
      }
    }

    if (widget.isGuest && widget.store.orders.isNotEmpty) {
      await _confirmGuestExit(context, leave);
      return;
    }
    await leave();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final store = widget.store;
      final orders = store.orders;
      final tabs = switch (widget.staffRole) {
        true => const [_HomeTab.shop, _HomeTab.analytics],
        false => const <_HomeTab>[],
        null => _HomeTab.values,
      };
      final now = DateTime.now();
      final visible = switch (_tab) {
        _HomeTab.shop => _filter.visibleOrders(
          orders,
          query: _orderSearch.text,
          now: now,
        ),
        _HomeTab.customer => orders.where((item) => !item.deleting).toList(),
        _HomeTab.analytics => const <PrintOrder>[],
      };
      final guestOrder = widget.isGuest ? visible.firstOrNull : null;
      final syncNotice = store.syncFailed ? _buildSyncNotice() : null;
      final width = MediaQuery.sizeOf(context).width;
      final hasNavigation = !widget.isGuest && tabs.isNotEmpty;
      final useRail = hasNavigation && width >= 900;
      final detachedHeading =
          width > PrintPalLayout.contentWidth ||
          MediaQuery.paddingOf(context).horizontal > 0;
      final overlapOrders = !_isStaff && !detachedHeading;
      final showNewOrder =
          !_isStaff &&
          (!widget.isGuest ||
              guestOrder == null ||
              guestOrder.status == OrderStatus.completed ||
              guestOrder.canReorder);
      final colors = Theme.of(context).colorScheme;
      void selectTab(int index) {
        FocusScope.of(context).unfocus();
        setState(() => _selection = tabs[index]);
      }

      final navigation = hasNavigation && !useRail
          ? DecoratedBox(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: colors.outlineVariant)),
              ),
              child: NavigationBar(
                selectedIndex: tabs.indexOf(_tab),
                onDestinationSelected: selectTab,
                destinations: [
                  for (final tab in tabs)
                    NavigationDestination(
                      icon: Icon(tab.icon),
                      selectedIcon: Icon(tab.selectedIcon),
                      label: tab.label,
                    ),
                ],
              ),
            )
          : null;
      final content = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: PrintPalLayout.contentWidth,
          ),
          child: _tab == _HomeTab.analytics
              ? ShopAnalytics(
                  orders: orders,
                  payments: store.payments,
                  syncNotice: syncNotice,
                  detachedHeading: detachedHeading,
                )
              : CustomScrollView(
                  key: PageStorageKey(widget.isGuest ? 'guest' : _tab.name),
                  paintOrder: SliverPaintOrder.lastIsTop,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    SliverToBoxAdapter(
                      child: PrintPalPageHeading(
                        title: widget.isGuest ? 'Guest order' : _tab.label,
                        detached: detachedHeading,
                        overlapContent: overlapOrders,
                        action: _isStaff
                            ? TextButton.icon(
                                onPressed: _openRates,
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.white,
                                ),
                                icon: const Icon(
                                  Icons.price_change_outlined,
                                  size: 19,
                                ),
                                label: const Text('Edit rates'),
                              )
                            : null,
                      ),
                    ),
                    SliverPadding(
                      padding: overlapOrders
                          ? PrintPalLayout.pagePadding.copyWith(top: 0)
                          : PrintPalLayout.pagePadding,
                      sliver: SliverList.builder(
                        itemCount: widget.isGuest || visible.isEmpty
                            ? 2
                            : visible.length + 1,
                        itemBuilder: (context, index) {
                          if (index == 0) {
                            return _buildIntro(
                              context,
                              orders,
                              now,
                              syncNotice,
                            );
                          }
                          if (visible.isEmpty) return _buildEmpty(context);
                          final order = visible[index - 1];
                          return _OrderTile(
                            key: ValueKey(order.id),
                            order: order,
                            isStaff: _isStaff,
                            onTap: () => Navigator.of(context).push<void>(
                              _detailsRoute(order.id, isStaff: _isStaff),
                            ),
                            onReorder: !_isStaff && order.canReorder
                                ? () => _reorder(order)
                                : null,
                          );
                        },
                      ),
                    ),
                  ],
                ),
        ),
      );
      return Scaffold(
        appBar: AppBar(
          titleSpacing: PrintPalLayout.gutter,
          backgroundColor: PrintPalGradients.oceanHeader.colors.first,
          foregroundColor: Colors.white,
          systemOverlayStyle: const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
          ),
          flexibleSpace: const SizedBox.expand(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: PrintPalGradients.oceanHeader,
              ),
            ),
          ),
          actions: [
            if (widget.signOut != null)
              IconButton(
                onPressed: _leaveSession,
                tooltip: widget.isGuest ? 'Exit guest mode' : 'Sign out',
                icon: const Icon(Icons.logout_outlined),
              ),
            if (widget.signOut != null) const SizedBox(width: 8),
          ],
          title: const PrintPalLogo(height: 28, onDark: true),
        ),
        bottomNavigationBar: showNewOrder
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PrintPalActionBar(
                    includeBottomInset: navigation == null,
                    child: _NewOrderAction(
                      onPressed: _newOrder,
                      secondary: guestOrder?.canReorder ?? false,
                    ),
                  ),
                  ?navigation,
                ],
              )
            : navigation,
        body: SafeArea(
          top: false,
          child: useRail
              ? Row(
                  children: [
                    NavigationRail(
                      extended: true,
                      minExtendedWidth: 176,
                      groupAlignment: -0.9,
                      selectedIndex: tabs.indexOf(_tab),
                      onDestinationSelected: selectTab,
                      destinations: [
                        for (final tab in tabs)
                          NavigationRailDestination(
                            icon: Icon(tab.icon),
                            selectedIcon: Icon(tab.selectedIcon),
                            label: Text(tab.label),
                          ),
                      ],
                    ),
                    VerticalDivider(width: 1, color: colors.outlineVariant),
                    Expanded(child: content),
                  ],
                )
              : content,
        ),
      );
    },
  );

  Widget _buildIntro(
    BuildContext context,
    List<PrintOrder> orders,
    DateTime now,
    Widget? syncNotice,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (syncNotice != null) ...[syncNotice, const SizedBox(height: 16)],
        if (_isStaff) _buildShopFilters(context, orders, now),
      ],
    );
  }

  Widget _buildSyncNotice() {
    final store = widget.store;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
        child: Row(
          children: [
            const Icon(Icons.cloud_off_outlined),
            const SizedBox(width: 12),
            const Expanded(child: Text('Order updates are unavailable.')),
            TextButton(
              onPressed: store.reconnecting ? null : store.reconnect,
              child: Text(store.reconnecting ? 'Connecting…' : 'Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Future<bool> _confirmGuestReplacement() async {
    final replace = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Start a new order?'),
        content: const Text(
          'After you submit, your new order will replace the one you track here.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    return replace == true;
  }

  Widget _buildShopFilters(
    BuildContext context,
    List<PrintOrder> orders,
    DateTime now,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            container: true,
            child: TextField(
              controller: _orderSearch,
              textInputAction: TextInputAction.search,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => FocusScope.of(context).unfocus(),
              decoration: InputDecoration(
                labelText: 'Search order number',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searching
                    ? IconButton(
                        tooltip: 'Clear search',
                        onPressed: () => setState(_orderSearch.clear),
                        icon: const Icon(Icons.clear),
                      )
                    : null,
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_searching)
            Semantics(
              header: true,
              child: Text('Search results', style: theme.textTheme.titleMedium),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final filter in ShopQueueFilter.values)
                  ChoiceChip(
                    showCheckmark: false,
                    side: BorderSide(
                      color: _filter == filter
                          ? colors.primary
                          : colors.outlineVariant,
                    ),
                    label: Text(
                      '${filter.label} (${orders.where((order) => filter.includes(order, now)).length})',
                    ),
                    selected: _filter == filter,
                    onSelected: (_) => setState(() => _filter = filter),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final theme = Theme.of(context);
    final title = !_isStaff
        ? 'No orders yet'
        : _searching
        ? 'No matching order numbers'
        : _filter.emptyMessage;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          spacing: 12,
          children: [
            _IconTile(
              icon: _isStaff
                  ? Icons.inbox_outlined
                  : Icons.receipt_long_outlined,
            ),
            Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
          ],
        ),
      ),
    );
  }
}

Future<void> _confirmGuestExit(
  BuildContext context,
  Future<void> Function() signOut,
) async {
  final leave = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Leave guest mode?'),
      content: const Text(
        'The shop will keep your order. Leaving guest mode ends your access to it on this device.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Stay in guest mode'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Leave'),
        ),
      ],
    ),
  );
  if (leave == true && context.mounted) await signOut();
}

class _NewOrderAction extends StatelessWidget {
  const _NewOrderAction({required this.onPressed, required this.secondary});

  final VoidCallback onPressed;
  final bool secondary;

  @override
  Widget build(BuildContext context) {
    const icon = Icon(Icons.add_rounded);
    const label = Text('New print order');
    return secondary
        ? OutlinedButton.icon(onPressed: onPressed, icon: icon, label: label)
        : PrintPalPrimaryButton.icon(
            onPressed: onPressed,
            icon: icon,
            label: label,
          );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: colors.primary, size: 20),
      ),
    );
  }
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({
    super.key,
    required this.order,
    required this.isStaff,
    required this.onTap,
    this.onReorder,
  });

  final PrintOrder order;
  final bool isStaff;
  final VoidCallback onTap;
  final VoidCallback? onReorder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rejected = order.status == OrderStatus.rejected;
    final needsApproval = order.awaitsApproval && !rejected;
    final displayedTotal = needsApproval ? order.quote.total : order.total;
    final confirmedPickup = order.confirmedPickup;
    final pickup = confirmedPickup ?? order.draft.preferredPickup;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Row(
                    spacing: 12,
                    children: [
                      const _IconTile(icon: Icons.picture_as_pdf_outlined),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 4,
                          children: [
                            Text(
                              order.draft.fileName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 3,
                              children: [
                                Text(
                                  order.id,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                if (isStaff)
                                  Text(
                                    order.draft.customerName,
                                    style: theme.textTheme.bodySmall,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      ExcludeSemantics(
                        child: Icon(
                          Icons.chevron_right,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OrderStatusBadge(order: order),
                      if (needsApproval)
                        _StatusLabel(
                          'Price approval needed',
                          colors.tertiaryContainer,
                          colors.onTertiaryContainer,
                        ),
                      if (!rejected)
                        Text(
                          '₱$displayedTotal',
                          style: theme.textTheme.titleMedium,
                        ),
                    ],
                  ),
                  if (!isStaff && rejected)
                    OrderRejectionFeedback(
                      reason: order.rejectionReason,
                      maxLines: 3,
                    ),
                  if (!rejected && order.status != OrderStatus.completed)
                    Row(
                      spacing: 8,
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            Icons.event_outlined,
                            size: 18,
                            color: colors.primary,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            '${confirmedPickup == null ? 'Requested pickup' : 'Pickup'} · '
                            '${formatOrderDateTime(context, pickup)}',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          if (onReorder != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: FilledButton.tonalIcon(
                onPressed: onReorder,
                icon: const Icon(Icons.refresh),
                label: const Text('Fix and reorder'),
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusLabel extends StatelessWidget {
  const _StatusLabel(this.label, this.background, this.foreground);
  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}
