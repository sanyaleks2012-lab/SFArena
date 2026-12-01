import 'package:flutter/material.dart';

import '../core/app_paths.dart';
import '../core/fs.dart';
import '../core/shizuku_permission.dart';
import '../core/texture_index.dart';
import '../core/xml_index.dart';
import 'editor_page.dart';

/// Стартовый экран. Показывает только найденное.
/// Подпапка XML выводится, только если в текстурах есть папка с тем же именем
/// (например, arena/ в XML показывается лишь при наличии папки arena в текстурах).
/// Файлы в корне локаций видны всегда.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final ShizukuPermissionHandler _perm = ShizukuPermissionHandler.instance;
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  FsMode _mode = FsMode.none;
  List<XmlFile> _xmls = [];
  TextureIndex? _tex;
  String _error = '';
  String _query = '';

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
    _searchCtrl.dispose();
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
        final roots = <String>[AppPaths.texDir, ...AppPaths.extraTexDirs];
        _tex = await TextureIndex.build(roots);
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
      await AppPaths.save();
      await _refresh();
    }
  }

  /// Окно дополнительных папок текстур: добавить, удалить. Сохраняется между запусками.
  Future<void> _manageExtraDirs() async {
    final ctrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dctx, setDlg) {
          return AlertDialog(
            title: const Text('Дополнительные текстуры'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final d in AppPaths.extraTexDirs)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(d, style: const TextStyle(fontSize: 13)),
                      trailing: IconButton(
                        tooltip: 'Удалить',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () {
                          AppPaths.extraTexDirs.remove(d);
                          setDlg(() {});
                        },
                      ),
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: ctrl,
                    decoration: const InputDecoration(
                      labelText: 'Путь к папке (подпапки сканируются)',
                      isDense: true,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      icon: const Icon(Icons.add),
                      label: const Text('Добавить'),
                      onPressed: () {
                        final t = ctrl.text.trim();
                        if (t.isNotEmpty && !AppPaths.extraTexDirs.contains(t)) {
                          AppPaths.extraTexDirs.add(t);
                          ctrl.clear();
                          setDlg(() {});
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(dctx),
                child: const Text('Готово'),
              ),
            ],
          );
        },
      ),
    );
    await AppPaths.save();
    await _refresh();
  }

  // ---------- фильтрация ----------

  /// Имена папок текстур в нижнем регистре.
  Set<String> get _textureNames => {
        for (final f in _tex?.folders ?? const <TexFolder>[]) f.name.toLowerCase(),
      };

  /// Подпапка XML подходит, если один из её уровней совпадает с папкой текстур.
  static String? _matchSegment(String folder, Set<String> names) {
    for (final seg in folder.split('/')) {
      if (names.contains(seg.toLowerCase())) return seg;
    }
    return null;
  }

  // ---------- интерфейс ----------

  String _shizukuText(ShizukuState s) => switch (s) {
        ShizukuState.checking => 'Shizuku: проверка...',
        ShizukuState.notRunning => 'Shizuku не запущен или не установлен',
        ShizukuState.noPermission => 'Shizuku запущен, разрешение не выдано',
        ShizukuState.denied => 'Отказано. Нажмите "Выдать Shizuku" ещё раз',
        ShizukuState.granted => 'Shizuku: разрешение выдано',
      };

  @override
  Widget build(BuildContext context) {
    final names = _textureNames;
    final q = _query.trim().toLowerCase();

    // Подпапки без папки текстур скрыты. Корень показываем всегда.
    final withTextures = _xmls
        .where((x) => x.folder.isEmpty || _matchSegment(x.folder, names) != null)
        .toList();
    final visible = q.isEmpty
        ? withTextures
        : withTextures.where((x) => x.relative.toLowerCase().contains(q)).toList();
    final hiddenCount = _xmls.length - withTextures.length;

    final groups = <String, List<XmlFile>>{};
    for (final x in visible) {
      groups.putIfAbsent(x.folder, () => []).add(x);
    }

    final folders = _tex?.folders ?? const <TexFolder>[];
    final xmlSegments = {
      for (final x in _xmls)
        for (final seg in x.folder.split('/'))
          if (seg.isNotEmpty) seg.toLowerCase(),
    };

    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(
        title: const Text('sfarena'),
        actions: [
          IconButton(
            tooltip: 'Доп. папки текстур',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: _manageExtraDirs,
          ),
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
                padding: EdgeInsets.fromLTRB(12, 4, 12, 16 + bottomInset),
                children: [
                  _accessCard(),
                  if (_error.isNotEmpty) _errorCard(_error),
                  if (_xmls.isNotEmpty) ...[
                    _sectionTitle(
                      'Локации',
                      '${visible.length} из ${_xmls.length}',
                    ),
                    _searchField(),
                    if (visible.isEmpty)
                      _note('Нет локаций с папкой текстур.')
                    else
                      Card(
                        margin: EdgeInsets.zero,
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (final e in groups.entries) ...[
                              if (e.key.isNotEmpty)
                                _groupHeader(e.key, names),
                              for (final x in e.value) _xmlTile(x),
                            ],
                          ],
                        ),
                      ),
                    if (hiddenCount > 0 && q.isEmpty)
                      _note(
                        'Скрыто файлов в подпапках без папки текстур: '
                        '$hiddenCount',
                      ),
                  ],
                  _sectionTitle('Текстуры', '${folders.length}'),
                  if (folders.isEmpty)
                    _note(
                      'Папки текстур не найдены. Проверьте путь или добавьте '
                      'дополнительную папку.',
                    )
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final f in folders)
                          _folderChip(
                            f,
                            linked: xmlSegments.contains(f.name.toLowerCase()),
                            isExtra: f.root != AppPaths.texDir,
                          ),
                      ],
                    ),
                ],
              ),
            ),
    );
  }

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
          margin: const EdgeInsets.only(top: 4),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 2),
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

  Widget _sectionTitle(String title, String trailing) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
        child: Row(
          children: [
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                trailing,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );

  Widget _searchField() => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: TextField(
          controller: _searchCtrl,
          decoration: InputDecoration(
            hintText: 'Поиск локации',
            prefixIcon: const Icon(Icons.search),
            isDense: true,
            border: const OutlineInputBorder(),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _query = '');
                    },
                  ),
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
      );

  /// Заголовок подпапки XML с именем папки текстур, которая её подтверждает.
  Widget _groupHeader(String folder, Set<String> names) {
    final match = _matchSegment(folder, names) ?? folder;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      child: Row(
        children: [
          const Icon(Icons.folder_outlined, size: 16),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              folder,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
          Text(
            'текстуры: $match',
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _xmlTile(XmlFile x) => ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        leading: const Icon(Icons.description_outlined, size: 20),
        title: Text(x.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right, size: 20),
        onTap: () => _openEditor(x),
      );

  Widget _folderChip(
    TexFolder f, {
    required bool linked,
    required bool isExtra,
  }) {
    return Chip(
      visualDensity: VisualDensity.compact,
      avatar: Icon(
        linked ? Icons.link : Icons.link_off,
        size: 16,
        color: linked ? Colors.lightGreen : null,
      ),
      label: Text('${isExtra ? 'доп · ' : ''}${f.name} · ${f.count}'),
    );
  }
}
