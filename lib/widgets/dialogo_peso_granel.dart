import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_theme.dart';
import '../models/producto.dart';
import '../services/dispositivos/bascula_service.dart';
import '../services/dispositivos/config_dispositivos.dart';

/// Captura de peso/cantidad al agregar un producto a granel en Ventas (F1).
///
/// - Muestra producto, precio por kg, existencia e importe en vivo.
/// - Si la báscula está habilitada en Configuración, lee el peso al abrir;
///   el botón "Leer Báscula" vuelve a leer en cualquier momento.
/// - Si la báscula no responde, avisa en discreto y deja capturar a mano.
/// - `Enter` agrega (peso > 0); `Esc` cancela. Devuelve la cantidad o `null`.
class DialogoPesoGranel extends StatefulWidget {
  final Producto producto;
  final bool basculaHabilitada;
  final Future<double?> Function() leerPeso;

  const DialogoPesoGranel({
    super.key,
    required this.producto,
    required this.basculaHabilitada,
    required this.leerPeso,
  });

  /// Aviso cuando la báscula no responde.
  static const String avisoSinBascula = 'Báscula no detectada — captura manual';

  /// `true` si el producto se vende a granel.
  static bool esGranel(Producto p) =>
      p.tipoVenta.trim().toLowerCase().contains('granel');

  /// Convierte el texto capturado (punto o coma decimal) a número.
  static double? interpretarCantidad(String texto) =>
      double.tryParse(texto.trim().replaceAll(',', '.'));

  /// Abre el diálogo con la configuración de báscula vigente.
  static Future<double?> mostrar(BuildContext context, Producto producto) async {
    var habilitada = false;
    try {
      habilitada = (await ConfigDispositivos.cargar()).basculaHabilitada;
    } catch (_) {}
    if (!context.mounted) return null;
    return showDialog<double>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DialogoPesoGranel(
        producto: producto,
        basculaHabilitada: habilitada,
        leerPeso: () => BasculaService.instance.leerPeso(),
      ),
    );
  }

  @override
  State<DialogoPesoGranel> createState() => _DialogoPesoGranelState();
}

class _DialogoPesoGranelState extends State<DialogoPesoGranel> {
  final _ctrl = TextEditingController(text: '0.000');
  final _focus = FocusNode();
  bool _leyendo = false;
  bool _editadoAMano = false;
  String? _aviso;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      _seleccionarTodo();
    });
    if (widget.basculaHabilitada) _leer(automatica: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _seleccionarTodo() {
    _ctrl.selection = TextSelection(baseOffset: 0, extentOffset: _ctrl.text.length);
  }

  double get _cantidad => DialogoPesoGranel.interpretarCantidad(_ctrl.text) ?? 0.0;

  Future<void> _leer({bool automatica = false}) async {
    setState(() {
      _leyendo = true;
      _aviso = null;
      _error = null;
    });
    double? peso;
    try {
      peso = await widget.leerPeso();
    } catch (_) {
      peso = null;
    }
    if (!mounted) return;
    setState(() {
      _leyendo = false;
      if (peso != null && peso > 0) {
        // La lectura automática no pisa lo que el cajero ya empezó a escribir.
        if (!automatica || !_editadoAMano) {
          _ctrl.text = peso.toStringAsFixed(3);
          _seleccionarTodo();
        }
      } else {
        _aviso = DialogoPesoGranel.avisoSinBascula;
      }
    });
    _focus.requestFocus();
  }

  void _confirmar() {
    final c = _cantidad;
    if (c <= 0) {
      setState(() => _error = 'Captura un peso o cantidad mayor a 0.');
      _focus.requestFocus();
      _seleccionarTodo();
      return;
    }
    Navigator.pop(context, double.parse(c.toStringAsFixed(3)));
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.producto;
    final existencia = p.usaInventario ? '${p.existencia.toStringAsFixed(3)} kg' : 'N/A';
    final importe = _cantidad * p.precioVenta;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
        const SingleActivator(LogicalKeyboardKey.enter): _confirmar,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): _confirmar,
      },
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.monitor_weight_outlined, color: AppColors.ventasIcon),
            SizedBox(width: 8),
            Text('Venta a Granel'),
          ],
        ),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                p.descripcion,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Text('\$${p.precioVenta.toStringAsFixed(2)} / kg',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  Text('Existencia: $existencia',
                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _ctrl,
                focusNode: _focus,
                autofocus: true,
                textAlign: TextAlign.center,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*[.,]?\d{0,3}'))],
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                decoration: const InputDecoration(
                  labelText: 'Cantidad / Peso (kg)',
                  hintText: '0.000',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) => setState(() {
                  _editadoAMano = true;
                  _error = null;
                }),
                onSubmitted: (_) => _confirmar(),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('Importe:', style: TextStyle(fontSize: 14)),
                  const Spacer(),
                  Text(
                    '\$${importe.toStringAsFixed(2)}',
                    key: const ValueKey('importe_granel'),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.ventasIcon),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _leyendo ? null : () => _leer(),
                    icon: _leyendo
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.scale_outlined, size: 18),
                    label: const Text('Leer Báscula'),
                  ),
                  const SizedBox(width: 10),
                  if (_aviso != null)
                    Expanded(
                      child: Text(
                        _aviso!,
                        style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                      ),
                    ),
                ],
              ),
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
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.ventasIcon, foregroundColor: Colors.white),
            child: const Text('Agregar [ENTER]'),
          ),
        ],
      ),
    );
  }
}
