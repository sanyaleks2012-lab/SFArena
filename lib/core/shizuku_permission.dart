import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shizuku_api/shizuku_api.dart';

/// Состояние разрешения Shizuku (показываем в интерфейсе).
enum ShizukuState {
  checking,
  notRunning,
  noPermission,
  denied,
  granted,
}

/// Обработчик разрешения Shizuku.
///
/// Shizuku показывает приложение в своём списке только после того, как оно запросило разрешение.
/// Поэтому запрос делается сам: при старте и каждый раз, когда binder Shizuku появляется.
/// Кнопка в интерфейсе нужна только для повторного запроса после отказа.
class ShizukuPermissionHandler extends ChangeNotifier {
  ShizukuPermissionHandler._();

  static final ShizukuPermissionHandler instance = ShizukuPermissionHandler._();

  final ShizukuApi _api = ShizukuApi();
  StreamSubscription<bool>? _binderSub;
  bool _autoAsked = false;

  ShizukuState state = ShizukuState.checking;

  bool get granted => state == ShizukuState.granted;

  /// Подписывается на появление и исчезновение Shizuku. Вызывать один раз.
  void init() {
    _binderSub ??= _api.binderStatus.listen((alive) {
      if (alive) {
        refresh(autoRequest: true);
      } else {
        _set(ShizukuState.notRunning);
      }
    });
  }

  /// Проверяет состояние. С [autoRequest] показывает диалог, если разрешения нет.
  /// Автозапрос делается один раз за запуск приложения, чтобы не надоедать.
  Future<void> refresh({bool autoRequest = false}) async {
    try {
      final alive = (await _api.pingBinder()) ?? false;
      if (!alive) {
        _set(ShizukuState.notRunning);
        return;
      }
      if ((await _api.checkPermission()) ?? false) {
        _set(ShizukuState.granted);
        return;
      }
      _set(ShizukuState.noPermission);
      if (autoRequest && !_autoAsked) {
        _autoAsked = true;
        await request();
      }
    } catch (_) {
      _set(ShizukuState.notRunning);
    }
  }

  /// Показывает системный диалог Shizuku. Этот вызов регистрирует SFArena в списке Shizuku.
  Future<bool> request() async {
    try {
      final alive = (await _api.pingBinder()) ?? false;
      if (!alive) {
        _set(ShizukuState.notRunning);
        return false;
      }
      final ok = (await _api.requestPermission()) ?? false;
      _set(ok ? ShizukuState.granted : ShizukuState.denied);
      return ok;
    } catch (_) {
      _set(ShizukuState.notRunning);
      return false;
    }
  }

  /// Открывает приложение Shizuku, чтобы выдать разрешение вручную.
  Future<void> openShizuku() async {
    try {
      await _api.openShizukuApp();
    } catch (_) {}
  }

  void _set(ShizukuState s) {
    if (state == s) return;
    state = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _binderSub?.cancel();
    super.dispose();
  }
}
