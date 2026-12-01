# Hallazgos técnicos a corregir en código — Abarrotes 3M

Repositorio: `E:\Abarrotes\Abarrotes-3M` (Flutter Desktop para Windows, Dart, PostgreSQL local + Supabase).
Fecha de revisión: 1 de diciembre de 2026.

Este archivo enumera **14 hallazgos que se pueden corregir sólo con cambios en el código** del repositorio, sin tocar el esquema de la base de datos. H03 (impresora, cajón y báscula) se incluye porque ya se identificó el hardware real de la caja; su prueba final debe hacerse con los equipos conectados. Cada hallazgo indica dónde está el problema, qué cambiar y cómo comprobar que quedó resuelto.

## Reglas para quien corrige

1. **No modificar el esquema de la base de datos** (tablas, columnas, tipos, restricciones). Las 14 tablas son iguales en PostgreSQL local y Supabase; ningún arreglo de esta lista necesita cambiarlas.
2. Cada repositorio tiene **dos ramas** por método: local (`DatabaseService.transaction` / `query`) y nube (`_db.supabase…`), elegidas por `DatabaseService.isCloudOnlyMode`. Si un arreglo toca una rama, revisar si la otra necesita el mismo cambio.
3. Toda fila local nueva o modificada debe quedar con `sincronizado = FALSE` y `terminal_origen = _db.terminalId`, como hace el código actual.
4. Trabajar en una rama de Git y hacer **un commit por hallazgo** con el número en el mensaje (por ejemplo `fix(H07): kardex en cancelación con devolución`).
5. Al terminar cada hallazgo: `flutter analyze` sin errores nuevos y `flutter test` en verde. Agregar las pruebas indicadas cuando el código sea comprobable sin base de datos.
6. No cambiar textos de la interfaz que no estén relacionados con el hallazgo.

## Orden sugerido

H07 → H08 → H10 → H11 → H09 → H01 → H02 → H14 → H13 → H06 → H12 → H15 → H16 → H03.
Los primeros son pequeños y de bajo riesgo; H09, H13 y H03 son los más amplios. H03 va al final porque agrega dependencias nuevas y necesita probarse con el hardware.

## Resumen

| # | Hallazgo | Archivos | Riesgo del cambio |
|---|---|---|---|
| H01 | La restauración no pausa la sincronización | `sync_service.dart`, `backup_service.dart` | Bajo |
| H02 | Cerrar el corte no sincroniza | `corte_view.dart` | Bajo |
| H03 | No hay integración con impresora, cajón ni báscula | `ticket_dialog.dart`, `configuracion_view.dart`, `ventas_view.dart`, servicios nuevos | Alto (hardware y dependencias nuevas) |
| H06 | Folio `MAX(id_venta)+1` choca entre terminales | `ventas_repository.dart` | Medio |
| H07 | Cancelación con devolución falla por Kardex incompleto | `ventas_repository.dart` | Bajo |
| H08 | PK del Kardex mal declarada en sync y respaldo | `sync_service.dart`, `backup_service.dart` | Bajo |
| H09 | El PULL no traduce llaves foráneas a ids locales | `sync_service.dart` | Medio |
| H10 | `tbl_detalle_ventas` se descarga completa cada ciclo | `sync_service.dart` | Bajo |
| H11 | `last_pull_timestamp` en UTC contra columnas en hora local | `sync_service.dart` | Bajo |
| H12 | El modo local/nube sólo se decide al arrancar | `database_service.dart`, `home_screen.dart` | Bajo |
| H13 | Los permisos de "ver" no restringen la navegación | `home_screen.dart`, `permisos_ventanas.dart`, `usuarios_view.dart` | Medio |
| H14 | Promociones con `fecha_fin` nula nunca aplican | `catalogos_repository.dart` | Bajo |
| H15 | `.env` empaquetado dentro del ejecutable | `pubspec.yaml`, `main.dart` | Medio (cambia la instalación) |
| H16 | Código sin uso | varios | Bajo |

La numeración coincide con la tabla de hallazgos del Anexo E. H04 y H05 no están aquí: H04 ya quedó resuelto y H05 no se puede corregir sólo con código (requiere funciones nuevas en Supabase).

---

## H01 — La restauración no pausa la sincronización

**Dónde:** `lib/services/backup_service.dart` → `restaurarRespaldo()`; `lib/services/sync_service.dart`.

**Problema:** mientras se restaura un respaldo, el `Timer.periodic` de 30 s de `SyncService` puede ejecutar `syncNow()` y hacer PUSH/PULL sobre datos a medio restaurar. El plan de mantenimiento promete que la sincronización se pausa durante la restauración.

**Cambio:**
1. En `SyncService` agregar un contador o bandera de pausa:
   - `Future<void> pausar()`: marca la pausa y **espera** a que termine un ciclo en curso (mientras `_syncing == true`, esperar en intervalos cortos, con un tiempo máximo razonable, por ejemplo 60 s).
   - `void reanudar()`: quita la pausa.
   - `syncNow()` debe salir de inmediato si está en pausa.
2. En `restaurarRespaldo()` envolver toda la restauración en `await SyncService.instance.pausar(); try { … } finally { SyncService.instance.reanudar(); }`.

**Aceptación:** con la pausa activa, `syncNow()` no ejecuta PUSH ni PULL; al terminar la restauración, con éxito o con error, la sincronización vuelve a funcionar.

---

## H02 — Cerrar el corte no ejecuta una sincronización

**Dónde:** `lib/screens/corte_view.dart`, botón *Confirmar y Cerrar Turno* (llama a `_repo.cerrarCorte(...)`).

**Problema:** el plan de mantenimiento indica sincronización obligatoria al cierre de turno, pero hoy sólo sincroniza el temporizador o el botón de Configuración.

**Cambio:** después de `cerrarCorte()` exitoso, si `!DatabaseService.instance.isCloudOnlyMode`, ejecutar `await SyncService.instance.syncNow()` con un tiempo máximo (por ejemplo 30 s) y avisar al usuario el resultado:
- Si después de sincronizar no quedan registros con `sincronizado = FALSE` en `tbl_cortes_caja`, `tbl_ventas` ni `tbl_movimientos_caja`: "Turno cerrado y sincronizado con la nube".
- Si quedan pendientes o no hay conexión: "Turno cerrado. Quedan datos pendientes de subir; se enviarán al recuperar conexión".

Para contar los pendientes se puede reutilizar la consulta de Configuración (`SELECT COUNT(*) … WHERE sincronizado = FALSE`). Un fallo de sincronización **no** debe revertir ni impedir el cierre del corte.

**Aceptación:** al cerrar un corte con internet, el corte aparece cerrado en Supabase sin esperar al temporizador; sin internet el corte se cierra igual y el mensaje lo indica.

---

## H03 — No hay integración con impresora, cajón de dinero ni báscula

**Dónde:** `lib/widgets/ticket_dialog.dart` (el botón *Imprimir* sólo muestra un `SnackBar`), `lib/screens/configuracion_view.dart` (sub-pantallas `_SubPantallaImpresora`, `_SubPantallaCajon` y `_SubPantallaBascula`: guardan la configuración en `SharedPreferences`, pero nada la usa) y `lib/screens/ventas_view.dart` (cobro y diálogo de cantidad para productos a granel, donde está `_esGranel`).

**Problema:** el sistema no imprime tickets, no abre el cajón y no lee la báscula. El plan de mantenimiento da por hecho que esa comunicación existe.

### Hardware de la caja

Identificado por el equipo. Hay dos estaciones con los mismos estándares, así que el código debe servir para cualquiera de las dos impresoras.

| Dispositivo | Modelo | Conexión | Protocolo |
|---|---|---|---|
| Báscula | Torrey L-PCR (acero inoxidable) | USB con convertidor USB-serial interno; en Windows aparece como puerto COM (COM3, COM4…) | Serial 9600 baudios, 8 bits, sin paridad, 1 bit de parada. Lectura: enviar `P` (0x50); responde texto como `  0.450 kg\r\n` |
| Impresora térmica 1 | EC Line, serie 80 mm (EC-PM-80250 / 80360) | USB, instalada en Windows; puerto DK (RJ11) para el cajón | ESC/POS, papel de 80 mm, 48 columnas |
| Impresora térmica 2 | 3nStar, serie 80 mm (RPT006S / RPT008) | USB, instalada en Windows; puerto DK (RJ11) para el cajón | ESC/POS, papel de 80 mm, 48 columnas |
| Cajón de dinero | Estándar POS | Cable RJ11/RJ12 al puerto DK de la impresora | Pulso ESC/POS: bytes `1B 70 00 19 FA` enviados a la impresora |
| Lectores de código | Honeywell Voyager y Nextep | USB | Emulan teclado (HID) y envían Enter al final |

**Importante:** el protocolo de la báscula (comando `P` y formato de respuesta) viene de documentación general de Torrey y debe confirmarse con la báscula conectada. El código debe tolerar variaciones en la respuesta (espacios, unidad en mayúsculas o minúsculas, prefijos o un indicador de peso inestable).

### Dependencias nuevas

Agregar al `pubspec.yaml` en sus versiones estables vigentes y confirmar en pub.dev antes de fijarlas:

- `esc_pos_utils_plus`: genera los bytes ESC/POS (texto, alineación, negritas, corte e imagen del logotipo). Trae `image` como dependencia, que sirve para convertir `logo_base64` a monocromo.
- `win32` y `ffi`: llamadas a la cola de impresión de Windows (`OpenPrinter`, `StartDocPrinter` con tipo de datos `RAW`, `StartPagePrinter`, `WritePrinter`, `EndPagePrinter`, `EndDocPrinter`, `ClosePrinter`) y `EnumPrinters` para listar las impresoras instaladas.
- `flutter_libserialport`: puerto serial en Windows (listar puertos COM, abrir, configurar 8N1, escribir y leer con tiempo límite). Usa la biblioteca C `libserialport` (licencia LGPL-3.0+) enlazada dinámicamente; anotarlo en el resumen final. Si da problemas de compilación en Windows, la alternativa es `serial_port_win32`.

Después de agregarlas: `flutter pub get` y `flutter build windows --release` deben funcionar.

### Cambio

Crear `lib/services/dispositivos/` con tres servicios. Separar siempre **la lógica que se puede probar sin hardware** (generar bytes, interpretar respuestas) de **la que habla con el dispositivo**, para poder cubrir la primera con pruebas unitarias.

**1. `impresora_service.dart`**

- `List<String> listarImpresoras()`: nombres de las impresoras instaladas en Windows (`EnumPrinters`).
- `Future<List<int>> generarTicket(TicketImpresion datos, ConfiguracionNegocio conf, {required int anchoMm})`: arma el ticket con los mismos datos y reglas que `TicketDialog`: logotipo, nombre, dirección, teléfono, RFC, encabezado extra, folio, fecha, cajero, partidas, totales, formas de pago, cambio, mensaje, pie, líneas en blanco superior e inferior, precio unitario, descripción completa, datos del cliente y la leyenda de reimpresión. Usar `PaperSize.mm80` (48 columnas) o `PaperSize.mm58` según `impresora_ancho`. Terminar con avance de papel y corte. Extraer los datos que hoy recibe `TicketDialog` a un modelo común (`TicketImpresion`) para que la vista previa y la impresión usen la misma fuente.
- Acentos y ñ: elegir una tabla de caracteres que la impresora soporte (por ejemplo `CP858` o `CP850`) y comprobar con la prueba de impresión que salen "ñ á é í ó ú ¿ ¡".
- Logotipo: decodificar `logo_base64` con el paquete `image`, escalarlo a lo ancho del papel (como máximo 576 puntos a 80 mm), convertirlo a blanco y negro e imprimirlo como imagen raster. Si falla, imprimir el ticket sin logotipo.
- `Future<void> enviarRaw(String nombreImpresora, List<int> bytes)`: envía los bytes a la impresora de Windows en modo `RAW`, liberando todo con `try/finally`. Si la impresora no existe o Windows devuelve error, lanzar una excepción con un mensaje en español que la pantalla pueda mostrar.
- La conexión `Bluetooth` del menú de la impresora no se implementa: el hardware real es USB. Quitar esa opción o marcarla como no disponible.

**2. `cajon_service.dart`**

- `List<int> bytesAperturaCajon()`: devuelve `[0x1B, 0x70, 0x00, 0x19, 0xFA]`.
- `Future<void> abrirCajon()`: envía esos bytes con `ImpresoraService.enviarRaw` a la impresora configurada. El cajón no es un dispositivo de Windows; se abre a través de la impresora.

**3. `bascula_service.dart`**

- `static double? interpretarRespuesta(String texto)`: extrae el peso en kg. Debe aceptar espacios al inicio, coma o punto decimal, unidad `kg`, `KG` o ausente, y `\r\n` al final. Convertir `g` o `lb` a kg si aparecen. Devolver `null` si la respuesta no trae un número o trae un indicador de peso inestable o sobrecarga.
- `Future<double?> leerPeso()`: abre el puerto de `bascula_puerto` con la velocidad de `bascula_baud` (8N1), limpia el búfer de entrada, envía `P` (0x50), lee hasta `\n` o hasta 1.5 s, cierra el puerto y devuelve `interpretarRespuesta(...)`. Cerrar el puerto siempre (`try/finally`). No dejarlo abierto entre lecturas, para no bloquearlo.
- `List<String> listarPuertos()`: puertos COM disponibles.

**4. Conexión con las pantallas**

- **Configuración > Impresora de Tickets:** cambiar el campo de texto del nombre por una lista con `listarImpresoras()`, conservando el valor guardado si ya no aparece. Hacer que *Probar impresión* imprima un ticket de prueba con acentos, ñ, una línea de 48 caracteres y corte.
- **Configuración > Cajón de Dinero:** hacer que *Probar apertura* llame a `abrirCajon()`.
- **Configuración > Báscula:** llenar el selector de puerto con `listarPuertos()` y hacer que *Probar lectura de peso* muestre el peso leído o el error.
- **Cobro en `ventas_view.dart`:** cuando la venta se registra con éxito:
  1. Si `tbl_configuracion.imprimir_ticket` es verdadero, imprimir el ticket.
  2. Si la venta tuvo pago en efectivo (también en Mixto), `cajon_auto` es verdadero y `cajon_disparo` es "Vía impresora RJ11", abrir el cajón.
  Un fallo de impresión o del cajón **no** debe revertir ni bloquear la venta: mostrar un aviso y dejar disponible *Reimprimir Último Ticket*.
- **`TicketDialog`:** hacer que *Imprimir* llame a `ImpresoraService` en lugar de mostrar sólo el aviso. Esto cubre también *Reimprimir Último Ticket*.
- **Báscula en la venta:** en el diálogo de cantidad para productos a granel, si `bascula_habilitar` es verdadero, agregar el botón "Leer báscula", que pone en el campo de cantidad el peso leído (redondeado a 3 decimales). Si la lectura falla, avisar y permitir capturar el peso a mano. No leer automáticamente en cada tecla.
- **Lectores de código:** no requieren cambios; ya funcionan como teclado con el Enter final.

**5. Pruebas sin hardware**

- `interpretarRespuesta` con al menos `"  0.450 kg\r\n"`, `"0,450KG"`, `"1.250\r\n"`, cadena vacía y basura.
- `bytesAperturaCajon()` devuelve exactamente `1B 70 00 19 FA`.
- `generarTicket` con un ticket de ejemplo: los bytes contienen el folio y el total, terminan con el comando de corte, y ninguna línea de texto pasa de 48 columnas a 80 mm.

**Aceptación con hardware (anotar en el resumen final cuáles se hicieron):**

1. *Probar impresión* imprime en la EC Line y en la 3nStar con acentos y ñ correctos.
2. Una venta en efectivo imprime el ticket y abre el cajón; una venta con tarjeta imprime y no abre el cajón.
3. *Probar lectura de peso* muestra el mismo peso que el visor de la báscula, con 0.450 kg y con 1.000 kg.
4. Si se desconecta la impresora, la venta se registra igual y aparece el aviso del error.

---

## H06 — El folio se calcula como `MAX(id_venta) + 1`

**Dónde:** `lib/repositories/ventas_repository.dart` → `registrarVenta()`, en las dos ramas (local: `SELECT COALESCE(MAX(id_venta), 0) + 1`; nube: consulta equivalente).

**Problema:** `folio_ticket` es `UNIQUE`. Con dos terminales (la Etapa 2 prevé la tortillería) ambas generarían `T-000123`, y la segunda venta fallaría al subir. Además, en local los ids no coinciden con los de la nube.

**Cambio:**
- Incluir la terminal en el folio: `T-<TERMINAL_ID>-000001` (por ejemplo `T-CAJA_01-000001`). Si se prefiere un formato más corto, usar un prefijo derivado de `TERMINAL_ID`, pero debe ser único por terminal.
- Calcular el consecutivo como el máximo **numérico** del sufijo entre los folios con ese prefijo, más uno. No basarse en `id_venta`.
- En la rama local, evitar que dos ventas simultáneas tomen el mismo número: tomar un candado dentro de la transacción (`SELECT pg_advisory_xact_lock(<constante>)`) antes de calcular el folio.
- **Los folios existentes no se modifican.** El cálculo debe ignorar los folios con el formato anterior (`T-000123`) al buscar el máximo del nuevo prefijo.
- Revisar dónde se muestra o busca el folio (`ticket_dialog.dart`, `ventas_view.dart`, `facturas_view.dart`, reportes y estado de cuenta) para que el formato nuevo se vea completo y las búsquedas por folio sigan funcionando.

**Aceptación:** dos terminales con `TERMINAL_ID` distinto nunca generan el mismo folio, y una misma terminal genera folios consecutivos sin huecos por concurrencia.

---

## H07 — La cancelación con devolución falla en modo local

**Dónde:** `lib/repositories/ventas_repository.dart` → `cancelarVentaConDevolucion()`, rama local. Es el `INSERT INTO tbl_movimientos_inventario` dentro del ciclo de partidas.

**Problema:** el INSERT no envía `existencia_anterior` ni `existencia_nueva`, que en el esquema son `NOT NULL` sin valor por defecto. La transacción falla y no se puede cancelar con devolución una venta que tenga productos con `usa_inventario = TRUE`. La rama de nube sí envía esos campos.

**Cambio:** dentro de la misma transacción, por cada partida con inventario:
1. `SELECT existencia FROM tbl_productos WHERE id_producto = @p FOR UPDATE` → `existAnt`.
2. `existNueva = existAnt + cantidad`.
3. `UPDATE tbl_productos SET existencia = @existNueva, fecha_actualizacion = CURRENT_TIMESTAMP, sincronizado = FALSE, terminal_origen = @terminal …`
4. Insertar en el Kardex con `existencia_anterior = existAnt`, `existencia_nueva = existNueva`, `cantidad = +cantidad`, `tipo_movimiento = 'Cancelacion'`, `id_referencia = idVenta` y `fecha_registro = CURRENT_TIMESTAMP`, siguiendo el mismo patrón que el INSERT de `registrarVenta()`.

La comparación `== true` sobre `usa_inventario` debe usar `parseBool(...)` de `models/helpers.dart`, como en `registrarVenta()`.

**Aceptación:** una venta con productos inventariables se cancela con devolución en modo local, las existencias regresan y el Kardex muestra el movimiento `Cancelacion` con existencias anterior y nueva correctas.

---

## H08 — La PK del Kardex está mal declarada en sincronización y respaldo

**Dónde:**
- `lib/services/sync_service.dart` → `_push()`: `_pushTableWithFk(table: 'tbl_movimientos_inventario', idColumn: 'id_movimiento', …)`.
- `lib/services/sync_service.dart` → `_pull()`: `_PullConfig('tbl_movimientos_inventario', 'id_movimiento', …)`.
- `lib/services/backup_service.dart` → `_obtenerColumnaId()`: `case 'tbl_movimientos_inventario': return 'id_movimiento';`.

**Problema:** la llave primaria de la tabla es `id_movimiento_inv`; `id_movimiento` es otra columna, nullable y sin secuencia. Hoy se descarta la columna equivocada, así que `id_movimiento_inv` viaja de una base a la otra y puede causar errores de llave duplicada (en el PUSH se detiene la subida del resto de la tabla) o choques con la secuencia local tras un PULL o una restauración.

**Cambio:** usar `'id_movimiento_inv'` en los tres lugares. La columna `id_movimiento` se deja como está.

**Aceptación:** al subir, descargar o restaurar movimientos de inventario nunca se envía `id_movimiento_inv`; cada base asigna el suyo.

**Mantenimiento posterior (no es código):** si ya se copiaron ids entre bases, sincronizar la secuencia local con `SELECT setval(pg_get_serial_sequence('tbl_movimientos_inventario','id_movimiento_inv'), (SELECT MAX(id_movimiento_inv) FROM tbl_movimientos_inventario));`. Anotarlo en el resumen final para el equipo, no ejecutarlo.

---

## H09 — El PULL no traduce las llaves foráneas a ids locales

**Dónde:** `lib/services/sync_service.dart` → `_pullTable()`.

**Problema:** el PUSH traduce cada FK local a la nube buscando el `uuid_sync` del padre (`_pushTableWithFk`), pero el PULL inserta las FK con los ids **de Supabase** tal cual (`id_venta`, `id_producto`, `id_cliente`, `id_corte`, etc.). Si los ids de las dos bases difieren, las filas locales quedan ligadas a otros registros. Lo mismo pasa con `tbl_movimientos_inventario.id_referencia`, que guarda un `id_venta` sin FK.

**Cambio:**
1. Agregar a `_PullConfig` un mapa de FK con la misma forma que `FkMapping`, usando las mismas relaciones que ya declara `_push()` para cada tabla.
2. En `_pullTable()`, antes del `INSERT … ON CONFLICT`, por cada FK no nula:
   - buscar en Supabase el `uuid_sync` del padre con el id remoto (`select('uuid_sync').eq(parentIdCol, idRemoto)`);
   - buscar en local el id del padre con ese `uuid_sync`;
   - reemplazar el valor. Si el padre no existe aún en local, **omitir la fila** en este ciclo (como hace el PUSH) y no avanzar `last_pull_timestamp` más allá de ella (ver H11), para que se reintente.
3. Para `tbl_movimientos_inventario.id_referencia`: cuando `tipo_movimiento` sea `Venta` o `Cancelacion`, traducirlo como FK hacia `tbl_ventas.id_venta`. En los demás tipos dejarlo como venga.
4. Para no hacer una consulta por fila, cachear las traducciones `idRemoto → idLocal` por tabla padre durante el ciclo.

Como el PULL procesa las tablas en orden de niveles, los padres normalmente ya existen en local cuando llegan los hijos.

**Aceptación:** con ids distintos entre local y nube para la misma venta, después de un PULL el detalle, los pagos y el Kardex locales quedan ligados a la venta local correcta (comparar por `uuid_sync`).

---

## H10 — `tbl_detalle_ventas` se descarga completa en cada ciclo

**Dónde:** `lib/services/sync_service.dart` → `_pull()`: `_PullConfig('tbl_detalle_ventas', …, timestampColumn: null)`.

**Problema:** sin columna de tiempo, `_pullTable()` descarga la tabla entera cada 30 s, y el costo crece con cada venta.

**Cambio:** usar `timestampColumn: 'fecha_registro'` (la columna existe en `tbl_detalle_ventas`, `NOT NULL DEFAULT CURRENT_TIMESTAMP`) y agregar `'fecha_registro'` a la lista de columnas de esa configuración.

**Aceptación:** después del primer PULL completo, los ciclos siguientes sólo traen detalles nuevos.

---

## H11 — `last_pull_timestamp` se guarda en UTC y se compara con hora local

**Dónde:** `lib/services/sync_service.dart` → `_pull()` (lectura y escritura de `last_pull_timestamp`) y `_pullTable()` (`.gt(timestampColumn, lastPull)`).

**Problema:** las columnas son `timestamp without time zone` con hora local de la caja (Hermosillo, UTC−7), pero la marca se guarda con `DateTime.now().toUtc().toIso8601String()`. La comparación queda desfasada 7 horas: se vuelven a descargar cambios ya aplicados y, si el desfase es al revés, se pueden perder cambios. Además, la marca se toma **al terminar** el PULL, así que un cambio hecho en la nube mientras se descargaba puede quedar fuera.

**Cambio:**
- Tomar la marca **antes** de empezar las descargas y guardarla al final sólo si el ciclo terminó.
- Guardarla en el mismo formato que las columnas: hora local sin zona, `yyyy-MM-ddTHH:mm:ss.SSS` (sin `Z`).
- Restarle un margen de seguridad (por ejemplo 2 minutos) al usarla. El `INSERT … ON CONFLICT (uuid_sync) DO UPDATE` es idempotente, así que repetir filas no causa problemas.
- Si `SharedPreferences` trae un valor viejo con `Z`, convertirlo una vez a hora local.
- Para filas omitidas por FK no resuelta (H09), registrar la fecha más antigua omitida y guardar `min(marca, fecha_omitida)` para que se reintenten.

**Aceptación:** un cambio hecho en Supabase durante un PULL se descarga en el ciclo siguiente, y un ciclo sin cambios remotos no descarga filas.

---

## H12 — El modo local o nube sólo se decide al arrancar

**Dónde:** `lib/services/database_service.dart` → `init()`; aviso en `lib/screens/home_screen.dart`.

**Problema:** si PostgreSQL arranca después que la aplicación (por ejemplo, tras un corte de luz), toda la sesión queda en Modo Solo Nube y sin sincronización, y el usuario no lo sabe.

**Cambio (opción segura, sin cambiar de modo en caliente):**
1. En `DatabaseService`, cuando `isCloudOnlyMode == true`, iniciar un temporizador (por ejemplo cada 60 s) que pruebe `SELECT 1` contra PostgreSQL local con el mismo límite de 1.5 s, sin reemplazar el pool en uso.
2. Si la base local responde, exponer una bandera o un `ValueNotifier<bool> localDisponibleDeNuevo` y detener el temporizador.
3. En `HomeScreen`, mientras la app esté en Modo Solo Nube, mostrar un indicador visible ("Trabajando sólo en la nube"). Cuando `localDisponibleDeNuevo` sea `true`, mostrar un aviso que pida cerrar y volver a abrir el programa para regresar al modo local.

**No** cambiar de modo durante la sesión: los repositorios leen `isCloudOnlyMode` en cada llamada, y cambiarlo a mitad de una operación es riesgoso.

**Aceptación:** al iniciar con PostgreSQL detenido aparece el indicador de Modo Solo Nube; al levantar PostgreSQL, en menos de dos minutos aparece el aviso de reinicio.

---

## H13 — Los permisos de "ver" no restringen la navegación

**Dónde:** `lib/screens/home_screen.dart` (barra de módulos `_buildBotonModulo`, atajos F1–F4 en los dos manejadores de teclado y el `switch` del área de trabajo); `lib/models/permisos_ventanas.dart`; `lib/screens/usuarios_view.dart`.

**Problema:** sólo Configuración se oculta según permisos. `punto_venta`, `clientes_ver`, `inventario_ver` y `reportes_ver` existen pero no se verifican, así que cualquier usuario abre Ventas, Clientes, Productos, Inventario, Corte y Reportes. Además, el valor por defecto de la columna en la base trae claves que el modelo no conoce: `cortes_caja`, `movimientos_caja` y `promociones_editar`.

**Cambio:**
1. En `PermisosVentanas` agregar las claves `cortes_caja`, `movimientos_caja` y `promociones_editar`, con getters. En `_defaultPermisos()`, `todos()` y `cajero()` usar los mismos valores que el `DEFAULT` de la columna: `cortes_caja: true`, `movimientos_caja: true`, `promociones_editar: false`. `todos()` las pone en `true`. Si una clave falta en el JSON, se toma el valor por defecto (comportamiento actual de `_normalizarPermisos`).
2. Reglas de acceso en `HomeScreen`:

   | Módulo | Permiso |
   |---|---|
   | Ventas (F1) | `punto_venta` |
   | Clientes (F2) | `clientes_ver` |
   | Productos (F3) | `inventario_ver` |
   | Inventario (F4) | `inventario_ver` |
   | Corte | `cortes_caja` |
   | Reportes | `reportes_ver` |
   | Configuración | `configuracion` o `usuarios_gestionar` (sin cambio) |

   Ocultar el botón del módulo sin permiso, ignorar su atajo de teclado y, al iniciar sesión, abrir el primer módulo permitido en lugar de Ventas fijo. Si el usuario no tiene ningún módulo, mostrar un mensaje en lugar del área de trabajo.
3. En `ventas_view.dart`, F7 y F8 (entradas y salidas de efectivo) requieren `movimientos_caja`; sin permiso, mostrar un aviso y no abrir el diálogo.
4. En `productos_view.dart`, crear, editar y desactivar promociones requieren `promociones_editar`.
5. En `usuarios_view.dart` agregar los interruptores de las tres claves nuevas junto a los existentes.
6. Actualizar `test/home_admin_guard_test.dart` y agregar casos: un usuario sin `reportes_ver` no ve Reportes y un usuario sin `punto_venta` no abre Ventas con F1.

**Aceptación:** un usuario con permisos de cajero sólo ve Ventas, Clientes, Productos, Inventario y Corte, y sus atajos no abren módulos ocultos.

---

## H14 — Las promociones con `fecha_fin` nula no se aplican

**Dónde:** `lib/repositories/catalogos_repository.dart` → `obtenerPromocionesVigentes()` y `obtenerPromocionesVigentesPorProductos()`, en las dos ramas.

**Problema:** el esquema permite `fecha_fin` nula, pero las consultas usan `CURRENT_DATE BETWEEN fecha_inicio AND fecha_fin` (local) y `.gte('fecha_fin', nowStr)` (nube). Con `NULL` la condición nunca es verdadera. Desde la aplicación siempre se captura fecha de fin, pero una promoción sin ella puede llegar por sincronización, restauración o carga directa.

**Cambio:**
- Local: `AND CURRENT_DATE >= fecha_inicio AND (fecha_fin IS NULL OR CURRENT_DATE <= fecha_fin)`.
- Nube: sustituir `.gte('fecha_fin', nowStr)` por `.or('fecha_fin.is.null,fecha_fin.gte.$nowStr')`.
- En `lib/models/promocion.dart`, `fechaFin` es `DateTime` no nulo y `fromMap` usa `parseDateTime(map['fecha_fin'])`, que convierte `null` en `DateTime.now()`: la promoción aparentaría vencer hoy. Cambiar `fechaFin` a `DateTime?`, leerla con `null` cuando la columna venga nula y ajustar sus usos: el `toMap` del modelo, si existe, y `productos_view.dart` (cerca de la línea 1755, donde se arma `fFin` con `pr.fechaFin.day…`) para mostrar "Sin fecha de fin". Las pantallas de alta y edición pueden seguir exigiendo la fecha.
- Agregar una prueba del modelo `Promocion.fromMap` con `fecha_fin` nula.

**Aceptación:** una promoción activa con `fecha_inicio` pasada y `fecha_fin` nula se aplica en caja.

---

## H15 — El archivo `.env` se empaqueta dentro del ejecutable

**Dónde:** `pubspec.yaml` (sección `flutter: assets: - .env`) y `lib/main.dart` (`dotenv.load(fileName: '.env')`).

**Problema:** al compilar, `.env` queda legible en `build\windows\x64\runner\Release\data\flutter_assets\.env`, junto con la contraseña de PostgreSQL local. Cualquiera con acceso a la carpeta `Release` puede leerla, y cambiar una credencial obliga a recompilar.

**Cambio:**
1. Quitar `.env` de `assets` en `pubspec.yaml`.
2. En `main.dart`, leer el archivo del disco en este orden y usar el primero que exista:
   1. `<carpeta del ejecutable>\.env` (`File(Platform.resolvedExecutable).parent`),
   2. `%APPDATA%\Abarrotes3M\.env`,
   3. `Directory.current\.env` (para `flutter run` en desarrollo).
   Cargar el contenido con `dotenv.testLoad(fileInput: contenido)`. Si la versión instalada de `flutter_dotenv` ofrece `loadFromString`, puede usarse en su lugar.
3. Si no se encuentra ningún `.env`, conservar el comportamiento actual de valores por defecto y registrar el aviso con `debugPrint`.
4. Dejar en el resumen final la nota de instalación: el `.env` se copia aparte a la carpeta `Release` o a `%APPDATA%\Abarrotes3M\` y ya no viaja dentro del ejecutable.

**Aceptación:** `flutter build windows --release` ya no genera `data\flutter_assets\.env`, y la aplicación lee la configuración del `.env` colocado junto al ejecutable.

---

## H16 — Código sin uso

**Dónde y cambio:** antes de borrar, confirmar con una búsqueda en `lib/` y `test/` que nada los importa:

- `lib/repositories/turnos_repository.dart` y `lib/models/turno.dart`: usan `tbl_turnos`, que no existe en el esquema; el flujo actual usa `CortesCajaRepository`.
- `lib/services/inventario_service.dart` y `lib/models/item_inventario.dart`: lista de prueba en memoria que no usa ninguna pantalla.
- `lib/models/categoria.dart`, `lib/models/cliente.dart`, `lib/models/usuario.dart`, `lib/models/inventario.dart` y `lib/models/pago_venta.dart`: no los importa ningún archivo.
- `lib/screens/facturas_view.dart`: no está enlazada desde ninguna pantalla. **No borrarla**: preguntar al equipo si debe enlazarse (por ejemplo desde Ventas o Reportes) o eliminarse. Mientras tanto, dejarla como está.
- `README.md`: reemplazar la plantilla de Flutter por una descripción breve (qué es el sistema, cómo preparar `.env`, `flutter pub get`, `flutter run -d windows`, `flutter build windows --release`).
- `sql/migration_offline_sync.sql`: es una migración histórica de un esquema anterior (7 tablas, nombres viejos). Moverla a `sql/historico/` y agregar al inicio un comentario que diga que no corresponde al esquema vigente ni debe ejecutarse.

**Aceptación:** `flutter analyze` y `flutter test` pasan después de borrar los archivos.

---

## Entrega

Al terminar, dejar en un archivo `CAMBIOS_HALLAZGOS.md` en la raíz del repositorio:

- qué se cambió en cada hallazgo y en qué commit;
- las pruebas nuevas;
- las notas que el equipo debe aplicar fuera del código: la secuencia del Kardex (H08), el `.env` en la instalación (H15), la decisión sobre `facturas_view.dart` (H16) y la lista de pruebas con hardware de H03, marcando cuáles se hicieron con los equipos reales y cuáles quedan pendientes.
