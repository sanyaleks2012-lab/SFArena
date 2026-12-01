import 'package:shared_preferences/shared_preferences.dart';

/// Пути сканирования. Значения по умолчанию — из path.txt, остальное меняется в приложении.
class AppPaths {
  AppPaths._();

  static String xmlDir =
      '/storage/emulated/0/Android/data/com.onerdna.sfml/files/mod/gamedata/locations';

  static String texDir =
      '/storage/emulated/0/Android/data/com.onerdna.sfml/files/mod/Textures/Locations';

  /// Дополнительные папки с текстурами. Сканируются рекурсивно, как основная.
  static List<String> extraTexDirs = [];

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      xmlDir = p.getString('xmlDir') ?? xmlDir;
      texDir = p.getString('texDir') ?? texDir;
      extraTexDirs = p.getStringList('extraTexDirs') ?? [];
    } catch (_) {
      // Без сохранённых настроек просто используем значения по умолчанию.
    }
  }

  static Future<void> save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('xmlDir', xmlDir);
      await p.setString('texDir', texDir);
      await p.setStringList('extraTexDirs', extraTexDirs);
    } catch (_) {
      // Сохранение не критично: при следующем запуске пути просто будут прежними.
    }
  }
}
