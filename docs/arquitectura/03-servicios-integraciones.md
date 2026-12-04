# 03 - Servicios e Integraciones

> Los **75 servicios** de `app/Services/`, los **18 contratos** que los
> abstraen, los **4 facades** y el patrón de **registro automático** que los
> conecta al contenedor de Laravel.

---

## 📑 Índice

1. [El patrón de servicios](#1-el-patron-de-servicios)
2. [Registro automático](#2-registro-automatico)
3. [Catálogo por dominio](#3-catalogo-por-dominio)
4. [Los servicios principales](#4-los-servicios-principales)
5. [Contratos](#5-contratos)
6. [Facades](#6-facades)
7. [Integraciones externas](#7-integraciones-externas)

---

## 1. El patrón de servicios

DocuCenter usa **Services + Contracts + Facades**. No hay `app/Repositories/`.

```
┌──────────────────────────────────────────┐
│  Controladores / Jobs / Livewire          │
│  (consumen el contrato, no la clase)      │
└───────────────┬──────────────────────────┘
                │ type-hint del contrato
                ▼
┌──────────────────────────────────────────┐
│  app/Contracts/  (18 interfaces)          │
└───────────────┬──────────────────────────┘
                │ binding automático
                ▼
┌──────────────────────────────────────────┐
│  app/Services/    (75 implementaciones)   │
└──────────────────────────────────────────┘
```

**Regla práctica:** el código que consume un servicio **type-hinta el
contrato**, nunca la implementación concreta. Esto permite fakes en tests
(`FakeZohoSelfClientService`, `FakeCloudbedsService`).

```php
// ✅ Correcto
public function __construct(private QuickBooksOnlineServiceContract $qb) {}

// ❌ Incorrecto
public function __construct(private QuickBooksOnlineService $qb) {}
```

---

## 2. Registro automático

`app/Utils/RegisterService.php` escanea `app/Contracts` y `app/Services` con
**reflection** y vincula cada interfaz con su implementación.

**Consecuencia:** para agregar un servicio basta con:
1. Crear la interfaz en `app/Contracts/`.
2. Crear la implementación en `app/Services/`.
3. Type-hintar la interfaz donde se use.

**No hay** que registrar nada en un service provider.

---

## 3. Catálogo por dominio

### 3.1 Facturación electrónica y PAC

| Servicio | Ubicación | Responsabilidad |
|----------|-----------|-----------------|
| `AlanubeService` | `app/Services/` | Emisión FE Panamá vía PAC Alanube, con detección automática del tipo de documento (01–09) |
| `AlanubeDomService` | `app/Services/` | Emisión de documentos fiscales dominicanos (DGII), 10 tipos (31–47) |
| `FEXmlService` | `app/Services/` | Constructor y firmador del XML FE Panamá (`http://dgi-fep.mef.gob.pa`): CUFE, `dGen`/`gItem`/`gTot`, firma RSA-SHA256, QR, envío SOAP |
| `HKAService` | `app/Services/` | PAC TheFactory HKA: construye el XML FE y se comunica por SOAP (`wsConn`) |
| `DigifactService` | `app/Services/` | PAC Digifact: autenticación JWT (30 días), certificación XML formato NUC, consulta por CUFE |
| `DigifactXmlBuilder` | `app/Services/` | Construye el XML NUC (Non-Uniform Commerce) para los 9 tipos de documento |
| `PacErrorCaptureService` | `app/Services/` | Captura errores de emisión PAC con request/response completos y truncados |

### 3.2 Contabilidad y ERP

| Servicio | Ubicación | Responsabilidad |
|----------|-----------|-----------------|
| `ACIcloudService` | `app/Services/` | **El mayor del repo** (45 métodos): sincronización bidireccional con Sage ACI Cloud |
| `QuickBooksOnlineService` | `app/Services/` | Integración bidireccional con QuickBooks Online (Intuit) |
| `ZohoSelfClientService` | `app/Services/` | Cliente base Zoho Books (OAuth2 Self Client, 56 métodos) |
| `ZohoGjeJournalImporter` | `app/Services/Zoho/` | Orquesta el envío del diario general a Zoho Books, con idempotencia por `reference_number` |
| `ZohoGjeJournalTransformer` | `app/Services/Zoho/` | Transforma `GJE_Header_Imp`/`GJE_Detail_Imp` al payload `POST /journals` |
| `ZohoAccountResolver` | `app/Services/Zoho/` | Resuelve la clave contable local → `account_id` numérico de Zoho, en cascada de 4 pasos |
| `XeroService` | `app/Services/Xero/` | Cliente HTTP de Xero API con OAuth2 (refresh 60 días), multi-tenant |
| `ZohoInvoiceService` | `app/Services/` | Facturas de Zoho Invoice |

### 3.3 POS y e-commerce

| Servicio | Ubicación | Responsabilidad |
|----------|-----------|-----------------|
| `ShopifyService` | `app/Services/` | Shopify por webhooks: clientes, pagos, órdenes, mapeo a e-docs y emisión FE |
| `LightspeedService` | `app/Services/` | Lightspeed Retail POS: webhooks, productos, ventas, métodos de pago, clientes, outlets, gift cards, FE |
| `LightspeedSerieRService` | `app/Services/` | Lightspeed Restaurant (Serie R): refresh de token OAuth, ventas, ítems, pagos, tiendas |
| `MaxgymService` | `app/Services/` | MaxGym POS: clientes, pagos, órdenes, análisis de montos, FE |
| `MeyparService` | `app/Services/` | MEYPAR (Colombia): órdenes con emisión integrada; RUC Panamá `222222222222` |
| `Kart21Service` | `app/Services/` | Importación desde POS Kart21 con precisión decimal configurable |
| `AlohaApiSetting` + jobs | `app/Jobs/Aloha/` | Importa tenders del día anterior al cierre de turno |
| `EzeeteService` | `app/Services/` | PMS hotelero Ezeete: autenticación, ítems, facturas incidentales y de huéspedes |
| `BooqableService` | `app/Services/` | API Booqable v4 (alquileres): upsert idempotente de clientes/productos y mapeo de custom fields |

### 3.4 Servicios del núcleo

| Servicio | Ubicación | Responsabilidad |
|----------|-----------|-----------------|
| `OrganizationService` | `app/Services/` | Resolución de organización activa y tracking de transacciones (éxito/fallo/procesando) |
| `TenantConnectionService` | `app/Services/` | Estado de conexión de las BDs tenant: detecta MySQL 1049, marca "desconectada" y evita reintentos |
| `FileUploadService` | `app/Services/` | 33 métodos: conversión PNG/JPEG, división de PDF, compresión, detección de tipo por contenido, storage |
| `LicenseService` / `LicenseVerificationService` | `app/Services/` | Verificación de licencia por RUC + punto de venta |

### 3.5 IA, OCR y Drive

| Servicio | Ubicación | Responsabilidad |
|----------|-----------|-----------------|
| `DocumentAIService` | `app/Services/` | **El más complejo**: OCR de facturas vía Google Document AI (REST + gRPC), validación, formateo a `PurchaseHeader`/`Details`, entrenamiento de modelos y workbench |
| `GoogleDriveService` | `app/Services/` | Organiza y sube XML a Google Drive por `RUC-DV/Año/Mes` (OAuth o Service Account) |
| `GoogleOAuthService` | `app/Services/` | Autenticación Google |
| `WeirdBotService` | `app/Services/` | Chatbot con IA: registro de webhooks, configuración de BD, plantillas, chat y uso |

### 3.6 Infraestructura

| Servicio | Ubicación | Responsabilidad |
|----------|-----------|-----------------|
| `SafeHttpClient` | `app/Services/Http/` | Cliente Guzzle con 5 reintentos, backoff exponencial + jitter (2–60 s) y respeto de `Retry-After` en 429 |
| `RegisterService` | `app/Utils/` | Binding automático de contratos a implementaciones |

### 3.7 Servicios por subdirectorio

| Subdirectorio | Archivos | Contenido |
|---------------|---------|-----------|
| `app/Services/Zoho/` | 18 | Toda la integración Zoho (jobs, transforms, resolvers) |
| `app/Services/Cloudbeds/` | 6 | OAuth 2.0, catálogos, clasificación de líneas, destino, config Zoho |
| `app/Services/Docuclickai/` | 1 | `DocuclickaiSummaryService` — consolidación de OCR de notas de crédito |
| `app/Services/QuickBooks/` | 1 | `QuickBooksContactValidator` |
| `app/Services/Xero/` | 1 | `XeroService` |
| `app/Services/Http/` | 1 | `SafeHttpClient` |
| `app/Services/Webhook/` | 1 | Dispatch de webhooks salientes |

---

## 4. Los servicios principales

### `ACIcloudService` — el corazón de la integración con el ERP

| Atributo | Valor |
|----------|-------|
| Ubicación | `app/Services/ACIcloudService.php` |
| Métodos | ~40+ |
| Contrato | `ACIcloudServiceContract` |

Sincroniza **bidireccionalmente**: clientes, vendors, productos, ventas, compras,
GJE, inventario, recibos, notas de crédito y pagos.

**Endpoints expuestos:** 41 rutas bajo `/api/acicloud/*` (ver
[14 - Referencia API](14-referencia-api.md)).

### `DocumentAIService` — OCR estructurado

| Atributo | Valor |
|----------|-------|
| Ubicación | `app/Services/DocumentAIService.php` |
| Contrato | `CloudVisionServiceContract` (parcial) |

**Dos modos de invocación:**

| Modo | Transporte | Uso |
|------|-----------|-----|
| REST | `POST https://{location}-documentai.googleapis.com/v1/projects/{p}/locations/{l}/processors/{id}/processorVersions/{v}:process` | Panel web, sin gRPC |
| gRPC | Credenciales de service account lazy | Jobs en background |

**Métodos principales:**

| Método | Responsabilidad |
|--------|-----------------|
| `processInvoiceRestAPI($pdf, $mimeType)` | Procesa un PDF y devuelve la factura estructurada |
| `validateInvoiceData()` | Valida los datos extraídos |
| `formatForPurchaseHeader()` | Mapea a `PurchaseHeaderImp` |
| `formatForPurchaseDetails()` | Mapea a `PurchaseDetailImp` |
| `uploadTrainingDataset()` | Sube el dataset a GCS |
| `configureProcessorSchemas()` | Configura los esquemas del processor |
| `startTraining()` / `checkTrainingStatus()` | Ciclo de entrenamiento |
| `importPDFsToWorkbench()` | Importa PDFs al Workbench |
| `addAnnotationsToDocument()` | Añade anotaciones |
| `listWorkbenchDocuments()` | Lista los documentos del workbench |

**Payload de ejemplo:**

```json
{
  "skipHumanReview": true,
  "rawDocument": { "mimeType": "application/pdf", "content": "<base64>" }
}
```

### `SafeHttpClient` — resiliencia HTTP

```php
// app/Services/Http/SafeHttpClient.php
// 5 reintentos, backoff exponencial + jitter (2-60 s), respeta Retry-After en 429
```

> 🔑 **Regla:** toda llamada a un API externo debe usar `SafeHttpClient`, no el
> cliente HTTP de Laravel pelado. Los reintentos con jitter evitan el
> *thundering herd* contra el proveedor.

### `ZohoAccountResolver` — mapeo contable

Resuelve la clave contable local → `account_id` numérico de Zoho en **4 pasos**:

| Origen de la clave | Contexto |
|--------------------|----------|
| `GL_Account` | InvuPOS |
| `internalTransactionCode` | Cloudbeds |

> 🔑 **Detalle crítico del signo:** en `ZohoGjeJournalTransformer`, `Amount > 0`
> → **débito** y `Amount < 0` → **crédito**. Escribirlo al revés contabiliza al
 revés toda la contabilidad enviada a Zoho.

---

## 5. Contratos

Las 18 interfaces de `app/Contracts/`:

| Contrato | Servicio que implementa |
|----------|------------------------|
| `ACIcloudServiceContract` | `ACIcloudService` |
| `AlanubeDomServiceContract` | `AlanubeDomService` |
| `CloudVisionServiceContract` | `DocumentAIService` |
| `ExchangerateServiceContract` | Servicio de tasas de cambio |
| `LocationServiceContract` | Servicio de ubicaciones (provincias, distritos) |
| `MaxgymServiceContract` | `MaxgymService` |
| `OrganizationServiceContract` | `OrganizationService` |
| `PHPMailerServiceContract` | Servicio de correo |
| `PlusMovilInvoiceServiceContract` | `PlusMovilInvoiceService` |
| `QuickBooksOnlineServiceContract` | `QuickBooksOnlineService` |
| `ShopifyServiceContract` | `ShopifyService` |
| `LightspeedServiceContract` | `LightspeedService` |
| `LightspeedSerieRServiceContract` | `LightspeedSerieRService` |
| `FileUploadServiceContract` | `FileUploadService` |
| `TCPDFRServiceContract` | Servicio de generación de PDF |
| `XeroServiceContract` | `XeroService` |
| `EzeeteServiceContract` | `EzeeteService` |
| `Kart21ServiceContract` | `Kart21Service` |

---

## 6. Facades

| Facade | Resuelve a | Propósito |
|--------|-----------|-----------|
| `OrganizationFacade` | `OrganizationService` | Acceso a la organización activa |
| `ImportDataFacade` | `ImportData` | Pipeline de importación de XML/PDF/OCR |
| `HelperFacade` | `Helper` | Utilidades generales |
| `BaseFacade` | — | Base común de los facades |

---

## 7. Integraciones externas

Catálogo resumido. El detalle completo está en
[12 - Catálogo de integraciones](12-catalogo-integraciones.md).

| Integración | Servicio | Tipo |
|-------------|----------|------|
| Sage ACI Cloud | `ACIcloudService` | ERP (bidireccional, 41 endpoints) |
| Sage 50 / Sage Connect | `ImportSage50`, `app/Utils/` | ERP local (Excel/PDF) |
| QuickBooks Online | `QuickBooksOnlineService` | Contabilidad |
| Zoho Books / Invoice | `ZohoSelfClientService` + `app/Services/Zoho/` | Contabilidad (18 archivos) |
| Xero | `XeroService` | Contabilidad |
| Shopify | `ShopifyService` | E-commerce |
| Lightspeed Retail | `LightspeedService` | POS |
| Lightspeed Serie R | `LightspeedSerieRService` | POS restaurante |
| InvuPOS | 21 jobs en `app/Jobs/Invupos/` | POS |
| PlusMovil | `PlusMovilInvoiceService` | Facturación móvil |
| MaxGym | `MaxgymService` | POS gimnasio |
| Meypar | `MeyparService` | POS (Colombia) |
| Kart21 | `Kart21Service` | POS |
| Aloha | Jobs `Aloha/` | POS estación de servicio |
| Ezeete | `EzeeteService` | PMS hotelero |
| Booqable | `BooqableService` | Alquileres |
| Cloudbeds | `app/Services/Cloudbeds/` | PMS hotelero |
| Magaya | `ImportMagaya` | Importación Excel |
| Fikable | `ImportConfigurationFikable` | Contabilidad |
| SQL Server | Modelos `ST*` | Fuel station |
| Google Drive | `GoogleDriveService` | Respaldo de XML y emails |
| Google Document AI | `DocumentAIService` | OCR estructurado |
| Alanube | `AlanubeService` | PAC Panamá |
| Alanube DOM | `AlanubeDomService` | PAC Rep. Dominicana |
| HKA | `HKAService` | PAC Panamá |
| Digifact | `DigifactService` | PAC Panamá |
| WeirdBot | `WeirdBotService` | Chatbot con IA |
| Apconecta | `ApconectaController` | WhatsApp IA |

---

> Siguiente: [04 - Jobs y colas](04-jobs-colas.md)
