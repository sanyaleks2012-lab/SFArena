import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Запись каталога: имя, полный путь, папка или файл.
class FsEntry {
  const FsEntry(this.name, this.path, this.isDir);
  final String name;
  final String path;
  final bool isDir;
}

/// Способ доступа к файлам.
enum FsMode { none, shizuku, direct }

/// Единая точка доступа к файлам.
/// Если выдан Shizuku, все операции идут через shell Shizuku (доступ к Android/data других приложений).
/// Иначе, если выдан "Доступ ко всем файлам", используется dart:io.
class Fs {
  Fs._();

  static const MethodChannel _native = MethodChannel('sfarena/native');
  static FsMode mode = FsMode.none;

  // ---------- состояние доступа ----------

  static Future<Map<String, dynamic>> status() async {
    try {
      return await _native.invokeMapMethod<String, dynamic>('status') ?? {};
    } catch (_) {
      return {};
    }
  }

  /// Выбирает режим: Shizuku имеет приоритет, затем прямой доступ.
  static Future<FsMode> detectMode() async {
    final s = await status();
    if (s['shizukuGranted'] == true) {
      mode = FsMode.shizuku;
    } else if (s['allFiles'] == true) {
      mode = FsMode.direct;
    } else {
      mode = FsMode.none;
    }
    return mode;
  }

  /// 'granted' | 'denied' | 'not_running'
  static Future<String> requestShizuku() async =>
      await _native.invokeMethod<String>('requestShizuku') ?? 'denied';

  static Future<void> openAllFilesSettings() async {
    await _native.invokeMethod<void>('openAllFiles');
  }

  // ---------- операции ----------

  static Future<String> _exec(String cmd) async =>
      await _native.invokeMethod<String>('exec', {'cmd': cmd}) ?? '';

  /// Экранирование аргумента для sh.
  static String shq(String s) => "'${s.replaceAll("'", "'\\''")}'";

  static String join(String dir, String name) =>
      dir.endsWith('/') ? '$dir$name' : '$dir/$name';

  /// Содержимое каталога (только первый уровень).
  static Future<List<FsEntry>> list(String dir) async {
    final res = <FsEntry>[];
    if (mode == FsMode.shizuku) {
      final out = await _exec('ls -1p ${shq(dir)} 2>/dev/null');
      for (final raw in out.split('\n')) {
        final line = raw.trimRight();
        if (line.isEmpty) continue;
        final isDir = line.endsWith('/');
        final name = isDir ? line.substring(0, line.length - 1) : line;
        res.add(FsEntry(name, join(dir, name), isDir));
      }
      return res;
    }
    final d = Directory(dir);
    if (!await d.exists()) return res;
    await for (final e in d.list(followLinks: false)) {
      res.add(FsEntry(fileName(e.path), e.path, e is Directory));
    }
    return res;
  }

  /// Все файлы внутри каталога (рекурсивно).
  static Future<List<String>> findFiles(String dir) async {
    if (mode == FsMode.shizuku) {
      final out = await _exec('find ${shq(dir)} -type f 2>/dev/null');
      return out
          .split('\n')
          .map((s) => s.trimRight())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    final d = Directory(dir);
    if (!await d.exists()) return [];
    final res = <String>[];
    await for (final e in d.list(recursive: true, followLinks: false)) {
      if (e is File) res.add(e.path);
    }
    return res;
  }

  static Future<Uint8List> readBytes(String path) async {
    if (mode == FsMode.shizuku) {
      final b = await _native.invokeMethod<Uint8List>('readBytes', {'path': path});
      return b ?? Uint8List(0);
    }
    return File(path).readAsBytes();
  }

  static Future<String> readText(String path) async =>
      utf8.decode(await readBytes(path), allowMalformed: true);

  static Future<void> writeBytes(String path, Uint8List data) async {
    if (mode == FsMode.shizuku) {
      final ok = await _native.invokeMethod<bool>(
        'writeBytes',
        {'path': path, 'data': data},
      );
      if (ok != true) {
        throw Exception('Shizuku не смог записать файл: $path');
      }
      return;
    }
    await File(path).writeAsBytes(data, flush: true);
  }

  static Future<void> writeText(String path, String text) =>
      writeBytes(path, Uint8List.fromList(utf8.encode(text)));

  // ---------- имена файлов ----------

  static String fileName(String path) => path.split('/').last;

  static String baseNoExt(String path) {
    final n = fileName(path);
    final i = n.lastIndexOf('.');
    return i > 0 ? n.substring(0, i) : n;
  }

  static String extLower(String path) {
    final n = fileName(path);
    final i = n.lastIndexOf('.');
    return i >= 0 ? n.substring(i + 1).toLowerCase() : '';
  }
}
