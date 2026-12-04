# 16 - Arquitectura de Testing

> Los **137 archivos de test** y **40 fixtures binarios**: qué cubre cada suite,
> qué está sin cubrir y cómo ejecutar cada cosa.

---

## 📑 Índice

1. [Estructura](#1-estructura)
2. [Los tests de Feature](#2-los-tests-de-feature)
3. [Los tests de Unit](#3-los-tests-de-unit)
4. [Los fakes](#4-los-fakes)
5. [Los fixtures](#5-los-fixtures)
6. [Ejecución](#6-ejecucion)
7. [Cobertura y huecos](#7-cobertura-y-huecos)
8. [Scripts de testing](#8-scripts-de-testing)

---

## 1. Estructura

```
tests/
├── TestCase.php
├── CreatesApplication.php
├── phpunit.xml
│
├── Feature/              26 tests  (integración, con HTTP y BD)
│   ├── Migrations/        7 archivos (tablas ST del fuel station)
│   └── 40 fixtures binarios (.xml, .pdf, .png, .bin)
│
└── Unit/                111 tests  (lógica aislada, sin BD)
    ├── Services/         44   (+ 5 fakes)
    ├── Jobs/             20
    ├── Helpers/           9
    ├── Livewire/          8
    ├── Requests/          4
    ├── Http/              3
    ├── Controllers/       2
    ├── QuickBooks/        1
    ├── Reports/           1
    └── Utils/             1
```

**Total: 137 archivos PHP + 40 fixtures.**

### 1.1 La distinción

| | Feature | Unit |
|---|---------|------|
| **Toca la BD** | Sí | No |
| **Toca el HTTP** | Sí (a veces) | No (con `Http::fake()`) |
| **Velocidad** | Lento | Rápido |
| **Verifica** | Que las piezas encajan | Que la lógica es correcta |

---

## 2. Los tests de Feature

26 tests que verifican la integración completa.

### 2.1 Facturación electrónica

| Test | Qué verifica |
|------|--------------|
| `EmitObjectTest.php` | **El flujo de emisión completo** |
| `ImportXmlTest.php` | La importación de XML |
| `ImportPedComGlTest.php` | El campo de pedido de compra (`gPedComGl`) |
| `ImportUsingCertificateTest.php` | La importación con certificado |
| `GuatemalaFormatTest.php` | El formateo fiscal de Guatemala |

### 2.2 Integraciones

| Test | Qué verifica |
|------|--------------|
| `ACIcloudServiceTest.php` | La sincronización con ACI Cloud |
| `ACIcloudCustomerCreditMemoTest.php` | Las notas de crédito de ACI Cloud |
| `CreateSaleAciCloudListaFormaPagoTest.php` | La lista de formas de pago |
| `CreateSaleAciCloudWithEmissionTipoRucTest.php` | El `dTipoRuc` en la emisión |
| `QuickBooksDuplicateCustomerTest.php` | La deduplicación de clientes en QB |
| `CreateCreditNoteQuickbooksTest.php` | Las notas de crédito de QB |
| `ZohoPurchaseOrderImportTest.php` | La importación de órdenes de compra a Zoho |
| `XeroWebhookSyncTest.php` | El webhook de Xero |
| `MeyparApiTest.php` / `MeyparIntegrationTest.php` | La integración de Meypar |
| `SQLServerTest.php` | El módulo fuel station |
| `DocuclickaiSummaryServiceTest.php` | La consolidación OCR de DocuClickAI |
| `CloudVisionTest.php` | El OCR de Cloud Vision |
| `DocumentAIServiceTest.php` | El OCR de Document AI |
| `BillImportTest.php` | La importación de facturas de compra |
| `CustomsFileTest.php` | Los archivos aduanales |

### 2.3 Casos de negocio puntuales

| Test | Qué verifica |
|------|--------------|
| `EnsureCustomerForReceiptTest.php` | Que el cliente existe antes de crear un recibo |
| `StoreOrderConsumidorFinalCustomerIdTest.php` | El cliente de consumidor final en órdenes |
| `FillableTest.php` | La creación de bases de datos desde los stubs |
| `LocationServiceTest.php` | El servicio de ubicaciones |
| `PHPMailerTest.php` | El envío de correo |

---

## 3. Los tests de Unit

111 tests de lógica aislada.

### 3.1 Services — 44 tests

La suite más grande. Está **concentrada en las integraciones**:

| Grupo | Tests | Cubren |
|-------|-------|--------|
| **Zoho** | 15 | `ZohoGjeJournalImporter`, `ZohoGjeJournalTransformer`, `ZohoAccountResolver`, `ZohoCloudbedsInvoiceImporter`, `ZohoCloudbedsInvoiceTransformer`, `ZohoCloudbedsAccountService`, `ZohoCloudbedsItemService`, `ZohoChartOfAccountsImporter`, `ZohoInvoiceTransformer`, `ZohoJournalAccountService`, `ZohoContactType`, `ZohoSyncMonitorManualSend`, `ZohoPurchaseOrder`, `WebhookCapabilitiesJournalEntries` |
| **MaxGym** | 8 | Cálculo de montos, ambos webhooks, validación de RUC, información de facturación |
| **Cloudbeds** | 7 | Catálogo, destino, activación de feature, importación de facturas, clasificación de líneas, token |
| **QuickBooks** | 3 | `QuickBooksOnlineService`, orden y campos de vendedor, fix de descuento en `storeOrder` |
| **PlusMovil** | 2 | `PlusMovilInvoiceService` (real y simplificado), mock HTTP |
| **Otros** | 9 | `TenantConnectionService`, `CustomerIdResolver`, `ImportConfigurationCloudbeds`, `UploadSalesZohoCommand` |

### 3.2 Jobs — 20 tests

| Grupo | Tests |
|-------|-------|
| **Intuit** | 4 — `UpdateIntuitOrdersJobTest`, `UpdateIntuitOrdersJobSimpleTest`, `UpdateIntuitOrdersJobUnitTest`, `CreateSaleQuickBooksJobFiscalValidationTest` |
| **Cloudbeds** | 3 |
| **Zoho** | 2 |
| **Panama** | 2 — `PanamaDailyEntryJobTest`, `PanamaPaymentsMadeJobTest` |
| **CreateJournalEntrySummary** | 4 |
| **PAC / importación** | 3 — `DownloadPacFileJobE2ETest`, `ImportZipXmlInvoicesJobTest`, `ExtractCufeFromInvoiceNoteTest` |
| **Otros** | 2 — `GenerateReferenceOrganizationNameTest`, `UploadSalesGeneralDiaryZohoJobTest` |

### 3.3 Helpers — 9 tests

Los helpers con más reglas de negocio tienen test propio:

| Helper | Tests | Qué prueba |
|--------|-------|------------|
| `PanamaRucHelper` | **3** | `PanamaRucHelperTest`, `PanamaRucHelperDetectContributorTypeTest`, `PanamaRucHelperRespectDeclaredTipoRucTest` |
| `CufeValidationHelper` | 1 | El formato del CUFE |
| `ReceiverTypeHelper` | 1 | El tipo de receptor |
| `CountryCodeHelper` | 1 | Los códigos de país |
| `EmailValidationHelper` | 1 | La validación de emails |
| `OrderInterestHelper` | 1 | El interés de órdenes |
| `CustomFieldsValidator` | 1 | Los campos personalizados |

### 3.4 Livewire — 8 tests

Tests de componentes del panel con `Livewire::test()`.

### 3.5 Requests — 4 tests

Validación de los Form Requests de **QuickBooks** y **Lightspeed**.

### 3.6 Los demás

| Carpeta | Tests | Contenido |
|---------|-------|-----------|
| `Http/` | 3 | Middleware |
| `Controllers/` | 2 | Controladores |
| `QuickBooks/` | 1 | QB aislado |
| `Reports/` | 1 | Reportes |
| `Utils/` | 1 | Utilidades |

---

## 4. Los fakes

5 clases fake en `tests/Unit/Services/` que sustituyen servicios reales:

| Fake | Sustituye a |
|------|--------------|
| `FakeCloudbedsService` | `CloudbedsService` |
| `FakeZohoSelfClientService` | `ZohoSelfClientService` |
| `FakeZohoAccountResolver` | `ZohoAccountResolver` |
| `FakeZohoInvoicesClientService` | Cliente de facturas de Zoho |
| `FakeZohoItemsClientService` | Cliente de ítems de Zoho |

> 🔑 **Este es el patrón que hace posible testear Zoho sin red.** El job recibe
> el **contrato**, no la implementación, y el test inyecta el fake.

---

## 5. Los fixtures

40 archivos binarios en `tests/Feature/`, usados por los tests de importación.

| Tipo | Ejemplos | Para qué |
|------|----------|----------|
| **XML de FE** | `FE-Venta-2023-20230000000152259305.xml`, `195-0000000468_A.xml`, `WEBPOS-SUPER99 00500070000051110.xml`, `0000004199.xml` | Probar la importación |
| **PDF** | `FE-20230000000577514894.pdf`, `FE-20230000000176922980.pdf` | Probar el OCR |
| **PNG** | `FE-20230000000226339632.png`, `FE-20230000000176922980.png` | Probar OCR de imagen |
| **BIN** | `2Jx6VoRcCEnMxz9e4w6MX3Pwvk8y8Any8eXaN8pW.bin` | Factura en formato binario |

> 🔑 **Los fixtures son datos fiscales reales** (con CUFE). No los modifiques:
> los tests comparan contra valores esperados exactos.

---

## 6. Ejecución

```bash
# Todo
php artisan test

# Solo Unit (rápido)
php artisan test --testsuite=Unit

# Solo Feature
php artisan test --testsuite=Feature

# Un archivo
php artisan test tests/Feature/EmitObjectTest.php

# Un método
php artisan test --filter=test_import_xml

# Con cobertura
php artisan test --coverage
```

**Configuración:** `phpunit.xml` + `phpunit/phpunit ^9.5.10`, `mockery/mockery
^1.4.4`, `nunomaduro/collision ^6.1`.

### 6.1 El entorno de pruebas

Los tests de Feature necesitan la BD de pruebas y las tablas multi-tenant:

```bash
./scripts/setup-testing-db.sh
./scripts/setup-testing-multitenant-tables.sh
```

---

## 7. Cobertura y huecos

### 7.1 Lo que está bien cubierto

| Área | Cobertura |
|------|-----------|
| Zoho (el módulo más complejo) | **Muy alta** — 15 tests de services + 2 de jobs |
| MaxGym | **Alta** — 8 tests |
| Cloudbeds | **Alta** — 7 + 3 |
| QuickBooks | **Media-alta** — 3 + 4 de jobs + 4 de requests |
| Helpers de dominio | **Alta** — 9 tests |
| Emisión de FE | **Alta** — `EmitObjectTest` + `ImportXmlTest` |
| IntuPOS | ⚠️ **Baja** — sin tests de services |

### 7.2 Los huecos

| Hueco | Impacto |
|-------|---------|
| **Sin tests de `app/Services/AlanubeService.php`** | El PAC principal de Panamá no tiene test unitario |
| **Sin tests de `app/Services/FEXmlService.php`** | La firma XML no se verifica automáticamente |
| **Sin tests de `HKAService` / `DigifactService`** | Los otros dos PAC tampoco |
| **Sin tests de `app/Services/ACIcloudService.php`** unitarios** | Solo hay un test de feature |
| **Sin tests de los jobs de InvuPOS (20)** | El módulo con más jobs es el que menos se prueba |
| **Sin tests de `app/Jobs/EmitObjectJob.php`** | La emisión pasa por `EmitObjectTest` (feature), no por unit |
| **Sin tests de `PaymentCalculationHelper`** | El truncado a 6 decimales y el ajuste del 0.2% no están verificados |
| **Sin tests de `app/Services/ShopifyService` / `LightspeedService`** | Las integraciones webhooks no tienen test |
| **Pocos tests de `FeFormRequest`** | Solo 4 de Requests, ninguno de FE |

> 🔑 **Los dos huecos más críticos** para la estabilidad de la facturación son
> `PaymentCalculationHelper` (afecta el cuadre de totales que la DGI exige) y
> los servicios de los PAC (afectan el CUFE, que es lo que la DGI valida).

---

## 8. Scripts de testing

La sección [testing/](../testing/README.md) del sitio tiene ~277 archivos:
scripts de shell, PHP y casos de uso.

| Tipo | Ejemplos |
|------|----------|
| **Scripts bash** | `test-correcciones-pac-201.sh`, `test-create-intuit-bills.sh`, `docker-cheatsheet.sh` |
| **Scripts PHP** | `test-panama-ruc-helper.php`, `test-cufe-extraction.php`, `inspect-real-qb-payload.php` |
| **Guías** | `cufe-extraction-testing-guide.md`, `auth-token-testing-guide.md`, `quickbooks-testing-scripts.md` |
| **Comandos Artisan** | `app/Console/Commands/Test/` (13) y `Testing/` (5) |

### 8.1 Los comandos de testing

| Grupo | Comandos |
|-------|----------|
| `Test/` (13) | Pruebas con fixtures reales |
| `Testing/` (5) | Utilidades de verificación |
| `POS/` | `TestQuickBooksDiscountCommand`, `TestQuickBooksNegativeDiscountCommand` |

---

> Anterior: [15 - Módulos funcionales](15-modulos-funcionales.md) ·
> Siguiente: [17 - Configuración y providers](17-configuracion-providers.md)
