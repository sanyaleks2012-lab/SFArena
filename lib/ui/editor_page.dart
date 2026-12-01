import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:xml/xml.dart';

import '../core/app_paths.dart';
import '../core/fs.dart';
import '../core/scene_model.dart';
import '../core/texture_index.dart';
import 'scene_painter.dart';
import 'texture_library.dart';

/// Редактор одной локации.
/// Палец на объекте двигает объект. Палец на пустом месте двигает вид.
/// Два пальца всегда двигают и масштабируют вид.
/// Текстуры — в библиотеке справа (свайп влево от края или кнопка в шапке).
/// Тап по текстуре сразу добавляет её в центр вида и выделяет.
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
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  late SceneDocument _scene;
  List<SceneItem> _items = [];
  SceneItem? _selected;
  int _targetLayer = 0;

  /// Скрытые слои — только состояние редактора, в XML не пишутся.
  final Set<int> _hidden = {};

  final Map<String, ui.Image> _images = {};
  final Set<String> _loading = {};
  final Set<String> _missing = {};

  final List<String> _undo = [];
  final List<String> _redo = [];

  bool _loaded = false;
  bool _busy = true;
  bool _dirty = false;
  bool _backupDone = false;
  bool _replaceNext = false;
  bool _fitted = false;
  bool _userMoved = false;
  int _nudgeStep = 1;
  String _status = 'Загрузка...';
  late final String _hint;

  Size _view = Size.zero;
  Offset _pan = Offset.zero;
  double _zoom = 1;

  // состояние жестов
  SceneItem? _dragItem;
  bool _dragPushed = false;
  bool _viewGesture = false;
  Offset _dragAccum = Offset.zero;
  double _dragOrigX = 0;
  double _dragOrigY = 0;
  double _zoomStart = 1;
  double _scaleBase = 1;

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

  /// Текстура для правки: берём уже загруженную или читаем из библиотеки.
  Future<ui.Image?> _ensureImage(TexEntry e) async {
    final key = e.name.toLowerCase();
    final cached = _images[key];
    if (cached != null) return cached;
    try {
      final img = await _decode(await Fs.readBytes(e.path));
      _images[key] = img;
      return img;
    } catch (err) {
      _snack('Не удалось открыть ${e.name}: $err');
      return null;
    }
  }

  static Future<ui.Image> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  }

  // ---------- вид и координаты ----------

  static double _clampZoom(double v) => v < 0.05 ? 0.05 : (v > 10 ? 10 : v);

  /// Вписывает корень в экран. Сбрасывает признак ручного движения вида.
  void _fitZoom() {
    if (!_loaded || _view.width <= 0 || _view.height <= 0) return;
    final zx = _view.width / _scene.width;
    final zy = _view.height / _scene.height;
    _zoom = _clampZoom((zx < zy ? zx : zy) * 0.92);
    _pan = Offset.zero;
    _userMoved = false;
  }

  /// Экранные координаты -> координаты сцены (центр корня = 0,0).
  Offset _toScene(Offset screen) => Offset(
        (screen.dx - _view.width / 2 - _pan.dx) / _zoom,
        (screen.dy - _view.height / 2 - _pan.dy) / _zoom,
      );

  /// Центр видимой области в координатах сцены.
  Offset _viewCentreScene() => Offset(-_pan.dx / _zoom, -_pan.dy / _zoom);

  /// Попадание по объекту. Скрытые слои не выбираются.
  SceneItem? _hitTest(Offset screen) {
    final p = _toScene(screen);
    for (var i = _items.length - 1; i >= 0; i--) {
      final it = _items[i];
      if (_hidden.contains(it.layerIndex)) continue;
      if (it.rect.contains(p)) return it;
    }
    return null;
  }

  // ---------- жесты ----------

  void _onScaleStart(ScaleStartDetails d) {
    final hit = d.pointerCount == 1 ? _hitTest(d.localFocalPoint) : null;
    _dragItem = hit;
    _dragPushed = false;
    _viewGesture = hit == null;
    _dragAccum = Offset.zero;
    if (hit != null) {
      _dragOrigX = hit.x;
      _dragOrigY = hit.y;
      _selected = hit;
    }
    _zoomStart = _zoom;
    _scaleBase = 1;
    setState(() {});
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    // Второй палец во время перетаскивания переводит жест в движение вида.
    if (d.pointerCount >= 2 && !_viewGesture) {
      _viewGesture = true;
      _dragItem = null;
      _zoomStart = _zoom;
      _scaleBase = d.scale;
    }

    if (_viewGesture) {
      _userMoved = true;
      _pan += d.focalPointDelta;
      _zoom = _clampZoom(_zoomStart * d.scale / _scaleBase);
    } else {
      final item = _dragItem;
      if (item == null) return;
      if (!_dragPushed) {
        _pushUndo();
        _dragPushed = true;
      }
      _dragAccum += d.focalPointDelta / _zoom;
      item.x = _dragOrigX + _dragAccum.dx;
      item.y = _dragOrigY + _dragAccum.dy;
      _dirty = true;
    }
    setState(() {});
  }

  void _onScaleEnd(ScaleEndDetails d) {
    _dragItem = null;
    _viewGesture = false;
    setState(() {});
  }

  void _onTap(Offset p) {
    setState(() => _selected = _hitTest(p));
  }

  // ---------- история правок ----------

  /// Запоминает текущее состояние перед правкой. Новая правка отменяет "вернуть".
  void _pushUndo() {
    _undo.add(_scene.toXml());
    if (_undo.length > 50) _undo.removeAt(0);
    _redo.clear();
  }

  void _doUndo() {
    if (_undo.isEmpty) return;
    _redo.add(_scene.toXml());
    _restore(_undo.removeLast());
  }

  void _doRedo() {
    if (_redo.isEmpty) return;
    _undo.add(_scene.toXml());
    _restore(_redo.removeLast());
  }

  void _restore(String xml) {
    _scene = SceneDocument.parse(xml);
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

  // ---------- сдвиг стрелками ----------

  void _cycleStep() {
    setState(() {
      _nudgeStep = _nudgeStep == 1 ? 5 : (_nudgeStep == 5 ? 10 : 1);
    });
  }

  /// [first] — первый шаг нажатия: только он пишется в историю отмен.
  void _nudge(int dx, int dy, bool first) {
    final s = _selected;
    if (s == null || _busy) return;
    if (first) _pushUndo();
    s.x = s.x + dx * _nudgeStep;
    s.y = s.y + dy * _nudgeStep;
    _dirty = true;
    setState(() {});
  }

  // ---------- текстуры и объекты ----------

  void _openLibrary() {
    setState(() => _replaceNext = false);
    _scaffoldKey.currentState?.openEndDrawer();
  }

  /// Открывает библиотеку, чтобы выбрать текстуру для выделенного объекта.
  void _startReplace() {
    final s = _selected;
    if (s == null || s.isMarker) return;
    if (s.solid != null) {
      _snack('У сплошного объекта нет текстуры');
      return;
    }
    setState(() => _replaceNext = true);
    _scaffoldKey.currentState?.openEndDrawer();
  }

  /// Тап по текстуре в библиотеке: либо заменяем выделенный объект, либо добавляем новый.
  Future<void> _onLibraryPick(TexEntry e) async {
    final replace = _replaceNext;
    _replaceNext = false;
    _scaffoldKey.currentState?.closeEndDrawer();
    if (replace) {
      await _replaceSelected(e);
    } else {
      await _addTexture(e);
    }
  }

  /// Добавляет картинку в центр видимой области, в выбранный слой, и сразу выделяет её.
  Future<void> _addTexture(TexEntry e) async {
    if (!_loaded) return;
    final img = await _ensureImage(e);
    if (img == null || !mounted) return;

    final layers = _scene.layers;
    if (layers.isEmpty) {
      _snack('В XML нет слоёв');
      return;
    }
    final li = _targetLayer < layers.length ? _targetLayer : 0;
    _hidden.remove(li);

    final c = _viewCentreScene();
    _pushUndo();
    final el = _scene.addImage(
      layer: layers[li],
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

  /// Меняет текстуру выделенного объекта. Ширина сохраняется, высота — по пропорции картинки.
  Future<void> _replaceSelected(TexEntry e) async {
    final s = _selected;
    if (s == null || s.isMarker) return;
    final img = await _ensureImage(e);
    if (img == null || !mounted) return;

    _pushUndo();
    s.node.setAttribute('ClassName', e.name);
    s.h = (s.w * img.height / img.width).roundToDouble();
    _dirty = true;
    _reloadItems();
    setState(() {});
  }

  /// Удаление с возможностью отмены через снэкбар (без лишнего окна подтверждения).
  void _deleteSelected() {
    final s = _selected;
    if (s == null || !s.canDelete) return;
    _pushUndo();
    s.node.remove();
    _selected = null;
    _dirty = true;
    _reloadItems();
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Удалено: ${s.className}'),
          action: SnackBarAction(label: 'Отменить', onPressed: _doUndo),
        ),
      );
  }

  // ---------- слои ----------

  Future<void> _openLayers() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final layers = _scene.layers;
          final theme = Theme.of(ctx);
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 8),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text('Слои', style: theme.textTheme.titleMedium),
                ),
                for (var i = 0; i < layers.length; i++)
                  ListTile(
                    leading: Icon(
                      i == _targetLayer
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text('Слой $i'),
                    subtitle: Text(
                      'Type ${layers[i].getAttribute('Type') ?? '?'} · '
                      'Factor ${layers[i].getAttribute('Factor') ?? '?'} · '
                      'объектов: ${_items.where((x) => x.layerIndex == i).length}',
                    ),
                    onTap: () {
                      setState(() => _targetLayer = i);
                      setSheet(() {});
                    },
                    trailing: Switch(
                      value: !_hidden.contains(i),
                      onChanged: (v) {
                        setState(() {
                          if (v) {
                            _hidden.remove(i);
                          } else {
                            _hidden.add(i);
                            if (_selected?.layerIndex == i) _selected = null;
                          }
                        });
                        setSheet(() {});
                      },
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    'Нажмите на слой, чтобы новые текстуры попадали в него. '
                    'Переключатель прячет слой на холсте; в файл это не пишется.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (mounted) setState(() {});
  }

  // ---------- сохранение и выход ----------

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

  Future<void> _onPopInvoked(bool didPop, Object? result) async {
    if (didPop) return;
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Несохранённые изменения'),
        content: const Text('Выйти без сохранения? Правки будут потеряны.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Остаться'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) {
      _dirty = false;
      Navigator.of(context).pop();
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ---------- интерфейс ----------

  @override
  Widget build(BuildContext context) {
    final s = _selected;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: _onPopInvoked,
      child: Scaffold(
        key: _scaffoldKey,
        appBar: AppBar(
          title: Text(
            Fs.fileName(widget.xmlPath) + (_dirty ? ' *' : ''),
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Отменить',
              icon: const Icon(Icons.undo),
              onPressed: _undo.isEmpty ? null : _doUndo,
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Вернуть',
              icon: const Icon(Icons.redo),
              onPressed: _redo.isEmpty ? null : _doRedo,
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Текстуры',
              icon: const Icon(Icons.photo_library_outlined),
              onPressed: _loaded ? _openLibrary : null,
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Слои',
              icon: const Icon(Icons.layers_outlined),
              onPressed: _loaded ? _openLayers : null,
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Сохранить',
              icon: const Icon(Icons.save_outlined),
              onPressed: (_dirty && !_busy) ? _save : null,
            ),
            PopupMenuButton<String>(
              tooltip: 'Ещё',
              onSelected: (v) {
                if (v == 'fit') setState(_fitZoom);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'fit', child: Text('Вписать в экран')),
              ],
            ),
          ],
        ),
        endDrawer: _loaded ? _libraryDrawer() : null,
        body: Column(
          children: [
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: _canvas()),
                  if (s != null)
                    Positioned.fill(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: _dpad(),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8 + bottomPad,
                    child: s != null ? _inspector(s) : _statusBar(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _libraryDrawer() {
    final w = MediaQuery.sizeOf(context).width;
    final sel = _selected;
    return Drawer(
      width: w < 420 ? w * 0.9 : 380,
      child: TextureLibrary(
        index: widget.textures,
        title: _replaceNext ? 'Заменить текстуру' : 'Текстуры',
        mainRoot: AppPaths.texDir,
        current: (sel == null || sel.isMarker) ? null : sel.className,
        onPick: _onLibraryPick,
      ),
    );
  }

  Widget _canvas() {
    if (!_loaded) return const SizedBox.expand();
    return LayoutBuilder(
      builder: (context, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        final changed = size != _view;
        _view = size;
        // Подгоняем вид при первом показе и при смене размера, пока пользователь не трогал вид.
        if (size.width > 0 &&
            size.height > 0 &&
            (!_fitted || (changed && !_userMoved))) {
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
                rootColor: _scene.rootColor ?? const Color(0xFF1A1D26),
                hiddenLayers: _hidden,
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

  /// Строка состояния, когда ничего не выбрано.
  Widget _statusBar() {
    final scheme = Theme.of(context).colorScheme;
    final text = _loaded
        ? '$_status · слой для новых: $_targetLayer'
        : _status;
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 4,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }

  /// Карточка выделенного объекта: название, координаты, действия.
  Widget _inspector(SceneItem s) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 6,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _titleOf(s),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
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
            Row(
              children: [
                if (!s.isMarker)
                  TextButton.icon(
                    onPressed: _startReplace,
                    icon: const Icon(Icons.swap_horiz, size: 18),
                    label: const Text('Заменить'),
                  ),
                const Spacer(),
                if (s.canDelete)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Удалить',
                    icon: const Icon(
                      Icons.delete_outline,
                      color: Colors.redAccent,
                    ),
                    onPressed: _deleteSelected,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _titleOf(SceneItem s) {
    if (s.isMarker) {
      return 'Маркер ${s.label} · ${s.label == 'P' ? 'игрок' : 'враг'}';
    }
    final kind = s.kind == ItemKind.effect ? 'эффект' : 'картинка';
    return '${s.className} · $kind';
  }

  Widget _numField(
    SceneItem s,
    String label,
    double value,
    void Function(double) apply,
  ) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: TextFormField(
          key: ValueKey(
            '${identityHashCode(s.node)}|${s.xKey}|$label|${value.round()}',
          ),
          initialValue: value.round().toString(),
          textAlign: TextAlign.center,
          keyboardType: const TextInputType.numberWithOptions(signed: true),
          decoration: InputDecoration(
            labelText: label,
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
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

  /// Крестовина сдвига выделенного объекта. Удержание повторяет шаг.
  Widget _dpad() {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh.withValues(alpha: 0.9),
      elevation: 4,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _NudgeButton(
              icon: Icons.keyboard_arrow_up,
              onStep: (first) => _nudge(0, -1, first),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _NudgeButton(
                  icon: Icons.keyboard_arrow_left,
                  onStep: (first) => _nudge(-1, 0, first),
                ),
                Tooltip(
                  message: 'Шаг, пикселей. Нажмите, чтобы сменить',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: _cycleStep,
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: Text(
                          '$_nudgeStep',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _NudgeButton(
                  icon: Icons.keyboard_arrow_right,
                  onStep: (first) => _nudge(1, 0, first),
                ),
              ],
            ),
            _NudgeButton(
              icon: Icons.keyboard_arrow_down,
              onStep: (first) => _nudge(0, 1, first),
            ),
          ],
        ),
      ),
    );
  }
}

/// Кнопка сдвига: одно касание — один шаг, удержание — повтор.
class _NudgeButton extends StatefulWidget {
  const _NudgeButton({required this.icon, required this.onStep});

  final IconData icon;

  /// first == true только на первом шаге одного касания (одна запись в историю).
  final void Function(bool first) onStep;

  @override
  State<_NudgeButton> createState() => _NudgeButtonState();
}

class _NudgeButtonState extends State<_NudgeButton> {
  Timer? _delay;
  Timer? _repeat;

  void _down() {
    _up();
    widget.onStep(true);
    _delay = Timer(const Duration(milliseconds: 350), () {
      _repeat = Timer.periodic(
        const Duration(milliseconds: 80),
        (_) => widget.onStep(false),
      );
    });
  }

  void _up() {
    _delay?.cancel();
    _repeat?.cancel();
    _delay = null;
    _repeat = null;
  }

  @override
  void dispose() {
    _up();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _down(),
      onPointerUp: (_) => _up(),
      onPointerCancel: (_) => _up(),
      child: SizedBox(
        width: 44,
        height: 44,
        child: Icon(widget.icon),
      ),
    );
  }
}
