# Preparar MenuApp para el primer cliente

Esta guía sirve para levantar la información de un restaurante, configurar una instancia independiente y comprobar que el equipo puede trabajar con ella. Completa una ficha por cliente y guarda los secretos en el gestor de contraseñas del equipo; no los incluyas en este archivo, en Git ni en mensajes.

## 1. Qué incluye hoy la app

- Carta pública por QR, pedidos, estado de preparación, llamado al mesero y solicitud/cierre de cuenta.
- Panel del restaurante con perfiles de administrador, cocina, garzón y caja.
- Administración de productos, categorías, disponibilidad, descuentos, mesas y usuarios.
- PostgreSQL como base de datos y API Node.js servida junto con la web Flutter.
- Notificaciones push del navegador/móvil; las claves VAPID se generan y guardan en la base.
- Panel de cocina separado: cola FIFO, tiempos de espera, retiro, solicitudes de apoyo y aviso de productos agotados.
- Instrucciones de preparación y alérgenos informados se guardan en cada comanda para preservar lo que se indicó al tomar el pedido.
- La app registra pagos confirmados y método, pero no cobra tarjetas ni emite la boleta tributaria.

La configuración actual de `render.yaml` es para una demostración: el web service y PostgreSQL están en Free. Render indica que los servicios Free se duermen tras inactividad y que PostgreSQL Free expira a los 30 días, tiene 1 GB y no incluye backups. Antes de operar con un restaurante real, cambia a recursos adecuados para producción, activa respaldo/restauración y confirma el costo recurrente desde el panel de Render. [Límites de Free en Render](https://render.com/docs/free) · [Backups de Render Postgres](https://render.com/docs/postgresql-backups) · [Precios de Render](https://render.com/pricing).

## 2. Ficha de levantamiento del restaurante

### Negocio y contacto

- Razón social y nombre que verá el cliente; dirección, comuna y zona horaria.
- Contacto técnico y contacto responsable de operación, con horario para soporte.
- Fecha de inicio, horario de atención y calendario de días cerrados.
- Quién autoriza cambios de carta, usuarios, descuentos y cierre de cuentas.

### Operación del local

- Número y nombres de mesas; distribución del salón y ubicación para probar QR.
- Personas que usarán el sistema, nombre de usuario individual y cargo: administrador, cocina, garzón o caja.
- Teléfonos/tablets disponibles, sistema operativo, navegador y quién administra esos equipos.
- Wi-Fi que usarán los dispositivos, cobertura en cocina/salón y contacto del proveedor de internet.
- Cómo se asignan pedidos a cocina, quién marca listo/entregado y quién confirma que se cobró.
- Medios de pago aceptados y pasos para entregar la boleta usando el sistema actual del local.
- Procedimiento cuando cae internet, hay un pedido duplicado, un plato se agota o se cierra una cuenta por error.

### Carta y marca

Solicita un archivo editable o planilla con nombre, categoría, precio en CLP y disponibilidad inicial. Confirma modificadores, tamaños, acompañamientos, alérgenos, impuestos y descripciones antes de cargar. Aclara quién actualizará precios y agotados durante el servicio. Pide logo/colores solo si se personalizará la experiencia.

### Datos y servicio

- Qué datos necesita conservar el local y por cuánto tiempo.
- Quién puede consultar historial de pagos y quién solicita exportaciones o eliminación.
- Volumen esperado: mesas, pedidos diarios, usuarios y horas de mayor concurrencia.
- Nivel de disponibilidad esperado, horario de soporte y tiempo objetivo de respuesta.
- Dominio deseado, por ejemplo `menu.restaurante.cl`, y quién administra su DNS.
- Quién es propietario de la cuenta de Render, dominio y método de pago. Idealmente el cliente conserva titularidad y nos invita con el acceso mínimo necesario.

## 3. Variables y secretos por ambiente

Usa valores distintos para desarrollo, piloto y producción. En Render se configuran en Environment; localmente se pasan como variables de proceso. No publiques valores reales.

| Variable | Obligatoria | Uso |
|---|---:|---|
| `DATABASE_URL` | Sí | URL de conexión PostgreSQL. En Render, usa la URL privada entre servicios. Restringe el acceso y nunca la compartas en tickets o capturas. |
| `ADMIN_PASSWORD` | Sí al inicializar | Contraseña inicial de `admin`, mínimo 12 caracteres. La migración solo crea esa cuenta si no existe; cambiar la variable después no rota la contraseña guardada. |
| `STAFF_PASSWORD` | Opcional | Crea la cuenta heredada compartida `staff` con perfil garzón. Para clientes, prefiere usuarios personales por cargo y evita compartir esta cuenta. |
| `PUBLIC_WEB_URL` | Según hosting | URL pública usada para construir enlaces y QR. En Render se usa `RENDER_EXTERNAL_URL` como alternativa. |
| `API_HOST` | Según hosting | Interfaz de escucha; en contenedor debe ser `0.0.0.0`. El Dockerfile ya lo configura. |
| `PORT` | Según hosting | Puerto HTTP; Render lo entrega al proceso y el Dockerfile define el valor predeterminado. |
| `API_URL` | Al compilar cliente móvil | URL HTTPS de la API que se incorpora al APK con `--dart-define=API_URL=...`. La web alojada junto a la API usa ruta relativa. |
| `WEB_ROOT`, `NODE_ENV` | Solo despliegue | Ubicación de Flutter Web y modo Node; el Dockerfile ya define ambos. |

No hay variables de correo, SMTP ni proveedor de email configuradas. Tampoco hay cobro por tarjeta, integración de boleta, Google Analytics ni monitoreo externo incorporados actualmente. Las notificaciones push usan claves VAPID persistidas en `push_config` dentro de la base.

## 4. Base de datos y respaldos

- Motor: PostgreSQL. `DATABASE_URL` debe apuntar a la base dedicada del cliente.
- El proceso de inicio ejecuta `api/migrate.mjs`: crea/actualiza el esquema, carga los productos de demostración de `api/demo-menu.sql` y crea `admin`/`staff` si las variables están configuradas y esas cuentas aún no existen.
- Antes de la primera carga, acuerda si se borrarán los productos de demostración y quién valida nombres, categorías y precios.
- No reutilices la base de un cliente para otro: usuarios, mesas, pedidos, descuentos, pagos y suscripciones push están en ella.
- Programa y prueba exportaciones/restauraciones de PostgreSQL. Define responsable, frecuencia, retención y tiempo máximo tolerable de pérdida. No consideres datos de producción protegidos mientras no se haya probado una restauración.
- Define un procedimiento de actualización: respaldo, despliegue, verificación de `/healthz`, flujo de pedido y rollback.
- Para migrar la estructura están `api/schema.sql` y `api/migrate.mjs`. No edites directamente la base de producción para cambios rutinarios.

## 5. Cuentas por cargo

El proyecto ya contempla los cuatro cargos. La cuenta inicial `admin` nace al desplegar si se configura `ADMIN_PASSWORD`; esa cuenta entra a **Inicio → Administración → Usuarios y perfiles** y crea un usuario por persona, seleccionando su perfil. La app genera una contraseña temporal y la muestra una sola vez; entrégala directamente a su titular. Si todavía no hay una instancia conectada, no existen cuentas reales que podamos provisionar desde este equipo.

Para el primer local, crea al menos:

- 1 administrador, responsable de usuarios y carta.
- 1 usuario de cocina.
- 1 usuario de garzón.
- 1 usuario de caja.

Crea cuentas adicionales por persona cuando compartan un cargo. Al salir alguien del equipo, desactiva su usuario; para una contraseña olvidada, restablécela desde usuarios y perfiles. También se pueden operar cuentas con `node api/accounts.mjs create <usuario> <admin|kitchen|waiter|cashier>` con `DATABASE_URL` configurada en una terminal segura.

## 6. ¿La app verifica correos? ¿Hace falta?

Actualmente no: el acceso interno usa nombre de usuario, perfil y contraseña. No hay campo de correo, envío de correo, enlace de confirmación ni recuperación automática; las contraseñas se verifican contra hashes scrypt. Para operar este flujo de cuentas internas, verificar correo no es requisito. La persona administradora entrega/reseteará el acceso manualmente.

Un correo verificado sí sería necesario si agregamos registro autónomo, invitaciones por email, recuperación de contraseña por enlace o avisos de cuenta. En ese caso hay que elegir un proveedor de email transaccional, configurar dominio/DNS (SPF, DKIM y DMARC), remitente, secretos API, límites y manejo de rebotes. No pidas ni guardes correos hasta decidir esa función.

## 7. Suscripciones, cuentas y costos que confirmar

### Necesario para un servicio real

- Cuenta de hosting con web/API y PostgreSQL persistente, cuotas y región apropiadas; ahora el Blueprint es Free y debe ajustarse antes de producción.
- Backups automáticos o proceso externo equivalente con restauración probada.
- Dominio propio solo si el cliente quiere una URL de marca; HTTPS del proveedor cubre el subdominio técnico.
- Medio de pago y responsable del pago de hosting/dominio; alertas de consumo y revisión de facturas.
- Dispositivos y conexión del restaurante. La app no reemplaza el sistema de caja/boleta del local.

### Según alcance acordado

- Email transaccional, solo si se implementa verificación, recuperación o invitaciones.
- Monitoreo/alertas y almacenamiento externo para respaldos, si el plan no los cubre.
- Integración de pagos, POS o boleta electrónica; requiere proveedor compatible, credenciales del cliente, pruebas y definición de quién asume comisiones.
- Publicación en tiendas móviles, si se requiere instalar desde Google Play o App Store. El Android actual puede distribuirse como APK privado para un piloto; iOS requiere su flujo de firma/distribución.

Antes de contratar, revisa el costo mensual total de web, base, almacenamiento, backups, transferencia, dominio, email y soporte; los precios/planes cambian y dependen del uso. Aclara si el cliente contrata directamente o si se refactura como parte del servicio.

## 8. Lista de salida a producción

- [ ] Instancia separada y de pago/producción, dominio y HTTPS definidos.
- [ ] Variables configuradas desde el panel seguro; secretos fuertes, únicos y guardados en gestor.
- [ ] Base de datos persistente, productos de demostración revisados y respaldo restaurado en prueba.
- [ ] QRs impresos y comprobados en cada mesa.
- [ ] Usuarios nominales creados para los cuatro cargos, cada uno probado con permisos correctos.
- [ ] Recorrido completo ensayado: QR → pedido → cocina → listo → garzón entrega → caja cobra por medios habituales → confirma pago.
- [ ] Teléfonos autorizados, permisos de notificación, batería/sonido y Wi-Fi probados en el local.
- [ ] Caída de red, reintento, plato agotado, cambio de precio y soporte durante turno ensayados.
- [ ] Responsable y canal de soporte, horario, respaldo, incidentes, conservación de datos y cobros aceptados por escrito.
- [ ] Cliente confirma carta, precios, mesas, condiciones del servicio y fecha de inicio.
