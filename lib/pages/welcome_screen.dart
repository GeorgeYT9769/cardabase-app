import 'package:cardabase/feature/settings/get_it.dart';
import 'package:cardabase/feature/settings/model.dart';
import 'package:cardabase/pages/home/home_page.dart';
import 'package:cardabase/pages/lock_screen.dart';
import 'package:cardabase/pages/terms_of_service.dart';
import 'package:cardabase/util/widgets/cdb_app_bar.dart';
import 'package:material_ui/material_ui.dart' hide MaterialShapes, RoundedPolygon;
import 'package:flutter/services.dart' show rootBundle, SystemNavigator;
import 'package:flutter_bounceable/flutter_bounceable.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:material_new_shapes/material_new_shapes.dart';
import 'package:url_launcher/url_launcher.dart';

import '../util/expressive_loading_indicator.dart';

class WelcomeScreen extends StatefulWidget {
  final String currentAppVersion;

  const WelcomeScreen({super.key, required this.currentAppVersion});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final settingsBox = GetIt.I<SettingsBox>();
  late final PageController _pageController;
  int _currentPage = 0;
  String? changelog;
  bool expanded = false;
  late int days = calculateDaysUntilEndOfAndroid();

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    loadChangelog();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  int calculateDaysUntilEndOfAndroid() {
    int days;
    DateTime end = DateTime(2026, 10, 1);
    DateTime now = DateTime.now();
    Duration difference = end.difference(now);
    days = difference.inDays;
    return days > 0 ? days : 0;
  }

  Future<void> loadChangelog() async {
    if (settingsBox.value.developerOptions.isEnabled ||
        widget.currentAppVersion == 'DevMode') {
      setState(() {
        changelog =
            '''
This is a dev mode. You can see that a lot of things can break here.
            ''';
      });
      return;
    }

    try {
      final String changelogText = await rootBundle.loadString('CHANGELOG.txt');
      final String? versionLog =
          _extractChangelogForVersion(changelogText, widget.currentAppVersion);
      setState(() {
        changelog = versionLog ?? 'No changelog found for this version.';
      });
    } catch (e) {
      setState(() {
        changelog = 'Failed to load changelog.';
      });
    }
  }

  String? _extractChangelogForVersion(String changelogText, String version) {
    final lines = changelogText.split('\n');
    int start = -1;
    for (int i = 0; i < lines.length; i++) {
      if (lines[i].contains('$version:')) {
        start = i;
        break;
      }
    }
    if (start == -1) return null;

    final buffer = StringBuffer();
    for (int i = start; i < lines.length; i++) {
      if (i != start &&
          RegExp(r'^\d{1,2}\.\d{1,2}\.\d{4}').hasMatch(lines[i])) {
        break;
      }
      buffer.writeln(lines[i]);
    }
    return buffer.toString().trim();
  }

  void continueToApp() async {
    final editable = settingsBox.value.editable();
    editable.lastSeenAppVersion.value = widget.currentAppVersion;
    await settingsBox.save(editable.seal());
    editable.dispose();

    if (!mounted) {
      return;
    }
    final passwordBox = GetIt.I<Box>(instanceName: 'passwordBox');
    final storedPassword = passwordBox.get('PW');
    final hasPassword = storedPassword is String && storedPassword.isNotEmpty;
    final lockApp = passwordBox.get('lock_app', defaultValue: false);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (context) =>
            (hasPassword && lockApp) ? const LockScreen() : const Homepage(),
      ),
    );
  }

  Widget _buildKeepAndroidOpenWarning(ThemeData theme) {
    return GestureDetector(
      onTap: () => launchUrl(
        Uri.parse('https://keepandroidopen.org/'),
      ),
      child: Container(
        padding: const EdgeInsets.all(20.0),
        decoration: BoxDecoration(
          color: theme.colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          'Your phone is about to stop being yours.\nTime left: $days days.\nFor more info visit keepandroidopen.org',
          style: theme.textTheme.bodyLarge?.copyWith(
            fontSize: 14,
            color: theme.colorScheme.error,
          ),
        ),
      ),
    );
  }

  Widget _buildWelcomePage(ThemeData theme, double topPadding) {
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, topPadding, 24, 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (days > 0) ...[
              _buildKeepAndroidOpenWarning(theme),
              const SizedBox(height: 20),
            ],
            Image.asset(
              'assets/icons/ic_launcher_foreground.png',
              height: MediaQuery.of(context).size.width / 2,
              width: MediaQuery.of(context).size.width / 2,
            ),
            const SizedBox(height: 30),
            Text(
              'Welcome to Cardabase!',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              'Made by GeorgeYT9769',
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            Text(
              'Version: ${widget.currentAppVersion}',
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChangelogPage(
    ThemeData theme,
    double topPadding,
    Widget changelogWidget,
  ) {
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, topPadding, 24, 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            changelogWidget,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topPadding =
        MediaQuery.of(context).padding.top + kToolbarHeight + 10;

    final isErrorOrEmpty =
        changelog == 'No changelog found for this version.' ||
            changelog == 'Failed to load changelog.';
    final hasEnoughLines = (changelog?.split('\n').length ?? 0) > 6;
    final showExpandButton = !isErrorOrEmpty && hasEnoughLines;

    final changelogWidget = changelog == null
        ? ExpressiveLoadingIndicator(
            color: Theme.of(context).colorScheme.tertiary,
            constraints: const BoxConstraints(
              minWidth: 64.0,
              minHeight: 64.0,
              maxWidth: 64.0,
              maxHeight: 64.0,
            ),
            polygons: [
              MaterialShapes.softBurst,
              MaterialShapes.pentagon,
              MaterialShapes.pill,
            ],
            semanticsLabel: 'Loading',
            semanticsValue: 'In progress',
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "What's new in version ${widget.currentAppVersion}:",
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  fontSize: 20,
                ),
              ),
              const SizedBox(height: 10),
              if (!showExpandButton)
                Text(
                  changelog!,
                  style: theme.textTheme.bodyLarge?.copyWith(fontSize: 16),
                )
              else
                AnimatedCrossFade(
                  crossFadeState: expanded
                      ? CrossFadeState.showSecond
                      : CrossFadeState.showFirst,
                  duration: const Duration(milliseconds: 250),
                  firstChild: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _getFirstLines(changelog!, 6),
                        style:
                            theme.textTheme.bodyLarge?.copyWith(fontSize: 16),
                        maxLines: 6,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Center(
                        child: IconButton(
                          icon: const Icon(Icons.keyboard_arrow_down),
                          onPressed: () => setState(() => expanded = true),
                        ),
                      ),
                    ],
                  ),
                  secondChild: SizedBox(
                    height: 280,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            child: Text(
                              changelog!,
                              style: theme.textTheme.bodyLarge
                                  ?.copyWith(fontSize: 16),
                            ),
                          ),
                        ),
                        Center(
                          child: IconButton(
                            icon: const Icon(Icons.keyboard_arrow_up),
                            onPressed: () => setState(() => expanded = false),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: CdbAppBar(
        showBackButton: false,
        title: _currentPage == 0 ? 'Welcome' : 'News',
        leading: Transform.rotate(
          angle: 3.14,
          child: IconButton(
            icon: Icon(
              Icons.exit_to_app,
              color: theme.colorScheme.secondary,
            ),
            onPressed: () => SystemNavigator.pop(),
          ),
        ),
        actions: [
          IconButton(
            icon: Icon(
              Icons.arrow_forward_ios,
              color: theme.colorScheme.secondary,
            ),
            onPressed: () {
              if (_currentPage == 0) {
                _pageController.nextPage(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut,
                );
              } else {
                continueToApp();
              }
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView(
              controller: _pageController,
              onPageChanged: (page) => setState(() => _currentPage = page),
              children: [
                _buildWelcomePage(theme, topPadding),
                _buildChangelogPage(theme, topPadding, changelogWidget),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              children: [
                Bounceable(
                  onTap: () {},
                  child: SizedBox(
                    width: MediaQuery.of(context).size.width,
                    height: MediaQuery.of(context).size.width / 4,
                    child: OutlinedButton(
                      onPressed: () {
                        if (_currentPage == 0) {
                          _pageController.nextPage(
                            duration: const Duration(milliseconds: 300),
                            curve: Curves.easeInOut,
                          );
                        } else {
                          continueToApp();
                        }
                      },
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 40,
                          vertical: 15,
                        ),
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.only(
                            topLeft: Radius.circular(15),
                            topRight: Radius.circular(15),
                          ),
                        ),
                      ),
                      child: Text(
                        _currentPage == 0 ? 'Next' : 'Continue',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontSize: 22,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Bounceable(
                  onTap: () {},
                  child: SizedBox(
                    width: MediaQuery.of(context).size.width,
                    height: MediaQuery.of(context).size.width / 7,
                    child: OutlinedButton(
                      onPressed: () async {
                        final editable = settingsBox.value.editable();
                        editable.lastSeenAppVersion.value =
                            widget.currentAppVersion;
                        await settingsBox.save(editable.seal());
                        editable.dispose();

                        if (!context.mounted) {
                          return;
                        }
                        final passwordBox =
                            GetIt.I<Box>(instanceName: 'passwordBox');
                        final storedPassword = passwordBox.get('PW');
                        final hasPassword = storedPassword is String &&
                            storedPassword.isNotEmpty;
                        final lockApp =
                            passwordBox.get('lock_app', defaultValue: false);
                        Navigator.of(context).pushReplacement(
                          MaterialPageRoute(
                            builder: (context) => (hasPassword && lockApp)
                                ? const LockScreen()
                                : const Homepage(),
                          ),
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                          color: theme.colorScheme.inverseSurface,
                          width: 2,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 40,
                          vertical: 15,
                        ),
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.only(
                            bottomLeft: Radius.circular(15),
                            bottomRight: Radius.circular(15),
                          ),
                        ),
                        minimumSize: const Size.square(40),
                      ),
                      child: Text(
                        'Skip for now',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.inverseSurface,
                        ),
                      ),
                    ),
                  ),
                ),
                TextButton(
                  child: Text(
                    'By entering the app, you agree to the Terms of Service',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.primary,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const TermsOfServicePage(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _getFirstLines(String text, int lines) {
    final splitted = text.split('\n');
    return splitted.take(lines).join('\n');
  }
}
