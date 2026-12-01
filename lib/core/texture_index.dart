import 'fs.dart';

/// Одна текстура. ClassName в XML совпадает с [name].
class TexEntry {
  const TexEntry(this.name, this.path, this.folder, this.root);

  /// Имя без расширения.
  final String name;
  final String path;

  /// Первая подпапка относительно корня, либо '(корень)'.
  final String folder;

  /// Корень, из которого взята текстура.
  final String root;
}

/// Найденная подпапка текстур и количество картинок в ней.
class TexFolder {
  const TexFolder(this.name, this.root, this.count);

  final String name;
  final String root;
  final int count;
}

/// Индекс текстур из основной папки и дополнительных.
class TextureIndex {
  TextureIndex._(this.entries, this.folders, this._byName);

  final List<TexEntry> entries;

  /// Только папки, в которых что-то найдено.
  final List<TexFolder> folders;

  final Map<String, List<TexEntry>> _byName;

  static const _imageExts = {'png', 'jpg', 'jpeg', 'webp'};

  /// [roots]: первый — основная папка Textures/Locations, остальные — дополнительные.
  /// Пустые или несуществующие папки просто не дают результатов.
  static Future<TextureIndex> build(List<String> roots) async {
    final entries = <TexEntry>[];
    final byName = <String, List<TexEntry>>{};
    final counts = <String, TexFolder>{};

    for (final root in roots.toSet()) {
      final files = await Fs.findFiles(root);
      final prefix = root.endsWith('/') ? root : '$root/';

      for (final f in files) {
        if (!_imageExts.contains(Fs.extLower(f))) continue;

        final rel = f.startsWith(prefix) ? f.substring(prefix.length) : f;
        final parts = rel.split('/');
        final folder = parts.length > 1 ? parts.first : '(корень)';
        final entry = TexEntry(Fs.baseNoExt(f), f, folder, root);

        entries.add(entry);
        byName.putIfAbsent(entry.name.toLowerCase(), () => []).add(entry);

        final key = '$root|$folder';
        final prev = counts[key];
        counts[key] = TexFolder(folder, root, (prev?.count ?? 0) + 1);
      }
    }

    entries.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    final folders = counts.values.toList()
      ..sort((a, b) {
        final byRoot = roots.indexOf(a.root).compareTo(roots.indexOf(b.root));
        if (byRoot != 0) return byRoot;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    return TextureIndex._(entries, folders, byName);
  }

  /// Подбирает текстуру под ClassName.
  /// Если указан [hint] (путь XML), предпочитает папку, которая в него входит.
  TexEntry? find(String className, {String hint = ''}) {
    final list = _byName[className.toLowerCase()];
    if (list == null || list.isEmpty) return null;

    final h = hint.toLowerCase();
    if (h.isNotEmpty) {
      for (final e in list) {
        if (e.folder != '(корень)' && h.contains(e.folder.toLowerCase())) {
          return e;
        }
      }
    }
    return list.first;
  }
}
