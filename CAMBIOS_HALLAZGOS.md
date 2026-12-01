# Cambios por hallazgo — Abarrotes 3M

Rama: `fix/hallazgos-tecnicos` (creada desde `soto`, commit `3ae3f88`, que está sobre `ac3d085`).
Referencia: `hallazgos_para_corregir.md`. Orden de trabajo: H07 → H08 → H10 → H11 → H09 → H01 → H02 → H14 → H13 → H06 → H12 → H15 → H16 → H03.

## Estado general

| # | Estado | Commit |
|---|---|---|
| H07 | Resuelto | `8c26a36` |
| H08 | Resuelto | `bc0c665` |
| H10 | Resuelto | `ddf1a6d` |
| H11 | Resuelto | `622169a` |
| H09 | Resuelto | `b080e73` |
| H01 | Resuelto | `5fa7879` |
| H02 | Resuelto | `0abbdf9` |
| H14 | Resuelto | `70b271b` |
| H13 | Resuelto | `ffca336` |
| H06 | Resuelto | `2f1cb21` |
| H12 | Resuelto | `873ee0c` |
| H15 | Resuelto | `7a194bf` |
| H16 | Resuelto | `c4b0c98` |
| H03 | Resuelto | ver `git log --grep "fix(H03)"` |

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

## H08 — PK del Kardex mal declarada en sincronización y respaldo

**Archivos:** `lib/services/sync_service.dart`, `lib/services/backup_service.dart`.

**Cambio:**
- `SyncService.kardexIdColumn = 'id_movimiento_inv'` (constante nueva) se usa en `_push()` (`_pushTableWithFk`) y en `_pull()` (`_PullConfig`) para `tbl_movimientos_inventario`. Antes ambos declaraban `id_movimiento`.
- `BackupService._obtenerColumnaId` pasa a ser `static obtenerColumnaId` (sin cambio de lógica, sólo para poder probarlo) y devuelve `id_movimiento_inv` para el Kardex. Se usa en la restauración local y en la de Supabase.
- La columna `id_movimiento` no se toca.

**Resultado:** al subir, descargar o restaurar movimientos de inventario se descarta `id_movimiento_inv` y cada base asigna el suyo. El PULL además ordena por la PK real.

**Pruebas nuevas:** `test/kardex_pk_test.dart` (3 casos: constante de sync, columna del respaldo igual a la de sync, ninguna de las 14 tablas cae en el valor por defecto `'id'`).

**Verificación:** `flutter analyze` sin errores (52 avisos, igual que la línea base); `flutter test`: 25 pasan, los mismos 8 fallos previos.

---

## H10 — `tbl_detalle_ventas` se descargaba completa en cada ciclo

**Archivo:** `lib/services/sync_service.dart`.

**Cambio:**
- La configuración de `tbl_detalle_ventas` en el PULL usa `timestampColumn: 'fecha_registro'` (antes `null`) y agrega `'fecha_registro'` a sus columnas.
- Para poder probarlo sin base de datos, la lista de tablas del PULL salió de `_pull()` a la constante pública `SyncService.tablasPull`, y `_PullConfig` pasó a `PullConfig` (pública, igual que `FkMapping`). El contenido y el orden de las demás tablas no cambiaron. H09 y H11 reutilizarán esta constante.

**Resultado:** después del primer PULL completo, cada ciclo sólo trae los detalles con `fecha_registro` mayor que la última marca. El desfase de zona horaria de esa marca se corrige en H11.

**Pruebas nuevas:** `test/sync_pull_config_test.dart` (4 casos: detalle incremental por `fecha_registro`; ninguna tabla sin columna de tiempo; la columna de tiempo viaja en las columnas de cada tabla; el PULL cubre las 14 tablas en el mismo orden que el respaldo).

**Verificación:** `flutter analyze` sin errores (52 avisos, igual que la línea base); `flutter test`: 29 pasan, los mismos 8 fallos previos.

---

## H11 — `last_pull_timestamp` en UTC contra columnas en hora local

**Archivos:** `lib/services/sync_marca_tiempo.dart` (nuevo), `lib/services/sync_service.dart`.

**Cambio:**
- Nueva clase pura `MarcaPull` con la lógica de la marca:
  - `formatear`: hora local sin zona, `yyyy-MM-ddTHH:mm:ss.SSS` (sin `Z`), igual que las columnas `timestamp without time zone`.
  - `leer` / `esFormatoAnterior`: reconocen un valor viejo en UTC (con `Z`) y lo convierten a hora local.
  - `paraConsulta`: marca guardada **menos 2 minutos** de margen; sin marca, `1970-01-01T00:00:00.000`.
  - `paraGuardar(inicioCiclo, omitidaMasAntigua:)`: guarda `min(inicio del ciclo, fila omitida más antigua − 1 ms)`. El parámetro de filas omitidas queda listo para H09.
- `_pull()`:
  - toma la marca (`DateTime.now()`) **antes** de empezar las descargas;
  - si `SharedPreferences` trae el valor viejo con `Z`, lo reescribe una sola vez en hora local;
  - consulta con `MarcaPull.paraConsulta(...)`;
  - guarda la nueva marca **sólo si todas las tablas se descargaron sin error**; si alguna falló, conserva la anterior para reintentar.
- `_pullTable()` ahora devuelve `Future<bool>` (`false` si hubo excepción). El manejo de errores por tabla no cambia: un error sigue sin detener las demás tablas.

**Resultado:** la comparación ya no está desfasada 7 horas; un cambio hecho en Supabase mientras corre un PULL se vuelve a pedir en el ciclo siguiente (por la marca tomada al inicio y el margen); un ciclo sin cambios remotos sólo vuelve a traer lo escrito en los últimos 2 minutos, que el `ON CONFLICT (uuid_sync) DO UPDATE` aplica sin efectos.

**Pruebas nuevas:** `test/sync_marca_tiempo_test.dart` (9 casos: formato local sin `Z`, conversión de UTC, valores ausentes o inválidos, margen de 2 min, detección y conversión del formato anterior, marca con y sin fila omitida, ida y vuelta formatear/leer).

**Verificación:** `flutter analyze` sin errores (52 avisos, igual que la línea base); `flutter test`: 38 pasan, los mismos 8 fallos previos.

**Nota:** la marca usa el reloj de la caja. Si la hora de Windows de la caja está mal, el margen de 2 minutos no lo compensa; conviene tener la sincronización de hora de Windows activa.

---

## H09 — El PULL no traducía las llaves foráneas a ids locales

**Archivos:** `lib/services/sync_fk.dart` (nuevo), `lib/services/sync_service.dart`.

**Cambio:**
- `FkMapping` se movió a `sync_fk.dart` (se reexporta desde `sync_service.dart`, así que los imports existentes siguen funcionando) y ganó la opción `referenciaSuave` para referencias sin restricción FK.
- Nueva clase `TraductorFk`: traduce cada FK de una fila pasando por el `uuid_sync` del padre (id origen → uuid → id destino), con caché `idOrigen → idDestino` por tabla padre durante el ciclo. Recibe las búsquedas como funciones, así que se prueba sin base de datos.
- Nueva constante `SyncService.fkPorTabla`: las relaciones FK de cada tabla, las mismas que antes estaban escritas dentro de `_push()`. Ahora las usan **el PUSH y el PULL** (`PullConfig.fkMappings` las toma de ahí).
- **PULL** (`_pullTable`): antes del `INSERT … ON CONFLICT`, traduce las FK de ids de Supabase a ids locales. Si un padre todavía no existe en local, **omite la fila** en este ciclo y reporta su fecha; `_pull()` guarda `min(marca, fila omitida más antigua − 1 ms)` (usa `MarcaPull.paraGuardar` de H11) para que se reintente.
- **Kardex `id_referencia`:** con `SyncFk.paraFila`, cuando `tipo_movimiento` es `Venta` o `Cancelacion` se trata como FK hacia `tbl_ventas.id_venta`; con otros tipos se deja como venga. Si la venta referida no existe ni en la base de origen, se manda `null` en lugar de detener la fila.
- **PUSH:** usa el mismo traductor (id local → uuid local → id en Supabase), así que también gana la caché y la traducción de `id_referencia`. **Por qué también en el PUSH:** si el PUSH siguiera subiendo `id_referencia` con el id local, el PULL de esa misma fila (que vuelve a bajar porque su fecha es reciente) lo interpretaría como id de Supabase y lo ligaría a otra venta. El comportamiento del PUSH con las FK normales no cambia.

**Pruebas nuevas:** `test/sync_fk_test.dart` (10 casos): detalle ligado a la venta local correcta con ids distintos en cada base, omisión por padre ausente, FK obligatoria nula, caché (1 consulta para 5 filas), `id_referencia` traducida en `Venta` y `Cancelacion`, intacta en otros tipos, nula si la venta no existe en origen, y consistencia entre las FK del PULL, del PUSH y las columnas descargadas.

**Verificación:** `flutter analyze` sin errores (51 avisos: desapareció el aviso de variable `uuid` sin uso en `_pullTable`); `flutter test`: 48 pasan, los mismos 8 fallos previos.

**Notas:**
- Con caché fría, cada FK distinta cuesta dos consultas (una a Supabase y una local). El primer PULL completo después del cambio será más lento; los siguientes son incrementales (H10/H11).
- Las filas locales que ya se descargaron **antes** de este cambio con ids de Supabase sin traducir no se corrigen solas: sólo se reescriben cuando la fila vuelve a bajar. Si se detectan ventas con detalle o pagos cruzados, conviene revisarlas comparando por `uuid_sync`.
- Prueba manual sugerida: con ids distintos en local y nube para la misma venta, hacer un PULL y comprobar por `uuid_sync` que detalle, pagos y Kardex locales quedan ligados a la venta local correcta.

---

## H01 — La restauración no pausaba la sincronización

**Archivos:** `lib/services/sync_service.dart`, `lib/services/backup_service.dart`.

**Cambio:**
- `SyncService`:
  - contador de pausas `_pausas` (tolera pausas anidadas) y getter `enPausa`;
  - `Future<void> pausar({maxEspera = 60 s, intervalo = 100 ms})`: marca la pausa y **espera** a que termine el ciclo en curso (`_syncing`). Si no termina en 60 s, deshace su propia pausa y lanza `TimeoutException` con un mensaje en español, para no restaurar encima de una sincronización activa;
  - `void reanudar()`: quita una pausa (nunca deja el contador negativo);
  - `syncNow()` sale de inmediato si está en pausa, **antes** de cualquier otra verificación; esto cubre el `Timer.periodic` de 30 s y el botón de Configuración;
  - `syncingParaPruebas` (`@visibleForTesting`) para simular un ciclo en curso en las pruebas.
- `BackupService.restaurarRespaldo()`: `await SyncService.instance.pausar(); try { … } finally { SyncService.instance.reanudar(); }` alrededor de la restauración local y de la nube.

**Pruebas nuevas:** `test/sync_pausa_test.dart` (6 casos): `syncNow` no sincroniza en pausa, pausas anidadas y `reanudar` de más, `pausar` espera al ciclo en curso, tiempo máximo con excepción y sin pausa colgada, y la restauración libera la pausa tanto si falla como si termina bien.

**Verificación:** `flutter analyze` sin errores (51 avisos, sin cambios respecto a H09); `flutter test`: 54 pasan, los mismos 8 fallos previos.

**Nota:** si al restaurar hay un ciclo de sincronización atorado más de 60 s, la restauración no se ejecuta y la pantalla muestra el error; basta con reintentar.

---

## H02 — Cerrar el corte no ejecutaba una sincronización

**Archivos:** `lib/screens/corte_view.dart`, `lib/services/sync_service.dart`.

**Cambio:**
- `SyncService`:
  - `tablasCierreCorte = ['tbl_cortes_caja', 'tbl_ventas', 'tbl_movimientos_caja']`;
  - `contarPendientes(tablas)`: `SELECT COUNT(*) … WHERE sincronizado = FALSE` por tabla (la misma consulta de Configuración);
  - `sincronizarYVerificar(tablas, limite: 30 s)`: si hay un ciclo en curso lo espera, luego ejecuta `syncNow()` con tiempo máximo y devuelve `true` sólo si no quedan pendientes. **Nunca lanza**: sin conexión, en pausa (H01), por tiempo o por error devuelve `false`.
- *Confirmar y Cerrar Turno* (`corte_view.dart`): después de un `cerrarCorte()` exitoso, en modo local muestra "Turno cerrado. Sincronizando con la nube...", ejecuta `sincronizarYVerificar` y avisa:
  - "Turno cerrado y sincronizado con la nube. Diferencia: $X", o
  - "Turno cerrado. Quedan datos pendientes de subir; se enviarán al recuperar conexión. Diferencia: $X".
  Se conserva la diferencia que ya mostraba el mensaje anterior. En Modo Solo Nube el mensaje no cambia. El cierre ya guardado no se revierte por ningún fallo de sincronización; si `cerrarCorte()` falla, no se intenta sincronizar.
- Nueva función `mensajeCierreTurno(sincronizado:, diferencia:)` para los dos textos.

**Pruebas nuevas:** `test/cierre_corte_sync_test.dart` (4 casos: los dos mensajes, las tablas verificadas y que un fallo de sincronización devuelve `false` sin lanzar).

**Verificación:** `flutter analyze` sin errores (51 avisos, sin cambios); `flutter test`: 58 pasan, los mismos 8 fallos previos.

**Prueba manual sugerida:** cerrar un corte con internet y revisar en Supabase que aparece cerrado sin esperar al temporizador; repetir sin internet y comprobar el mensaje de pendientes.

---

## H14 — Las promociones con `fecha_fin` nula no se aplicaban

**Archivos:** `lib/repositories/catalogos_repository.dart`, `lib/models/promocion.dart`, `lib/screens/productos_view.dart`.

**Cambio:**
- `obtenerPromocionesVigentes()` y `obtenerPromocionesVigentesPorProductos()`, en las dos ramas:
  - Local: `AND CURRENT_DATE >= fecha_inicio AND (fecha_fin IS NULL OR CURRENT_DATE <= fecha_fin)` (antes `BETWEEN`).
  - Nube: `.or('fecha_fin.is.null,fecha_fin.gte.$nowStr')` (antes `.gte('fecha_fin', nowStr)`).
- `Promocion.fechaFin` pasa a `DateTime?`; `fromMap` deja `null` cuando la columna es nula (antes `parseDateTime(null)` la convertía en `DateTime.now()` y aparentaba vencer hoy). El modelo no tiene `toMap`.
- `productos_view.dart`: la lista de promociones muestra "Sin fecha de fin" cuando es nula; el formulario de edición conserva su fecha por defecto y sigue exigiendo la fecha al guardar.

**Pruebas nuevas:** `test/promocion_fecha_fin_test.dart` (3 casos: `fecha_fin` nula queda `null`, fecha en texto y `DateTime` directo).

**Verificación:** `flutter analyze` sin errores (51 avisos, sin cambios); `flutter test`: 61 pasan, los mismos 8 fallos previos.

**Prueba manual sugerida:** poner `fecha_fin = NULL` a una promoción activa con `fecha_inicio` pasada y comprobar que se aplica en caja (local y nube).

---

## H13 — Los permisos de "ver" no restringían la navegación

**Archivos:** `lib/models/permisos_ventanas.dart`, `lib/screens/home_screen.dart`, `lib/screens/ventas_view.dart`, `lib/screens/productos_view.dart`, `lib/screens/usuarios_view.dart`, `test/home_admin_guard_test.dart`.

**Cambio:**
- `PermisosVentanas`:
  - claves nuevas `cortes_caja`, `movimientos_caja`, `promociones_editar` con getters (`cortesCaja`, `movimientosCaja`, `promocionesEditar`) y parámetros en `copyWith`;
  - valores por defecto iguales al `DEFAULT` de la columna (`true`, `true`, `false`) en `_defaultPermisos()` y `cajero()`; `todos()` las pone en `true`. Si una clave falta en el JSON se toma el valor por defecto (vía `_normalizarPermisos`, como antes). `cajero()` ahora también declara `configuracion: false` de forma explícita (antes faltaba y valía `false` igual);
  - `modulos`, `puedeAbrirModulo(modulo)` y `primerModulo`: reglas de la tabla del hallazgo (Ventas → `punto_venta`, Clientes → `clientes_ver`, Productos/Inventario → `inventario_ver`, Corte → `cortes_caja`, Reportes → `reportes_ver`, Configuración → `configuracion` o `usuarios_gestionar`).
- `HomeScreen`:
  - cada botón de módulo se oculta sin permiso;
  - F1–F4 pasan por `_irAModulo`, que ignora el atajo si no hay permiso (en los dos manejadores de teclado). En el segundo manejador F2 abría `'Créditos'`, un módulo inexistente; ahora abre Clientes como el primero;
  - al iniciar sesión se abre `primerModulo` en lugar de Ventas fijo; el área de trabajo (`_buildAreaTrabajo`) nunca muestra un módulo no permitido y, si el usuario no tiene ninguno, muestra "Tu usuario no tiene acceso a ningún módulo. Pide al administrador que te asigne permisos.";
  - el botón *Mov. Caja* del indicador de turno se oculta y no abre el diálogo sin `movimientos_caja`;
  - compatibilidad con `HomeScreen(userType: …)` sin usuario: `Administrador` recibe `todos()` y cualquier otro `cajero()` (antes un mapa vacío). La app real siempre pasa `usuario` desde el login.
- `ventas_view.dart`: F7/F8 (y sus botones) sin `movimientos_caja` muestran "No tienes permiso para registrar entradas o salidas de efectivo." y no abren el diálogo.
- `productos_view.dart` (pestaña Promociones): "Nueva Promoción", editar y desactivar se ocultan y se bloquean sin `promociones_editar`.
- `usuarios_view.dart`: interruptores para `cortes_caja` y `movimientos_caja` (tarjeta Punto de Venta / Caja) y `promociones_editar` (tarjeta Inventario y Catálogo).

**Pruebas:** `test/home_admin_guard_test.dart` reescrito (9 casos): valores por defecto de las claves nuevas, `todos()`, cajero sólo abre Ventas/Clientes/Productos/Inventario/Corte, primer módulo permitido, regla de Configuración, botón Configuración según permisos y por `userType`, **usuario sin `reportes_ver` no ve Reportes** y **usuario sin `punto_venta` no abre Ventas con F1**. Las dos pruebas que fallaban desde la línea base buscaban un botón "Usuarios" que no existe en la barra (Usuarios está dentro de Configuración); ahora verifican el botón Configuración.

**Verificación:** `flutter analyze` sin errores (51 avisos, sin cambios); `flutter test`: 70 pasan, **6 fallos** (los 2 de `home_admin_guard_test.dart` quedaron resueltos; siguen los 5 de `usuarios_test.dart` y 1 de `ventas_tickets_test.dart` de la línea base).

**Nota para el equipo:** usuarios existentes que sólo tienen los permisos por defecto (`punto_venta`) dejarán de ver Clientes, Productos, Inventario y Reportes, que antes abrían sin control. Revisar los permisos de cada usuario en Configuración > Usuarios después de instalar este cambio.

---

## H06 — El folio se calculaba como `MAX(id_venta) + 1`

**Archivos:** `lib/models/folio_venta.dart` (nuevo), `lib/repositories/ventas_repository.dart`.

**Cambio:**
- Nuevo formato por terminal: `T-<TERMINAL_ID>-000001` (por ejemplo `T-CAJA_01-000001`), con la clase pura `FolioVenta`:
  - `terminalNormalizada`: mayúsculas, sólo `A-Z 0-9 _ -`, y recorte a **11 caracteres** porque `tbl_ventas.folio_ticket` es `VARCHAR(20)` (`T-` + 11 + `-` + 6 dígitos = 20);
  - `prefijo`, `patron` (`^T-<ID>-[0-9]+$`), `formatear`, `consecutivo` y `siguiente` (máximo **numérico** del sufijo + 1).
- `registrarVenta()`, rama **local**: dentro de la transacción toma `pg_advisory_xact_lock(330106)` y calcula `MAX(CAST(substring(folio_ticket FROM '([0-9]+)$') AS BIGINT)) + 1` sólo sobre `folio_ticket ~ '^T-<ID>-[0-9]+$'`. Ya no usa `id_venta`.
- `registrarVenta()`, rama **nube**: toma los 50 folios más recientes (`fecha_registro`) con el prefijo de la terminal (`like`), vuelve a filtrarlos con la expresión exacta (en `like` el `_` es comodín) y calcula el siguiente con `FolioVenta.siguiente`.
- **Folios existentes:** no se modifican. Los del formato anterior (`T-000123`) no coinciden con el patrón y se ignoran; la primera venta con el cambio será `T-<ID>-000001`.
- Revisión de dónde se muestra o busca el folio: `ticket_dialog.dart` (encabezado y "Ticket: …"), `ventas_view.dart` (lista, detalle y cancelación), `configuracion_view.dart` (reimpresión) y `reportes_view.dart` muestran el texto completo sin recortarlo; `facturas_view.dart` busca con `ILIKE '%…%'`, que funciona igual con el formato nuevo. No hubo que cambiarlos.

**Pruebas nuevas:** `test/folio_venta_test.dart` (8 casos): formato, terminales distintas, máximo numérico, folios anteriores y de otras terminales ignorados (incluido `T-CAJAX01-…`, que `like` sí traería), inicio en 1, paso de 999999 a 1000000, normalización y largo máximo de 20, y patrón igual al de la consulta SQL.

**Verificación:** `flutter analyze` sin errores (51 avisos, sin cambios); `flutter test`: 78 pasan, los mismos 6 fallos previos. Además se ejecutaron el candado y la consulta del folio contra la base local dentro de una transacción con `ROLLBACK` (no se escribió nada): con `T-000123`, `T-CAJA_01-000007`, `T-CAJA_01-000012`, `T-CAJA_02-000099` y `T-CAJAX01-000500` devuelve 13.

**Notas para el equipo:**
- Cada caja debe tener un `TERMINAL_ID` distinto **en sus primeros 11 caracteres** (hoy la caja usa uno de 7).
- Con un `TERMINAL_ID` de 11 caracteres el folio llega a 20; a partir del consecutivo 1 000 000 ya no cabría. Con el `TERMINAL_ID` actual cabe hasta el 9 999 999.
- En Modo Solo Nube, si la caja tiene ventas locales todavía sin subir, el folio calculado en la nube puede repetir uno de ellos; esa venta local fallaría al subir por `UNIQUE`. Era igual con el cálculo anterior y se evita sincronizando antes de trabajar sólo en la nube.

---

## H12 — El modo local o nube sólo se decidía al arrancar

**Archivos:** `lib/services/database_service.dart`, `lib/screens/home_screen.dart`.

**Cambio (opción segura, sin cambiar de modo en caliente):**
- `DatabaseService`:
  - si `init()` cae en Modo Solo Nube, guarda los datos de conexión y llama a `iniciarVigilanciaLocal()`: cada **60 s** prueba `SELECT 1` contra PostgreSQL local con una **conexión aparte** (no toca ni reemplaza ningún pool) y el mismo límite de **1.5 s**;
  - cuando la base local responde, pone `localDisponibleDeNuevo` (`ValueNotifier<bool>`) en `true` y detiene la vigilancia. Un error en la prueba sólo espera al siguiente intervalo;
  - `isCloudOnlyMode` **no cambia** durante la sesión (quedó documentado en el campo);
  - `detenerVigilanciaLocal()`, `vigilandoLocal` y `verificarLocalAhora()`; la prueba puede sustituirse con el parámetro `probar` (para pruebas sin base de datos).
- `HomeScreen`:
  - en Modo Solo Nube muestra junto a "PUNTO DE VENTA" el indicador naranja **"Trabajando sólo en la nube"** (con explicación en el tooltip); el texto se recorta con puntos suspensivos si falta espacio;
  - cuando `localDisponibleDeNuevo` pasa a `true`, el indicador cambia a verde **"Base local disponible: reinicie el programa"** y aparece un aviso de 30 s: "La base de datos local ya está disponible. Cierre y vuelva a abrir el programa para regresar al modo local." (`HomeScreen.avisoReinicioLocal`).

**Pruebas nuevas:** `test/modo_nube_vigilancia_test.dart` (4 casos): sigue probando mientras no responde, al responder avisa y se detiene sin cambiar `isCloudOnlyMode`, un error no detiene la vigilancia, y el indicador y el aviso aparecen en `HomeScreen`.

**Verificación:** `flutter analyze` sin errores (51 avisos, sin cambios); `flutter test`: 82 pasan, los mismos 6 fallos previos.

**Prueba manual sugerida:** detener el servicio de PostgreSQL, abrir el programa (debe verse "Trabajando sólo en la nube"), volver a iniciar PostgreSQL y esperar menos de dos minutos al aviso de reinicio.

---

## H15 — El archivo `.env` se empaquetaba dentro del ejecutable

**Archivos:** `pubspec.yaml`, `lib/main.dart`, `lib/services/config_env.dart` (nuevo).

**Cambio:**
- `pubspec.yaml`: se quitó `.env` de `flutter: assets:` (era el único asset, así que se quitó la sección).
- Nueva clase `ConfigEnv`:
  - `rutasCandidatas(...)`, en este orden: `<carpeta del ejecutable>\.env` (`File(Platform.resolvedExecutable).parent`), `%APPDATA%\Abarrotes3M\.env` y `Directory.current\.env` (para `flutter run`), sin repetir rutas;
  - `cargar()`: usa el primero que exista y lo carga con `dotenv.testLoad(fileInput: contenido)` (la versión instalada, `flutter_dotenv` 5.2.1, no tiene `loadFromString`); convierte CRLF a LF;
  - si no encuentra ninguno, registra el aviso con `debugPrint` y deja `dotenv` inicializado vacío, así `DatabaseService` usa sus valores por defecto (`localhost`, `5432`, `CAJA_01`, etc.). Antes, si faltaba el asset, leer `dotenv.env` lanzaba `NotInitializedError`.
- `main.dart`: `await ConfigEnv.cargar()` en lugar de `dotenv.load(fileName: '.env')`.

**Pruebas nuevas:** `test/config_env_test.dart` (5 casos con carpetas temporales, sin usar el `.env` real): orden de búsqueda, sin `APPDATA` y sin duplicados, gana el primero que existe (con CRLF), sin `.env` quedan los valores por defecto, y `pubspec.yaml` ya no declara `.env` como asset.

**Verificación:**
- `flutter analyze` sin errores (51 avisos, sin cambios); `flutter test`: 87 pasan, los mismos 6 fallos previos.
- `flutter build windows --release` compiló y **`build\windows\x64\runner\Release\data\flutter_assets\` ya no contiene `.env`** (sólo `AssetManifest.bin`, `FontManifest.json`, `fonts`, `NativeAssetsManifest.json`, `NOTICES.Z` y `shaders`).
- `flutter pub get` modificó `pubspec.lock` (quitó `listen` y bajó `test_api` a 0.7.12, ajustes del SDK local de Flutter, no de este cambio); no se incluyó en el commit.

---

## H16 — Código sin uso

**Verificación previa:** búsqueda de imports (`import`/`export` relativos y `package:abarrotes3m/...`) en `lib/` y `test/`: ninguno de los archivos borrados se importa, salvo entre ellos (`turnos_repository.dart` → `turno.dart`, `inventario_service.dart` → `item_inventario.dart`).

**Cambio:**
- Borrados:
  - `lib/repositories/turnos_repository.dart` y `lib/models/turno.dart` (usaban `tbl_turnos`, que no existe; el flujo vigente es `CortesCajaRepository`);
  - `lib/services/inventario_service.dart` y `lib/models/item_inventario.dart` (lista de prueba en memoria);
  - `lib/models/categoria.dart`, `lib/models/cliente.dart`, `lib/models/usuario.dart`, `lib/models/inventario.dart` y `lib/models/pago_venta.dart` (nadie los importaba; los modelos vigentes son `cliente_db.dart`, `usuario_db.dart`, etc.).
- **`lib/screens/facturas_view.dart` no se tocó**: no está enlazada desde ninguna pantalla; queda pendiente la decisión del equipo (ver notas).
- `README.md`: se reemplazó la plantilla de Flutter por una descripción del sistema, cómo preparar `.env` (y dónde se busca, H15), `flutter pub get`, `flutter run -d windows`, `flutter analyze`/`flutter test` y `flutter build windows --release`.
- `sql/migration_offline_sync.sql` → `sql/historico/migration_offline_sync.sql`, con un encabezado que indica que es histórica, que no corresponde al esquema vigente de 14 tablas y que no debe ejecutarse.

**Pruebas:** no aplica prueba nueva (sólo se borró código sin uso).

**Verificación:** `flutter analyze` sin errores (51 avisos, sin cambios); `flutter test`: 87 pasan, los mismos 6 fallos previos.

---

## H03 — Integración con impresora, cajón de dinero y báscula

**Dependencias nuevas** (`flutter pub add`, versiones estables resueltas para el SDK del proyecto):

| Paquete | Versión | Uso |
|---|---|---|
| `esc_pos_utils_plus` | 2.0.4 | Genera los bytes ESC/POS (texto, alineación, negritas, imagen raster, corte). |
| `win32` | 6.4.0 | Cola de impresión de Windows: `EnumPrinters`, `OpenPrinter`, `StartDocPrinter` (`RAW`), `StartPagePrinter`, `WritePrinter`, `EndPagePrinter`, `EndDocPrinter`, `ClosePrinter`. Ya era dependencia transitiva; ahora es directa. |
| `ffi` | 2.2.0 | Memoria nativa (`Arena`) para las llamadas a Windows. Ya era transitiva. |
| `image` | 4.3.0 | Logotipo: decodificar `logo_base64`, escalar y pasar a blanco y negro. Se fijó en 4.3.0 porque `archive` 3.x (que usa `excel`) no admite versiones más nuevas. |
| `flutter_libserialport` | 0.6.0 (`libserialport` 0.3.0+1) | Puerto serial de la báscula. **Usa la biblioteca C `libserialport`, licencia LGPL-3.0+, enlazada dinámicamente** (`serialport.dll` junto al ejecutable). Compiló en Windows sin problemas, así que no fue necesario `serial_port_win32`. |

`pubspec.lock` cambió por las dependencias nuevas y, además, el SDK local de Flutter quitó `listen` y bajó `test_api` a 0.7.12 (no lo pidió este cambio). También cambiaron `windows/flutter/generated_plugin_registrant.cc` y `generated_plugins.cmake` (registro del plugin serial, generados por Flutter).

**Archivos nuevos:**
- `lib/models/ticket_impresion.dart`: `TicketImpresion` (folio, fecha, cajero, cliente, partidas, totales, pagos, reimpresión) y `TicketLineaItem` (movido desde `ticket_dialog.dart`, que lo reexporta). `TicketImpresion.desdeVentaCompleta(...)` arma el ticket desde `obtenerUltimaVentaCompletada()`. Es la fuente común de la vista previa y de la impresión.
- `lib/services/dispositivos/cp850.dart`: codificación CP850 (tabla `ESC t 2`) para que salgan "ñ á é í ó ú ¿ ¡"; lo que no existe en la tabla sale como `?`.
- `lib/services/dispositivos/config_dispositivos.dart`: lee las claves de `SharedPreferences` de Configuración (`impresora_*`, `cajon_*`, `bascula_*`) y la regla `debeAbrirCajon`.
- `lib/services/dispositivos/impresora_service.dart`:
  - `componerTicket(...)` (sin hardware): acomoda el ticket a 48 columnas (80 mm) o 32 (58 mm) con las mismas reglas de `TicketDialog`: nombre, dirección, teléfono, RFC, encabezado extra, folio, fecha, cajero, datos del cliente (si `imprimir_datos_cliente`), partidas con precio unitario opcional y descripción completa (varios renglones) o recortada, artículos, subtotal/IVA, TOTAL, formas de pago, cambio, mensaje, pie y leyenda `*** REIMPRESIÓN - COPIA ***` / `[COPIA]`;
  - `generarTicket(datos, conf, anchoMm:)`: `ESC @`, tabla CP850, líneas en blanco superiores, logotipo (escalado a máx. 576 puntos a 80 mm o 384 a 58 mm, fondo blanco, escala de grises, `GS v 0`; si falla, el ticket sale sin logotipo), texto, líneas en blanco inferiores y corte (`GS V 0`);
  - `generarTicketPrueba(...)`: acentos, ñ, ¿ ¡, una línea de exactamente 48 (o 32) caracteres y corte;
  - `listarImpresoras()` (`EnumPrinters`, nivel 4, locales y de red) y `enviarRaw(nombre, bytes)` (modo `RAW`, todo liberado con `try/finally`; errores como `ImpresoraException` con mensaje en español);
  - `imprimirTicket(datos, conf)`: usa la impresora y el ancho configurados.
- `lib/services/dispositivos/cajon_service.dart`: `bytesAperturaCajon()` = `1B 70 00 19 FA`; `abrirCajon()` lo envía por `enviarRaw` a la impresora configurada.
- `lib/services/dispositivos/bascula_service.dart`:
  - `interpretarRespuesta(texto)`: acepta espacios, coma o punto, `kg`/`KG`/sin unidad y `\r\n`; convierte `g` y `lb`; acepta prefijos de estado como `ST,GS,`; devuelve `null` si no hay número o si trae inestable/sobrecarga/error (`US,`, `OL`, `OVER`, `ERR`, `?`, `---`, etc.) o peso negativo;
  - `leerPeso({puerto, baud})`: abre el puerto (8N1, sin control de flujo), limpia la entrada, envía `P`, lee hasta `\n` o 1.5 s y **siempre** cierra el puerto; corre en otro isolate para no congelar la pantalla;
  - `listarPuertos()`.

**Pantallas:**
- **Configuración > Impresora de Tickets:** el campo de texto del nombre pasó a una lista con las impresoras de Windows (botón para volver a buscar); si la guardada ya no aparece, se conserva y se marca "(no encontrada)". *Probar impresión* imprime el ticket de prueba y muestra el resultado o el error. "Red / IP" y "Bluetooth" quedan marcadas "(no disponible)" (el hardware real es USB); la conexión guardada siempre es USB / Windows Spooler.
- **Configuración > Cajón de Dinero:** *Probar apertura* llama a `abrirCajon()`. "Puerto Serial Directo a PC" queda "(no disponible)"; el disparo es siempre por la impresora (RJ11).
- **Configuración > Báscula:** el selector de puerto se llena con `listarPuertos()` (conserva el guardado marcándolo "(no encontrado)"); *Probar lectura de peso* lee con el puerto y la velocidad de la pantalla y muestra el peso o el error.
- **Cobro (`ventas_view.dart`):** al registrarse la venta, sin bloquear la caja:
  1. si `debeAbrirCajon` (pago en Efectivo o Mixto, `cajon_auto` activo y disparo por impresora), abre el cajón;
  2. si `imprimir_ticket` (o el cobro pidió imprimir), imprime el ticket de la venta recién registrada directamente en la impresora. Antes se abría la vista previa de reimpresión; ahora se imprime y la vista previa sigue en *Reimprimir Último Ticket*.
  Un fallo de impresión o del cajón **no** revierte ni bloquea la venta: avisa "Venta registrada, pero no se pudo imprimir el ticket: … Use "Reimprimir Último Ticket"." o "No se pudo abrir el cajón: …".
- **`TicketDialog`:** *Imprimir* llama a `ImpresoraService.imprimirTicket` con el mismo `TicketImpresion` de la vista previa y avisa éxito o error (cubre *Reimprimir Último Ticket* y la prueba con último ticket de Configuración). El constructor existente se conserva; hay además `TicketDialog.desdeTicket`.
- **Báscula en la venta:** en el diálogo de cantidad de productos a granel, si `bascula_habilitar` está activo aparece **Leer báscula**, que pone el peso redondeado a 3 decimales; si falla, avisa y deja capturar el peso a mano. No se lee en cada tecla.
- **Lectores de código:** sin cambios.

**Pruebas nuevas (sin hardware):** `test/dispositivos_test.dart` (15 casos):
- `interpretarRespuesta` con `"  0.450 kg\r\n"`, `"0,450KG"`, `"1.250\r\n"`, `"1.000 KG"`, `"ST,GS,+0.450kg"`, gramos, libras, cadena vacía, `"\r\n"`, basura, `US,`, `OL`, negativo y `?`;
- `bytesAperturaCajon()` = `1B 70 00 19 FA`, regla de apertura automática y ancho de papel;
- CP850 de `ñÑáéíóú¿¡`;
- `generarTicket`: ninguna línea pasa de 48 columnas a 80 mm (ni de 32 a 58 mm) con y sin precio unitario, descripción completa y reimpresión; contiene folio y total; selecciona CP850; codifica la ñ; termina con `GS V 0`; logotipo inválido no impide imprimir; logotipo válido se escala a 576/384 y se imprime con `GS v 0`;
- impresión de prueba con acentos, ñ, ¿ ¡, línea de 48 y corte.

**Verificación:**
- `flutter analyze` sin errores (52 avisos: 1 nuevo de tipo *info*, `value` obsoleto en el `DropdownButtonFormField` de la impresora, igual que los demás selectores de esa pantalla; `initialValue` no refrescaría la lista al cargar las impresoras).
- `flutter test`: 102 pasan, los mismos 6 fallos previos.
- `flutter build windows --release` compila; `Release\` incluye `flutter_libserialport_plugin.dll` y `serialport.dll`, y sigue sin `data\flutter_assets\.env`.
- Prueba de humo en esta PC de desarrollo (sin los equipos de la caja; no se envió nada a ninguna impresora): `listarImpresoras()` devolvió las 4 impresoras instaladas, `enviarRaw` a una impresora inexistente devolvió "No se encontró la impresora "…" en Windows (error 1801)." y `listarPuertos()` cargó `libserialport` y devolvió una lista vacía (no hay puertos COM en esta PC).

---

## Notas para el equipo (fuera del código)

### H08 — Secuencia local del Kardex (no se ejecutó)
Si antes de este cambio ya se copiaron `id_movimiento_inv` entre bases (por PULL o restauración), sincronizar la secuencia local en cada caja con:

```sql
SELECT setval(pg_get_serial_sequence('tbl_movimientos_inventario','id_movimiento_inv'),
              (SELECT MAX(id_movimiento_inv) FROM tbl_movimientos_inventario));
```

Ejecutarlo también en Supabase si hubo restauraciones hacia la nube.

### H15 — `.env` en la instalación
El `.env` ya **no viaja dentro del ejecutable**. Al instalar o actualizar una caja, copiar el `.env` aparte a uno de estos lugares (se usa el primero que exista):
1. la carpeta del ejecutable: `build\windows\x64\runner\Release\.env` (o la carpeta donde se instale `abarrotes3m.exe`);
2. `%APPDATA%\Abarrotes3M\.env` (recomendado: no se pierde al reemplazar la carpeta `Release`).

Cambiar una credencial ya no obliga a recompilar: basta con editar ese archivo y reiniciar el programa. Conviene limitar los permisos de lectura del archivo al usuario de Windows de la caja. Si no se encuentra ningún `.env`, el programa arranca con los valores por defecto y lo registra en el log.

### H06 — `TERMINAL_ID`
Cada caja debe tener un `TERMINAL_ID` distinto en sus primeros 11 caracteres (el folio es `T-<TERMINAL_ID>-000001` y la columna admite 20 caracteres).

### H13 — Permisos después de instalar
Revisar en Configuración > Usuarios los permisos de cada usuario: quien sólo tenga `punto_venta` dejará de ver Clientes, Productos, Inventario y Reportes. Las claves nuevas `cortes_caja`, `movimientos_caja` y `promociones_editar` toman `true`, `true` y `false` si no están en el JSON.

### H16 — Decisión pendiente sobre `facturas_view.dart`
`lib/screens/facturas_view.dart` no está enlazada desde ninguna pantalla. Se dejó intacta. El equipo debe decidir si se enlaza (por ejemplo desde Ventas o Reportes) o se elimina.

### Pruebas que fallaban desde antes de estos cambios
Siguen fallando 6 pruebas que ya fallaban en `ac3d085`: 5 en `usuarios_test.dart` (`LateInitializationError: terminalId`, las pruebas no inicializan `DatabaseService`) y 1 en `ventas_tickets_test.dart` (`RenderFlex overflowed by 52 pixels` en el tamaño de pantalla de la prueba). Las 2 de `home_admin_guard_test.dart` quedaron resueltas en H13.

### H03 — Pruebas con hardware
El código se probó sin los equipos (pruebas unitarias, compilación y prueba de humo en la PC de desarrollo). **Ninguna prueba con el hardware real de la caja se ha hecho todavía.** Marcar cada una al realizarla en la caja:

| # | Prueba | Estado |
|---|---|---|
| 1 | *Probar impresión* imprime en la **EC Line** con acentos y ñ correctos ("ñ á é í ó ú ¿ ¡") y la línea de 48 caracteres cabe en un renglón. | Pendiente |
| 1b | Lo mismo en la **3nStar**. | Pendiente |
| 2 | Una venta en **efectivo** imprime el ticket y **abre el cajón**. | Pendiente |
| 2b | Una venta con **tarjeta** imprime el ticket y **no** abre el cajón. | Pendiente |
| 3 | *Probar lectura de peso* muestra el mismo peso que el visor de la báscula con **0.450 kg**. | Pendiente |
| 3b | Lo mismo con **1.000 kg**. | Pendiente |
| 4 | Con la impresora **desconectada**, la venta se registra igual y aparece el aviso del error. | Pendiente |

Puntos a confirmar durante esas pruebas:
- **Báscula Torrey L-PCR:** el comando `P` y el formato de respuesta vienen de documentación general de Torrey. Si la báscula responde distinto (otro comando, otro formato, otra marca de inestable), ajustar `BasculaService.comandoPeso` o `interpretarRespuesta` y agregar la respuesta real a `test/dispositivos_test.dart`. Revisar en el Administrador de dispositivos qué puerto COM asigna Windows al convertidor USB-serial.
- **Tabla de caracteres:** se usa CP850 (`ESC t 2`). Si alguna impresora muestra mal los acentos, revisar en su manual el número de tabla para CP850/CP858 y ajustar `Cp850Codec.tablaEscPos`.
- **Cajón:** el pulso es `1B 70 00 19 FA` (pin 2). Si el cajón no abre, probar el pin 5 (`1B 70 01 19 FA`) en `CajonService.bytesAperturaCajon`.
- **Logotipo:** confirmar que se ve bien a 576 puntos; si sale muy grande, reducir `ImpresoraService.puntosLogo`.
- **Licencia:** `flutter_libserialport` enlaza dinámicamente `libserialport` (LGPL-3.0+); distribuir `serialport.dll` como archivo aparte (así queda en `Release\`) cumple con el enlace dinámico.
