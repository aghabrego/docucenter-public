# 12 - Catálogo de Integraciones

> Las **28 integraciones externas** de DocuCenter: qué hace cada una, dónde vive
> el código, cómo se autentica y qué jobs la mueven.

---

## 📑 Índice

1. [Mapa de integraciones](#1-mapa-de-integraciones)
2. [Sistemas contables](#2-sistemas-contables)
3. [ERP](#3-erp)
4. [POS y e-commerce](#4-pos-y-e-commerce)
5. [PMS hoteleros y alquileres](#5-pms-hoteleros-y-alquileres)
6. [Proveedores de certificación](#6-proveedores-de-certificacion)
7. [Servicios de Google](#7-servicios-de-google)
8. [Others](#8-otros)
9. [Comparativa de autenticación](#9-comparativa-de-autenticacion)

---

## 1. Mapa de integraciones

| Categoría | Integraciones |
|-----------|---------------|
| **Contabilidad** | QuickBooks Online, Zoho Books, Zoho Invoice, Xero |
| **ERP** | Sage ACI Cloud, Sage 50 / Sage Connect |
| **POS** | Lightspeed Retail, Lightspeed Serie R, InvuPOS, Aloha, MaxGym, Meypar, Kart21, Ezeete |
| **E-commerce** | Shopify, Booqable |
| **PMS / Hotelería** | Cloudbeds, Ezeete |
| **PAC** | Alanube (PA), Alanube DOM (RD), TheFactory HKA, Digifact |
| **Google** | Document AI, Cloud Vision, Google Drive, OAuth |
| **Otros** | Apconecta, WeirdBot, PlusMovil, Magaya, Fikable, SQL Server |

---

## 2. Sistemas contables

### 2.1 QuickBooks Online (Intuit)

| Aspecto | Detalle |
|---------|---------|
| Servicio | `app/Services/QuickBooksOnlineService.php` |
| Contrato | `QuickBooksOnlineServiceContract` |
| Validación de contactos | `app/Services/QuickBooks/QuickBooksContactValidator.php` |
| Jobs | `CreateSaleQuickBooksJob`, `CreateCreditNoteQuickBooksJob`, `SendSaleToQuickBooksJob` |
| Jobs Intuit | `UpdateIntuitOrdersJob`, `CreateIntuitBillsJob`, `UpdateQuickBooksInvoicesJob`, `UpdateIntuitFEJob` |
| Colas | `sales`, `intuit` |
| Comando | `word:update-intuit-orders` (02:00 diario) |
| Sincroniza | Facturas, clientes, ítems, cuentas, impuestos, órdenes, notas de crédito |

**El mecanismo de reintento con backoff largo:**

```php
// app/Jobs/Intuit/UpdateIntuitFEJob.php
public $tries   = 8;
public $backoff = [30, 60, 120, 240, 480, 600, 900];
```

**Los estados de `UpdateIntuitOrdersJob`:**

```
INIT → PROCESSING → PAYMENT_SYNC → FINALIZING → COMPLETED
```

**El estado de sincronización vive en `fe_header`:**

| Columna | Propósito |
|---------|-----------|
| `fe_sync_status` | `pending` / `processing` / `completed` / `failed` |
| `fe_sync_step` | Paso actual (para diagnóstico) |
| `fe_customer_id` | Id del cliente en QuickBooks |
| `fe_invoice_id` | Id de la factura en QuickBooks |
| `fe_sync_errors` | Errores (2000 chars) |
| `fe_last_attempt` | Timestamp del último intento |

### 2.2 Zoho Books / Zoho Invoice

| Aspecto | Detalle |
|---------|---------|
| Servicio base | `app/Services/ZohoSelfClientService.php` (56 métodos, OAuth2 Self Client) |
| Módulo | `app/Services/Zoho/` — **18 archivos** |
| Jobs | `app/Jobs/Zoho/` (4) |
| Cola | `zoho` |

**Los 18 archivos de `app/Services/Zoho/`:**

| Archivo | Responsabilidad |
|---------|-----------------|
| `ZohoAccountResolver` | Resuelve la clave contable local → `account_id` de Zoho (4 pasos) |
| `ZohoGjeJournalImporter` | Orquesta el envío del diario general, con idempotencia por `reference_number` |
| `ZohoGjeJournalTransformer` | Transforma GJE al payload `POST /journals` |
| `ZohoBillImporter` | Importa facturas de compra |
| `ZohoInvoiceImporter` / `ZohoInvoiceTransformer` | Importa y transforma facturas |
| `ZohoChartOfAccountsImporter` | Importa el plan de cuentas |
| `ZohoPurchaseOrderImporter` / `ZohoPurchaseOrderTransformer` | Órdenes de compra |
| `ZohoCloudbedsAccountService` | Cuentas para facturas de Cloudbeds |
| `ZohoCloudbedsInvoiceImporter` / `ZohoCloudbedsInvoiceTransformer` | Facturas de Cloudbeds |
| `ZohoCloudbedsItemService` | Ítems de Cloudbeds |
| `ZohoContactSearchService` | Búsqueda de contactos |
| `ZohoCustomFieldsHelper` | Campos personalizados |
| `ZohoFeBillTransformer` | Transformación de FE a bill |
| `ZohoJournalAccountService` | Cuentas para journals |
| `ZohoReceivableCustomerService` | Clientes por cobrar |

> 🔑 **El signo en `ZohoGjeJournalTransformer`:** `Amount > 0` → **débito**,
> `Amount < 0` → **crédito**. Escribirlo al revés contabiliza al revés toda la
> contabilidad enviada a Zoho.

**El mapeo contable en cascada de 4 pasos:**

| Origen de la clave | Contexto |
|--------------------|----------|
| `GL_Account` | InvuPOS |
| `internalTransactionCode` | Cloudbeds |
| (continúa la cascada) | — |

### 2.3 Xero

| Aspecto | Detalle |
|---------|---------|
| Servicio | `app/Services/Xero/XeroService.php` |
| Contrato | `XeroServiceContract` |
| Auth | OAuth2 (refresh de 60 días) |
| Webhook | `POST /api/xero/webhook` (HMAC-SHA256) |
| Job | `ProcessXeroWebhookJob` (cola `xero`) |
| Comandos | `app/Console/Commands/Xero/` (4) |

---

## 3. ERP

### 3.1 Sage ACI Cloud

| Aspecto | Detalle |
|---------|---------|
| Servicio | `app/Services/ACIcloudService.php` (45 métodos) |
| Contrato | `ACIcloudServiceContract` |
| Controlador | `app/Http/Controllers/Sage/ACIcloudController.php` |
| Endpoints | **41** en `/api/acicloud/*` |
| Job | `CreateSaleAciCloudJob` (cola `sales`) |
| Jobs | `app/Jobs/ACI/` |

Es la integración **más completa**: clientes, vendors, productos, ventas,
compras, GJE, inventario, recibos, notas de crédito y pagos, en ambas
direcciones.

> 📖 Detalle por endpoint en
> [api/sage-acicloud/](../api/sage-acicloud/index.md).

### 3.2 Sage 50 / Sage Connect

| Aspecto | Detalle |
|---------|---------|
| Utils | `app/Utils/ImportSage50.php` |
| Controlador | `app/Http/Controllers/Sage50/PurchaseSeatController.php` |
| Livewire | `app/Http/Livewire/Admin/Sage50/` (31 componentes) |
| Comandos | `app/Console/Commands/Sage50/` (7) |
| Sesión | `Companysession` (`CompanySession`, con `db_password` cifrado) |

**Comandos representativos:**

| Comando | Propósito |
|---------|-----------|
| `Sage50/MigrateTendersToReceiptsCommand` | Migra tenders a recibos |
| `MoveFuelShift` | Mueve el turno de combustible |
| `NormalizeTaxableCommand` | Normaliza la condición de gravabilidad |
| `ReconcileTaxableCommand` | Concilia la gravabilidad |

---

## 4. POS y e-commerce

### 4.1 Shopify

| Aspecto | Detalle |
|---------|---------|
| Servicio | `app/Services/ShopifyService.php` |
| Contrato | `ShopifyServiceContract` |
| Job | `CreateSaleShopifyJob` (cola `sales`) |
| Mecanismo | Webhooks → clientes, pagos, órdenes → e-docs → FE |

### 4.2 Lightspeed

**Retail (X-Series):**

| Aspecto | Detalle |
|---------|---------|
| Servicio | `app/Services/LightspeedService.php` |
| Jobs | `CreateSaleLightspeedJob`, `SetSalesOrdersJob` |
| Comando | `word:update-lightspeed-module` (`0 */5 * * *`) |

**Serie R (Restaurante):**

| Aspecto | Detalle |
|---------|---------|
| Servicio | `app/Services/LightspeedSerieRService.php` |
| Jobs | `app/Jobs/LightspeedSerieR/` |
| Comando | `word:update-lightspeed-serie-r` (cada 2 h) |

> 🔑 **El viaje de vuelta:** `SetSalesOrdersJob` **devuelve el CUFE y el QR**
> a Lightspeed, para que el ticket impreso contenga el código fiscal.

### 4.3 InvuPOS

| Aspecto | Detalle |
|---------|---------|
| Jobs | `app/Jobs/Invupos/` — **20 jobs** |
| Comandos | `app/Console/Commands/Invupos/`, `app/Console/Commands/POS/*Invupos*` |
| Catálogos | 13 modelos (`item_categories_invupos`, `payments_invupos`, `taxes_invupos`…) |
| Comando | `word:update-invu-pos-module` (cada 30 min) |
| Evento | `Fikable\CreateOrderEvent` (relacionado) |

**Los 13 catálogos sincronizados:**

| Catálogo | Modelo |
|----------|--------|
| Categorías | `Itemcategoryinvupos` |
| Subcategorías | `Itemsubcategoryinvupos` |
| Categorías de compra | `Purchasecategoryinvupos` |
| Métodos de pago | `Typepaymentinvupos` |
| Descuentos | `Typediscountinvupos` |
| Impuestos | `Taxinvupos` |
| Ítems de caja | `JournalCashierItemInvupos` |
| Clases de ítem | `Itemclass` |

### 4.4 Los demás POS

| POS | Servicio | Job | Nota |
|-----|----------|-----|------|
| **MaxGym** | `MaxgymService` | `CreateSaleMaxgymJob` | Cola `create_sale_maxgym`; validación de RUC propia |
| **Meypar** | `MeyparService` | `CreateSaleMeyparJob` | **Colombia**; RUC Panamá `222222222222` por defecto |
| **Kart21** | `Kart21Service` | `CreateSaleKart21Job` | Cola `create_sale_kart`; precisión decimal configurable |
| **Aloha** | — | `AlohaImportTendersJob` | Cola `aloha`; importa tenders al GJE |
| **Ezeete** | `EzeeteService` | `Ezee/SalesJob` | PMS; facturas de huéspedes e incidentales |

---

## 5. PMS hoteleros y alquileres

### 5.1 Cloudbeds

| Aspecto | Detalle |
|---------|---------|
| Servicios | `app/Services/Cloudbeds/` (6 archivos) |
| Auth | OAuth 2.0 |
| Configuración | `ImportConfigurationCloudbeds` |
| Mapeo de ítems | `CloudbedsItemMap` |
| Jobs | `Cloudbeds/ImportInvoicesJob`, `Cloudbeds/UploadSalesZohoJob` |
| Comandos | `app/Console/Commands/Cloudbeds/` (3) |

**El ciclo diario:**

```
03:30  cloudbeds:download-invoices --days=0   →  ImportInvoicesJob  →  Sales_Header_Imp
04:30  cloudbeds:upload-sales-zoho            →  UploadSalesZohoJob →  Zoho Books
```

### 5.2 Ezeete

PMS con autenticación propia, ítems, facturas incidentales y de huéspedes.

### 5.3 Booqable

| Aspecto | Detalle |
|---------|---------|
| Servicio | `BooqableService` (API v4) |
| Jobs | `app/Jobs/Booqable/` (7) |
| Comandos | `ExportBooqable*` |
| Particularidad | Upsert **idempotente** de clientes y productos; mapeo de custom fields |

---

## 6. Proveedores de certificación

| PAC | País | Servicio | Endpoints |
|-----|------|----------|-----------|
| **Alanube** | Panamá | `AlanubeService` | `/invoices`, `/credit-notes`, `/debit-notes` |
| **Alanube DOM** | Rep. Dominicana | `AlanubeDomService` | 10 tipos (31–47) |
| **TheFactory HKA** | Panamá | `HKAService` + `FEXmlService` | SOAP (`wsConn`) |
| **Digifact** | Panamá | `DigifactService` + `DigifactXmlBuilder` | REST; JWT de 30 días |

> 📖 El detalle completo de los flujos está en
> [10 - Flujos de facturación electrónica](10-flujos-facturacion-electronica.md).

---

## 7. Servicios de Google

### 7.1 Google Document AI

| Aspecto | Detalle |
|---------|---------|
| Servicio | `app/Services/DocumentAIService.php` (17 métodos) |
| Modo REST | `POST https://{location}-documentai.googleapis.com/v1/.../processorVersions/{v}:process` |
| Modo gRPC | Service account lazy |
| Modelo | `DocumentAITrainingDocument` (`document_ai_training_documents`) |
| Comandos | `app/Console/Commands/Analysis/` (15) |

**Los 15 comandos de análisis:**

| Comando | Propósito |
|---------|-----------|
| `documentai:verify` | Verificar la configuración |
| `documentai:debug-ocr {--document=}` | Depurar el OCR paso a paso |
| `docai:generate-json-files {--limit=20}` | Genera JSON con OCR y anotaciones |
| `documentai:generate-training-with-ocr {--timestamp=}` | Dataset con `textAnchor` real |
| `documentai:prefill-annotations {--timestamp=}` | Pre-llena anotaciones con OCR + Invoice Parser |
| `documentai:import-annotations-to-panel` | Importa al panel de training |
| `documentai:add-annotations {operation_name}` | Añade anotaciones a documentos importados |
| `documentai:check-import-status {operation?}` | Estado de la importación al Workbench |
| `documentai:delete-workbench-docs {--all}` | Elimina documentos del dataset |

> 📖 Ver la guía completa en
> [document-ai-training-workflow.md](../document-ai-training-workflow.md).

### 7.2 Google Cloud Vision

`app/Utils/CloudVision.php` — OCR de facturas (PDF e imagen). Se usa en el
pipeline de importación cuando el documento no es XML.

### 7.3 Google Drive

| Aspecto | Detalle |
|---------|---------|
| Servicio | `GoogleDriveService` |
| OAuth | `GoogleOAuthService` |
| Modelo | `GoogleDriveUpload` |
| Organización | Por `RUC-DV/Año/Mes` |
| Comando | `drive:authorize`, `emails:backup-to-drive --all --queue` (domingo 07:00) |

---

## 8. Otros

| Integración | Ubicación | Propósito |
|-------------|-----------|-----------|
| **Apconecta** | `V1\ApconectaController` | WhatsApp con IA; crea estimados en Zoho |
| **WeirdBot** | `WeirdBotService` | Chatbot con IA; webhook con token en la URL |
| **PlusMovil** | `PlusMovilInvoiceService` | Proformas y facturas; access tokens; comando `word:update-plusmovil-module` (03:00) |
| **Magaya** | `ImportMagaya` + 4 imports | Importación Excel de clientes, productos, vendors y precios |
| **Fikable** | `ImportConfigurationFikable`, `Typepaymentfikable` | Cuentas contables y tipos de pago; evento `CreateOrderEvent` |
| **SQL Server** | Modelos `ST*` + `app/Jobs/SqlServer/` | Fuel station: facturas, vendors, costos |
| **DocuClickAI** | `app/Services/Docuclickai/` | OCR de notas de crédito en PDF; cola `docuclickai` |

---

## 9. Comparativa de autenticación

| Integración | Método | Renovación |
|-------------|--------|------------|
| QuickBooks | OAuth 2.0 | `word:update-intuit-orders` |
| Zoho | OAuth 2.0 Self Client | Manual / por comando |
| Xero | OAuth 2.0 (refresh 60 días) | `ProcessXeroWebhookJob` |
| Lightspeed | OAuth 2.0 | `word:create-access-token` (30 min) |
| Lightspeed Serie R | OAuth 2.0 | `word:create-access-token-serie-r` (30 min) |
| Cloudbeds | OAuth 2.0 | `cloudbeds:auth --refresh-all` (2 h) |
| InvuPOS | Access token | `word:create-access-token` (30 min) |
| PAC (HKA, Digifact) | Token / JWT | `word:create-access-token-apc` (30 min), `digifact:refresh-token` (07:00) |
| Google | OAuth 2.0 / Service Account | `drive:authorize` |
| PlusMovil | Access token | `word:update-plusmovil-module` |
| Xero (webhook) | HMAC-SHA256 | — |
| WeirdBot (webhook) | Token en la URL (`hash_equals`) | — |

> 🔑 **Regla general:** las credenciales de las integraciones se guardan en las
> tablas `*_configurations` de la **BD principal**, indexadas por
> `organization_id`. Nunca en el tenant.

---

> Siguiente: [13 - Reglas de negocio y validaciones](13-reglas-negocio-validaciones.md)
