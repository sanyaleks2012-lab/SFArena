import 'package:flutter/material.dart';

import '../core/app_paths.dart';
import '../core/fs.dart';
import '../core/texture_index.dart';
import 'editor_page.dart';

/// Стартовый экран: сканирует два пути и показывает список XML и папок текстур.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _loading = true;
  FsMode _mode = FsMode.none;
  List<FsEntry> _xmls = [];
  TextureIndex? _tex;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    await _scan();
  }

  /// Сканирует оба пути. Вызывается с уже выставленным _loading = true.
  Future<void> _scan() async {
    _error = '';
    try {
      _mode = await Fs.detectMode();
      if (_mode == FsMode.none) {
        _xmls = [];
        _tex = null;
        _error = 'Нет доступа к файлам. Выдайте Shizuku или "Доступ ко всем файлам".';
      } else {
        final entries = await Fs.list(AppPaths.xmlDir);
        _xmls = entries
            .where((e) => !e.isDir && e.name.toLowerCase().endsWith('.xml'))
            .toList()
          ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        _tex = await TextureIndex.build(AppPaths.texDir);
      }
    } catch (e) {
      _error = 'Ошибка сканирования: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _askShizuku() async {
    final r = await Fs.requestShizuku();
    final msg = switch (r) {
      'granted' => 'Shizuku: доступ выдан',
      'not_running' => 'Shizuku не запущен. Откройте приложение Shizuku и запустите сервис.',
      _ => 'Доступ к Shizuku не выдан',
    };
    _snack(msg);
    if (r == 'granted') await _refresh();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _openEditor(FsEntry x) {
    final tex = _tex;
    if (tex == null) {
      _snack('Текстуры не просканированы');
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EditorPage(xmlPath: x.path, textures: tex),
      ),
    );
  }

  Future<void> _editPaths() async {
    final xmlCtrl = TextEditingController(text: AppPaths.xmlDir);
    final texCtrl = TextEditingController(text: AppPaths.texDir);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Пути сканирования'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: xmlCtrl,
              decoration: const InputDecoration(labelText: 'XML локаций'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: texCtrl,
              decoration: const InputDecoration(labelText: 'Textures/Locations'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Применить'),
          ),
        ],
      ),
    );
    if (ok == true) {
      AppPaths.xmlDir = xmlCtrl.text.trim();
      AppPaths.texDir = texCtrl.text.trim();
      await _refresh();
    }
  }

  /// Подпапка текстур, в имени которой встречается имя XML.
  String? _matchFolder(String xmlName) {
    final tex = _tex;
    if (tex == null) return null;
    final n = xmlName.toLowerCase();
    for (final f in tex.folderCounts.keys) {
      if (f != '(корень)' && n.contains(f.toLowerCase())) return f;
    }
    return null;
  }

  bool _folderLinked(String folder) {
    final f = folder.toLowerCase();
    return _xmls.any((x) => x.name.toLowerCase().contains(f));
  }

  @override
  Widget build(BuildContext context) {
    final folders = (_tex?.folderCounts.entries.toList() ?? [])
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));

    return Scaffold(
      appBar: AppBar(
        title: const Text('sfarena'),
        actions: [
          IconButton(
            tooltip: 'Пути',
            icon: const Icon(Icons.folder_open),
            onPressed: _editPaths,
          ),
          IconButton(
            tooltip: 'Обновить',
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  _accessCard(),
                  if (_error.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Card(
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(_error),
                      ),
                    ),
                  ],
                  _sectionTitle('XML локаций (${_xmls.length})'),
                  if (_xmls.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('Файлы .xml не найдены по пути:\n'
                          'XML локаций — см. кнопку "Пути"'),
                    ),
                  for (final x in _xmls) _xmlTile(x),
                  _sectionTitle('Папки текстур (${folders.length})'),
                  if (folders.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('Подпапки текстур не найдены'),
                    ),
                  for (final f in folders) _folderTile(f.key, f.value),
                ],
              ),
            ),
    );
  }

  Widget _accessCard() {
    final label = switch (_mode) {
      FsMode.shizuku => 'Доступ: Shizuku',
      FsMode.direct => 'Доступ: все файлы',
      FsMode.none => 'Доступа нет',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: _askShizuku,
                  child: const Text('Выдать Shizuku'),
                ),
                OutlinedButton(
                  onPressed: () => Fs.openAllFilesSettings(),
                  child: const Text('Все файлы'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
        child: Text(
          text,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
      );

  Widget _xmlTile(FsEntry x) {
    final match = _matchFolder(x.name);
    return Card(
      child: ListTile(
        leading: const Icon(Icons.description_outlined),
        title: Text(x.name),
        subtitle: Text(
          match == null ? 'папка текстур по имени не найдена' : 'текстуры: $match',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _openEditor(x),
      ),
    );
  }

  Widget _folderTile(String folder, int count) {
    final linked = _folderLinked(folder);
    return Card(
      child: ListTile(
        leading: const Icon(Icons.folder_outlined),
        title: Text(folder),
        subtitle: Text('картинок: $count'),
        trailing: Icon(
          linked ? Icons.link : Icons.link_off,
          color: linked ? Colors.lightGreen : null,
        ),
      ),
    );
  }
}
