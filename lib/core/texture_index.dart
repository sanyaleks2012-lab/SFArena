import 'fs.dart';

/// Одна текстура из Textures/Locations.
class TexEntry {
  const TexEntry(this.name, this.path, this.folder);

  /// Имя без расширения — это и есть ClassName в XML.
  final String name;
  final String path;

  /// Первая подпапка относительно корня Textures/Locations.
  final String folder;
}

/// Индекс всех текстур локаций: по имени, по подпапкам.
class TextureIndex {
  TextureIndex._(this.root, this.entries, this.folderCounts, this._byName);

  final String root;
  final List<TexEntry> entries;

  /// Подпапка -> количество картинок в ней.
  final Map<String, int> folderCounts;

  final Map<String, List<TexEntry>> _byName;

  static const _imageExts = {'png', 'jpg', 'jpeg', 'webp'};

  static Future<TextureIndex> build(String root) async {
    final files = await Fs.findFiles(root);
    final prefix = root.endsWith('/') ? root : '$root/';

    final entries = <TexEntry>[];
    final counts = <String, int>{};
    final byName = <String, List<TexEntry>>{};

    for (final f in files) {
      if (!_imageExts.contains(Fs.extLower(f))) continue;
      final rel = f.startsWith(prefix) ? f.substring(prefix.length) : f;
      final parts = rel.split('/');
      final folder = parts.length > 1 ? parts.first : '(корень)';
      final entry = TexEntry(Fs.baseNoExt(f), f, folder);

      entries.add(entry);
      counts[folder] = (counts[folder] ?? 0) + 1;
      byName.putIfAbsent(entry.name.toLowerCase(), () => []).add(entry);
    }

    entries.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return TextureIndex._(root, entries, counts, byName);
  }

  /// Подбирает текстуру под ClassName.
  /// Если указан [hint] (имя XML), предпочитает папку, которая в него входит.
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
