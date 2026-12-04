# Integracion con Xero

> Documentacion tecnica de la integracion bidireccional entre DocuCenter
> y Xero (https://developer.xero.com). Cubre el flujo OAuth 2.0,
> la verificacion de webhooks firmados, la vinculacion multi-tenant
> entre organizaciones DocuCenter y organizaciones Xero de clientes,
> y los endpoints del API contable.

## Tabla de contenidos

1. [Resumen](#resumen)
2. [Arquitectura](#arquitectura)
3. [Configuracion de la app en Xero](#configuracion-de-la-app-en-xero)
4. [Almacenamiento de credenciales](#almacenamiento-de-credenciales)
5. [Scopes OAuth soportados](#scopes-oauth-soportados)
6. [Como se crea la conexion Xero desde el modulo Conexiones](#como-se-crea-la-conexion-xero-desde-el-modulo-conexiones)
7. [Vinculacion con la organizacion Xero del cliente](#vinculacion-con-la-organizacion-xero-del-cliente)
8. [Flujo OAuth 2.0](#flujo-oauth-20)
9. [Receptor de webhooks](#receptor-de-webhooks)
10. [Cola de procesamiento](#cola-de-procesamiento)
11. [Llamadas a la API de Xero](#llamadas-a-la-api-de-xero)
12. [Operaciones disponibles](#operaciones-disponibles)
13. [Pruebas locales](#pruebas-locales)
14. [Tareas pendientes](#tareas-pendientes)
15. [Archivos de la integracion](#archivos-de-la-integracion)

---

## Resumen

DocuCenter consume Xero via dos canales:

| Canal | Direccion | Mecanismo |
|-------|-----------|-----------|
| Webhooks | Xero -> DocuCenter | HMAC-SHA256 firmado, cola `xero` |
| API REST | DocuCenter -> Xero | OAuth 2.0 con refresh automatico |

**Patron multi-tenant**: una sola app de Xero (registrada por Apcon)
se conecta a multiples organizaciones Xero de clientes. Cada
organizacion de DocuCenter tiene su propia `Connection` con tokens
y `tenant_id` propios. El operador de DocuCenter selecciona
manualmente cual organizacion Xero vincular a cada cliente.

Las credenciales y tokens se almacenan en la tabla unificada
`connections` (campo `application = 'xero'`), siguiendo el mismo
patron que QuickBooks, Lightspeed Serie R y Zoho.

## Arquitectura

```
                          .ENV (compartido por todas las Connections)
                          �──────────────────────────────────────────┐
                          │ XERO_CLIENT_ID      = <app Apcon>        │
                          │ XERO_CLIENT_SECRET  = <secret Apcon>     │
                          │ XERO_REDIRECT_URI   = https://HOST/      │
                          │                      xero/callback       │
                          │ XERO_SCOPE          = <todos los scopes> │
                          │ XERO_WEBHOOK_KEY    = <signing key>      │
                          └──────────────────────────────────────────┘
                                       │
                                       │ usadas por
                                       ▼
┌──────────────────────┐    ┌──────────────────────�    ┌──────────────────────┐
│ Conexion Cliente A   │    │ Conexion Cliente B   │    │ Conexion Cliente C   │
│ organization = A     │    │ organization = B     │    │ organization = C     │
│ tenant_id = ORG-A    │    │ tenant_id = ORG-B    │    │ tenant_id = ORG-C    │
│ access_token propio  │    │ access_token propio  │    │ access_token propio  │
└──────────────────────�    └──────────────────────┘    └──────────────────────┘
        ▲                              ▲                              ▲
        │ webhooks                     │ webhooks                     │ webhooks
        │ (filtrados por tenant)       │                              │
┌───────┴──────────────────────────────────────────────────────────────┴───────�
│                      Xero (externo)                                          │
│                      Una sola app + N organizaciones de clientes            │
└─────────────────────────────────────────────────────────────────────────────┘
        ▲                                       │
        │ OAuth 2.0                             │ Webhooks firmados
        │                                       │ HMAC-SHA256
┌───────┴──────────────────┐         ┌──────────┴───────────────────┐
│ XeroAuthController       │         │ XeroWebhookController        │
│ GET /xero/auth           │         │ POST /api/xero/webhook       │
│ GET /xero/callback       │         │ (valida firma HMAC)          │
│ (CSRF state + tokens)    │         └──────────────┬───────────────┘
└──────────┬───────────────┘                        │ dispatch
           │                                        ▼
           │                            ┌──────────────────────┐
           ▼                            │ ProcessXeroWebhookJob│
┌──────────────────────┐                │ cola 'xero'          │
│ XeroService          │                └──────────────────────┘
│ - refreshAccessToken │
│ - getContacts        │
│ - getInvoices        │
│ - getCreditNotes     │
│ - createContact      │
└──────────────────────┘
```

## Configuracion de la app en Xero

Pasos obligatorios en https://developer.xero.com/myapps:

1. Crear una app (tipo "Web app" recomendada para DocuCenter).
2. Anotar el `Client ID` y `Client Secret`.
3. Configurar el OAuth 2.0 redirect URI con la URL publica de
   DocuCenter: `https://<HOST>/xero/callback`.
4. Crear un webhook en https://developer.xero.com/myapps/webhooks
   con la URL publica: `https://<HOST>/api/xero/webhook`.
5. Suscribirse a las categorias de eventos deseadas:
   - Contact (CREATE, UPDATE)
   - Invoice (CREATE, UPDATE)
   - Credit Note (CREATE, UPDATE)
6. **Anotar la `webhook signing key`** que Xero entrega una sola vez
   al crear el webhook. Esta key se guarda en `.env` (compartida)
   o en `connection->settings['webhook_key']` (por organizacion).

> **Importante**: Xero requiere HTTPS puerto 443, respuesta en menos
> de 5 segundos y sin cookies en la respuesta. Para desarrollo local
> usar [ngrok](https://ngrok.com).

## Almacenamiento de credenciales

Hay **dos niveles** para configurar las credenciales de Xero:

| Nivel | Donde | Cuando usarlo |
|-------|-------|---------------|
| Global | `.env` con `XERO_CLIENT_ID`, `XERO_CLIENT_SECRET`, etc. | Cuando todos los tenants de DocuCenter apuntan a la **misma** app de Xero (caso Apcon) |
| Por Connection | `connection->settings[]` en el formulario | Cuando hay multiples apps de Xero (multi-tenant avanzado) |

El codigo prioriza la configuracion de la Connection y usa el `.env`
solo como fallback. Esto permite:

- Definir las credenciales **una sola vez** en `.env` y olvidarse.
- Sobrescribir por Connection individual si una organizacion
  necesita su propia app de Xero.

### Variables de entorno

Agregadas en [.env.example`.env.example` y [.env`.env`:

```ini
# Xero (https://developer.xero.com/myapps)
XERO_CLIENT_ID=your_xero_client_id
XERO_CLIENT_SECRET=your_xero_client_secret
XERO_REDIRECT_URI=https://your-domain.com/xero/callback
XERO_SCOPE="offline_access openid profile email accounting.transactions accounting.transactions.read accounting.reports.read accounting.reports.tenninetynine.read accounting.budgets.read accounting.journals.read accounting.settings accounting.settings.read accounting.contacts accounting.contacts.read accounting.attachments accounting.attachments.read assets assets.read files files.read payroll.employees payroll.employees.read payroll.payruns payroll.payruns.read payroll.payslip payroll.payslip.read payroll.settings payroll.settings.read payroll.timesheets payroll.timesheets.read projects projects.read accounting.invoices accounting.payments accounting.banktransactions accounting.manualjournals accounting.invoices.read accounting.payments.read accounting.banktransactions.read accounting.manualjournals.read accounting.reports.aged.read accounting.reports.balancesheet.read accounting.reports.banksummary.read accounting.reports.budgetsummary.read accounting.reports.executivesummary.read accounting.reports.profitandloss.read accounting.reports.trialbalance.read accounting.reports.taxreports.read"
# Entregada UNA SOLA VEZ al crear el webhook
XERO_WEBHOOK_KEY=your_xero_webhook_key
```

> **Nota sobre XERO_SCOPE**: el alcance exacto debe coincidir con los
> scopes habilitados para la app en developer.xero.com. La lista
> anterior cubre Accounting, Payroll Australia, Files, Assets y
> Projects. Scopes non-tenanted (`app.connections`, `marketplace.billing`)
> requieren Client Credentials grant, no funcionan en OAuth redirect.

### Campos en connection->settings

Todo lo demas vive en `connection->settings` (TEXT serializado,
gestionado por `Connection::setSettingsAttribute` /
`Connection::getSettingsAttribute`).

| Campo | Tipo | Obligatorio | Descripcion |
|-------|------|-------------|-------------|
| `client_id` | string | Override | Sobrescribe `XERO_CLIENT_ID` del `.env` |
| `client_secret` | string | Override | Sobrescribe `XERO_CLIENT_SECRET` del `.env` |
| `redirect_uri` | string | No | Default: `route('xero.callback')` o `XERO_REDIRECT_URI` |
| `scope` | string | No | Default: `XeroService::DEFAULT_SCOPES` o `XERO_SCOPE` |
| `webhook_key` | string | Si* | Firma HMAC (*solo si se usa webhook). Sobrescribe `XERO_WEBHOOK_KEY` |
| `access_token` | string | Auto | Token vigente (expira a los 30 min) |
| `refresh_token` | string | Auto | Para refrescar access_token |
| `expires_in` | int | Auto | Segundos de vigencia del access_token (1800) |
| `token_obtained_at` | int | Auto | Timestamp UNIX del ultimo refresh |
| `id_token` | string | Auto | JWT con datos del usuario Xero |
| `tenant_id` | string | Auto | UUID de la organizacion Xero vinculada |
| `tenant_name` | string | Auto | Nombre legible de la organizacion Xero |
| `tenants` | array | Auto | Lista cacheada de tenants disponibles del usuario autorizante |

Los campos marcados **Auto** se llenan durante el callback OAuth
y se actualizan automaticamente al refrescar tokens.

## Scopes OAuth soportados

El `XERO_SCOPE` por defecto en [XeroService::DEFAULT_SCOPES`app/Services/Xero/XeroService.php`
incluye todos los scopes granulares necesarios para la mayoria de
integraciones contables. Lista completa:

### OpenID Connect (identidad)
- `openid`, `profile`, `email`

### Offline access (obligatorio para refresh tokens)
- `offline_access`

### Accounting API (broad - deprecated Sept 2027)
- `accounting.transactions` (incluye invoices, payments, banktransactions, manualjournals)
- `accounting.transactions.read`
- `accounting.reports.read`

### Accounting API (granular - nuevos)
- `accounting.invoices`, `accounting.invoices.read`
- `accounting.payments`, `accounting.payments.read`
- `accounting.banktransactions`, `accounting.banktransactions.read`
- `accounting.manualjournals`, `accounting.manualjournals.read`
- `accounting.contacts`, `accounting.contacts.read`
- `accounting.settings`, `accounting.settings.read`
- `accounting.attachments`, `accounting.attachments.read`
- `accounting.journals.read`
- `accounting.budgets.read`
- `accounting.reports.tenninetynine.read`

### Reports API (granular)
- `accounting.reports.aged.read`
- `accounting.reports.balancesheet.read`
- `accounting.reports.banksummary.read`
- `accounting.reports.budgetsummary.read`
- `accounting.reports.executivesummary.read`
- `accounting.reports.profitandloss.read`
- `accounting.reports.trialbalance.read`
- `accounting.reports.taxreports.read`

### Payroll API Australia
- `payroll.employees`, `payroll.employees.read`
- `payroll.payruns`, `payroll.payruns.read`
- `payroll.payslip`, `payroll.payslip.read`
- `payroll.timesheets`, `payroll.timesheets.read`
- `payroll.settings`, `payroll.settings.read`

### Files API
- `files`, `files.read`

### Assets API
- `assets`, `assets.read`

### Projects API
- `projects`, `projects.read`

> **Scopes NO soportados** en el flujo OAuth redirect porque son
> non-tenanted y requieren Client Credentials grant:
> - `app.connections` (solo Client Credentials)
> - `marketplace.billing` (solo Client Credentials)

Referencia: https://developer.xero.com/documentation/guides/oauth2/scopes

## Como se crea la conexion Xero desde el modulo Conexiones

DocuCenter NO tiene un modulo separado para Xero. Se reutiliza el
modulo unificado de **Conexiones** que ya gestiona QuickBooks,
Lightspeed Serie R, Zoho, etc. La unica diferencia es que se elige
`application = 'xero'` en el formulario.

### Paso 1 — Crear la app y obtener credenciales en Xero

Antes de entrar a DocuCenter:

1. Entrar a https://developer.xero.com/myapps y crear una app.
2. Anotar `Client ID` y `Client Secret`.
3. Configurar el Redirect URI con la URL publica de DocuCenter:
   `https://<HOST>/xero/callback`.
4. (Opcional) Crear el webhook en
   https://developer.xero.com/myapps/webhooks con la URL publica:
   `https://<HOST>/api/xero/webhook`. Anotar la `webhook signing
   key` que Xero entrega una sola vez.

### Paso 2 — Configurar el `.env`

Reemplazar los placeholders `PEGAR_*` con las credenciales reales.
Las credenciales aqui son **compartidas por todas las Connections**
de tipo Xero (caso Apcon):

```ini
XERO_CLIENT_ID=<Client ID real>
XERO_CLIENT_SECRET=<Client Secret real>
XERO_REDIRECT_URI=https://<HOST>/xero/callback
XERO_WEBHOOK_KEY=<signing key real>
```

### Paso 3 — Crear la conexion en DocuCenter

Ruta: `/admin/connections/create` (componente Livewire
`Admin\Connection\Create`).

Como el `.env` ya tiene las credenciales, el formulario **puede**
dejarse vacio en los campos `client_id`, `client_secret`,
`redirect_uri`, `scope` y `webhook_key` — el sistema usara
automaticamente los del `.env`.

| Campo form | Valor de ejemplo |
|---|---|
| `organization_id` | La organizacion de DocuCenter a vincular |
| `name` | "Xero Produccion Panama" |
| `application` | **xero** (selector) |
| `settings.client_id` | (opcional) override del `.env` |
| `settings.client_secret` | (opcional) override del `.env` |
| `settings.redirect_uri` | (opcional) override del `.env` |
| `settings.scope` | (opcional) override del `.env` |
| `settings.webhook_key` | (opcional) override del `.env` |

Al guardar, el componente ejecuta `Connection::create([...])` con
`application = 'xero'`. Internamente, `setSettingsAttribute()`
serializa el array y lo guarda en la columna `settings`.

### Paso 4 — Autorizar la app (OAuth)

Una vez creada la Connection:

1. Ir a `/admin/connections/update/{id}` (componente
   `Admin\Connection\Update`).
2. Hacer clic en el boton **"Autorizar con Xero"**.
3. Esto redirige a `GET /xero/auth?organization_id=X`.
4. El usuario (contador del cliente) completa el login en Xero y
   acepta los scopes.
5. Xero redirige a `GET /xero/callback?code=...&state=...`.
6. [XeroAuthController::handleProviderCallback`app/Http/Controllers/XeroAuthController.php`
   intercambia el codigo por tokens y los guarda en
   `connection->settings`.
7. Ademas llama a `GET /connections` para listar las
   organizaciones Xero disponibles para ese usuario.

### Paso 5 — Verificar

Desde la consola del contenedor:

```bash
docker exec -it docucenter-app-1 php artisan tinker
>>> $c = \App\Models\Connection::where('application', 'xero')->first();
>>> $c->settings['access_token'];        # debe ser un JWT largo
>>> $c->settings['refresh_token'];       # otro JWT largo
>>> $c->settings['tenant_id'];           # UUID de 36 chars
>>> $c->settings['expires_in'];          # 1800
```

## Vinculacion con la organizacion Xero del cliente

Cuando el usuario que autoriza la app en Xero tiene acceso a **mas
de una organizacion Xero**, el callback **NO auto-selecciona** la
primera. En su lugar, guarda la lista completa y obliga al
operador de DocuCenter a elegir cual vincular.

### Cuando se muestra el selector

El selector aparece en `/admin/connections/update/{id}` cuando:

- Hay `access_token` guardado (autorizacion exitosa)
- `tenant_id` esta vacio (aun no se eligio organizacion)
- La lista `tenants` tiene al menos una entrada

### Comportamiento del callback

```php
// app/Http/Controllers/XeroAuthController.php
if (count($tenants) === 1) {
    // Caso simple: auto-seleccionar
    $settings['tenant_id']   = $tenants[0]['tenantId'];
    $settings['tenant_name'] = $tenants[0]['tenantName'] ?? null;
} elseif (count($tenants) > 1) {
    // Multi-tenant: requiere seleccion manual
    $needsTenantSelection = true;
    session()->flash('xero_needs_tenant_selection', true);
}
```

### Componente Livewire

En [Update.php`app/Http/Livewire/Admin/Connection/Update.php` se
agregan tres propiedades y un metodo:

- `$xero_tenants` — array cargado desde `settings['tenants']`
- `$selected_xero_tenant_id` — UUID elegido por el operador
- `$show_xero_tenant_selector` — bool que controla la visibilidad
- `selectXeroTenant()` — persiste la eleccion y oculta el selector

### Vista Blade

En [update.blade.php`resources/views/livewire/admin/connection/update.blade.php`
se renderiza:

- Un `<select>` con todas las organizaciones Xero accesibles
- Boton **"Vincular Organizacion Seleccionada"** que llama a
  `selectXeroTenant()`
- Informacion adicional del tenant seleccionado (nombre, ID,
  tipo, pais, moneda)
- Boton **"Cambiar de organizacion Xero"** para re-vincular
  (reabre el selector si ya hay un tenant configurado)

## Flujo OAuth 2.0

```
Usuario                 DocuCenter                Xero
  |                          |                     |
  |--GET /xero/auth?org=X---->|                     |
  |                          |  (cache: org_id)    |
  |                          |  (cache: state CSRF) |
  |<------302 redirect---------------------          |
  |--GET login.xero.com/...------------------------->|
  |                          |                     |
  |<------302 /xero/callback?code=...&state=...-----|
  |--GET /xero/callback?code=...&state=...--------->|
  |                          |                     |
  |                          |  validate state     |
  |                          |--POST /connect/token>|
  |                          |<--{access,refresh}--|
  |                          |                     |
  |                          |--GET /connections--->|
  |                          |<--[{tenantId,...}]--|
  |                          |                     |
  |                          |  count(tenants):    |
  |                          |   1 -> auto-select  |
  |                          |   N -> flag session |
  |                          |                     |
  |<-----302 admin/connections/update/N--|          |
  |                          |                     |
  |   (si N tenants, ver     |                     |
  |    selector y elegir)    |                     |
```

Validaciones importantes:

- `state` se genera con `random_bytes(16)` y se valida con
  `hash_equals` para evitar CSRF.
- El cache vive 10 minutos (suficiente para que el usuario termine
  el flujo en Xero y vuelva).
- El callback verifica la firma y refresca tokens automaticamente.

## Receptor de webhooks

Xero entrega eventos via `POST https://<HOST>/api/xero/webhook` con
el header `x-xero-signature` conteniendo el HMAC-SHA256 del body en
base64.

Validacion (en [XeroWebhookController::findConnectionBySignature`app/Http/Controllers/Api/XeroWebhookController.php`:

```php
$expected = base64_encode(
    hash_hmac('sha256', $rawPayload, $webhookKey, true)
);
hash_equals($expected, $signature);
```

Notas:

- Se usa `$request->getContent()` para preservar el body exacto
  (Laravel modifica el orden si se usa `json()->all()`).
- Como Xero puede tener varios tenants apuntando al mismo webhook,
  el controller prueba la firma contra **todas** las Connections
  con `application = 'xero'`. La primera que valide es la duena.
- Sin cookies en la respuesta (`->header('Set-Cookie', '')`).
- Responde en menos de 5 segundos (Xero lo requiere).
- Si falla, Xero reintenta cada 15 min por 24h; tras eso, desactiva
  el webhook.

El job `ProcessXeroWebhookJob` recibe el `connection_id` resuelto,
descarta eventos cuyo `tenantId` no coincida con el de la
Connection, y procesa cada evento individualmente.

## Cola de procesamiento

Los webhooks aceptados se despachan al job `ProcessXeroWebhookJob`
en la cola `xero`. Requiere worker dedicado en
`docker/supervisord.conf`:

```ini
[program:xero-worker]
process_name=%(program_name)s_%(process_num)02d
command=php /var/www/html/artisan queue:work redis --queue=xero --tries=3 --timeout=300 --max-exceptions=3
numprocs=2
autostart=true
autorestart=true
stopwaitsecs=3600
```

El job reintenta hasta 3 veces (`$tries = 3`) con timeout de 5 min.
Si todos los eventos fallan, lanza excepcion para forzar retry.

## Llamadas a la API de Xero

Todas las llamadas pasan por [XeroService`app/Services/Xero/XeroService.php`.
El Service:

1. Verifica/refresca automaticamente el `access_token` antes de
   cada request si quedan menos de 5 minutos para expirar
   (constante `TOKEN_EXPIRY_BUFFER_SECONDS`).
2. Construye la URL con el `tenant_id` en la ruta:
   `https://api.xero.com/{tenantId}/api.xro/2.0/{endpoint}`.
3. Agrega `Authorization: Bearer {access_token}`.

Endpoints principales ya implementados:

| Metodo | Endpoint | Descripcion |
|--------|----------|-------------|
| GET | `/Contacts` | Lista contactos |
| GET | `/Invoices` | Lista facturas |
| GET | `/CreditNotes` | Lista notas de credito |
| POST | `/Contacts` | Crear contacto |

## Operaciones disponibles

Para webhooks salientes (DocuCenter -> Xero) y reacciones automaticas,
[XeroService`app/Services/Xero/XeroService.php` se registra en
[WebhookCapabilities::catalog()`app/Services/Webhook/WebhookCapabilities.php`
con las operaciones:

| Operation | Label | Events |
|-----------|-------|--------|
| `invoices.create` | Crear Invoice en Xero (ACCREC) | `facturacion_emitida` |
| `creditnotes.create` | Crear Credit Note en Xero | `facturacion_emitida` |
| `contacts.create` | Crear Contact en Xero | `facturacion_emitida`, `facturacion_importada` |

Estas operaciones se invocan desde el listener de webhooks cuando
una suscripcion tiene `mode=service` y `application=xero`.

## Pruebas locales

Recomendado usar [ngrok](https://ngrok.com) para exponer el puerto
443 local:

```bash
ngrok http 443
```

Luego configurar la URL publica de ngrok como webhook en
https://developer.xero.com/myapps/webhooks.

Para depurar la firma HMAC manualmente:

```bash
PAYLOAD='{"events":[],"lastEventSequence":0,"firstEventSequence":0,"entropy":"test"}'
KEY='<XERO_WEBHOOK_KEY del .env>'
echo -n "$PAYLOAD" | openssl dgst -sha256 -hmac "$KEY" -binary | base64
```

El valor resultante debe coincidir con el header `x-xero-signature`
para que el controller acepte el POST.

Probar el flujo OAuth completo:

```bash
# 1. Limpiar cache de Laravel para que tome las nuevas variables
docker exec -it docucenter-app-1 php artisan config:clear

# 2. Crear Connection via tinker
docker exec -it docucenter-app-1 php artisan tinker
>>> \App\Models\Connection::create([
...     'organization_id' => 1,
...     'name' => 'Test Xero',
...     'application' => 'xero',
...     'settings' => [],
... ]);

# 3. Abrir en el navegador
# http://localhost:8081/admin/connections/update/{id}
# Click "Autorizar con Xero"
```

## Tareas pendientes

Conectar la logica especifica por evento en
`ProcessXeroWebhookJob::processEvent()` con los modelos de
DocuCenter:

- [ ] `Contact CREATE/UPDATE` -> `CustomersImp`
- [ ] `Invoice CREATE/UPDATE` -> `SalesHeaderImp`
- [ ] `CreditNote CREATE/UPDATE` -> registrar nota de credito
- [ ] Implementar `XeroService::createInvoice()` y
      `XeroService::createCreditNote()` para webhooks salientes
- [ ] Tests unitarios en `tests/Unit/XeroServiceTest.php`
- [ ] Agregar worker `xero-worker` en `docker/supervisord.conf`
- [ ] Boton "Re-autorizar OAuth" cuando el refresh_token falla
      (actualmente la UI solo permite re-autorizar manualmente)
- [ ] Manejo de Xero `consent_expired` event (revocar tokens
      cuando Xero notifica que el usuario desconecto la app)

## Archivos de la integracion

### Creados

| Archivo | Proposito |
|---|---|
| [app/Contracts/XeroServiceContract.php`app/Contracts/XeroServiceContract.php` | Interface del Service |
| [app/Services/Xero/XeroService.php`app/Services/Xero/XeroService.php` | Cliente HTTP para api.xero.com con auto-refresh |
| [app/Http/Controllers/XeroAuthController.php`app/Http/Controllers/XeroAuthController.php` | Flujo OAuth 2.0 (`/xero/auth` y `/xero/callback`) |
| [app/Http/Controllers/Api/XeroWebhookController.php`app/Http/Controllers/Api/XeroWebhookController.php` | Receptor POST con verificacion HMAC-SHA256 |
| [app/Jobs/ProcessXeroWebhookJob.php`app/Jobs/ProcessXeroWebhookJob.php` | Job asincrono en cola `xero` |

### Modificados

| Archivo | Cambio |
|---|---|
| [routes/api.php`routes/api.php` | Ruta `POST /xero/webhook` (sin auth) |
| [routes/web.php`routes/web.php` | Rutas `GET /xero/auth` y `GET /xero/callback` |
| [app/Http/Livewire/Admin/Connection/Create.php`app/Http/Livewire/Admin/Connection/Create.php` | Reglas `required_if:application,xero` |
| [app/Http/Livewire/Admin/Connection/Update.php`app/Http/Livewire/Admin/Connection/Update.php` | Reglas `xero` + estado del selector de tenant + metodo `selectXeroTenant()` |
| [resources/views/livewire/admin/connection/create.blade.php`resources/views/livewire/admin/connection/create.blade.php` | Opcion Xero en `<select>` + campos del formulario |
| [resources/views/livewire/admin/connection/update.blade.php`resources/views/livewire/admin/connection/update.blade.php` | Opcion Xero + campos + botones OAuth + selector de tenant |
| [app/Services/Webhook/WebhookCapabilities.php`app/Services/Webhook/WebhookCapabilities.php` | Bloque `xero` en `catalog()` con operaciones |
| [.env`.env` y [.env.example`.env.example` | Variables `XERO_CLIENT_ID`, `XERO_CLIENT_SECRET`, `XERO_REDIRECT_URI`, `XERO_SCOPE`, `XERO_WEBHOOK_KEY` |

---

## Como se cargan las credenciales (orden de prioridad)

Los campos del formulario Xero son **opcionales**. Si el operador
los deja vacios, el sistema usa automaticamente los valores del
`.env`:

```
1. connection->settings[key]     (si el operador lo lleno)
2. env('XERO_*')                 (fallback automatico)
```

### Inyeccion automatica en Create

[Create.php`app/Http/Livewire/Admin/Connection/Create.php` ejecuta
`injectXeroDefaultsFromEnv()` justo despues de validar el formulario
y antes de persistir. Si algun campo de Xero esta vacio o es un
placeholder (`PEGAR_*`), se reemplaza por el valor del `.env`.

### Inyeccion con preservacion en Update

[Update.php`app/Http/Livewire/Admin/Connection/Update.php` tiene la
misma logica pero ademas protege los campos sensibles:

- `client_secret` y `webhook_key`: si el operador edita la Connection
  sin cambiar estos campos, el valor previo en la BD se preserva.
  Asi no se borra accidentalmente el secret al actualizar otros datos.
- `client_id`, `redirect_uri`, `scope`: se sobrescriben con el `.env`
  si estan vacios.

### Recomendacion para el operador

| Caso de uso | Que hacer en el formulario |
|---|---|
| **App unica de Xero para todos los clientes** | Dejar todo vacio. Solo completar `name`, `organization_id`, `application = xero` |
| **App propia de Xero por cliente** | Pegar `client_id`, `client_secret` y opcionalmente `webhook_key` en cada Connection |
| **Migrar de app unica a app propia** | Pegar las nuevas credenciales; el resto del `.env` sigue aplicando |


---

## UI del modulo Conexiones (modo "app unica")

Como la app de Xero es la misma para todas las organizaciones
DocuCenter, los formularios `Create` y `Update` solo muestran:

- **Banner informativo**: explica que las credenciales vienen del `.env`
- **URL de Callback** (readonly): referencia visual para que el
  operador verifique que coincide con la registrada en
  developer.xero.com
- **Webhook Signing Key** (editable): unico campo que el operador
  puede necesitar ingresar manualmente porque Xero lo entrega una
  sola vez al crear el webhook

Los demas campos (`client_id`, `client_secret`, `redirect_uri`,
`scope`) se inyectan automaticamente desde el `.env` via el metodo
`injectXeroDefaultsFromEnv()` y **no aparecen en la UI** para
evitar confusion.

### Cuando se agregaria el resto de campos a la UI

Si en el futuro se necesita que una organizacion especifica tenga
su propia app de Xero (caso multi-app), el patron a seguir es
agregar un checkbox "Usar credenciales personalizadas" que muestre
los 5 campos de forma condicional, manteniendo la UI limpia para
el caso comun (app unica).


---

## URLs visibles para el operador

Los formularios `Create` y `Update` muestran las dos URLs que el
operador debe registrar en https://developer.xero.com/myapps:

| URL | Donde se usa | Endpoint en DocuCenter |
|---|---|---|
| Redirect URI | OAuth flow (boton "Autorizar con Xero") | `{APP_URL}/xero/callback` |
| Webhook URL | Recepcion de eventos de Xero | `{APP_URL}/api/xero/webhook` |

Ambas se construyen con `url('/xero/callback')` y `url('/api/xero/webhook')`
en el Blade, por lo que se actualizan automaticamente si cambia
`APP_URL` del `.env`.

Cada URL tiene un boton de "copiar al portapapeles" via
`navigator.clipboard.writeText()` para evitar errores de tipeo.

## Validacion del formato del Webhook Signing Key

El campo `settings.webhook_key` en ambos Livewire valida con regex:

```php
'settings.webhook_key' => ['nullable', 'string', 'regex:/^[0-9a-f]{64}$/']
```

Esto fuerza el formato exacto que entrega Xero: 64 caracteres
hexadecimales en minusculas. Si el operador pega un valor invalido,
recibe un mensaje de error claro antes de guardar.

