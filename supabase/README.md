# Configuración del sistema de asistencia OKRE

El QR conserva la misma ruta pública `/` y el mismo diseño. La página muestra
la única carta activa en Supabase; si todavía no hay una carta activa o Supabase
no responde, continúa mostrando `src/data/menu.json` como respaldo. Las páginas
y API de asistencia/administración se ejecutan en funciones de Vercel mediante
el adaptador oficial de Astro. No se ha aplicado ninguna migración a Supabase.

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
administrativas y valida la cookie revocable del kiosco antes de aceptar un PIN.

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
   global de asistencia y los días de descanso semanales por trabajador. No crean usuarios ni datos demo.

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
2. Crea un borrador con **Carta actual (respaldo JSON)** para importar sin
   modificar el `menu.json` que ya tienes. Ponle un nombre, por ejemplo
   `Carta de noche`.
3. La carta activa todavía no cambia. Selecciona el borrador para abrir el
   editor visual; puedes cambiar categorías, productos, descripciones, precios,
   variantes, orden y visibilidad. La vista previa se parece a la carta pública.
4. Pulsa **Guardar borrador** para guardar sin mostrarlo a los clientes.
5. Pulsa **Publicar en el QR** para que esa carta sea la única visible en `/`.
   La carta anterior queda guardada y puedes seleccionarla más adelante.
6. Para preparar el menú de la mañana, copia la carta que prefieras, edita el
   borrador y publícalo cuando quieras cambiar el QR. El enlace y el código QR
   no cambian.
7. Los borradores que no quieras conservar se eliminan con **Eliminar** en su
   tarjeta; la carta que esté activa no se puede borrar.

Antes de importar/publicar una carta en Supabase, `/` sigue mostrando exactamente
el JSON de respaldo. El JSON no se sobrescribe al crear o editar borradores.

## 5. Autorizar caja y crear personal

1. Abre `/asistencia` en la tablet o computadora de caja. Si aún no está
   autorizada, pulsa **Ingresar como administrador**.
2. Después del login, en el dashboard escribe un nombre identificable (por
   ejemplo, `Tablet caja`) y pulsa **Autorizar este equipo**. Se guardará una
   cookie HttpOnly y se abrirá el puesto de asistencia. Esa autorización queda
   separada de la sesión administrativa y persiste al cerrar sesión; al salir
   desde el panel en un equipo autorizado, se regresa al puesto `/asistencia`.
3. Para autorizar la computadora además de la tablet, repite el proceso en esa
   computadora. Cada equipo tendrá su propio acceso revocable.
4. En `/admin/personal`, crea a los trabajadores y asigna PIN únicos de seis
   dígitos. Los PIN se guardan con bcrypt vía `pgcrypto`; nunca se devuelven al
   navegador.
5. En cada dispositivo autorizado, el trabajador ingresa su PIN; el kiosco muestra
   nombre y cargo para confirmar identidad. Después pulsa **Entrada** o **Salida**.
   Turno día: horario previsto 08:00–16:30; entrada y salida se permiten de
   07:30 a 17:00. Turno noche: ambos
   registros se permiten de 17:30 a 00:30, cruzando medianoche. La salida siempre
   requiere una entrada abierta anterior. Las ventanas se validan en la base de
   datos; un índice y bloqueo transaccional evitan turnos abiertos duplicados.
   La asistencia, los reportes y las pantallas administrativas muestran hora local
   con indicador a. m./p. m.

El dashboard en `/admin` permite revocar o eliminar un kiosco. Revocar conserva
la ficha pero bloquea nuevas marcaciones; eliminar quita el equipo de la lista
y deja intactas las marcaciones/auditoría anteriores. En `/admin/personal` se
pueden eliminar registros sin turnos o pagos asociados; los que tienen historial
se desactivan para preservar la integridad de reportes/auditoría. Reportes diario, semanal y
mensual, filtros por trabajador/cargo/estado/origen, correcciones con motivo,
exportación XLSX (resumen, detalle y pagos), PDF mediante el diálogo de
impresión, borrado administrativo de marcaciones con motivo/auditoría y estado
de pago diario/semanal/mensual están en `/admin/reportes`. El administrador
indica cuántos turnos están pagados de los turnos del periodo (por ejemplo, 4 de
7); el panel muestra el saldo de turnos pendientes. No calcula montos salariales
porque no hay tarifas por trabajador definidas.
Si ya existe una entrada y vence la ventana de salida, el kiosco/dashboard/reportes
reconcilian el turno como «Sin marcación»; el cierre estimado delimita las horas y
el administrador puede corregirlo con la hora real. No se generan ausencias sin
entrada automáticamente: el reporte muestra cada día sin marcación para que el
administrador lo clasifique manualmente como día libre o falta (con nota opcional
para explicar el motivo, p. ej. enfermedad). Ninguno de esos días se paga.
El control de asistencia empieza en la fecha global configurada en Reportes (si está
vacía, en la fecha de incorporación de cada trabajador); los días anteriores a ese corte
y los días de descanso semanales configurados en Personal no se listan.
La semana de reportes y pagos empieza el domingo y termina el sábado.

## 6. Probar localmente

```powershell
pnpm install
astro dev --background
```

Abre `http://localhost:4321/` para comprobar la carta y
`http://localhost:4321/admin/login` para iniciar la configuración. Cuando la
migración aún no se haya aplicado, los paneles mostrarán un error de conexión a
las tablas; el login podrá autenticarse, pero no será administrador hasta que
se complete el bootstrap.

Comprobaciones del código:

```powershell
pnpm exec astro check
pnpm build
```

## 7. Configurar Vercel

En **Vercel → Project → Settings → Environment Variables**, agrega las tres
variables anteriores. Marca Production y Preview si quieres probar ambas; la
Secret key debe quedar como variable secreta del entorno server. Luego ejecuta
un redeploy desde Vercel. La página `/` conserva su ruta y diseño; al publicar
una carta nueva, el QR existente empieza a mostrarla sin cambiar su URL.

No se requieren cambios de DNS, QR ni migración de framework. Las migraciones
SQL deben ejecutarse manualmente en Supabase; ni el build ni el despliegue las
aplican.
