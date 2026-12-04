# 04 - Jobs y Colas Asíncronas

> Los **101 jobs** de `app/Jobs/`, las **34 colas** de trabajo, el sistema de
> estados granulares y las políticas de reintento.

---

## 📑 Índice

1. [Por qué existe el sistema de colas](#1-por-que-existe-el-sistema-de-colas)
2. [Topología de Supervisor](#2-topologia-de-supervisor)
3. [Catálogo de colas](#3-catalogo-de-colas)
4. [Catálogo completo de jobs](#4-catalogo-completo-de-jobs)
5. [Patrón de estados granulares](#5-patron-de-estados-granulares)
6. [Reintentos y backoff](#6-reintentos-y-backoff)
7. [Transacciones y trazabilidad](#7-transacciones-y-trazabilidad)
8. [Observabilidad](#8-observabilidad)

---

## 1. Por qué existe el sistema de colas

La emisión de una factura electrónica implica **firmar un XML, llamar a un PAC
externo y esperar su respuesta**. Eso puede tardar 30 segundos o más.

El patrón del sistema es: **responder de inmediato, procesar en segundo plano**.

```
┌──────────┐
│ Cliente  │  POST /api/v1/fe/emit_json_object
└────┬─────┘
     │
     ▼
┌────────────────────────┐
│ Validación (~120 reglas)│
│ createTransaction()     │
└────┬───────────────────┘
     │
     ▼
┌────────────────────────┐
│ EmitObjectJob::dispatch │  ──► cola `sales`
└────┬───────────────────┘
     │
     ▼  Respuesta 200 inmediata: "se procesará en segundo plano"
     │
     │        ┌──────────────────────────────────────────┐
     │        │  Worker (background)                     │
     │        │  1. Construye y firma el XML             │
     │        │  2. Envía al PAC (SOAP/REST)             │
     │        │  3. Persiste CUFE + QR                   │
     │        │  4. Dispara evento + webhook             │
     │        └──────────────────────────────────────────┘
     ▼
  "Se procesará en segundo plano"
```

**Consecuencia para el cliente de la API:** una respuesta `200` **no significa
que la factura fue emitida**. Significa que **fue aceptada para procesar**. Para
saber el resultado hay que consultar el estado (por CUFE, o por el
`transaction_id` de la transacción creada).

---

## 2. Topología de Supervisor

Configuración en `docker/supervisor/`.

### 2.1 Workers generales

`docker/supervisor/laravel-worker.conf` define **28 colas × 2 procesos = 56
workers**. Cada cola tiene su propio worker con prioridad propia.

### 2.2 Workers aislados

Estas colas **no** comparten worker con las demás: tienen su propio archivo de
configuración, su propio número de procesos y su propio timeout. Esto evita que
un trabajo lento bloquee la cola de facturación.

| Cola | Workers | Timeout | Archivo de configuración |
|------|---------|---------|--------------------------|
| `webhooks` | 4 | 120 s | `docucenter-webhook-worker.conf` |
| `notifications` | — | — | `docucenter-notifications-worker.conf` |
| `email_extraction` | — | — | `docucenter-emails-worker.conf` |
| `docuclickai` | 2 | — | `docucenter-docuclickai-worker.conf` |
| `docuclickai` (poll) | 2 | — | `docucenter-docuclickai-poll.conf` |

> 🔑 **Regla de diseño:** los webhooks van aparte porque notificar a un tercero
> no debe competir con emitir una factura. Si el receptor del webhook tarda 30
> segundos, la cola `webhooks` absorbe la demora.

### 2.3 Prioridades

| Prioridad | Significado | Colas |
|-----------|-------------|-------|
| **100** | Alta | `sales`, `fe_verification`, `pac_processing`, `high` |
| **150** | Media | `intuit`, `zoho`, `sql_server`, `panama`, `cloudbeds`, `lightspeed`, `booqable` |
| **200** | Baja | `maintenance`, `reports`, `tokens`, `emails_backup`, `email_extraction` |

> **Throughput del sistema: 400–500 jobs por hora.**

---

## 3. Catálogo de colas

| Cola | Propósito | Jobs typicalos |
|------|-----------|----------------|
| `default` | Cola por defecto de Laravel | 31 jobs sin cola explícita |
| `sales` | **Emisión de facturas electrónicas** | `EmitObjectJob`, `CreateSale*Job` |
| `pac_processing` | Procesamiento de XML del PAC | `ImportXmlJob`, `ImportZipXmlInvoicesJob` |
| `pac_integrations` | Emisión vía Alanube (incluye DOM) | `CreateInvoiceAlanubeJob`, `CreateSaleAlanubeDomJob` |
| `fe_verification` | Verificación de CUFE / fe de fe | `fe:verify-or-issue-faith-from-issuance` |
| `alanube_dom` | Documentos fiscales dominicanos | Jobs de exportación y crédito fiscal DOM |
| `issue_mass_invoices` | Emisión masiva y eliminación | `DeleteFeInvoicesByFilterJob` |
| `update_fiscal` | Actualización fiscal | Jobs de actualización |
| `intuit` | Sincronización con QuickBooks | `UpdateIntuitOrdersJob`, `CreateIntuitBillsJob` |
| `zoho` | Sincronización con Zoho Books | `ChartOfAccountsJob`, `CustomerJob`, `ProductJob` |
| `sql_server` | Módulo Fuel Station | `STInvoiceJob`, `STVendorsJob`, `STCostOfGoodsJob` |
| `panama` | Procesos Panamá | Jobs de planilla y DGI |
| `cloudbeds` | Sincronización con Cloudbeds | `ImportInvoicesJob`, `UploadSalesZohoJob` |
| `lightspeed` | Sincronización con Lightspeed | `CreateSaleLightspeedJob`, `SetSalesOrdersJob` |
| `booqable` | Exportación a Booqable | `ExportCustomersToBooqableJob`, `ExportProductsToBooqableJob` |
| `ezee` | Facturación de huéspedes (Ezeete) | `Ezee/SalesJob` |
| `plusmovil` | Importación de PlusMovil | `ImportInvoicesJob` |
| `aloha` | Importación de tenders (fuel) | `AlohaImportTendersJob` |
| `create_sale_maxgym` | Emisión desde MaxGym | `CreateSaleMaxgymJob` |
| `create_sale_kart` | Emisión desde Kart21 | `CreateSaleKart21Job` |
| `xero` | Webhooks de Xero | `ProcessXeroWebhookJob` |
| `zip_import` | Importación de ZIP con múltiples XML | `ImportZipXmlInvoicesJob` |
| `sync_company` | Sincronización de compañías | `company:sync --all` |
| `tokens` | Renovación de tokens | Jobs de access token |
| `maintenance` | Limpieza y mantenimiento | `CleanExpiredTokensJob`, `CleanFailedJobsJob` |
| `reports` | Reportes programados | `reports:send-daily` |
| `emails_backup` | Respaldo de emails a Drive | `ExtractReadEmailsToGoogleDriveJob` |
| `email_extraction` | Extracción de emails de configuración | `ExtractOrganizationConfigurationEmailsJob` |
| `notifications` | Notificaciones al usuario | Jobs de notificación |
| `webhooks` | Webhooks salientes | Dispatch de `WebhookSubscription` |
| `docuclickai` | OCR de notas de crédito en PDF | `DocuclickaiProcessPdfJob` |
| `high` | Alta prioridad | Jobs críticos |

---

## 4. Catálogo completo de jobs

Los **101 jobs** con su cola, reintentos, timeout y ubicación.

| Job | Cola | Tries | Timeout | Backoff | Grupo |
|---|---|---|---|---|---|
| `AlohaImportTendersJob` | aloha | 3 | 300 | — | Aloha |
| `CategoryJob` | default | 3 | 900 | — | Invupos |
| `ChartOfAccountsJob` | zoho | 3 | 600 | — | Zoho |
| `CheckExpiringTokensJob` | maintenance | - | - | — | — |
| `CleanExpiredTokensJob` | maintenance | 1 | 120 | — | — |
| `CleanFailedJobsJob` | maintenance | 3 | 900 | — | — |
| `CleanOldArchivesJob` | maintenance | 3 | 900 | — | — |
| `CleanOldNotificationsJob` | maintenance | - | - | — | — |
| `CleanOldTransactionsJob` | maintenance | 3 | 3600 | — | — |
| `CorrectElectronicInvoicesWithErrorsJob` | sales | 3 | 900 | — | — |
| `CreateAccessTokenJob` | default | 3 | 900 | — | Invupos |
| `CreateAccessTokenJob` | pac_processing | 3 | 900 | — | Pac |
| `CreateAccessTokenSerieRJob` | tokens | 2 | 300 | — | LightspeedSerieR |
| `CreateCreditNoteQuickBooksJob` | sales | 3 | 300 | — | — |
| `CreateCreditNotesSummaryJob` | default | 5 | 900 | — | Invupos |
| `CreateEstimateApconectaJob` | sales | 3 | 120 | — | — |
| `CreateExportInvoiceAlanubeDomJob` | alanube_dom | 3 | 300 | [30, 60, 120] | — |
| `CreateFiscalCreditInvoiceAlanubeDomJob` | default | 3 | 300 | — | — |
| `CreateGovernmentalInvoiceAlanubeDomJob` | default | 3 | 900 | — | — |
| `CreateIntuitBillsJob` | intuit | 3 | 900 | — | Intuit |
| `CreateInvoiceAlanubeJob` | pac_integrations | 3 | 900 | — | — |
| `CreateJournalEntrySummaryJob` | default | 5 | 900 | — | Invupos |
| `CreateSaleAciCloudJob` | sales | 3 | 300 | — | — |
| `CreateSaleAlanubeDomJob` | default | 3 | 900 | — | — |
| `CreateSaleKart21Job` | create_sale_kart | 3 | 300 | — | — |
| `CreateSaleLightspeedJob` | sales | 3 | 300 | — | — |
| `CreateSaleMaxgymJob` | create_sale_maxgym | 3 | 300 | — | — |
| `CreateSaleMeyparJob` | default | 3 | 900 | — | — |
| `CreateSaleQuickBooksJob` | sales | 3 | 300 | — | — |
| `CreateSaleShopifyJob` | sales | 3 | 300 | — | — |
| `CreateSalesOrderApconectaJob` | sales | 3 | 120 | — | — |
| `CreateSalesOrderSummaryJob` | default | 5 | 900 | — | Invupos |
| `CreditNotesJob` | default | 3 | 900 | — | Invupos |
| `CustomerJob` | booqable | 3 | 1800 | — | Booqable |
| `CustomerJob` | default | 3 | 900 | — | Invupos |
| `CustomerJob` | zoho | 3 | 900 | — | Zoho |
| `DeleteFeInvoicesByFilterJob` | issue_mass_invoices | 3 | 900 | — | — |
| `DeleteInvoicesByFilterJob` | issue_mass_invoices | 3 | 900 | — | — |
| `DeleteNoBackupEmailsJob` | emails_backup | 2 | 1800 | — | — |
| `DocuclickaiCreateConsolidatedFromJsonJob` | default | 3 | 600 | [30, 120, 300] | SqlServer |
| `DocuclickaiProcessPdfJob` | default | 1 | 3600 | — | SqlServer |
| `DownloadPacFileJob` | pac_processing | 1 | 3600 | — | Pac |
| `DownloadSalesFromApiJob` | sales | 2 | 600 | — | Lightspeed |
| `DownloadSalesOrdersV4Job` | booqable | 3 | 3600 | — | Booqable |
| `EmitObjectJob` | sales | 3 | 300 | — | — |
| `ExportCustomersToBooqableJob` | booqable | 3 | 1800 | — | Booqable |
| `ExportProductsToBooqableJob` | booqable | 3 | 900 | — | Booqable |
| `ExtractOrganizationConfigurationEmailsJob` | email_extraction | 1 | 900 | — | — |
| `ExtractReadEmailsToGoogleDriveJob` | email_extraction | 3 | 1800 | — | — |
| `GenerateChatbotTemplateJob` | default | - | - | — | — |
| `GenerateDocumentAIJSONFilesJob` | default | 1 | 3600 | — | — |
| `ImportInvoicesJob` | cloudbeds | 3 | 600 | — | Cloudbeds |
| `ImportInvoicesJob` | plusmovil | 3 | 600 | — | PlusMovil |
| `ImportXMLAccordingToCreationDateJob` | pac_processing | 3 | 900 | — | Pac |
| `ImportXmlJob` | pac_processing | 3 | 900 | — | — |
| `ImportZipXmlInvoicesJob` | zip_import | 3 | 3600 | — | — |
| `IssueMassInvoicesJob` | issue_mass_invoices | 3 | 900 | — | — |
| `ItemMenuJob` | default | 3 | 900 | — | Invupos |
| `MonitorDocumentAITraining` | default | 50 | 120 | — | — |
| `PanamaDailyEntryJob` | panama | 3 | 900 | — | Others |
| `PanamaPaymentsMadeJob` | panama | 3 | 900 | — | Others |
| `PanamaSettlementJob` | panama | 3 | 900 | — | Others |
| `ProcessXeroWebhookJob` | xero | 3 | 300 | — | — |
| `ProcessZohoBillJob` | default | 3 | 300 | — | — |
| `ProcessZohoChartOfAccountsJob` | default | 3 | 600 | — | — |
| `ProcessZohoPurchaseOrderJob` | default | 3 | 300 | — | — |
| `ProductJob` | booqable | 3 | 900 | — | Booqable |
| `ProductJob` | default | 3 | 900 | — | Invupos |
| `ProductJob` | zoho | 3 | 900 | — | Zoho |
| `ProviderJob` | default | 3 | 900 | — | Invupos |
| `PurchaseCategoryJob` | default | 3 | 900 | — | Invupos |
| `PurchaseOrdersJob` | default | 3 | 900 | — | Invupos |
| `RetryGjeZohoJob` | zoho | 3 | 300 | — | Invupos |
| `STCostOfGoodsJob` | sql_server | 3 | 900 | — | SqlServer |
| `STCostOfGoodsOfCategoryJob` | sql_server | 3 | 900 | — | SqlServer |
| `STCreateSummaryJob` | sql_server | 3 | 900 | — | SqlServer |
| `STInvoiceJob` | sql_server | 3 | 900 | — | SqlServer |
| `STVendorsJob` | sql_server | 3 | 900 | — | SqlServer |
| `SalesJob` | ezee | 3 | 900 | — | Ezee |
| `SalesOrdersJob` | booqable | 3 | 900 | — | Booqable |
| `SalesOrdersJob` | default | 3 | 900 | — | Invupos |
| `SalesOrdersV4Job` | booqable | 3 | 900 | — | Booqable |
| `SendDailyOrganizationReportJob` | reports | 2 | 300 | — | — |
| `SendSaleToQuickBooksJob` | sales | 3 | 600 | — | — |
| `SetSalesOrdersJob` | lightspeed | 2 | 900 | — | Lightspeed |
| `SetSalesOrdersJob` | sales | 2 | 300 | — | LightspeedSerieR |
| `SubCategoryJob` | default | 3 | 900 | — | Invupos |
| `SubCategoryLookupJob` | default | 3 | 900 | — | Invupos |
| `SyncOrganizationToCompanyJob` | sync_company | 3 | 300 | — | — |
| `TypePaymentJob` | default | 3 | 900 | — | Invupos |
| `TypepaymentlightspeedJob` | lightspeed | 2 | 900 | — | — |
| `UpdateFiscalDocumentNumberJob` | update_fiscal | 3 | 300 | — | — |
| `UpdateIntuitFEJob` | intuit | 8 | 900 | — | Intuit |
| `UpdateIntuitOrdersJob` | intuit | 3 | 900 | — | Intuit |
| `UpdateQuickBooksInvoicesJob` | intuit | 3 | 900 | — | Intuit |
| `UploadSalesGeneralDiaryIntuitJob` | default | 3 | 900 | — | Invupos |
| `UploadSalesGeneralDiaryZohoJob` | default | 3 | 900 | — | Invupos |
| `UploadSalesIntuitJob` | default | 3 | 900 | — | Invupos |
| `UploadSalesZohoJob` | cloudbeds | 3 | 900 | — | Cloudbeds |
| `VendorJob` | zoho | 3 | 900 | — | Zoho |
| `VerifyOrIssueFaithFromIssuanceJob` | fe_verification | 3 | 900 | — | ACI |
|-----|------|-------|---------|-------|

### 4.1 Jobs por integración

**InvuPOS — 20 jobs** (`app/Jobs/Invupos/`)

Sincronización masiva de catálogos y operaciones:

| Categoría | Jobs |
|-----------|------|
| Catálogos | `CategoryJob`, `SubCategoryJob`, `SubCategoryLookupJob`, `PurchaseCategoryJob`, `CustomerJob`, `ProviderJob`, `ProductJob`, `ItemMenuJob`, `TypePaymentJob` |
| Operaciones | `SalesOrdersJob`, `CreditNotesJob`, `PurchaseOrdersJob` |
| Resumen contable | `CreateSalesOrderSummaryJob`, `CreateCreditNotesSummaryJob`, `CreateJournalEntrySummaryJob` |
| Hacia terceros | `UploadSalesIntuitJob`, `UploadSalesGeneralDiaryIntuitJob`, `UploadSalesGeneralDiaryZohoJob`, `RetryGjeZohoJob` |

**SQL Server (Fuel Station) — 5 jobs** (`app/Jobs/SqlServer/`)

`STInvoiceJob`, `STVendorsJob`, `STCostOfGoodsJob`, `STCostOfGoodsOfCategoryJob`,
`STCreateSummaryJob`.

**Booqable — 7 jobs** (`app/Jobs/Booqable/`)

`ExportCustomersToBooqableJob`, `ExportProductsToBooqableJob`,
`DownloadSalesOrdersV4Job`, `SalesOrdersV4Job`, `SalesOrdersJob`,
`CustomerJob`, `ProductJob`.

**Intuit / QuickBooks — 4 jobs** (`app/Jobs/Intuit/`)

| Job | Estados |
|-----|---------|

**Zoho — 4 jobs** (`app/Jobs/Zoho/`)

`ChartOfAccountsJob`, `CustomerJob`, `ProductJob`, `VendorJob`.

**PAC — 3 jobs** (`app/Jobs/Pac/`)

`ImportXMLAccordingToCreationDateJob`, `DownloadPacFileJob` (timeout 10800 s),
`ImportZipXmlInvoicesJob`.

**Cloudbeds — 2 jobs**

`ImportInvoicesJob` (03:30), `UploadSalesZohoJob` (04:30).

**Lightspeed — 2 jobs** + **Serie R — 2 jobs**

`CreateSaleLightspeedJob`, `SetSalesOrdersJob` (devuelve CUFE y QR a Lightspeed),
`CreateAccessTokenSerieRJob`.

**DocuClickAI — 2 jobs** (`app/Jobs/SqlServer/`)

`DocuclickaiProcessPdfJob`, `DocuclickaiCreateConsolidatedFromJsonJob`.

---

## 5. Patrón de estados granulares

Los jobs complejos exponen **estados numerados** para que el panel pueda
mostrar el avance de una operación larga.

### 5.1 Ejemplo: sincronización con QuickBooks

```php
// app/Jobs/Intuit/UpdateIntuitOrdersJob.php
const STATE_INIT         = 1;
const STATE_PROCESSING   = 2;
const STATE_PAYMENT_SYNC = 3;
const STATE_FINALIZING   = 4;
const STATE_COMPLETED    = 5;
```

### 5.2 Ejemplo: emisión vía Alanube

```php
// app/Jobs/CreateInvoiceAlanubeJob.php
INIT → VALIDATING → PROCESSING → FINALIZING → COMPLETED
```

### 5.3 Ejemplo: creación de bills en Intuit

```php
// app/Jobs/Intuit/CreateIntuitBillsJob.php
INIT → PROCESSING → VENDOR_VALIDATION → ITEMS_VALIDATION → BILL_CREATION → COMPLETED
```

**Para qué sirve:** el usuario ve en el panel **en qué paso exacto** está la
operación, en lugar de un "procesando" opaco. Si se traba en
`VENDOR_VALIDATION`, el diagnóstico es inmediato.

> 🔑 **Regla:** cuando agregues un job largo, replica el patrón. Define las
> constantes `STATE_*`, actualiza el estado en cada paso, y asegúrate de que el
> estado final sea `COMPLETED` incluso en el camino de error (para que el
> panel no muestre operaciones colgadas para siempre).

---

## 6. Reintentos y backoff

### 6.1 Backoff exponencial en jobs

```php
// Patrón en los jobs de Intuit
public $tries = 8;
public $backoff = [30, 60, 120, 240, 480, 600, 900];
```

### 6.2 Retry en las llamadas HTTP

`app/Services/Http/SafeHttpClient.php` implementa la resiliencia a nivel de
petición:

```php
class SafeHttpClient
{
    public const MAX_RETRIES    = 5;
    public const BASE_DELAY_MS  = 2000;     // 2 segundos
    public const MAX_DELAY_MS   = 60000;    // 60 segundos
    public const DEFAULT_TIMEOUT = 60;
    public const CONNECT_TIMEOUT = 15;
}
```

**Política:**

| Regla | Detalle |
|------|---------|
| Reintentos | Hasta 5 |
| Backoff | Exponencial con **jitter**, entre 2 s y 60 s |
| Errores reintentables | `429`, `5xx` y errores de conexión |
| `Retry-After` | Se respeta, sea en segundos o fecha HTTP |
| Timeout total | 60 s |
| Timeout de conexión | 15 s |

> 🔑 **Por qué el jitter:** sin él, todos los workers que fallan al mismo tiempo
> reintentan al mismo tiempo y el proveedor vuelve a caer. El jitter
> desincroniza los reintentos.

---

## 7. Transacciones y trazabilidad

### 7.1 La tabla `transactions`

Antes de despachar un job asíncrono, DocuCenter registra la operación en la
tabla `transactions` (BD principal).

| Campo | Significado |
|-------|-------------|

**Evolución de la tabla:** 3 migraciones incrementales la construyeron
(`2025_04_20_223516`, `2025_08_20`, `2025_09_13`).

### 7.2 El servicio que la gestiona

`app/Services/OrganizationService.php` centraliza la resolución de la
organización activa y el tracking de transacciones.

```
API / Panel
   → createTransaction()      // status = pending
   → Job::dispatch()          // cola
   → Job actualiza la transacción:
       → status = processing
       → status = success | failed  (+ error_message)
```

### 7.3 Limpieza periódica

| Comando | Retención | Cron |
|---------|-----------|------|
| `maintenance:clean-transactions --days=90` | 90 días | Domingo 03:00 |
| `maintenance:clean-archives --days=90` | 90 días | Domingo 04:00 |
| `maintenance:clean-notifications --days=30` | 30 días | Domingo 02:00 |
| `CleanFailedJobsJob(30)` | 30 días | Diario 06:00 |

---

## 8. Observabilidad

### 8.1 Job Monitor

El panel expone `/admin/system/job_monitor` (Livewire en
`app/Http/Livewire/Admin/System/`) para observar:

| Aspecto | Detalle |
|---------|---------|
| Jobs en cola | Por cola y por estado |
| Jobs fallidos | Con su excepción y traza |
| Progreso | Estados granulares de las operaciones largas |
| Reintentos | Intentos y último error |

### 8.2 Logs de errores del PAC

Los fallos de emisión **no** se pierden: `PacErrorCaptureService::captureError()`
los registra en `pac_emission_errors` con el request y el response completos
(truncados), el número de intento y el código HTTP.

**Scopes disponibles** (ver [02 - Modelo de datos](02-modelos-datos.md#4-detalle-de-los-modelos-clave)):

| Scope | Uso |
|-------|-----|

**Dashboard:** `/admin/reports/pac_errors`.

### 8.3 Notificaciones

| Notificación | Cuándo |
|--------------|--------|

---

> Siguiente: [05 - Comandos de consola](05-comandos-consola.md)
