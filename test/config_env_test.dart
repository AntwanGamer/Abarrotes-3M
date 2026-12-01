import 'dart:io';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abarrotes3m/services/config_env.dart';

void main() {
  late Directory tmp;
  late String sep;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('abarrotes_env_');
    sep = Platform.pathSeparator;
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Directory dir(String nombre) => Directory('${tmp.path}$sep$nombre')..createSync(recursive: true);

  group('H15 ConfigEnv', () {
    test('orden: carpeta del ejecutable, %APPDATA%\\Abarrotes3M y directorio actual', () {
      final rutas = ConfigEnv.rutasCandidatas(
        ejecutable: '${tmp.path}${sep}Release${sep}abarrotes3m.exe',
        appData: '${tmp.path}${sep}AppData',
        directorioActual: '${tmp.path}${sep}proyecto',
      );
      expect(rutas, [
        '${tmp.path}${sep}Release$sep.env',
        '${tmp.path}${sep}AppData${sep}Abarrotes3M$sep.env',
        '${tmp.path}${sep}proyecto$sep.env',
      ]);
    });

    test('sin APPDATA y con rutas repetidas no duplica candidatos', () {
      final rutas = ConfigEnv.rutasCandidatas(
        ejecutable: '${tmp.path}${sep}Release${sep}abarrotes3m.exe',
        appData: null,
        directorioActual: '${tmp.path}${sep}Release',
      );
      expect(rutas, ['${tmp.path}${sep}Release$sep.env']);
    });

    test('usa el primero que exista y lee CRLF', () async {
      final release = dir('Release');
      final appData = dir('AppData${sep}Abarrotes3M');
      File('${appData.path}$sep.env').writeAsStringSync('TERMINAL_ID=DESDE_APPDATA\r\n');
      final rutas = [
        '${release.path}$sep.env', // no existe
        '${appData.path}$sep.env',
      ];

      expect(ConfigEnv.primeraExistente(rutas), rutas[1]);
      final usada = await ConfigEnv.cargar(rutas: rutas);
      expect(usada, rutas[1]);
      expect(dotenv.env['TERMINAL_ID'], 'DESDE_APPDATA');

      // Si aparece junto al ejecutable, gana ése.
      File('${release.path}$sep.env').writeAsStringSync('TERMINAL_ID=DESDE_RELEASE\nLOCAL_DB_PORT=5433\n');
      expect(await ConfigEnv.cargar(rutas: rutas), rutas[0]);
      expect(dotenv.env['TERMINAL_ID'], 'DESDE_RELEASE');
      expect(dotenv.env['LOCAL_DB_PORT'], '5433');
    });

    test('sin ningún .env deja dotenv vacío para usar los valores por defecto', () async {
      final usada = await ConfigEnv.cargar(rutas: ['${tmp.path}${sep}nada$sep.env']);
      expect(usada, isNull);
      expect(dotenv.isInitialized, isTrue);
      expect(dotenv.env['TERMINAL_ID'] ?? 'CAJA_01', 'CAJA_01');
    });

    test('pubspec.yaml ya no empaqueta .env como asset', () {
      final pubspec = File('pubspec.yaml').readAsLinesSync();
      expect(pubspec.where((l) => l.trim() == '- .env'), isEmpty);
    });
  });
}
