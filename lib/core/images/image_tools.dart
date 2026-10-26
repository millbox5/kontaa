import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Small image jobs done with the engine's own codecs, so no image package
/// has to ship with the app.
class ImageTools {
  ImageTools._();

  /// Turns a photo or scan of a signature into a clean PNG: the paper becomes
  /// transparent, the ink keeps its colour, and the picture is cropped to the
  /// ink and scaled to at most [maxWidth] × [maxHeight].
  ///
  /// Throws [FormatException] when no ink could be found.
  static Future<Uint8List> cleanSignature(
    Uint8List source, {
    int maxWidth = 640,
    int maxHeight = 240,
  }) async {
    // Work on a reasonably sized copy: a 12-megapixel phone photo is far more
    // than a signature needs and slow to walk pixel by pixel.
    final image = await _decode(source, maxSide: 1400);
    final width = image.width;
    final height = image.height;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (data == null) throw const FormatException('Unreadable image.');
    final rgba = data.buffer.asUint8List();

    // Brightness of every pixel, and the paper's brightness: a high percentile
    // copes with shadows and off-white paper better than a fixed threshold.
    final lum = Float32List(width * height);
    final histogram = List<int>.filled(256, 0);
    for (var i = 0; i < lum.length; i++) {
      final o = i * 4;
      final alpha = rgba[o + 3] / 255;
      // Transparent pixels count as paper.
      final l =
          (0.299 * rgba[o] + 0.587 * rgba[o + 1] + 0.114 * rgba[o + 2]) *
              alpha +
          255 * (1 - alpha);
      lum[i] = l;
      histogram[l.round().clamp(0, 255)]++;
    }
    final paper = _percentile(histogram, lum.length, 0.80);
    final ink = _percentile(histogram, lum.length, 0.005);
    final range = math.max(40.0, paper - ink);

    var minX = width, minY = height, maxX = -1, maxY = -1;
    final out = Uint8List(rgba.length);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final i = y * width + x;
        final darkness = (paper - lum[i]) / range;
        // Below 18 % of the ink depth is paper texture or shadow.
        final a = ((darkness - 0.18) / 0.5).clamp(0.0, 1.0);
        if (a <= 0) continue;
        final o = i * 4;
        out[o] = rgba[o];
        out[o + 1] = rgba[o + 1];
        out[o + 2] = rgba[o + 2];
        out[o + 3] = (a * 255).round();
        if (a > 0.35) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    if (maxX < 0 || (maxX - minX) < 8 || (maxY - minY) < 4) {
      throw const FormatException('No signature found in that image.');
    }

    final pad = math.max(6, ((maxX - minX) * 0.03).round());
    final crop = ui.Rect.fromLTRB(
      math.max(0, minX - pad).toDouble(),
      math.max(0, minY - pad).toDouble(),
      math.min(width, maxX + pad + 1).toDouble(),
      math.min(height, maxY + pad + 1).toDouble(),
    );
    final cleaned = await _fromPixels(out, width, height);
    try {
      return await _render(
        cleaned,
        crop,
        maxWidth: maxWidth,
        maxHeight: maxHeight,
      );
    } finally {
      cleaned.dispose();
    }
  }

  /// Re-encodes [source] as a PNG no larger than [maxSide] on its long edge.
  static Future<Uint8List> fitPng(Uint8List source, {int maxSide = 512}) async {
    final image = await _decode(source, maxSide: maxSide);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw const FormatException('Unreadable image.');
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  static double _percentile(List<int> histogram, int total, double fraction) {
    final target = total * fraction;
    var seen = 0;
    for (var value = 0; value < 256; value++) {
      seen += histogram[value];
      if (seen >= target) return value.toDouble();
    }
    return 255;
  }

  static Future<ui.Image> _decode(
    Uint8List bytes, {
    required int maxSide,
  }) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final scale = math.min(
      1.0,
      maxSide / math.max(descriptor.width, descriptor.height),
    );
    final codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).round()),
      targetHeight: math.max(1, (descriptor.height * scale).round()),
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
    }
  }

  static Future<ui.Image> _fromPixels(Uint8List rgba, int width, int height) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }

  static Future<Uint8List> _render(
    ui.Image image,
    ui.Rect crop, {
    required int maxWidth,
    required int maxHeight,
  }) async {
    final scale = math.min(
      1.0,
      math.min(maxWidth / crop.width, maxHeight / crop.height),
    );
    final w = math.max(1, (crop.width * scale).round());
    final h = math.max(1, (crop.height * scale).round());
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      image,
      crop,
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final picture = recorder.endRecording();
    final result = await picture.toImage(w, h);
    picture.dispose();
    try {
      final data = await result.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw const FormatException('Could not encode.');
      return data.buffer.asUint8List();
    } finally {
      result.dispose();
    }
  }
}
