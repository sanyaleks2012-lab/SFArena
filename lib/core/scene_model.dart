import 'dart:ui' show Color, Offset, Rect;

import 'package:xml/xml.dart';

enum ItemKind { image, effect, marker }

/// Один объект сцены, который можно двигать на холсте.
/// Все значения читаются из XML-элемента и пишутся обратно в него,
/// поэтому неизвестные атрибуты и теги сохраняются.
class SceneItem {
  SceneItem({
    required this.kind,
    required this.node,
    required this.layer,
    required this.layerIndex,
    required this.xKey,
    required this.yKey,
    this.label = '',
    this.solid,
  });

  final ItemKind kind;

  /// XML-элемент. Для маркеров это ModelsViewer (общий для игрока и врага).
  final XmlElement node;

  /// Слой (Layer), в котором лежит элемент.
  final XmlElement layer;
  final int layerIndex;

  /// Имена атрибутов координат: X/Y, либо PlayerPositionX/Y, EnemyPositionX/Y.
  final String xKey;
  final String yKey;

  /// Подпись маркера ("P" / "E").
  final String label;

  /// Цвет для IsOpaque="1" (сплошной прямоугольник без текстуры).
  final Color? solid;

  bool get isMarker => kind == ItemKind.marker;
  bool get canDelete => !isMarker;

  String get className =>
      isMarker ? label : (node.getAttribute('ClassName') ?? '');

  double get x => _num(node.getAttribute(xKey));
  double get y => _num(node.getAttribute(yKey));
  set x(double v) => node.setAttribute(xKey, _fmt(v));
  set y(double v) => node.setAttribute(yKey, _fmt(v));

  double get w => isMarker ? 36 : _num(node.getAttribute('Width'), 100);
  double get h => isMarker ? 36 : _num(node.getAttribute('Height'), 100);
  set w(double v) => node.setAttribute('Width', _fmt(v));
  set h(double v) => node.setAttribute('Height', _fmt(v));

  /// Прямоугольник в координатах сцены (центр = X,Y, как в движке).
  Rect get rect => Rect.fromCenter(center: Offset(x, y), width: w, height: h);
}

/// Документ сцены: парсинг, список объектов, добавление.
class SceneDocument {
  SceneDocument._(this.doc);

  final XmlDocument doc;

  static SceneDocument parse(String xmlText) =>
      SceneDocument._(XmlDocument.parse(xmlText));

  XmlElement get root => doc.rootElement;

  double get width => _num(root.getAttribute('Width'), 1920);
  double get height => _num(root.getAttribute('Height'), 1080);

  /// Фон корня из атрибута Color (например "0x000000"). Null, если атрибута нет.
  Color? get rootColor => _parseColor(root.getAttribute('Color'));

  List<XmlElement> get layers =>
      root.childElements.where((e) => e.name.local == 'Layer').toList();

  /// Все редактируемые объекты в порядке отрисовки (слой за слоем).
  List<SceneItem> items() {
    final out = <SceneItem>[];
    final ls = layers;
    for (var li = 0; li < ls.length; li++) {
      final layer = ls[li];
      for (final el in layer.childElements) {
        switch (el.name.local) {
          case 'Image':
            final opaque = el.getAttribute('IsOpaque') == '1';
            out.add(SceneItem(
              kind: ItemKind.image,
              node: el,
              layer: layer,
              layerIndex: li,
              xKey: 'X',
              yKey: 'Y',
              solid: opaque ? _parseColor(el.getAttribute('Color')) : null,
            ));
          case 'SimpleEffect':
            out.add(SceneItem(
              kind: ItemKind.effect,
              node: el,
              layer: layer,
              layerIndex: li,
              xKey: 'X',
              yKey: 'Y',
            ));
          case 'ModelsViewer':
            out.add(SceneItem(
              kind: ItemKind.marker,
              node: el,
              layer: layer,
              layerIndex: li,
              xKey: 'PlayerPositionX',
              yKey: 'PlayerPositionY',
              label: 'P',
            ));
            out.add(SceneItem(
              kind: ItemKind.marker,
              node: el,
              layer: layer,
              layerIndex: li,
              xKey: 'EnemyPositionX',
              yKey: 'EnemyPositionY',
              label: 'E',
            ));
        }
      }
    }
    return out;
  }

  /// Добавляет Image в конец указанного слоя.
  XmlElement addImage({
    required XmlElement layer,
    required String className,
    required double x,
    required double y,
    required double w,
    required double h,
  }) {
    final el = XmlElement(XmlName('Image'), [
      XmlAttribute(XmlName('X'), _fmt(x)),
      XmlAttribute(XmlName('Y'), _fmt(y)),
      XmlAttribute(XmlName('ClassName'), className),
      XmlAttribute(XmlName('Width'), _fmt(w)),
      XmlAttribute(XmlName('Height'), _fmt(h)),
    ]);
    layer.children.add(el);
    return el;
  }

  String toXml() => doc.toXmlString(pretty: true, indent: '    ');
}

double _num(String? s, [double fallback = 0]) {
  if (s == null) return fallback;
  return double.tryParse(s.trim()) ?? fallback;
}

String _fmt(double v) => v.round().toString();

/// "0x1A2B3C" -> Color
Color? _parseColor(String? s) {
  if (s == null) return null;
  var t = s.trim();
  if (t.startsWith('0x') || t.startsWith('0X')) t = t.substring(2);
  final v = int.tryParse(t, radix: 16);
  if (v == null) return null;
  return Color(0xFF000000 | v);
}
