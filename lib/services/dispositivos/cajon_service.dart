import 'dart:typed_data';

import 'config_dispositivos.dart';
import 'impresora_service.dart';

/// Cajón de dinero conectado al puerto DK (RJ11) de la impresora térmica (H03).
///
/// El cajón no es un dispositivo de Windows: se abre mandando a la impresora
/// el pulso ESC/POS `ESC p 0 25 250`.
class CajonService {
  CajonService._();
  static final CajonService instance = CajonService._();

  /// Pulso de apertura: `1B 70 00 19 FA` (pin 2, 25 × 2 ms encendido, 250 × 2 ms apagado).
  static List<int> bytesAperturaCajon() => const [0x1B, 0x70, 0x00, 0x19, 0xFA];

  /// Abre el cajón a través de la impresora configurada.
  Future<void> abrirCajon() async {
    final cfg = await ConfigDispositivos.cargar();
    await ImpresoraService.instance.enviarRaw(
      cfg.impresoraNombre,
      Uint8List.fromList(bytesAperturaCajon()),
    );
  }
}
