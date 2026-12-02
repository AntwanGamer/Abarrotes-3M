import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitType;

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

  /// Tamaño de la ventana normal (al salir de pantalla completa).
  static const Size tamanoVentanaNormal = Size(1366, 768);

  /// Indica si `window_manager` quedó inicializado (sólo Windows de escritorio).
  bool get disponible => _disponible;

  /// Inicializa la ventana y la muestra en pantalla completa. Si algo falla,
  /// la app sigue en ventana normal.
  Future<void> inicializar() async {
    if (kIsWeb || !Platform.isWindows) return;
    try {
      await windowManager.ensureInitialized();
      // Importante: NO se pasa `fullScreen: true` en las opciones. window_manager
      // guarda el estilo y la posición de la ventana al entrar a pantalla
      // completa para restaurarlos al salir; si entra antes de mostrarse,
      // guarda una ventana invisible y al salir (Alt + Enter) la ventana
      // "se minimiza" y después desaparece. Por eso primero se muestra con un
      // tamaño normal centrado y luego se pasa a pantalla completa.
      const opciones = WindowOptions(
        size: tamanoVentanaNormal,
        center: true,
        backgroundColor: Colors.transparent,
        skipTaskbar: false,
        titleBarStyle: TitleBarStyle.hidden,
      );
      _disponible = true;
      unawaited(windowManager.waitUntilReadyToShow(opciones, () async {
        await windowManager.show();
        await windowManager.focus();
        await windowManager.setFullScreen(true);
        pantallaCompleta.value = await windowManager.isFullScreen();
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
        if (await windowManager.isMinimized()) await windowManager.restore();
        await windowManager.show();
        await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
        await windowManager.setFullScreen(true);
      } else {
        await windowManager.setFullScreen(false);
        await windowManager.setTitleBarStyle(TitleBarStyle.normal);
        // Defensa: la ventana nunca debe quedar minimizada, oculta, diminuta
        // o fuera de la pantalla al salir de pantalla completa.
        if (await windowManager.isMinimized()) await windowManager.restore();
        await windowManager.show();
        final b = await windowManager.getBounds();
        if (!ventanaUtilizable(b)) {
          await windowManager.setSize(tamanoVentanaNormal);
          await windowManager.center();
        }
      }
      await windowManager.focus();
      pantallaCompleta.value = await windowManager.isFullScreen();
    } catch (e) {
      debugPrint('[VentanaService] ⚠️ No se pudo cambiar el modo de ventana: $e');
    } finally {
      _cambiando = false;
    }
  }

  /// `false` si la ventana quedó demasiado chica o fuera de la pantalla
  /// (Windows usa -32000 para ventanas minimizadas).
  static bool ventanaUtilizable(Rect b) =>
      b.width >= 640 && b.height >= 480 && b.left > -10000 && b.top > -10000;

  /// Cierra la aplicación por el mismo camino que el botón de cerrar de
  /// Windows: pasa por la pregunta de turno y el respaldo automático.
  Future<void> cerrarAplicacion() async {
    await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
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
