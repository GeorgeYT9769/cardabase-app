import 'package:cardabase/feature/cards/loyalty_card.dart';
import 'package:cardabase/feature/cloud_sync/cloud_sync.dart';
import 'package:cardabase/feature/cloud_sync/oidc.dart';
import 'package:cardabase/feature/cloud_sync/store.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

extension GetItExtensions on GetIt {
  void registerCloudSync() {
    registerLazySingletonAsync<CloudSyncStore>(() async {
      final hive = await getAsync<HiveInterface>();
      return CloudSyncStore(
        stateBox: await hive.openBox<String>(CloudSyncStore.stateBoxName),
        syncedCards:
            await hive.openBox<String>(CloudSyncStore.syncedCardsBoxName),
        secureStorage: const FlutterSecureStorage(),
      );
    });

    registerLazySingletonAsync<CloudSync>(
      () async {
        final httpClient = http.Client();
        final packageInfo = await getAsync<PackageInfo>();
        return CloudSync(
          store: await getAsync<CloudSyncStore>(),
          cards: await getAsync<LoyaltyCardsBox>(),
          httpClient: httpClient,
          oidc: OidcClient(
            httpClient: httpClient,
            authorizeInBrowser: (url, callbackUrlScheme) =>
                FlutterWebAuth2.authenticate(
              url: url.toString(),
              callbackUrlScheme: callbackUrlScheme,
            ),
          ),
          // a custom scheme, the application id, which the activity of
          // flutter_web_auth_2 in the manifest catches. A debug build has a
          // ".debug" suffix on its id, and so gets its own.
          redirectUri: Uri.parse('${packageInfo.packageName}:/oauth2redirect'),
        );
      },
      dispose: (cloudSync) => cloudSync.dispose(),
    );
  }
}
