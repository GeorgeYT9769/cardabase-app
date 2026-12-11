import 'dart:typed_data';

import 'package:cardabase/util/decode_barcode.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zxing_lib/zxing.dart';

/// Renders [contents] as a black on white barcode with a quiet zone.
LuminanceImage _render(
  String contents,
  BarcodeFormat format, {
  int width = 400,
  int height = 200,
}) {
  final matrix =
      MultiFormatWriter().encode(contents, format, width, height);
  final bytes = Uint8List(matrix.width * matrix.height);
  for (var y = 0; y < matrix.height; y++) {
    for (var x = 0; x < matrix.width; x++) {
      bytes[y * matrix.width + x] = matrix.get(x, y) ? 0 : 255;
    }
  }
  return LuminanceImage(bytes, width: matrix.width, height: matrix.height);
}

LuminanceImage _mirror(LuminanceImage image) {
  final bytes = Uint8List(image.bytes.length);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      bytes[y * image.width + x] =
          image.bytes[y * image.width + image.width - 1 - x];
    }
  }
  return LuminanceImage(bytes, width: image.width, height: image.height);
}

void main() {
  const cases = [
    ('5901234123457', BarcodeFormat.ean13),
    ('CARD-0042', BarcodeFormat.code128),
    ('{"name":"Bakery"}', BarcodeFormat.qrCode),
  ];

  group('decodeBarcode', () {
    for (final (contents, format) in cases) {
      test('reads $format', () {
        final result = decodeBarcode(_render(contents, format));

        expect(result?.text, contents);
        expect(result?.barcodeFormat, format);
      });

      test('reads a mirrored $format, as a webcam shows it', () {
        final result = decodeBarcode(_mirror(_render(contents, format)));

        expect(result?.text, contents);
        expect(result?.barcodeFormat, format);
      });
    }

    test('returns null when there is no barcode', () {
      final blank = LuminanceImage(
        Uint8List(200 * 100)..fillRange(0, 200 * 100, 255),
        width: 200,
        height: 100,
      );

      expect(decodeBarcode(blank), isNull);
      expect(decodeBarcode(blank, tryHarder: true), isNull);
    });
  });

  group('LuminanceImage.fromBgra', () {
    test('skips the padding at the end of each row', () {
      final source = _render('5901234123457', BarcodeFormat.ean13);
      const padding = 12;
      final bytesPerRow = source.width * 4 + padding;
      final bgra = Uint8List(bytesPerRow * source.height)
        // Padding that would read as black if it were taken for pixels.
        ..fillRange(0, bytesPerRow * source.height, 0);
      for (var y = 0; y < source.height; y++) {
        for (var x = 0; x < source.width; x++) {
          final value = source.bytes[y * source.width + x];
          final i = y * bytesPerRow + x * 4;
          bgra
            ..[i] = value
            ..[i + 1] = value
            ..[i + 2] = value
            ..[i + 3] = 255;
        }
      }

      final image = LuminanceImage.fromBgra(
        bgra,
        width: source.width,
        height: source.height,
        bytesPerRow: bytesPerRow,
      );

      expect(image.bytes, source.bytes);
      expect(decodeBarcode(image)?.text, '5901234123457');
    });

    test('weighs green the most, like the eye does', () {
      final image = LuminanceImage.fromBgra(
        Uint8List.fromList([255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255]),
        width: 3,
        height: 1,
        bytesPerRow: 12,
      );

      final [blue, green, red] = image.bytes;
      expect(green, greaterThan(red));
      expect(red, greaterThan(blue));
    });
  });

  group('LuminanceImage.fromEncoded', () {
    test('reads a barcode from a PNG file', () {
      final source = _render('CARD-0042', BarcodeFormat.code128);
      final picture = img.Image(width: source.width, height: source.height);
      for (final pixel in picture) {
        final value = source.bytes[pixel.y * source.width + pixel.x];
        pixel.setRgb(value, value, value);
      }

      final image = LuminanceImage.fromEncoded(img.encodePng(picture));

      expect(image, isNotNull);
      expect(decodeBarcode(image!, tryHarder: true)?.text, 'CARD-0042');
    });

    test('returns null for bytes that are not a picture', () {
      expect(
        LuminanceImage.fromEncoded(Uint8List.fromList([1, 2, 3, 4])),
        isNull,
      );
    });
  });
}
