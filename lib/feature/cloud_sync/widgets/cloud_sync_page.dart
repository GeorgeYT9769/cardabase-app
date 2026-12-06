import 'package:cardabase/feature/cloud_sync/cloud_sync.dart';
import 'package:cardabase/feature/cloud_sync/store.dart';
import 'package:cardabase/util/vibration_provider.dart';
import 'package:cardabase/util/widgets/cdb_app_bar_sliver.dart';
import 'package:cardabase/util/widgets/custom_snack_bar.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

/// Where the user turns cloud sync on (by adding a server) and off, and sees
/// how syncing goes.
class CloudSyncPage extends StatelessWidget {
  const CloudSyncPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(
          decelerationRate: ScrollDecelerationRate.fast,
        ),
        slivers: [
          CdbAppBarSliver(
            title: 'Cloud Sync',
            onBackPressed: () => Navigator.pop(context),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 100),
              child: FutureBuilder<CloudSync>(
                future: GetIt.I.getAsync<CloudSync>(),
                builder: (context, snapshot) {
                  final cloudSync = snapshot.data;
                  if (cloudSync == null) {
                    return snapshot.hasError
                        ? Text('Cloud sync could not start: ${snapshot.error}')
                        : const Center(child: CircularProgressIndicator());
                  }
                  return ListenableBuilder(
                    listenable: cloudSync,
                    builder: (context, _) {
                      final server = cloudSync.server;
                      return server == null
                          ? _AddServerForm(cloudSync: cloudSync)
                          : _SyncStatus(cloudSync: cloudSync, server: server);
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AddServerForm extends StatefulWidget {
  const _AddServerForm({required this.cloudSync});

  final CloudSync cloudSync;

  @override
  State<_AddServerForm> createState() => _AddServerFormState();
}

class _AddServerFormState extends State<_AddServerForm> {
  final _url = TextEditingController();
  final _issuer = TextEditingController();
  final _clientId = TextEditingController();

  @override
  void dispose() {
    _url.dispose();
    _issuer.dispose();
    _clientId.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_url.text.trim().isEmpty ||
        _issuer.text.trim().isEmpty ||
        _clientId.text.trim().isEmpty) {
      return;
    }
    FocusScope.of(context).unfocus();
    final connected = await widget.cloudSync.connect(
      url: _url.text,
      issuer: _issuer.text,
      clientId: _clientId.text,
    );
    if (!mounted) {
      return;
    }
    if (connected) {
      GetIt.I<VibrationProvider>().vibrateSuccess();
      showCustomSnackBar(context, 'Cloud sync is on', true);
    } else {
      GetIt.I<VibrationProvider>().vibrateError();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cloudSync = widget.cloudSync;
    final error = cloudSync.error;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Keep your cards in sync between your devices through a Cardabase '
          'server, and share them with everyone who uses the same server, '
          'like your family.\n\n'
          'This is optional: without a server your cards simply stay on this '
          'device.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.inverseSurface,
          ),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _url,
          enabled: !cloudSync.isConnecting,
          keyboardType: TextInputType.url,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.dns_outlined),
            labelText: 'Server url',
            hintText: 'https://cards.example.com',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _issuer,
          enabled: !cloudSync.isConnecting,
          keyboardType: TextInputType.url,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.verified_user_outlined),
            labelText: 'Identity provider (issuer)',
            hintText: 'https://my-instance.zitadel.cloud',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _clientId,
          enabled: !cloudSync.isConnecting,
          autocorrect: false,
          textInputAction: TextInputAction.go,
          onSubmitted: (_) => _connect(),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.key_outlined),
            labelText: 'Client id',
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Whoever runs the server can tell you all three. '
          "You'll be asked to sign in at the identity provider.",
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.secondary,
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 10),
          Text(
            error,
            style: theme.textTheme.bodyMedium?.copyWith(color: Colors.red),
          ),
        ],
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: cloudSync.isConnecting ? null : _connect,
          icon: cloudSync.isConnecting
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.login),
          label: const Text('Connect and sign in'),
        ),
      ],
    );
  }
}

class _SyncStatus extends StatelessWidget {
  const _SyncStatus({required this.cloudSync, required this.server});

  final CloudSync cloudSync;
  final CloudSyncServer server;

  Future<void> _disconnect(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Turn cloud sync off?'),
        content: const Text(
          'Your cards stay on this device, and on the server. Changes are no '
          'longer synced.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Turn off'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    await cloudSync.disconnect();
    if (context.mounted) {
      showCustomSnackBar(context, 'Cloud sync is off', true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = cloudSync.error;
    final lastSyncAt = cloudSync.lastSyncAt;
    final account = server.account;
    final busy = cloudSync.isSyncing || cloudSync.isConnecting;

    final labelStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.secondary,
    );
    final valueStyle = theme.textTheme.bodyLarge?.copyWith(
      color: theme.colorScheme.inverseSurface,
      fontWeight: FontWeight.w600,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Server', style: labelStyle),
        Text(server.url.toString(), style: valueStyle),
        if (account != null) ...[
          const SizedBox(height: 10),
          Text('Signed in as', style: labelStyle),
          Text(account, style: valueStyle),
        ],
        const SizedBox(height: 10),
        Text('Last synced', style: labelStyle),
        Text(
          cloudSync.isSyncing
              ? 'Syncing...'
              : lastSyncAt == null
                  ? 'Not yet'
                  : _formatLocalTime(lastSyncAt),
          style: valueStyle,
        ),
        if (error != null) ...[
          const SizedBox(height: 10),
          Text(
            error,
            style: theme.textTheme.bodyMedium?.copyWith(color: Colors.red),
          ),
        ],
        const SizedBox(height: 20),
        if (cloudSync.needsSignIn)
          FilledButton.icon(
            onPressed: busy ? null : cloudSync.signInAgain,
            icon: const Icon(Icons.login),
            label: const Text('Sign in again'),
          )
        else
          FilledButton.icon(
            onPressed: busy ? null : cloudSync.sync,
            icon: busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync),
            label: const Text('Sync now'),
          ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: busy ? null : () => _disconnect(context),
          icon: const Icon(Icons.cloud_off),
          label: const Text('Turn cloud sync off'),
        ),
        const SizedBox(height: 20),
        Text(
          'Pictures of cards are not synced: they stay on the device they '
          'were added on.',
          style: labelStyle,
        ),
      ],
    );
  }

  static String _formatLocalTime(DateTime time) {
    final local = time.toLocal();
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${twoDigits(local.month)}-${twoDigits(local.day)} '
        '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
  }
}
