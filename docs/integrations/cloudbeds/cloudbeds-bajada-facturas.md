# Cloudbeds - Bajada de Facturas a Einvoice (Sales_Header_Imp)

> Estado: diseño verificado contra la API oficial. Pendiente de implementacion.
> Referencia: Connection id 61 (application=cloudbeds) sobre tabla `Sales_Header_Imp` (modulo Einvoice) de la BD de la organizacion.

Companion del documento [integracion-cloudbeds.md](integracion-cloudbeds.md) (OAuth 2.0, ya implementado).
Este documento cubre la **bajada (descarga) de facturas** desde la Fiscal Documents API de Cloudbeds
hacia la tabla `Sales_Header_Imp` de la base de datos dinamica de la organizacion.

---

## 1. API verificada: Fiscal Documents API

La documentacion oficial (developers.cloudbeds.com, referenciada en [fiscal-docs blueprint](https://developers.cloudbeds.com/docs/fiscal-docs.md))
expone un sub-API dedicado a documentos fiscales. El changelog de Cloudbeds indica que la migracion a esta API
es obligatoria para partners de facturacion para Diciembre 2026.

### Autenticacion

- Reutiliza el `access_token` OAuth 2.0 ya administrado por `CloudbedsService` / `CloudbedsAuthController`.
- **Scope requerido**: `read:reservation` (lectura de documentos fiscales y fiscalizacion).
  El scope default actual de la Connection (`read:hotel`) **no cubre** estos endpoints: la Connection 61
  debe re-autorizarse con `scope=read:hotel read:reservation` (ver seccion 7, puntos abiertos).
- **Header obligatorio**: `X-Property-ID: {property_id}` en todas las llamadas (el `property_id` ya se
  persiste en `connection.settings.property_id` tras el selector de propiedad del formulario Update).

### Endpoints a consumir

| Operacion | Metodo y ruta | Uso |
|-----------|--------------|-----|
| Listar documentos fiscales | `GET /fiscal-document/v1/fiscal-documents` | Descubrimiento paginado de facturas por rango de fechas |
| Transacciones del documento | `GET /fiscal-document/v1/fiscal-documents/{id}/transactions` | Lineas de detalle para `Sales_Detail_Imp` |
| Totales del documento | `GET /fiscal-document/v1/fiscal-documents/{id}/transactions/summary` | Validacion cruzada de Subtotal/ITBMS/Total |
| Descargar archivo del documento | `GET /fiscal-document/v1/fiscal-documents/{id}/download[?fileId=]` | PDF (PRIMARY) y XML (categoria XML) hacia Archive |

### Listado: `GET /fiscal-document/v1/fiscal-documents`

Paginacion **cursor-based** (no numerica): respuesta devuelve `nextPageToken`; se pide la siguiente
pagina con `?pageToken=...`. `limit` entre 1 y 100 (default 20).

Parametros relevantes:

```
GET /fiscal-document/v1/fiscal-documents
    ?limit=100
    &sort=createdAt:asc
    &kinds[]=INVOICE
    &kinds[]=CREDIT_NOTE
    &statuses[]=COMPLETED
    &statuses[]=COMPLETED_INTEGRATION
    &statuses[]=PAID
    &statuses[]=PARTIALLY_PAID
    &invoiceDatePropertyTimezoneFrom=YYYY-MM-DD
    &invoiceDatePropertyTimezoneTo=YYYY-MM-DD
Headers:
    X-Property-ID: {property_id}
    Authorization: Bearer {access_token}
```

Nota: los filtros son del objeto `FiscalDocumentFilters` y viajan **expandidos en el query string**
(`style: form, explode: true`), es decir `kinds[]=INVOICE&kinds[]=CREDIT_NOTE`, no JSON anidado.

Campos de respuesta clave (schema `FiscalDocumentDetailedResponse`):

| Campo API | Tipo | Observacion |
|-----------|------|-------------|
| `id` | string | UUID del documento fiscal. Clave de idempotencia local (`source_invoice_uuid` / `org_source_id`) |
| `number` | string | Numero humano del documento (para `InvoiceNumber`) |
| `kind` | enum | `INVOICE`, `CREDIT_NOTE`, `RECEIPT`, `RECTIFY_INVOICE`, `PRO_FORMA_INVOICE`, etc. |
| `status` | enum | `COMPLETED`, `PAID`, `PARTIALLY_PAID`, `COMPLETED_INTEGRATION`, `PENDING_INTEGRATION`, `VOIDED`, `CANCELED`, ... |
| `amount` / `balance` | number | Total y saldo pendiente |
| `invoiceDatePropertyTimezone` | date | Fecha del documento en TZ de la propiedad |
| `dueDatePropertyTimezone` | date | Fecha de vencimiento |
| `recipients[]` | array | `{firstName, lastName, companyName, email, type}` (COMPANY/PERSON/MANUAL) |
| `files[]` | array | `{id, category: PRIMARY|XML|DUPLICATE|..., mimeType, filename}`; vacio si aun no generado |
| `sourceKind` / `sourceIdentifier` | enum/string | RESERVATION, HOUSE_ACCOUNT, GROUP_PROFILE, ACCOUNTS_RECEIVABLE_LEDGER; `sourceIdentifier` = codigo de reserva |
| `governmentIntegration` | object | Datos del gobierno: `number`, `series`, `qr.url`, `url`, `officialId`, `signatures[]` |
| `parentId` | string | Documento padre (notas de credito / rectificaciones) |
| `currency` / `propertyCurrency` | string | Moneda del documento vs moneda base de la propiedad |

### Transacciones (lineas): `GET /fiscal-document/v1/fiscal-documents/{id}/transactions`

Misma paginacion cursor. Con `nestTaxes=true` los impuestos tipo VAT quedan anidados dentro de la
linea padre (`taxes[]`), evitando lineas de impuesto sueltas. Campos por linea:

| Campo API | Tipo | Uso |
|-----------|------|-----|
| `id` | string | Idempotencia de linea (`Sequential`) |
| `description` | string | `Description` en `Sales_Detail_Imp` |
| `internalCode` | string | Codigo contable interno (a `Item_id` / analisis) |
| `amount` | number | Monto de la linea |
| `transactionDate` / `serviceDate` | date-time | Fecha de servicio |
| `status` | PENDING/POSTED | POSTED = transaccion cobrada |
| `taxes[]` (con nestTaxes=true) | array | Impuestos VAT anidados: monto de ITBMS por linea |

### Descarga de archivos: `GET /fiscal-document/v1/fiscal-documents/{id}/download`

- Devuelve `application/octet-stream` (binario) con `Content-Disposition`.
- Sin `fileId` -> archivo primario (PDF). Con `fileId` -> archivo adicional de `files[]`
  (ej. categoria `XML`, o el duplicado portugues).
- Para el caso de Panama, los documentos emitidos por el fiscalizador de la propiedad traen el XML
  firmado en la entrada `files[]` con `category=XML`; se descarga pasando su `id` como `fileId`.

---

## 2. Arquitectura de la implementacion

Patron identico al de PlusMovil (`word:update-plusmovil-module` -> `ImportInvoicesJob`), con
aspectos de Xero (upsert por `source_invoice_uuid`, gestion multi-tenant con `useDatabase`) y
de Booqable (reemplazo de lineas de detalle).

### Componentes nuevos

| Componente | Ruta | Responsabilidad |
|------------|------|-----------------|
| Metodo en servicio | `app/Services/Cloudbeds/CloudbedsService.php` | `getFiscalDocuments(array $filters, ?string $pageToken)`, `getFiscalDocumentTransactions($id, ...)`, `downloadFiscalDocument($id, ?string $fileId)`: wrappers que inyectan `X-Property-ID` |
| Job de importacion | `app/Jobs/Cloudbeds/ImportInvoicesJob.php` | Recorre paginas, upsert en `Sales_Header_Imp` / `Sales_Detail_Imp`, adjunta archivos |
| Comando artisan | `app/Console/Commands/Cloudbeds/DownloadInvoices.php` | `cloudbeds:download-invoices {--connection_id=} {--organization_id=} {--days=1}` |
| Schedule | `app/Console/Kernel.php` | Entrada diaria, analogo a PlusMovil |
| Worker de cola | `docker/supervisor/laravel-worker.conf` | Worker dedicado cola `cloudbeds` |

### Flujo

```mermaid
flowchart TD
    A[Scheduler Kernel\ncloudbeds:download-invoices] --> B[Comando artisan\nfiltra Connections cloudbeds]
    B --> C{Connection valida?\naccess_token + property_id}
    C -- no --> D[Log warning y continue]
    C -- si --> E[Dispatch ImportInvoicesJob\ncola cloudbeds]
    E --> F[Job: useDatabase\nBD de la organizacion]
    F --> G[GET fiscal-documents\nrango de fechas, pageToken]
    G --> H{Hay nextPageToken?}
    H -- si --> G
    H -- no --> I[Por cada documento INVOICE/CREDIT_NOTE]
    I --> J[storeTransaction auditoria\nOrganizationService]
    J --> K[GET transactions\ndetalle de lineas]
    K --> L[Upsert Sales_Header_Imp\npor source_invoice_uuid]
    L --> M[Reemplazar Sales_Detail_Imp]
    M --> N{files[] con\nPDF y XML?}
    N -- si --> O[download -> Archive\nattach sales_files]
    N -- no --> P[Saltar archivos]
    O --> Q[markTransactionAsSuccessful]
    P --> Q
    Q --> I
    I --> R[useDatabase BD principal\nfinally]
```

---

## 3. Mapeo FiscalDocument -> Sales_Header_Imp

Upsert por `source_invoice_uuid` = fiscal document `id` (patron Xero, evita colisiones de
`InvoiceNumber` repetidos entre propiedades):

| Campo Sales_Header_Imp | Origen Cloudbeds | Notas |
|------------------------|------------------|-------|
| `ID_compania` | `$organization->company->ID_compania` | Patron Booqable/PlusMovil (no organization_id) |
| `org_source_id` | `id` | UUID del documento fiscal |
| `source_invoice_uuid` | `id` | Clave de upsert |
| `InvoiceNumber` | `'CB-' . $number` (o `number` directo si no vacio) | Prefijo `CB-` para distinguir del rango interno DGI |
| `CustomerID` | Match de `recipients[]` contra `Customers_Imp` por RUC/nombre; null si no matchea | Igual que Xero: el operador completa despues |
| `CustomerName` | `companyName` o `firstName + lastName` de recipients[0] | |
| `CustomerRuc` / `gDatRec_dRuc` | RUC si se resuelve del recipient matcheado | |
| `CustomerPO` | **No se escribe** | Es el numero de orden de compra del cliente (varchar 20), no el correo. Antes guardaba el email y MySQL lo truncaba en silencio |
| `Subtotal` | `summary.chargesAndAdjustments` (o `amount - totalTaxes`) | |
| `TotalTaxInvupos` | Suma `summary.taxes[].amount` | |
| `Net_due` | `amount` | |
| `TotalPaymentInvupos` | `summary.paid` | |
| `Date` | `invoiceDatePropertyTimezone` | |
| `DueDate` | `dueDatePropertyTimezone` | |
| `TaxID` | `ImportConfigurationMagaya::getAccountInfo('TaxID', $organization->id)` | Patron PlusMovil |
| `TypeOfSale` | `TypeDocumentHelper::getFacturaOperacionInternaId()`; Exportacion si `currency` no PAB/USD | Patron Xero |
| `OrderStatus` | `'cloudbeds:' . strtolower(status)` | Prefijo por fuente, patron Xero |
| `origin` | `'cloudbeds'` | Anti-loop: excluido del reenvio automatico |
| `Enviado` / `Error` / `EzeeExport` | `0` (solo en creacion) | No reescribir en updates |
| `intuit_sync_status` | `'pending'` + `intuit_sync_step` 0 | Para reenvio a QuickBooks si la org lo usa |
| `fiscal_document_number` | `governmentIntegration.number` | Numero fiscal del gobierno (CUFE en Panama via `signatures`) |
| `intuit_extracted_cufe` | `governmentIntegration.signatures[]` (tipo CUFE) o `qr.string` | |
| `parent_header_id` | Match de `parentId` contra el `Sales_Header_Imp` local por `source_invoice_uuid` | Vincula CREDIT_NOTE con su factura origen |

### Kinds a importar (fase 1)

- `INVOICE` -> `TypeOfSale` factura (01/03/08 segun moneda).
- `CREDIT_NOTE` -> `TypeDocumentHelper::getNotaCreditoReferenteId()` con `parent_header_id` resuelto.

Fuera de alcance fase 1: `RECEIPT`, `RECTIFY_INVOICE` (España), `PRO_FORMA_INVOICE`, `ADVANCE_INVOICE`,
`SETTLEMENT_INVOICE`, `TAX_WITHHOLDING`. Se filtran en el query (`kinds[]`) y como salvaguarda en el job.

### Statuses a importar

- `COMPLETED`, `COMPLETED_INTEGRATION` -> factura emitida/entregada.
- `PAID`, `PARTIALLY_PAID` -> factura con pagos (se registra pago en `customer_receipt_*` si aplica).
- Se excluyen: `VOIDED`, `CANCELED`, `CANCEL_REQUESTED`, `FAILED*`, `OPEN`, `REQUESTED`, `PENDING_INTEGRATION`
  (documento sin emitir), `PENDING_TRANSACTION`, `CORRECTION_NEEDED`.

### Correo del receptor: validacion segun la DGI Panama

El correo del huesped viene en `recipients[0].email`. Se valida con
`App\Helpers\EmailValidationHelper::sanitize()` antes de guardarlo, porque ese
valor termina en el `dCorElectRec` de la FE.

Reglas de la ficha tecnica de la DGI que se aplican:

| Campo | Tam | Regla | Ocu |
|-------|-----|-------|-----|
| `B310 dCorElectEmi` (correo del emisor) | 50 | Correo valido | 0-3 |
| `B408 dCorElectRec` (correo del receptor) | 50 | Correo valido | 0-3 |

El limite de 50 caracteres coincide con el tamano de la columna
`fe_header.gDatRec_dCorElectRec` (varchar 50), de modo que un correo que pasa
la validacion nunca se trunca al escribir el XML de la FE.

**Normalizacion** (misma politica que el modulo QuickBooks en
`CreateSaleQuickBooksRequest`):

1. Se recortan los espacios del exterior.
2. Si viene en formato RFC 5322 `Nombre <correo>`, se extrae el correo.
3. Se pasa a minusculas.

Los espacios INTERNOS no se quitan: `juan perez@correo.com` se rechaza en
vez de convertirse en `juanperez@correo.com`, que seria otro correo.

**Si el correo no cumple las reglas se descarta (queda en `null`), nunca se
trunca**: truncarlo produciria un correo DISTINTO del real, que la DGI
rechazaria igual. Como el `dCorElectRec` es de ocurrencia 0-3 (opcional), la
factura se emite igual. El dato original queda en el log para diagnostico.

Destino de los datos:

| Dato | Columna | Notas |
|------|---------|-------|
| Correo del receptor | `Customers_Imp.Email` | Destino natural. La emision FE lo toma de ahi (`$sale->customerImp->Email`) para el `dCorElectRec` |
| Correo del receptor | `Sales_Header_Imp.CustomerPO` | **Ya no se escribe.** Era varchar(20) y MySQL truncaba en silencio, dejando correos corruptos |

Si el cliente ya existe pero su correo guardado NO cumple las reglas (dato
importado antes de que existiera la validacion), el job lo corrige con el
valor validado que trae Cloudbeds.

El mismo criterio se aplica en el envio a Zoho Books
(`ZohoCloudbedsInvoiceImporter::resolveCustomerEmail()`): un correo invalido
hace fallar el `POST /contacts` y deja la factura sin exportar.

---

## 4. Mapeo de lineas -> Sales_Detail_Imp

Por cada transaccion del documento (`GET .../{id}/transactions` con `nestTaxes=true`):

| Campo Sales_Detail_Imp | Origen |
|------------------------|--------|
| `ID` | ID del header local |
| `InvoiceNumber` | InvoiceNumber del header |
| `Item_id` | `internalCode` |
| `Sequential` | `id` de la transaccion |
| `Description` | `description` (truncar a 160) |
| `Quantity` | 1 (la API no expone cantidad; el monto ya viene agregado por linea) |
| `Unit_Price` | `amount` |
| `Sub_Total` | `amount` (neto sin impuesto) |
| `Itbms` | suma de `taxes[].amount` anidados |
| `Net_line` | `amount + Itbms` |
| `Taxable` | 1 si tiene impuestos, 2 si exento |
| `ID_compania` | `$organization->company->ID_compania` |

Al igual que Booqable/Xero, las lineas se **reemplazan** en cada sincronizacion (delete + insert)
para no acumular duplicados en re-procesos.

Validacion cruzada: `Subtotal + TotalTaxInvupos` del header debe cuadrar contra
`GET .../transactions/summary` (`chargesAndAdjustments` + `taxes[]`). Diferencia > 0.01 se registra
en log y se marca la transaccion de auditoria como fallida sin abortar el lote (patron PlusMovil).

---

## 5. Descarga de archivos (PDF y XML)

Patron `processAndSaveXmlFromAlanube` (Alanube DOM):

1. `GET /fiscal-document/v1/fiscal-documents/{id}/download` -> binario (stream a `tempnam()`).
2. Para el XML: iterar `files[]`, tomar la entrada `category=XML` y llamar `download?fileId={id}`.
3. `FileUploadService::storeFileFromSystemTemp($tmp, $fileName, $organizationId)` crea el `Archive`
   (`path` en storage `public/{org_id}/`, `organization_id`).
4. Attach: `$sale->files()->attach($archive->id, ['organization_id' => $organizationId])` via pivot `sales_files`.
5. Nombres sugeridos: `CB-{number}.pdf` y `CB-{number}.xml` (o `FE-{cufe}.xml` cuando el CUFE este en `signatures`).

Condicion: solo descargar archivos cuando el registro se crea por primera vez o cuando el
`Archive` no este ya vinculado (evitar duplicados en re-procesos). El array `files[]` puede venir
vacio (documento en REQUESTED/FAILED): se omite silenciosamente.

---

## 6. Multi-tenant y manejo de errores

```php
// ImportInvoicesJob::handle() - esqueleto
$organization = $this->cloudbedsConnection->organization;   // Connection opera en BD principal
$orgDb = $organization->database;

try {
    DB::connection()->useDatabase($orgDb);                  // BD del tenant
    // ... paginacion + upserts Eloquent (SalesHeaderImp, SalesDetailImp)
} catch (Exception $e) {
    throw $e;
} finally {
    DB::connection()->useDatabase(env('DB_DATABASE'));      // SIEMPRE volver a BD principal
}
```

- Los modelos `*_Imp` llaman `setCustomConnection()` en su constructor; en worker (sin usuario
  autenticado) es inocuo, pero **re-forzar `useDatabase($orgDb)` antes de cada query** Eloquent
  (patron `ProcessXeroWebhookJob::resolveOrgDb`) porque helpers como `TypeDocumentHelper` consultan
  la BD principal y dejan la conexion movida.
- `TypeDocumentHelper::getFacturaOperacionInternaId()` se llama ANTES del switch final de BD.
- Auditoria por factura: `storeTransaction` -> `markTransactionAsProcessing` ->
  `markTransactionAsSuccessful` / `markTransactionAsFailed` (OrganizationServiceContract), try/catch
  individual por documento: un documento fallido no aborta el lote.
- `public $timeout = 600; public $tries = 3; public $maxExceptions = 3;` (patron PlusMovil).
- Tokens: `CloudbedsService::apiCall` ya refresca el access_token y reintenta ante 401. No se
  agrega logica de tokens en el job.

## 7. Cola, comando y scheduler

### Cola Redis dedicada: `cloudbeds`

```ini
[program:docucenter-worker-cloudbeds]
command=php /home/desarrollo/code/docucenter/artisan queue:work redis --sleep=2 --tries=3 --queue=cloudbeds --timeout=3600 --max-time=3600 --memory=512 --max-jobs=150
numprocs=2
autostart=true
autorestart=true
```

Anexar a `docker/supervisor/laravel-worker.conf` y `docker/supervisor/install-workers.sh`.

### Comando artisan

```
php artisan cloudbeds:download-invoices
    {--connection_id=61 : Procesar solo una Connection especifica}
    {--organization_id= : Filtrar por organizacion}
    {--days=1 : Dias hacia atraves a importar (default 1)}
    {--kinds=INVOICE,CREDIT_NOTE : Kinds a importar}
```

Filtra `Connection::where('application', 'cloudbeds')` con `has('organization')`, verifica
`settings['access_token']` y `settings['property_id']`, y despacha un `ImportInvoicesJob` por
Connection con el rango `invoiceDatePropertyTimezoneFrom/To`.

### Scheduler (Kernel.php)

Ubicar junto al resto de importaciones POS/externas, despues del refresh de tokens (que corre cada
2h y garantiza token valido):

```php
// Cloudbeds - Importar facturas fiscales de todas las conexiones (diariamente a las 3:30 AM)
$schedule->command('cloudbeds:download-invoices')
    ->dailyAt('03:30')
    ->withoutOverlapping()
    ->runInBackground();
```

---

## 8. Puntos abiertos / decisiones pendientes

1. **Scope de la Connection 61**: los endpoints de fiscal documents exigen `read:reservation`.
   El scope actual (`read:hotel`) devolvera 403. Accion: actualizar el campo `scope` de la Connection
   a `read:hotel read:reservation` y re-autorizar desde el boton de `/admin/connections`.
2. **Reenvio a QuickBooks**: decidir si `origin='cloudbeds'` entra en `$allowedOriginsForQB` de
   `UpdateIntuitOrdersJob` (hoy Xero esta excluido de ambas listas; recomendacion inicial: excluirlo
   tambien hasta validar con el operador).
3. **CUFE Panama**: verificar en la conexion real si el CUFE llega en
   `governmentIntegration.signatures[]` (type `COMPLIANCE_CHECK`/similar) o como `officialId`,
   y ajustar el mapeo de `intuit_extracted_cufe`.
4. **Pagos**: `summary.paid` permite crear registros en `customer_receipt_header_imp` /
   `customer_receipt_detail_imp` (patron PlusMovil). Fase 1 puede limitarse a `TotalPaymentInvupos`
   en el header y dejar los recibos para una fase 2.
5. **Factura en moneda extranjera**: `currency` != `propertyCurrency` activa Exportacion (03)
   solo si tampoco es USD (criterio Xero: PAB/USD = operacion interna).

## 9. Archivos a crear/modificar (checklist de implementacion)

| Accion | Archivo |
|--------|---------|
| Modificar | `app/Services/Cloudbeds/CloudbedsService.php` (3 wrappers + inyeccion `X-Property-ID`) |
| Crear | `app/Jobs/Cloudbeds/ImportInvoicesJob.php` |
| Crear | `app/Console/Commands/Cloudbeds/DownloadInvoices.php` |
| Modificar | `app/Console/Kernel.php` (schedule) |
| Modificar | `docker/supervisor/laravel-worker.conf` + `install-workers.sh` (worker cola `cloudbeds`) |
| Modificar | `app/Services/FileUploadService` no requiere cambios (reuso de `storeFileFromSystemTemp`) |
| Modificar | `app/Jobs/Intuit/UpdateIntuitOrdersJob.php` solo si se decide incluir `cloudbeds` en origenes QB |

## 10. Referencias

- API Reference Fiscal Documents: https://developers.cloudbeds.com/reference/getfiscaldocuments
- Descarga de documentos: https://developers.cloudbeds.com/reference/downloadfiscaldocument
- Transacciones por documento: https://developers.cloudbeds.com/reference/getfiscaldocumenttransactionsbyid
- Blueprint Government Fiscal Docs: https://developers.cloudbeds.com/docs/fiscal-docs
- Changelog migracion Fiscal Docs (obligatoria Dic 2026): https://developers.cloudbeds.com/changelog
- Patron OAuth previo: [integracion-cloudbeds.md](integracion-cloudbeds.md)
