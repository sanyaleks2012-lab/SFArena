import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/fs.dart';
import '../core/texture_index.dart';

/// Кэш миниатюр. Картинка читается и уменьшается только когда плитка появилась на экране.
/// Одновременно работают не больше трёх загрузок: Shizuku читает файлы через shell.
class ThumbCache {
  ThumbCache._();

  static const _maxParallel = 3;
  static const _thumbWidth = 160;

  static final Map<String, Future<ui.Image?>> _cache = {};
  static final List<void Function()> _queue = [];
  static int _running = 0;

  static Future<ui.Image?> get(String path) {
    return _cache.putIfAbsent(path, () => _limited(() => _load(path)));
  }

  static Future<ui.Image?> _load(String path) async {
    try {
      final bytes = await Fs.readBytes(path);
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: _thumbWidth,
      );
      final frame = await codec.getNextFrame();
      return frame.image;
    } catch (_) {
      return null;
    }
  }

  static Future<ui.Image?> _limited(Future<ui.Image?> Function() task) {
    final done = Completer<ui.Image?>();
    void run() {
      _running++;
      task().then((v) => done.complete(v)).whenComplete(() {
        _running--;
        if (_queue.isNotEmpty) _queue.removeAt(0)();
      });
    }

    if (_running < _maxParallel) {
      run();
    } else {
      _queue.add(run);
    }
    return done.future;
  }
}

/// Библиотека текстур: поиск, фильтр по папкам, сетка миниатюр.
/// Тап по плитке сразу вызывает [onPick]. [current] подсвечивает текстуру выбранного объекта.
class TextureLibrary extends StatefulWidget {
  const TextureLibrary({
    super.key,
    required this.index,
    required this.title,
    required this.mainRoot,
    required this.onPick,
    this.current,
  });

  final TextureIndex index;
  final String title;

  /// Основная папка текстур. Папки из других корней помечаются как "доп".
  final String mainRoot;
  final String? current;
  final ValueChanged<TexEntry> onPick;

  @override
  State<TextureLibrary> createState() => _TextureLibraryState();
}

class _TextureLibraryState extends State<TextureLibrary> {
  final TextEditingController _ctrl = TextEditingController();
  String _query = '';
  TexFolder? _folder;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  bool _isSelectedFolder(TexFolder f) {
    final cur = _folder;
    return cur != null && cur.name == f.name && cur.root == f.root;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _query.trim().toLowerCase();
    final cur = widget.current?.toLowerCase();
    final folder = _folder;

    final list = widget.index.entries.where((e) {
      if (folder != null &&
          (e.folder != folder.name || e.root != folder.root)) {
        return false;
      }
      return q.isEmpty || e.name.toLowerCase().contains(q);
    }).toList();

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(widget.title, style: theme.textTheme.titleMedium),
                ),
                Text('${list.length}', style: theme.textTheme.labelMedium),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              controller: _ctrl,
              decoration: InputDecoration(
                hintText: 'Поиск по имени',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _ctrl.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text('Все · ${widget.index.entries.length}'),
                    selected: folder == null,
                    onSelected: (_) => setState(() => _folder = null),
                  ),
                ),
                for (final f in widget.index.folders)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(
                        '${f.root != widget.mainRoot ? 'доп · ' : ''}'
                        '${f.name} · ${f.count}',
                      ),
                      selected: _isSelectedFolder(f),
                      onSelected: (_) => setState(() => _folder = f),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: list.isEmpty
                ? const Center(child: Text('Ничего не найдено'))
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 110,
                      mainAxisSpacing: 6,
                      crossAxisSpacing: 6,
                      childAspectRatio: 0.85,
                    ),
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final e = list[i];
                      return _TextureTile(
                        key: ValueKey(e.path),
                        entry: e,
                        selected: cur != null && e.name.toLowerCase() == cur,
                        onTap: () => widget.onPick(e),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _TextureTile extends StatelessWidget {
  const _TextureTile({
    super.key,
    required this.entry,
    required this.selected,
    required this.onTap,
  });

  final TexEntry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.primaryContainer : scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? scheme.primary : Colors.transparent,
              width: 2,
            ),
          ),
          child: Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: _Thumb(path: entry.path),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                child: Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Миниатюра из кэша. Пока грузится — индикатор, при ошибке — значок.
class _Thumb extends StatefulWidget {
  const _Thumb({required this.path});

  final String path;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  ui.Image? _img;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _Thumb old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      _img = null;
      _failed = false;
      _load();
    }
  }

  void _load() {
    final path = widget.path;
    ThumbCache.get(path).then((img) {
      if (!mounted || path != widget.path) return;
      setState(() {
        _img = img;
        _failed = img == null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final img = _img;
    if (img != null) {
      return RawImage(image: img, fit: BoxFit.contain);
    }
    if (_failed) {
      return const Center(child: Icon(Icons.broken_image_outlined, size: 20));
    }
    return const Center(
      child: SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }
}
