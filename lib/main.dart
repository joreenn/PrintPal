import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'customer_order.dart';
import 'firebase_session.dart';
import 'firebase_setup.dart';
import 'order_details.dart';
import 'order_models.dart';
import 'order_repository.dart';
import 'order_store.dart';

const _ink = Color(0xFF132C3C);
const _teal = Color(0xFF006B61);
const _canvas = Color(0xFFF3F7F6);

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
      surface: Colors.white,
      onSurface: _ink,
    );
    return MaterialApp(
      title: 'PrintPal',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: colors,
        scaffoldBackgroundColor: _canvas,
        appBarTheme: const AppBarTheme(backgroundColor: _canvas),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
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
          builder: (context, repository, isStaff, signOut) => _StartScreen(
            backend: repository,
            staffRole: isStaff,
            signOut: signOut,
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
  const _StartScreen({this.backend, this.staffRole, this.signOut});

  final OrderBackend? backend;
  final bool? staffRole;
  final Future<void> Function()? signOut;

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
      final store = await OrderStore.open(backend);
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
                        onPressed: widget.signOut,
                        child: const Text('Sign out'),
                      ),
                  ],
                ),
              )
            : const CircularProgressIndicator(),
      ),
    );
  }
}

enum _QueueFilter {
  active('Active'),
  ready('Ready for pickup'),
  history('History');

  const _QueueFilter(this.label);
  final String label;

  bool includes(PrintOrder item) => switch (this) {
    active =>
      item.status == OrderStatus.pending ||
          item.status == OrderStatus.accepted ||
          item.status == OrderStatus.printing,
    ready => item.status == OrderStatus.readyForPickup,
    history =>
      item.status == OrderStatus.completed ||
          item.status == OrderStatus.rejected,
  };
}

class _Home extends StatefulWidget {
  const _Home({required this.store, this.staffRole, this.signOut});
  final OrderStore store;
  final bool? staffRole;
  final Future<void> Function()? signOut;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  bool _demoStaff = false;
  bool get _isStaff => widget.staffRole ?? _demoStaff;
  _QueueFilter _filter = _QueueFilter.active;

  void _newOrder() {
    final navigator = Navigator.of(context);
    final rates = widget.store.rates;
    navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => NewPrintOrderScreen(
          rates: rates,
          onSubmit: (draft, bytes) => widget.store.place(
            draft,
            bytes,
            displayedRate: rates[draft.paperSize],
          ),
          onPlaced: (id) => navigator.pushReplacement<void, void>(
            _detailsRoute(id, isStaff: false),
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
        ),
      );

  void _openRates() => Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => RatesScreen(store: widget.store)),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final theme = Theme.of(context);
      final orders = widget.store.orders;
      final visible = _isStaff
          ? orders.where(_filter.includes).toList()
          : orders.where((item) => !item.deleting).toList();
      return Scaffold(
        appBar: AppBar(
          actions: [
            if (widget.signOut != null)
              IconButton(
                onPressed: widget.signOut,
                tooltip: 'Sign out',
                icon: const Icon(Icons.logout),
              ),
          ],
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: _teal,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.print_outlined,
                  color: Colors.white,
                  size: 23,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'PrintPal',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: widget.staffRole != null
            ? null
            : NavigationBar(
                selectedIndex: _isStaff ? 1 : 0,
                onDestinationSelected: (index) =>
                    setState(() => _demoStaff = index == 1),
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.description_outlined),
                    label: 'My orders',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.storefront_outlined),
                    label: 'Shop',
                  ),
                ],
              ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 740),
            child: ListView.builder(
              key: PageStorageKey(_isStaff ? 'shop' : 'customer'),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              itemCount: visible.isEmpty ? 2 : visible.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) return _buildIntro(context);
                if (visible.isEmpty) return _buildEmpty(context);
                final item = visible[index - 1];
                return _OrderTile(
                  order: item,
                  isStaff: _isStaff,
                  onTap: () => Navigator.of(
                    context,
                  ).push<void>(_detailsRoute(item.id, isStaff: _isStaff)),
                );
              },
            ),
          ),
        ),
      );
    },
  );

  Widget _buildIntro(BuildContext context) {
    final store = widget.store;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (store.syncFailed)
          Card(
            child: ListTile(
              title: const Text('Order updates are unavailable.'),
              trailing: TextButton(
                onPressed: store.reconnecting ? null : store.reconnect,
                child: Text(store.reconnecting ? 'Connecting…' : 'Retry'),
              ),
            ),
          ),
        _buildOrderActions(context),
      ],
    );
  }

  Widget _buildOrderActions(BuildContext context) {
    final theme = Theme.of(context);
    if (_isStaff) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 8,
              children: [
                Text(
                  'Shop queue',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _openRates,
                  icon: const Icon(Icons.price_change_outlined),
                  label: const Text('Edit rates'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final filter in _QueueFilter.values)
                  ChoiceChip(
                    label: Text(filter.label),
                    selected: _filter == filter,
                    onSelected: (_) => setState(() => _filter = filter),
                  ),
              ],
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [_ink, Color(0xFF165549)]),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Send a PDF to print',
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Choose your print settings, then pay when you pick up.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: const Color(0xFFD8ECE7),
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _newOrder,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFAEEBDC),
                  foregroundColor: _ink,
                ),
                icon: const Icon(Icons.add),
                label: const Text('New order'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text(
          'My orders',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }

  Widget _buildEmpty(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 26),
      child: Column(
        children: [
          Icon(
            _isStaff ? Icons.inbox_outlined : Icons.description_outlined,
            color: _teal,
            size: 30,
          ),
          const SizedBox(height: 10),
          Text(
            _isStaff
                ? switch (_filter) {
                    _QueueFilter.active => 'No active orders',
                    _QueueFilter.ready => 'No orders ready for pickup',
                    _QueueFilter.history => 'No completed or rejected orders',
                  }
                : 'No orders yet',
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({
    required this.order,
    required this.isStaff,
    required this.onTap,
  });

  final PrintOrder order;
  final bool isStaff;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final needsApproval =
        order.awaitsApproval && order.status != OrderStatus.rejected;
    final (background, foreground) = switch (order.status) {
      OrderStatus.pending => (const Color(0xFFFFE9BD), const Color(0xFF684609)),
      OrderStatus.readyForPickup || OrderStatus.completed => (
        const Color(0xFFD6F0E9),
        const Color(0xFF005248),
      ),
      OrderStatus.rejected => (
        theme.colorScheme.errorContainer,
        theme.colorScheme.onErrorContainer,
      ),
      _ => (const Color(0xFFE2EBF4), const Color(0xFF24465D)),
    };
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const Icon(Icons.picture_as_pdf_outlined, color: _teal),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      order.draft.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isStaff
                          ? '${order.id} · ${order.draft.customerName}'
                          : order.id,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 9),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _StatusLabel(
                          order.deleting
                              ? 'Deletion pending'
                              : order.status.label,
                          background,
                          foreground,
                        ),
                        if (needsApproval)
                          _StatusLabel(
                            'Price approval needed',
                            const Color(0xFFFFE9BD),
                            const Color(0xFF684609),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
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
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}
