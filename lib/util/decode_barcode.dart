import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:zxing_lib/common.dart';
import 'package:zxing_lib/zxing.dart';

/// A grayscale picture: one byte of luminance per pixel, row after row.
///
/// Plain data, so it can be handed to another isolate to decode there.
class LuminanceImage {
  const LuminanceImage(this.bytes, {required this.width, required this.height});

  /// Reads an encoded picture file (PNG, JPEG, ...). Returns null when the
  /// bytes are not a picture.
  static LuminanceImage? fromEncoded(Uint8List encoded) {
    final image = img.decodeImage(encoded);
    if (image == null) {
      return null;
    }
    final bytes = Uint8List(image.width * image.height);
    var i = 0;
    for (final pixel in image) {
      bytes[i++] = (pixel.luminanceNormalized * 255).round();
    }
    return LuminanceImage(bytes, width: image.width, height: image.height);
  }

  /// Converts a camera frame with 4 bytes per pixel in B, G, R, A order, which
  /// is what the `camera` plugin streams on desktop. Rows can be padded, so
  /// [bytesPerRow] can be more than `width * 4`.
  factory LuminanceImage.fromBgra(
    Uint8List bgra, {
    required int width,
    required int height,
    required int bytesPerRow,
  }) {
    final bytes = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      var source = y * bytesPerRow;
      var target = y * width;
      for (var x = 0; x < width; x++) {
        // ITU-R BT.601 weights, in integer arithmetic.
        bytes[target++] = (29 * bgra[source] +
                150 * bgra[source + 1] +
                77 * bgra[source + 2]) >>
            8;
        source += 4;
      }
    }
    return LuminanceImage(bytes, width: width, height: height);
  }

  final Uint8List bytes;
  final int width;
  final int height;
}

/// Finds a 1D or 2D barcode in [image]. Returns null when there is none.
///
/// [tryHarder] looks at more of the picture and also at rotated versions of
/// it. That is too slow to keep up with a live camera, but right for a
/// single picture the user chose.
Result? decodeBarcode(LuminanceImage image, {bool tryHarder = false}) {
  final source = PlanarYUVLuminanceSource(
    image.bytes,
    image.width,
    image.height,
  );
  try {
    return MultiFormatReader().decode(
      BinaryBitmap(HybridBinarizer(source)),
      DecodeHint(tryHarder: tryHarder, alsoInverted: tryHarder),
    );
  } on ReaderException {
    return null;
  }
}
