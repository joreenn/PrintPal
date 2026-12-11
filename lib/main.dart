import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'cloudinary_pdf_service.dart';
import 'customer_order.dart';
import 'firebase_session.dart';
import 'firebase_setup.dart';
import 'order_details.dart';
import 'order_display.dart';
import 'order_models.dart';
import 'order_repository.dart';
import 'order_store.dart';
import 'print_pal_logo.dart';
import 'shop_analytics.dart';
import 'shop_queue.dart';

const _ink = Color(0xFF142923);
const _teal = Color(0xFF0B5C49);
const _mint = Color(0xFFE8F3ED);
const _canvas = Color(0xFFF5F7F4);
const _line = Color(0xFFD4DFD8);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PrintPalApp());
}

class PrintPalApp extends StatelessWidget {
  const PrintPalApp({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.fromSeed(seedColor: _teal).copyWith(
      primary: _teal,
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFD4EEE1),
      onPrimaryContainer: const Color(0xFF154638),
      surface: Colors.white,
      onSurface: _ink,
      onSurfaceVariant: const Color(0xFF465A51),
      surfaceContainerLow: _mint,
      outline: const Color(0xFF75867D),
      outlineVariant: _line,
    );
    final base = ThemeData(colorScheme: colors);
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: colors.outline),
    );
    return MaterialApp(
      title: 'PrintPal',
      debugShowCheckedModeBanner: false,
      theme: base.copyWith(
        scaffoldBackgroundColor: _canvas,
        textTheme: base.textTheme.copyWith(
          headlineMedium: base.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: -1.0,
          ),
          headlineSmall: base.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
          titleLarge: base.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.25,
          ),
          titleMedium: base.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
          bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.4),
        ),
        appBarTheme: const AppBarThemeData(
          backgroundColor: _canvas,
          foregroundColor: _ink,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          toolbarHeight: 64,
          titleTextStyle: TextStyle(
            color: _ink,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
          centerTitle: false,
        ),
        cardTheme: CardThemeData(
          color: colors.surface,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _line),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          errorMaxLines: 3,
          fillColor: colors.surface,
          border: fieldBorder,
          enabledBorder: fieldBorder,
          focusedBorder: fieldBorder.copyWith(
            borderSide: const BorderSide(color: _teal, width: 2),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 52),
            shape: buttonShape,
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 48),
            shape: buttonShape,
            side: const BorderSide(color: _line),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 48),
            shape: buttonShape,
          ),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: colors.surface,
          indicatorColor: colors.primaryContainer,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          height: 68,
        ),
        chipTheme: ChipThemeData(
          backgroundColor: colors.surface,
          selectedColor: colors.primaryContainer,
          side: const BorderSide(color: _line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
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
  _HomeTab? _selection;
  _HomeTab get _tab =>
      _selection ??
      (widget.staffRole == true ? _HomeTab.shop : _HomeTab.customer);
  bool get _isStaff => widget.staffRole ?? _tab != _HomeTab.customer;
  ShopQueueFilter _filter = ShopQueueFilter.active;
  final _orderSearch = TextEditingController();
  bool get _searching => _orderSearch.text.trim().isNotEmpty;

  @override
  void dispose() {
    _orderSearch.dispose();
    super.dispose();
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
    if (widget.isGuest && widget.store.orders.isNotEmpty) {
      await _confirmGuestExit(context, signOut);
      return;
    }
    await signOut();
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
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 16,
          actions: [
            if (widget.signOut != null)
              IconButton(
                onPressed: _leaveSession,
                tooltip: widget.isGuest ? 'Exit guest mode' : 'Sign out',
                icon: const Icon(Icons.logout_outlined),
              ),
            if (widget.signOut != null) const SizedBox(width: 12),
          ],
          title: const PrintPalLogo(height: 34),
        ),
        bottomNavigationBar: widget.isGuest || tabs.isEmpty
            ? null
            : NavigationBar(
                selectedIndex: tabs.indexOf(_tab),
                onDestinationSelected: (index) =>
                    setState(() => _selection = tabs[index]),
                destinations: [
                  for (final tab in tabs)
                    NavigationDestination(
                      icon: Icon(tab.icon),
                      selectedIcon: Icon(tab.selectedIcon),
                      label: tab.label,
                    ),
                ],
              ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 740),
            child: _isStaff && _tab == _HomeTab.analytics
                ? ShopAnalytics(orders: orders, syncNotice: syncNotice)
                : ListView.builder(
                    key: PageStorageKey(
                      widget.isGuest
                          ? 'guest'
                          : _isStaff
                          ? 'shop'
                          : 'customer',
                    ),
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: widget.isGuest
                        ? (guestOrder == null ? 1 : 2)
                        : (visible.isEmpty ? 2 : visible.length + 1),
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return _buildIntro(
                          context,
                          orders,
                          now,
                          guestOrder,
                          syncNotice,
                        );
                      }
                      if (visible.isEmpty) return _buildEmpty(context);
                      final item = visible[index - 1];
                      return _OrderTile(
                        order: item,
                        isStaff: _isStaff,
                        onTap: () => Navigator.of(
                          context,
                        ).push<void>(_detailsRoute(item.id, isStaff: _isStaff)),
                        onReorder: !_isStaff && item.canReorder
                            ? () => _reorder(item)
                            : null,
                      );
                    },
                  ),
          ),
        ),
      );
    },
  );

  Widget _buildIntro(
    BuildContext context,
    List<PrintOrder> orders,
    DateTime now,
    PrintOrder? guestOrder,
    Widget? syncNotice,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (syncNotice != null) ...[syncNotice, const SizedBox(height: 16)],
        if (widget.isGuest)
          _buildGuestHeader(context, guestOrder)
        else if (_isStaff)
          _buildShopHeader(context, orders, now)
        else ...[
          Semantics(
            header: true,
            child: Text(
              'My orders',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
          const SizedBox(height: 16),
          _NewOrderAction(onPressed: _newOrder),
          const SizedBox(height: 24),
        ],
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

  Widget _buildGuestHeader(BuildContext context, PrintOrder? order) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text('Guest order', style: theme.textTheme.headlineMedium),
        ),
        const SizedBox(height: 16),
        if (order == null)
          _NewOrderAction(onPressed: _newOrder)
        else if (order.status == OrderStatus.completed) ...[
          _NewOrderAction(onPressed: _newOrder),
          const SizedBox(height: 16),
        ] else if (order.canReorder) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _newOrder,
              icon: const Icon(Icons.add),
              label: const Text('New print order'),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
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

  Widget _buildShopHeader(
    BuildContext context,
    List<PrintOrder> orders,
    DateTime now,
  ) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 8,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Shop queue',
                  style: theme.textTheme.headlineMedium,
                ),
              ),
              OutlinedButton.icon(
                onPressed: _openRates,
                icon: const Icon(Icons.price_change_outlined, size: 19),
                label: const Text('Edit rates'),
              ),
            ],
          ),
          const SizedBox(height: 16),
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
                    avatar: Icon(filter.icon, size: 16),
                    showCheckmark: false,
                    side: BorderSide(color: _filter == filter ? _teal : _line),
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
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: Column(
          children: [
            _IconTile(
              icon: _isStaff
                  ? Icons.inbox_outlined
                  : Icons.receipt_long_outlined,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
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
  const _NewOrderAction({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        minimumSize: const Size(0, 64),
      ),
      child: const Row(
        children: [
          Icon(Icons.add_rounded),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'New print order',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          SizedBox(width: 8),
          Icon(Icons.arrow_forward_rounded, size: 20),
        ],
      ),
    );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 44,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: _mint,
      borderRadius: BorderRadius.circular(11),
    ),
    child: Icon(icon, color: _teal, size: 22),
  );
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({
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
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OrderStatusBadge(order: order),
                      if (needsApproval)
                        const _StatusLabel(
                          'Price approval needed',
                          Color(0xFFFFE9BD),
                          Color(0xFF684609),
                        ),
                      if (!rejected)
                        Text(
                          '₱$displayedTotal',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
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
