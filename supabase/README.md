# Configuración del sistema de administración OKRE

El QR conserva la misma ruta pública `/` y el mismo diseño. La página muestra
la única carta activa en Supabase; si todavía no hay una carta activa o Supabase
no responde, continúa mostrando `src/data/menu.json` como respaldo. La carta
pública y las páginas/API de administración se ejecutan en funciones de Vercel
mediante el adaptador oficial de Astro. No se ha aplicado ninguna migración a
Supabase.

## 1. Variables de entorno

En local, el archivo `.env` en la raíz debe tener estas variables. `.env` está
ignorado por Git; no lo subas ni compartas la Secret key:

```dotenv
SUPABASE_URL=https://<project-ref>.supabase.co
SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
SUPABASE_SECRET_KEY=sb_secret_...
```

El proyecto OKRE mostró `Secret API key required` al consultar la Data API con
la Publishable key. Por eso el cliente PostgreSQL/PostgREST se usa únicamente
en el servidor con `SUPABASE_SECRET_KEY`; el navegador nunca recibe esa clave.
El servidor comprueba la sesión de Auth/administrador antes de las operaciones
administrativas; no existe acceso público al registro de turnos.

## 2. Crear las tablas (manual, una sola vez)

1. En Supabase abre **SQL Editor → New query**.
2. Copia y ejecuta, en este orden, las migraciones:
   - `supabase/migrations/202612090001_attendance_mvp.sql`
   - `supabase/migrations/202612090002_menu_versions.sql`
   - `supabase/migrations/202612090003_delete_menu_draft.sql`
   - `supabase/migrations/202612140001_attendance_shift_windows.sql`
   - `supabase/migrations/202612140002_admin_delete_attendance.sql`
   - `supabase/migrations/202612140003_admin_delete_employee.sql`
   - `supabase/migrations/202612140004_admin_delete_device.sql`
   - `supabase/migrations/202612140005_flexible_attendance_windows.sql`
   - `supabase/migrations/202612140006_day_shift_window.sql`
   - `supabase/migrations/202612140007_partial_shift_payments.sql`
   - `supabase/migrations/202612140008_auto_missed_exit.sql`
   - `supabase/migrations/202612140009_attendance_day_classification.sql`
   - `supabase/migrations/202612140010_remove_permission_classification.sql`
   - `supabase/migrations/202612140011_schedule_and_attendance_start.sql`
   - `supabase/migrations/202612140012_manual_shifts_remove_kiosk.sql`
   - `supabase/migrations/202612140013_shift_window_and_fault_days.sql`
   - `supabase/migrations/202612140014_open_manual_shifts.sql`
   - `supabase/migrations/202612280001_payroll_module.sql`
   - `supabase/migrations/202612280002_payroll_worker_types_and_hourly_roles.sql`
   - `supabase/migrations/202612280003_payroll_schedule_and_editable_rules.sql`
   - `supabase/migrations/202612280004_daily_pay_rate.sql`
   - `supabase/migrations/202612280005_calendar_day_status_optional_note.sql`
   - `supabase/migrations/202612280006_personnel_payroll.sql`
   - `supabase/migrations/202612290001_lunch_menu_presentation.sql`
   - `supabase/migrations/202612290002_night_menu_design.sql`
   - `supabase/migrations/202612290003_night_menu_page_layout.sql`
   - `supabase/migrations/202612290004_employee_roles_settings.sql`
3. Comprueba que terminan sin errores. La primera crea asistencia y
   administradores; la segunda agrega versiones de carta y publicación; la
   tercera habilita eliminar borradores con registro de auditoría; la cuarta
   limita las marcaciones a las ventanas de los turnos día/noche; la quinta
   permite borrar turnos con motivo y respaldo en auditoría; la sexta permite
   eliminar personal sin historial de turnos/pagos y audita el motivo; la séptima
   permite eliminar equipos conservando marcaciones y auditoría histórica; la octava
   actualiza las ventanas flexibles y verifica la identidad PIN antes de marcar; la novena
   adelanta el inicio permitido del turno día a las 07:30; la décima permite registrar
   pagos parciales por cantidad de turnos; la undécima cierra turnos sin salida al vencer
   su ventana y los marca como «Sin marcación»; la duodécima permite que el administrador
   clasifique días sin registros; la decimotercera elimina «permiso» y deja solo
   día libre o falta (con nota opcional para justificar); la decimocuarta agrega el corte
   global de asistencia y los días de descanso semanales por trabajador; la decimoquinta
   elimina dispositivos, PIN y funciones del kiosco, y agrega el registro manual de turnos;
   la decimosexta fija la ventana de 07:00 a 01:00 del día siguiente para crear y corregir,
   permite varios turnos por día y deja las faltas con nota opcional como único estado de
   `attendance_day_status`; la decimoséptima permite dejar turnos manuales en curso sin
   salida y completarlos después sin exigir motivo cuando solo se registra la salida;
   la decimoctava agrega Planillas y pagos de forma aditiva: perfil de pago por trabajador,
   asistencia por turno, transacciones, feriados, cierres e historial. No modifica ni elimina
   los registros existentes de asistencia, pagos o personal; la decimonovena agrega el tipo
   fijo/ocasional y habilita cálculo por horas para ayudantes ocasionales; la vigésima permite
   editar sueldo/modalidad y guardar el horario semanal del local; la vigésima primera agrega tarifa
    diaria configurable; la vigésima segunda permite el registro de descansos fecha por fecha y notas
    opcionales en las faltas; la vigésima tercera agrega el motor actual de Personal y Planillas; la
    vigésima cuarta inicializa el encabezado editable del borrador de almuerzos `MENU`; la vigésima quinta
    organiza e inicializa la presentación nocturna editable del borrador inactivo `CARTA NOCHE`, sin
    tocar la carta activa; la vigésima sexta agrupa la carta nocturna en cuatro páginas de diseño; la
    vigésima séptima agrega la gestión editable y auditada del catálogo de cargos.
   No crean usuarios ni datos demo.

No ejecutes la migración si no has revisado primero el SQL. La aplicación no la
ejecuta automáticamente.

## 3. Crear el primer administrador

1. En Supabase abre **Authentication → Users → Add user** y crea el correo y la
   contraseña que usará el administrador.
2. Abre `supabase/bootstrap-admin.example.sql`, reemplaza el correo y el nombre
   de ejemplo y ejecuta esa sentencia desde SQL Editor.
3. Verifica que la consulta insertó/actualizó una fila en `admin_users`.
4. Inicia sesión en `/admin/login` con ese correo y contraseña.

Solo los usuarios incluidos en `admin_users` pueden entrar al panel.

## 4. Gestionar la carta del QR

1. Entra a `/admin/cartas`.
2. Las cartas guardadas aparecen como tarjetas compactas. La activa ofrece
   **Ver** y **Duplicar**; los borradores ofrecen **Editar**, **Duplicar** y
   eliminar. No hay formulario de creación ni selector de cartas: para crear
   una versión nueva, duplica una carta guardada.
3. La carta activa todavía no cambia. Toca **Ver** o **Editar** para abrir el
   editor visual; puedes cambiar categorías, productos, descripciones, precios,
   variantes, orden y visibilidad. La vista previa se parece a la carta pública.
4. Pulsa **Guardar cambios** para guardar sin mostrarlo a los clientes.
5. Pulsa **Publicar en el QR** para que esa carta sea la única visible en `/`.
   La carta anterior queda guardada y puedes abrirla o duplicarla más adelante.
6. Para preparar el menú de la mañana, duplica la carta que prefieras, edita el
   borrador y publícalo cuando quieras cambiar el QR. El enlace y el código QR
   no cambian.
7. Los borradores que no quieras conservar se eliminan con el botón de eliminar
   de su tarjeta; la carta que esté activa no se puede borrar.

Mientras no publiques una carta en Supabase, `/` sigue mostrando exactamente
el JSON de respaldo. El JSON no se sobrescribe al crear o editar borradores.

## 5. Gestionar personal y registrar turnos

1. Inicia sesión en `/admin/login`. El panel está en `/admin`; no existe
   puesto de asistencia público ni autorización de dispositivos.
2. En `/admin/personal`, crea a los trabajadores con nombre, cargo, fecha de
   incorporación y días de descanso semanal. Ya no se asignan PIN ni hay
   credenciales de acceso para trabajadores.
3. En `/admin/reportes`, usa el **Cuaderno semanal** (domingo a sábado, con
   navegación entre semanas y opción para incluir inactivos). Pulsa una celda de
   trabajador y día para abrir el diálogo de turnos y registra entrada, salida y
   una nota opcional. Se permiten varios turnos para el mismo trabajador el
   mismo día, siempre ordenados del turno más temprano al más tarde. Al aplicar
   los filtros del reporte, el cuaderno se ajusta al trabajador/cargo y a las
   fechas seleccionadas (hasta 7 días exactos; rangos mayores muestran la semana
   inicial).
4. Ventana horaria: el turno va de 07:00 del día del turno a 01:00 del día
   siguiente (hora de Lima). Las horas 00:00–01:00 y otras anteriores a las
   07:00 se escriben como horas del día siguiente; la salida debe ser posterior
   a la entrada y no puede pasar de la 01:00 siguiente. Una entrada a las 01:00
   se rechaza. La fecha del turno no puede ser anterior a la incorporación del
   trabajador.
5. Los turnos manuales quedan con origen «Registrado por admin». Los turnos
   antiguos del kiosco se muestran como históricos y pueden corregirse o
   borrarse con motivo. En el diálogo del día puedes agregar, editar o borrar
   turnos (el borrado exige motivo y queda en auditoría).
6. En `/admin/personal` se pueden eliminar registros sin turnos o pagos
   asociados; los que tienen historial se desactivan para preservar la
   integridad de reportes/auditoría. Reportes diario, semanal y mensual,
   filtros por trabajador y cargo, exportación XLSX (resumen, turnos
   registrados, pagos y faltas), PDF mediante el diálogo de impresión, y estado
   de pago diario/semanal/mensual están en `/admin/reportes`. El administrador
   indica cuántos turnos están pagados de los turnos del periodo (por ejemplo,
   4 de 7); el panel muestra el saldo de turnos pendientes. No calcula montos
   salariales porque no hay tarifas por trabajador definidas.
7. Todo día transcurrido sin registros se muestra directamente como **Falta**,
   con una nota opcional (p. ej. enfermedad); no hay selector de clasificación
   ni filtro «Solo con pendientes». Ninguna falta se paga. La falta se guarda en
   `attendance_day_status` con estado `absence`; el `day_off` histórico se
   convirtió en falta en la migración 013 y los días de descanso semanal se
   configuran en Personal (`day_off_weekdays`). El control de asistencia empieza
   en la fecha global configurada en Reportes (si está vacía, en la fecha de
   incorporación de cada trabajador); los días anteriores a ese corte y los días
   de descanso semanal no se listan. La semana de reportes y pagos empieza el
   domingo y termina el sábado.
8. La asistencia, los reportes y las pantallas administrativas muestran hora
   local con indicador a. m./p. m.

## 6. Planillas y pagos

1. El módulo actual es **Personal y Planillas** en `/admin/planillas`. Si ya aplicaste Planillas
   hasta `202612280005`, ejecuta únicamente `supabase/migrations/202612280006_personnel_payroll.sql`.
   Si faltan migraciones anteriores, aplica primero las pendientes en orden. No repitas las ya aplicadas.
2. **Trabajadores:** registra identidad/ingreso/cese y luego una regla salarial con vigencia. Las tarifas
   son individuales. Meseros: por hora (6.25 inicial); ayudantes y cajeros: por turno (50/50 inicial),
   incluidos ayudantes ocasionales. Los datos previos se conservan; el nuevo motor no utiliza sueldo/24
   para definir tarifas por turno: edita directamente mañana y noche.
3. **Caso diario:** configura modalidad por día, importe 80 y distribución mañana 57.5%. Si se programan
   dos turnos paga 46/34 según asistencia; si hay uno solo, paga 80. No hay comprobaciones por nombre.
4. **Mensual:** configura sueldo 3,000 y descuento mañana 57%. La referencia de descuento es sueldo/30;
   con dos turnos descuenta 57/43 y con uno solo 100 por falta. La base del periodo se calcula sumando
   sueldo vigente dividido por días del mes de cada fecha, entre ingreso y cese. No es una fórmula legal;
   los parámetros y el tratamiento contractual deben ser revisados por la administración.
5. **Horarios:** elige Local o trabajador, semana o fecha específica, horas y vigencias. Viernes mañana
   y sábado noche por defecto. Para descanso por fecha crea una excepción personal con ambos turnos no
   programados; para que venga ese día guarda una excepción con el turno adicional. Cierres y feriados
   del local se registran como excepción local y no generan descuentos.
6. **Asistencia:** selecciona fecha; aparecen programados. Registra cada turno por estado. Solo meseros
   necesitan entrada/salida completas y pausa. HH:mm y cruces de medianoche. Pendiente nunca es falta;
   los ocasionales sin programación no generan falta. El botón Agregar ocasional permite crear una persona
   y su programación para esa fecha directamente.
7. **Extras:** configura jornada ordinaria diaria/semanal y revisa/aprueba el sobretiempo de meseros.
   Se añade solo la sobretasa (25%/35% inicial), pues la tarifa base ya paga todas las horas. Sin jornada
   configurada queda pendiente. Otros trabajadores usan conceptos manuales autorizados.
8. **Planillas:** periodo inicial 14–13, filtros, dashboard, borrador/revisión/cierre y Excel. Cierre calculado
   en servidor con snapshot, revisión contra cambios concurrentes y bloqueo SQL de modificaciones.
   Para cerrar con pendientes se requiere confirmación explícita; faltas de tarifa bloquean el cierre.
9. **Pagos:** registra adelantos/parciales/liquidaciones, método, operación y nota. La fecha de entrega
   puede ser posterior al periodo/cierre. El saldo se calcula con movimientos vigentes una sola vez;
   las reversiones quedan auditadas. Pagos anteriores de `payroll_transactions` también se concilian
   con el saldo para el mismo trabajador/periodo y se muestran como historial.

La migración no borra asistencia ni cierres previos: las marcaciones anteriores permanecen en Reportes,
sin reinterpretarse automáticamente como asistencia confirmada del nuevo motor. Los cierres del módulo
anterior se consultan conservando sus importes originales. Evita cerrar periodos antiguos con registros
pendientes sin revisarlos. La apertura local y cierres existentes se copian como versiones/excepciones.

RLS niega acceso de navegador a las tablas del nuevo motor. Las operaciones usan sesión/admin existentes,
validación de mismo origen, RPC auditados y service_role únicamente en servidor.

Pruebas: `pnpm test` ejecuta el motor y la migración 006 en PostgreSQL embebido PGlite. Verifica integridad,
permisos de roles, duplicados, revisión de cierre, inmutabilidad, pagos posteriores y reversión.
Esto no ejecuta migraciones en Supabase remoto ni sustituye la validación del despliegue con sesión real.

## 7. Probar localmente

```powershell
pnpm install
astro dev --background
```

Abre `http://localhost:4321/` para comprobar la carta y
`http://localhost:4321/admin/login` para iniciar la configuración. Cuando las
migraciones aún no se hayan aplicado, los paneles mostrarán un error de conexión
a las tablas; el login podrá autenticarse, pero no será administrador hasta que
se complete el bootstrap.

Comprobaciones del código:

```powershell
pnpm exec astro check
pnpm build
```

## 8. Configurar Vercel

En **Vercel → Project → Settings → Environment Variables**, agrega las tres
variables anteriores. Marca Production y Preview si quieres probar ambas; la
Secret key debe quedar como variable secreta del entorno server. Luego ejecuta
un redeploy desde Vercel. La página `/` conserva su ruta y diseño; al publicar
una carta nueva, el QR existente empieza a mostrarla sin cambiar su URL.

No se requieren cambios de DNS, QR ni migración de framework. Las migraciones
SQL deben ejecutarse manualmente en Supabase; ni el build ni el despliegue las
aplican.
