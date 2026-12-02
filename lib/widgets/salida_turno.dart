import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_theme.dart';
import '../repositories/auth_repository.dart';
import '../repositories/cortes_caja_repository.dart';
import '../services/database_service.dart';
import '../services/sync_service.dart';

/// Respuesta a "¿Cerrar turno o continuar turno?".
enum DecisionTurno { cancelar, continuar, cerrar }

String _fm(double v) => '\$${v.toStringAsFixed(2)}';

/// Texto de la diferencia del arqueo.
String textoDiferencia(double diferencia) {
  if (diferencia.abs() < 0.005) return 'Exacto (\$0.00)';
  return diferencia > 0
      ? '+ ${_fm(diferencia)} (Sobrante)'
      : '- ${_fm(diferencia.abs())} (Faltante)';
}

/// Antes de **cerrar la aplicación** o **cerrar sesión**: si hay un turno
/// abierto, pregunta si se cierra (corte con arqueo) o se continúa.
///
/// Devuelve `true` si se puede seguir con la salida (turno cerrado o
/// continuado) y `false` si el usuario canceló o el cierre falló.
Future<bool> confirmarSalidaConTurno(
  BuildContext context, {
  int? idUsuario,
  String? nombreUsuario,
}) async {
  final repo = CortesCajaRepository.instance;
  final corte = repo.corteActivo;
  if (corte == null) return true;

  final decision = await showDialog<DecisionTurno>(
    context: context,
    barrierDismissible: false,
    builder: (_) => DialogoDecisionTurno(idCorte: corte.idCorte),
  );
  if (decision == null || decision == DecisionTurno.cancelar) return false;
  if (decision == DecisionTurno.continuar) return true;
  if (!context.mounted) return false;

  // Efectivo esperado actualizado (ventas, entradas y salidas del turno).
  try {
    await repo.refrescarCorteActivo();
  } catch (_) {}
  final esperado = repo.corteActivo?.efectivoEsperado ?? corte.efectivoEsperado;
  if (!context.mounted) return false;

  final contado = await showDialog<double>(
    context: context,
    barrierDismissible: false,
    builder: (_) => DialogoArqueo(idCorte: corte.idCorte, efectivoEsperado: esperado),
  );
  if (contado == null || !context.mounted) return false;

  final usuario = AuthRepository.instance.usuarioActual;
  final ResultadoCierreTurno resultado;
  try {
    resultado = await repo.cerrarTurnoConArqueo(
      idUsuario: idUsuario ?? usuario?.idUsuario ?? corte.idUsuario,
      nombreUsuario: nombreUsuario ??
          (usuario != null
              ? (usuario.nombreCompleto.isNotEmpty ? usuario.nombreCompleto : usuario.nombreUsuario)
              : (corte.nombreUsuario ?? 'Usuario')),
      efectivoContado: contado,
    );
  } catch (e) {
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('No se pudo cerrar el turno'),
          content: Text('$e\n\nEl turno sigue abierto.'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Aceptar'))],
        ),
      );
    }
    return false;
  }

  // H02: sincronización al cierre; un fallo no revierte el cierre.
  var sincronizado = false;
  if (!DatabaseService.instance.isCloudOnlyMode) {
    try {
      sincronizado = await SyncService.instance.sincronizarYVerificar(SyncService.tablasCierreCorte);
    } catch (_) {}
  }
  if (!context.mounted) return true;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => DialogoResumenCierre(
      resultado: resultado,
      sincronizado: sincronizado || DatabaseService.instance.isCloudOnlyMode,
    ),
  );
  return true;
}

/// "¿Cerrar turno o continuar turno?"
class DialogoDecisionTurno extends StatelessWidget {
  final int idCorte;
  const DialogoDecisionTurno({super.key, required this.idCorte});

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context, DecisionTurno.cancelar),
      },
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Row(
          children: [
            Icon(Icons.lock_clock_rounded, color: AppColors.corteIcon),
            SizedBox(width: 8),
            Flexible(child: Text('¿Cerrar turno o continuar turno?')),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: Text(
            'El turno #$idCorte sigue abierto.\n\n'
            '• Cerrar turno: se hace el corte y se cuenta el efectivo en caja.\n'
            '• Continuar turno: el turno queda abierto para retomarlo después.',
            style: const TextStyle(fontSize: 13.5, height: 1.4),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, DecisionTurno.cancelar),
            child: const Text('Cancelar [ESC]'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, DecisionTurno.continuar),
            child: const Text('Continuar turno'),
          ),
          ElevatedButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, DecisionTurno.cerrar),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.corteIcon, foregroundColor: Colors.white),
            child: const Text('Cerrar turno'),
          ),
        ],
      ),
    );
  }
}

/// Arqueo de caja: efectivo esperado, captura del efectivo contado y diferencia.
/// Devuelve el efectivo contado o `null` si se cancela.
class DialogoArqueo extends StatefulWidget {
  final int idCorte;
  final double efectivoEsperado;

  const DialogoArqueo({super.key, required this.idCorte, required this.efectivoEsperado});

  @override
  State<DialogoArqueo> createState() => _DialogoArqueoState();
}

class _DialogoArqueoState extends State<DialogoArqueo> {
  final _ctrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  double? get _contado => double.tryParse(_ctrl.text.trim().replaceAll(',', ''));

  void _confirmar() {
    final c = _contado;
    if (c == null || c < 0) {
      setState(() => _error = 'Captura el efectivo que hay en caja.');
      return;
    }
    Navigator.pop(context, c);
  }

  @override
  Widget build(BuildContext context) {
    final contado = _contado;
    final diferencia = (contado ?? 0) - widget.efectivoEsperado;
    final color = contado == null || diferencia.abs() < 0.005
        ? AppColors.success
        : (diferencia > 0 ? Colors.blue : AppColors.error);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
      },
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Row(
          children: [
            const Icon(Icons.point_of_sale_rounded, color: AppColors.corteIcon),
            const SizedBox(width: 8),
            Flexible(child: Text('Corte del turno #${widget.idCorte}')),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Efectivo esperado en caja:', style: TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                      _fm(widget.efectivoEsperado),
                      key: const ValueKey('arqueo_esperado'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.corteIcon),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _ctrl,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*[.]?\d{0,2}'))],
                decoration: const InputDecoration(
                  labelText: 'Efectivo que hay en caja',
                  prefixText: '\$ ',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _confirmar(),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Diferencia:', style: TextStyle(fontWeight: FontWeight.w500)),
                  Text(
                    contado == null ? '—' : textoDiferencia(diferencia),
                    key: const ValueKey('arqueo_diferencia'),
                    style: TextStyle(fontWeight: FontWeight.bold, color: color),
                  ),
                ],
              ),
              if (contado != null && diferencia.abs() >= 0.005) ...[
                const SizedBox(height: 8),
                Text(
                  diferencia > 0
                      ? 'Se registrará como Entrada de efectivo en el corte del día.'
                      : 'Se registrará como Salida de efectivo en el corte del día.',
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: const TextStyle(color: AppColors.error, fontSize: 12, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar [ESC]')),
          ElevatedButton(
            onPressed: _confirmar,
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.corteIcon, foregroundColor: Colors.white),
            child: const Text('Confirmar y Cerrar Turno'),
          ),
        ],
      ),
    );
  }
}

/// Resumen del corte después de cerrar el turno.
class DialogoResumenCierre extends StatelessWidget {
  final ResultadoCierreTurno resultado;
  final bool sincronizado;

  const DialogoResumenCierre({super.key, required this.resultado, required this.sincronizado});

  @override
  Widget build(BuildContext context) {
    final ajuste = resultado.ajuste;
    Widget fila(String a, String b, {Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(a),
              Text(b, style: TextStyle(fontWeight: FontWeight.bold, color: color)),
            ],
          ),
        );
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: Text('Turno #${resultado.idCorte} cerrado'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            fila('Efectivo esperado:', _fm(resultado.efectivoEsperado)),
            fila('Efectivo en caja:', _fm(resultado.efectivoContado)),
            fila('Diferencia:', textoDiferencia(resultado.diferencia),
                color: ajuste == null
                    ? AppColors.success
                    : (ajuste.tipoMovimiento == 'Entrada' ? Colors.blue : AppColors.error)),
            if (ajuste != null) ...[
              const SizedBox(height: 10),
              Text(
                'Registrado como ${ajuste.tipoMovimiento == 'Entrada' ? 'Entrada' : 'Salida'} de efectivo: '
                '${ajuste.concepto}.',
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              sincronizado
                  ? 'Turno sincronizado con la nube.'
                  : 'Quedan datos pendientes de subir; se enviarán al recuperar conexión.',
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
      actions: [
        ElevatedButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Aceptar'),
        ),
      ],
    );
  }
}
