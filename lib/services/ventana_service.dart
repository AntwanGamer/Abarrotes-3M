import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

/// Ventana de la aplicación en Windows: arranque en pantalla completa real
/// (sin barra de título ni bordes) y alternancia con ventana normal.
///
/// El atajo es **Alt + Enter** (F11 está asignado a Mayoreo en Ventas).
class VentanaService {
  VentanaService._();
  static final VentanaService instance = VentanaService._();

  /// `true` mientras la ventana está en pantalla completa.
  final ValueNotifier<bool> pantallaCompleta = ValueNotifier<bool>(false);

  bool _disponible = false;
  bool _cambiando = false;

  /// Indica si `window_manager` quedó inicializado (sólo Windows de escritorio).
  bool get disponible => _disponible;

  /// Inicializa la ventana y la muestra en pantalla completa. Si algo falla,
  /// la app sigue en ventana normal.
  Future<void> inicializar() async {
    if (kIsWeb || !Platform.isWindows) return;
    try {
      await windowManager.ensureInitialized();
      const opciones = WindowOptions(
        fullScreen: true,
        backgroundColor: Colors.transparent,
        skipTaskbar: false,
        titleBarStyle: TitleBarStyle.hidden,
      );
      _disponible = true;
      unawaited(windowManager.waitUntilReadyToShow(opciones, () async {
        await windowManager.show();
        await windowManager.focus();
        await windowManager.setFullScreen(true);
        pantallaCompleta.value = true;
      }));
    } catch (e) {
      _disponible = false;
      debugPrint('[VentanaService] ⚠️ No se pudo preparar la pantalla completa: $e');
    }
  }

  /// Alterna entre pantalla completa y ventana normal (con barra de título,
  /// para poder moverla, minimizarla o salir al escritorio de Windows).
  Future<void> alternar() async {
    if (!_disponible || _cambiando) return;
    _cambiando = true;
    try {
      final entrar = !await windowManager.isFullScreen();
      if (entrar) {
        await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
        await windowManager.setFullScreen(true);
      } else {
        await windowManager.setFullScreen(false);
        await windowManager.setTitleBarStyle(TitleBarStyle.normal);
      }
      pantallaCompleta.value = entrar;
    } catch (e) {
      debugPrint('[VentanaService] ⚠️ No se pudo cambiar el modo de ventana: $e');
    } finally {
      _cambiando = false;
    }
  }

  /// `true` si [event] es Alt + Enter (Enter normal o del teclado numérico).
  static bool esAtajoPantallaCompleta(KeyEvent event, {required bool altPresionado}) =>
      event is KeyDownEvent &&
      altPresionado &&
      (event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.numpadEnter);

  /// Manejador global para `HardwareKeyboard`: Alt + Enter alterna la pantalla
  /// completa. Devuelve `true` para que Windows no entregue ese Enter al campo
  /// de texto con foco (no envía el código en Ventas).
  bool manejarTecla(KeyEvent event) {
    if (!esAtajoPantallaCompleta(event, altPresionado: HardwareKeyboard.instance.isAltPressed)) {
      return false;
    }
    unawaited(alternar());
    return true;
  }
}
