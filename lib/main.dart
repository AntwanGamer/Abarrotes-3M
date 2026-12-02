import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'screens/login_screen.dart';
import 'services/backup_service.dart';
import 'services/config_env.dart';
import 'services/database_service.dart';
import 'services/sync_service.dart';
import 'services/ventana_service.dart';
import 'widgets/salida_turno.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 0. Ventana en pantalla completa real (Windows) y atajo global Alt + Enter
  //    para alternar con ventana normal. F11 no se usa: es Mayoreo en Ventas.
  await VentanaService.instance.inicializar();
  HardwareKeyboard.instance.addHandler(VentanaService.instance.manejarTecla);

  // 1. Cargar variables de entorno desde el .env en disco (H15): junto al
  //    ejecutable, en %APPDATA%\Abarrotes3M o en el directorio actual.
  try {
    await ConfigEnv.cargar();
  } catch (e) {
    debugPrint('[Main] ⚠️ No se pudo cargar .env: $e');
  }

  // 2. Inicializar conexión a PostgreSQL local + Supabase
  try {
    await DatabaseService.instance.init();
    // 3. Iniciar motor de sincronización en segundo plano
    SyncService.instance.init(DatabaseService.instance);
  } catch (e) {
    debugPrint('[Main] ⚠️ Error inicializando base de datos en arranque: $e');
  }

  runApp(const MainApp());
}

class MainApp extends StatefulWidget {
  final Widget? home;
  final Future<bool> Function()? isAutoBackupActivoOverride;
  final Future<bool> Function()? ejecutarRespaldoOverride;
  final Duration duracionMinimaMensaje;

  const MainApp({
    super.key,
    this.home,
    this.isAutoBackupActivoOverride,
    this.ejecutarRespaldoOverride,
    this.duracionMinimaMensaje = const Duration(seconds: 3),
  });

  @override
  State<MainApp> createState() => _MainAppState();
}

class _MainAppState extends State<MainApp> with WidgetsBindingObserver {
  final ValueNotifier<bool> _mostrandoRespaldoSalida = ValueNotifier<bool>(false);
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  bool _salidaEnCurso = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _mostrandoRespaldoSalida.dispose();
    super.dispose();
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    if (_salidaEnCurso) {
      return AppExitResponse.cancel;
    }
    _salidaEnCurso = true;

    // ¿Cerrar turno o continuar turno? (sólo si hay un turno abierto)
    final navContext = _navigatorKey.currentContext;
    if (navContext != null && navContext.mounted) {
      final seguir = await confirmarSalidaConTurno(navContext);
      if (!seguir) {
        _salidaEnCurso = false;
        return AppExitResponse.cancel;
      }
    }

    try {
      final isActivo = widget.isAutoBackupActivoOverride ??
          BackupService.instance.isAutoBackupActivo;
      final autoBackupActivo = await isActivo();

      if (autoBackupActivo) {
        _mostrandoRespaldoSalida.value = true;
        // Esperar un frame para asegurar que el mensaje se muestre antes del respaldo.
        WidgetsBinding.instance.scheduleFrame();
        await WidgetsBinding.instance.endOfFrame.timeout(
          const Duration(milliseconds: 150),
          onTimeout: () {},
        );

        SyncService.instance.dispose();

        final ejecutarRespaldo = widget.ejecutarRespaldoOverride ??
            BackupService.instance.ejecutarRespaldoAutomaticoSiActivo;

        await Future.wait<Object?>([
          ejecutarRespaldo(),
          Future<void>.delayed(widget.duracionMinimaMensaje),
        ]);
      } else {
        SyncService.instance.dispose();
      }
    } catch (e) {
      debugPrint('[Main] ⚠️ Error en respaldo automático al salir: $e');
    }

    try {
      await DatabaseService.instance.dispose();
    } catch (_) {}

    return AppExitResponse.exit;
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Abarrotes 3M',
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      home: widget.home ?? const LoginScreen(),
      builder: (context, child) {
        return Stack(
          children: [
            child ?? const SizedBox.shrink(),
            ValueListenableBuilder<bool>(
              valueListenable: _mostrandoRespaldoSalida,
              builder: (context, mostrando, _) {
                if (!mostrando) return const SizedBox.shrink();
                return const _OverlayRespaldoSalida();
              },
            ),
          ],
        );
      },
    );
  }
}

class _OverlayRespaldoSalida extends StatelessWidget {
  const _OverlayRespaldoSalida();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: AbsorbPointer(
        absorbing: true,
        child: FocusScope(
          autofocus: true,
          child: Material(
            color: Colors.black54,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Card(
                  elevation: 8,
                  margin: const EdgeInsets.symmetric(horizontal: 24),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 28, vertical: 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: CircularProgressIndicator(
                            strokeWidth: 3.5,
                            color: AppColors.primary,
                          ),
                        ),
                        SizedBox(height: 20),
                        Text(
                          'Se está realizando un respaldo. No forzar ni apagar el equipo.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                            height: 1.35,
                          ),
                        ),
                        SizedBox(height: 10),
                        Text(
                          'La aplicación se cerrará automáticamente al finalizar.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
