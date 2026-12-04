# 01 - Arquitectura General

> Cómo está construido DocuCenter: el modelo multi-tenant, la gestión de
> conexiones, el sistema de colas, el despliegue y la seguridad.

---

## 1. Vista de capas

```
┌──────────────────────────────────────────────────────────────┐
│  CAPA DE PRESENTACIÓN                                        │
│  Livewire (277 componentes) · Blade · Vite                   │
├──────────────────────────────────────────────────────────────┤
│  CAPA HTTP                                                    │
│  30 Controllers · 62 FormRequests · 15 Middleware            │
├──────────────────────────────────────────────────────────────┤
│  CAPA DE NEGOCIO                                              │
│  75 Services · 18 Contracts · 16 Traits · 14 Utils           │
│  12 Helpers · 11 Rules · 101 Jobs                            │
├──────────────────────────────────────────────────────────────┤
│  CAPA DE DATOS                                                │
│  125 Models Eloquent · 3 Global Scopes · 51 Stubs SQL        │
├──────────────────────────────────────────────────────────────┤
│  INFRAESTRUCTURA                                             │
│  MariaDB (principal + tenants) · Redis (cache/colas)         │
│  nginx + PHP-FPM (prod) · Docker + Supervisor (dev)          │
└──────────────────────────────────────────────────────────────┘
```

---

## 2. El modelo multi-tenant: una BD por organización

DocuCenter **no** usa multi-tenancy por columna `organization_id` en tablas
compartidas (salvo para configuración). Usa **schema-per-tenant**: cada
organización tiene su **propia base de datos física** en la misma instancia de
MariaDB.

### 2.1 Distribución de datos

```
┌───────────────────────────────────────────────────────────────┐
│  BD PRINCIPAL — conexión `mysql`                             │
│                                                               │
│  Identidad y tenancy    organizations · users                 │
│                         organizations_user · roles             │
│                         databases · database_users            │
│                                                               │
│  Configuración PAC      pac_connections                       │
│                                                               │
│  Transversal             transactions · archives               │
│                         webhook_subscriptions · webhook_logs  │
│                         pac_emission_errors                   │
│                         validation_failure_logs               │
│                         chatbot_configurations · chatbot_reports│
│                         document_classifications              │
│                         document_ai_training_documents         │
│                         zoho_account_maps                     │
│                         google_drive_uploads                  │
│                                                               │
│  Config por org         configuration_email_organizations     │
│                         configuration_invupos_organizations  │
│                         configuration_sql_server_organizations│
│                         quickbooks_configurations             │
│                         lightspeed_configurations             │
│                         aloha_api_settings · import_*_settings│
│                                                               │
│  Catálogos fiscales     provinces · districts · corregimientos│
│                         contributortypes · receivertypes      │
│                         type_operations · nature_operations    │
│                         payment_times · type_payment_methods   │
│                         objectretentions · exchangerates      │
│                         type_documents · dom_series           │
└───────────────────────┬───────────────────────────────────────┘
                        │
                        │  DB::connection()->useDatabase($org->database)
                        │  trait CustomConnection
                        ▼
┌───────────────────────────────────────────────────────────────┐
│  BD TENANT — una por organización (ej: 9_734_1672_56)         │
│                                                               │
│  Facturación electrónica  fe_header · fe_detail · fe_payment  │
│                                                               │
│  Clientes y proveedores   Customers_Exp / Customers_Imp       │
│                           Vendors_Exp / Vendors_Imp           │
│                           customer_note                       │
│                                                               │
│  Ventas                   Sales_Header_Imp · Sales_Detail_Imp │
│                           SalesOrder_Header_Exp/Imp           │
│                           SalesOrder_Detail_Exp/Imp           │
│                           SalesInvoice_Header_Exp/Detail_Exp  │
│                                                               │
│  Compras                  Purchase_Header_Exp/Imp              │
│                           Purchase_Detail_Exp/Imp              │
│                           PurOrdr_Header_Exp/Detail_Exp        │
│                                                               │
│  Contabilidad             GJE_Header_Exp/Imp · GJE_Detail_Exp/Imp │
│                           Chart_Exp (plan de cuentas)          │
│                                                               │
│  Tesorería                Vendor_Payment_Header_Exp/Imp        │
│                           Vendor_Payment_Detail_Exp/Imp        │
│                           Customer_Receipt_Header_Exp/Imp      │
│                           Customer_Receipt_Detail_Exp/Imp      │
│                           Customer_Credit_Memo_Header_Imp     │
│                                                               │
│  Inventario               Products_Exp/Imp · InventoryAdjust_Imp│
│  RRHH                     Jobs_Exp/Imp · Job_Cost_Codes_Exp    │
└───────────────────────────────────────────────────────────────┘
```

### 2.2 El trait `CustomConnection` — el núcleo

`app/Traits/CustomConnection.php` es **el único** mecanismo sancionado para
cambiar de base de datos.

| Método | Propósito |
|--------|-----------|
| `setCustomConnection(int $userId = null)` | Cambia a la BD del tenant del usuario/organización |
| `setCustomConnectionWithoutUser(string $connection = null, int $userId = null)` | Cambia a una BD concreta y sincroniza la caché del usuario |
| `setDefaultConnection()` | Vuelve a la BD principal |
| `establishCustomConnection()` | Verifica si ya está en una BD no-default |
| `customDisconnect(int $userId = null)` | Cierra la conexión personalizada |
| `getUserAuthId(): int` | Resuelve el id de usuario autenticado |

**Implementación:** `DB::connection()->useDatabase($org->database)`.

> ⚠️ **El error clásico:** olvidar `setDefaultConnection()` en el `finally`.
> La conexión sucia se propaga a la siguiente petición y la organización
> equivocada lee datos ajenos.

### 2.3 El trait `CatalogConnection`

`app/Traits/CatalogConnection.php` abre un **segundo PDO** a la BD principal
(conexión `'catalog'`). Esto permite leer catálogos fiscales **sin ensuciar** la
conexión global del tenant.

> 🔑 **Detalle crítico:** sobrescribe el **método** `getConnectionName()`, no la
> propiedad `$connection`. Asignar la propiedad genera error fatal en PHP 8.

### 2.4 Caché de usuario-organización

El modelo `User` mantiene en Redis la organización activa y su conexión:

| Clave de caché | Propósito |
|----------------|-----------|
| `configuration_org_{primaryKey}_{userId}` | Id de la organización activa |
| `org_db_connection_{primaryKey}_{userId}` | Nombre de la BD activa |

| Método | Propósito |
|--------|-----------|
| `putORG($orgId)` | Guardar la organización activa |
| `getORG()` | Obtener la organización activa |
| `putConnectionUpdate($database)` | Guardar la conexión activa |
| `getCustomConnection()` | Obtener la conexión actual |
| `setConnectionAccToOrg()` | Cambiar de conexión según la organización |

### 2.5 Manejo de BD tenant eliminada

Cuando un cliente cancela, se elimina su base de datos. MariaDB responde con
error **1049** (*Unknown database*), y eso rompe las peticiones de forma opaca.

| Pieza | Ubicación | Papel |
|-------|-----------|-------|
| `TenantConnectionService` | `app/Services/TenantConnectionService.php` | Detecta el 1049, marca "desconectada" en caché y evita reintentos |
| `MissingTenantDatabaseException` | `app/Exceptions/` | Excepción tipada |
| `EnsureTenantDatabaseExists` | `app/Http/Middleware/` | Middleware `check.tenant.database` |

```
BD eliminada → error MySQL 1049
  → TenantConnectionService::handleMissingDatabase()
  → caché: tenant_db_disconnected_{db} = true
  → isMissingDatabaseException() recorre la cadena de causas (profundidad 5)
  → middleware redirige / marca la org como desconectada
```

---

## 3. Global Scopes: aislamiento en la BD principal

Los modelos de configuración (que viven en la BD principal) se aíslan por
`organization_id` mediante scopes automáticos.

| Scope | Archivo | Filtra por |
|-------|---------|-----------|
| `OrganizationIdFilterScope` | `app/Models/Scopes/` | `organization_id` |
| `UserFilterScope` | `app/Models/Scopes/` | `id` del modelo |
| `UserIdFilterScope` | `app/Models/Scopes/` | `user_id` |

**Regla clave:** el filtro `whereIn('organization_id', ...)` se aplica
**solo si el usuario NO tiene el permiso `fullAccess`**. Los superusuarios
(administradores de Weirdo) ven todas las organizaciones.

---

## 4. Sistema de colas

### 4.1 Topología

```
Laravel Queue (Redis)
   │
   ├── 56 workers en Supervisor (28 colas × 2 procesos)
   ├── 4 workers dedicados a webhooks (cola `webhooks`, timeout 120s)
   ├── 4 workers dedicados a notificaciones (cola `notifications`)
   ├── 2 workers email_extraction
   └── 2 workers docuclickai (+ poll)
```

Configuración: `docker/supervisor/laravel-worker.conf` y archivos por cola en
`docker/supervisor/`.

### 4.2 Colas por prioridad

| Prioridad | Colas | Uso |
|-----------|-------|-----|
| **100 (alta)** | `sales`, `fe_verification`, `pac_processing`, `high` | Emisión de facturas, verificación de CUFE, importación de XML |
| **150 (media)** | `intuit`, `zoho`, `sql_server`, `panama`, `cloudbeds`, `lightspeed`, `booqable` | Sincronizaciones con terceros |
| **200 (baja)** | `maintenance`, `reports`, `tokens`, `emails_backup`, `email_extraction` | Limpieza, reportes, tokens, respaldos |
| **Aisladas** | `webhooks`, `notifications`, `docuclickai` | Workers con timeout y recursos propios |

> 🔑 **Throughput del sistema:** 400–500 jobs por hora.

### 4.3 Catálogo completo de colas

| Cola | Cola | Cola | Cola |
|------|------|------|------|
| `default` | `sales` | `booqable` | `maintenance` |
| `zoho` | `sql_server` | `pac_processing` | `intuit` |
| `panama` | `issue_mass_invoices` | `lightspeed` | `email_extraction` |
| `cloudbeds` | `zip_import` | `xero` | `update_fiscal` |
| `tokens` | `sync_company` | `reports` | `plusmovil` |
| `pac_integrations` | `fe_verification` | `ezee` | `emails_backup` |
| `create_sale_maxgym` | `create_sale_kart` | `aloha` | `alanube_dom` |
| `webhooks` | `notifications` | `docuclickai` | `high` |

### 4.4 Patrón de estados granulares

Los jobs complejos exponen estados numerados para que el panel pueda mostrar el
avance:

```php
// app/Jobs/Intuit/UpdateIntuitOrdersJob.php
const STATE_INIT         = 1;
const STATE_PROCESSING   = 2;
const STATE_PAYMENT_SYNC = 3;
const STATE_FINALIZING   = 4;
const STATE_COMPLETED    = 5;
```

El mismo patrón aparece en `CreateInvoiceAlanubeJob`
(`INIT → VALIDATING → PROCESSING → FINALIZING → COMPLETED`) y en
`CreateIntuitBillsJob` (`INIT → PROCESSING → VENDOR_VALIDATION → ITEMS_VALIDATION
→ BILL_CREATION → COMPLETED`).

### 4.5 Reintentos

```php
// Patrón de backoff exponencial en jobs de Intuit
public $tries = 8;
public $backoff = [30, 60, 120, 240, 480, 600, 900];
```

`app/Services/Http/SafeHttpClient.php` implementa **5 reintentos** con backoff
exponencial + jitter (2–60 s) y respeta la cabecera `Retry-After` en respuestas
429.

---

## 5. Autenticación y seguridad

### 5.1 Flujo API

```
POST /api/v1/auth/login
  → V1\AuthController@login
  → verificación de credenciales
  → LicenseVerificationService@verifyLicense()   (licencia por RUC + punto de venta)
  → crea Personalaccesstoken (Sanctum) con organization_id + point_sale
  → expiración ligada a la licencia
```

| Pieza | Ubicación | Rol |
|-------|-----------|-----|
| `Personalaccesstoken` | `app/Models/` | Token Sanctum extendido con organización |
| `SystemToken` | `app/Models/` | Tokens del sistema (OAuth, API keys) |
| `LoginSecurity` | `app/Models/` | Configuración 2FA por usuario |

### 5.2 Flujo web (panel)

```
Auth::routes() → LoginController
  → middleware 2fa (LoginSecurityMiddleware, Google2FA)
  → middleware dynamicAcl (paquete DynamicAcl)
  → check.active.organization
  → check.tenant.database
```

| Modelo | Rol |
|--------|-----|
| `Role extends DynamicAclRole` | Roles dinámicos |
| `User` | 443 líneas — organizaciones, roles, preferencias, 2FA |

### 5.3 Middleware registrados

| Alias | Clase | Propósito |
|-------|-------|-----------|
| `auth` | `Authenticate` | Autenticación estándar |
| `auth.basic` | `AuthenticateWithBasicAuth` | HTTP Basic |
| `auth.session` | `AuthenticateSession` | Validación de sesión |
| `2fa` | `LoginSecurityMiddleware` | Verificación de segundo factor |
| `check.active.organization` | `CheckActiveOrganization` | Redirige si no hay org activa |
| `check.activate.organization` | `VerifyAndActivateOrganization` | **Conmuta a la BD del tenant** |
| `check.tenant.database` | `EnsureTenantDatabaseExists` | Maneja BD eliminada (1049) |
| `can` | `Authorize` | Policies |
| `signed` | `ValidateSignature` | URLs firmadas (descargas) |
| `throttle` | `ThrottleRequests` | Rate limiting |
| `verified` | `EnsureEmailIsVerified` | Email verificado |
| `password.confirm` | `RequirePassword` | Confirmación de contraseña |
| `cache.headers` | `SetCacheHeaders` | Cabeceras de caché |
| `guest` | `RedirectIfAuthenticated` | Redirige si ya está autenticado |

### 5.4 Feature flags por organización

El trait `OrganizationAccessControl` controla el acceso a rutas de
configuración según las características habilitadas en cada organización:

| Feature | Habilita |
|---------|----------|
| `feature_fe` | Facturación electrónica |
| `feature_invupos` | Módulo InvuPOS |
| `feature_sage50` | Módulo Sage 50 |
| `feature_sql_server` | Módulo SQL Server |
| `feature_fikable` | Módulo Fikable |
| `feature_cloudbeds` | Módulo Cloudbeds |

```php
// app/Models/Organization.php
$org->hasFeature('fe');           // bool
$org->enableFeature('invupos');   // void
$org->disableFeature('sage50');   // void
```

### 5.5 Rate limiting

`RouteServiceProvider::configureRateLimiting()` define **60 peticiones por
minuto** por usuario en la API.

---

## 6. Despliegue

### 6.1 Dos topologías distintas

| | Desarrollo | Producción |
|---|-----------|-------------|
| **Runtime** | Docker (Sail) | nginx + PHP-FPM **sin Docker** |
| **Config** | `docker-compose.yml` | `deploy/nginx/` + `.env` |
| **Script** | `docker compose up -d` | `scripts/install-nginx-production.sh` |

> ⚠️ `docker-compose.yml` es **solo para desarrollo**. En producción el
> sistema corre con nginx y PHP-FPM nativos.

### 6.2 Servicios de docker-compose.yml

| Servicio | Imagen | Puerto | Rol |
|----------|--------|--------|-----|
| `laravel.test` | `sail-8.3/app` (build `./docker/Dockerfile`) | `${APP_PORT:-80}:80` | PHP-FPM + Laravel + supervisord |
| `mariadb` | `mariadb:10` | `${DB_PORT:-3306}` | BD principal **y todas las tenants** |
| `redis` | `redis:alpine` | `${FORWARD_REDIS_PORT:-6379}` | Cache, colas, sesiones |
| `phpmyadmin` | `phpmyadmin` | `8086:80` | Administración de BD |
| `meilisearch` | `getmeili/meilisearch:latest` | `7700` | Búsqueda |
| `mailhog` | `mailhog/mailhog` | `1025` / `8025` | Testing de emails |
| `selenium` | `selenium/standalone-chrome` | — | Tests E2E |

### 6.3 Estructura de `docker/`

| Archivo | Rol |
|---------|-----|
| `Dockerfile` | Imagen PHP 8.x con extensiones |
| `entrypoint.sh`, `start-container` | Arranque |
| `init.sql` | Inicialización de BD |
| `php.ini`, `policy.xml` | Configuración PHP / ImageMagick |
| `supervisord.conf` | Supervisor raíz |
| `supervisor/laravel-worker.conf` | 28 colas × 2 procesos = 56 workers |
| `supervisor/docucenter-webhook-worker.conf` | Cola `webhooks` aislada |
| `supervisor/docucenter-notifications-worker.conf` | Cola `notifications` |
| `supervisor/docucenter-emails-worker.conf` | Cola `email_extraction` |
| `supervisor/docucenter-docuclickai-worker.conf` | Cola `docuclickai` |
| `supervisor/docucenter-docuclickai-poll.conf` | Polling de DocuClickAI |
| `supervisor/install-workers.sh` | Instalación de supervisord |

### 6.4 Scripts de operación (`scripts/`)

| Script | Función |
|--------|---------|
| `install-nginx-production.sh` | Instala nginx 1.30.x + PHP-FPM; hardening; mueve vhosts a `sites-disabled/` |
| `diagnose-nginx-502.sh` | Diagnóstico de 502 por capas (servicios, socket FPM, pool, vhosts, FastCGI, Redis, MariaDB, logs) |
| `setup-production-cron.sh` | Crea `/etc/cron.d/docucenter` con `schedule:run` como `www-data` |
| `setup-testing-db.sh` | Prepara la BD de pruebas |
| `setup-testing-multitenant-tables.sh` | Crea las tablas multi-tenant de pruebas |
| `find_missing_db_orgs.php` | Detecta organizaciones sin base de datos |
| `find_test_org.php`, `inspect_org_195.php` | Utilidades de inspección |
| `diagnose_tenders_migration.php` | Diagnóstico de migración de tenders |
| `test_ensure_customer.php`, `test_qb_duplicate_fix.php`, `test_tenders_json_import.php` | Pruebas puntuales |

### 6.5 Cron del scheduler

`app/Console/Kernel.php` define ~35 tareas. Se ejecutan vía
`php artisan schedule:run` cada minuto (`/etc/cron.d/docucenter`).

**Mantenimiento:**

| Comando | Cron |
|---------|------|
| `word:clear-log` | Domingo 07:00 |
| `maintenance:clean-transactions --days=90` | Domingo 03:00 |
| `maintenance:clean-archives --days=90` | Domingo 04:00 |
| `maintenance:clean-notifications --days=30` | Domingo 02:00 |
| `queue:prune-batches` | Diario |

**Tokens y credenciales:**

| Comando | Cron |
|---------|------|
| `word:create-access-token` | Cada 30 min |
| `word:create-access-token-apc` | Cada 30 min |
| `word:create-access-token-serie-r` | Cada 30 min |
| `digifact:refresh-token` | 07:00 diario |
| `cloudbeds:auth --refresh-all` | Cada 2 h |

**Configuración por organización:**

| Comando | Cron |
|---------|------|
| `word:extract-organization-configuration-emails` | Cada 10 min |
| `word:extract-organization-configuration-pac` | 05:00 diario |

**Integraciones:**

| Comando | Cron |
|---------|------|
| `word:update-invu-pos-module` | Cada 30 min |
| `word:update-sql-server-module` | 06:00 diario |
| `aloha:import-tenders` | 05:30 diario |
| `word:update-lightspeed-serie-r` | Cada 2 h |
| `word:update-lightspeed-module` | `0 */5 * * *` |
| `word:update-plusmovil-module` | 03:00 diario |
| `cloudbeds:download-invoices --days=0` | 03:30 diario |
| `cloudbeds:upload-sales-zoho` | 04:30 diario |
| `word:update-intuit-orders` | 02:00 diario |
| `company:sync --all` | 08:30 diario (`onOneServer`) |

**FE, emails y reportes:**

| Comando | Cron |
|---------|------|
| `fe:verify-or-issue-faith-from-issuance` | Cada 5 min |
| `emails:backup-to-drive --all --queue` | Domingo 07:00 |
| `emails:delete-no-backup --all` | Domingo 03:00 |
| `reports:send-daily` | 05:00 (solo orgs con `send_daily_report`) |
| `docuclickai:dispatch-pending` | 00:00 |
| `docuclickai:halt-running` | 06:30 |

> ⚠️ `word:type-payment-lightspeed` (01:00) está **deshabilitado por
> credenciales inválidas**.

---

## 7. Estructura de directorios

```
app/
├── Casts/              # 2 casts (WithOrganization, AccordingToConfigurationAddEmail)
├── Console/            # 172 archivos: Kernel + 171 comandos
├── Contracts/          # 18 interfaces de servicios
├── CRUD/               # 33 componentes CRUD reutilizables
├── Events/             # 6 eventos (5 en Facturacion/, 1 en Fikable/)
├── Exceptions/         # 4 excepciones propias
├── Exports/            # 1 export Excel
├── Facades/            # 4 facades (Organization, ImportData, Helper, Base)
├── Helpers/            # 12 helpers de dominio
├── Http/
│   ├── Controllers/    # 30 controladores
│   ├── Livewire/       # 277 componentes del panel
│   ├── Middleware/     # 15 middleware
│   └── Requests/       # 62 form requests
├── Imports/            # 9 imports de Maatwebsite Excel
├── Jobs/               # 101 jobs en 15 grupos
├── Listeners/          # 5 listeners
├── Mail/               # 1 mailable
├── Models/             # 125 modelos + 3 scopes + 51 stubs SQL
├── Notifications/      # 6 notificaciones
├── Providers/          # 7 service providers
├── Rules/              # 11 reglas de validación propias
├── Services/           # 75 servicios en 7 subdirectorios
├── Support/            # helper.php global + BooqablePropertyMap
├── Traits/             # 16 traits transversales
├── Transformers/       # 6 transformadores Fractal
├── Utils/              # 14 utils (+ 9 DTOs HKA)
└── View/               # View composers y componentes
```

---

## 8. Registro automático de servicios

`app/Utils/RegisterService.php` escanea `app/Contracts` y `app/Services` con
**reflection** y vincula automáticamente cada interfaz con su implementación.

**Consecuencia práctica:** para agregar un servicio nuevo basta con crear la
interfaz en `app/Contracts/` y la implementación en `app/Services/`. No hay
registro manual en un service provider.

---

## 9. Proveedores PAC

| PAC | País | Servicio | Documentos |
|-----|------|----------|------------|
| TheFactory HKA | Panamá | `HKAService` + `FEXmlService` | 01–09 (fichas DGI) |
| Alanube | Panamá | `AlanubeService` | Facturas, notas de crédito/débito, exportación |
| Alanube DOM | Rep. Dominicana | `AlanubeDomService` | 31–47 (e-NCF DGII) |
| Digifact | Panamá | `DigifactService` + `DigifactXmlBuilder` | 01–09 (formato NUC) |

| Modelo | Tabla | Rol |
|--------|-------|-----|
| `Pacconnection` | `pac_connections` | Endpoint, token, `branch_code`, `billing_point` por organización |
| `PacEmissionError` | `pac_emission_errors` | Log con request/response completos + `http_status` |
| `DomSerie` | `dom_series` | Series DGII e-NCF por tipo y organización |
| `Emissionaci` | — | Tracking de emisiones ACI |

---

> Siguiente: [02 - Modelo de Datos](02-modelos-datos.md)
