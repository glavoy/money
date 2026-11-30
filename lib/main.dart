import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/database.dart';
import 'features/accounts/accounts_screen.dart';
import 'features/budget/budget_editor_screen.dart';
import 'features/budget/budget_screen.dart';
import 'features/quick_add/transaction_sheet.dart';
import 'features/reports/reports_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/transactions/transactions_screen.dart';
import 'shared/providers.dart';
import 'sync/fx_fetcher.dart';
import 'sync/sync_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = AppDatabase.open();
  await initSupabaseIfConfigured();
  runApp(
    ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const ExpenseTrackerApp(),
    ),
  );
}

ThemeData _buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF00695C),
    brightness: brightness,
  );
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  return base.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w700,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      margin: const EdgeInsets.symmetric(vertical: 4),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
    ),
    chipTheme: ChipThemeData(
      showCheckmark: false,
      shape: const StadiumBorder(),
      side: BorderSide.none,
      backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      selectedColor: scheme.secondaryContainer,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: const VisualDensity(horizontal: -1, vertical: -1),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 68,
      backgroundColor: scheme.surfaceContainer,
      indicatorColor: scheme.primaryContainer,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 0.5,
    ),
    listTileTheme: const ListTileThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
      ),
    ),
  );
}

class ExpenseTrackerApp extends ConsumerWidget {
  const ExpenseTrackerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    return MaterialApp(
      title: 'Money',
      debugShowCheckedModeBanner: false,
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      themeMode: themeMode,
      home: const HomeShell(),
    );
  }
}

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell>
    with WidgetsBindingObserver {
  static const _periodicSyncInterval = Duration(minutes: 5);

  /// Nav slot 2 is the add button, not a tab, so [_index] never takes that
  /// value — see [_onDestinationSelected].
  static const _addDestinationIndex = 2;

  int _index = 0;
  Timer? _periodicSyncTimer;

  static const _titles = ['History', 'Accounts', '', 'Reports', 'Budget'];
  static const _budgetIndex = 4;

  /// Settings lives behind the gear in the app bar rather than a tab: it's
  /// set-up you rarely visit, and the slot went to Budget.
  void _openSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Settings')),
          body: const SafeArea(child: SettingsScreen()),
        ),
      ),
    );
  }

  void _openBudgetEditor() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const BudgetEditorScreen()),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Fire-and-forget background sync on app start.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncSilently();
      _fetchTodaysRateIfMissing();
    });
    _periodicSyncTimer = Timer.periodic(
      _periodicSyncInterval,
      (_) => _syncSilently(),
    );
  }

  @override
  void dispose() {
    _periodicSyncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncSilently();
    }
  }

  void _syncSilently() {
    ref.read(syncServiceProvider).syncSilently();
  }

  Future<void> _fetchTodaysRateIfMissing() async {
    if (!ref.read(autoFetchTodayRateProvider)) return;
    final error = await fetchTodaysRatesIfMissing(ref.read(databaseProvider));
    if (error == null) {
      ref.read(syncServiceProvider).syncSilently();
    }
  }

  @override
  Widget build(BuildContext context) {
    const screens = [
      TransactionsScreen(),
      AccountsScreen(),
      SizedBox.shrink(), // Nav slot 2 opens the add sheet; never shown.
      ReportsScreen(),
      BudgetScreen(embedded: true),
    ];
    return Scaffold(
      appBar: AppBar(
        title: _LedgerTitle(title: _titles[_index]),
        actions: [
          if (_index == _budgetIndex)
            TextButton.icon(
              onPressed: _openBudgetEditor,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Edit budget'),
            ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: SafeArea(child: screens[_index]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _onDestinationSelected,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'History',
          ),
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet),
            label: 'Accounts',
          ),
          NavigationDestination(
            icon: Icon(Icons.add_circle, size: 30),
            label: 'Add',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: 'Reports',
          ),
          NavigationDestination(
            icon: Icon(Icons.savings_outlined),
            selectedIcon: Icon(Icons.savings),
            label: 'Budget',
          ),
        ],
      ),
    );
  }

  /// The add slot opens the entry sheet over whatever tab you are on, rather
  /// than navigating, so the selected tab is left untouched.
  void _onDestinationSelected(int i) {
    if (i == _addDestinationIndex) {
      showTransactionSheet(context, ref);
      return;
    }
    setState(() => _index = i);
  }
}

class _LedgerTitle extends ConsumerWidget {
  const _LedgerTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ledgers = ref.watch(ledgersProvider).value ?? [];
    final selectedId = ref.watch(selectedLedgerProvider);
    final selected = ledgers.where((l) => l.id == selectedId).firstOrNull;
    final ledgerName = selected?.name ?? 'Personal';

    return PopupMenuButton<String>(
      tooltip: 'Switch ledger',
      onSelected: (id) => ref.read(selectedLedgerProvider.notifier).set(id),
      itemBuilder: (context) => [
        for (final ledger in ledgers)
          PopupMenuItem(
            value: ledger.id,
            child: Row(
              children: [
                Icon(
                  ledger.id == selectedId ? Icons.check : Icons.book_outlined,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(ledger.name)),
              ],
            ),
          ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(title)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              ledgerName,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const Icon(Icons.expand_more, size: 18),
        ],
      ),
    );
  }
}
