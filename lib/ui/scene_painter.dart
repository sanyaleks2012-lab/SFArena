import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/scene_model.dart';

/// Рисует сцену. Система координат: (0,0) — центр корня сцены, как в движке.
/// [pan] и [zoom] задают положение и масштаб камеры относительно центра холста.
/// Объекты из скрытых слоёв не рисуются (это только состояние редактора, в файл не пишется).
class ScenePainter extends CustomPainter {
  ScenePainter({
    required this.items,
    required this.images,
    required this.rootW,
    required this.rootH,
    required this.rootColor,
    required this.hiddenLayers,
    required this.pan,
    required this.zoom,
    required this.selected,
  });

  final List<SceneItem> items;

  /// Декодированные текстуры. Ключ — ClassName в нижнем регистре.
  final Map<String, ui.Image> images;
  final double rootW;
  final double rootH;

  /// Фон корня из атрибута Color самого XML.
  final Color rootColor;
  final Set<int> hiddenLayers;
  final Offset pan;
  final double zoom;
  final SceneItem? selected;

  static const _outside = Color(0xFF0E1015);
  static const _selection = Color(0xFFFFC107);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _outside);

    canvas.translate(size.width / 2 + pan.dx, size.height / 2 + pan.dy);
    canvas.scale(zoom);

    final rootRect = Rect.fromCenter(
      center: Offset.zero,
      width: rootW,
      height: rootH,
    );
    canvas.drawRect(rootRect, Paint()..color = rootColor);

    for (final item in items) {
      if (hiddenLayers.contains(item.layerIndex)) continue;
      _drawItem(canvas, item);
    }

    canvas.drawRect(
      rootRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0x66FFFFFF)
        ..strokeWidth = 1 / zoom,
    );

    final s = selected;
    if (s != null && !hiddenLayers.contains(s.layerIndex)) {
      canvas.drawRect(
        s.rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = _selection
          ..strokeWidth = 2 / zoom,
      );
      canvas.drawCircle(
        s.rect.center,
        4 / zoom,
        Paint()..color = _selection,
      );
    }
  }

  void _drawItem(Canvas canvas, SceneItem item) {
    final r = item.rect;

    if (item.isMarker) {
      final isPlayer = item.label == 'P';
      canvas.drawCircle(
        r.center,
        18,
        Paint()
          ..color = isPlayer
              ? const Color(0xDD69F0AE)
              : const Color(0xDDFF5252),
      );
      _text(canvas, item.label, r.center, 16, const Color(0xFF000000));
      return;
    }

    final solid = item.solid;
    if (solid != null) {
      canvas.drawRect(r, Paint()..color = solid);
      return;
    }

    final img = images[item.className.toLowerCase()];
    if (img != null) {
      canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        r,
        Paint()..filterQuality = FilterQuality.medium,
      );
      return;
    }

    // Текстура не найдена: показываем заглушку с именем.
    canvas.drawRect(r, Paint()..color = const Color(0x3380FF80));
    canvas.drawRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0x9980FF80)
        ..strokeWidth = 1 / zoom,
    );
    _text(canvas, item.className, r.center, 14 / zoom, const Color(0xFFE0FFE0));
  }

  void _text(Canvas canvas, String s, Offset center, double size, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(color: color, fontSize: size),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 400);
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant ScenePainter old) => true;
}
