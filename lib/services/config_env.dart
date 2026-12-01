import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Carga del archivo `.env` desde disco (H15).
///
/// El `.env` ya no se empaqueta como asset (quedaba legible dentro de
/// `data\flutter_assets\.env`). Se busca en este orden y se usa el primero
/// que exista:
/// 1. la carpeta del ejecutable (`Release\.env`);
/// 2. `%APPDATA%\Abarrotes3M\.env`;
/// 3. el directorio actual (para `flutter run` en desarrollo).
class ConfigEnv {
  ConfigEnv._();

  static const String nombreArchivo = '.env';
  static const String carpetaAppData = 'Abarrotes3M';

  /// Rutas candidatas en orden de prioridad.
  static List<String> rutasCandidatas({
    required String ejecutable,
    required String? appData,
    required String directorioActual,
  }) {
    final sep = Platform.pathSeparator;
    final rutas = <String>[
      '${File(ejecutable).parent.path}$sep$nombreArchivo',
      if (appData != null && appData.isNotEmpty) '$appData$sep$carpetaAppData$sep$nombreArchivo',
      '$directorioActual$sep$nombreArchivo',
    ];
    // Quitar duplicados conservando el orden (p. ej. si se ejecuta desde la carpeta del .exe).
    final vistos = <String>{};
    return [for (final r in rutas) if (vistos.add(r.toLowerCase())) r];
  }

  /// Primera ruta de [rutas] que existe, o `null`.
  static String? primeraExistente(List<String> rutas) {
    for (final r in rutas) {
      if (File(r).existsSync()) return r;
    }
    return null;
  }

  /// Carga el `.env` en `dotenv`. Si no encuentra ninguno, deja `dotenv`
  /// inicializado vacío para que el resto del código use sus valores por
  /// defecto, y lo registra con `debugPrint`. Devuelve la ruta usada.
  static Future<String?> cargar({List<String>? rutas}) async {
    final candidatas = rutas ??
        rutasCandidatas(
          ejecutable: Platform.resolvedExecutable,
          appData: Platform.environment['APPDATA'],
          directorioActual: Directory.current.path,
        );
    final ruta = primeraExistente(candidatas);
    if (ruta == null) {
      debugPrint('[ConfigEnv] ⚠️ No se encontró $nombreArchivo en: ${candidatas.join(' | ')}. '
          'Se usarán los valores por defecto.');
      dotenv.testLoad(fileInput: '');
      return null;
    }
    final contenido = (await File(ruta).readAsString()).replaceAll('\r\n', '\n');
    dotenv.testLoad(fileInput: contenido);
    debugPrint('[ConfigEnv] ✅ Configuración cargada desde $ruta');
    return ruta;
  }
}
