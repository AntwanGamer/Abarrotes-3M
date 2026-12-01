# Cambios por hallazgo — Abarrotes 3M

Rama: `fix/hallazgos-tecnicos` (creada desde `soto`, commit `ac3d085`).
Referencia: `hallazgos_para_corregir.md`. Orden de trabajo: H07 → H08 → H10 → H11 → H09 → H01 → H02 → H14 → H13 → H06 → H12 → H15 → H16 → H03.

## Estado general

| # | Estado | Commit |
|---|---|---|
| H07 | Resuelto | ver `git log --grep "fix(H07)"` |
| H08 | Pendiente | |
| H10 | Pendiente | |
| H11 | Pendiente | |
| H09 | Pendiente | |
| H01 | Pendiente | |
| H02 | Pendiente | |
| H14 | Pendiente | |
| H13 | Pendiente | |
| H06 | Pendiente | |
| H12 | Pendiente | |
| H15 | Pendiente | |
| H16 | Pendiente | |
| H03 | Pendiente (requiere confirmación antes de agregar dependencias nativas) | |

## Línea base de pruebas (antes de cualquier cambio)

- `flutter analyze`: 52 avisos (infos y warnings), **0 errores**.
- `flutter test`: 18 pasan, **8 fallan ya desde `ac3d085`**, sin relación con los hallazgos en curso:
  - `home_admin_guard_test.dart` (2): no encuentra el botón "Usuarios" en `HomeScreen`. Se revisará en H13, que toca ese archivo.
  - `usuarios_test.dart` (varios): `LateInitializationError: Field 'terminalId' has not been initialized` (los tests no inicializan `DatabaseService`).
  - `ventas_tickets_test.dart` (1): `RenderFlex overflowed by 52 pixels` en el tamaño de pantalla de la prueba.

  Criterio aplicado: cada hallazgo no debe agregar fallos nuevos y sus pruebas nuevas deben pasar.

---

## H07 — Cancelación con devolución falla en modo local

**Archivo:** `lib/repositories/ventas_repository.dart` → `cancelarVentaConDevolucion()`.

**Cambio:**
- Nueva función pura `calcularDevolucionInventario(existenciaActual, cantidadDevuelta)` que devuelve `existenciaAnterior`, `existenciaNueva` y `cantidad` (positiva). La usan las dos ramas.
- **Rama local** (dentro de la misma transacción, por cada partida):
  1. `SELECT usa_inventario, existencia FROM tbl_productos WHERE id_producto = @p FOR UPDATE`.
  2. `usa_inventario` se evalúa con `parseBool(...)` (antes `== true`).
  3. `UPDATE tbl_productos SET existencia = @exist_nueva, fecha_actualizacion = CURRENT_TIMESTAMP, sincronizado = FALSE, terminal_origen = @terminal`.
  4. `INSERT` en `tbl_movimientos_inventario` con `existencia_anterior`, `existencia_nueva`, `cantidad` positiva, `tipo_movimiento = 'Cancelacion'`, `id_referencia = idVenta`, `fecha_registro = CURRENT_TIMESTAMP`, `sincronizado = FALSE` y `terminal_origen`, igual que en `registrarVenta()`.
- **Rama nube:** ya enviaba las existencias; sólo se cambió `== true` por `parseBool(...)` y se usa la misma función de cálculo.

**Pruebas nuevas:** `test/cancelacion_devolucion_test.dart` (4 casos: suma normal, cantidades a granel con decimales, cantidad del Kardex siempre positiva, existencia negativa previa).

**Verificación:** `flutter analyze` sin errores nuevos (52 avisos, igual que la línea base); `flutter test`: 22 pasan, los mismos 8 fallos previos.

**Prueba manual sugerida (con BD local):** vender un producto con `usa_inventario = TRUE`, cancelarlo con devolución y revisar que la existencia regresa y que el Kardex muestra `Cancelacion` con existencia anterior y nueva correctas.

---

## Notas para el equipo (fuera del código)

_Se completan conforme avancen H08, H15, H16 y H03._
