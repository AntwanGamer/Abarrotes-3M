# Abarrotes 3M — Punto de venta

Sistema de punto de venta de escritorio para Windows, hecho con Flutter. Cubre ventas y cobro, clientes y crédito, productos, inventario (Kardex), promociones, cortes de caja, reportes, usuarios con permisos por módulo y respaldos.

Trabaja **local-first**: guarda en PostgreSQL local y sincroniza en segundo plano con Supabase cada 30 segundos (`SyncService`). Si PostgreSQL local no responde al arrancar, entra en **Modo Solo Nube** y trabaja directo contra Supabase hasta que se reinicie el programa.

## Requisitos

- Flutter (canal estable) con soporte para Windows de escritorio y Visual Studio con la carga de trabajo "Desarrollo de escritorio con C++".
- PostgreSQL local con la base del sistema (14 tablas, mismo esquema que en Supabase).
- Un proyecto de Supabase con el mismo esquema.

## Preparar `.env`

Copia `.env.example` a `.env` y llena los valores:

```
LOCAL_DB_HOST=localhost
LOCAL_DB_PORT=5432
LOCAL_DB_NAME=abarrotes3m
LOCAL_DB_USER=postgres
LOCAL_DB_PASSWORD=...
SUPABASE_URL=https://<proyecto>.supabase.co
SUPABASE_ANON_KEY=...
TERMINAL_ID=CAJA_01
```

`TERMINAL_ID` debe ser distinto en cada caja (en sus primeros 11 caracteres); forma parte del folio de venta (`T-CAJA_01-000001`).

El `.env` **no se empaqueta** dentro del ejecutable. El programa lo busca, en este orden, en:

1. la carpeta del ejecutable (`abarrotes3m.exe`);
2. `%APPDATA%\Abarrotes3M\.env`;
3. el directorio actual (lo que usa `flutter run` desde la raíz del proyecto).

No subas el `.env` al repositorio.

## Desarrollo

```
flutter pub get
flutter run -d windows
```

Pruebas y análisis:

```
flutter analyze
flutter test
```

## Compilar para la caja

```
flutter build windows --release
```

El resultado queda en `build\windows\x64\runner\Release\`. Copia esa carpeta a la caja y coloca el `.env` junto a `abarrotes3m.exe` o en `%APPDATA%\Abarrotes3M\`.

## Documentación de cambios

- `hallazgos_para_corregir.md`: hallazgos técnicos revisados.
- `CAMBIOS_HALLAZGOS.md`: qué se cambió en cada hallazgo, pruebas y notas de instalación.
- `sql/historico/`: migraciones de esquemas anteriores; **no** ejecutar.
