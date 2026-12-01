import 'fs.dart';

/// XML-файл локации. [folder] — подпапка относительно корня, пусто для файлов в корне.
class XmlFile {
  const XmlFile(this.name, this.path, this.folder);

  final String name;
  final String path;
  final String folder;

  /// Путь относительно корня локаций, например "boss/raid_1.xml".
  String get relative => folder.isEmpty ? name : '$folder/$name';
}

/// Рекурсивно находит все .xml в корне локаций, включая подпапки.
/// Файлы .xml.bak и прочие расширения пропускаются.
Future<List<XmlFile>> scanXmlFiles(String root) async {
  final files = await Fs.findFiles(root);
  final prefix = root.endsWith('/') ? root : '$root/';
  final res = <XmlFile>[];

  for (final f in files) {
    if (Fs.extLower(f) != 'xml') continue;
    final rel = f.startsWith(prefix) ? f.substring(prefix.length) : f;
    final parts = rel.split('/');
    final name = parts.last;
    final folder = parts.length > 1
        ? parts.sublist(0, parts.length - 1).join('/')
        : '';
    res.add(XmlFile(name, f, folder));
  }

  res.sort((a, b) {
    final byFolder = a.folder.toLowerCase().compareTo(b.folder.toLowerCase());
    if (byFolder != 0) return byFolder;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return res;
}
