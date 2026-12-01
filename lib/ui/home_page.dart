import 'package:flutter/material.dart';

import '../core/app_paths.dart';
import '../core/fs.dart';
import '../core/shizuku_permission.dart';
import '../core/texture_index.dart';
import '../core/xml_index.dart';
import 'editor_page.dart';

/// Стартовый экран: доступ к Shizuku, список XML (с подпапками) и папок текстур.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final ShizukuPermissionHandler _perm = ShizukuPermissionHandler.instance;

  bool _loading = true;
  FsMode _mode = FsMode.none;
  List<XmlFile> _xmls = [];
  TextureIndex? _tex;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _perm.addListener(_onPermChanged);
    _perm.init();
    _scan();
  }

  @override
  void dispose() {
    _perm.removeListener(_onPermChanged);
    super.dispose();
  }

  /// Как только Shizuku выдал доступ, пересканируем пути.
  void _onPermChanged() {
    if (_perm.granted && _mode != FsMode.shizuku) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    await _scan();
  }

  Future<void> _scan() async {
    _error = '';
    try {
      _mode = await Fs.detectMode();
      if (_mode == FsMode.none) {
        _xmls = [];
        _tex = null;
        _error = 'Нет доступа к файлам. Выдайте разрешение Shizuku '
            'или включите "Доступ ко всем файлам".';
      } else {
        _xmls = await scanXmlFiles(AppPaths.xmlDir);
        _tex = await TextureIndex.build(AppPaths.texDir);
      }
    } catch (e) {
      _error = 'Ошибка сканирования: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _askShizuku() async {
    final ok = await _perm.request();
    _snack(ok
        ? 'Shizuku: разрешение выдано'
        : 'Разрешение не выдано. Проверьте окно Shizuku.');
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _openEditor(XmlFile x) {
    final tex = _tex;
    if (tex == null) {
      _snack('Текстуры не просканированы');
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EditorPage(
          xmlPath: x.path,
          textures: tex,
          hint: x.relative,
        ),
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

  /// Папка текстур, чьё имя встречается в пути XML (с подпапками).
  String? _matchFolder(XmlFile x) {
    final tex = _tex;
    if (tex == null) return null;
    final rel = x.relative.toLowerCase();
    for (final f in tex.folderCounts.keys) {
      if (f != '(корень)' && rel.contains(f.toLowerCase())) return f;
    }
    return null;
  }

  bool _folderLinked(String folder) {
    final f = folder.toLowerCase();
    return _xmls.any((x) => x.relative.toLowerCase().contains(f));
  }

  @override
  Widget build(BuildContext context) {
    final folders = (_tex?.folderCounts.entries.toList() ?? [])
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));

    // Группировка по подпапкам, порядок сохраняется (сортировка уже сделана при сканировании).
    final groups = <String, List<XmlFile>>{};
    for (final x in _xmls) {
      groups.putIfAbsent(x.folder, () => []).add(x);
    }

    // Отступ снизу, чтобы список не уходил под системную навигацию.
    final bottomInset = MediaQuery.of(context).padding.bottom;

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
                padding: EdgeInsets.fromLTRB(12, 6, 12, 16 + bottomInset),
                children: [
                  _accessCard(),
                  if (_error.isNotEmpty) _errorCard(_error),
                  _sectionTitle('XML локаций (${_xmls.length})'),
                  if (_xmls.isEmpty)
                    _hint('Файлы .xml не найдены. Проверьте путь через кнопку "Пути".'),
                  for (final e in groups.entries)
                    _xmlGroup(
                      e.key,
                      e.value,
                      initiallyOpen: _xmls.length <= 12,
                    ),
                  _sectionTitle('Папки текстур (${folders.length})'),
                  if (folders.isEmpty) _hint('Подпапки текстур не найдены'),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final f in folders) _folderChip(f.key, f.value),
                    ],
                  ),
                ],
              ),
            ),
    );
  }

  String _shizukuText(ShizukuState s) => switch (s) {
        ShizukuState.checking => 'Shizuku: проверка...',
        ShizukuState.notRunning => 'Shizuku не запущен или не установлен',
        ShizukuState.noPermission => 'Shizuku запущен, разрешение не выдано',
        ShizukuState.denied => 'Отказано. Нажмите "Выдать Shizuku" ещё раз',
        ShizukuState.granted => 'Shizuku: разрешение выдано',
      };

  Widget _accessCard() {
    return ListenableBuilder(
      listenable: _perm,
      builder: (context, _) {
        final ok = _perm.granted;
        final modeText = switch (_mode) {
          FsMode.shizuku => 'Файлы через Shizuku',
          FsMode.direct => 'Файлы через доступ ко всем файлам',
          FsMode.none => 'Доступа к файлам нет',
        };
        return Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      ok ? Icons.check_circle : Icons.info_outline,
                      size: 18,
                      color: ok ? Colors.lightGreen : Colors.orangeAccent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_shizukuText(_perm.state))),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 26),
                  child: Text(modeText, style: const TextStyle(fontSize: 12)),
                ),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: _askShizuku,
                      child: const Text('Выдать Shizuku'),
                    ),
                    TextButton(
                      onPressed: () => _perm.openShizuku(),
                      child: const Text('Открыть Shizuku'),
                    ),
                    TextButton(
                      onPressed: () => Fs.openAllFilesSettings(),
                      child: const Text('Все файлы'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _errorCard(String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Card(
          color: Theme.of(context).colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Text(text, style: const TextStyle(fontSize: 13)),
          ),
        ),
      );

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.all(6),
        child: Text(text, style: const TextStyle(fontSize: 13)),
      );

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
        child: Text(
          text,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
      );

  /// Файлы из корня — одной карточкой. Подпапки — раскрывающимися блоками.
  Widget _xmlGroup(String folder, List<XmlFile> files,
      {required bool initiallyOpen}) {
    if (folder.isEmpty) {
      return Card(
        margin: const EdgeInsets.only(bottom: 4),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [for (final x in files) _xmlTile(x)]),
      );
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 4),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: initiallyOpen,
        dense: true,
        visualDensity: VisualDensity.compact,
        leading: const Icon(Icons.folder_outlined, size: 20),
        title: Text(folder, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text('xml: ${files.length}'),
        children: [for (final x in files) _xmlTile(x)],
      ),
    );
  }

  Widget _xmlTile(XmlFile x) {
    final match = _matchFolder(x);
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      leading: const Icon(Icons.description_outlined, size: 20),
      title: Text(x.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        match == null ? 'текстуры не сопоставлены' : 'текстуры: $match',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right, size: 20),
      onTap: () => _openEditor(x),
    );
  }

  Widget _folderChip(String folder, int count) {
    final linked = _folderLinked(folder);
    return Chip(
      visualDensity: VisualDensity.compact,
      avatar: Icon(
        linked ? Icons.link : Icons.link_off,
        size: 16,
        color: linked ? Colors.lightGreen : null,
      ),
      label: Text('$folder · $count'),
    );
  }
}
