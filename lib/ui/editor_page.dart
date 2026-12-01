import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:xml/xml.dart';

import '../core/fs.dart';
import '../core/scene_model.dart';
import '../core/texture_index.dart';
import 'scene_painter.dart';

/// Графический редактор одного XML локации.
/// Режим "объекты": один палец двигает объект под пальцем.
/// Режим "вид": один палец двигает камеру. Два пальца всегда двигают и масштабируют вид.
class EditorPage extends StatefulWidget {
  const EditorPage({
    super.key,
    required this.xmlPath,
    required this.textures,
    this.hint = '',
  });

  final String xmlPath;
  final TextureIndex textures;

  /// Относительный путь XML (с подпапкой) — помогает выбрать папку текстур.
  final String hint;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  late SceneDocument _scene;
  List<SceneItem> _items = [];
  SceneItem? _selected;
  int _targetLayer = 0;

  final Map<String, ui.Image> _images = {};
  final Set<String> _loading = {};
  final Set<String> _missing = {};

  final List<String> _undo = [];
  bool _loaded = false;
  bool _busy = true;
  bool _dirty = false;
  bool _backupDone = false;
  bool _objectMode = true;
  String _status = 'Загрузка...';
  late final String _hint;

  Size _view = Size.zero;
  bool _fitted = false;
  Offset _pan = Offset.zero;
  double _zoom = 1;

  // состояние жестов
  SceneItem? _dragItem;
  bool _dragPushed = false;
  Offset _dragAccum = Offset.zero;
  double _dragOrigX = 0;
  double _dragOrigY = 0;
  double _zoomStart = 1;

  @override
  void initState() {
    super.initState();
    _hint = widget.hint.isNotEmpty
        ? widget.hint
        : Fs.baseNoExt(widget.xmlPath);
    _load();
  }

  @override
  void dispose() {
    for (final img in _images.values) {
      img.dispose();
    }
    super.dispose();
  }

  // ---------- загрузка ----------

  Future<void> _load() async {
    try {
      final text = await Fs.readText(widget.xmlPath);
      _scene = SceneDocument.parse(text);
      _loaded = true;
      _reloadItems();
      _status = 'Объектов: ${_items.length} · слоёв: ${_scene.layers.length}';
    } catch (e) {
      _status = 'Ошибка чтения: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Пересобирает список объектов из XML и подгружает недостающие текстуры.
  void _reloadItems() {
    _items = _scene.items();
    if (_targetLayer >= _scene.layers.length) _targetLayer = 0;
    final prev = _selected;
    _selected = prev == null ? null : _findSame(prev);
    _ensureImages();
  }

  SceneItem? _findSame(SceneItem s) {
    for (final i in _items) {
      if (i.node == s.node && i.xKey == s.xKey) return i;
    }
    return null;
  }

  SceneItem? _findByNode(XmlElement node) {
    for (final i in _items) {
      if (i.node == node) return i;
    }
    return null;
  }

  void _ensureImages() {
    for (final it in _items) {
      if (it.isMarker || it.solid != null) continue;
      final key = it.className.toLowerCase();
      if (key.isEmpty) continue;
      if (_images.containsKey(key) ||
          _loading.contains(key) ||
          _missing.contains(key)) {
        continue;
      }
      _loadTexture(it.className);
    }
  }

  Future<void> _loadTexture(String className) async {
    final key = className.toLowerCase();
    final entry = widget.textures.find(className, hint: _hint) ??
        widget.textures.find('${className}_1', hint: _hint);
    if (entry == null) {
      _missing.add(key);
      return;
    }
    _loading.add(key);
    try {
      _images[key] = await _decode(await Fs.readBytes(entry.path));
    } catch (_) {
      _missing.add(key);
    }
    _loading.remove(key);
    if (mounted) setState(() {});
  }

  static Future<ui.Image> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  }

  // ---------- вид и координаты ----------

  static double _clampZoom(double v) => v < 0.05 ? 0.05 : (v > 10 ? 10 : v);

  void _fitZoom() {
    if (!_loaded || _view.width <= 0 || _view.height <= 0) return;
    final zx = _view.width / _scene.width;
    final zy = _view.height / _scene.height;
    _zoom = _clampZoom((zx < zy ? zx : zy) * 0.92);
    _pan = Offset.zero;
  }

  /// Экранные координаты -> координаты сцены (центр корня = 0,0).
  Offset _toScene(Offset screen) => Offset(
        (screen.dx - _view.width / 2 - _pan.dx) / _zoom,
        (screen.dy - _view.height / 2 - _pan.dy) / _zoom,
      );

  SceneItem? _hitTest(Offset screen) {
    final p = _toScene(screen);
    for (var i = _items.length - 1; i >= 0; i--) {
      if (_items[i].rect.contains(p)) return _items[i];
    }
    return null;
  }

  // ---------- жесты ----------

  void _onScaleStart(ScaleStartDetails d) {
    final hit = _hitTest(d.localFocalPoint);
    if (_objectMode && hit != null && d.pointerCount == 1) {
      _dragItem = hit;
      _dragPushed = false;
      _dragAccum = Offset.zero;
      _dragOrigX = hit.x;
      _dragOrigY = hit.y;
      _selected = hit;
    } else {
      _dragItem = null;
      _zoomStart = _zoom;
    }
    setState(() {});
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    final item = _dragItem;
    if (item != null) {
      if (d.pointerCount != 1) return;
      if (!_dragPushed) {
        _pushUndo();
        _dragPushed = true;
      }
      _dragAccum += d.focalPointDelta / _zoom;
      item.x = _dragOrigX + _dragAccum.dx;
      item.y = _dragOrigY + _dragAccum.dy;
      _dirty = true;
    } else {
      _pan += d.focalPointDelta;
      _zoom = _clampZoom(_zoomStart * d.scale);
    }
    setState(() {});
  }

  void _onScaleEnd(ScaleEndDetails d) {
    _dragItem = null;
    setState(() {});
  }

  void _onTap(Offset p) {
    setState(() => _selected = _hitTest(p));
  }

  // ---------- правки ----------

  void _pushUndo() {
    _undo.add(_scene.toXml());
    if (_undo.length > 50) _undo.removeAt(0);
  }

  void _doUndo() {
    if (_undo.isEmpty) return;
    _scene = SceneDocument.parse(_undo.removeLast());
    _selected = null;
    _reloadItems();
    _dirty = true;
    setState(() {});
  }

  /// Одна правка с записью в историю отмен.
  void _edit(VoidCallback change) {
    _pushUndo();
    change();
    _dirty = true;
    setState(() {});
  }

  Future<void> _deleteSelected() async {
    final s = _selected;
    if (s == null || !s.canDelete) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить объект?'),
        content: Text(s.className),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _pushUndo();
    s.node.remove();
    _selected = null;
    _dirty = true;
    _reloadItems();
    setState(() {});
  }

  Future<void> _openTexturePicker() async {
    if (!_loaded) return;
    final e = await showModalBottomSheet<TexEntry>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _TexturePicker(index: widget.textures),
    );
    if (e != null) await _addTexture(e);
  }

  /// Добавляет картинку в центр видимой области, в выбранный слой.
  Future<void> _addTexture(TexEntry e) async {
    final key = e.name.toLowerCase();
    if (!_images.containsKey(key)) {
      try {
        _images[key] = await _decode(await Fs.readBytes(e.path));
      } catch (err) {
        _snack('Не удалось открыть ${e.name}: $err');
        return;
      }
    }
    final img = _images[key]!;
    final layers = _scene.layers;
    if (layers.isEmpty) {
      _snack('В XML нет слоёв');
      return;
    }
    final c = Offset(-_pan.dx / _zoom, -_pan.dy / _zoom);

    _pushUndo();
    final el = _scene.addImage(
      layer: layers[_targetLayer < layers.length ? _targetLayer : 0],
      className: e.name,
      x: c.dx.roundToDouble(),
      y: c.dy.roundToDouble(),
      w: img.width.toDouble(),
      h: img.height.toDouble(),
    );
    _dirty = true;
    _reloadItems();
    _selected = _findByNode(el);
    setState(() {});
  }

  // ---------- сохранение ----------

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      if (!_backupDone) {
        final original = await Fs.readText(widget.xmlPath);
        await Fs.writeText('${widget.xmlPath}.bak', original);
        _backupDone = true;
      }
      await Fs.writeText(widget.xmlPath, _scene.toXml());
      _dirty = false;
      _status = 'Сохранено. Копия оригинала: ${Fs.fileName(widget.xmlPath)}.bak';
    } catch (e) {
      _status = 'Ошибка сохранения: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ---------- интерфейс ----------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          Fs.fileName(widget.xmlPath) + (_dirty ? ' *' : ''),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: _objectMode ? 'Сейчас: объекты' : 'Сейчас: вид',
            icon: Icon(_objectMode ? Icons.open_with : Icons.pan_tool_outlined),
            onPressed: () => setState(() => _objectMode = !_objectMode),
          ),
          IconButton(
            tooltip: 'Вписать в экран',
            icon: const Icon(Icons.fit_screen),
            onPressed: _loaded ? () => setState(_fitZoom) : null,
          ),
          IconButton(
            tooltip: 'Отменить',
            icon: const Icon(Icons.undo),
            onPressed: _undo.isEmpty ? null : _doUndo,
          ),
          IconButton(
            tooltip: 'Сохранить',
            icon: const Icon(Icons.save),
            onPressed: (_dirty && !_busy) ? _save : null,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: _canvas()),
          _bottomPanel(),
        ],
      ),
    );
  }

  Widget _canvas() {
    if (!_loaded) return const SizedBox.expand();
    return LayoutBuilder(
      builder: (context, c) {
        _view = Size(c.maxWidth, c.maxHeight);
        if (!_fitted && _view.width > 0 && _view.height > 0) {
          _fitted = true;
          _fitZoom();
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _onTap(d.localPosition),
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          child: ClipRect(
            child: CustomPaint(
              size: Size.infinite,
              painter: ScenePainter(
                items: _items,
                images: _images,
                rootW: _scene.width,
                rootH: _scene.height,
                pan: _pan,
                zoom: _zoom,
                selected: _selected,
              ),
            ),
          ),
        );
      },
    );
  }

  /// Нижняя панель: выбранный объект (если есть), выбор слоя, добавление.
  /// SafeArea поднимает её над системной навигацией.
  Widget _bottomPanel() {
    final s = _selected;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (s != null) ..._selectionRows(s),
              Row(
                children: [
                  Expanded(child: _layerDropdown()),
                  IconButton.filledTonal(
                    tooltip: 'Добавить текстуру',
                    onPressed: _loaded ? _openTexturePicker : null,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                  ),
                ],
              ),
              if (_status.isNotEmpty)
                Text(
                  _status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _selectionRows(SceneItem s) {
    final title = s.isMarker
        ? 'Маркер ${s.label} (${s.label == 'P' ? 'игрок' : 'враг'})'
        : s.className;
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (s.canDelete)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Удалить',
              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
              onPressed: _deleteSelected,
            ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Снять выделение',
            icon: const Icon(Icons.close),
            onPressed: () => setState(() => _selected = null),
          ),
        ],
      ),
      Row(
        children: [
          _numField(s, 'X', s.x, (v) => s.x = v),
          _numField(s, 'Y', s.y, (v) => s.y = v),
          if (!s.isMarker) ...[
            _numField(s, 'W', s.w, (v) => s.w = v),
            _numField(s, 'H', s.h, (v) => s.h = v),
          ],
        ],
      ),
    ];
  }

  Widget _numField(
    SceneItem s,
    String label,
    double value,
    void Function(double) apply,
  ) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
        child: TextFormField(
          key: ValueKey('${identityHashCode(s.node)}|${s.xKey}|$label|${value.round()}'),
          initialValue: value.round().toString(),
          textAlign: TextAlign.center,
          keyboardType: const TextInputType.numberWithOptions(signed: true),
          decoration: InputDecoration(
            labelText: label,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            border: const OutlineInputBorder(),
          ),
          onFieldSubmitted: (t) {
            final n = double.tryParse(t.trim());
            if (n == null) return;
            _edit(() => apply(n));
          },
        ),
      ),
    );
  }

  Widget _layerDropdown() {
    final layers = _loaded ? _scene.layers : <XmlElement>[];
    if (layers.isEmpty) return const Text('слоёв нет');
    return DropdownButton<int>(
      isExpanded: true,
      isDense: true,
      value: _targetLayer < layers.length ? _targetLayer : 0,
      items: [
        for (var i = 0; i < layers.length; i++)
          DropdownMenuItem(
            value: i,
            child: Text(
              'Слой $i · T${layers[i].getAttribute('Type') ?? '?'}'
              ' · F${layers[i].getAttribute('Factor') ?? '?'}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (v) => setState(() => _targetLayer = v ?? 0),
    );
  }
}

/// Нижний лист выбора текстуры с поиском.
class _TexturePicker extends StatefulWidget {
  const _TexturePicker({required this.index});

  final TextureIndex index;

  @override
  State<_TexturePicker> createState() => _TexturePickerState();
}

class _TexturePickerState extends State<_TexturePicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.toLowerCase();
    final list = widget.index.entries.where((e) {
      if (q.isEmpty) return true;
      return e.name.toLowerCase().contains(q) || e.folder.toLowerCase().contains(q);
    }).toList();

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                decoration: const InputDecoration(
                  hintText: 'Поиск текстуры',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).padding.bottom,
                ),
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final e = list[i];
                  return ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    title: Text(e.name),
                    subtitle: Text(e.folder),
                    onTap: () => Navigator.pop(context, e),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
