# Contexto del proyecto OKRE

Este documento resume la arquitectura y los flujos principales para que una IA o desarrollador pueda orientarse sin leer todo el repositorio. Es una guía, no sustituye el código: antes de cambiar una funcionalidad, revisar los archivos concretos enlazados aquí y actualizar este documento si cambia el comportamiento.

## Resumen

- Aplicación web de **OKRE · Arte y Sabor**, construida con Astro 7, TypeScript y Tailwind CSS 4.
- Se despliega en Vercel mediante `@astrojs/vercel` y utiliza Supabase (Auth y PostgreSQL/Data API).
- Tiene dos áreas: carta pública del restaurante (servida desde el QR en `/`) y sistema privado de administración de personal, turnos y pagos.
- Las páginas que consultan datos por petición usan SSR (`prerender = false`).
- No hay carga de archivos de imagen para cartas. Las imágenes recibidas se usan como referencia para transcribir los datos de la carta.

## Ubicaciones importantes

| Ruta | Propósito |
| --- | --- |
| `src/pages/index.astro` | Carta pública del QR; selecciona la versión activa en Supabase y usa JSON local como respaldo. |
| `src/data/menu.json` | Carta de respaldo en JSON y fuente inicial para crear borradores en Supabase. |
| `src/data/menu.ts` | Tipos y normalización del JSON de carta para la interfaz pública. |
| `src/lib/menu-validation.ts` | Validación de la estructura de carta recibida por las operaciones de administración. |
| `src/pages/admin/cartas.astro` | Interfaz compacta para duplicar, ver/editar, guardar, publicar y eliminar cartas guardadas; sin formulario de creación ni selector de cartas. |
| `src/pages/api/admin/menus.ts` y `src/pages/api/admin/menus/[id].ts` | Endpoints para listar, crear, guardar, publicar y eliminar cartas. |
| `src/lib/supabase.ts` | Creación de clientes Supabase de Auth y de base de datos en servidor. |
| `src/lib/admin.ts` | Autorización administrativa y utilidades HTTP compartidas. |
| `supabase/migrations/` | Esquema, funciones SQL, políticas y auditoría. Aplicación manual. |
| `supabase/README.md` | Pasos operativos de configuración de Supabase, Vercel y administración. |
| `src/pages/api/admin/shifts.ts` | Registro manual de turnos por el administrador. |
| `src/pages/admin/planillas.astro` | Entrada SSR de Personal y Planillas; reutiliza AdminShell y PersonnelModule. |
| `src/pages/api/admin/payroll.ts` | API del módulo anterior conservada por compatibilidad; la interfaz actual usa personnel.ts. |
| `src/pages/api/admin/personnel.ts` | API actual de personal, horarios, asistencia, motor de planillas y pagos. |
| `src/lib/payroll/engine.ts` | Motor compartido de cálculo decimal y programación. |
| `supabase/migrations/202612280001_payroll_module.sql` | Esquema aditivo y funciones auditadas del módulo Planillas y pagos. |
| `supabase/migrations/202612280003_payroll_schedule_and_editable_rules.sql` | Horario semanal del local, reglas de pago editables y excepciones de cierre. |
| `supabase/migrations/202612280004_daily_pay_rate.sql` | Tarifa diaria configurable para trabajadores pagados por día. |
| `supabase/migrations/202612280005_calendar_day_status_optional_note.sql` | Estados diarios del calendario con descanso por fecha y nota opcional de falta. |

## Carta del QR y sus versiones

### Qué ve el cliente

La ruta pública `/` lee de `menu_versions` la fila con `is_active = true`. Si no existe una carta activa, Supabase no está configurado o la consulta falla, se sirve `src/data/menu.json`. La página evita caché con `Cache-Control: no-store`. Publicar una nueva versión cambia lo que entrega el QR sin cambiar su URL.

La carta pública omite categorías ocultas (`oculta: true`) y categorías sin productos. `pagina` agrupa las categorías en las páginas del libro digital.

### Flujo administrativo

1. Un administrador activo inicia sesión en `/admin/login` con Supabase Auth. También debe tener fila activa en `admin_users`.
2. En `/admin/cartas`, las cartas guardadas se muestran como tarjetas compactas: las activas ofrecen **Ver** y **Duplicar**; los borradores **Editar**, **Duplicar** y eliminar. La interfaz no tiene formulario de creación ni selector de cartas: los borradores nuevos se crean duplicando una carta guardada (la API de creación sigue disponible para ese flujo).
3. Se edita el borrador en memoria mediante el editor visual; permite modificar nombre de carta, categorías, orden, página, visibilidad, entradas, columnas, productos, descripciones, precios y variantes. Se pueden crear páginas vacías (como una categoría inicial), mover productos varias posiciones y buscar productos por categoría o en toda la carta con salto a editor/vista previa.
4. **Guardar cambios** persiste el borrador en Supabase pero no cambia la carta pública.
5. **Publicar en el QR** activa la versión elegida. La función SQL desactiva la anterior; un índice único parcial permite una sola versión activa.
6. Una versión activa es de solo lectura desde el panel y no puede eliminarse. Para editar la carta publicada, primero se duplica y luego se edita la copia.
7. Eliminar un borrador escribe su eliminación en auditoría. No altera la carta activa.

Las peticiones administrativas están protegidas en servidor por sesión/auth y pertenencia activa a `admin_users`; las mutaciones verifican mismo origen. Los datos de carta se validan en `menu-validation.ts` antes de guardarse y las operaciones importantes pasan por funciones RPC con auditoría.

### Esquema del JSON de carta

El documento raíz debe ser un arreglo de categorías. Las claves están en español y se guardan en ese formato también dentro de `menu_versions.menu_data`:

```json
[
  {
    "titulo": "Bebidas",
    "pagina": 1,
    "oculta": false,
    "subtitulo": "",
    "entradas": [],
    "columnas": ["Vaso", "1 litro"],
    "platos": [
      {
        "nombre": "Limonada",
        "descripcion": "",
        "variantes": [
          { "etiqueta": "Vaso", "precio": 4 },
          { "etiqueta": "1 litro", "precio": 12 }
        ]
      }
    ]
  }
]
```

Campos:

- `titulo` (obligatorio): nombre de la categoría.
- `pagina` (obligatorio): entero positivo que agrupa categorías en una página del menú.
- `oculta` (opcional, booleano): si es `true`, no se muestra en el QR.
- `subtitulo` (opcional): nota bajo el nombre de la categoría.
- `entradas` (opcional): arreglo de textos mostrado como entradas.
- `columnas` (opcional): encabezados de columnas de precios, por ejemplo tamaños.
- `platos` (obligatorio): arreglo de productos. Cada producto tiene `nombre` obligatorio y puede tener `descripcion`, `precio` o `variantes`.
- `variantes`: arreglo de `{ "etiqueta": string, "precio": number }`, útil para más de un tamaño/precio. No se debe inventar un precio común si las variantes tienen precios diferentes.
- La primera categoría de una carta de almuerzos puede incluir `presentacion: { "titulo", "fecha", "nota" }`; esos textos se editan como campos de texto en `/admin/cartas` y se muestran en el encabezado especial del QR. La migración `202612290001_lunch_menu_presentation.sql` inicializa estos valores en el borrador `MENU`.
- La primera categoría de `CARTA NOCHE` usa `presentacion: { "tipo": "alitas", "saboresIzquierda", "saboresDerecha", "observacion" }` para los combos y sabores. Los nombres, descripciones multilinea, precios, variantes, columnas y estos campos se editan desde `/admin/cartas`; el campo `entradas` no se usa en la carta nocturna. `NightMenuSection.astro` presenta alitas, platos, variantes y bebidas. La migración `202612290002_night_menu_design.sql` reemplaza el contenido del borrador inactivo `CARTA NOCHE` con las secciones de las imágenes.
- La carta nocturna se divide por grupos visuales en páginas 1–4 mediante `202612290003_night_menu_page_layout.sql`: Alitas; Carta/Broaster/Mollejitas; Parrillas/Bebidas/Gaseosas; Cafés/Adicionales.

La validación actual limita a 40 categorías, 150 productos por categoría y 20 variantes por producto; valida tipos, nombres no vacíos y rangos para precios/páginas. Para los límites exactos y cualquier cambio, consultar `src/lib/menu-validation.ts`.

`src/data/menu.ts` adapta claves del JSON (`titulo`, `platos`, etc.) al modelo interno de presentación (`title`, `items`, etc.). No cambiar las claves del JSON sin actualizar también validación, normalización, editor, endpoints y datos guardados.

### Actualizar la carta desde imágenes

Las imágenes recibidas son la fuente para transcribir productos, categorías, descripciones, variantes y precios; no son archivos que la aplicación almacene o suba. Al modificar `src/data/menu.json` desde imágenes:

1. Usar solo lo que aparece en las imágenes nuevas; no rescatar productos de cartas viejas por suposición.
2. En categorías presentes, dejar únicamente los productos visibles en las imágenes.
3. Ocultar categorías no presentes con `"oculta": true`; mostrar las presentes con `false`.
4. Ajustar `pagina` según la distribución en las hojas/imágenes.
5. Si un dato no se distingue, preguntar antes de inferirlo.
6. Comprobar que el JSON sea válido y que coincida con las imágenes.

Las reglas también constan en `README.md`. El panel de Supabase importa una copia del JSON a un borrador; no lo sobrescribe.

## Supabase, secretos y despliegue

Variables de entorno esperadas (ver `.env.example` y `supabase/README.md`):

- `SUPABASE_URL`
- `SUPABASE_PUBLISHABLE_KEY`
- `SUPABASE_SECRET_KEY`

La clave publicable se usa para Auth SSR. La Secret key solo se utiliza en el servidor a través de `createDatabaseClient()` y no debe exponerse en el navegador, commits, logs ni documentación. No copiar valores reales de `.env` a archivos versionados.

Las migraciones se ejecutan **manualmente** en Supabase SQL Editor y en orden:

1. `202612090001_attendance_mvp.sql`: administradores, personal, PIN bcrypt, dispositivos autorizados, asistencia, pagos, auditoría, rate limit y funciones administrativas.
2. `202612090002_menu_versions.sql`: tabla de versiones de cartas, políticas y RPC de creación/guardado/publicación.
3. `202612090003_delete_menu_draft.sql`: RPC de borrado auditado de borradores.
4. `202612140001_attendance_shift_windows.sql`: valida ventanas de entrada/salida de turnos día y noche.
5. `202612140002_admin_delete_attendance.sql`: permite borrar marcaciones desde administración y guardar su respaldo/motivo en auditoría.
6. `202612140003_admin_delete_employee.sql`: permite borrar personal sin historial de asistencia/pagos y registra la operación en auditoría.
7. `202612140004_admin_delete_device.sql`: permite eliminar dispositivos conservando marcaciones/auditoría anteriores.
8. `202612140005_flexible_attendance_windows.sql`: permite marcar entrada/salida en cualquier punto de la ventana de cada turno y verifica identidad PIN antes de registrar.
9. `202612140006_day_shift_window.sql`: extiende el inicio permitido del turno día hasta las 07:30.
10. `202612140007_partial_shift_payments.sql`: agrega conteo auditable de turnos pagados por empleado y periodo.
11. `202612140008_auto_missed_exit.sql`: cierra entradas abiertas al vencer la ventana de salida y las marca `automatic_missed`.
12. `202612140009_attendance_day_classification.sql`: almacena clasificaciones administrativas de días sin marcaciones.
13. `202612140010_remove_permission_classification.sql`: elimina la clasificación «permiso» (convierte datos existentes a falta) y deja solo `day_off` (día libre) y `absence` (falta) con nota opcional.
14. `202612140011_schedule_and_attendance_start.sql`: agrega `day_off_weekdays` por empleado (RPC `admin_set_employee_day_off`), la tabla de una fila `attendance_settings` con `tracking_start` (RPC `admin_set_attendance_tracking_start`) y sus auditorías.
15. `202612140012_manual_shifts_remove_kiosk.sql`: elimina dispositivos, PIN y funciones del kiosco; agrega `admin_manual` y el RPC `admin_create_attendance` para registrar turnos manualmente; recrea `admin_create_employee`/`admin_update_employee` sin PIN.
16. `202612140013_shift_window_and_fault_days.sql`: fija la ventana de turnos de 07:00 a 01:00 del día siguiente para crear y corregir, permite múltiples turnos por día, convierte `day_off` histórico a `absence` y simplifica `attendance_day_status` a faltas con nota opcional.
17. `202612140014_open_manual_shifts.sql`: permite registrar turnos manuales abiertos y agregar la salida después.
18. `202612280001_payroll_module.sql`: agrega, sin borrar ni alterar las tablas históricas, configuración de turno/modalidad/sueldo por trabajador, marcas por fecha y turno, movimientos monetarios, feriados, cierres con snapshot y una función para horas de meseros que pueden cruzar medianoche.
19. `202612280002_payroll_worker_types_and_hourly_roles.sql`: agrega tipo fijo/ocasional, aplica las reglas de pago por cargo y permite registrar horas de ayudantes ocasionales con marcaciones separadas.
20. `202612280003_payroll_schedule_and_editable_rules.sql`: agrega la programación operativa semanal y permite elegir sueldo y modalidad para trabajadores no horarios.
21. `202612280004_daily_pay_rate.sql`: agrega la modalidad de pago diario con tarifa configurable por trabajador.
22. `202612280005_calendar_day_status_optional_note.sql`: permite descansos fecha por fecha y faltas sin exigir motivo en el calendario.
23. `202612280006_personnel_payroll.sql`: motor actual, reglas históricas, horarios por persona/local, asistencia diaria, cierres inmutables y pagos reversibles.
24. `202612290001_lunch_menu_presentation.sql`: agrega al primer bloque del borrador `MENU` los textos editables del encabezado de almuerzos (`titulo`, `fecha`, `nota`) dentro de `menu_data`; no requiere columnas nuevas.
25. `202612290002_night_menu_design.sql`: reemplaza el contenido de `CARTA NOCHE` solo si es borrador inactivo y aún no tiene el tipo `alitas`; reorganiza sus secciones y carga campos de sabores/observación en `menu_data`, sin alterar tablas ni la carta activa.
26. `202612290003_night_menu_page_layout.sql`: distribuye las secciones del borrador nocturno en cuatro páginas, sin cambiar productos ni precios.
27. `202612290004_employee_roles_settings.sql`: crea el catálogo auditable de cargos, conserva e importa los cargos existentes y permite crear/renombrar/desactivar cargos; renombrar un cargo actualiza a sus trabajadores y Reportes/Planillas leen el catálogo.

La aplicación y el build no ejecutan migraciones. El estado anotado en `supabase/README.md` indica que no se habían aplicado; confirmar el entorno real de Supabase antes de asumirlo o repetir una operación. El primer administrador también se crea manualmente en Auth y luego se registra en `admin_users` con `supabase/bootstrap-admin.example.sql` ya completado con los datos reales.

Astro se despliega en Vercel. Configurar allí las tres variables, manteniendo la Secret key como secreto de servidor. Ver `supabase/README.md` para el procedimiento completo.

## Asistencia: reglas, restricciones y flujo

Esta sección documenta el comportamiento real de asistencia para que otra IA pueda modificarlo sin romper las reglas. Las utilidades de ventana/fecha operativa viven en `src/lib/attendance.ts`; las reglas SQL en `supabase/migrations/202612140005..014`, los endpoints en `src/pages/api/admin/` y la UI en `src/pages/admin/reportes.astro`. Cualquier cambio debe reflejarse en todos y en esta sección.

### Cuaderno semanal y registro manual de turnos

- No existe kiosco, dispositivo autorizado ni PIN. La migración 012 eliminó `authorized_devices`, `employee_pin_credentials`, `device_pin_attempts`, las columnas `device_id` y las funciones del kiosco; `/asistencia` y `/api/attendance` ya no existen.
- Reportes muestra primero los **Filtros del reporte** y luego el **Cuaderno semanal** de domingo a sábado, con navegación anterior/actual/siguiente, checkbox para incluir inactivos y celdas por trabajador y día. Al abrir la página no se consultan reportes, cuaderno ni personal: los datos se cargan al pulsar «Aplicar filtros», y el selector de trabajador carga su lista al enfocarse. Mientras no se apliquen filtros, las exportaciones y la navegación del cuaderno permanecen deshabilitadas. Al pulsar una celda se abre un diálogo con los turnos de ese día y el formulario para agregar o editar. Al aplicar filtros, el cuaderno se ajusta al trabajador/cargo y, si cambiaron las fechas, al periodo seleccionado (hasta 7 días se muestran exactos; rangos mayores usan la semana del inicio). Los turnos de un mismo día se listan siempre por hora de entrada ascendente. La tabla del cuaderno se ajusta al ancho disponible sin scroll horizontal.
- Se permiten **varios turnos el mismo día** por trabajador. El administrador elige trabajador, fecha, hora de entrada, hora de salida opcional y nota opcional (≤1000 caracteres). La entrada es obligatoria; si el turno está en curso, la salida puede dejarse vacía y registrarse después desde el botón «Registrar salida» del diálogo. Solo se permite un turno abierto por trabajador (`attendance_one_open_shift_per_employee`); mientras está abierto, sus horas se calculan hasta ahora con tope en el cierre de la ventana operativa. Crear usa `POST /api/admin/shifts` (`admin_create_attendance`, migración 014); corregir o completar la salida usa `POST /api/admin/reports` (`admin_correct_attendance`, con motivo y auditoría; al completar un turno abierto sin cambiar la entrada el motivo es opcional y se registra «Salida de turno en curso»). Borrar usa `DELETE /api/admin/reports` (`admin_delete_attendance`, con motivo y auditoría).
- Ventana operativa de cada turno: desde **07:00 del día del turno hasta 01:00 del día siguiente** (Lima). Las horas antes de las 07:00 se interpretan como del día siguiente (`00:00–01:00`); si se indica salida, debe ser posterior a la entrada y no puede superar la 01:00 siguiente. Entrada `01:00` o posterior no deja salida válida y se rechaza. La lógica se centraliza en `resolveShiftWindow` (`src/lib/attendance.ts`) y en SQL.
- Fecha operativa `shiftWorkDate`: un `clock_in` local entre `00:00` y `00:59` pertenece al día anterior. Reportes, cuaderno y exportaciones usan `shift.work_date` y la duración completa del turno (`hoursBetween`); el dashboard de `/admin` calcula horas por solapamiento (`overlapHours`) con hoy y la semana.
- Los turnos manuales se guardan con `source = 'admin_manual'` (valor por defecto). Los turnos históricos del kiosco conservan `kiosk`, `automatic_missed` y `admin_correction`; `automatic_missed` mantiene el estado visual «Sin marcación» con `missed_deadline`. No se ejecuta `mark_missed_attendance` para nuevos turnos.
- Tampoco se permiten fechas anteriores a `hired_on` (`shift_before_hire`). Crear, corregir y borrar escriben auditoría (`attendance.created`, `attendance.corrected`, `attendance.deleted`).
- `attendance.source` admite `kiosk`, `admin_correction`, `automatic_missed` y `admin_manual`.

### Días sin registros · Faltas

- Todo día transcurrido sin ningún turno se muestra directamente como **Falta**, sin selector de clasificación y sin filtro «Solo con pendientes». Solo admite una **nota opcional** (≤1000 caracteres) por empleado y fecha. No existe «permiso» ni «día libre» en `attendance_day_status`: la migración 013 convirtió `day_off` histórico a `absence` y restringe `status` a `absence`.
- Los días de descanso semanal se configuran en Personal (`employees.day_off_weekdays`, 0 = domingo … 6 = sábado en Lima) y no se listan como faltas. Tampoco se listan fechas anteriores a `max(report.from, hired_on, attendance_settings.tracking_start)`. El corte global `tracking_start` se configura en Reportes vía `PATCH /api/admin/attendance-settings`; si está vacío se usa `hired_on`.
- La falta se guarda con `POST /api/admin/attendance-days`, que envía `{employee_id, work_date, note}` y fija `p_status = 'absence'` en `admin_set_attendance_day_status`. Si ya existe un turno con esa fecha operativa, responde `attendance_exists_for_day`; la comprobación SQL usa la misma regla de fecha operativa (entradas `00:xx` pertenecen al día anterior).
- La tabla tiene RLS y solo se accede con `service_role`. `day_off_weekdays` se edita en Personal (RPC `admin_set_employee_day_off`).

### Panel administrativo, reportes y pagos

- El área admin ofrece resumen de turnos, personal con resumen compacto de totales, búsqueda/filtro y directorio editable de tarjetas plegables (con eliminación auditada limitada a trabajadores sin historial), reportes diario/semanal/mensual, filtros por trabajador/cargo, cuaderno semanal, registro/corrección/borrado de turnos con motivo/auditoría y exportaciones.
- El resumen de `/admin` es compacto: solo muestra personal activo, el nombre de la carta activa publicada en el QR, horas trabajadas hoy y horas de la semana (domingo a hoy), calculadas solo con turnos de trabajadores activos; no lista turnos en curso ni últimos registros.
- «Días sin registros · Faltas» agrupa por trabajador (con contador de faltas y notas), se expande por persona como tabla compacta (fecha, día, estado Falta, nota y guardado por fila), muestra todas las faltas por defecto y respeta `tracking_start`, `hired_on` y `day_off_weekdays`.
- Reportes: las pestañas de periodo solo rellenan fechas; la consulta se ejecuta únicamente al pulsar «Aplicar filtros» (sin llamadas iniciales a reportes, cuaderno ni personal) y el rango se limita a **31 días**. Filtros del reporte: desde, hasta, trabajador y cargo. La semana empieza el **domingo** y termina el sábado (helpers `weekStartLima`, `limaDate`, `limaMidnight` en `src/lib/admin.ts`).
- Pagos: se registra la cantidad de turnos pagados (`paid_shifts`) y pendientes por empleado/periodo; admite pagos parciales. No calcula montos salariales sin tarifas configuradas.
- Exportación XLSX con hojas Resumen/Turnos registrados/Pagos/Faltas y versión PDF con las mismas secciones. Las faltas usan `{employee, date, note}` (sin clasificación) y los turnos usan `work_date` y horas completas.
- Las horas se muestran en hora de Lima con reloj de 24 h más indicador a. m./p. m. (p. ej. `14:54:05 PM`), usando `formatLimaClock`/`formatLimaDateTime` en `src/lib/date-time.ts`.
- Las tablas tienen RLS y las operaciones privilegiadas se encapsulan en funciones SQL autorizadas para `service_role`.

## Personal y Planillas (versión 006)

- `/admin/planillas` reutiliza AdminShell, StaffLayout y Auth. La interfaz operativa simplificada de `PersonnelModule.astro` y `src/scripts/personnel.ts` presenta cuatro secciones tipo Excel: Asistencia, Personal, Pagos y Resumen. En Asistencia el administrador programa mañana/noche por trabajador/fecha y marca Asistió/Falta/Pendiente; los overrides se guardan como excepciones por fecha en `payroll_schedules`. Los cierres de local se editan en un desplegable dentro del día. La única captura de horas es entrada/salida para modalidad por hora; no se muestran ni calculan extras o sobretasas en la planilla básica.
- Navegación admin: Astro prefetch sobre hover para enlaces principales. Los shells SSR validan claims firmados localmente y confirman que `admin_users.active` sigue activo; las APIs mantienen `getUser()` en vivo antes de devolver o modificar datos. Planillas renderiza solo la pestaña visible al cargar o actualizar.
- `/admin/ajustes` administra el catálogo de cargos (`employee_roles`) con alta, renombrado y desactivación auditados. Los cargos iniciales incluyen los existentes y `Mesero ocasional`/`Ayudante ocasional`. Renombrar propaga el nombre en `employees.role`; desactivar se bloquea mientras haya trabajadores asignados. `/admin/personal`, Reportes y Planillas leen opciones activas de ese catálogo.
- Resumen incluye búsqueda por trabajador y consulta detallada de asistencias por empleado/rango (fecha, estado mañana/noche, horas y turnos), sin descargar Excel. Guardar asistencia, trabajador, pago o cierre muestra un diálogo de confirmación. El enlace principal a `/admin/reportes` se retiró porque la operación diaria está en Planillas; la ruta antigua sigue disponible para consulta directa.
- La consulta detallada de Resumen muestra estados por turno con colores, totales compactos y notas desplegables al pulsar una falta (o cualquier estado con nota); si falta la nota, indica «Sin nota registrada». Muestra entrada/salida guardadas por turno, también para ocasionales, y señala las salidas al día siguiente. Las horas se interpretan con la modalidad vigente de cada fecha.
- Personal concentra nombre, cargo, ingreso, modalidad (hora/turno/día/mensual) y una tarifa. Pagos usa selector de trabajador. El resumen de consulta sigue el ciclo 14–13 y permite descarga XLSX; no expone los formularios de programación semanal, conceptos ni cierres avanzados.
- API: `/api/admin/personnel`. Usa `getAdmin`, mismo origen y funciones SQL de service_role. No hay rol adicional ni establecimiento múltiple en el esquema actual.
- Motor: `src/lib/payroll/engine.ts`, ejecutado en servidor para consultas/cierres. La interfaz también muestra estimaciones diarias, pero nunca decide el snapshot del cierre. Aritmética racional decimal con BigInt; los resultados monetarios se expresan en centavos y se redondean al determinar importes.
- Se reutiliza `employees`, agregando DNI, cese y observaciones. `payroll_compensation_rules` conserva versiones de tarifas por empleado, no reglas por nombre. La interfaz básica permite cualquiera de las cuatro modalidades por trabajador y asigna la misma tarifa a mañana/noche para modalidad por turno, como en la planilla Excel.
- Pago diario parametrizado: 80 por día, distribución mañana 57.5% y noche 42.5% cuando se programan ambos; un único turno programado paga 80. Mensual: descuento referencial sueldo / 30, distribuido 57% / 43%; si solo se programa uno, la falta descuenta el valor diario completo. Permisos remunerados y descansos no descuentan. Son parámetros internos, no fórmulas legales obligatorias.
- Base mensual para la interfaz Excel: sueldo vigente / 30 por cada día elegible desde ingreso hasta cese dentro del periodo. Si hay más de 30 días elegibles mensuales, se usa su cantidad como divisor compartido entre todas las versiones para no sumar un día adicional de sueldo; cambios de tarifa se ponderan por días, y repetir una versión con el mismo sueldo no aumenta el total. Los periodos normales son 14–13 y también se admiten consultas parciales. La falta mensual conserva descuentos referenciales 57/43 (un solo turno descuenta el día completo).
- `payroll_schedules` unifica horario del local, horario personal y excepciones. Versiones con inicio/fin, horas de referencia y fecha específica o día semanal. Una excepción personal habilita trabajar en descanso; no cambia la semana permanente. Cierre del local tiene prioridad. Los ocasionales no necesitan semana fija.
- `payroll_shift_records`: una fila por trabajador/fecha laboral/turno; upsert auditable. La UI básica presenta Pendiente/Asistió/Falta. Entrada y salida se capturan solo para modalidad por hora; se calcula la diferencia exacta sin descansos ni sobretiempo. El endpoint y la función SQL rechazan registros antes de `hired_on` o después de `ceased_on`.
- El motor básico no aplica horas extra ni sobretasas. Las columnas heredadas y conceptos antiguos se conservan para integridad/historial, pero los extras no forman parte del cálculo corriente.
- `payroll_runs`: borrador/en revisión/cerrada. Cierre con snapshot inmutable (trigger SQL), reglas utilizadas y versión del motor; requiere confirmación explícita si quedan asistencias/extras pendientes y rechaza reglas faltantes. Lock transaccional y revisión global evitan cierres con datos concurrentemente modificados.
- `payroll_cash_movements`: adelanto/parcial/liquidación, efectivo/Yape/transferencia, operación, fecha real independiente del periodo. Clave de idempotencia y reversión auditada. Los pagos posteriores actualizan saldo sin cambiar snapshot. Los movimientos monetarios anteriores de `payroll_transactions` también se descuentan una vez para su mismo empleado/periodo.
- Datos antiguos: no se borran `attendance`, `payroll_day_entries`, `payments` ni cierres previos. Las marcaciones antiguas siguen en Reportes y no se reinterpretan automáticamente como asistencia confirmada del nuevo motor. Los cierres previos y movimientos se consultan en secciones de historial; las versiones del horario local y cierres puntuales se copian al esquema nuevo en 006.
- Migración manual `202612280006_personnel_payroll.sql`, después de 001–005 de Planillas. Tablas nuevas RLS sin acceso anon/authenticated; se prueban con PostgreSQL embebido PGlite y no se aplican automáticamente al Supabase remoto.
- Pruebas: `pnpm test`, `pnpm check`, `pnpm build`. PGlite cubre integridad SQL/RLS, duplicados, revisión concurrente, cierres inmutables y pagos/reversiones; no reemplaza una prueba de despliegue remoto ni de navegador.

## Desarrollo y comprobaciones

Node requerido: `>=22.23.4`; gestor usado en el proyecto: pnpm.

```sh
pnpm install
astro dev --background
pnpm test
pnpm check
pnpm build
```

El servidor en segundo plano se administra con `astro dev status`, `astro dev logs` y `astro dev stop`.

Nota técnica: `astro.config.mjs` registra el middleware de desarrollo `__guardar-menu`, que escribe JSON parseado directamente a `src/data/menu.json`. Solo aplica en `serve` (desarrollo); no es un endpoint de carga de imágenes ni parte de la gestión de versiones de Supabase. Considerar este comportamiento si se modifica el guardado local.

## Guía para cambios futuros

- Antes de tocar cartas, identificar si el cambio afecta al JSON de respaldo, a `menu_versions` o a ambos. Son fuentes separadas: editar el JSON no cambia una versión ya guardada/publicada en Supabase.
- Mantener consistentes el esquema JSON en español, `isValidMenuData`, la normalización y el editor.
- No exponer claves Supabase ni datos sensibles en el cliente.
- Si cambian las reglas de los turnos manuales, actualizar en conjunto `src/lib/attendance.ts`, las funciones SQL (`admin_create_attendance`, `admin_correct_attendance`, `admin_set_attendance_day_status`), los endpoints de `src/pages/api/admin/`, el cuaderno y formularios de Reportes, y esta sección.
- No ejecutar migraciones en producción sin revisar el SQL y confirmar el entorno/estado actual.
- Mantener sincronizado este documento con `supabase/README.md` y el comportamiento real del código cuando cambie la arquitectura.

## Historial de remuneraciones en Personal (diciembre 2026)

En Planillas → Personal se pueden consultar las versiones de sueldo/modalidad de cada trabajador, editar una versión desde su fecha de vigencia o eliminar versiones erróneas con confirmación. La acción `delete_rule` de `admin_personnel_write` comprueba permisos de administrador, bloquea periodos cerrados, conserva al menos una regla por empleado, registra auditoría y aumenta la revisión de nómina. Las asistencias y pagos no se borran. La migración `202612290001_compensation_history.sql` debe aplicarse en Supabase antes de usar la eliminación en producción. La corrección del sueldo inicial sigue aplicándose desde la fecha de ingreso; los cambios posteriores reales permanecen en el historial hasta que se editen o eliminen expresamente.
