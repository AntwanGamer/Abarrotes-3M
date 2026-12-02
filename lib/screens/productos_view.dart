import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_theme.dart';
import '../models/departamento.dart';
import '../models/permisos_ventanas.dart';
import '../models/producto.dart';
import '../models/promocion.dart';
import '../repositories/auth_repository.dart';
import '../repositories/catalogos_repository.dart';
import '../repositories/productos_repository.dart';
import '../services/product_export_service.dart';
import '../services/product_import_parser.dart';
import '../utils/precios.dart';

/// Vista del módulo de Productos (estilo Eleventa).
/// Incluye las 8 sub-pestañas conectadas a PostgreSQL local (Offline-First).
class ProductosView extends StatefulWidget {
  const ProductosView({super.key});

  @override
  State<ProductosView> createState() => _ProductosViewState();
}

class _ProductosViewState extends State<ProductosView> {
  final _prodRepo = ProductosRepository.instance;
  final _catRepo = CatalogosRepository.instance;

  String _subOpcion = 'Nuevo';
  Producto? _productoAModificar;
  List<Departamento> _departamentos = [];

  @override
  void initState() {
    super.initState();
    _cargarDepartamentos();
  }

  Future<void> _cargarDepartamentos() async {
    try {
      final deptos = await _catRepo.obtenerDepartamentos();
      if (mounted) setState(() => _departamentos = deptos);
    } catch (_) {}
  }

  bool get _puedeEditar => AuthRepository.instance.tieneAcceso(PermisosVentanas.inventarioEditarKey);

  void _irAModificar(Producto p) {
    setState(() {
      _productoAModificar = p;
      _subOpcion = 'Modificar';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // 1. Barra horizontal de sub-pestañas
        _buildBarraSubOpciones(),

        // 2. Contenido de la sub-pestaña seleccionada
        Expanded(
          child: Container(color: const Color(0xFFF8FAFC), child: _buildContenido()),
        ),
      ],
    );
  }

  Widget _buildBarraSubOpciones() {
    return Container(
      height: 48,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: [
          if (_puedeEditar) ...[
            _buildBotonTab('Nuevo', Icons.add_circle_outline_rounded),
            const SizedBox(width: 6),
            _buildBotonTab('Modificar', Icons.edit_outlined),
            const SizedBox(width: 6),
            _buildBotonTab('Eliminar', Icons.delete_outline_rounded),
            const SizedBox(width: 6),
            _buildBotonTab('Restaurar', Icons.restore_from_trash_rounded),
            const SizedBox(width: 6),
          ],
          _buildBotonTab('Departamentos', Icons.folder_outlined),
          const SizedBox(width: 6),
          _buildBotonTab('Ventas por Periodo', Icons.insert_chart_outlined_rounded),
          const SizedBox(width: 6),
          _buildBotonTab('Promociones', Icons.star_border_rounded),
          const SizedBox(width: 6),
          if (_puedeEditar) ...[_buildBotonTab('Importar', Icons.file_download_outlined), const SizedBox(width: 6)],
          _buildBotonTab('Catálogo', Icons.menu_book_outlined),
        ],
      ),
    );
  }

  Widget _buildBotonTab(String titulo, IconData icono) {
    final activo = _subOpcion == titulo;
    return InkWell(
      onTap: () => setState(() => _subOpcion = titulo),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: activo ? const Color(0xFFFEF3C7) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: activo ? const Color(0xFFF59E0B) : const Color(0xFFE2E8F0), width: activo ? 1.5 : 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icono, size: 16, color: activo ? const Color(0xFFB45309) : AppColors.textSecondary),
            const SizedBox(width: 6),
            Text(
              titulo,
              style: TextStyle(
                fontSize: 12,
                fontWeight: activo ? FontWeight.bold : FontWeight.w500,
                color: activo ? const Color(0xFFB45309) : AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContenido() {
    switch (_subOpcion) {
      case 'Nuevo':
        return _FormularioProducto(departamentos: _departamentos, onGuardado: () => setState(() => _subOpcion = 'Catálogo'));
      case 'Modificar':
        return _PestanaModificar(
          productoInicial: _productoAModificar,
          departamentos: _departamentos,
          onGuardado: () => setState(() {
            _productoAModificar = null;
            _subOpcion = 'Catálogo';
          }),
        );
      case 'Eliminar':
        return _PestanaEliminar(onEliminado: () => setState(() => _subOpcion = 'Catálogo'));
      case 'Restaurar':
        return _PestanaRestaurar(onDepartamentosCambiados: _cargarDepartamentos);
      case 'Departamentos':
        return _PestanaDepartamentos(departamentos: _departamentos, onDepartamentosCambiados: _cargarDepartamentos);
      case 'Ventas por Periodo':
        return _PestanaVentasPeriodo(departamentos: _departamentos);
      case 'Promociones':
        return const _PestanaPromociones();
      case 'Importar':
        return _PestanaImportarCSV(
          onImportado: () {
            _cargarDepartamentos();
            setState(() => _subOpcion = 'Catálogo');
          },
        );
      case 'Catálogo':
      default:
        return _PestanaCatalogo(departamentos: _departamentos, onEditar: _irAModificar);
    }
  }
}

// =============================================================================
// FORMULARIO REUTILIZABLE DE PRODUCTO (NUEVO / MODIFICAR)
// =============================================================================
class _FormularioProducto extends StatefulWidget {
  final Producto? producto;
  final List<Departamento> departamentos;
  final VoidCallback onGuardado;

  const _FormularioProducto({super.key, this.producto, required this.departamentos, required this.onGuardado});

  @override
  State<_FormularioProducto> createState() => _FormularioProductoState();
}

class _FormularioProductoState extends State<_FormularioProducto> {
  final _codigoCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _costoCtrl = TextEditingController();
  final _gananciaCtrl = TextEditingController();
  final _ventaCtrl = TextEditingController();
  final _mayoreoCtrl = TextEditingController();
  final _cantMayoreoCtrl = TextEditingController();
  final _existenciaCtrl = TextEditingController();
  final _minCtrl = TextEditingController();
  final _maxCtrl = TextEditingController();
  final _tasaIvaCtrl = TextEditingController();

  // Cadena de FocusNodes para navegación secuencial con Enter (Eleventa)
  final _focusCodigo = FocusNode();
  final _focusDesc = FocusNode();
  final _focusDepto = FocusNode();
  final _focusTipoVenta = FocusNode();
  final _focusCosto = FocusNode();
  final _focusGanancia = FocusNode();
  final _focusVenta = FocusNode();
  final _focusMayoreo = FocusNode();
  final _focusCantMayoreo = FocusNode();
  final _focusUsaInv = FocusNode();
  final _focusExistencia = FocusNode();
  final _focusMin = FocusNode();
  final _focusMax = FocusNode();
  final _focusAplicaIva = FocusNode();
  final _focusGuardar = FocusNode();

  String _tipoVenta = 'Unidad'; // 'Unidad' | 'Granel'
  int? _idDepartamento;
  bool _usaInventario = true;
  bool _aplicaIva = false;
  bool _guardando = false;

  @override
  void initState() {
    super.initState();

    // Auto-selección completa de texto al recibir foco para campos numéricos
    _conectarAutoSelect(_focusCosto, _costoCtrl);
    _conectarAutoSelect(_focusGanancia, _gananciaCtrl);
    _conectarAutoSelect(_focusVenta, _ventaCtrl);
    _conectarAutoSelect(_focusMayoreo, _mayoreoCtrl);
    _conectarAutoSelect(_focusCantMayoreo, _cantMayoreoCtrl);
    _conectarAutoSelect(_focusExistencia, _existenciaCtrl);
    _conectarAutoSelect(_focusMin, _minCtrl);
    _conectarAutoSelect(_focusMax, _maxCtrl);
    _conectarAutoSelect(_focusAplicaIva, _tasaIvaCtrl);

    final p = widget.producto;
    if (p != null) {
      _codigoCtrl.text = p.codigoBarras;
      _descCtrl.text = p.descripcion;
      _costoCtrl.text = p.precioCosto.toStringAsFixed(2);
      _ventaCtrl.text = p.precioVenta.toStringAsFixed(2);
      _gananciaCtrl.text = gananciaDesdeTextos(_costoCtrl.text, _ventaCtrl.text) ?? gananciaPorDefectoTexto;
      _mayoreoCtrl.text = (p.precioMayoreo ?? 0.0).toStringAsFixed(2);
      _cantMayoreoCtrl.text = (p.cantidadMayoreo ?? 0.0).toStringAsFixed(0);
      _existenciaCtrl.text = p.existencia.toStringAsFixed(3);
      _minCtrl.text = p.inventarioMinimo.toStringAsFixed(3);
      _maxCtrl.text = p.inventarioMaximo.toStringAsFixed(3);
      _tipoVenta = p.tipoVenta;
      _idDepartamento = p.idDepartamento;
      _usaInventario = p.usaInventario;
      _aplicaIva = p.aplicaIva;
      _tasaIvaCtrl.text = p.tasaIva.toStringAsFixed(2);
    } else {
      _gananciaCtrl.text = gananciaPorDefectoTexto;
      if (widget.departamentos.isNotEmpty) {
        _idDepartamento = widget.departamentos.first.idDepartamento;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusCodigo.requestFocus();
      });
    }
  }

  void _conectarAutoSelect(FocusNode node, TextEditingController ctrl) {
    node.addListener(() {
      if (node.hasFocus && ctrl.text.isNotEmpty) {
        ctrl.selection = TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
      }
    });
  }

  @override
  void dispose() {
    _codigoCtrl.dispose();
    _descCtrl.dispose();
    _costoCtrl.dispose();
    _gananciaCtrl.dispose();
    _ventaCtrl.dispose();
    _mayoreoCtrl.dispose();
    _cantMayoreoCtrl.dispose();
    _existenciaCtrl.dispose();
    _minCtrl.dispose();
    _maxCtrl.dispose();
    _tasaIvaCtrl.dispose();

    _focusCodigo.dispose();
    _focusDesc.dispose();
    _focusDepto.dispose();
    _focusTipoVenta.dispose();
    _focusCosto.dispose();
    _focusGanancia.dispose();
    _focusVenta.dispose();
    _focusMayoreo.dispose();
    _focusCantMayoreo.dispose();
    _focusUsaInv.dispose();
    _focusExistencia.dispose();
    _focusMin.dispose();
    _focusMax.dispose();
    _focusAplicaIva.dispose();
    _focusGuardar.dispose();

    super.dispose();
  }

  void _limpiarFormularioNuevo() {
    _codigoCtrl.clear();
    _descCtrl.clear();
    _costoCtrl.clear();
    _gananciaCtrl.text = gananciaPorDefectoTexto;
    _ventaCtrl.clear();
    _mayoreoCtrl.clear();
    _cantMayoreoCtrl.clear();
    _existenciaCtrl.clear();
    _minCtrl.clear();
    _maxCtrl.clear();
    _tasaIvaCtrl.clear();
    _tipoVenta = 'Unidad';
    _usaInventario = true;
    _aplicaIva = false;
    if (widget.departamentos.isNotEmpty) {
      _idDepartamento = widget.departamentos.first.idDepartamento;
    }
    _focusCodigo.requestFocus();
  }

  /// Costo o Ganancia cambiaron → recalcula Precio Venta (ganancia vacía = 20 %).
  /// Se asigna `.text` por código, que no dispara `onChanged`: no hay bucles.
  void _calcularVenta() {
    final venta = precioVentaDesdeTextos(_costoCtrl.text, _gananciaCtrl.text);
    if (venta != null) _ventaCtrl.text = venta;
  }

  /// Precio Venta cambió a mano → recalcula Ganancia (sólo si el costo es mayor a 0).
  void _calcularGanancia() {
    final g = gananciaDesdeTextos(_costoCtrl.text, _ventaCtrl.text);
    if (g != null) _gananciaCtrl.text = g;
  }

  /// Después de Tipo de venta: a Existencia si usa inventario; si no, al botón Guardar.
  void _despuesDeTipoVenta() {
    if (_usaInventario) {
      _focusExistencia.requestFocus();
    } else {
      _focusGuardar.requestFocus();
    }
  }

  Future<void> _guardar() async {
    final codigo = _codigoCtrl.text.trim();
    final desc = _descCtrl.text.trim();
    if (codigo.isEmpty || desc.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Código de barras y descripción son obligatorios'), backgroundColor: AppColors.error));
      _focusCodigo.requestFocus();
      return;
    }

    final deptoId = _idDepartamento ?? (widget.departamentos.isNotEmpty ? widget.departamentos.first.idDepartamento : 1);
    final costo = double.tryParse(_costoCtrl.text.trim()) ?? 0.0;
    final venta = double.tryParse(_ventaCtrl.text.trim()) ?? 0.0;
    final mayoreo = double.tryParse(_mayoreoCtrl.text.trim());
    final cantMayoreo = double.tryParse(_cantMayoreoCtrl.text.trim());
    final existencia = double.tryParse(_existenciaCtrl.text.trim()) ?? 0.0;
    final min = double.tryParse(_minCtrl.text.trim()) ?? 0.0;
    final max = double.tryParse(_maxCtrl.text.trim()) ?? 0.0;
    final tasaIva = double.tryParse(_tasaIvaCtrl.text.trim()) ?? 16.0;

    setState(() => _guardando = true);
    try {
      if (widget.producto == null) {
        if (await ProductosRepository.instance.existeCodigoBarras(codigo)) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Ya existe un producto con ese código de barras.'),
                backgroundColor: AppColors.error,
              ),
            );
          }
          return;
        }

        // CREAR
        await ProductosRepository.instance.crear(
          codigoBarras: codigo,
          descripcion: desc,
          precioCosto: costo,
          precioVenta: venta,
          precioMayoreo: (mayoreo != null && mayoreo > 0) ? mayoreo : null,
          cantidadMayoreo: (cantMayoreo != null && cantMayoreo > 0) ? cantMayoreo : null,
          existencia: existencia,
          inventarioMinimo: min,
          inventarioMaximo: max,
          usaInventario: _usaInventario,
          tipoVenta: _tipoVenta,
          aplicaIva: _aplicaIva,
          tasaIva: _aplicaIva ? tasaIva : 0.0,
          idDepartamento: deptoId,
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Producto "$desc" creado exitosamente.'), backgroundColor: Colors.green.shade700));
          _limpiarFormularioNuevo();
        }
      } else {
        // ACTUALIZAR
        final actualizado = Producto(
          idProducto: widget.producto!.idProducto,
          codigoBarras: codigo,
          descripcion: desc,
          idDepartamento: deptoId,
          tipoVenta: _tipoVenta,
          precioCosto: costo,
          precioVenta: venta,
          precioMayoreo: (mayoreo != null && mayoreo > 0) ? mayoreo : null,
          cantidadMayoreo: (cantMayoreo != null && cantMayoreo > 0) ? cantMayoreo : null,
          usaInventario: _usaInventario,
          existencia: existencia,
          inventarioMinimo: min,
          inventarioMaximo: max,
          aplicaIva: _aplicaIva,
          tasaIva: _aplicaIva ? tasaIva : 0.0,
          estatus: widget.producto!.estatus,
          fechaRegistro: widget.producto!.fechaRegistro,
          fechaActualizacion: DateTime.now(),
          uuidSync: widget.producto!.uuidSync,
          sincronizado: false,
        );
        await ProductosRepository.instance.actualizar(actualizado);
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Producto "$desc" actualizado exitosamente.'), backgroundColor: Colors.green.shade700));
        }
      }
      widget.onGuardado();
    } catch (e) {
      if (mounted) {
        setState(() => _guardando = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error al guardar: $e'), backgroundColor: AppColors.error));
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.producto == null ? 'NUEVO PRODUCTO' : 'MODIFICAR PRODUCTO #${widget.producto!.idProducto}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFFD97706), letterSpacing: 1.1),
          ),
          const SizedBox(height: 12),

          Card(
            elevation: 2,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 1. Código de barras
                  _buildFila(
                    'Código de Barras *',
                    SizedBox(
                      width: 280,
                      child: TextField(
                        controller: _codigoCtrl,
                        focusNode: _focusCodigo,
                        autofocus: widget.producto == null,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.qr_code_scanner_rounded),
                          hintText: 'Ej. 7501055312345',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onSubmitted: (_) => _focusDesc.requestFocus(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 2. Descripción
                  _buildFila(
                    'Descripción *',
                    SizedBox(
                      width: 480,
                      child: TextField(
                        controller: _descCtrl,
                        focusNode: _focusDesc,
                        decoration: const InputDecoration(hintText: 'Ej. Coca Cola 600ml Desechable', border: OutlineInputBorder(), isDense: true),
                        onSubmitted: (_) => _focusCosto.requestFocus(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 3. Costo y Ganancia (Enter avanza al siguiente)
                  _buildFila(
                    'Precio Costo',
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 140,
                          child: TextField(
                            controller: _costoCtrl,
                            focusNode: _focusCosto,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(prefixText: '\$ ', hintText: '0.00', border: OutlineInputBorder(), isDense: true),
                            onChanged: (_) => _calcularVenta(),
                            onSubmitted: (_) => _focusGanancia.requestFocus(),
                          ),
                        ),
                        const SizedBox(width: 20),
                        const Text('Ganancia:', style: TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 100,
                          child: TextField(
                            controller: _gananciaCtrl,
                            focusNode: _focusGanancia,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(suffixText: '%', hintText: '20.00', border: OutlineInputBorder(), isDense: true),
                            onChanged: (_) => _calcularVenta(),
                            onSubmitted: (_) => _focusVenta.requestFocus(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 4. Precio Venta
                  _buildFila(
                    'Precio Venta *',
                    SizedBox(
                      width: 140,
                      child: TextField(
                        controller: _ventaCtrl,
                        focusNode: _focusVenta,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(prefixText: '\$ ', hintText: '0.00', border: OutlineInputBorder(), isDense: true),
                        onChanged: (_) => _calcularGanancia(),
                        onSubmitted: (_) => _focusMayoreo.requestFocus(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 5. Mayoreo (Enter: Precio Mayoreo → A partir de → Departamento)
                  _buildFila(
                    'Precio Mayoreo',
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 140,
                          child: TextField(
                            controller: _mayoreoCtrl,
                            focusNode: _focusMayoreo,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(prefixText: '\$ ', hintText: '0.00', border: OutlineInputBorder(), isDense: true),
                            onSubmitted: (_) => _focusCantMayoreo.requestFocus(),
                          ),
                        ),
                        const SizedBox(width: 20),
                        const Text('A partir de:', style: TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 100,
                          child: TextField(
                            controller: _cantMayoreoCtrl,
                            focusNode: _focusCantMayoreo,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(hintText: 'Cant.', border: OutlineInputBorder(), isDense: true),
                            onSubmitted: (_) => _focusDepto.requestFocus(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 6. Departamento (Navegable 100% con teclado: Flecha Arriba / Flecha Abajo y Enter)
                  _buildFila(
                    'Departamento',
                    Focus(
                      focusNode: _focusDepto,
                      onKeyEvent: (node, event) {
                        if (event is! KeyDownEvent) return KeyEventResult.ignored;

                        if (event.logicalKey == LogicalKeyboardKey.enter ||
                            event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                            event.logicalKey == LogicalKeyboardKey.tab) {
                          _focusTipoVenta.requestFocus();
                          return KeyEventResult.handled;
                        }

                        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                          if (widget.departamentos.isNotEmpty) {
                            final currentIndex = widget.departamentos.indexWhere((d) => d.idDepartamento == _idDepartamento);
                            final nextIndex = (currentIndex + 1) % widget.departamentos.length;
                            setState(() => _idDepartamento = widget.departamentos[nextIndex].idDepartamento);
                          }
                          return KeyEventResult.handled;
                        } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                          if (widget.departamentos.isNotEmpty) {
                            final currentIndex = widget.departamentos.indexWhere((d) => d.idDepartamento == _idDepartamento);
                            final prevIndex = (currentIndex - 1 + widget.departamentos.length) % widget.departamentos.length;
                            setState(() => _idDepartamento = widget.departamentos[prevIndex].idDepartamento);
                          }
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Container(
                        width: 280,
                        height: 42,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          border: Border.all(color: _focusDepto.hasFocus ? const Color(0xFFD97706) : Colors.grey.shade400, width: _focusDepto.hasFocus ? 2 : 1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<int>(
                            value: _idDepartamento,
                            isExpanded: true,
                            focusNode: FocusNode(skipTraversal: true),
                            hint: const Text('Seleccionar departamento [↑/↓]'),
                            items: widget.departamentos.map((d) => DropdownMenuItem(value: d.idDepartamento, child: Text(d.nombreDepartamento))).toList(),
                            onChanged: (v) {
                              setState(() => _idDepartamento = v);
                              _focusTipoVenta.requestFocus();
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 7. Tipo de venta (Flechas Izq/Der; Enter pasa a Existencia, o a Guardar si no usa inventario)
                  _buildFila(
                    'Tipo de venta',
                    Focus(
                      focusNode: _focusTipoVenta,
                      onKeyEvent: (node, event) {
                        if (event is! KeyDownEvent) return KeyEventResult.ignored;

                        if (event.logicalKey == LogicalKeyboardKey.enter ||
                            event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                            event.logicalKey == LogicalKeyboardKey.tab) {
                          _despuesDeTipoVenta();
                          return KeyEventResult.handled;
                        }

                        if (event.logicalKey == LogicalKeyboardKey.arrowLeft || event.logicalKey == LogicalKeyboardKey.arrowUp) {
                          setState(() => _tipoVenta = 'Unidad');
                          return KeyEventResult.handled;
                        } else if (event.logicalKey == LogicalKeyboardKey.arrowRight || event.logicalKey == LogicalKeyboardKey.arrowDown) {
                          setState(() => _tipoVenta = 'Granel');
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        decoration: BoxDecoration(
                          border: Border.all(color: _focusTipoVenta.hasFocus ? const Color(0xFFD97706) : Colors.transparent, width: 1.5),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Radio<String>(
                              value: 'Unidad',
                              groupValue: _tipoVenta,
                              onChanged: (v) {
                                setState(() => _tipoVenta = v!);
                                _despuesDeTipoVenta();
                              },
                            ),
                            const Text('Por Unidad/Pza [←]'),
                            const SizedBox(width: 20),
                            Radio<String>(
                              value: 'Granel',
                              groupValue: _tipoVenta,
                              onChanged: (v) {
                                setState(() => _tipoVenta = v!);
                                _despuesDeTipoVenta();
                              },
                            ),
                            const Text('A Granel [→]'),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 8. Sección Control de Inventario
                  KeyboardListener(
                    focusNode: _focusUsaInv,
                    onKeyEvent: (e) {
                      if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.enter) {
                        if (_usaInventario) {
                          _focusExistencia.requestFocus();
                        } else {
                          _focusAplicaIva.requestFocus();
                        }
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFFDE68A)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Checkbox(
                                value: _usaInventario,
                                onChanged: (v) {
                                  setState(() => _usaInventario = v ?? true);
                                  if (_usaInventario) {
                                    _focusExistencia.requestFocus();
                                  } else {
                                    _focusAplicaIva.requestFocus();
                                  }
                                },
                              ),
                              const Text(
                                'Este producto utiliza control de Inventario',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF92400E)),
                              ),
                            ],
                          ),
                          if (_usaInventario) ...[
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                const SizedBox(width: 32),
                                const Text('Existencia actual: ', style: TextStyle(fontWeight: FontWeight.w600)),
                                SizedBox(
                                  width: 90,
                                  child: TextField(
                                    controller: _existenciaCtrl,
                                    focusNode: _focusExistencia,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: const InputDecoration(hintText: '0', border: OutlineInputBorder(), isDense: true),
                                    onSubmitted: (_) => _focusMin.requestFocus(),
                                  ),
                                ),
                                const SizedBox(width: 20),
                                const Text('Mínimo: ', style: TextStyle(fontWeight: FontWeight.w600)),
                                SizedBox(
                                  width: 80,
                                  child: TextField(
                                    controller: _minCtrl,
                                    focusNode: _focusMin,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: const InputDecoration(hintText: '0', border: OutlineInputBorder(), isDense: true),
                                    onSubmitted: (_) => _focusMax.requestFocus(),
                                  ),
                                ),
                                const SizedBox(width: 20),
                                const Text('Máximo: ', style: TextStyle(fontWeight: FontWeight.w600)),
                                SizedBox(
                                  width: 80,
                                  child: TextField(
                                    controller: _maxCtrl,
                                    focusNode: _focusMax,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: const InputDecoration(hintText: '0', border: OutlineInputBorder(), isDense: true),
                                    // Máximo es el último campo: Enter guarda directamente.
                                    onSubmitted: (_) {
                                      if (!_guardando) _guardar();
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 9. IVA (Enter avanza al botón Guardar)
                  _buildFila(
                    'Impuestos',
                    KeyboardListener(
                      focusNode: _focusAplicaIva,
                      onKeyEvent: (e) {
                        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.enter) {
                          _focusGuardar.requestFocus();
                        }
                      },
                      child: Row(
                        children: [
                          Checkbox(
                            value: _aplicaIva,
                            onChanged: (v) {
                              setState(() => _aplicaIva = v ?? false);
                              _focusGuardar.requestFocus();
                            },
                          ),
                          const Text('Aplica IVA'),
                          if (_aplicaIva) ...[
                            const SizedBox(width: 16),
                            const Text('Tasa:'),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 80,
                              child: TextField(
                                controller: _tasaIvaCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(hintText: '16.00', suffixText: '%', border: OutlineInputBorder(), isDense: true),
                                onSubmitted: (_) => _focusGuardar.requestFocus(),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),

                  // 10. Botón Guardar Producto (Foco y Enter directo)
                  Align(
                    alignment: Alignment.centerRight,
                    child: ElevatedButton.icon(
                      focusNode: _focusGuardar,
                      onPressed: _guardando ? null : _guardar,
                      icon: _guardando
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                          : const Icon(Icons.save),
                      label: Text(widget.producto == null ? 'Guardar Producto [ENTER]' : 'Guardar Cambios [ENTER]'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFD97706),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFila(String label, Widget campo) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 140,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: Color(0xFF334155)),
          ),
        ),
        const SizedBox(width: 16),
        campo,
      ],
    );
  }
}

// =============================================================================
// 2. SUB-PESTAÑA: MODIFICAR
// =============================================================================
class _PestanaModificar extends StatefulWidget {
  final Producto? productoInicial;
  final List<Departamento> departamentos;
  final VoidCallback onGuardado;

  const _PestanaModificar({this.productoInicial, required this.departamentos, required this.onGuardado});

  @override
  State<_PestanaModificar> createState() => _PestanaModificarState();
}

class _PestanaModificarState extends State<_PestanaModificar> {
  final _busquedaCtrl = TextEditingController();
  Producto? _producto;
  bool _buscando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _producto = widget.productoInicial;
    if (_producto != null) {
      _busquedaCtrl.text = _producto!.codigoBarras;
    }
  }

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  Future<void> _buscar(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    setState(() {
      _buscando = true;
      _error = null;
    });

    try {
      Producto? p = await ProductosRepository.instance.buscarPorCodigo(q);
      if (p == null) {
        final list = await ProductosRepository.instance.buscarPorDescripcion(q);
        if (list.isNotEmpty) p = list.first;
      }

      setState(() {
        _buscando = false;
        _producto = p;
        if (p == null) _error = 'No se encontró ningún producto con ese criterio.';
      });
    } catch (e) {
      setState(() {
        _buscando = false;
        _error = 'Error: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Buscador superior
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Row(
            children: [
              SizedBox(
                width: 360,
                child: TextField(
                  controller: _busquedaCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Buscar producto a modificar',
                    hintText: 'Ingresa código o descripción...',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: _buscar,
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: () => _buscar(_busquedaCtrl.text),
                icon: const Icon(Icons.search),
                label: const Text('Cargar'),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706), foregroundColor: Colors.white),
              ),
            ],
          ),
        ),
        const Divider(height: 1),

        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _error!,
              style: const TextStyle(color: AppColors.error, fontWeight: FontWeight.bold),
            ),
          ),

        Expanded(
          child: _producto == null
              ? const Center(child: Text('Busca un producto por código o descripción para cargar su formulario de edición.'))
              : _FormularioProducto(
                  key: ValueKey(_producto!.idProducto),
                  producto: _producto,
                  departamentos: widget.departamentos,
                  onGuardado: widget.onGuardado,
                ),
        ),
      ],
    );
  }
}

// =============================================================================
// 3. SUB-PESTAÑA: ELIMINAR (BAJA LÓGICA)
// =============================================================================
class _PestanaEliminar extends StatefulWidget {
  final VoidCallback onEliminado;
  const _PestanaEliminar({required this.onEliminado});

  @override
  State<_PestanaEliminar> createState() => _PestanaEliminarState();
}

class _PestanaEliminarState extends State<_PestanaEliminar> {
  final _busquedaCtrl = TextEditingController();
  Producto? _producto;
  bool _eliminando = false;
  String? _error;

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  Future<void> _buscar(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    setState(() => _error = null);

    try {
      Producto? p = await ProductosRepository.instance.buscarPorCodigo(q);
      if (p == null) {
        final list = await ProductosRepository.instance.buscarPorDescripcion(q);
        if (list.isNotEmpty) p = list.first;
      }
      setState(() {
        _producto = p;
        if (p == null) _error = 'Producto no encontrado';
      });
    } catch (e) {
      setState(() => _error = 'Error: $e');
    }
  }

  Future<void> _confirmarEliminar() async {
    if (_producto == null) return;
    final confirmado = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: AppColors.error),
            SizedBox(width: 8),
            Text('Confirmar Baja de Producto'),
          ],
        ),
        content: Text(
          '¿Estás seguro de dar de baja lógica al producto "${_producto!.descripcion}" (Código: ${_producto!.codigoBarras})?\n\n'
          'No se borrarán sus ventas históricas, pero ya no aparecerá en el Punto de Venta.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
            child: const Text('Sí, Dar de Baja'),
          ),
        ],
      ),
    );

    if (confirmado == true) {
      setState(() => _eliminando = true);
      try {
        await ProductosRepository.instance.eliminar(_producto!.idProducto);
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Producto "${_producto!.descripcion}" dado de baja.'), backgroundColor: Colors.orange.shade800));
          widget.onEliminado();
        }
      } catch (e) {
        if (mounted) {
          setState(() => _eliminando = false);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error al eliminar: $e'), backgroundColor: AppColors.error));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Card(
            elevation: 2,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.delete_forever_rounded, color: AppColors.error, size: 24),
                      SizedBox(width: 8),
                      Text(
                        'DAR DE BAJA UN PRODUCTO',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.error),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text('Busca el producto para verificar sus datos antes de retirarlo del catálogo activo.'),
                  const Divider(height: 24),

                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _busquedaCtrl,
                          autofocus: true,
                          decoration: const InputDecoration(
                            labelText: 'Código de barras o descripción',
                            prefixIcon: Icon(Icons.search),
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          onSubmitted: _buscar,
                        ),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton(
                        onPressed: () => _buscar(_busquedaCtrl.text),
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
                        child: const Text('Buscar'),
                      ),
                    ],
                  ),

                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: const TextStyle(color: AppColors.error, fontWeight: FontWeight.bold),
                    ),
                  ],

                  if (_producto != null) ...[
                    const SizedBox(height: 24),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFFECACA)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_producto!.descripcion, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 6),
                          Text('Código: ${_producto!.codigoBarras}'),
                          Text('Precio de venta: \$${_producto!.precioVenta.toStringAsFixed(2)}'),
                          Text('Existencia actual: ${_producto!.usaInventario ? _producto!.existencia.toStringAsFixed(3) : 'N/A'}'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        onPressed: _eliminando ? null : _confirmarEliminar,
                        icon: const Icon(Icons.delete_outline),
                        label: Text(_eliminando ? 'Eliminando...' : 'Dar de Baja Producto'),
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// 3b. SUB-PESTAÑA: RESTAURAR (departamentos y productos dados de baja)
// =============================================================================
class _PestanaRestaurar extends StatefulWidget {
  final Future<void> Function() onDepartamentosCambiados;

  const _PestanaRestaurar({required this.onDepartamentosCambiados});

  @override
  State<_PestanaRestaurar> createState() => _PestanaRestaurarState();
}

class _PestanaRestaurarState extends State<_PestanaRestaurar> {
  final _busquedaCtrl = TextEditingController();
  List<Departamento> _departamentos = [];
  List<ProductoConDepartamento> _productos = [];
  bool _cargando = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final deptos = await CatalogosRepository.instance.obtenerDepartamentosInactivos();
      final prods = await ProductosRepository.instance.obtenerInactivos(busqueda: _busquedaCtrl.text);
      if (!mounted) return;
      setState(() {
        _departamentos = deptos;
        _productos = prods;
        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudieron cargar los registros dados de baja: $e';
        _cargando = false;
      });
    }
  }

  void _mensaje(String texto, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(texto),
      backgroundColor: error ? AppColors.error : Colors.green.shade700,
    ));
  }

  Future<void> _restaurarDepartamento(Departamento d) async {
    try {
      await CatalogosRepository.instance.restaurarDepartamento(d.idDepartamento);
      await widget.onDepartamentosCambiados();
      _mensaje('Departamento "${d.nombreDepartamento}" restaurado (ACTIVO).');
      await _cargar();
    } catch (e) {
      _mensaje('No se pudo restaurar el departamento: $e', error: true);
    }
  }

  Future<void> _restaurarProducto(ProductoConDepartamento item) async {
    try {
      await ProductosRepository.instance.restaurar(item.producto.idProducto);
      _mensaje('Producto "${item.producto.descripcion}" restaurado (ACTIVO).');
      await _cargar();
    } catch (e) {
      _mensaje('No se pudo restaurar el producto: $e', error: true);
    }
  }

  Widget _chipInactivo() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFFFEE2E2),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: const Color(0xFFFCA5A5)),
        ),
        child: const Text(
          'INACTIVO',
          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFFB91C1C)),
        ),
      );

  Widget _botonRestaurar(VoidCallback onPressed) => OutlinedButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.restore_rounded, size: 16),
        label: const Text('Restaurar'),
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.green.shade800,
          side: BorderSide(color: Colors.green.shade300),
          visualDensity: VisualDensity.compact,
        ),
      );

  Widget _titulo(IconData icono, String texto, int cantidad) => Row(
        children: [
          Icon(icono, size: 18, color: const Color(0xFF475569)),
          const SizedBox(width: 8),
          Text('$texto ($cantidad)',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF334155))),
        ],
      );

  Widget _vacio(String texto) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Center(
          child: Text(texto, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontStyle: FontStyle.italic)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (_cargando) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Text(_error!, style: const TextStyle(color: AppColors.error)));
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'RESTAURAR DEPARTAMENTOS Y PRODUCTOS',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFFD97706), letterSpacing: 1.1),
          ),
          const SizedBox(height: 4),
          const Text(
            'Registros dados de baja (estatus INACTIVO). Al restaurarlos vuelven a estatus ACTIVO.',
            style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 20),

          // Departamentos
          _titulo(Icons.folder_off_outlined, 'Departamentos dados de baja', _departamentos.length),
          const SizedBox(height: 4),
          const Text(
            'Al darse de baja, sus productos pasaron a "Sin Departamento"; restaurar el departamento no los regresa.',
            style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 8),
          _departamentos.isEmpty
              ? _vacio('- No hay departamentos dados de baja -')
              : Card(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final d in _departamentos)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.folder_outlined, color: Color(0xFF64748B)),
                          title: Text(d.nombreDepartamento),
                          subtitle: _filaChip(),
                          trailing: _botonRestaurar(() => _restaurarDepartamento(d)),
                        ),
                    ],
                  ),
                ),
          const SizedBox(height: 24),

          // Productos
          _titulo(Icons.inventory_2_outlined, 'Productos dados de baja', _productos.length),
          const SizedBox(height: 8),
          SizedBox(
            width: 420,
            child: TextField(
              controller: _busquedaCtrl,
              decoration: InputDecoration(
                hintText: 'Buscar por descripción o código de barras',
                prefixIcon: const Icon(Icons.search_rounded),
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: IconButton(
                  tooltip: 'Buscar',
                  icon: const Icon(Icons.arrow_forward_rounded),
                  onPressed: _cargar,
                ),
              ),
              onSubmitted: (_) => _cargar(),
            ),
          ),
          const SizedBox(height: 8),
          _productos.isEmpty
              ? _vacio(_busquedaCtrl.text.trim().isEmpty
                  ? '- No hay productos dados de baja -'
                  : '- Ningún producto dado de baja coincide con la búsqueda -')
              : Card(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final item in _productos)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.inventory_2_outlined, color: Color(0xFF64748B)),
                          title: Text(item.producto.descripcion),
                          subtitle: Row(
                            children: [
                              _chipInactivo(),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  '${item.producto.codigoBarras} · ${item.nombreDepartamento}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                              ),
                            ],
                          ),
                          trailing: _botonRestaurar(() => _restaurarProducto(item)),
                        ),
                    ],
                  ),
                ),
        ],
      ),
    );
  }

  Widget _filaChip() => Align(alignment: Alignment.centerLeft, child: _chipInactivo());
}

// =============================================================================
// 4. SUB-PESTAÑA: DEPARTAMENTOS
// =============================================================================
class _PestanaDepartamentos extends StatefulWidget {
  final List<Departamento> departamentos;
  final VoidCallback onDepartamentosCambiados;

  const _PestanaDepartamentos({required this.departamentos, required this.onDepartamentosCambiados});

  @override
  State<_PestanaDepartamentos> createState() => _PestanaDepartamentosState();
}

class _PestanaDepartamentosState extends State<_PestanaDepartamentos> {
  final _nombreCtrl = TextEditingController();
  Departamento? _departamentoEnEdicion;
  bool _guardando = false;

  @override
  void dispose() {
    _nombreCtrl.dispose();
    super.dispose();
  }

  Future<void> _guardarDepartamento() async {
    final nombre = _nombreCtrl.text.trim();
    if (nombre.isEmpty) return;

    setState(() => _guardando = true);
    try {
      if (_departamentoEnEdicion == null) {
        await CatalogosRepository.instance.crearDepartamento(nombre);
      } else {
        await CatalogosRepository.instance.actualizarDepartamento(_departamentoEnEdicion!.idDepartamento, nombre);
      }
      _nombreCtrl.clear();
      _departamentoEnEdicion = null;
      widget.onDepartamentosCambiados();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error));
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _eliminarDepartamento(Departamento d) async {
    late final List<ProductoDepartamentoResumen> productos;
    try {
      productos = await CatalogosRepository.instance.obtenerProductosDeDepartamento(d.idDepartamento);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al consultar los productos del departamento: $e'), backgroundColor: AppColors.error),
        );
      }
      return;
    }

    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirmar inactivación'),
        content: SizedBox(
          width: 440,
          height: 380,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Al inactivar "${d.nombreDepartamento}", ${productos.length} productos serán asignados a "Sin Departamento".',
              ),
              const SizedBox(height: 12),
              if (productos.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                  child: Row(
                    children: const [
                      Expanded(
                        flex: 2,
                        child: Text(
                          'Código',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      SizedBox(width: 12),
                      Expanded(
                        flex: 3,
                        child: Text(
                          'Producto',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: productos.isEmpty
                    ? const Center(child: Text('No hay productos asignados.'))
                    : ListView.separated(
                        itemCount: productos.length,
                        separatorBuilder: (context, index) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final producto = productos[index];
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    producto.codigoBarras,
                                    style: const TextStyle(fontFamily: 'monospace'),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  flex: 3,
                                  child: Text(
                                    producto.descripcion,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
            child: const Text('Inactivar departamento'),
          ),
        ],
      ),
    );

    if (ok == true) {
      try {
        final cantidadProductos = await CatalogosRepository.instance.eliminarDepartamento(d.idDepartamento);
        widget.onDepartamentosCambiados();
        if (mounted) {
          final mensaje = cantidadProductos > 0
              ? '$cantidadProductos productos han sido revocados de su departamento y asignados a "Sin Departamento". Asígnalos en PRODUCTOS.'
              : 'Departamento eliminado; no tenía productos asignados.';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(mensaje), backgroundColor: Colors.green.shade700),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error al eliminar departamento: $e'), backgroundColor: AppColors.error),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Formulario a la izquierda
          SizedBox(
            width: 340,
            child: Card(
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _departamentoEnEdicion == null ? 'NUEVO DEPARTAMENTO' : 'EDITAR DEPARTAMENTO',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFFD97706)),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _nombreCtrl,
                      decoration: const InputDecoration(labelText: 'Nombre del departamento *', border: OutlineInputBorder(), isDense: true),
                      onSubmitted: (_) => _guardarDepartamento(),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        if (_departamentoEnEdicion != null)
                          TextButton(
                            onPressed: () => setState(() {
                              _departamentoEnEdicion = null;
                              _nombreCtrl.clear();
                            }),
                            child: const Text('Cancelar'),
                          ),
                        const Spacer(),
                        ElevatedButton.icon(
                          onPressed: _guardando ? null : _guardarDepartamento,
                          icon: const Icon(Icons.check, size: 16),
                          label: Text(_departamentoEnEdicion == null ? 'Agregar' : 'Actualizar'),
                          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706), foregroundColor: Colors.white),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 24),

          // Tabla a la derecha
          Expanded(
            child: Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: SizedBox(
                width: double.infinity,
                child: DataTable(
                  headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                  columns: const [
                    DataColumn(label: Text('ID')),
                    DataColumn(
                      label: Text('Nombre de Departamento', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                    DataColumn(
                      label: Text('Acciones', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ],
                  rows: widget.departamentos.map((d) {
                    final esSinDepartamento = d.nombreDepartamento.trim().toLowerCase() == 'sin departamento';
                    return DataRow(
                      cells: [
                        DataCell(Text('#${d.idDepartamento}')),
                        DataCell(Text(d.nombreDepartamento, style: const TextStyle(fontWeight: FontWeight.w600))),
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!esSinDepartamento) ...[
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.primary),
                                  tooltip: 'Editar',
                                  onPressed: () {
                                    setState(() {
                                      _departamentoEnEdicion = d;
                                      _nombreCtrl.text = d.nombreDepartamento;
                                    });
                                  },
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.error),
                                  tooltip: 'Eliminar',
                                  onPressed: () => _eliminarDepartamento(d),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// 5. SUB-PESTAÑA: VENTAS POR PERIODO
// =============================================================================
class _PestanaVentasPeriodo extends StatefulWidget {
  final List<Departamento> departamentos;
  const _PestanaVentasPeriodo({required this.departamentos});

  @override
  State<_PestanaVentasPeriodo> createState() => _PestanaVentasPeriodoState();
}

class _PestanaVentasPeriodoState extends State<_PestanaVentasPeriodo> {
  DateTime _fechaInicio = DateTime.now().subtract(const Duration(days: 30));
  DateTime _fechaFin = DateTime.now();
  int? _idDepartamento;
  List<VentaPorPeriodoItem> _items = [];
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final res = await ProductosRepository.instance.obtenerVentasPorPeriodo(fechaInicio: _fechaInicio, fechaFin: _fechaFin, idDepartamento: _idDepartamento);
      if (mounted) setState(() => _items = res);
    } catch (_) {}
    if (mounted) setState(() => _cargando = false);
  }

  Future<void> _seleccionarRango() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      initialDateRange: DateTimeRange(start: _fechaInicio, end: _fechaFin),
    );
    if (picked != null) {
      setState(() {
        _fechaInicio = picked.start;
        _fechaFin = picked.end;
      });
      _cargar();
    }
  }

  double get _totalVendido => _items.fold(0.0, (acc, i) => acc + i.totalVendido);
  double get _totalUtilidad => _items.fold(0.0, (acc, i) => acc + i.utilidadEstimada);

  @override
  Widget build(BuildContext context) {
    final fIni = '${_fechaInicio.day}/${_fechaInicio.month}/${_fechaInicio.year}';
    final fFin = '${_fechaFin.day}/${_fechaFin.month}/${_fechaFin.year}';

    return Column(
      children: [
        // Filtros superiores
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Row(
            children: [
              OutlinedButton.icon(onPressed: _seleccionarRango, icon: const Icon(Icons.date_range, size: 16), label: Text('Periodo: $fIni - $fFin')),
              const SizedBox(width: 16),
              const Text('Departamento: ', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFFD1D5DB)),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<int?>(
                    value: _idDepartamento,
                    items: [
                      const DropdownMenuItem<int?>(value: null, child: Text('- Todos los Departamentos -')),
                      ...widget.departamentos.map((d) => DropdownMenuItem(value: d.idDepartamento, child: Text(d.nombreDepartamento))),
                    ],
                    onChanged: (v) {
                      setState(() => _idDepartamento = v);
                      _cargar();
                    },
                  ),
                ),
              ),
              const Spacer(),
              Text(
                'Total: \$${_totalVendido.toStringAsFixed(2)} • Utilidad: \$${_totalUtilidad.toStringAsFixed(2)}',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFFD97706)),
              ),
              const SizedBox(width: 12),
              IconButton(onPressed: _cargar, icon: const Icon(Icons.refresh)),
            ],
          ),
        ),
        const Divider(height: 1),

        Expanded(
          child: _cargando
              ? const Center(child: CircularProgressIndicator())
              : _items.isEmpty
              ? const Center(child: Text('No hay ventas completadas en el periodo seleccionado.'))
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Card(
                    elevation: 1,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    child: SizedBox(
                      width: double.infinity,
                      child: DataTable(
                        headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                        columns: const [
                          DataColumn(
                            label: Text('Código', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Descripción', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Departamento', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Cantidad Vendida', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Total Vendido', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Utilidad Estimada', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                        ],
                        rows: _items.map((i) {
                          return DataRow(
                            cells: [
                              DataCell(Text(i.codigo)),
                              DataCell(Text(i.descripcion, style: const TextStyle(fontWeight: FontWeight.w600))),
                              DataCell(Text(i.departamento)),
                              DataCell(Text(i.cantidadVendida.toStringAsFixed(2))),
                              DataCell(Text('\$${i.totalVendido.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold))),
                              DataCell(
                                Text(
                                  '\$${i.utilidadEstimada.toStringAsFixed(2)}',
                                  style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green.shade800),
                                ),
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

// =============================================================================
// 6. SUB-PESTAÑA: PROMOCIONES
// =============================================================================
class _PestanaPromociones extends StatefulWidget {
  const _PestanaPromociones();

  @override
  State<_PestanaPromociones> createState() => _PestanaPromocionesState();
}

class _PestanaPromocionesState extends State<_PestanaPromociones> {
  List<PromocionConProducto> _promociones = [];
  bool _cargando = true;

  /// H13: crear, editar y desactivar promociones requiere promociones_editar.
  bool get _puedeEditarPromos =>
      AuthRepository.instance.tieneAcceso(PermisosVentanas.promocionesEditarKey);

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final res = await CatalogosRepository.instance.obtenerTodasPromociones();
      if (mounted) setState(() => _promociones = res);
    } catch (_) {}
    if (mounted) setState(() => _cargando = false);
  }

  Future<void> _abrirDialogoPromocion([PromocionConProducto? item]) async {
    if (!_puedeEditarPromos) return;
    final guardado = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogoFormularioPromocion(item: item),
    );
    if (guardado == true) _cargar();
  }

  Future<void> _desactivar(int idPromocion) async {
    if (!_puedeEditarPromos) return;
    await CatalogosRepository.instance.desactivarPromocion(idPromocion);
    _cargar();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Encabezado
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          child: Row(
            children: [
              const Icon(Icons.star_rounded, color: Color(0xFFD97706), size: 24),
              const SizedBox(width: 8),
              const Text('PROMOCIONES ACTIVAS', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const Spacer(),
              if (_puedeEditarPromos)
              ElevatedButton.icon(
                onPressed: () => _abrirDialogoPromocion(),
                icon: const Icon(Icons.add),
                label: const Text('Nueva Promoción'),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706), foregroundColor: Colors.white),
              ),
              const SizedBox(width: 10),
              IconButton(onPressed: _cargar, icon: const Icon(Icons.refresh)),
            ],
          ),
        ),
        const Divider(height: 1),

        Expanded(
          child: _cargando
              ? const Center(child: CircularProgressIndicator())
              : _promociones.isEmpty
              ? const Center(child: Text('No hay promociones configuradas.'))
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Card(
                    elevation: 1,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    child: SizedBox(
                      width: double.infinity,
                      child: DataTable(
                        headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                        columns: const [
                          DataColumn(
                            label: Text('Nombre Promoción', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Producto', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Tipo', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Regla / Descuento', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Vigencia', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Acciones', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                        ],
                        rows: _promociones.map((p) {
                          final pr = p.promocion;
                          String regla = '';
                          if (pr.tipoPromocion == 'Multiple') {
                            regla = 'Lleva ${pr.cantidadMinima.toStringAsFixed(0)} paga ${(pr.cantidadPaga ?? 0).toStringAsFixed(0)}';
                          } else if (pr.tipoPromocion == 'Porcentaje') {
                            regla = '${pr.valorDescuento.toStringAsFixed(1)}% de desc. (mín ${pr.cantidadMinima.toStringAsFixed(0)})';
                          } else {
                            regla = '\$${pr.valorDescuento.toStringAsFixed(2)} de desc. por cada ${pr.cantidadMinima.toStringAsFixed(0)}';
                          }

                          final fIni = '${pr.fechaInicio.day}/${pr.fechaInicio.month}/${pr.fechaInicio.year}';
                          final fin = pr.fechaFin;
                          final fFin = fin == null ? 'Sin fecha de fin' : '${fin.day}/${fin.month}/${fin.year}';

                          return DataRow(
                            cells: [
                              DataCell(Text(pr.nombrePromocion, style: const TextStyle(fontWeight: FontWeight.bold))),
                              DataCell(Text('${p.codigoBarras} - ${p.descripcionProducto}')),
                              DataCell(Text(pr.tipoPromocion)),
                              DataCell(
                                Text(
                                  regla,
                                  style: TextStyle(fontWeight: FontWeight.w600, color: Colors.blue.shade900),
                                ),
                              ),
                              DataCell(Text('$fIni a $fFin')),
                              DataCell(
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_puedeEditarPromos) ...[
                                    IconButton(
                                      icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.primary),
                                      onPressed: () => _abrirDialogoPromocion(p),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.error),
                                      onPressed: () => _desactivar(pr.idPromocion),
                                    ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _DialogoFormularioPromocion extends StatefulWidget {
  final PromocionConProducto? item;
  const _DialogoFormularioPromocion({this.item});

  @override
  State<_DialogoFormularioPromocion> createState() => _DialogoFormularioPromocionState();
}

class _DialogoFormularioPromocionState extends State<_DialogoFormularioPromocion> {
  final _nombreCtrl = TextEditingController();
  final _busquedaProdCtrl = TextEditingController();
  final _cantMinCtrl = TextEditingController(text: '2');
  final _cantPagaCtrl = TextEditingController(text: '1');
  final _valorDescCtrl = TextEditingController(text: '10.00');

  Producto? _producto;
  String _tipo = 'Multiple'; // 'Porcentaje' | 'Monto' | 'Multiple'
  DateTime _fechaInicio = DateTime.now();
  DateTime _fechaFin = DateTime.now().add(const Duration(days: 30));
  bool _guardando = false;

  @override
  void initState() {
    super.initState();
    final it = widget.item;
    if (it != null) {
      final pr = it.promocion;
      _nombreCtrl.text = pr.nombrePromocion;
      _tipo = pr.tipoPromocion;
      _cantMinCtrl.text = pr.cantidadMinima.toStringAsFixed(0);
      _cantPagaCtrl.text = (pr.cantidadPaga ?? 0).toStringAsFixed(0);
      _valorDescCtrl.text = pr.valorDescuento.toStringAsFixed(2);
      _fechaInicio = pr.fechaInicio;
      // Una promoción sin fecha de fin conserva el valor por defecto del formulario,
      // que sigue exigiendo la fecha al guardar.
      _fechaFin = pr.fechaFin ?? _fechaFin;
      _busquedaProdCtrl.text = it.codigoBarras;
    }
  }

  @override
  void dispose() {
    _nombreCtrl.dispose();
    _busquedaProdCtrl.dispose();
    _cantMinCtrl.dispose();
    _cantPagaCtrl.dispose();
    _valorDescCtrl.dispose();
    super.dispose();
  }

  Future<void> _buscarProd(String q) async {
    if (q.trim().isEmpty) return;
    Producto? p = await ProductosRepository.instance.buscarPorCodigo(q.trim());
    if (p == null) {
      final l = await ProductosRepository.instance.buscarPorDescripcion(q.trim());
      if (l.isNotEmpty) p = l.first;
    }
    setState(() => _producto = p);
  }

  Future<void> _guardar() async {
    final nombre = _nombreCtrl.text.trim();
    final idProd = _producto?.idProducto ?? widget.item?.promocion.idProducto;
    if (nombre.isEmpty || idProd == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ingresa el nombre y selecciona un producto.')));
      return;
    }

    final cantMin = double.tryParse(_cantMinCtrl.text) ?? 2.0;
    final cantPaga = double.tryParse(_cantPagaCtrl.text);
    final valorDesc = double.tryParse(_valorDescCtrl.text) ?? 0.0;

    setState(() => _guardando = true);
    try {
      if (widget.item == null) {
        await CatalogosRepository.instance.crearPromocion(
          nombrePromocion: nombre,
          idProducto: idProd,
          tipoPromocion: _tipo,
          cantidadMinima: cantMin,
          cantidadPaga: _tipo == 'Multiple' ? cantPaga : null,
          valorDescuento: _tipo != 'Multiple' ? valorDesc : 0.0,
          fechaInicio: _fechaInicio,
          fechaFin: _fechaFin,
        );
      } else {
        await CatalogosRepository.instance.actualizarPromocion(
          idPromocion: widget.item!.promocion.idPromocion,
          nombrePromocion: nombre,
          idProducto: idProd,
          tipoPromocion: _tipo,
          cantidadMinima: cantMin,
          cantidadPaga: _tipo == 'Multiple' ? cantPaga : null,
          valorDescuento: _tipo != 'Multiple' ? valorDesc : 0.0,
          fechaInicio: _fechaInicio,
          fechaFin: _fechaFin,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _guardando = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.item == null ? 'Nueva Promoción' : 'Editar Promoción'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nombreCtrl,
                decoration: const InputDecoration(labelText: 'Nombre de la promoción *', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _busquedaProdCtrl,
                      decoration: const InputDecoration(labelText: 'Código de barras del producto *', border: OutlineInputBorder(), isDense: true),
                      onSubmitted: _buscarProd,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(onPressed: () => _buscarProd(_busquedaProdCtrl.text), child: const Text('Buscar')),
                ],
              ),
              if (_producto != null) ...[
                const SizedBox(height: 6),
                Text(
                  'Seleccionado: ${_producto!.descripcion}',
                  style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green),
                ),
              ],
              const SizedBox(height: 14),

              DropdownButtonFormField<String>(
                value: _tipo,
                decoration: const InputDecoration(labelText: 'Tipo de Promoción', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'Multiple', child: Text('Múltiple (Ej. 3x2, Pague 2 lleve 3)')),
                  DropdownMenuItem(value: 'Porcentaje', child: Text('Porcentaje de Descuento (%)')),
                  DropdownMenuItem(value: 'Monto', child: Text('Monto de Descuento en Dinero (\$)')),
                ],
                onChanged: (v) => setState(() => _tipo = v!),
              ),
              const SizedBox(height: 12),

              if (_tipo == 'Multiple') ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _cantMinCtrl,
                        decoration: const InputDecoration(labelText: 'Lleva (Cant. Mínima) *', border: OutlineInputBorder()),
                        keyboardType: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _cantPagaCtrl,
                        decoration: const InputDecoration(labelText: 'Paga (Cant. Cobrada) *', border: OutlineInputBorder()),
                        keyboardType: TextInputType.number,
                      ),
                    ),
                  ],
                ),
              ] else ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _cantMinCtrl,
                        decoration: InputDecoration(
                          labelText: _tipo == 'Monto' ? 'Por cada cuántas pzas *' : 'A partir de cuántas pzas *',
                          border: const OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _valorDescCtrl,
                        decoration: InputDecoration(
                          labelText: _tipo == 'Porcentaje' ? 'Porcentaje de descuento *' : 'Monto de descuento (\$)',
                          border: const OutlineInputBorder(),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
        ElevatedButton(
          onPressed: _guardando ? null : _guardar,
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706), foregroundColor: Colors.white),
          child: _guardando ? const CircularProgressIndicator(color: Colors.white) : const Text('Guardar'),
        ),
      ],
    );
  }
}

// =============================================================================
// 7. SUB-PESTAÑA: IMPORTAR ARCHIVOS
// =============================================================================
class _PestanaImportarCSV extends StatefulWidget {
  final VoidCallback onImportado;
  const _PestanaImportarCSV({required this.onImportado});

  @override
  State<_PestanaImportarCSV> createState() => _PestanaImportarCSVState();
}

class _PestanaImportarCSVState extends State<_PestanaImportarCSV> {
  final _codigoAlternativoCtrl = TextEditingController();
  List<Map<String, dynamic>> _registros = [];
  bool _procesandoArchivo = false;
  bool _procesandoImportacion = false;
  bool _resolviendoConflicto = false;
  String? _nombreArchivo;
  int _indiceActual = 0;
  int _importados = 0;
  int _actualizados = 0;
  int _omitidos = 0;
  ProductoConDepartamento? _productoExistente;

  @override
  void dispose() {
    _codigoAlternativoCtrl.dispose();
    super.dispose();
  }

  Future<void> _seleccionarArchivo() async {
    setState(() => _procesandoArchivo = true);
    try {
      final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'csv', 'txt']);

      if (files.isNotEmpty) {
        final file = files.first;
        final bytes = await file.readAsBytes();
        final data = ProductImportParser.parseFile(file.name, bytes);
        if (data.isEmpty) {
          throw const FormatException('No se encontraron productos. Verifica los encabezados y que Código y Producto tengan datos.');
        }

        setState(() {
          _nombreArchivo = file.name;
          _registros = data;
          _indiceActual = 0;
          _importados = 0;
          _actualizados = 0;
          _omitidos = 0;
          _productoExistente = null;
          _codigoAlternativoCtrl.clear();
        });
      } else {
        return;
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error al leer el archivo: $e')));
      }
    } finally {
      if (mounted) setState(() => _procesandoArchivo = false);
    }
  }

  Future<void> _confirmarImportacion() async {
    if (_registros.isEmpty || _procesandoImportacion) return;
    setState(() {
      _indiceActual = 0;
      _importados = 0;
      _actualizados = 0;
      _omitidos = 0;
      _productoExistente = null;
      _procesandoImportacion = true;
    });
    await _procesarSiguiente();
  }

  Future<void> _procesarSiguiente() async {
    try {
      while (_indiceActual < _registros.length) {
        final registro = _registros[_indiceActual];
        final codigo = registro['codigo_barras'].toString();
        final existente = await ProductosRepository.instance.buscarParaImportacion(codigo);
        if (existente != null) {
          _mostrarConflicto(existente);
          return;
        }

        final total = await ProductosRepository.instance.importarProductosCSV([registro]);
        if (total == 0) {
          final conflictoPorCarrera = await ProductosRepository.instance.buscarParaImportacion(codigo);
          if (conflictoPorCarrera == null) {
            throw StateError('No se pudo importar el producto con código $codigo.');
          }
          _mostrarConflicto(conflictoPorCarrera);
          return;
        }
        _importados += total;
        _indiceActual++;
      }

      if (mounted) {
        setState(() => _procesandoImportacion = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Importación completada: $_importados agregados, $_actualizados sobrescritos y $_omitidos cancelados.',
            ),
            backgroundColor: Colors.green.shade800,
          ),
        );
        widget.onImportado();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _procesandoImportacion = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error al importar a la base de datos: $e'), backgroundColor: AppColors.error));
      }
    }
  }

  void _mostrarConflicto(ProductoConDepartamento existente) {
    if (!mounted) return;
    setState(() {
      _productoExistente = existente;
      _codigoAlternativoCtrl.clear();
      _procesandoImportacion = false;
    });
  }

  Future<void> _crearConCodigoAlternativo() async {
    final existente = _productoExistente;
    if (existente == null || _resolviendoConflicto) return;

    final codigo = _codigoAlternativoCtrl.text.trim();
    final registro = _registros[_indiceActual];
    if (codigo.isEmpty || codigo == registro['codigo_barras']) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ingresa un código diferente al del producto existente.')));
      return;
    }

    setState(() => _resolviendoConflicto = true);
    try {
      final otroProducto = await ProductosRepository.instance.buscarParaImportacion(codigo);
      if (otroProducto != null) {
        throw StateError('El código $codigo ya está asignado a otro producto.');
      }

      final registroNuevo = Map<String, dynamic>.from(registro)..['codigo_barras'] = codigo;
      final total = await ProductosRepository.instance.importarProductosCSV([registroNuevo]);
      if (total != 1) {
        throw StateError('No se pudo crear el producto con el código $codigo.');
      }

      if (mounted) {
        setState(() {
          _importados += total;
          _indiceActual++;
          _productoExistente = null;
          _resolviendoConflicto = false;
          _procesandoImportacion = true;
        });
        await _procesarSiguiente();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _resolviendoConflicto = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo crear el producto: $e'), backgroundColor: AppColors.error));
      }
    }
  }

  Future<void> _sobrescribirProductoExistente() async {
    if (_productoExistente == null || _resolviendoConflicto) return;
    setState(() => _resolviendoConflicto = true);
    try {
      final total = await ProductosRepository.instance.importarProductosCSV(
        [_registros[_indiceActual]],
        sobrescribirExistentes: true,
      );
      if (total != 1) {
        throw StateError('No se pudo sobrescribir el producto existente.');
      }

      if (mounted) {
        setState(() {
          _actualizados += total;
          _indiceActual++;
          _productoExistente = null;
          _resolviendoConflicto = false;
          _procesandoImportacion = true;
        });
        await _procesarSiguiente();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _resolviendoConflicto = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('No se pudo sobrescribir el producto: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _cancelarProductoNuevo() async {
    if (_productoExistente == null || _resolviendoConflicto) return;
    setState(() {
      _omitidos++;
      _indiceActual++;
      _productoExistente = null;
      _procesandoImportacion = true;
    });
    await _procesarSiguiente();
  }

  Widget _tarjetaComparacion({
    required String titulo,
    required String codigo,
    required String producto,
    required String departamento,
    required String existencia,
    required Color color,
  }) {
    return Card(
      color: Colors.white,
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              titulo,
              style: TextStyle(color: color, fontWeight: FontWeight.bold),
            ),
            const Divider(height: 24),
            _datoComparacion('Código', codigo),
            _datoComparacion('Producto', producto),
            _datoComparacion('Departamento', departamento),
            _datoComparacion('Existencia', existencia),
          ],
        ),
      ),
    );
  }

  Widget _datoComparacion(String etiqueta, String valor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(etiqueta, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
          const SizedBox(height: 3),
          Text(valor, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _buildComparacion() {
    final existente = _productoExistente!;
    final nuevo = _registros[_indiceActual];
    final contenido = LayoutBuilder(
      builder: (context, constraints) {
        final tarjetaExistente = _tarjetaComparacion(
          titulo: 'Producto existente',
          codigo: existente.producto.codigoBarras,
          producto: existente.producto.descripcion,
          departamento: existente.nombreDepartamento,
          existencia: existente.producto.usaInventario ? existente.producto.existencia.toString() : '-',
          color: const Color(0xFFB45309),
        );
        final tarjetaNuevo = _tarjetaComparacion(
          titulo: 'Producto nuevo del archivo',
          codigo: nuevo['codigo_barras'].toString(),
          producto: nuevo['descripcion'].toString(),
          departamento: nuevo['departamento'].toString(),
          existencia: nuevo['usa_inventario'] == true ? nuevo['existencia'].toString() : '-',
          color: Colors.blue.shade700,
        );
        if (constraints.maxWidth >= 760) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: tarjetaExistente),
              const SizedBox(width: 16),
              Expanded(child: tarjetaNuevo),
            ],
          );
        }
        return Column(children: [tarjetaExistente, tarjetaNuevo]);
      },
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1050),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'El código ${existente.producto.codigoBarras} ya existe '
                '(${_indiceActual + 1} de ${_registros.length}).',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              contenido,
              const SizedBox(height: 12),
              TextField(
                controller: _codigoAlternativoCtrl,
                enabled: !_resolviendoConflicto,
                decoration: const InputDecoration(
                  labelText: 'Código para el nuevo producto',
                  hintText: 'Escribe un código que no esté registrado',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _resolviendoConflicto ? null : _sobrescribirProductoExistente,
                    icon: const Icon(Icons.sync),
                    label: const Text('Sobrescribir existente'),
                  ),
                  ElevatedButton.icon(
                    onPressed: _resolviendoConflicto ? null : _crearConCodigoAlternativo,
                    icon: _resolviendoConflicto
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.add_circle_outline),
                    label: const Text('Crear nuevo producto'),
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade700, foregroundColor: Colors.white),
                  ),
                  OutlinedButton.icon(
                    onPressed: _resolviendoConflicto ? null : _cancelarProductoNuevo,
                    icon: const Icon(Icons.cancel_outlined),
                    label: const Text('Cancelar este producto'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          child: Row(
            children: [
              ElevatedButton.icon(
                onPressed: _procesandoArchivo || _procesandoImportacion || _productoExistente != null ? null : _seleccionarArchivo,
                icon: const Icon(Icons.file_upload),
                label: const Text('Seleccionar Excel o CSV'),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706), foregroundColor: Colors.white),
              ),
              const SizedBox(width: 14),
              if (_nombreArchivo != null)
                Flexible(
                  child: Text('Archivo: $_nombreArchivo (${_registros.length} filas leídas)', style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
              const Spacer(),
              if (_registros.isNotEmpty && _productoExistente == null)
                ElevatedButton.icon(
                  onPressed: _procesandoImportacion ? null : _confirmarImportacion,
                  icon: _procesandoImportacion
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.check_circle_rounded),
                  label: Text(_procesandoImportacion ? 'Importando...' : 'Confirmar Importación a Base de Datos'),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade700, foregroundColor: Colors.white),
                ),
            ],
          ),
        ),
        const Divider(height: 1),

        Expanded(
          child: _productoExistente != null
              ? _buildComparacion()
              : _registros.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.table_view_outlined, size: 64, color: Colors.grey.shade400),
                      const SizedBox(height: 12),
                      const Text('Selecciona un archivo Excel (.xlsx) o CSV.', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      const SizedBox(height: 6),
                      const Text(
                        'Se reconocen Código, Producto, P. Costo, P. Venta, P. Mayoreo, Departamento, '
                        'Existencia, Inv. Mínimo, Inv. Máximo y Tipo de Venta.',
                        style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
                      ),
                    ],
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Card(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                        columns: const [
                          DataColumn(label: Text('Código')),
                          DataColumn(label: Text('Producto')),
                          DataColumn(label: Text('Costo')),
                          DataColumn(label: Text('Venta')),
                          DataColumn(label: Text('Mayoreo')),
                          DataColumn(label: Text('Departamento')),
                          DataColumn(label: Text('Existencia')),
                          DataColumn(label: Text('Mínimo')),
                          DataColumn(label: Text('Máximo')),
                          DataColumn(label: Text('Tipo de venta')),
                        ],
                        rows: _registros.take(100).map((r) {
                          return DataRow(
                            cells: [
                              DataCell(Text(r['codigo_barras'].toString())),
                              DataCell(Text(r['descripcion'].toString())),
                              DataCell(Text('\$${r['precio_costo']}')),
                              DataCell(Text('\$${r['precio_venta']}')),
                              DataCell(Text('\$${r['precio_mayoreo']}')),
                              DataCell(Text(r['departamento'].toString())),
                              DataCell(Text(r['existencia'].toString())),
                              DataCell(Text(r['inventario_minimo'].toString())),
                              DataCell(Text(r['inventario_maximo'].toString())),
                              DataCell(Text(r['tipo_venta'].toString())),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

// =============================================================================
// 8. SUB-PESTAÑA: CATÁLOGO GENERAL
// =============================================================================
class _PestanaCatalogo extends StatefulWidget {
  final List<Departamento> departamentos;
  final void Function(Producto) onEditar;

  const _PestanaCatalogo({required this.departamentos, required this.onEditar});

  @override
  State<_PestanaCatalogo> createState() => _PestanaCatalogoState();
}

class _PestanaCatalogoState extends State<_PestanaCatalogo> {
  final _busquedaCtrl = TextEditingController();
  int? _idDepartamento;
  List<ProductoConDepartamento> _productos = [];
  bool _cargando = true;
  bool _exportando = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _busquedaCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final res = await ProductosRepository.instance.obtenerCatalogoCompleto(idDepartamento: _idDepartamento, busqueda: _busquedaCtrl.text);
      if (mounted) setState(() => _productos = res);
    } catch (_) {}
    if (mounted) setState(() => _cargando = false);
  }

  Future<void> _eliminar(Producto p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar Producto'),
        content: Text('¿Deseas dar de baja lógica el producto "${p.descripcion}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );

    if (ok == true) {
      await ProductosRepository.instance.eliminar(p.idProducto);
      _cargar();
    }
  }

  Future<void> _exportarExcel() async {
    if (_productos.isEmpty || _exportando) return;
    setState(() => _exportando = true);
    try {
      final bytes = ProductExportService.generarExcel(_productos);
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
          '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Exportar catálogo de productos',
        fileName: 'catalogo_productos_$stamp.xlsx',
        mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        bytes: bytes,
      );

      if (uri != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Catálogo exportado correctamente.'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al exportar el catálogo: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exportando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
       /* // Filtros superiores
        IconButton(
          onPressed: () {
            setState(() {
              _busquedaCtrl.clear();
              _idDepartamento = null;
            });
            _cargar();
          },
          icon: const Icon(Icons.discount),
          tooltip: 'Limpiar filtros',
        ),*/
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Row(
            children: [
              SizedBox(
                width: 320,
                child: TextField(
                  controller: _busquedaCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Buscar por código o descripción...',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (_) => _cargar(),
                ),
              ),
              const SizedBox(width: 16),
              const Text('Departamento: ', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFFD1D5DB)),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<int?>(
                    value: _idDepartamento,
                    items: [
                      const DropdownMenuItem<int?>(value: null, child: Text('- Todos los Departamentos -')),
                      ...widget.departamentos.map((d) => DropdownMenuItem(value: d.idDepartamento, child: Text(d.nombreDepartamento))),
                    ],
                    onChanged: (v) {
                      setState(() => _idDepartamento = v);
                      _cargar();
                    },
                  ),
                ),
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: _productos.isEmpty || _cargando || _exportando ? null : _exportarExcel,
                icon: _exportando
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.file_download_outlined),
                label: Text(_exportando ? 'Exportando...' : 'Exportar Excel'),
              ),
              const SizedBox(width: 10),
              Text('${_productos.length} productos', style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(width: 10),
              IconButton(onPressed: _cargar, icon: const Icon(Icons.refresh)),
            ],
          ),
        ),
        const Divider(height: 1),

        Expanded(
          child: _cargando
              ? const Center(child: CircularProgressIndicator())
              : _productos.isEmpty
              ? const Center(child: Text('No hay productos que coincidan con la búsqueda.'))
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Card(
                    elevation: 1,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    child: SizedBox(
                      width: double.infinity,
                      child: DataTable(
                        headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                        columns: const [
                          DataColumn(
                            label: Text('Código', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Descripción', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Departamento', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Costo', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Precio Venta', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Existencia', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                          DataColumn(
                            label: Text('Acciones', style: TextStyle(fontWeight: FontWeight.bold)),
                          ),
                        ],
                        rows: _productos.map((pd) {
                          final p = pd.producto;
                          return DataRow(
                            cells: [
                              DataCell(Text(p.codigoBarras)),
                              DataCell(Text(p.descripcion, style: const TextStyle(fontWeight: FontWeight.w600))),
                              DataCell(Text(pd.nombreDepartamento)),
                              DataCell(Text('\$${p.precioCosto.toStringAsFixed(2)}')),
                              DataCell(Text('\$${p.precioVenta.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold))),
                              DataCell(Text(p.usaInventario ? p.existencia.toStringAsFixed(3) : 'N/A')),
                              DataCell(
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.primary),
                                      tooltip: 'Editar',
                                      onPressed: () => widget.onEditar(p),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.error),
                                      tooltip: 'Dar de baja',
                                      onPressed: () => _eliminar(p),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}
