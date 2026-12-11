import 'dart:isolate';

import 'package:camera/camera.dart';
import 'package:cardabase/util/decode_barcode.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zxing_lib/zxing.dart';

/// A live barcode scanner that decodes the frames of the `camera` plugin
/// itself, for platforms where `qr_code_scanner_plus` has no implementation.
class CameraBarcodeScanner extends StatefulWidget {
  const CameraBarcodeScanner({
    super.key,
    required this.cameraIndex,
    required this.overlay,
    required this.onDetected,
  });

  /// Which of the available cameras to use. Wraps around, so counting up
  /// cycles through all of them.
  final int cameraIndex;

  /// Drawn over the preview to show where to hold the code.
  final ShapeBorder overlay;

  /// Called once, with the first barcode found.
  final ValueChanged<Result> onDetected;

  @override
  State<CameraBarcodeScanner> createState() => _CameraBarcodeScannerState();
}

class _CameraBarcodeScannerState extends State<CameraBarcodeScanner> {
  CameraController? _controller;
  String? _error;
  bool _isDecoding = false;
  bool _isDetected = false;

  @override
  void initState() {
    super.initState();
    _startCamera();
  }

  @override
  void didUpdateWidget(CameraBarcodeScanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cameraIndex != widget.cameraIndex) {
      _stopCamera().then((_) => _startCamera());
    }
  }

  @override
  void dispose() {
    _stopCamera();
    super.dispose();
  }

  Future<void> _startCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        _showError('No camera found. Use a picture instead.');
        return;
      }
      final controller = CameraController(
        cameras[widget.cameraIndex % cameras.length],
        ResolutionPreset.high,
        enableAudio: false,
      );
      _controller = controller;
      await controller.initialize();
      if (!mounted || _controller != controller) {
        return;
      }
      await controller.startImageStream(_decodeFrame);
      setState(() => _error = null);
    } on CameraException catch (e) {
      _showError('Could not start the camera: ${e.description ?? e.code}');
    }
  }

  Future<void> _stopCamera() async {
    final controller = _controller;
    _controller = null;
    await controller?.dispose();
  }

  void _showError(String message) {
    if (mounted) {
      setState(() => _error = message);
    }
  }

  /// Frames keep coming while one is being decoded; those are dropped, so the
  /// scanner always looks at a recent frame and never queues up work.
  void _decodeFrame(CameraImage frame) {
    if (_isDecoding || _isDetected) {
      return;
    }
    _isDecoding = true;
    _decodeInBackground(frame).then(
      (result) {
        _isDecoding = false;
        if (result == null || _isDetected || !mounted) {
          return;
        }
        _isDetected = true;
        widget.onDetected(result);
      },
      onError: (_) {
        _isDecoding = false;
      },
    );
  }

  /// Static, so the closure sent to the isolate cannot capture this state.
  static Future<Result?> _decodeInBackground(CameraImage frame) {
    final plane = frame.planes.first;
    final bytes = plane.bytes;
    final width = frame.width;
    final height = frame.height;
    final bytesPerRow = plane.bytesPerRow;
    return Isolate.run(
      () => decodeBarcode(
        LuminanceImage.fromBgra(
          bytes,
          width: width,
          height: height,
          bytesPerRow: bytesPerRow,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(error, textAlign: TextAlign.center),
        ),
      );
    }

    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }

    final previewSize = controller.value.previewSize;
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: previewSize?.width ?? 1280,
              height: previewSize?.height ?? 720,
              child: controller.buildPreview(),
            ),
          ),
        ),
        DecoratedBox(decoration: ShapeDecoration(shape: widget.overlay)),
      ],
    );
  }
}
