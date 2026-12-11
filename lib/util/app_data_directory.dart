import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// The directory the app keeps its own files in: the Hive boxes and the card
/// pictures.
///
/// On Android this is the documents directory, which is private to the app
/// there. Existing installs keep their data in it, so it must not move. On
/// Linux the documents directory is the user's own `~/Documents`, so the
/// app's data goes to `~/.local/share/<application id>` instead.
Future<Directory> appDataDirectory() async {
  if (defaultTargetPlatform == TargetPlatform.android) {
    return getApplicationDocumentsDirectory();
  }
  final directory = await getApplicationSupportDirectory();
  await directory.create(recursive: true);
  return directory;
}
