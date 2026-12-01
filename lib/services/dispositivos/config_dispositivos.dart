import 'package:shared_preferences/shared_preferences.dart';

/// Configuración de periféricos guardada en Configuración > Dispositivos
/// (`SharedPreferences`), leída por los servicios de impresora, cajón y báscula (H03).
class ConfigDispositivos {
  static const String claveImpresoraNombre = 'impresora_nombre';
  static const String claveImpresoraAncho = 'impresora_ancho';
  static const String claveImpresoraConexion = 'impresora_conexion';
  static const String claveCajonAuto = 'cajon_auto';
  static const String claveCajonDisparo = 'cajon_disparo';
  static const String claveBasculaHabilitar = 'bascula_habilitar';
  static const String claveBasculaPuerto = 'bascula_puerto';
  static const String claveBasculaBaud = 'bascula_baud';

  /// Único método de disparo implementado: pulso ESC/POS a través de la impresora.
  static const String disparoViaImpresora = 'Vía impresora RJ11';

  /// Única conexión de impresora implementada: cola de impresión de Windows (USB).
  static const String conexionUsb = 'USB / Windows Spooler';

  final String impresoraNombre;
  final int anchoMm;
  final bool cajonAuto;
  final String cajonDisparo;
  final bool basculaHabilitada;
  final String basculaPuerto;
  final int basculaBaud;

  const ConfigDispositivos({
    this.impresoraNombre = '',
    this.anchoMm = 80,
    this.cajonAuto = true,
    this.cajonDisparo = disparoViaImpresora,
    this.basculaHabilitada = false,
    this.basculaPuerto = 'COM1',
    this.basculaBaud = 9600,
  });

  static Future<ConfigDispositivos> cargar() async {
    final p = await SharedPreferences.getInstance();
    return ConfigDispositivos(
      impresoraNombre: p.getString(claveImpresoraNombre) ?? '',
      anchoMm: anchoDesdeTexto(p.getString(claveImpresoraAncho)),
      cajonAuto: p.getBool(claveCajonAuto) ?? true,
      cajonDisparo: p.getString(claveCajonDisparo) ?? disparoViaImpresora,
      basculaHabilitada: p.getBool(claveBasculaHabilitar) ?? false,
      basculaPuerto: p.getString(claveBasculaPuerto) ?? 'COM1',
      basculaBaud: int.tryParse(p.getString(claveBasculaBaud) ?? '') ?? 9600,
    );
  }

  /// `'58 mm'` → 58; cualquier otro valor → 80.
  static int anchoDesdeTexto(String? texto) => (texto ?? '').contains('58') ? 58 : 80;

  /// Regla de apertura automática del cajón al cobrar (H03): sólo si hubo
  /// efectivo (también en Mixto), está activa la apertura automática y el
  /// disparo es a través de la impresora.
  static bool debeAbrirCajon({
    required bool huboEfectivo,
    required bool cajonAuto,
    required String disparo,
  }) =>
      huboEfectivo && cajonAuto && disparo == disparoViaImpresora;
}
