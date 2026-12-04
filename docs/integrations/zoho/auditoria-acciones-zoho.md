# Auditoria de Acciones hacia Zoho

**Fecha:** 2026-10-27
**Alcance:** Analisis estatico del codigo fuente (sin ejecucion de comandos, sin llamadas a la API de Zoho).
**Objetivo:** Inventariar toda accion que el sistema realiza hacia Zoho para su auditoria.

---

## 1. Resumen ejecutivo

El sistema mantiene **dos integraciones Zoho distintas** y realiza **31 llamadas a la API de Zoho**
identificadas (16 de escritura, 15 de lectura), mas 4 llamadas al endpoint OAuth de Zoho Accounts.

| Integracion | Base URL | Scope solicitado | Clase Service |
|---|---|---|---|
| Zoho Books (Self Client) | `https://www.zohoapis.{env}/books/v3` | `ZohoBooks.fullaccess.all` | `App\Services\ZohoSelfClientService` |
| Zoho Invoice | `https://www.zohoapis.{env}/invoice/v3` | `ZohoInvoice.fullaccess.all` | `App\Services\ZohoInvoiceService` (hereda de Books) |

Archivos nucleo de la integracion:

- `app/Services/ZohoSelfClientService.php` — capa de transporte, OAuth y operaciones CRUD de Books.
- `app/Services/ZohoInvoiceService.php` — extiende la anterior, solo cambia la URL base.
- `app/Services/Zoho/` — importers y transformers por tipo de documento.
- `app/Services/Webhook/WebhookCapabilities.php` — catalogo declarativo de operaciones disparadas por webhook.
- `app/Listeners/Facturacion/DispatchFacturacionWebhook.php` — despachador de las operaciones.

### Hallazgos principales

| # | Severidad | Hallazgo |
|---|---|---|
| 1 | **Critica** | El campo `fe_header.thirdPartyAccountId` se usa para 3 propositos distintos (cuenta contable AP/AR, id de bill, id de invoice). Sobrescribirlo con el id de Zoho **destruye la cuenta contable** y rompe la idempotencia. |
| 2 | **Alta** | 5 de 8 operaciones del catalogo de webhooks apuntan a metodos **inexistentes**; fallan en runtime. |
| 3 | **Alta** | `ZohoInvoiceImporter` **no tiene guarda de idempotencia**, a diferencia de `ZohoBillImporter`. Una FE emitida se puede duplicar en Zoho. |
| 4 | Media | Se solicitan scopes `fullaccess.all`: permisos de lectura y escritura sobre **toda** la organizacion Zoho. |
| 5 | Media | `refreshAccessToken()` usa `env('DB_DATABASE')`, que retorna `null` si hay `config:cache` activo. |
| 6 | Media | `apiRequest()` no implementa reintentos: un 429/5xx de Zoho se pierde en silencio. |
| 7 | Baja | Se loguean payloads Zoho completos en nivel `info` (posible exposicion de datos fiscales). |
| 8 | Baja | `POST /salesorders` y `POST /contacts` no envian `organization_id` en query. |

---

## 2. Operaciones de escritura (mutan datos en Zoho)

### 2.1 Zoho Books — `app/Services/ZohoSelfClientService.php`

| Metodo | Endpoint | Que crea | Linea |
|---|---|---|---|
| `createSalesOrder` | `POST /salesorders` | Orden de venta | 490 |
| `createEstimate` | `POST /estimates?organization_id=` | Estimado / presupuesto | 504 |
| `createCustomer` | `POST /contacts` | Contacto (cliente) | 537 |
| `createInvoice` | `POST /invoices?organization_id=` | Factura (la org vende) | 572 |
| `createCustomerPayment` | `POST /customerpayments?organization_id=` | Pago recibido de cliente | 608 |
| `createVendor` | `POST /contacts` | Contacto (proveedor) | 665 |
| `createItem` | `POST /items` | Producto / servicio | 885 |
| `createBill` | `POST /bills?organization_id=` | Factura de compra (la org compra) | 1110 |
| `createBillWithCustomFieldFallback` | `POST /bills?organization_id=` | Idem, con reintento sin custom fields opcionales | 1156, 1183 |
| `createVendorPayment` | `POST /vendorpayments?organization_id=` | Pago a proveedor | 1400 |

### 2.2 Zoho Invoice — `app/Services/ZohoInvoiceService.php`

| Metodo | Endpoint | Linea |
|---|---|---|
| `createInvoice` | `POST /invoices?organization_id=` | 77 |

### 2.3 Acciones indirectas sobre Zoho

Ademas de las llamadas HTTP, estas acciones producen efectos en Zoho sin llamar directamente a la API:

| Accion | Donde | Efecto |
|---|---|---|
| Crear vendor en Zoho | `ZohoBillImporter` (via `findOrCreateVendor`) | `POST /contacts` |
| Crear customer en Zoho | `ZohoInvoiceImporter` (via resolucion de customer) | `POST /contacts` |
| Crear items en Zoho | `ZohoBillImporter` / `ZohoInvoiceImporter` (via `findOrCreateItem`) | `POST /items` |
| Crear vendorpayments | `ZohoBillImporter::createPayments` | `POST /vendorpayments` |
| Crear customerpayments | `ZohoInvoiceImporter::createPayments` | `POST /customerpayments` |
| Guardar id de Zoho en BD local | `saveZohoBillId` / `saveZohoInvoiceId` | UPDATE `fe_header.thirdPartyAccountId` |

---

## 3. Operaciones de lectura

### 3.1 Zoho Books

| Metodo | Endpoint | Linea |
|---|---|---|
| `getOrganizationInfo` | `GET /organizations` | 381 |
| `getTaxes` | `GET /settings/taxes` | 58 |
| `getCustomFields` | `GET /settings/preferences` | 109 |
| `getCurrencies` | `GET /settings/currencies` | 160 |
| `getCustomers` | `GET /contacts` | 515 |
| `searchVendorByName` | `GET /contacts` | 709 |
| `searchCustomerByName` | `GET /contacts` | 765 |
| `getVendorDetails` | `GET /contacts/{id}` | 1528 |
| `getVendorDetailsWithValidation` | `GET /contacts/{id}` | 1804 |
| `getCustomerDetails` | `GET /contacts/{id}` | 1573 |
| `getCustomerDetailsWithValidation` | `GET /contacts/{id}` | 1862 |
| `getItems` | `GET /items` | 798 |
| `searchItemByName` | `GET /items` | 917 |
| `searchItemBySku` | `GET /items` | 953 |
| `getChartOfAccounts` | `GET /chartofaccounts` | 821 |
| `getChartOfAccountById` | `GET /chartofaccounts/{id}` | 871 |
| `getBills` | `GET /bills` | 1345 |
| `getBill` | `GET /bills/{id}` | 1359 |
| `searchBillByNumber` | `GET /bills` (busqueda por numero) | 1370 |
| `getVendorPayments` | `GET /vendorpayments` | 1426 |

### 3.2 Zoho Invoice

| Metodo | Endpoint | Linea |
|---|---|---|
| `getInvoices` | `GET /invoices` | 47 |
| `getInvoice` | `GET /invoices/{id}` | 61 |
| `getEstimates` | `GET /estimates` | 93 |
| `getCustomerPayments` | `GET /customerpayments` | 109 |

### 3.3 OAuth (Zoho Accounts)

| Accion | Endpoint | Ubicacion |
|---|---|---|
| Renovar token | `POST https://accounts.zoho.{env}/oauth/v2/token` | `ZohoSelfClientService.php:226` |
| Autorizacion inicial (token) | `POST https://accounts.zoho.{env}/oauth/v2/token` | `Connection/Create.php:353` |
| Reautorizacion (code) | `GET https://accounts.zoho.{env}/oauth/v2/auth` | `Connection/Update.php:596` |
| Reautorizacion (token) | `POST https://accounts.zoho.{env}/oauth/v2/token` | `Connection/Update.php:778` |

---

## 4. Puntos de entrada (disparadores)

### 4.1 Webhooks de facturacion

Flujo: evento de facturacion -> `DispatchFacturacionWebhook` -> busca suscripciones en modo `service`
-> resuelve la `Connection` -> instancia el Service -> invoca el metodo por reflection.

Catalogo: `app/Services/Webhook/WebhookCapabilities.php` (lineas 33-89).

#### Zoho Books (Self Client)

| Operacion | Metodo declarado | Existe | Resultado |
|---|---|---|---|
| `bills.create` | `importBillFromWebhook` | Si | Funcional |
| `invoices.create` | `importInvoiceFromWebhook` | Si | Funcional |
| `bills.update` | `updateBill` | **No** | Falla en runtime |
| `chart_of_accounts.import` | `importChartOfAccounts` | **No** | Falla en runtime |
| `contacts.create` | `createContact` | **No** | Falla en runtime |
| `purchaseorders.create` | `createPurchaseOrder` | **No** | Falla en runtime |

#### Zoho Invoice

| Operacion | Metodo declarado | Existe | Resultado |
|---|---|---|---|
| `invoices.create` | `createInvoice` | Si | Funcional |
| `invoices.update` | `updateInvoice` | **No** | Falla en runtime |

> El listener valida la existencia del metodo con `method_exists()` en
> `app/Listeners/Facturacion/DispatchFacturacionWebhook.php:233` y lanza `RuntimeException`.
> Por eso estas suscripciones se pueden **guardar** en la UI sin error, pero fallan al ejecutarse.
> La UI expone las 8 operaciones al usuario (catalogo completo), por lo que el usuario puede
> configurar una combinacion que jamas va a funcionar.

Metodos que si existen pero con otra firma (posible confusion al mapear el catalogo):

- `importChartOfAccounts(int $organizationId, int $userId, bool $truncate)` existe en
  `ZohoChartOfAccountsImporter`, no en el Service. El listener invoca `$service->{$method}($payload)`,
  es decir con **un** argumento, por lo que la firma tampoco seria compatible.
- `createCustomer` / `createVendor` existen pero reciben el payload ya transformado.

### 4.2 API HTTP entrante

Definidas en `routes/api.php` (lineas 65-66), bajo middleware de autenticacion:

| Ruta | Controller | Efecto en Zoho |
|---|---|---|
| `POST /create_sale_order_zoho` | `ACIcloudController::createSaleOrderZoho` -> `ACIcloudService::createSaleOrderZoho` | `POST /salesorders` (crea customer y sales order) |
| `POST /create_purchase_zoho` | `ACIcloudController::createPurchaseOrderZoho` -> `ProcessZohoPurchaseOrderJob` | Importa orden de compra (vendor + item + bill local) |

### 4.3 Jobs asincronos (cola `zoho`)

| Job | Efecto en Zoho |
|---|---|
| `app/Jobs/ProcessZohoBillJob.php` | `POST /bills` + `POST /vendorpayments` |
| `app/Jobs/ProcessZohoPurchaseOrderJob.php` | Importa orden de compra (vendor, item, bill) |
| `app/Jobs/ProcessZohoChartOfAccountsJob.php` | `GET /chartofaccounts` -> escribe en `Chart_Exp` |
| `app/Jobs/Zoho/ChartOfAccountsJob.php` | `GET /chartofaccounts` -> `Chart_Exp` |
| `app/Jobs/Zoho/CustomerJob.php` | `GET /contacts` -> `Customers_Exp` |
| `app/Jobs/Zoho/VendorJob.php` | `GET /contacts` -> `Vendors_Imp` |
| `app/Jobs/Zoho/ProductJob.php` | `GET /items` -> `Products_Exp` |
| `app/Jobs/CreateSalesOrderApconectaJob.php` | `POST /salesorders` |
| `app/Jobs/CreateEstimateApconectaJob.php` | `POST /estimates` (Zoho Invoice o Books) |

### 4.4 Comandos Artisan

| Comando | Efecto |
|---|---|
| `zoho:test-bill` | Envia una FE a Zoho como bill (cola `zoho`) |
| `zoho:test-chart-of-accounts` | Descarga plan de cuentas a `Chart_Exp` |
| `zoho:update-organization-ids` | Actualiza `zoho_organization_id` en las conexiones |
| `word:update-zoho-module` | Sincroniza productos -> `Products_Exp` |
| `word:update-zoho-staging` | Sincroniza vendors y customers |
| `word:update-zoho-chart` | Sincroniza plan de cuentas |

### 4.5 Puentes externos (Cloud Functions de ACI)

El sistema llama a un backend de integracion en
`us-central1-zoho-books-edocs-integracion.cloudfunctions.net`:

| Archivo | Ruta | Proposito |
|---|---|---|
| `app/Jobs/ACI/VerifyOrIssueFaithFromIssuanceJob.php:91` | `/aciv2/check_emission/{id}` | Verifica emision |
| `app/Jobs/ACI/VerifyOrIssueFaithFromIssuanceJob.php:127` | `/aciv2/queue/invoices/{id}` | Encola emision de invoice |
| `app/Jobs/Intuit/UpdateQuickBooksInvoicesJob.php:463` | `/aciv2/get_synctoken_invoice_quickbooks/{id}` | Sync token QuickBooks |
| `app/Jobs/Intuit/UpdateQuickBooksInvoicesJob.php:843` | (base URL) | Equivalencia QuickBooks |
| `app/Traits/UpdateIntuitOrdersTrait.php:180,334` | (base URL) | Equivalencia QuickBooks |
| `app/Services/QuickBooksOnlineService.php:2261` | `/aciv2/quickbooks/taxcode/{id}/details` | Detalle de tax code |

---

## 5. Hallazgos detallados

### 5.1 CRITICO — `thirdPartyAccountId` sobrecargado: destruye la cuenta contable

**Ubicaciones:**
- `app/Services/Zoho/ZohoBillImporter.php:483-489` (`saveZohoBillId`)
- `app/Services/Zoho/ZohoInvoiceImporter.php:395-400` (`saveZohoInvoiceId`)
- `app/Utils/ImportData.php:793, 872, 886, 1002, 1392, 1438, 1520, 1823, 1866, 1991, 3307`

El campo `fe_header.thirdPartyAccountId` (varchar(20)) tiene **tres usos simultaneos**:

1. **Cuenta contable** AP o AR del documento. Se asigna al importar la FE desde XML
   (`ImportData.php:793` para `APAccount`, `ImportData.php:872` para `ARAccount`).
2. **Id de la bill creada en Zoho** (guardado por `saveZohoBillId`).
3. **Id de la invoice creada en Zoho** (guardado por `saveZohoInvoiceId`).

Los dos importers **escriben el id de Zoho sobre el mismo campo que guarda la cuenta contable**.
Consecuencias:

- Al enviar una FE a Zoho, el `thirdPartyAccountId` deja de contener `APAccount`/`ARAccount`
  y pasa a contener un id de Zoho. Se **pierde la cuenta contable** del documento.
- La UI lee ese campo como cuenta contable:
  - `app/Http/Livewire/Admin/ReceivedInvoice/Single.php:60-67` busca
    `ChartExp::where('AccountId', $fePayment->thirdPartyAccountId)` para resolver la cuenta AP.
  - `app/Http/Livewire/Admin/IssuedInvoice/Single.php:49-56` idem para la cuenta AR.
  Con un id de Zoho en el campo, la busqueda en `Chart_Exp` no encuentra nada
  (`Chart_Exp.AccountId` es `varchar(20) NOT NULL` con indice) y la cuenta se muestra vacia.
- El campo es de 20 caracteres. Los ids de Zoho son numericos largos (ej. `46000000000123`),
  por lo que no hay truncamiento, pero el valor queda fuera del dominio esperado por la app.

**Falta de migracion:** el comentario en `ZohoBillImporter.php:481` reconoce el problema:
*"Se usan los campos existentes thirdPartyAccountId / Custom_field para no requerir migracion"*.
Es decir, es un knowingly debt tecnico sin resolver, y la UI ya lee el campo con la
semantica de "cuenta contable".

**Recomendacion:** agregar columnas dedicadas (`zoho_bill_id`, `zoho_invoice_id`) al `fe_header`
y dejar `thirdPartyAccountId` exclusivamente para la cuenta contable. Requiere
migracion + backfill de los registros ya enviados.

### 5.2 ALTO — 5 operaciones del catalogo de webhooks apuntan a metodos inexistentes

`app/Services/Webhook/WebhookCapabilities.php` declara 8 operaciones Zoho, pero solo 3
metodos existen en los Services:

| Declarado | Servicio | Existe |
|---|---|---|
| `importBillFromWebhook` | `ZohoSelfClientService` | Si (linea 986) |
| `importInvoiceFromWebhook` | `ZohoSelfClientService` | Si (linea 999) |
| `createInvoice` | `ZohoInvoiceService` | Si (linea 70) |
| `updateBill` | `ZohoSelfClientService` | **No** |
| `importChartOfAccounts` | `ZohoSelfClientService` | **No** (esta en `ZohoChartOfAccountsImporter`) |
| `createContact` | `ZohoSelfClientService` | **No** (existen `createCustomer` / `createVendor`) |
| `createPurchaseOrder` | `ZohoSelfClientService` | **No** |
| `updateInvoice` | `ZohoInvoiceService` | **No** |

El fallo se detecta en runtime (`DispatchFacturacionWebhook.php:233`), no al guardar la
suscripcion. La UI lista las 8 operaciones, por lo que el usuario puede configurar
una combinacion inutil.

**Recomendacion:** implementar los metodos faltantes o remover las operaciones del
catalogo hasta que existan (el listener ya tiene el fallback a modo `API`).

### 5.3 ALTO — `ZohoInvoiceImporter` sin guarda de idempotencia

Comparacion de ambos importers:

- `ZohoBillImporter.php:107-127` — **si** tiene guarda: si `thirdPartyAccountId` esta
  filled, retorna `skipped: true` sin crear nada.
- `ZohoInvoiceImporter.php` — **no** tiene guarda. El grep de `thirdPartyAccountId`
  en ese archivo solo devuelve la linea 399 (el `update` que escribe el id).

Consecuencia: si el webhook `facturacion_emitida` se dispara dos veces (reintento del
listener, replay del evento, doble suscripcion activa), la FE emitida se crea
**dos veces** en Zoho como invoice, y ambas llamadas a `POST /invoices` tienen exito.

El unico freno es que la segunda invocacion sobreescribe `thirdPartyAccountId` con el
nuevo invoice_id, lo que agrava el hallazgo 5.1 y deja la FE con dos invoices huerfanos
en Zoho.

**Recomendacion:** replicar la guarda de `ZohoBillImporter` en `ZohoInvoiceImporter`,
usando una columna dedicada (ver 5.1) en lugar de `thirdPartyAccountId`.

### 5.4 MEDIA — Scopes `fullaccess.all` excesivos

Se solicitan scopes de acceso total a la organizacion Zoho:

- `ZohoBooks.fullaccess.all` — `resources/views/livewire/admin/connection/create.blade.php:394`
  y `update.blade.php:435`
- `ZohoInvoice.fullaccess.all` — `create.blade.php:535` y `update.blade.php:608`

El sistema solo necesita escribir en modulos concretos (bills, invoices, contacts, items,
vendorpayments, customerpayments) y leer de otros. Un scope `fullaccess.all` concede
acceso de escritura sobre **toda** la organizacion Zoho, incluyendo operaciones
administrativas y de otros modulos.

**Recomendacion:** reducir a scopes por modulo segun la operacion
(p. ej. `ZohoBooks.bills.ALL` + `ZohoBooks.contacts.ALL` + `ZohoBooks.items.ALL`).

### 5.5 MEDIA — `refreshAccessToken()` rompe con `config:cache`

`app/Services/ZohoSelfClientService.php:258-275`:

```php
$defaultDatabase = env('DB_DATABASE');
...
if ($currentDatabase !== $defaultDatabase) {
    DB::connection()->useDatabase($defaultDatabase);
}
```

Con `php artisan config:cache` activo (entorno de produccion habitual), `env()`
retorna `null`. Entonces:

- La comparacion `$currentDatabase !== null` siempre es `true`.
- Se ejecuta `useDatabase(null)`, que deja la conexion en un estado invalido.
- Luego se restaura con `useDatabase($currentDatabase)`, pero el `update` de la
  conexion pudo ejecutarse contra la BD equivocada o fallar.

El patron correcto es `config('database.connections.mysql.database')`. El mismo
problema aparece en `updateConnectionWithZohoOrganization()` (linea 445) y en
`DispatchFacturacionWebhook.php` (linea 132), aunque ahi el fallo es menos grave
porque el `finally` restaura la BD.

**Nota:** las instrucciones del proyecto indican usar `config()` y no `env()` en codigo
que corre con cache de configuracion (ver la nota sobre `NEXOAI_DOWNLOADS_ENABLED`).

### 5.6 MEDIA — Sin reintentos ante errores transitorios

`app/Services/ZohoSelfClientService.php:314-370` (`apiRequest`):

- No hay logica de reintento.
- Cualquier respuesta `>= 400` se loguea como error y **se retorna `null`**.
- Una excepcion de red (timeout, error de conexion) tambien se captura y retorna `null`.

El `null` se propaga como "fallo" hasta el importer, que lanza excepcion y el job
marca estado de error. Pero no hay reintento con backoff, aunque la cola de Laravel
podria reintentarlo segun la configuracion del job.

Zoho aplica rate limits por organizacion. Un 429 desafio transitorio y la accion se pierde.

**Recomendacion:** reintentos con backoff exponencial para 429/5xx y timeouts, y
distinguir error transitorio de error de validacion (que no debe reintentarse).

### 5.7 BAJA — Logging de payloads Zoho completos

`app/Services/ACIcloudService.php:2210`:

```php
Log::info("DEBUG ACIcloudService::createSaleOrderZoho - Objeto Zoho completo", [
    'zoho_object' => $request->all(),
]);
```

Se loguea el payload completo en nivel `info` (no `debug`). Puede contener RUC, nombres,
direcciones y datos fiscales de terceros, y los logs de Laravel en produccion suelen
persistir con permisos ampliaos.

**Recomendacion:** bajar a `debug`, o enmascarar los campos sensibles antes de loguear.

### 5.8 BAJA — `organization_id` ausente en algunos POST

`POST /salesorders` (linea 490) y `POST /contacts` (lineas 537 y 665) se invocan sin
`organization_id` en el query string. El servicio si envia el header
`X-com-zoho-books-organizationid` (linea 337-339), pero solo si esta configurado
`zoho_organization_id` en los settings de la conexion. Si no lo esta, la peticion
se resolveria contra la organizacion por defecto del token, que puede no ser la correcta.

Los demas POST si pasan `organization_id` explicito.

### 5.9 BAJA — Cache en `connections.settings` sin invalidacion cruzada

`getTaxes`, `getCustomFields` y `getCurrencies` cachean en el JSON `settings` de la
Connection con TTL de 7 dias. `forceRefresh` existe en las tres firmas, pero:

- La cache es un unico blob JSON; refrescar uno no invalida los otros.
- Cambiar de `zoho_organization_id` no invalida ninguna cache, dejando datos de la
  organizacion anterior mezclados con los nuevos.

---

## 6. Mapa de flujo de una FE hacia Zoho

### 6.1 FE recibida (compra) -> Bill

```
Evento de facturacion (facturacion_importada)
  -> DispatchFacturacionWebhook::dispatchToSubscription
  -> modo service: WebhookCapabilities::getOperation('zoho-self-client', 'bills.create')
  -> ZohoSelfClientService::importBillFromWebhook(payload)
  -> importFromWebhook(payload, 'bill')
       -> switch BD a la organizacion, lee FeHeader + user_id
       -> ZohoBillImporter::importFeHeaderAsBill(feHeaderId, orgId, userId)
            -> guarda de idempotencia: thirdPartyAccountId vacio ? NO : retorna skipped
            -> resuelve vendor: local -> Zoho -> crear
            -> resuelve items: local -> Zoho -> crear
            -> POST /bills          (createBillWithCustomFieldFallback)
            -> UPDATE fe_header.thirdPartyAccountId = zoho_bill_id   <-- pisa la cuenta AP
            -> POST /vendorpayments  (por cada fe_payment)
```

### 6.2 FE emitida (venta) -> Invoice

```
Evento de facturacion (facturacion_emitida)
  -> DispatchFacturacionWebhook::dispatchToSubscription
  -> ZohoSelfClientService::importInvoiceFromWebhook(payload)
  -> importFromWebhook(payload, 'invoice')
       -> ZohoInvoiceImporter::importFeHeaderAsInvoice(feHeaderId, orgId, userId)
            -> SIN guarda de idempotencia
            -> resuelve customer: local -> Zoho -> crear
            -> resuelve items: local -> Zoho -> crear
            -> POST /invoices
            -> UPDATE fe_header.thirdPartyAccountId = zoho_invoice_id <-- pisa la cuenta AR
            -> POST /customerpayments
```

---

## 7. Checklist de verificacion recomendada

Acciones sugeridas para completar la auditoria en el entorno real:

1. **Revocar y reemitir** los tokens Zoho (`zoho:update-organization-ids` o el flujo de
   reautorizacion de la UI) tras reducir los scopes a los minimos necesarios.
2. **Auditar en Zoho Admin Console** que operaciones se ejecutaron por token en el
   periodo reciente, cruzando con `webhook_logs` (tabla en BD principal) y los logs
   de Laravel (`storage/logs`).
3. **Verificar el estado de `fe_header.thirdPartyAccountId`** en los registros ya enviados
   a Zoho: identificar cuantos tienen un id de Zoho donde deberia haber `APAccount`/`ARAccount`
   y reversar la cuenta contable desde `Chart_Exp` / `ImportConfiguration`.
4. **Buscar invoices duplicadas en Zoho** para FE emitidas: correlacionar `POST /invoices`
   en los logs con el `fe_header_id` para detectar el caso de doble disparo.
5. **Revisar las suscripciones de webhook activas** en modo `service` con operaciones
   de la lista rota (5.2) y desactivarlas o reimplementarlas.
6. **Confirmar si `config:cache` esta activo** en produccion: si lo esta, el hallazgo 5.5
   esta ya causando fallos en la renovacion de token.
7. **Verificar que `config('database.connections.mysql.database')` coincide con `env('DB_DATABASE')`**
   antes de aplicar la correccion del hallazgo 5.5.

---

## 8. Inventario de archivos relacionados

| Archivo | Rol |
|---|---|
| `app/Services/ZohoSelfClientService.php` | Transporte, OAuth, CRUD de Books |
| `app/Services/ZohoInvoiceService.php` | CRUD de Zoho Invoice (extiende Books) |
| `app/Services/Zoho/ZohoBillImporter.php` | Importa FE recibida como bill |
| `app/Services/Zoho/ZohoInvoiceImporter.php` | Importa FE emitida como invoice |
| `app/Services/Zoho/ZohoFeBillTransformer.php` | Transforma FeHeader a payload de bill |
| `app/Services/Zoho/ZohoInvoiceTransformer.php` | Transforma FeHeader a payload de invoice |
| `app/Services/Zoho/ZohoPurchaseOrderImporter.php` | Importa orden de compra |
| `app/Services/Zoho/ZohoPurchaseOrderTransformer.php` | Transforma datos de orden de compra |
| `app/Services/Zoho/ZohoChartOfAccountsImporter.php` | Descarga plan de cuentas |
| `app/Services/Zoho/ZohoCustomFieldsHelper.php` | Resuelve custom fields con 2a verificacion |
| `app/Jobs/ProcessZohoBillJob.php` | Job asincrono de envio de bill |
| `app/Jobs/ProcessZohoPurchaseOrderJob.php` | Job asincrono de orden de compra |
| `app/Jobs/ProcessZohoChartOfAccountsJob.php` | Job asincrono de plan de cuentas |
| `app/Jobs/Zoho/*.php` | Jobs de sincronizacion (chart, customer, vendor, product) |
| `app/Services/Webhook/WebhookCapabilities.php` | Catalogo de operaciones |
| `app/Listeners/Facturacion/DispatchFacturacionWebhook.php` | Despachador de webhooks |
| `app/Http/Livewire/Admin/Connection/Create.php` | Alta de conexion + OAuth |
| `app/Http/Livewire/Admin/Connection/Update.php` | Edicion + reautorizacion |
| `app/Http/Controllers/Sage/ACIcloudController.php` | Endpoints HTTP entrantes |
| `app/Console/Commands/Zoho/*.php` | Comandos de sincronizacion |
| `app/Console/Commands/Test/TestZoho*.php` | Comandos de prueba |
| `app/Services/ACIcloudService.php` | Puente con Cloud Functions de ACI |
| `app/Models/stubs/fe_header.sql.stub` | Esquema de `fe_header` (conflicto de `thirdPartyAccountId`) |
| `docs/technical/envio-gje-zoho-books-oauth.md` | Documentacion del flujo OAuth |
| `docs/technical/zoho-custom-fields-reference.md` | Referencia de custom fields |
| `docs/technical/plan-zoho-journal-entries.md` | Plan propuesto (no implementado) |

---

*Documento generado por analisis estatico del codigo. No se ejecutaron comandos ni se
realizaron llamadas a la API de Zoho durante su elaboracion.*
