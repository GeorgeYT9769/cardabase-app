/// What the platform the app runs on can do.
///
/// Plugins without an implementation for a platform throw a
/// `MissingPluginException` instead of doing nothing. Ask here before using
/// one, instead of checking the platform at the call site.
library;

import 'package:flutter/foundation.dart';

bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

/// `haptic_feedback` has no Linux implementation.
bool get supportsHaptics => _isAndroid;

/// `local_auth` has no Linux implementation.
bool get supportsBiometrics => _isAndroid;

/// `screen_brightness` has no Linux implementation.
bool get supportsScreenBrightness => _isAndroid;

/// `receive_sharing_intent` has no Linux implementation.
bool get supportsReceivingSharedFiles => _isAndroid;

/// `quick_actions` has no Linux implementation.
bool get supportsQuickActions => _isAndroid;

/// `qr_code_scanner_plus` has no Linux implementation. Elsewhere the scanner
/// decodes the frames of the `camera` plugin itself.
bool get hasNativeBarcodeScanner => _isAndroid;

/// Webcams have no torch to light up a card.
bool get supportsTorch => _isAndroid;

/// Android needs a runtime permission to write exports outside the app's own
/// storage. On Linux the app can write anywhere the user can.
bool get needsStoragePermission => _isAndroid;
