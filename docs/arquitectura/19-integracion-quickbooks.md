# 19 - Integración QuickBooks Online (Intuit)

> Arquitectura completa de la integración con QuickBooks: **dos flujos
> independientes** (facturas emitidas y ventas del ERP), el mecanismo de
> reintento paso a paso, las **retenciones de ITBMS**, la deduplicación y el
> monitoreo.

> 📖 Para los **casos de error específicos** hay ~40 documentos dispersos en
> [technical/](../technical/index.md) y [testing/](../testing/README.md). Este
> documento es la **referencia estructural**.

---

## 📑 Índice

1. [Visión general](#1-vision-general)
2. [Los dos flujos de sincronización](#2-los-dos-flujos-de-sincronizacion)
3. [La configuración](#3-la-configuracion)
4. [Flujo A: factura emitida hacia QuickBooks](#4-flujo-a-factura-emitida-hacia-quickbooks)
5. [Flujo B: venta del ERP hacia QuickBooks](#5-flujo-b-venta-del-erp-hacia-quickbooks)
6. [Retenciones de ITBMS](#6-retenciones-de-itbms)
7. [Deduplicación](#7-deduplicacion)
8. [Los comandos](#8-los-comandos)
9. [El monitor de sincronización](#9-el-monitor-de-sincronizacion)
10. [Las validaciones](#10-las-validaciones)
11. [Trampas conocidas](#11-trampas-conocidas)

---

## 1. Visión general

| Aspecto | Detalle |
|---------|---------|
| Servicio | `app/Services/QuickBooksOnlineService.php` (21 métodos) |
| Contrato | `app/Contracts/QuickBooksOnlineServiceContract.php` |
| Validador | `app/Services/QuickBooks/QuickBooksContactValidator.php` |
| Configuración | `QuickbooksConfiguration` (`quickbooks_configurations`) |
| Trait compartido | `app/Traits/UpdateIntuitOrdersTrait.php` (12 métodos) |
| Archivos de código | **32** (servicios, jobs, comandos, requests, modelo, monitor) |
| Colas | `sales`, `intuit` |
| Comando principal | `word:update-intuit-orders` (02:00 diario) |
| Auth | OAuth 2.0 (Intuit) |

### 1.1 La API del servicio

`QuickBooksOnlineService` expone 21 métodos públicos:

| Grupo | Métodos |
|-------|---------|
| **Facturas** | `createInvoice`, `getInvoice`, `getInvoices`, `updateInvoice`, `deleteInvoice`, `issueInvoice` |
| **Contactos** | `getCustomers`, `createCustomer`, `createDefaultClient` |
| **Catálogos** | `getItems`, `createItem`, `getAccounts`, `getTaxCodes`, `getCompanyInfo` |
| **Órdenes** | `storeOrder`, `storeCreditMemo` |
| **Sesión** | `setOrganization`, `refreshAccessToken` |

---

## 2. Los dos flujos de sincronización

> 🔑 **Este es el punto que más confunde.** Hay **dos sincronizaciones
> distintas** a QuickBooks, con **tablas distintas**, **columnas distintas** y
> **jobs distintos**. No son el mismo flujo.

```
┌─────────────────────────────────────────────────────────────────┐
│  FLUJO A — Factura emitida (DocuCenter → QuickBooks)            │
│                                                                 │
│  Origen:  fe_header (la factura que ya emitió el PAC)           │
│  Tabla:   fe_header                                             │
│  Columnas: fe_sync_status · fe_sync_step · fe_customer_id       │
│            fe_invoice_id · fe_sync_errors · fe_last_attempt      │
│  Job:     UpdateIntuitFEJob           (cola `intuit`)            │
│  Trigger: word:update-intuit-orders (02:00 diario)             │
│  Pasos:   6 (0 → 5)                                             │
└─────────────────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────────────┐
│  FLUJO B — Venta del ERP (Sage50/InvuPOS → QuickBooks)          │
│                                                                 │
│  Origen:  Sales_Header_Imp (la venta registrada en el ERP)      │
│  Tabla:   Sales_Header_Imp                                      │
│  Columnas: intuit_sync_status · intuit_sync_step                │
│  Job:     UpdateIntuitOrdersJob        (cola `intuit`)          │
│  Trigger: word:update-intuit-orders (02:00 diario)             │
│  Pasos:   6 (0 → 5)                                             │
│  Extra:   extractCufeFromInvoiceNote → el CUFE se copia al ERP  │
└─────────────────────────────────────────────────────────────────┘
```

### 2.1 Tabla comparativa

| | Flujo A (FE) | Flujo B (Ventas) |
|---|---|---|
| Tabla | `fe_header` | `Sales_Header_Imp` |
| Columna de estado | `fe_sync_status` | `intuit_sync_status` |
| Columna de paso | `fe_sync_step` | `intuit_sync_step` |
| Columna de error | `fe_sync_errors` | — |
| Id del cliente | `fe_customer_id` | (en la venta) |
| Id de la factura | `fe_invoice_id` | (en la venta) |
| Job | `UpdateIntuitFEJob` | `UpdateIntuitOrdersJob` |
| Método | `processFeHeaderWithState()` | `processSalesHeaderWithState()` |

> 🔑 **El comando `intuit:sync-status` maneja las dos tablas.** Por eso tiene
> la lógica condicional:
> ```php
> $stepColumn   = $table === 'Sales_Header_Imp' ? 'intuit_sync_step'   : 'fe_sync_step';
> $statusColumn = $table === 'Sales_Header_Imp' ? 'intuit_sync_status' : 'fe_sync_status';
> ```

---

## 3. La configuración

### 3.1 `QuickbooksConfiguration`

| Tabla | `quickbooks_configurations` |
|-------|----------------------------|
| Ubicación | BD principal (con `OrganizationIdFilterScope`) |

**Campos:**

| Campo | Contenido |
|-------|-----------|
| `organization_id` | Dueño (aislado por scope) |
| `realm_id` | Id de la compañía en Intuit |
| `settings` | JSON con tokens y preferencias |

**Relación:** `belongsTo(Organization::class, 'organization_id')`.

### 3.2 Los tokens

`refreshAccessToken()` renueva el token de acceso. Los tokens de Intuit
expiran por hora (access) y por mes (refresh).

---

## 4. Flujo A: factura emitida hacia QuickBooks

### 4.1 El disparador

```
word:update-intuit-orders  (02:00 diario)
  → UpdateIntuitOrdersJob  (cola `intuit`)
  → UpdateIntuitFEJob      (cola `intuit`)
       busca fe_header donde fe_sync_status != 'completed'
```

### 4.2 Los 6 pasos

`UpdateIntuitFEJob` expone un método por paso. El paso actual se guarda en
`fe_sync_step`, lo que permite **reanudar desde donde se quedó**:

| Paso | Método | Qué hace |
|------|--------|----------|
| **0** | `initializeFeSyncState()` | Marca `processing`, `fe_sync_step = 0` |
| **1** | `feStepValidateData()` | Valida los datos de la factura |
| **2** | `feStepRegisterCustomer()` | Crea/recupera el cliente (`fe_customer_id`) |
| **3** | `feStepRegisterItems()` | Crea/recupera los ítems |
| **4** | `feStepRegisterInvoice()` | Crea la factura (`fe_invoice_id`) |
| **5** | `feStepRegisterPayments()` + `feStepFinalizeSync()` | Registra los pagos y finaliza con `completed` |

### 4.3 La máquina de estados

```php
// app/Jobs/Intuit/UpdateIntuitFEJob.php
if (empty($fe->fe_sync_status)) {
    // Primera vez
    $fe->update(['fe_sync_status' => 'processing', 'fe_sync_step' => 0]);
} elseif ($fe->fe_sync_status === 'failed') {
    // Reanudar tras un fallo
    $fe->update(['fe_sync_status' => 'processing']);
}
```

### 4.4 La política de reintento

```php
// app/Jobs/Intuit/UpdateIntuitFEJob.php
public $tries         = 8;     // tolerancia al rate limiting de Intuit
public $timeout       = 900;   // 15 minutos
public $maxExceptions = 3;

public function backoff()
{
    // Backoff exponencial más agresivo para rate limiting
    return [30, 60, 120, 240, 480, 600, 900];
}
```

**Por qué 8 reintentos con backoff tan largo:** Intuit aplica *rate limiting*
agresivo. Cuando la API devuelve 429, el job reintenta con esperas crecientes
hasta ~15 minutos entre intentos.

**El agotamiento del rate limit lanza una excepción explícita:**

```php
throw new \Exception(
    "Rate limit agotado después de {$this->tries} intentos " .
    "(approx " . array_sum($this->backoff()) . "s total) - HTTP 429: " .
    "{$errorMessage} - {$step}: {$identifier}"
);
```

> 🔑 **Este es el único job del sistema con 8 reintentos.** Si agregas
> reintentos a otros jobs, no copies este número sin verificar el rate limit
> del proveedor.

### 4.5 El error

`handleFeSyncError()` guarda el motivo en `fe_sync_errors` (2000 caracteres) y
marca `fe_sync_status = 'failed'`. El método `failed()` de Laravel se dispara
cuando se agotan los reintentos.

---

## 5. Flujo B: venta del ERP hacia QuickBooks

### 5.1 Los 6 pasos

`UpdateIntuitOrdersJob` tiene el mismo número de pasos, pero con otra
implementación:

| Paso | Método | Qué hace |
|------|--------|----------|
| **0** | `initializeSyncState()` | Marca `intuit_sync_status = 'processing'`, paso 0 |
| **1** | `stepValidateData()` | Valida la venta |
| **2** | `stepRegisterCustomer()` | Crea/recupera el cliente |
| **3** | `stepRegisterItems()` | Crea/recupera los ítems |
| **4** | `stepRegisterInvoice()` | Crea la factura |
| **5** | `stepRegisterPayments()` + `stepFinalizeSync()` | Pagos y cierre con `completed` |

### 5.2 El trait compartido

`app/Traits/UpdateIntuitOrdersTrait.php` centraliza 12 operaciones reutilizadas
por ambos flujos:

| Método | Qué hace |
|--------|----------|
| `registerClientQB()` | Registra el cliente |
| `registerItemsQB()` | Registra los ítems |
| `registerInvoiceQB()` | Registra la factura |
| `updateInvoiceQB()` | Actualiza la factura |
| `registerPaymentsQB()` | Registra los pagos |
| `registerJournalEntryQB()` | Registra el asiento de diario |
| `registerBillsQB()` | Registra las facturas de compra |
| `fetchInQuickBooks()` | Busca el registro en QuickBooks |
| `getSyncTokenQB()` | Obtiene el token de sincronización |
| `getSyncTokenPaymentQB()` | Obtiene el token de sincronización de pagos |
| `formatIntuitError()` | Formatea el error de Intuit |

> 🔑 **Al agregar un método al servicio, agrégalo también aquí** si lo usan
> ambos flujos. Así no divergen.

### 5.3 La extracción del CUFE

```php
// UpdateIntuitOrdersJob
public function extractCufeFromInvoiceNote($invoiceNote)
```

Extrae el CUFE del `InvoiceNote` de QuickBooks (que contiene el XML firmado)
y lo devuelve a DocuCenter, para que la venta quede enlazada con la factura
fiscal.

**Esto es lo que cierra el círculo:** la venta va a QuickBooks, QuickBooks
certifica y devuelve el CUFE, y DocuCenter lo guarda en la venta. La
relación `fe_header` ↔ `Sales_Header_Imp` queda trazable.

### 5.4 La reparación de JSON

```php
public function attemptJsonRepair($response)
```

Intuit a veces devuelve JSON malformado. Este método intenta repararlo en
lugar de fallar toda la sincronización.

---

## 6. Retenciones de ITBMS

La retención es un concepto que atraviesa **toda** la facturación de Panamá, no
solo QuickBooks. QuickBooks es simplemente uno de los caminos por los que una
retención puede llegar a la factura.

### 6.1 El catálogo de objetos de retención

| Modelo | `Objectretention` |
|--------|------------------|
| Tabla | `object_retentions` |
| Ubicación | **BD principal** (trait `CatalogConnection`) |
| Campos | `id`, `name`, `code` |
| Migración | `2024_10_24_020438_create_objectretentions_table.php` |
| Seeder | `database/seeders/ObjectretentionSeeder.php` ← carga `database/seeders/csv/object_retention.csv` |

**Los 6 códigos oficiales de la DGI:**

| Código | Concepto | % |
|--------|----------|---|
| **1** | Pago por servicio profesional al estado | 100% |
| **2** | Pago por venta de bienes/servicios al estado | 50% |
| **3** | Pago o acreditación a no domiciliado o empresa constituida en el exterior | 100% |
| **4** | Pago o acreditación por compra de bienes/servicios | 50% |
| **7** | Pago a comercio afiliado a sistema de TC/TD | 50% |
| **8** | Otros (disminución de la retención) | Manual |

> 🔑 **El catálogo vive en la BD principal, no en el tenant.** Por eso
> `Objectretention` usa `CatalogConnection`: se lee de la principal sin
> alterar la conexión global del request, y las escrituras posteriores de la
> emisión (`$this->sale->save()`, `$this->customer->update()`) siguen yendo al
> tenant correcto.

### 6.2 Dónde vive el código de retención del cliente

El código **no** está en la factura: está en el **cliente**.

| Modelo | Campo |
|--------|-------|
| `CustomersImp` | `RetencionCodigo` |

> 🔑 **Es un atributo del cliente, no de la venta.** Si el cliente tiene
> retención asignada, **todas** sus facturas la llevan. Por eso no se pide en
> cada emisión.

### 6.3 El flujo completo en QuickBooks

```
[Request]  RetencionCodigo (en los datos del cliente)
    │
    ▼
QuickBooksOnlineService::createDefaultClient()
    ├─ valida el código contra el catálogo DGI
    │    ├─ si es 1, 2, 3, 4, 7 u 8 → lo acepta
    │    └─ si no → lo IGNORA y hace Log::warning
    │         (el PAC rechaza con validación DGI 2650)
    └─ lo guarda en:
         ├─ Customers_Imp.RetencionCodigo   (el modelo)
         └─ Custom_field del cliente en QuickBooks
    │
    ▼
QuickBooksOnlineService::issueInvoice()
    │
    ▼
hydrateRetentionFromCustomer()          ← protected
    ├─ lee Customers_Imp.RetencionCodigo
    ├─ busca el registro en object_retentions por code
    │    └─ si no existe → Log::warning y sale (sin retención)
    ├─ guarda el ID del catálogo en $otroObjetoRetencion
    ├─ si el código es 8 → $otroMontoRetencion = 0 (monto manual)
    └─ calcula $baseRetencion = $this->sale->Subtotal  (base gravada)
    │
    ▼
issueDocumentRun()
    └─ arma el bloque gTot.gRetenc:
         cCodRetenc = <código del catálogo>
         cValRetenc = <monto calculado>
```

### 6.4 Las dos bases de cálculo — la trampa

**Este es el punto más sutil del sistema.** Hay **dos bases distintas** según
el camino de emisión:

| Camino | Base de cálculo | Dónde |
|--------|-----------------|-------|
| **QB (nuevo)** | `Subtotal` (base gravada) | `hydrateRetentionFromCustomer()` → `$baseRetencion` |
| **Panel (histórico)** | `totalITBMS` | `FE/Create.php`, `Ezee/Create.php` |

```php
// app/Http/Livewire/Admin/Einvoice/CreateFastJob.php
// Base de cálculo: la sobreescrita por el flujo emisor si existe,
// caso contrario el ITBMS total (comportamiento histórico).
$baseRetencion = is_null($this->baseRetencion)
    ? (float) $this->totalITBMS
    : (float) $this->baseRetencion;
```

> ⚠️ **La diferencia es real y cambia el monto de la retención.** En el flujo
> de QuickBooks la retención se aplica sobre la **base gravada**
> (`Subtotal` = `TotalAmt - TotalTax`), no sobre el ITBMS. El comentario del
> código lo dice explícitamente:
>
> *"El porcentaje del catálogo DGI (100% / 50%) se aplica sobre el monto
> gravado, no sobre el ITBMS."*

**Los porcentajes por código** (idénticos en ambos caminos):

| Código | Cálculo |
|--------|---------|
| 1 | base × 100% |
| 2 | base × 50% |
| 3 | base × 100% |
| 4 | base × 50% |
| 7 | base × 50% |
| 8 | `$otroMontoRetencion` (monto manual) |

### 6.5 El orden de hidratación — la otra trampa

```php
/**
 * El código de retención vive en el cliente (Customers_Imp.RetencionCodigo) y
 * se resuelve contra el catálogo object_retentions para obtener el registro
 * que el bloque de emisión consume.
 *
 * mount1() llama resetStept6(), que deja otroObjetoRetencion en null, por eso
 * la hidratación debe ejecutarse DESPUÉS de mount1() y ANTES de
 * issueDocumentRun(), que es donde se arma el bloque gTot.gRetenc.
 */
```

El orden es **obligatorio**:

```
mount1()                    → resetea otroObjetoRetencion a null
    ↓
hydrateRetentionFromCustomer()  → lo rellena desde el cliente
    ↓
issueDocumentRun()          → arma gTot.gRetenc
```

> 🔑 **Si `hydrateRetentionFromCustomer()` corre antes de `mount1()`, la
> retención se pierde silenciosamente** y la factura sale sin `gRetenc` — sin
> error, solo un Log::warning.

### 6.6 Validación DGI 2650

El PAC rechaza la factura cuando el código de retención **no existe en el
catálogo**. Por eso el servicio lo valida antes de guardarlo:

```php
$retencionCodigoInt = (int) $retencionCodigoFromRequest;
if (in_array($retencionCodigoInt, [1, 2, 3, 4, 7, 8], true)) {
    $retencionCodigo = (string) $retencionCodigoInt;
} else {
    Log::warning('QuickBooks createDefaultClient: código de retención inválido, se ignora', [
        'organization_id' => $organization->id,
        'retencion_codigo_recibido' => $retencionCodigoFromRequest,
        'codigos_validos' => [1, 2, 3, 4, 7, 8],
    ]);
}
```

### 6.7 El campo en el cliente de QuickBooks

`RetencionCodigo` viaja como **custom field** al cliente de QuickBooks:

| Contexto | Campo |
|----------|-------|
| Lectura desde QB | `CODIGO_RETENCION` → fallback `RetencionCodigo` |
| Escritura a QB | `RetencionCodigo` |

El mapeo completo de custom fields del cliente está en el docblock de
`createDefaultClient()`:

| Custom field | Contenido |
|--------------|-----------|
| `Custom_field1` | RUC del cliente (o PASAPORTE para extranjeros) |
| `Custom_field2` | DV del cliente (solo nacionales) |
| `Custom_field3` | TIPO_RECEPTOR ID (1=Contribuyente, 2=Consumidor final, 3=Gobierno, 4=Extranjero) |
| `Custom_field4` | Tipo de contribuyente (1=Persona Natural, 2=Persona Jurídica) |
| `Custom_field5` | Código de ubicación `provincia-distrito-corregimiento` |
| `RetencionCodigo` | **Código de retención de ITBMS** (DGI `cCodRetenc`: 1, 2, 3, 4, 7, 8) |

---

## 7. Deduplicación

La deduplicación de QuickBooks tiene **varias capas** (documentadas en
~8 documentos bajo `technical/`).

### 6.1 En `UpdateIntuitOrdersJob`

| Método | Qué previene |
|--------|--------------|
| `validateCompleteInvoiceDuplication()` | Facturas **completas** duplicadas |
| `validateFiscalNumberDuplication()` | Duplicados por **número fiscal** |

### 6.2 La detección de clientes

`isOriginAllowedForQB()` / `isOriginExcludedForQB()` / `getAllowedOrigins()` /
`getExcludedOrigins()` controlan **qué clientes se pueden crear** en
QuickBooks.

> 🔑 **Regla:** si el origen está excluido, el job **no crea** el cliente en
> QuickBooks, lo que evita clientes basura por ventas de un solo sistema.

### 6.3 Los campos en la base de datos

| Tabla | Columna | Propósito |
|-------|---------|-----------|
| `fe_header` | `fe_sync_status` | `pending` / `processing` / `completed` / `failed` |
| `fe_header` | `fe_customer_id` | Id del cliente en QuickBooks |
| `fe_header` | `fe_invoice_id` | Id de la factura en QuickBooks |
| `fe_header` | `fe_sync_errors` | Errores (2000 chars) |
| `fe_header` | `fe_last_attempt` | Timestamp del último intento |
| `Sales_Header_Imp` | `intuit_sync_status` | Mismo esquema de estados |
| `Sales_Header_Imp` | `intuit_sync_step` | Paso actual |
| `Sales_Header_Imp` | `ImportIntuit` | Flag booleano |

---

## 8. Los comandos

| Comando | Propósito |
|---------|-----------|
| `word:update-intuit-orders` | **Dispara la sincronización** (02:00 diario). Acepta `--organization_id` |
| `word:create-intuit-bills` | Crea facturas de compra en QuickBooks. Acepta `--organization_id` |
| `word:upload-sales-intuit` | Sube ventas del ERP a QuickBooks. Acepta `--execution_date`, `--organization_id` |
| `word:upload-sales-general-diary-intuit` | Sube el diario general a QuickBooks |
| `intuit:sync-status` | **Muestra el estado de sincronización** de ambas tablas. Acepta `--database` |
| `quickbooks:update-invoices {organization_id}` | Actualiza las facturas existentes en QuickBooks |
| `quickbooks:analyze-invoice` | Analiza un payload de factura de QuickBooks. Acepta `--json`, `--sample` |
| `analyze:quickbooks-ruc-capture` | Diagnostica la captura del RUC en las ventas. Acepta `org_id`, `--sale_id`, `--debug` |

### 7.1 `intuit:sync-status` en detalle

Es el comando de diagnóstico principal. Hace tres cosas:

1. **Verifica que la columna exista** antes de consultarla:
   ```php
   if (!Schema::hasColumn('fe_header', 'fe_sync_status')) { /* ... */ }
   ```
2. **Cuenta por estado** en ambas tablas:
   ```php
   $pending    = FeHeader::where('fe_sync_status', 'pending')->orWhereNull('fe_sync_status')->count();
   $processing = FeHeader::where('fe_sync_status', 'processing')->count();
   $completed  = FeHeader::where('fe_sync_status', 'completed')->count();
   $failed     = FeHeader::where('fe_sync_status', 'failed')->count();
   ```
3. **Permite reencolar los fallidos**:
   ```php
   FeHeader::where('fe_sync_status', 'failed')
       ->update(['fe_sync_status' => 'pending']);
   ```

> 🔑 **Este comando es la herramienta para diagnosticar "las facturas no se
> sincronizan"**. Empieza siempre por aquí.

---

## 9. El monitor de sincronización

`app/Http/Livewire/Admin/Reports/QuickBooksSyncMonitor.php` — panel de
seguimiento en `/admin/reports/quickbooks-sync-monitor`.

### 8.1 Los filtros

```php
// Filtra por estado
$query->whereNull('intuit_sync_status');           // pendiente (nunca intentada)
$query->where('intuit_sync_status', $this->filterStatus);
```

### 8.2 Los contadores

```php
SUM(CASE WHEN intuit_sync_status = "completed"  THEN 1 ELSE 0 END) as completed
SUM(CASE WHEN intuit_sync_status = "failed"     THEN 1 ELSE 0 END) as failed
SUM(CASE WHEN intuit_sync_status = "processing" THEN 1 ELSE 0 END) as processing
SUM(CASE WHEN intuit_sync_status IS NULL        THEN 1 ELSE 0 END) as pending
```

> Nota: `pending` se cuenta como **`IS NULL`**, no como el string
> `'pending'`. Una venta que nunca se intentó tiene `intuit_sync_status = NULL`.

---

## 10. Las validaciones

### 9.1 Los Form Requests

| Request | Reglas | Para qué |
|---------|--------|----------|
| `CreateSaleQuickBooksRequest` | **147** | Crear venta desde QuickBooks |
| `CreateCreditNoteQuickBooksRequest` | **97** | Crear nota de crédito desde QuickBooks |

### 9.2 El validador de contactos

`app/Services/QuickBooks/QuickBooksContactValidator.php` valida el contacto
antes de crear la venta. Verifica datos fiscales, país y tipo de contribuyente.

**Documentos relacionados:**

| Documento | Tema |
|-----------|------|
| [quickbooks-contact-validation-system.md](../technical/quickbooks-contact-validation-system.md) | Sistema de validación de contactos |
| [quickbooks-fiscal-number-validation-system.md](../technical/quickbooks-fiscal-number-validation-system.md) | Validación del número fiscal |
| [quickbooks-foreign-client-detection.md](../technical/quickbooks-foreign-client-detection.md) | Detección de clientes extranjeros |
| [quickbooks-companyname-validation-fix.md](../technical/quickbooks-companyname-validation-fix.md) | Validación del nombre de la compañía |

---

## 11. Trampas conocidas

| Trampa | Detalle |
|--------|---------|
| **Los dos flujos no son el mismo** | `fe_header` ≠ `Sales_Header_Imp`. Confundirlos hace que el diagnóstico apunte al lugar equivocado |
| **La retención tiene dos bases de cálculo** | QB usa `Subtotal` (base gravada); el panel usa `totalITBMS`. El monto **difiere** |
| **La hidratación de la retención tiene un orden fijo** | Después de `mount1()`, antes de `issueDocumentRun()`. Si se altera, la retención se pierde sin error |
| **Un código de retención fuera del catálogo se ignora en silencio** | Solo hay un `Log::warning`. El PAC después rechaza con DGI 2650 |
| **El catálogo `object_retentions` está en la BD principal** | No en el tenant. Se lee con `CatalogConnection` |
| **La retención es del cliente, no de la factura** | Si el cliente la tiene, todas sus facturas la llevan |
| **El código 8 requiere monto manual** | `otroMontoRetencion`; por defecto se pone en 0 |
| **Un 200 no significa factura creada** | QuickBooks puede devolver 200 con un cuerpo de error |
| **El rate limit de Intuit es agresivo** | Por eso el backoff de 8 reintentos. No lo acortes |
| **`pending` es `NULL`, no `'pending'`** | En los contadores del monitor; en `fe_header` el default sí es `'pending'` |
| **El JSON de Intuit puede venir malformado** | `attemptJsonRepair()` lo repara; sin eso, la sincronización falla |
| **La creación de clientes puede duplicar** | Depende de `isOriginAllowedForQB()`; revisa los orígenes excluidos |
| **`fe_sync_step` es lo que permite reanudar** | Si lo pones a 0, el job empieza de cero y puede duplicar |
| **El `refreshAccessToken` es manual** | Si el token expira, todas las sincronizaciones fallan |

### 10.1 Documentos de troubleshooting

| Síntoma | Documento |
|---------|-----------|
| Errores de la API de QuickBooks | [quickbooks-error-handling-improvements.md](../optimizations/quickbooks-error-handling-improvements.md) |
| Validación de moneda | [quickbooks-currency-validation-analysis.md](../troubleshooting/quickbooks-currency-validation-analysis.md) |
| Validación de exportación | [quickbooks-export-validation-analysis.md](../troubleshooting/quickbooks-export-validation-analysis.md) |
| Duplicados | [quickbooks-duplication-prevention-improved.md](../technical/quickbooks-duplication-prevention-improved.md) |
| Facturas no sincronizadas | `intuit:sync-status` → `admin/reports/quickbooks-sync-monitor` |

---

> Anterior: [18 - Despliegue y producción](18-despliegue-produccion.md) ·
> Volver al [índice](index.md)
