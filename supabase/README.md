# Configuración del sistema de asistencia OKRE

La carta original continúa en `/` y se genera estáticamente. Las páginas y API
de asistencia/administración se ejecutan en funciones de Vercel mediante el
adaptador oficial de Astro. No se ha aplicado ninguna migración a Supabase.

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
2. Copia y ejecuta el contenido de
   `supabase/migrations/202612090001_attendance_mvp.sql`.
3. Comprueba que termina sin errores. Esta migración crea las tablas, índices,
   RLS, permisos y funciones transaccionales. No crea usuarios ni datos demo.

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

## 4. Autorizar caja y crear personal

1. Abre `/asistencia` en la tablet o computadora de caja. Si aún no está
   autorizada, pulsa **Ingresar como administrador**.
2. Después del login, en el dashboard escribe un nombre identificable (por
   ejemplo, `Tablet caja`) y pulsa **Autorizar este equipo**. Se guardará una
   cookie HttpOnly y se abrirá el puesto de asistencia.
3. Para autorizar la computadora además de la tablet, repite el proceso en esa
   computadora. Cada equipo tendrá su propio acceso revocable.
4. En `/admin/personal`, crea a los trabajadores y asigna PIN únicos de seis
   dígitos. Los PIN se guardan con bcrypt vía `pgcrypto`; nunca se devuelven al
   navegador.
5. En cada dispositivo autorizado, el trabajador usa su PIN y el botón
   **Entrada** o **Salida**. Se acepta salida después de medianoche; un índice
   y bloqueo transaccional evitan turnos abiertos duplicados incluso entre
   equipos.

El dashboard en `/admin` permite revocar un kiosco. Reportes, correcciones con
motivo, CSV, impresión y estado de pago por periodo están en `/admin/reportes`.

## 5. Probar localmente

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

## 6. Configurar Vercel

En **Vercel → Project → Settings → Environment Variables**, agrega las tres
variables anteriores. Marca Production y Preview si quieres probar ambas; la
Secret key debe quedar como variable secreta del entorno server. Luego ejecuta
un redeploy desde Vercel. La página `/` permanece prerenderizada y no consulta
Supabase, por lo que la URL QR existente no cambia.

No se requieren cambios de DNS, QR ni migración de framework. Las migraciones
SQL deben ejecutarse manualmente en Supabase; ni el build ni el despliegue las
aplican.
