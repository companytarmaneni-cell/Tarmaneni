import 'dart:async';
import 'dart:typed_data';

import 'package:crop_your_image/crop_your_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/admin_service.dart';
import '../../core/settings/app_settings.dart';
import 'product_image_processor.dart';

/// Local crop, preview, and tone controls for one product image.
/// Returns null on cancel; the caller's original remains untouched then.
class ProductImageEditorPage extends StatefulWidget {
  const ProductImageEditorPage({super.key, required this.source});

  final AdminPickedImage source;

  @override
  State<ProductImageEditorPage> createState() => _ProductImageEditorPageState();
}

class _ProductImageEditorPageState extends State<ProductImageEditorPage> {
  CropController _cropController = CropController();
  Timer? _previewTimer;
  Uint8List? _croppedBytes;
  Uint8List? _previewBytes;
  double _brightness = 0;
  double _contrast = 1;
  double _sharpness = 0;
  String _ratioMode = 'product';
  bool _showOriginal = false;
  bool _cropReady = false;
  bool _cropping = false;
  bool _processing = false;
  Object? _error;
  int _previewRevision = 0;

  double? get _cropRatio => switch (_ratioMode) {
    'product' => 0.9,
    'square' => 1,
    _ => null,
  };

  void _onCropped(CropResult result) {
    if (result is CropSuccess) {
      setState(() {
        _croppedBytes = result.croppedImage;
        _previewBytes = result.croppedImage;
        _cropping = false;
        _error = null;
      });
      _schedulePreview();
    } else if (result is CropFailure) {
      setState(() {
        _cropping = false;
        _error = result.cause;
      });
    }
  }

  void _schedulePreview() {
    _previewTimer?.cancel();
    final revision = ++_previewRevision;
    _previewTimer = Timer(const Duration(milliseconds: 180), () {
      _renderPreview(revision: revision);
    });
  }

  Future<Uint8List> _render({required int maxDimension}) =>
      ProductImageProcessor.render(
        bytes: _croppedBytes ?? widget.source.bytes,
        mimeType: widget.source.mimeType,
        brightness: _brightness,
        contrast: _contrast,
        sharpness: _sharpness,
        maxDimension: maxDimension,
      );

  Future<void> _renderPreview({required int revision}) async {
    setState(() => _processing = true);
    try {
      final bytes = await _render(maxDimension: 960);
      if (!mounted || revision != _previewRevision) return;
      setState(() {
        _previewBytes = bytes;
        _processing = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || revision != _previewRevision) return;
      setState(() {
        _processing = false;
        _error = error;
      });
    }
  }

  Future<void> _accept() async {
    if (_processing || _cropping) return;
    _previewTimer?.cancel();
    final revision = ++_previewRevision;
    setState(() {
      _processing = true;
      _error = null;
    });
    try {
      final bytes = await _render(maxDimension: 2048);
      if (!mounted || revision != _previewRevision) return;
      final accepted = AdminPickedImage.fromBytes(
        bytes,
        name: widget.source.name,
        declaredMimeType: widget.source.mimeType,
      );
      Navigator.of(context).pop(accepted);
    } catch (error) {
      if (mounted) {
        setState(() {
          _processing = false;
          _error = error;
        });
      }
    }
  }

  void _resetAdjustments() {
    setState(() {
      _brightness = 0;
      _contrast = 1;
      _sharpness = 0;
      _showOriginal = false;
      _error = null;
    });
    _schedulePreview();
  }

  void _setRatio(String? value) {
    if (value == null || value == _ratioMode) return;
    setState(() {
      _ratioMode = value;
      _cropController = CropController();
      _cropReady = false;
    });
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    ++_previewRevision;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final isEditing = _croppedBytes != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(settings.tr('تحرير صورة المنتج', 'Edit product image')),
        leading: IconButton(
          tooltip: settings.tr('إلغاء', 'Cancel'),
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isEditing
                    ? settings.tr(
                        'عدّل الصورة محلياً، ثم اعتمدها قبل حفظ المنتج.',
                        'Adjust this image locally, then accept it before saving the product.',
                      )
                    : settings.tr(
                        'حرّك الصورة وكبّرها لتحديد الجزء المطلوب. لا يتغير الأصل حتى تحفظ المنتج.',
                        'Move and zoom the image to frame the crop. The original stays unchanged until you save the product.',
                      ),
              ),
              const SizedBox(height: 12),
              if (!isEditing) ...[
                DropdownButtonFormField<String>(
                  initialValue: _ratioMode,
                  decoration: InputDecoration(
                    labelText: settings.tr('نسبة القص', 'Crop ratio'),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'product',
                      child: Text(settings.tr('المنتج 9:10', 'Product 9:10')),
                    ),
                    DropdownMenuItem(
                      value: 'square',
                      child: Text(settings.tr('مربع 1:1', 'Square 1:1')),
                    ),
                    DropdownMenuItem(
                      value: 'free',
                      child: Text(settings.tr('حر', 'Free')),
                    ),
                  ],
                  onChanged: _cropping ? null : _setRatio,
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: ColoredBox(
                      color: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHighest,
                      child: Crop(
                        key: ValueKey(_ratioMode),
                        image: widget.source.bytes,
                        controller: _cropController,
                        aspectRatio: _cropRatio,
                        interactive: true,
                        fixCropRect: false,
                        maskColor: Colors.black.withValues(alpha: 0.55),
                        baseColor: Theme.of(context).colorScheme.surface,
                        onCropped: _onCropped,
                        onStatusChanged: (status) {
                          if (mounted) {
                            setState(
                              () => _cropReady = status == CropStatus.ready,
                            );
                          }
                        },
                        progressIndicator: const Center(
                          child: CircularProgressIndicator(),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: !_cropReady || _cropping
                      ? null
                      : () {
                          setState(() {
                            _cropping = true;
                            _error = null;
                          });
                          _cropController.crop();
                        },
                  icon: _cropping || !_cropReady
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.crop),
                  label: Text(
                    _cropping
                        ? settings.tr('جارٍ القص...', 'Cropping…')
                        : !_cropReady
                        ? settings.tr('جارٍ تحميل الصورة...', 'Loading image…')
                        : settings.tr('قص ومتابعة', 'Crop and continue'),
                  ),
                ),
                TextButton(
                  onPressed: _cropping
                      ? null
                      : () => Navigator.of(context).pop(widget.source),
                  child: Text(
                    settings.tr(
                      'استخدام الأصل دون تعديل',
                      'Use original image',
                    ),
                  ),
                ),
              ] else ...[
                Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<bool>(
                        segments: [
                          ButtonSegment(
                            value: false,
                            label: Text(settings.tr('بعد', 'Edited')),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text(settings.tr('الأصل', 'Original')),
                          ),
                        ],
                        selected: {_showOriginal},
                        onSelectionChanged: (values) =>
                            setState(() => _showOriginal = values.first),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.outlined(
                      tooltip: settings.tr('إعادة الضبط', 'Reset adjustments'),
                      onPressed: _processing ? null : _resetAdjustments,
                      icon: const Icon(Icons.restart_alt),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  flex: 2,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: ColoredBox(
                      color: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHighest,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(
                            _showOriginal
                                ? (_croppedBytes ?? widget.source.bytes)
                                : (_previewBytes ?? _croppedBytes!),
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                          ),
                          if (_processing)
                            const Align(
                              alignment: Alignment.topCenter,
                              child: LinearProgressIndicator(),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                _adjustmentSlider(
                  label: settings.tr('السطوع', 'Brightness'),
                  value: _brightness,
                  min: -0.3,
                  max: 0.3,
                  display: '${(_brightness * 100).round()}%',
                  onChanged: (value) => setState(() => _brightness = value),
                ),
                _adjustmentSlider(
                  label: settings.tr('التباين', 'Contrast'),
                  value: _contrast,
                  min: 0.7,
                  max: 1.3,
                  display: '${(_contrast * 100).round()}%',
                  onChanged: (value) => setState(() => _contrast = value),
                ),
                _adjustmentSlider(
                  label: settings.tr('الحدّة', 'Sharpness'),
                  value: _sharpness,
                  min: 0,
                  max: 1,
                  display: '${(_sharpness * 100).round()}%',
                  onChanged: (value) => setState(() => _sharpness = value),
                ),
                TextButton.icon(
                  onPressed: () {
                    _previewTimer?.cancel();
                    ++_previewRevision;
                    setState(() {
                      _croppedBytes = null;
                      _previewBytes = null;
                      _processing = false;
                      _cropReady = false;
                      _error = null;
                    });
                  },
                  icon: const Icon(Icons.crop),
                  label: Text(settings.tr('العودة إلى القص', 'Back to crop')),
                ),
                FilledButton.icon(
                  onPressed: _processing ? null : _accept,
                  icon: const Icon(Icons.check),
                  label: Text(
                    _processing
                        ? settings.tr(
                            'جارٍ تجهيز الصورة...',
                            'Preparing image…',
                          )
                        : settings.tr('اعتماد التعديل', 'Accept edit'),
                  ),
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    settings.tr(
                      'تعذر تجهيز الصورة. جرّب صورة أخرى أو خفّض التعديلات.',
                      'Could not prepare the image. Try another image or reduce the adjustments.',
                    ),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _adjustmentSlider({
    required String label,
    required double value,
    required double min,
    required double max,
    required String display,
    required ValueChanged<double> onChanged,
  }) => Row(
    children: [
      SizedBox(width: 78, child: Text(label)),
      Expanded(
        child: Slider(
          value: value,
          min: min,
          max: max,
          onChanged: _processing
              ? null
              : (next) {
                  onChanged(next);
                  _schedulePreview();
                },
        ),
      ),
      SizedBox(width: 44, child: Text(display, textAlign: TextAlign.end)),
    ],
  );
}
