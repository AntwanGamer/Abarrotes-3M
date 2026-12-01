import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:abarrotes3m/models/usuario_db.dart';
import 'package:abarrotes3m/models/permisos_ventanas.dart';
import 'package:abarrotes3m/screens/home_screen.dart';
import 'package:abarrotes3m/screens/ventas_view.dart';

UsuarioDB _usuario(PermisosVentanas permisos, {int id = 1}) => UsuarioDB(
      idUsuario: id,
      nombreUsuario: 'u$id',
      hashPassword: '',
      permisosVentanas: permisos,
      fechaRegistro: DateTime.now(),
      fechaActualizacion: DateTime.now(),
      uuidSync: 'uuid-$id',
      nombreCompleto: '',
    );

void _pantallaGrande(WidgetTester tester) {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

/// Botón de módulo en la barra principal (el texto del módulo aparece una vez por botón).
Finder _boton(String modulo) => find.text(modulo);

void main() {
  group('H13 PermisosVentanas', () {
    test('las claves nuevas toman el DEFAULT de la columna', () {
      final p = PermisosVentanas.fromJsonb({'punto_venta': true});
      expect(p.cortesCaja, isTrue);
      expect(p.movimientosCaja, isTrue);
      expect(p.promocionesEditar, isFalse);
    });

    test('todos() activa las claves nuevas', () {
      final p = PermisosVentanas.todos();
      expect(p.cortesCaja && p.movimientosCaja && p.promocionesEditar, isTrue);
    });

    test('cajero sólo abre Ventas, Clientes, Productos, Inventario y Corte', () {
      final p = PermisosVentanas.cajero();
      final abiertos = PermisosVentanas.modulos.where(p.puedeAbrirModulo).toList();
      expect(abiertos, ['Ventas', 'Clientes', 'Productos', 'Inventario', 'Corte']);
      expect(p.promocionesEditar, isFalse);
    });

    test('el primer módulo permitido sustituye a Ventas fijo', () {
      expect(PermisosVentanas.todos().primerModulo, 'Ventas');
      expect(const PermisosVentanas({'reportes_ver': true}).primerModulo, 'Reportes');
      expect(const PermisosVentanas({}).primerModulo, isNull);
    });

    test('Configuración se abre con configuracion o usuarios_gestionar', () {
      expect(const PermisosVentanas({'configuracion': true}).puedeAbrirModulo('Configuración'), isTrue);
      expect(const PermisosVentanas({'usuarios_gestionar': true}).puedeAbrirModulo('Configuración'), isTrue);
      expect(PermisosVentanas.cajero().puedeAbrirModulo('Configuración'), isFalse);
    });
  });

  group('Control de acceso a módulos en HomeScreen', () {
    testWidgets('Configuración sólo aparece con configuracion o usuarios_gestionar', (tester) async {
      _pantallaGrande(tester);

      await tester.pumpWidget(MaterialApp(home: HomeScreen(usuario: _usuario(PermisosVentanas.todos()))));
      await tester.pumpAndSettle();
      expect(_boton('Configuración'), findsOneWidget);

      await tester.pumpWidget(MaterialApp(home: HomeScreen(usuario: _usuario(PermisosVentanas.cajero(), id: 2))));
      await tester.pumpAndSettle();
      expect(_boton('Configuración'), findsNothing);
    });

    testWidgets('Compatibilidad hacia atrás con userType Administrador vs Empleado', (tester) async {
      _pantallaGrande(tester);

      await tester.pumpWidget(const MaterialApp(home: HomeScreen(userType: 'Administrador')));
      await tester.pumpAndSettle();
      expect(_boton('Configuración'), findsOneWidget);

      await tester.pumpWidget(const MaterialApp(home: HomeScreen(userType: 'Empleado')));
      await tester.pumpAndSettle();
      expect(_boton('Configuración'), findsNothing);
    });

    testWidgets('un usuario sin reportes_ver no ve Reportes', (tester) async {
      _pantallaGrande(tester);
      await tester.pumpWidget(MaterialApp(home: HomeScreen(usuario: _usuario(PermisosVentanas.cajero()))));
      await tester.pumpAndSettle();
      expect(_boton('Reportes'), findsNothing);
      expect(_boton('Corte'), findsOneWidget);
    });

    testWidgets('un usuario sin punto_venta no abre Ventas con F1', (tester) async {
      _pantallaGrande(tester);
      final permisos = PermisosVentanas.fromJsonb({
        'punto_venta': false,
        'clientes_ver': true,
      });
      await tester.pumpWidget(MaterialApp(home: HomeScreen(usuario: _usuario(permisos))));
      await tester.pumpAndSettle();

      expect(find.byType(VentasView), findsNothing);
      expect(_boton('Ventas'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.f1);
      await tester.pumpAndSettle();
      expect(find.byType(VentasView), findsNothing);
    });
  });
}
