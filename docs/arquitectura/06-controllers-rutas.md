# 06 - Controladores y Rutas

> Los **30 controladores HTTP**, las **75 rutas de API** y las **144 rutas web**
> del panel administrativo.

---

## 📑 Índice

1. [Estructura de las rutas](#1-estructura-de-las-rutas)
2. [Rutas de API](#2-rutas-de-api)
3. [Rutas web](#3-rutas-web)
4. [Los controladores](#4-los-controladores)
5. [Middleware y rate limiting](#5-middleware-y-rate-limiting)

---

## 1. Estructura de las rutas

DocuCenter separa el sistema en **dos superficies HTTP** con propósitos
distintos:

| Archivo | Prefijo | Consumidor | Autenticación |
|---------|---------|-----------|---------------|
| `routes/api.php` | `/api` | Integraciones y sistemas externos | Sanctum (tokens) |
| `routes/web.php` | — | Panel administrativo (navegador) | Sesión + 2FA + ACL |

> 🔑 **Regla:** si el consumidor es una **máquina** (ERP, POS, e-commerce), la
> ruta va en `api.php` con `auth:sanctum`. Si es una **persona**, va en
> `web.php` con el grupo de middleware del panel.

---

## 2. Rutas de API

### 2.1 Grupos y prefijos

```
routes/api.php
│
├── /api/acicloud/*          (41 rutas)  auth:sanctum + check.activate.organization
├── /api/v1/fe/*             (17 rutas)  auth:sanctum + check.activate.organization
├── /api/v1/organizations/*   (3 rutas)  auth:sanctum
├── /api/v1/auth/*            (3 rutas)  mixto
├── /api/v1/locations/*       (4 rutas)  sin auth
├── /api/v1/apconecta/*       (1 ruta)   auth:sanctum
├── /api/pac-errors/{id}      (1 ruta)   closure con auth()->user()
├── /api/xero/webhook         (1 ruta)   HMAC-SHA256 interno
├── /api/webhook/chatbot/…    (1 ruta)   token en la URL (hash_equals)
├── /api/webhook/document-classification  (1 ruta)  correlación por job_id UUID
└── /api/user                 (1 ruta)   auth:sanctum
```

### 2.2 Sage ACI Cloud — 41 rutas

Prefijo `/api/acicloud`. Middleware `auth:sanctum` +
`check.activate.organization`.

| Dominio | Rutas |
|---------|-------|
| Clientes | `/customers`, `/customer`, `/customers_imp`, `/customer_imp/{identifier}`, `/customer_imp/{id}` |
| Proveedores | `/vendors`, `/vendor`, `/vendors_imp` |
| Productos | `/products`, `/product`, `/products_imp`, `/product_imp/{identifier}`, `/product_imp/{id}` |
| Ventas | `/sales`, `/sales_imp`, `/sales_imp/{identifier}`, `/sales_order`, `/sales_order_status/{salesOrderNumber}`, `/invoices` |
| Compras | `/purchase`, `/purchases`, `/purchases_imp`, `/purchase_order` |
| Contabilidad | `/general_journal_entry`, `/general_journal_entries`, `/general_journal_entry_imp` |
| Inventario | `/inventory_adjustment_imp`, `/inventory_adjust` |
| Tesorería | `/customer_receipt_imp`, `/customer_receipt`, `/customer_receipts_imp`, `/customer_receipts`, `/customer_credit_memo`, `/customer_credit_memo_imp`, `/vendor_payment`, `/vendor_payment_imp` |
| Planilla | `/jobs`, `/job`, `/jobs_imp` |
| Zoho | `/create_sale_order_zoho`, `/create_purchase_zoho` |

> 📖 Detalle de cada endpoint en
> [api/sage-acicloud/](../api/sage-acicloud/index.md).

### 2.3 Facturación electrónica V1 — 17 rutas

Prefijo `/api/v1/fe`. Middleware `auth:sanctum` +
`check.activate.organization`.

| Método | Ruta | Propósito |
|--------|------|-----------|
| GET | `/check_ruc/{ruc}` | Valida un RUC y devuelve el tipo de contribuyente |
| POST | `/emit_json_object` | **Emite una factura electrónica** (la ruta principal) |
| POST | `/import_xml` | Importa facturas desde XML/PDF (multipart, máx. 32 MB) |
| GET | `/valida_adquiriente` | Valida el adquirente de una factura |
| GET | `/emission_fe` | Datos de una emisión |
| GET | `/download_base64_document/{id}` | Descarga el XML/PDF en base64 |
| POST | `/create_sale_kart21` | Crea venta desde Kart21 |
| POST | `/create_sale_maxgym` | Crea venta desde MaxGym |
| POST | `/create_sale_shopify` | Crea venta desde Shopify |
| POST | `/create_sale_lightspeed` | Crea venta desde Lightspeed |
| POST | `/create_sale_acicloud` | Crea venta desde ACI Cloud |
| POST | `/create_sale_acicloud_without_issuing` | Crea venta **sin** emitir la FE |
| POST | `/create_sale_acicloud_with_emission` | Crea venta y emite la FE |
| POST | `/create_sale_quickbooks` | Crea venta desde QuickBooks |
| POST | `/create_credit_note_quickbooks` | Crea nota de crédito desde QuickBooks |
| POST | `/validate_quickbooks_contact` | Valida un contacto de QuickBooks |
| POST | `/create_sale_meypar` | Crea venta desde Meypar |
| POST | `/create_sale_meypar_with_emission` | Crea venta Meypar y emite la FE |

> 📖 Detalle en [api/fe/](../api/fe/index.md).

### 2.4 Organizaciones, auth y ubicaciones

| Método | Ruta | Middleware | Propósito |
|--------|------|-----------|-----------|
| GET | `/api/v1/organizations/{ruc}` | `auth:sanctum` | Información de la organización por RUC |
| POST | `/api/v1/auth/login` | — | Autenticación; devuelve token Sanctum |
| POST | `/api/v1/auth/refresh_token` | `auth:sanctum` | Renueva el token |
| POST | `/api/v1/auth/meypar-login` | — | Login dedicado de Meypar |
| GET | `/api/v1/locations/provincies` | — | Lista de provincias |
| GET | `/api/v1/locations/provincies/{codec}` | — | Detalle de una provincia |
| GET | `/api/v1/locations/` | — | Listado de ubicaciones |
| GET | `/api/v1/locations/distritos/{codec}` | — | Distritos de una provincia |
| GET | `/api/v1/locations/corregimientos/{codec}` | — | Corregimientos de un distrito |

### 2.5 Webhooks entrantes

| Ruta | Autenticación | Mecanismo |
|------|---------------|-----------|
| `/api/xero/webhook` | HMAC-SHA256 interno | Verificación de la firma del header |
| `/api/webhook/chatbot/{config}/{token}` | Token en la URL | `hash_equals` (timing-safe) |
| `/api/webhook/document-classification` | Correlación por `job_id` UUID | Payload con `{ event, job_id, suffix, customer, data }` |

> 🔑 **El webhook de clasificación fuerza la BD principal** con `try/finally`,
> porque la tabla `document_classifications` es global, no del tenant.

---

## 3. Rutas web

144 rutas en `routes/web.php`. El panel es **Livewire**, no controladores CRUD.

### 3.1 Bloques principales

| Bloque | Prefijo | Contenido |
|--------|---------|-----------|
| Raíz y auth | `/`, `/logout`, `/setLang` | `HomeController`, `Auth\LoginController` |
| Descargas por PAC | `/edocs/*`, `/alanube/*`, `/hka/*`, `/docucenter/*`, `/digifact/*` | 13 rutas de descarga de documentos |
| Panel admin | `/admin/*` | ~30 subgrupos |
| OAuth callbacks | `/oauth2_callback/{id?}`, `/authorize_access_code/{id}`, `/lightspeed/*`, `/xero/*`, `/cloudbeds/*` | 9 rutas |
| Configuración | `/setting/*` | Perfil, extracción, cuentas, 2FA |
| Descargas firmadas | `/database/export/download/{filename}` | Middleware `signed` |
| Preview de training | `/training-documents/{document}/preview` | Middleware `auth` + `2fa` |

### 3.2 Subgrupos del panel admin

| Subgrupo | Subgrupos | Subgrupo | Subgrupo |
|-----------|-----------|----------|----------|
| `e_invoice` | `e_invoice_dom` | `fe_sage50` (3) | `fe_ezee` (4) |
| `issuedinvoices` | `receivedinvoices` | `receivedtaxinvoices` | `sage50` (~25) |
| `sqlserver` (5) | `dom_series` (3) | `zoho_account_maps` | `personalaccess` |
| `users` (3) | `role` (3) | `admins` (3) | `connections` (3) |
| `authorized_certification_providers` (3) | `webhook_subscriptions` (3) | `databases` (2) | `tables` (3) |
| `db_users` (2) | `reports` (10) | `system/job_monitor` | `panama_forms` (2) |
| `notifications` | `process_management` | `transactions` | `companies_management` |
| `organization_plans` | `sql_server_management` | `document_ai_training` | `chatbot_config` |
| `copy_import_settings` | | | |

### 3.3 Middleware del panel

```
2fa  →  dynamicAcl  →  check.active.organization  →  check.tenant.database
```

| Middleware | Función |
|------------|---------|
| `2fa` | Verificación del segundo factor |
| `dynamicAcl` | Permisos por rol (paquete DynamicAcl) |
| `check.active.organization` | Redirige si no hay organización activa |
| `check.tenant.database` | Maneja la BD del tenant eliminada (MySQL 1049) |

---

## 4. Los controladores

### 4.1 Controladores raíz

| Controlador | Responsabilidad |
|-------------|-----------------|
| `Controller` | Base; traits `AuthorizesRequests`, `DispatchesJobs`, `ValidatesRequests` |
| `HomeController` | Página inicial; redirige a `WEB_DOCUCENTER` |
| `AuthorizationController` | Control de acceso |
| `DatabaseExportController` | Exportación/importación de bases; incluye `cleanup()` horaria |
| `UploadImageController` | Subida de imágenes |
| `TrainingDocumentController` | Preview de documentos de entrenamiento (`/training-documents/{document}/preview`) |

### 4.2 Controladores de autenticación

| Controlador | Ruta web | Propósito |
|-------------|----------|-----------|
| `Auth\LoginController` | `/login`, `/logout` | Login del panel con 2FA |
| `Auth\RegisterController`, `ForgotPasswordController`, `ResetPasswordController`, `ConfirmPasswordController`, `VerificationController` | `/register`, `/password/*`, `/email/verify` | Gestión de cuentas y contraseñas |
| `LightspeedAuthController` | `/lightspeed/*` | OAuth de Lightspeed Retail |
| `CloudbedsAuthController` | `/cloudbeds/*` | OAuth de Cloudbeds |
| `XeroAuthController` | `/xero/*` | OAuth de Xero |

### 4.3 Controladores V1 (API REST)

| Controlador | Prefijo | Endpoints |
|-------------|---------|-----------|
| `V1\AuthController` | `/api/v1/auth` | `login`, `refresh_token`, `meypar-login` |
| `V1\OrganizationController` | `/api/v1/organizations` | `info` por RUC |
| `V1\FeController` | `/api/v1/fe` | Emisión, importación, check RUC, ventas por integrador |
| `V1\ProvinceController` | `/api/v1/locations` | Provincias, distritos, corregimientos |
| `V1\ApconectaController` | `/api/v1/apconecta` | Crea estimados en Zoho desde Apconecta |

### 4.4 Controladores de PAC

| Controlador | Propósito |
|------------|-----------|
| `AlanubeController` | Descarga de documentos desde Alanube (`InvoiceNote.signedXml`) |
| `HKAController` | Descarga XML/PDF vía SOAP (`DescargaXML`, `DescargaPDF`); usa el archivo local primero |
| `DigifactController` | Descarga desde Digifact (`InvoiceNote` → `Archive` → API `GetDocument`) |
| `EdocsController` | `/api/V2/getCafe/{id}`, `/api/V2/feConsFE/{cufe}` |
| `DocucenterController` | PDF propio con TCPDF |

> 🔑 **Estrategia multinivel:** cada PAC tiene su propio controlador de
> descarga, pero todos siguen la misma secuencia: intentar el archivo local
> (`Archive`), luego el PAC, y finalmente generar el PDF propio.

### 4.5 Controladores por integración

| Controlador | Ubicación | Propósito |
|------------|-----------|-----------|
| `Sage\ACIcloudController` | `app/Http/Controllers/Sage/` | 41 endpoints de ACI Cloud |
| `Sage50\PurchaseSeatController` | `app/Http/Controllers/Sage50/` | Subida de asientos de compra (Excel o PDF vía Document AI); máx. 20 archivos / 12 MB |
| `Api\XeroWebhookController` | `app/Http/Controllers/Api/` | Webhook entrante de Xero (HMAC-SHA256) |
| `Api\ChatbotWebhookController` | `app/Http/Controllers/Api/` | Webhook del chatbot WeirdBot (token en la URL) |
| `Api\DocumentClassificationWebhookController` | `app/Http/Controllers/Api/` | Webhook de clasificación asíncrona (correla por `job_id` UUID) |

---

## 5. Middleware y rate limiting

### 5.1 Grupo `api`

```php
// app/Http/Kernel.php
'api' => [
    \App\Http\Middleware\AuthenticateQueryToken::class,
    \Laravel\Sanctum\Http\Middleware\EnsureFrontendRequestsAreStateful::class,
    'throttle:api',
    \Illuminate\Routing\Middleware\SubstituteBindings::class,
    \Weirdo\LaravelRequestDocs\LaravelRequestDocsMiddleware::class,
],
```

> 📖 `LaravelRequestDocsMiddleware` permite ver la documentación de la API
> autogenerada desde los Form Requests.

### 5.2 Rate limiting

`RouteServiceProvider::configureRateLimiting()` define **60 peticiones por
minuto** por usuario.

### 5.3 Registro del prefijo

`app/Providers/RouteServiceProvider.php` (líneas 36-39) registra el prefijo
global `/api` con el middleware group `api`.

---

> Siguiente: [07 - Livewire y panel admin](07-livewire-panel-admin.md)
