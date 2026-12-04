# 10 - Flujos de Facturación Electrónica

> Los flujos completos de emisión, importación, descarga y manejo de errores,
> con los proveedores PAC de Panamá y República Dominicana.

---

## 📑 Índice

1. [Los proveedores PAC](#1-los-proveedores-pac)
2. [El flujo de emisión](#2-el-flujo-de-emision)
3. [PAC Alanube (Panamá)](#3-pac-alanube-panama)
4. [PAC TheFactory HKA (Panamá)](#4-pac-thefactory-hka-panama)
5. [PAC Digifact (Panamá)](#5-pac-digifact-panama)
6. [Alanube DOM (República Dominicana)](#6-alanube-dom-republica-dominicana)
7. [Importación de facturas](#7-importacion-de-facturas)
8. [Descarga de documentos](#8-descarga-de-documentos)
9. [Manejo de errores](#9-manejo-de-errores)
10. [Emisión masiva](#10-emision-masiva)

---

## 1. Los proveedores PAC

PAC = **Proveedor Autorizado de Certificación**, el intermediario autorizado por
la DGI que sella los XML y devuelve el CUFE.

| PAC | País | Servicio | Documentos |
|-----|------|----------|------------|
| **TheFactory HKA** | Panamá | `HKAService` + `FEXmlService` | 01–09 (fichas DGI) |
| **Alanube** | Panamá | `AlanubeService` | Facturas, notas de crédito/débito, exportación |
| **Alanube DOM** | Rep. Dominicana | `AlanubeDomService` | 31–47 (e-NCF DGII) |
| **Digifact** | Panamá | `DigifactService` + `DigifactXmlBuilder` | 01–09 (formato NUC) |

### 1.1 El modelo de datos de la conexión

```
Organization ────┬──→ Pacconnection (endpoint, token, branch_code, billing_point)
                ├──→ DomSerie (series DGII e-NCF por tipo)
                ├──→ PacEmissionError (log con request/response)
                └──→ Emissionaci (tracking de emisiones ACI)
```

El PAC se elige **por organización**: cada una tiene su `Pacconnection` con
su `name` (`alanube`, `hka`, `digifact`), y el job de emisión **hace switch**
sobre ese valor.

---

## 2. El flujo de emisión

### 2.1 Diagrama completo

```
[API] POST /api/v1/fe/emit_json_object
  │
  ▼
V1\FeController@emitObject
  │
  ▼
EmitObjectRequest::prepareForValidation()
  ├─ Obtiene la organización activa (OrganizationService)
  ├─ Verifica que tenga Pacconnection configurado
  ├─ Ajusta dGen.iAmb según el endpoint del PAC:
  │     · sandbox-api.alanube…        → iAmb = 2 (pruebas)
  │     · qa.api.edocspanama.com       → iAmb = 2 (pruebas)
  │     · cualquier otro                → iAmb = 1 (producción)
  └─ Si iAmb = 2, sobrescribe gEmis.dNombEm con
     "FE generada en ambiente de pruebas -sin valor comercial ni fiscal"
  │
  ▼
Validación (~120 reglas DGI)   ← FeFormRequest
  │
  ▼
createTransaction()  →  tabla `transactions` (status = pending)
  │
  ▼
EmitObjectJob::dispatch($org, $user, $data)
  ├─ onQueue('sales')
  ├─ tries = 3
  ├─ timeout = 300
  └─ maxExceptions = 3
  │
  ▼  ← RESPUESTA 200 INMEDIATA al cliente
     "se procesará en segundo plano"
```

### 2.2 El job

```php
// app/Jobs/EmitObjectJob.php
public $maxExceptions = 3;
public $tries   = 3;
public $timeout = 300;
```

**El `switch` sobre el PAC:**

```php
switch ($pacConfiguration->name) {
    case 'alanube':
        $emissionResult = $this->processAlanube($pacConfiguration);
        break;
    default:
        $emissionResult = $this->processDefaultPac($pacConfiguration);
        break;
}
```

**Al terminar, dispara el evento:**

| Resultado | Evento |
|-----------|--------|
| Éxito | `Facturacion\FacturacionEmitida` (con CUFE, totales, receptor) |
| Error | `Facturacion\FacturacionError` (con el mensaje) |

> 🔑 **Manejo robusto de eventos:** el disparo del evento está envuelto en su
> propio `try/catch`. Si el **webhook** falla, **no** invalida la factura que
> ya se emitió. Solo se registra un `Log::warning`.

**Al fallar, la excepción se re-lanza** para activar los reintentos
automáticos de la cola.

### 2.3 La respuesta al cliente

> ⚠️ **Un `200` no significa que la factura se emitió.** Significa que **fue
> aceptada para procesar**. Para confirmar, el cliente debe consultar por CUFE
> o por el `transaction_id`.

---

## 3. PAC Alanube (Panamá)

### 3.1 Servicio

`app/Services/AlanubeService.php`.

### 3.2 Detección automática del tipo de documento

Alanube expone un endpoint de detección que permite inferir el tipo de
documento (01–09) a partir de la estructura de la factura.

```
emitDocumentAuto()
  → getDetectionSummary()
  → emitInvoice() | emitCreditNote() | emitExportInvoice() | …
```

### 3.3 Endpoints

| Operación | Endpoint |
|-----------|----------|
| Factura | `POST {endpoint}/invoices` |
| Nota de crédito | `POST {endpoint}/credit-notes` |
| Nota de débito | `POST {endpoint}/debit-notes` |

### 3.4 Formateo

`app/Helpers/AlanubeFormatterHelper.php` traduce el modelo interno al payload
de Alanube. `app/Utils/AlanubeEmissionHelper.php` complementa el formateo de
la emisión.

---

## 4. PAC TheFactory HKA (Panamá)

### 4.1 Arquitectura

```
HKAService::createFeXML()
  │
  ▼  construye los DTOs de app/Utils/hka/
  │   Cliente · ComercialGlobal · DatosTransaccion
  │   DescuentoBonificacion · DocumentoElectronico
  │   Exportable · FormaPago · Item · Totales
  ▼
FEXmlService::createFeXML()
  ├─ setCUFE()       → genera el CUFE
  ├─ setGen()        → dGen (datos generales)
  ├─ setItem()       → gItem (líneas)
  ├─ setTotal()      → gTot (totales)
  │   └─ setEmis() / setDatRec() / setIdExt() / setDFRef() / setFExp()
  ├─ signFE()        → firma RSA-SHA256
  ├─ setQR()         → genera el QR fiscal
  └─ feRecepFEsend() → SOAP al PAC
```

### 4.2 La firma

`signFE()` firma el XML con **RSA-SHA256** usando la clave privada del
certificado de la organización.

> 🔑 El QR se genera **después** de la firma, porque contiene la clave pública
> del emisor y el CUFE. Alterar el orden rompe la validación.

### 4.3 La comunicación

Comunicación **SOAP** con `wsConn`. El endpoint es
`http://dgi-fep.mef.gob.pa` en el namespace del XML.

---

## 5. PAC Digifact (Panamá)

### 5.1 Servicio y XML

`app/Services/DigifactService.php` + `app/Services/DigifactXmlBuilder.php`.

Digifact usa el formato **NUC** (*Non-Uniform Commerce*), distinto del XML
`dgi:FE` de HKA.

### 5.2 Autenticación

JWT con **validez de 30 días**. El token se renueva con el comando:

```bash
php artisan digifact:refresh-token    # 07:00 diario
```

### 5.3 Los 9 tipos de documento

`DigifactXmlBuilder` construye el XML NUC para los tipos **01–09**.

### 5.4 Formato JSON vs XML

Digifact acepta ambos formatos de entrada. El código distingue:
`digifact-json-vs-xml-endpoints` documenta la diferencia.

---

## 6. Alanube DOM (República Dominicana)

### 6.1 Servicio

`app/Services/AlanubeDomService.php` + 4 enhancements dedicados.

### 6.2 Los 10 tipos de documento DGII

Las constantes están definidas en `app/Services/AlanubeDomService.php`:

| Constante | Código | Tipo | Enhancement dedicado |
|-----------|--------|------|----------------------|
| `FISCAL_INVOICE` | **31** | Factura fiscal (FCF) | `AlanubeDomFiscalCreditEnhancement` |
| `INVOICE` | **32** | Factura de consumo | `AlanubeDomConsumerInvoiceEnhancement` |
| `DEBIT_NOTE` | **33** | Nota de débito | — |
| `CREDIT_NOTE` | **34** | Nota de crédito | — |
| `PURCHASE` | **41** | Factura de compras | — |
| `MINOR_EXPENSE` | **43** | Gastos menores | — |
| `SPECIAL_REGIME` | **44** | Régimen especial | — |
| `GOVERNMENTAL` | **45** | Factura gubernamental | `AlanubeDomGovernmentalEnhancement` |
| `EXPORT_SUPPORT` | **46** | Factura de exportación | `AlanubeDomExportInvoiceEnhancement` |
| `PAYMENT_ABROAD` | **47** | Pago al exterior | — |

> ⚠️ **Ojo con la numeración:** el **31** es **FCF (fiscal)** y el **32** es
> **consumo**. No están en orden correlativo, y el nombre de la constante
> (`FISCAL_INVOICE`) no coincide con el nombre del enhancement
> (`FiscalCreditEnhancement`).

### 6.3 Los métodos del servicio

| Método | Tipo que emite |
|--------|----------------|
| `emitInvoice()` / `createInvoiceFiscal()` | 31 (fiscal) |
| `emitConsumerInvoice()` | 32 (consumo) |
| `emitFiscalCreditInvoice()` | Crédito fiscal |
| `emitGovernmentalInvoice()` / `createGovernmental()` | 45 |
| `emitExportInvoice()` / `createExportSupport()` | 46 |
| `determineDocumentType()` | Detecta el tipo automáticamente |
| `transformKart21ToAlanubeFiscal()` | Convierte una venta de Kart21 |

### 6.4 Las validaciones específicas

| Enhancement | Reglas |
|-------------|--------|
| **Consumidor (32)** | Límite síncrono/asíncrono **DOP$250,000**; RNC condicional; código asíncrono `AEP2006` |
| **Fiscal credit (31)** | RNC de 11 dígitos obligatorio; tipos de ingreso y pago; ITBIS; retenciones |
| **Gubernamental (45)** | Máximo **1,000 ítems**; 7 formas de pago; tipos de cuenta CT/AH/OT |
| **Exportación (46)** | Indicador de facturación fija en 3 (ITBIS 0%); información aduanera; transporte; multi-moneda |

---

## 7. Importación de facturas

### 7.1 El pipeline

```
[API] POST /api/v1/fe/import_xml   (multipart; mimes: xml, txt, pdf; max 32 MB)
  │
  ▼
V1\FeController@importXml
  ├─ FileUploadService::storeClientFile($file, $userId)
  ├─ createTransaction()
  └─ ImportXmlJob::dispatch()          ← cola `pac_processing`
  │
  ▼  RESPUESTA 200 inmediata
  │
  │  ┌────────────────────────────────────────────────────────────┐
  │  │ ImportXmlJob → ImportData (app/Utils/ImportData.php)       │
  │  │   ├─ setDatabaseConnection($org)   ← conmuta a la BD tenant │
  │  │   ├─ XML::XMLToArrayFlat + xpath //dgi:feDatosMsg          │
  │  │   ├─ resolveReceiverContributorType()                       │
  │  │   │    1. dTipoRuc explícito del XML → manda                │
  │  │   │    2. iTipoRec = 4 (extranjero) → NULL                  │
  │  │   │    3. si no, deducir del RUC:                           │
  │  │   │         3 partes → natural (1)                          │
  │  │   │         9+ dígitos → jurídica (2)                       │
  │  │   ├─ Valida el RUC del receptor vs el emisor                │
  │  │   │    (ValidateRUCReceiver)                                │
  │  │   ├─ Crea/actualiza Customers_Imp y Vendors_Imp             │
  │  │   ├─ Inserta fe_header + fe_detail + fe_payment              │
  │  │   └─ setDefaultConnection()   ← vuelve a la BD principal    │
  │  └────────────────────────────────────────────────────────────┘
  │
  ▼
Evento: FacturacionImportada | FacturacionImportacionError
```

### 7.2 Variantes del pipeline

| Job | Cola | Qué hace |
|-----|------|----------|
| `ImportXmlJob` | `pac_processing` | Importa un XML |
| `ImportZipXmlInvoicesJob` | `zip_import` | Importa un ZIP con múltiples XML |
| `Pac\ImportXMLAccordingToCreationDateJob` | `pac_processing` | Importa por rango de fechas |
| `Pac\DownloadPacFileJob` | `pac_processing` | Descarga masiva desde el PAC (timeout 10.800 s) |

### 7.3 El OCR en la importación

Cuando el documento es un PDF o una imagen (no XML), el pipeline usa OCR:

```
ImportData::getDataPDF()
  ├─ CloudVision (app/Utils/CloudVision.php)
  └─ caché estática ImportData::$ocrFullTextCache
       └─ evita una segunda llamada a la API de Vision
```

### 7.4 Documentos AI de compra

Para compras en PDF hay un pipeline específico con Document AI:

```
Sage50\PurchaseSeatController@upload   (Excel o PDF; máx. 20 archivos / 12 MB)
  → DocumentAIService::processInvoiceRestAPI($pdf, 'application/pdf')
      → validateInvoiceData()
      → formatForPurchaseHeader()   → PurchaseHeaderImp
      → formatForPurchaseDetails()  → PurchaseDetailImp
```

> 📖 Ver la guía de entrenamiento en
> [document-ai-training-workflow.md](../document-ai-training-workflow.md).

---

## 8. Descarga de documentos

Cada PAC tiene su propio controlador, pero todos siguen la **misma estrategia
multinivel**.

| Nivel | Descripción |
|-------|-------------|
| 1 | Buscar el archivo en el `Archive` local |
| 2 | Pedirlo al PAC |
| 3 | Generar el PDF propio con TCPDF |

### 8.1 Por PAC

| Controlador | Mecanismo |
|-------------|-----------|
| `HKAController` | SOAP `DescargaXML` / `DescargaPDF` |
| `AlanubeController` | `InvoiceNote.signedXml` vía API |
| `DigifactController` | `InvoiceNote` → `Archive` → API `GetDocument` |
| `EdocsController` | `/api/V2/getCafe/{id}`, `/api/V2/feConsFE/{cufe}` |
| `DocucenterController` | PDF propio con TCPDF |

### 8.2 El endpoint base64

`GET /api/v1/fe/download_base64_document/{id}` devuelve el documento
codificado en base64. Es el formato más cómodo para integradores.

### 8.3 Las retenciones de ITBMS

La retención es un bloque opcional del total (`gTot.gRetenc`) que puede
aparecer en cualquier factura.

**El flujo conceptual:**

```
Cliente con RetencionCodigo asignado   (Customers_Imp.RetencionCodigo)
    │
    ▼
Se resuelve contra el catálogo object_retentions  (BD principal)
    │  ├─ código 1, 3 → 100% de la base
    │  ├─ código 2, 4, 7 → 50% de la base
    │  └─ código 8 → monto manual
    ▼
gTot.gRetenc = { cCodRetenc, cValRetenc }
```

**La base de cálculo depende del camino de emisión** — es la trampa más sutil
del sistema:

| Camino | Base |
|--------|------|
| Flujo emisor nuevo (QuickBooks) | `Subtotal` (base gravada) |
| Panel (`FE/Create.php`, `Ezee/Create.php`) | `totalITBMS` |

> 🔑 **Un código de retención fuera del catálogo (1, 2, 3, 4, 7, 8) se
> descarta en silencio** — solo queda un `Log::warning`. El PAC después
> rechaza la factura con la **validación DGI 2650**.

📖 Detalle completo en
[19 - Integración QuickBooks](19-integracion-quickbooks.md#6-retenciones-de-itbms).

---

## 9. Manejo de errores

### 9.1 `PacEmissionError`

Cada error de emisión queda registrado con el detalle completo.

| Campo | Contenido |
|-------|-----------|
| Request | El payload enviado al PAC (truncado) |
| Response | La respuesta del PAC (truncada) |
| `http_status` | Código HTTP |
| `attempt` | Número de intento |
| Provider | `alanube`, `hka`, `digifact` |
| `organization_id` | La organización afectada |

### 9.2 El servicio de captura

```php
// app/Services/PacErrorCaptureService.php
PacErrorCaptureService::captureError($orgId, $provider, $type, $request, $response, $status);
```

### 9.3 Reintentos

| Capa | Política |
|------|----------|
| El job | `tries = 3`, `maxExceptions = 3`, `timeout = 300` |
| La llamada HTTP | `SafeHttpClient`: 5 reintentos, backoff exponencial + jitter |
| La cola | El worker reintenta según el `backoff` del job |

### 9.4 Corrección de facturas con error

`CorrectElectronicInvoicesWithErrorsJob` (cola `sales`) reintenta las facturas
que fallaron.

### 9.5 Verificación periódica

```bash
php artisan fe:verify-or-issue-faith-from-issuance    # cada 5 minutos
```

Verifica las facturas emitidas contra la DGI y emite la fe de fe (la prueba de
que la factura fue aceptada) si falta.

### 9.6 Dónde mirar cuando algo falla

| Síntoma | Dónde mirar |
|---------|-------------|
| La factura no se emitió | `admin/reports/pac_errors` + `transactions` |
| El PAC devuelve error 201 | [troubleshooting/pac-error-201-final-resolution.md](../troubleshooting/pac-error-201-final-resolution.md) |
| Error 3010 (DGI) | [troubleshooting/error-3010-denvfe-validation.md](../troubleshooting/error-3010-denvfe-validation.md) |
| Error 9026 (Digifact) | [troubleshooting/error-9026-digifact.md](../troubleshooting/error-9026-digifact.md) |
| El token del PAC expiró | `digifact:refresh-token`, `word:create-access-token-apc` |

---

## 10. Emisión masiva

El sistema puede emitir **miles de facturas** en una sola operación.

### 10.1 El flujo

```
Panel: /admin/reports → Emisión masiva
  │
  ▼
BulkTransaction  (tabla `transactions` con transaction_id compartido)
  │
  ▼
IssueMassInvoicesJob (cola `issue_mass_invoices`)
  ├─ procesa en lotes
  ├─ cada factura por individual va a la cola `sales`
  └─ Actualiza el progreso
  │
  ▼
Notificación: BulkInvoiceEmissionCompleted
```

### 10.2 Reintentos

El sistema de reintentos usa el trait `UpdateSentAndError`: las facturas que
fallaron quedan con `Error = 1` y un job específico las reprocesa.

Documentado en
[technical/bulk-transaction-retry-system.md](../technical/bulk-transaction-retry-system.md).

### 10.3 Monitoreo

| Vista | Ruta |
|-------|------|
| Monitor de emisión masiva | `admin/reports/mass-emission-monitor` |
| Procesos | `admin/process_management` |
| Transacciones | `admin/transactions` |

---

> Siguiente: [11 - Dominio de negocio y entidades](11-dominio-negocio.md)
