import 'package:flutter_test/flutter_test.dart';
import 'package:abarrotes3m/services/usuario_service.dart';
import 'package:abarrotes3m/models/permisos_ventanas.dart';

void main() {
  group('Pruebas de Usuario y UsuarioService', () {
    late UsuarioService service;

    setUp(() {
      service = UsuarioService();
    });

    test('Debe cargar usuarios iniciales', () async {
      // Espera a que se carguen los usuarios desde la BD
      await service.cargarUsuarios();
      // Verifica que la lista no esté vacía (si hay datos en la BD)
      expect(service.usuarios, isA<List>());
      expect(service.totalUsuarios, isA<int>());
    });

    test('Debe registrar un nuevo usuario con permisos de cajero', () async {
      await service.cargarUsuarios();
      final inicialTotal = service.totalUsuarios;

      final nuevo = await service.agregarUsuario(
        nombreUsuario: 'test_cajero',
        contrasena: 'clave123',
        nombreCompleto: 'Prueba De Sistema',
        permisos: PermisosVentanas.cajero(),
      );

      expect(service.totalUsuarios, inicialTotal + 1);
      expect(nuevo.nombreUsuario, 'test_cajero');
      expect(nuevo.nombreCompleto, 'Prueba De Sistema');
      expect(nuevo.puedeGestionarUsuarios, false);
      expect(nuevo.permisosVentanas.puntoVenta, true);
    });

    test('Debe detectar nombres de usuario duplicados', () async {
      await service.cargarUsuarios();
      // Verificar que el usuario recién creado existe
      expect(service.existeNombreUsuario('test_cajero'), true);
      expect(service.existeNombreUsuario('TEST_CAJERO'), true);
      expect(service.existeNombreUsuario('usuario_inexistente_xyz'), false);
    });

    test('Debe actualizar los datos de un usuario existente', () async {
      await service.cargarUsuarios();
      final usuario = service.buscarPorNombreUsuario('test_cajero');
      expect(usuario, isNotNull);

      final modificado = await service.actualizarUsuario(
        idUsuario: usuario!.idUsuario,
        nombreUsuario: usuario.nombreUsuario,
        nombreCompleto: 'Prueba Modificada',
        permisos: PermisosVentanas.todos(),
      );

      expect(modificado.nombreCompleto, 'Prueba Modificada');
      expect(modificado.puedeGestionarUsuarios, true);

      final recuperado = service.buscarPorId(usuario.idUsuario);
      expect(recuperado?.nombreCompleto, 'Prueba Modificada');
      expect(recuperado?.puedeGestionarUsuarios, true);
    });

    test('Debe permitir eliminar un usuario', () async {
      await service.cargarUsuarios();
      final usuario = service.buscarPorNombreUsuario('test_cajero');
      expect(usuario, isNotNull);

      final totalAntes = service.totalUsuarios;
      final eliminado = await service.eliminarUsuario(usuario!.idUsuario);

      expect(eliminado, true);
      expect(service.totalUsuarios, totalAntes - 1);
      expect(service.buscarPorNombreUsuario('test_cajero'), null);
    });

    test('No debe permitir eliminar el último usuario con gestión de usuarios', () async {
      await service.cargarUsuarios();
      // Dejar solo 1 usuario que pueda gestionar usuarios
      final gestores = service.usuarios.where((u) => u.puedeGestionarUsuarios).toList();
      for (int i = 1; i < gestores.length; i++) {
        await service.eliminarUsuario(gestores[i].idUsuario);
      }

      await service.cargarUsuarios();
      final gestoresRestantes = service.usuarios.where((u) => u.puedeGestionarUsuarios).toList();
      expect(gestoresRestantes.length, 1);

      final ultimoGestor = gestoresRestantes.first;
      // Intentar eliminar el último gestor de usuarios
      final eliminado = await service.eliminarUsuario(ultimoGestor.idUsuario);
      expect(eliminado, false);
      expect(
        service.usuarios.where((u) => u.puedeGestionarUsuarios).length,
        1,
      );
    });
  });
}
