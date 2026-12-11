import 'dart:async';

import 'package:cardabase/data/unique_id.dart';
import 'package:cardabase/feature/cards/edit/widgets/edit_card_page.dart';
import 'package:cardabase/feature/cards/loyalty_card.dart';
import 'package:cardabase/feature/cards/migrations.dart';
import 'package:cardabase/feature/cloud_sync/cloud_sync.dart';
import 'package:cardabase/feature/cloud_sync/get_it.dart';
import 'package:cardabase/feature/errors/flutter_errors.dart';
import 'package:cardabase/feature/errors/widgets/error_widget.dart' as err;
import 'package:cardabase/feature/settings/auto_update.dart';
import 'package:cardabase/feature/settings/get_it.dart';
import 'package:cardabase/feature/settings/model.dart';
import 'package:cardabase/get_it.dart';
import 'package:cardabase/pages/home/home_page.dart';
import 'package:cardabase/pages/info.dart';
import 'package:cardabase/pages/lock_screen.dart';
import 'package:cardabase/pages/welcome_screen.dart';
import 'package:cardabase/theme/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bounceable/flutter_bounceable.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:quick_actions/quick_actions.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import 'feature/cards/get_it.dart';
import 'feature/cards/import_export/import_cards.dart';
import 'feature/errors/widgets/startup_error.dart';
import 'util/widgets/custom_snack_bar.dart';

final navigatorKey = GlobalKey<NavigatorState>();
final flutterErrorHandler = FlutterErrorHandler(navigatorKey: navigatorKey);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerDependencies();
  return run();
}

void registerDependencies() {
  GetIt.I
    ..registerPackageInfo()
    ..registerHaptics()
    ..registerHive()
    ..registerSettings()
    ..registerCards()
    ..registerCloudSync();
}

Future<void> run() async {
  FlutterError.onError = flutterErrorHandler.handleError;
  ErrorWidget.builder =
      (details) => Center(child: err.ErrorWidget(error: details));

  try {
    // ignore: avoid_print
    print('main: awaiting packageInfo');
    final packageInfo = await GetIt.I.getAsync<PackageInfo>();
    // ignore: avoid_print
    print('main: got packageInfo ${packageInfo.version}');

    // ignore: avoid_print
    print('main: awaiting settingsBox');
    final settingsBox = await GetIt.I.getAsync<SettingsBox>().timeout(
      const Duration(seconds: 12),
      onTimeout: () async {
        // ignore: avoid_print
        print('main: settingsBox timeout, opening settings202603 directly');
        final hive = await GetIt.I.getAsync<HiveInterface>();
        return hive.openBox<Settings>('settings202603');
      },
    );
    // ignore: avoid_print
    print('main: got settingsBox');

    // ignore: avoid_print
    print('main: awaiting cardsBox');
    final cardsBox = await GetIt.I.getAsync<LoyaltyCardsBox>().timeout(
      const Duration(seconds: 12),
      onTimeout: () async {
        // ignore: avoid_print
        print('main: cardsBox timeout, opening cards202603 directly');
        return Hive.openBox<LoyaltyCard>('cards202603');
      },
    );
    // ignore: avoid_print
    print('main: got cardsBox (length=${cardsBox.length})');

    // Cloud sync is off until the user adds a server; starting it only opens
    // its boxes and waits. It is not awaited: syncing must never hold up
    // opening the app, and a failure here only costs syncing.
    GetIt.I
        .getAsync<CloudSync>()
        .then((cloudSync) => cloudSync.start())
        .onError(
          // ignore: avoid_print
          (e, s) => print('main: cloud sync failed to start: $e\n$s'),
        );

    // Run migration in background so we don't block app startup.
    print('registerCards: background migration start');
    runLoyaltyCardMigrations()
        .then((_) => print('registerCards: background migration finished'))
        .onError(
          (e, s) => print('registerCards: background migration failed: $e\n$s'),
        );

    // ignore: avoid_print
    print('main: awaiting passwordBox');
    final passwordBox =
        await GetIt.I.getAsync<Box>(instanceName: 'passwordBox').timeout(
      const Duration(seconds: 12),
      onTimeout: () async {
        // ignore: avoid_print
        print('main: passwordBox timeout, opening password directly');
        final hive = await GetIt.I.getAsync<HiveInterface>();
        return hive.openBox('password');
      },
    );
    // ignore: avoid_print
    print('main: got passwordBox');

    final currentAppVersion = packageInfo.version;

    Widget initialScreen;
    final storedPassword = passwordBox.get('PW');
    final hasPassword = storedPassword is String && storedPassword.isNotEmpty;
    final lockApp = passwordBox.get('lock_app', defaultValue: false);

    String? lastSeenVersion;
    try {
      lastSeenVersion = settingsBox.value.lastSeenAppVersion;
    } catch (e, s) {
      // ignore: avoid_print
      print('main: failed reading settings value: $e\n$s');
      lastSeenVersion = null;
    }

    if (lastSeenVersion != currentAppVersion) {
      initialScreen = WelcomeScreen(currentAppVersion: currentAppVersion);
    } else if (hasPassword && lockApp) {
      initialScreen = const LockScreen();
    } else {
      initialScreen = const Homepage();
    }

    runApp(Main(initialScreen: initialScreen));

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = navigatorKey.currentContext;
      if (context != null && context.mounted) {
        autoUpdateAfterInterval(context, settingsBox, cardsBox);
      }
    });
  } catch (e, s) {
    // As a last resort, show a visible startup error instead of a black screen.
    // ignore: avoid_print
    print('main: fatal startup error: $e\n$s');
    runApp(StartupError(error: e));
  }
}

class Main extends StatefulWidget {
  final Widget initialScreen;

  const Main({super.key, required this.initialScreen});

  @override
  _MainState createState() => _MainState();
}

class _MainState extends State<Main> {
  static const QuickActions quickActions = QuickActions();

  /// Sharing intents and home screen quick actions only have an implementation
  /// on Android and iOS. Calling them elsewhere (e.g. the desktop builds) only
  /// throws [MissingPluginException]s.
  static bool get _supportsMobileIntegrations =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  String shortcut = 'nothing set';
  StreamSubscription? _intentDataStreamSubscription;

  @override
  void initState() {
    super.initState();

    if (!_supportsMobileIntegrations) return;

    _intentDataStreamSubscription =
        ReceiveSharingIntent.instance.getMediaStream().listen((value) {
      _handleSharedMedia(value);
    });

    ReceiveSharingIntent.instance.getInitialMedia().then((value) {
      _handleSharedMedia(value);
      ReceiveSharingIntent.instance.reset();
    });

    quickActions.initialize((shortcutType) {
      if (navigatorKey.currentState != null &&
          navigatorKey.currentContext != null) {
        if (shortcutType == 'add_card') {
          navigatorKey.currentState!.push(
            MaterialPageRoute(
              builder: (context) => EditCardPage(cardId: generateUniqueId()),
            ),
          );
        }
        if (shortcutType == 'info') {
          navigatorKey.currentState!.push(
            MaterialPageRoute(builder: (context) => const InfoScreen()),
          );
        }
      }
    });

    quickActions.setShortcutItems(<ShortcutItem>[
      const ShortcutItem(
        type: 'add_card',
        localizedTitle: 'Add card',
        icon: 'ic_add_card',
      ), // Added icon
      const ShortcutItem(
        type: 'info',
        localizedTitle: 'Info',
        localizedSubtitle: 'See info',
        icon: 'ic_info',
      ), // Added icon
    ]);
  }

  Widget _dialogButton(BuildContext context, String label, bool result) {
    return Bounceable(
      onTap: () {},
      child: OutlinedButton(
        onPressed: () => Navigator.pop(context, result),
        child: Text(label),
      ),
    );
  }

  void _handleSharedMedia(List<SharedMediaFile> media) async {
    if (media.isEmpty) return;
    final file = media.first;
    if (file.path.toLowerCase().endsWith('.cdb')) {
      final context = navigatorKey.currentContext;
      if (context == null) return;

      final loadBoxResult = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Import CDB File?'),
          content: const Text(
            'This will overwrite your current cards and settings.',
          ),
          actions: [
            _dialogButton(dialogContext, 'Cancel', false),
            _dialogButton(dialogContext, 'Import', true),
          ],
        ),
      );

      if (loadBoxResult == true) {
        try {
          final importResult = await importDataFromFilePath(file.path);
          final cardsBox = GetIt.I<LoyaltyCardsBox>();
          final settingsBox = GetIt.I<SettingsBox>();

          if (importResult.cards.isNotEmpty) {
            await cardsBox.clear();
            await cardsBox.putAll(
              importResult.cards
                  .asMap()
                  .map((_, value) => MapEntry(value.id, value)),
            );
          }

          final settings = importResult.settings;
          if (settingsBox.isEmpty) {
            await settingsBox.add(settings);
          } else {
            await settingsBox.putAt(0, settings);
          }

          if (context.mounted) {
            showCustomSnackBar(context, 'Imported all data from CDB!', true);
          }
        } catch (e) {
          if (context.mounted) {
            showCustomSnackBar(context, 'Failed to import CDB: $e', false);
          }
        }
      }
    }
  }

  @override
  void dispose() {
    _intentDataStreamSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);

    return ValueListenableBuilder(
      valueListenable: GetIt.I.get<SettingsBox>().listenable(),
      builder: (context, settingsBox, child) {
        final settings = settingsBox.value;
        return MaterialApp(
          navigatorKey: navigatorKey,
          debugShowCheckedModeBanner: false,
          themeMode:
              settings.theme.useDarkMode ? ThemeMode.dark : ThemeMode.light,
          theme: lightTheme(settings.theme),
          darkTheme: darkTheme(settings.theme),
          home: widget.initialScreen,
        );
      },
    );
  }
}
