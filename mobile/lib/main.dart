import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuth, User;
import 'package:provider/provider.dart';
import 'core/auth/auth_repository.dart';
import 'providers/auth_provider.dart';

import 'firebase_options.dart';
import 'core/theme/app_theme.dart';
import 'providers/dashboard_provider.dart';
import 'providers/budgets_provider.dart';
import 'providers/analytics_provider.dart';
import 'providers/transactions_provider.dart';
import 'screens/app_shell.dart';
import 'screens/auth_screen.dart';
import 'core/offline/offline_store.dart';
import 'core/offline/offline_finance_service.dart';
import 'core/network/transactions_repository.dart';
import 'core/network/budgets_repository.dart';
import 'core/network/analytics_repository.dart';
import 'core/offline/offline_background_sync.dart';
import 'core/profile/local_profile_photo_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  // Firebase Auth's first stream event confirms that persisted credentials were
  // restored before any offline/API service can start work.
  final initialUser = await FirebaseAuth.instance.authStateChanges().first;
  await AndroidOfflineSyncScheduler.initialize();
  await initializeDateFormatting('ar');
  late final OfflineStore store;
  try {
    store = await OfflineStore.open();
  } catch (error, stackTrace) {
    final type = error.runtimeType.toString().toLowerCase();
    if (type.contains('databaseexception') || type.contains('sqlite')) {
      OfflineStore.logDatabaseFailure(
          'open_database', 'database_schema', error, stackTrace);
    }
    runApp(const OfflineDatabaseStartupErrorApp());
    return;
  }
  final offline = OfflineFinanceService(
    store: store,
    backgroundScheduler: const AndroidOfflineSyncScheduler(),
  );
  await offline.start();
  runApp(PersonalFinanceApp(offline: offline, initialUser: initialUser));
}

class OfflineDatabaseStartupErrorApp extends StatelessWidget {
  const OfflineDatabaseStartupErrorApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.storage_rounded,
                        size: 48, color: Colors.redAccent),
                    const SizedBox(height: 16),
                    const Text(
                      'تعذر فتح قاعدة البيانات المحلية. بياناتك لم تُحذف. أعد المحاولة بعد لحظات.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => main(),
                      child: const Text('إعادة المحاولة'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

class PersonalFinanceApp extends StatelessWidget {
  const PersonalFinanceApp(
      {super.key, required this.offline, required this.initialUser});
  final OfflineFinanceService offline;
  final User? initialUser;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => LocalProfilePhotoStore()),
        ChangeNotifierProvider<OfflineFinanceService>.value(value: offline),
        ChangeNotifierProvider(
            create: (_) => AuthProvider(AuthRepository(),
                initialUser: initialUser, initialStateResolved: true)),
      ],
      child: Consumer<AuthProvider>(builder: (context, auth, _) {
        return MultiProvider(
          key: ValueKey(auth.currentUser?.uid),
          providers: [
            ChangeNotifierProvider(
              create: (_) => DashboardProvider(
                  repository: OfflineDashboardRepository(offline)),
            ),
            ChangeNotifierProvider(
                create: (_) => TransactionsProvider(
                    repository: OfflineTransactionsRepository(offline))),
            ChangeNotifierProvider(
                create: (_) => BudgetsProvider(
                    repository: OfflineBudgetsRepository(offline))),
            ChangeNotifierProvider(
                create: (_) => AnalyticsProvider(
                    repository: OfflineAnalyticsRepository(offline))),
          ],
          child: MaterialApp(
            title: 'مصاريفي',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) =>
                Directionality(textDirection: TextDirection.rtl, child: child!),
            home: Builder(builder: (context) {
              if (auth.isRestoring) {
                return const Scaffold(
                    body: Center(child: CircularProgressIndicator()));
              }
              if (auth.currentUser == null) {
                return const AuthScreen();
              }
              return AppShell(key: ValueKey(auth.currentUser!.uid));
            }),
          ),
        );
      }),
    );
  }
}
