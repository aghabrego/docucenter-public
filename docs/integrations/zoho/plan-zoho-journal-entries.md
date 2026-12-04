# Plan de Implementación - Journal Entries (GJE) hacia Zoho Books

> Estado: **plan consolidado v3, pendiente de ejecución**.
> Fecha: 2026-10-28 (v2: 2026-10-22, v1: 2026-10-20)
> Objetivo: enviar a Zoho Books **dos flujos de dos módulos distintos**:
>
> 1. **CloudBeds → factura Zoho** (`POST /invoices`): las facturas que DocuCenter
>    importa de CloudBeds (`Sales_Header_Imp` con `origin = 'cloudbeds'`) se
>    espejan en Zoho Books, con sus **ítems** cargados y sus **cuentas de
>    ingreso** resueltas por categoría.
> 2. **InvuPOS → resumen diario Zoho** (`POST /journals`): los asientos de
>    diario general que genera el módulo InvuPOS (`GJE_Header_Imp` +
>    `GJE_Detail_Imp`) se replican en Zoho Books, como ya hace hoy con
>    QuickBooks Online.
>
> Ambos flujos comparten **una sola capa de resolución de cuentas**: el plan de
> cuentas de Zoho (descargado y cacheado) + una tabla de mapeo administrable,
> porque el código contable que manejan InvuPOS y CloudBeds es **local** y
> Zoho exige `account_id` numérico.
>
> Este documento **consolida** el análisis previo
> [envio-gje-zoho-books-oauth.md](envio-gje-zoho-books-oauth.md) con la
> verificación en vivo contra la API real de Zoho, contra la base de datos de
> producción replicada y contra el código real de DocuCenter.
>
> **La versión 2 corrigió 7 suposiciones erróneas de la v1** (§1.2).
> **La versión 3 agrega el módulo CloudBeds** (§1.3) y **redefine la estrategia
> de cuentas** (§4.1) a partir del hallazgo de la *Accounting API* de CloudBeds.

---

## 1. Resumen ejecutivo

Hoy DocuCenter exporta el resumen contable de InvuPOS a **QuickBooks** usando
`AccountName` (texto). Zoho Books **no acepta texto**: exige `account_id` numérico.
Por eso no es un "copiar y pegar" del job de QuickBooks, sino una implementación
nueva con su propia capa de resolución de cuentas.

| Concepto | QuickBooks (existe) | Zoho Books (nuevo) |
|---|---|---|
| Endpoint | `POST /aciv2/create_journalentry_quickbooks` (proxy ACI) | `POST https://www.zohoapis.com/books/v3/journals?organization_id=X` |
| Cuenta | `AccountName` (texto libre) | `account_id` (ID numérico, 19 dígitos) |
| Signo | `PostingType: Debit/Credit` | `debit_or_credit: debit/credit` |
| Importe | `Amount` (positivo) | `amount` (positivo) |
| Idempotencia | `Id` + `SyncToken` | `reference_number` (clave natural) |
| Publicación | Automática | `draft` → `POST /journals/{journal_id}/status/publish` |
| Scope OAuth | n/a (proxy basic auth) | `ZohoBooks.accountants.CREATE` / `.READ` |

Para el flujo de **facturas** (CloudBeds → Zoho) la comparación es otra:

| Concepto | QuickBooks (existe) | Zoho Books (nuevo) |
|---|---|---|
| Endpoint | gateway ACI de invoices | `POST /books/v3/invoices` + `POST /books/v3/customerpayments` |
| Cuenta de ingreso | por ítem del catálogo | `line_items[].item_id` → el ítem de Zoho lleva su `income_account_id` |
| Cliente | `CustomerRef` | `customer_id` (contact de Zoho) |
| Idempotencia | `DocNumber` | `invoice_number` = `Sales_Header_Imp.InvoiceNumber` (`CB-{n}`) |
| Impuestos | por ítem | `tax_id` (de `getTaxes()`, match por porcentaje) |

### 1.1 Alcance de esta v3

El plan cubre **dos módulos y dos destinos**, en un **cruce deliberado**: cada
módulo alimenta **un** destino de Zoho Books, para no duplicar la contabilidad.

| Módulo → destino | Qué hace | Estado |
|---|---|---|
| **A. InvuPOS → Diario general (GJE) → Zoho Books** | `GJE_Header_Imp` → `POST /journals` | **Alcance principal** (heredado de v2) |
| **B. CloudBeds → Factura → Zoho Books** | `Sales_Header_Imp` (`origin='cloudbeds'`) → `POST /invoices` | **Alcance principal (nuevo en v3)** |

> **Por qué este cruce y no "cada módulo hace las dos cosas":**
> `POST /invoices` con un ítem que tiene `income_account_id` **ya contabiliza
> el ingreso** en Zoho. Si la misma venta enviara además un journal con esa
> misma cuenta, el ingreso quedaría **duplicado** en el libro mayor de Zoho.
> Por eso cada módulo usa un destino y solo uno. La decisión es
> **configurable por organización** (ver §4.8), de modo que si un hotel
> necesita ambos, se documenta explícitamente el riesgo.
>
> **La organización destino es configurable por organización.** En InvuPOS se
> activa en la fila de `Configurationinvuposorganization` de esa organización,
> igual que hoy se activa QuickBooks (§4.8). En CloudBeds la organización
> destino es la de la propia `Connection` (`application='cloudbeds'`), que ya
> tiene `organization_id` (§4.8).

### 1.2 Correcciones a la v1 (verificadas contra la API y la BD)

| # | Suposición de la v1 | Realidad verificada | Impacto |
|---|---|---|---|
| **E1** | "No hay cruce InvuPOS × Zoho" → hay orgs con ambos | **Confirmado**: 0 orgs con InvuPOS **y** Zoho a la vez. Orgs con Zoho: `104, 106, 121, 176, 210`. Orgs con InvuPOS: 34. El cruce real es **InvuPOS × ACI Cloud**: `95, 195` | **Alta.** Hoy el destino real de los GJE es QuickBooks, no Zoho. Zoho es un destino **nuevo** que hay que habilitar **org por org desde la configuración de InvuPOS** (la org destino es configurable, ver §4.8). De las 30 configs `api_type=sale`, **ninguna** tiene conexión Zoho todavía |
| **E2** | `Reference` = `vta-ABCDE-195-261019` | **`$org->name` no existe** (la columna es `nombre`). Todos los `Reference` reales salen con el nombre vacío: `je--80-260101`, `vta--195-260731` | **Alta.** El `Reference` real es `vta--195-260731` (doble guion). **No se puede reconstruir el `Reference` en el job de Zoho** con la fórmula de la v1, porque esa fórmula produce un valor distinto al almacenado. El job de Zoho debe **leer el `Reference` de la BD**, no regenerarlo |
| **E3** | Idempotencia por `reference_number` (1 journal por Reference) | El filtro `reference_number` de Zoho **funciona** (verificado en vivo, devuelve `search_criteria` con `comparator: equal`). Pero un `Reference` puede agrupar **varios asientos** (`org=176`, `ref=PRUEBA-INNOVA-001` → 2 `TransactionID`) | **Media.** Se mantiene la idempotencia por `reference_number`, pero hay que definir qué se hace cuando un Reference tiene varios asientos (§4.4) |
| **E4** | `GL_Account` no coincide con nada de Zoho; hay que mapear por `code`/`name` | `GL_Account` **es un código contable local** (ej. `1104`, `4106.11`, `11010403`) y **coincide con `Chart_Exp.AccountId`** local (org 80: `1104, 1105, 1107, 1106, 1108` de 10 coinciden). El `account_code` de Zoho **usa otro formato** (org 210: `1101-01`, org 104: `1120302`) | **Alta.** El match directo `GL_Account → account_code` **no funciona**. Hay que matchear contra `Chart_Exp` local y de ahí a Zoho (§4.1) |
| **E5** | "Cuentas de Zoho: 100% con `account_code` salvo org 210" | Org 210 tiene **182 cuentas, 143 con `code` (79%)** y solo 39 sin code. Org 104: 200 cuentas, 177 con code (88%) | **Baja.** La v1 exageraba el hueco. Pero **el `code` de Zoho tiene formato jerárquico con guion** (`1101-01`), incompatible con el `GL_Account` local plano (`1101`) |
| **E6** | `GL_Account` max 15 → no cabe un `account_id` de 19 | Correcto, pero irrelevante: **el `account_id` nunca se guarda en `GL_Account`**, se resuelve en runtime | **Baja.** Se mantiene la conclusión (resolver, no almacenar) |
| **E7** | R1: scope `ZohoBooks.accountants.CREATE` "ya cubierto por `ZohoBooks.fullaccess.all`" | **No verificable**: el `scope` OAuth es un campo **libre** capturado en la UI (`settings.scope`) y **no existe en las 5 conexiones Zoho** de la BD (se autoriza con un scope que el usuario teclea). El tokeninfo de Zoho (`/oauth/v2/tokeninfo`) devuelve **404** en `accounts.zoho.com` | **Media.** R1 pasa de "ya cubierto" a **"por verificar en la org destino"**. Si el token no tiene scope `accountants`, el `POST /journals` fallará con 403 |

### 1.3 Hallazgos nuevos de la v3 (módulo CloudBeds)

Verificados contra la documentación oficial de CloudBeds y contra el código
real de DocuCenter.

| # | Suposición | Realidad verificada | Impacto |
|---|---|---|---|
| **C1** | "CloudBeds solo expone facturas; no hay catálogo de ítems ni categorías" | **Falso.** La API v1.3 expone `GET /api/v1.3/getItems` (scope `read:item`) con `itemID`, `sku`, `itemCode`, `name`, `categoryID`, `categoryName`, `price`, `taxes[]`; y `GET /api/v1.3/getItemCategories` con `categoryID`, `categoryName`, `categoryCode` | **Alta.** Se puede "cargar los ítems" como pide el proveedor, y la **categoría del ítem** es la clave natural del vínculo cuenta↔ítem | ⚠️ **Verificado en vivo (2026-10-28):** `getItems` responde **HTTP 200 con `data: []`** (la propiedad 256244 no tiene ítems de stock) y `getItemCategories` responde **200 con 1 categoría** (`comida`, `categoryID 220862`) |
| **C2** | "Las cuentas hay que inventarlas porque CloudBeds no expone un plan de cuentas" | **Falso.** La *Accounting API* (`/accounting/v1.0`) expone `GET /custom-general-ledger-codes` → `{id, name, code, conditionalCode, group, archived}`. Los `group` son: `payments`, `products`, `reservations`, `taxes_fees`, `deposit_transfers`, `accounts_receivable_transfers`, `current_ledger`, `spaces`, `channel_commission`, `gratuity` | **Alta.** CloudBeds ya tiene el vínculo "tipo de transacción → código contable del hotel". Es el **equivalente nativo** de lo que InvuPOS hace con `import_invupos_settings.accounts` |
| **C3** | "Hay que resolver el código contable desde cero" | **Falso.** `GET /custom-transaction-codes` expone el mapeo completo: `{name, code, transactionItemCode, sku, itemGroup, customGeneralLedgerCodeId, itemId, posItemId, taxId, feeId, paymentId, spaceId, channelId}`. `customGeneralLedgerCodeId` apunta al GL code | **Alta.** Cadena de resolución **determinista**, sin heurísticas ni coincidencias por prefijo. ⚠️ **Verificado en vivo:** responde **403** con el scope actual; requiere `read:payment` |
| **C4** | "El `internalCode` de la línea de CloudBeds no sirve para nada" | Es el **internal transaction code** (impuestos: `8000`, `8000R`). `GET /accounting/v1.0/internal-transaction-codes` lista el catálogo completo (`ROOM_REVENUE_RATE`, `ITEM_SERVICE`, `TAX`, `FEE`, `PAYMENT`, `CUSTOM_ITEM`, `GRATUITY`, `SERVICE_CHARGE`, ...) | **Media.** Permite clasificar la línea **sin depender del texto** de `description`, que hoy se usa como fallback frágil (`stripos($description,'IVA')`) |
| **C5** | "El scope actual de CloudBeds alcanza para todo" | El scope configurado es `read:hotel read:reservation`. La Accounting API exige **`read:payment`**; los ítems exigen **`read:item`** | **Alta.** Hay que **re-autorizar** las conexiones CloudBeds con el scope completo. Un *refresh* **no** amplía scopes: el refresh hereda el consentimiento original |
| **C6** | "CloudBeds podría facturar doble si se mandan factura y journal" | **Confirmado.** `POST /invoices` con un ítem que tiene `income_account_id` ya contabiliza el ingreso; un journal con la misma cuenta lo duplicaría | **Alta.** Motiva el cruce de destinos de §1.1 |

> **Consecuencia de C1-C3:** el pedido del proveedor (*"cargar los items"*,
> *"vincular cuentas — categorías"*, *"a partir de ahi tomas las cuentas"*) tiene
> un respaldo **nativo en la API de CloudBeds**. No hay que inventar el
> vínculo: CloudBeds ya lo expone, y DocuCenter debe **consumirlo** y **traducirlo**
> a `account_id` de Zoho.

---

## 2. Análisis del módulo actual (referencia QuickBooks)

### 2.1 Las 4 piezas a replicar

| Pieza | Ubicación | Responsabilidad |
|---|---|---|
| Configuración | `app/Http/Livewire/Setting/Invupos.php` + `resources/views/livewire/setting/invupos.blade.php` | Flags `write_quickbooks_online` / `how_write_quickbooks_online` |
| Job de envío | `app/Jobs/Invupos/UploadSalesGeneralDiaryIntuitJob.php` | Lee GJE → API → marca `EzeeExport = true` |
| Disparo | `app/Console/Commands/POS/UpdateInvuPosModule.php:224-226` (cadena, cada 30 min) + `app/Console/Commands/Integrations/UploadSalesGeneralDiaryIntuitCommand.php` (manual) | Encadena y despacha |
| Reenvío manual | `app/Http/Livewire/Admin/Reports/AccountingMappingManager.php:326` | Reenvía los `EzeeExport = false` agrupados por fecha |

### 2.2 Modelo de datos (verificado en BD de producción)

**`GJE_Header_Imp`** (tabla dinámica por tenant, sin migración Laravel)

| Columna | Tipo | Uso |
|---|---|---|
| `TransactionID` | bigint PK | Identificador del asiento |
| `Reference` | varchar(45) | Clave natural. Prefijos reales observados: `vta-`, `je-`, `cn-`, `VENTA-`, `CT-`, `DOC-` |
| `Date` | datetime | Fecha contable (`TxnDate` en QB) |
| `EzeeExport` | bit(1) | Marca de exportado a QuickBooks |
| `ID_compania` | bigint | Compañía del tenant |
| `org_source_id` / `source_transaction_id` | bigint | Trazabilidad del origen |

**`GJE_Detail_Imp`** (líneas del asiento)

| Columna | Tipo | Uso |
|---|---|---|
| `DetailID` | bigint PK | `ItemId` en QB |
| `TransactionID` | bigint | FK al header |
| `GL_Account` | varchar(15) | **Cuenta contable en texto** (punto de fricción con Zoho) |
| `Description` | varchar(160) | Concepto (`dr-payment-EFECTIVO`, `cr-subcategory-...`) |
| `Amount` | decimal(16,4) | Signo: **+ = débito, − = crédito** |

> **Nota de tipos:** el stub declara `decimal(0,4)` pero la BD real usa
> `DECIMAL(16,4)`. La v1 lo tenía mal.

### 2.3 Los caminos de ingreso del GJE

| Origen | Endpoint / Job | Prefijo `Reference` |
|---|---|---|
| API ACI Cloud | `POST /api/acicloud/general_journal_entry(s)` → `ACIcloudService::processGeneralJournalEntries()` | (libre) |
| Motor `docucenter` | `CreateSalesOrderSummaryJob` | `vta-` |
| Motor `docucenter` | `CreateCreditNotesSummaryJob` | `cn-` |
| Motor `invupos` | `CreateJournalEntrySummaryJob` | `je-` |
| Aloha (tenders) | `AlohaImportTendersJob` | `VENTA-` |
| Consolidado SQL Server | `DocuclickaiCreateConsolidatedFromJsonJob` | (libre) |

> La v1 solo mencionaba `vta-` y `je-`. La realidad tiene **6 prefijos**.
> Ver §4.6 para la decisión de qué prefijos cubre el job de Zoho.

### 2.4 Origen del `GL_Account`

````
Panel InvuPOS (campo texto "cashAccountID")
  └─> ImportConfigurationInvupos.accounts.details[].cashAccountID
        └─> CreateJournalEntrySummaryJob::resolveAccounts()   (L193-L242)
              └─> GJE_Detail_Imp.GL_Account   (texto, ej. "1104", "4106.11")
                    └─> UploadSalesGeneralDiaryIntuitJob → AccountName  ✓ (QB acepta texto)
                          └─> POST /journals → necesita account_id  ✗
````

El `GL_Account` es **texto libre capturado por el operador**, validado con
`max:15`. **Es un código contable local, no un nombre de cuenta de Zoho.**

### 2.5 El módulo CloudBeds (flujo B) — estado actual

**Verificado contra el código real.** A diferencia de InvuPOS, CloudBeds es un
importador **de una sola dirección**: trae documentos fiscales de la API de
CloudBeds y los guarda en las tablas genéricas de venta. **No genera GJE y no
envía nada a ningún sistema externo.**

#### 2.5.1 Inventario

| Elemento | Ubicación | Rol |
|---|---|---|
| Job | [app/Jobs/Cloudbeds/ImportInvoicesJob.php`../../app/Jobs/Cloudbeds/ImportInvoicesJob.php` | **Único job.** Importa documentos fiscales → `Sales_Header_Imp`/`Sales_Detail_Imp` |
| Cliente API | [app/Services/Cloudbeds/CloudbedsService.php`../../app/Services/Cloudbeds/CloudbedsService.php` | API v1.3 + Fiscal Documents API. **Sin** métodos de ítems, categorías ni Accounting API |
| Token | `app/Services/Cloudbeds/CloudbedsTokenHelper.php` | Decodifica el JWT: scopes, `exp`, `auth_time` |
| OAuth | `app/Http/Controllers/CloudbedsAuthController.php` | Flujo OAuth 2.0 (auth + callback + refresh) |
| Comandos | `app/Console/Commands/Cloudbeds/{CloudbedsAuthCommand,DownloadInvoices}.php` | `cloudbeds:auth`, `cloudbeds:download-invoices` |
| Configuración | `connections.settings` (`application='cloudbeds'`) | `client_id`, `client_secret`, `access_token`, `property_id`, `scope`, `properties[]` |

#### 2.5.2 Qué escribe hoy

| Tabla | Modelo | Modo |
|---|---|---|
| `Sales_Header_Imp` | `SalesHeaderImp` | upsert por `source_invoice_uuid` = `doc['id']` |
| `Sales_Detail_Imp` | `SalesDetailImp` | delete + insert |
| `Customers_Imp` | `CustomersImp` | insert si no existe |

**Columnas de `Sales_Detail_Imp` que CloudBeds deja en `NULL`:**
`Item_Code`, `GL_Sales_Acct`, `Category_ID`, `Sub_Category_ID`, `Discount_ID`.
→ **No hay cuenta contable asociada a la línea.** Esto es exactamente lo que
el proveedor pide resolver ("vincular cuentas — categorias").

#### 2.5.3 El mapeo de la línea (lo que sí hay)

````
CloudBeds: internalCode  ──►  Sales_Detail_Imp.Item_id        (varchar 20)
            description   ──►  Sales_Detail_Imp.Description    (varchar 500)
            amount        ──►  Sub_Total / Unit_Price
            taxes[]       ──►  Itbms
            discount      ──►  Discount
````

> **`internalCode` es el "internal transaction code" de CloudBeds** (impuestos:
> `8000`, `8000R`). El job detecta la línea de IVA con
> `in_array($internalCode, ['8000','8000R'])` **y** con un fallback por texto
> (`stripos($description, 'IVA')`).

#### 2.5.4 Hallazgos del módulo

| # | Hallazgo | Detalle |
|---|---|---|
| 1 | **Nunca genera GJE** | No hay una sola referencia a `GJE_Header_Imp`/`GJE_Detail_Imp` en `app/Jobs/Cloudbeds/` |
| 2 | **Nunca envía a un sistema externo** | No hay `createInvoice`, `POST /invoices` ni `journals` en el módulo |
| 3 | **`origin='cloudbeds'` no está en `allowedOriginsForQB`** | `UpdateIntuitOrdersJob.php:61-71` → las facturas de CloudBeds **nunca** llegan a QuickBooks |
| 4 | **No hay catálogo de ítems** | `Item_id` guarda el `internalCode` crudo, sin catálogo detrás (D15) |
| 5 | **No hay modelo propio de CloudBeds** | Todo va a tablas genéricas (`Sales_*`, `Customers_Imp`) |
| 6 | **`TaxID` se calcula y se descarta** | Se lee `ImportConfigurationMagaya::getAccountInfo('TaxID', ...)` (L308) y se escribe `'TaxID' => null` (D11) |
| 7 | **No hay schedule de descarga** | `cloudbeds:download-invoices` es **manual** (modal en E-Invoice o CLI). El `Kernel.php` solo programa `cloudbeds:auth --refresh-all` (D10) |
| 8 | **Scope parcialmente insuficiente** | Concedido: `offline_access, read:hotel, write:reservation, read:reservation`. **`read:item` ya funciona** (200); **falta `read:payment`** para toda la Accounting API (403) (R8) |

#### 2.5.5 Lo que hay que construir (resumen)

El módulo CloudBeds es, hoy, **solo un importador**. Para llegar a Zoho
hace falta:

1. **Catálogo** de ítems — **crear** en Zoho uno por `internalCode` (no hay catálogo que cargar) → F13/F14
2. **Vínculo cuentas↔categorías** (Accounting API) → F13
3. **Poblar `GL_Sales_Acct` / `Category_ID`** en las líneas → F15
4. **Transformer + importer** de factura Zoho → F16
5. **Job + schedule** → F17
6. **Configuración** por org → F18

### 2.6 Bug latente detectado (no documentado en la v1)

`GJEDetailImp::generalJournalEntry()` (`app/Models/GJEDetailImp.php:91-94`)
apunta a `belongsTo(User::class, 'TransactionID')` en vez de
`GJEHeaderImp::class`. La relación **no se usa** en el flujo actual
(el job usa `GJEHeaderImp::with(['generalJournalEntryDetailds'])`), pero es
un bug latente. Corregir en F1.

---

## 3. Hallazgos críticos

### 3.1 Regla de la API de Zoho (verificada contra documentación oficial)

`POST /journals` exige `account_id` en cada elemento de `line_items`.
- En el **body de creación** solo se acepta `account_id`.
- `account_name` y `account_code` aparecen únicamente en las **respuestas**.

Comprobación en vivo contra la API real:

````
GET /chartofaccounts/9999999999999999999   (inexistente)  →  error
GET /chartofaccounts/6088114000000572109   (existente)    →  OK
````

> **Una cuenta que no exista en Zoho => el journal es rechazado.** No hay
> creación implícita ni tolerancia.

Payload confirmado en la doc oficial (scopes: `ZohoBooks.accountants.CREATE`
para crear y publicar, `ZohoBooks.accountants.READ` para leer):

````json
{
  "journal_date": "2013-09-04",
  "reference_number": "7355",
  "notes": "Loan repayment",
  "journal_type": "both",
  "line_items": [
    {
      "account_id": "460000000000361",
      "description": "string",
      "amount": 5000,
      "debit_or_credit": "credit"
    }
  ]
}
````

### 3.2 La clave natural `reference_number` es un filtro real (verificado en vivo)

````
GET /journals?reference_number=ZZZ-NO-EXISTE-123&organization_id=X
→ {
    "journals": [],
    "page_context": {
      "search_criteria": [{
        "column_name": "reference_number",
        "search_text": "ZZZ-NO-EXISTE-123",
        "comparator": "equal"
      }]
    }
  }
````

**Conclusión:** el filtro es exacto y funciona. Es la base de la idempotencia.
Variantes disponibles: `reference_number_startswith` y `reference_number_contains`.

### 3.3 El `GL_Account` NO coincide con el `account_code` de Zoho

Este es el hallazgo que más cambia el diseño. Datos reales:

| Dónde | Ejemplos | Formato |
|---|---|---|
| `GJE_Detail_Imp.GL_Account` (local) | `1104`, `1105`, `4106.11`, `11010403`, `410101` | Plano, a veces con punto |
| `Chart_Exp.AccountId` (local) | `1101`, `1102`, `1104`, `1109`, `1110` | Plano, coincide con `GL_Account` |
| `account_code` de Zoho (org 210) | `1101-01`, `1102-02`, `5110-01`, `5110` | **Jerárquico con guion** |
| `account_code` de Zoho (org 104) | `1120302`, `1140206`, `4110101` | Plano de 7 dígitos |

**Cruce real verificado (org 80, `HARPOK COSTA VERDE`):**

````
GL_Account del GJE:  1104, 1105, 1107, 1106, 1108, 3001, 4000, 2110, 4220-INGRESOS-P
Chart_Exp.AccountId: 1101..1110, ...
MATCH: 1104, 1105, 1107, 1106, 1108      → 5 de 10 coinciden
````

Los que no coinciden (`3001`, `4000`, `2110`, `4220-INGRESOS-P`) son códigos
**locales sin equivalente en `Chart_Exp`**. Es decir: incluso el match local
`GL_Account → Chart_Exp.AccountId` tiene huecos.

**Y el prefijo de `GL_Account` NO es unívoco en Zoho:**

````
org=210, prefijo '1101' → 6 candidatos:
   Caja General | Caja Chica Operación | Caja Chica Administración
   | Bac Credomatic 100429422 Oasis Hotel | ...
org=210, prefijo '1102' → 9 candidatos
prefijo_base_con_multiples_candidatos = 25 de 31   (org 210)
prefijo_base_con_multiples_candidatos =  3 de 173  (org 104)
````

**Conclusión:** el match por prefijo es **peligroso** (25/31 ambiguos en la org
210). Solo es viable el match **exacto** de código completo.

### 3.4 Defecto actual en `ZohoChartOfAccountsImporter`

`app/Services/Zoho/ZohoChartOfAccountsImporter.php:173-204`
(`mapZohoAccountToChartExp()`) descarta el `account_id` real y guarda solo el
`account_code`:

````php
if (!empty($accountCode)) {
    $finalAccountId = $accountCode;   // prioriza el code
} else {
    $finalAccountId = $accountId;     // account_id solo como fallback
}
````

`Chart_Exp.AccountId` es `varchar(20)`: el `account_id` (19 chars) **cabe**,
pero no puede convivir con el `account_code` en la misma columna sin ambigüedad.

> **Verificado en org 176**: `Chart_Exp` tiene **131 filas** y mezcla ambos
> formatos: `AccountId=1103` (código) junto a `AccountId=88754000000000370`
> (`account_id` de Zoho). La columna es una **bolsa de dos formatos**.

### 3.5 DocuCenter no puede crear cuentas en Zoho

El inventario de endpoints de `ZohoSelfClientService` **no incluye**
`POST /chartofaccounts`. Hoy no existe forma de crear la cuenta faltante
desde DocuCenter.

### 3.6 Cobertura real de `Chart_Exp` en las orgs con Zoho

| Org | `Chart_Exp` | Notas |
|---|---|---|
| 104 | BD no existe | No aplica |
| 106 | BD no existe | No aplica |
| 121 | **NO tiene** la tabla | No aplica |
| 176 | 131 filas (formato mixto) | Aplica |
| 210 | **NO tiene** la tabla | No aplica |

> **Hallazgo relevante:** las orgs con Zoho **no tienen `Chart_Exp` importada**
> salvo la 176. Y la org 176 tiene el formato mixto. Esto refuerza que la
> resolución de cuentas **no puede depender de `Chart_Exp`**.

### 3.7 La Accounting API de CloudBeds expone el vínculo cuentas↔categorías (HALLAZGO CLAVE)

Este es el hallazgo que **redefine** la estrategia de cuentas para CloudBeds.
Verificado contra la documentación oficial de CloudBeds.

> **Base URL:** `https://api.cloudbeds.com` (producción) /
> `https://api.cloudbeds-stage.com` (staging).
> **Prefijo:** `/accounting/v1.0`.
> **Autenticación:** `Authorization: Bearer {access_token}` + header
> `X-Property-ID: {property_id}`.
> **Scope:** **`read:payment`** para lectura, `write:payment` para escritura.
> **Importante:** los importes de la Accounting API vienen en la **unidad
> mínima de la moneda** (centavos). El campo `currencyScale` indica los
> decimales. El módulo actual usa la *Fiscal Documents API* (v1), que sí
> devuelve decimales. **No mezclar ambas sin convertir.**

#### 3.7.1 `GET /accounting/v1.0/custom-general-ledger-codes` — los "GL codes" del hotel

Devuelve un array de `CustomGeneralLedgerCodeModel`:

````json
{
  "id": "9f1c...",
  "version": 1,
  "name": "Room Revenue",
  "code": "4110",
  "conditionalCode": "4110-01",
  "group": "reservations",
  "archived": false
}
````

`group` es el eje de clasificación (valores reales del enum):
`payments`, `products`, `reservations`, `taxes_fees`, `deposit_transfers`,
`accounts_receivable_transfers`, `current_ledger`, `spaces`,
`channel_commission`, `gratuity`.

> **Esto es exactamente el "vincular cuentas — categorías"** que pide el
> proveedor, **nativo en CloudBeds**. El `code` (ej. `4110`) es un **código
> contable del hotel**, y es el equivalente funcional del `cashAccountID` de
> InvuPOS, pero **mantenido en el PMS y no en texto libre en DocuCenter**.

#### 3.7.2 `GET /accounting/v1.0/custom-transaction-codes` — el encadenamiento

Devuelve `CustomTransactionCodesModel`, que **une** un tipo de transacción con
su GL code:

````json
{
  "id": "a71...",
  "name": "Room Rate",
  "code": "4110",
  "transactionItemCode": "1001",
  "sku": "ROOMSTD",
  "itemGroup": "reservations",
  "customGeneralLedgerCodeId": "9f1c...",
  "itemId": "ITEM-22",
  "posItemId": "POS-7",
  "taxId": "TAX-3",
  "feeId": "FEE-1",
  "paymentId": "PMT-4",
  "spaceId": null,
  "channelId": null
}
````

**Cadena de resolución completa (determinista, sin heurísticas):**

````
internalCode (línea de la factura)
   └─► internal-transaction-codes  →  grupo (TAX, ITEM_SERVICE, PAYMENT, ...)
         └─► custom-transaction-codes  →  customGeneralLedgerCodeId
               └─► custom-general-ledger-codes  →  code  ("4110")
                     └─► Zoho: account_id (vía cascada §4.1)
````

> **Requiere `initialize` previo:** la doc indica que hay que llamar
> `POST /accounting/v1.0/custom-transaction-codes/initialize` **una vez** antes
> de poder leer los códigos por primera vez en una propiedad.

#### 3.7.3 `GET /accounting/v1.0/internal-transaction-codes` — el catálogo de códigos internos

Respuesta `{ "content": [{ "id", "code", "description", "group" }] }`, con
grupos: `ROOM_REVENUE_RATE`, `ROOM_REVENUE_MANUAL`, `ROOM_REVENUE_CANCELLATION`,
`ROOM_REVENUE_NO_SHOW`, `ITEM_SERVICE`, `ADDON`, `CUSTOM_ITEM`, `FEE`, `TAX`,
`PAYMENT`, `ACCOUNTS_RECEIVABLE`, `SPACE`, `CHANNEL_COMMISSION`, `GRATUITY`,
`SERVICE_CHARGE`, `N_A`.

> **Utilidad en DocuCenter:** permite clasificar cada línea de
> `Sales_Detail_Imp` por su naturaleza contable **sin depender del texto** de
> `description`. Hoy el job de CloudBeds detecta la línea de IVA con
> `stripos($description, 'IVA')` y con `internalCode in ['8000','8000R']`
> (`app/Jobs/Cloudbeds/ImportInvoicesJob.php`, líneas 338-349).
> Con este catálogo, la detección pasa a ser **por código**, no heurística.

#### 3.7.4 `GET /api/v1.3/getItems` y `GET /api/v1.3/getItemCategories` (API v1.3, scope `read:item`)

`getItems` devuelve `{ success, data: [{ itemID, itemType, sku, itemCode, name,
categoryID, categoryName, description, price, stockInventory, taxes[], fees[],
totalTaxes, totalFees, grandTotal }] }`, con `itemType` ∈ `product | service |
mealplan`.

`getItemCategories` devuelve `{ success, data: [{ categoryID, categoryName,
categoryCode, categoryColor }] }`.

> **Esto es el "cargar los items"** del proveedor. La **categoría** del ítem
> (`categoryID` / `categoryName`) es la clave natural para agrupar las líneas
> de la factura y asignarles la cuenta de ingreso.

> **⚠️ Requisito de scope:** la API v1.3 de ítems exige **`read:item`**.

##### Verificación en vivo (2026-10-28, conexión 61, org 208, propiedad 256244)

Token **refrescado** (válido hasta 2026-10-28 21:59) con el scope concedido
`offline_access, read:hotel, write:reservation, read:reservation`:

| Endpoint | HTTP | Resultado |
|---|---|---|
| `GET /api/v1.3/getItems` | **200** | `{ "success": true, "data": [] }` — la propiedad **no tiene ítems** de stock |
| `GET /api/v1.3/getItemCategories` | **200** | 1 categoría: `comida` (`categoryID 220862`, `categoryCode ""`) |
| `GET /accounting/v1.0/custom-general-ledger-codes` | **403** | `ACCESS_DENIED` — falta `read:payment` |
| `GET /accounting/v1.0/custom-transaction-codes` | **403** | `ACCESS_DENIED` — falta `read:payment` |
| `GET /accounting/v1.0/internal-transaction-codes` | **403** | `ACCESS_DENIED` — falta `read:payment` |
| `GET /fiscal-document/v1/fiscal-documents` | **200** | Flujo que **ya funciona** hoy |

**Dos conclusiones que corrigen el plan:**

1. **`read:item` ya está concedido** (aunque el plan lo daba por falta). Los ítems
   y categorías **se pueden leer hoy** sin re-autorizar. Lo que falta es
   **`read:payment`**, que habilita toda la *Accounting API* (los GL codes).
2. **La Accounting API es la parte bloqueada**, y es precisamente la que
   aporta el **vínculo cuentas↔categorías** (§3.7.1-3.7.3). Sin
   `read:payment` no hay forma de obtener el código contable del hotel.

##### ¿De dónde sale entonces el catálogo de ítems?

**Respuesta corta: en esta propiedad, no hay catálogo de ítems que traer.**
No es un problema de scope: es que la propiedad **no tiene ítems de stock
ni POS configurados**. Verificado contra **todos** los endpoints candidatos:

| Endpoint | HTTP | `total` / `data` |
|---|---|---|
| `GET /api/v1.3/getItems` | 200 | `data: []` (39 bytes de respuesta) |
| `GET /api/v1.3/getItems?itemCategoryID=220862` | 200 | `data: []` |
| `GET /item/v1/custom-items` (API **v2**) | 200 | `{"data":[],"total":0}` |
| `GET /api/v1.3/getItemCategories` | 200 | 1 étem: `comida` (`categoryID 220862`, `categoryCode ""`) |
| `GET /api/v1.3/getTaxesAndFees` | 200 | `IVA` 10% (works) |
| `GET /api/v1.3/getItem` (sin `itemID`) | 200 | `"Need to specify itemID parameter."` |

> **La categoría `comida` existe pero `categoryCode` viene vacío** (`""`),
> y **no hay ningún ítem** que la referencie. Es una categoría
> huófana, no un catálogo útil.

##### Lo que SÍ existe: el `internalCode` de las transacciones

El catálogo real de esta propiedad está **implícito en las transacciones**.
Analizando las 20 facturas y 19 líneas de la propiedad 256244:

| `internalCode` | Cantidad | `description` | Significado |
|---|---|---|---|
| `1000` | 14 | `Tarifa de la habitación - <tipo de habitación>` | **Ingreso por alojamiento** |
| `8000` | 5 | `IVA` | Impuesto (ITBMS) |

**Estructura completa de una línea** (`GET /fiscal-document/v1/fiscal-documents/{id}/transactions?nestTaxes=true`):

````json
{
  "id": "19574752739487",
  "propertyId": "256244",
  "sourceId": "70083570",
  "sourceIdentifier": "3276986729488",
  "sourceKind": "RESERVATION",
  "transactionDate": "2023-01-31T04:59:00Z",
  "guestName": "David Gilliand",
  "description": "Tarifa de la habitación - Doble Confort Room (Flexibilidad total)",
  "internalCode": "1000",
  "amount": 63,
  "availableAmount": 63,
  "documentFiscalizedAmount": null,
  "currency": "USD",
  "displayCurrency": null,
  "displayAmount": null,
  "displayAvailableAmount": null,
  "displayDocumentFiscalizedAmount": null,
  "folioId": "47309580",
  "status": "POSTED",
  "paidAmount": 0,
  "allocations": [],
  "taxes": null,
  "invoicedStatus": "NOT_INVOICED"
}
````

> **Campos que NO trae la línea:** ni `itemId`, ni `sku`, ni `categoryId`,
> ni `accountCode`, ni `revenueCenter`. **La línea no apunta a ningún
> ítem del catálogo** — solo lleva el `internalCode` y una `description`
> de texto libre.

##### Implicación para el plan (corrige P12)

El "cargar los items" de Apcon **no aplica a esta propiedad tal como está**.
Reformula:

| Enfoque | Realidad verificada |
|---|---|
| Cargar ítems de un catálogo | **No hay catálogo** (`getItems` y `custom-items` vacíos). Hay que **crear** los ítems en Zoho, no "cargar" unos existentes |
| Resolver la cuenta por categoría | La única categoría (`comida`) **no tiene ítems** y su `categoryCode` está vacío. **No sirve como clave contable** |
| Resolver la cuenta por `internalCode` | **Sí es la vía real**: `1000` → cuenta de ingreso por habitación, `8000` → cuenta de ITBMS. Son **2 categorías contables**, no un catálogo de productos |
| ¿Cuántos ítems hay que crear en Zoho? | **1 por `internalCode`** (más un `description` como `sku` descriptivo). No uno por tipo de habitación, porque el `description` varía por habitación pero el `internalCode` es el mismo |

> **Consecuencia de diseño:** el modelo "un ítem de Zoho por línea de
> factura" **no aplica** a CloudBeds. Lo natural es **un ítem de Zoho por
> `internalCode`** (o un item con `description` libre y la cuenta en el
> `income_account_id` del item). El `description` real ("Tarifa de la
> habitación - Elite Suite") se envía como `description` de la línea del
> invoice, **no** como nombre de ítem.
>
> **Y el `internalCode` es un `ítemGroup`-like estable**, no un
> `categoryID` de CloudBeds. Al mapearlo a `zoho_account_maps` con
> `source_module='cloudbeds'`, el `source_key` es **`1000` / `8000`**, no
> `220862`.

### 3.8 Matriz de scopes verificada en vivo (2026-10-28)

> **Este es el cuadro que responde "qu\u00e9 scope compra qu\u00e9".**
> Token de la conexi\u00f3n 61 (org 208, `property_id 256244`), **refrescado**,
> con el scope concedido `offline_access, read:hotel, write:reservation,
> read:reservation`.

| Endpoint | Scope seg\u00fan doc | HTTP | \u00bfTiene el scope? |
|---|---|---|---|
| `GET /api/v1.3/getItems` | `read:item` | **200** | \u2014 (ver nota) |
| `GET /api/v1.3/getItemCategories` | `read:item` | **200** | \u2014 (ver nota) |
| `GET /api/v1.3/getItem` | `read:item` | **200** | \u2014 (ver nota) |
| `GET /api/v1.3/getTaxesAndFees` | `read:taxesAndFees` | **200** | \u2014 (ver nota) |
| `GET /api/v1.3/getPaymentMethods` | `read:payment` | **200** | **NO** \u2192 la v1.3 no valida scopes |
| `GET /api/v1.3/getHotels` | `read:hotel` | **200** | S\u00ed |
| `GET /fiscal-document/v1/fiscal-documents` | `read:reservation` | **200** | S\u00ed |
| `GET /item/v1/custom-items` (v2) | `read:item` | **200** | \u2014 (ver nota) |
| `GET /accounting/v1.0/custom-general-ledger-codes` | `read:payment` | **403** | **NO** \u2192 **s\u00ed valida** |
| `GET /accounting/v1.0/custom-transaction-codes` | `read:payment` | **403** | **NO** \u2192 **s\u00ed valida** |
| `GET /accounting/v1.0/internal-transaction-codes` | `read:payment` | **403** | **NO** \u2192 **s\u00ed valida** |
| `POST /accounting/v1.0/transactions` | `read:payment` | **403** | **NO** \u2192 **s\u00ed valida** |
| `GET /accounting/v1.0/folios` | `read:payment` | **403** | **NO** \u2192 **s\u00ed valida** |

> **\u26a0\ufe0f Nota (importante):** el `200` de la **API v1.3 y v2 no prueba
> que el scope est\u00e9 concedido**, porque esas APIs **no validan scopes**:
> solo validan que el `propertyID` pertenezca al usuario del token. Prueba de
> control: `getPaymentMethods` (documentado como `read:payment`) devuelve
> **200 con datos reales** sin tener ese scope, y `getItems?propertyID=999999`
> devuelve `200` con `"None of the included property id's match..."` \u2014
> falla por *property*, no por *scope*.
>
> **La \u00fanica API que valida scopes en serio es la Accounting API**
> (`/accounting/v1.0`), que responde **403 `ACCESS_DENIED`** de forma
> consistente.

#### 3.8.1 Qu\u00e9 desbloquea exactamente `read:payment`

Una vez re-autorizado, se habilitan **cinco** endpoints de la *Accounting API*:

| Endpoint | Qu\u00e9 aporta al plan |
|---|---|
| `GET /custom-general-ledger-codes` | Los **GL codes del hotel** (`code`, `group`, `conditionalCode`). Es el **origen de la cuenta contable** (\u00a73.7.1) |
| `GET /custom-transaction-codes` | El **encadenamiento** `internalCode \u2192 customGeneralLedgerCodeId` (\u00a73.7.2) |
| `GET /internal-transaction-codes` | El **cat\u00e1logo** de c\u00f3digos internos con su `group` (`TAX`, `ITEM_SERVICE`, `PAYMENT`...) (\u00a73.7.3) |
| `POST /transactions` | **`generalLedgerCustomCode` y `account.chartOfAccountType` POR TRANSACCI\u00d3N** (ver abajo) |
| `GET /folios` | Folios por fuente (agrupaci\u00f3n contable) |

#### 3.8.2 El endpoint que m\u00e1s cambia el dise\u00f1o: `POST /accounting/v1.0/transactions`

Es un **POST** (b\u00f3squeda con filtros) y su respuesta `TransactionResponse`
incluye **campos que la API v1.3 no expone**:

```json
{
  "id": "19574752739487",
  "internalTransactionCode": "1000",
  "customTransactionCode": "...",
  "generalLedgerCustomCode": "4110",
  "amount": 6300,
  "currencyScale": 2,
  "currency": "USD",
  "customerId": "67656668",
  "sourceId": "70083570",
  "sourceKind": "RESERVATION",
  "subSourceId": "3276986729488",
  "parentId": "19612657242363",
  "originId": "...",
  "quantity": 1,
  "description": "Tarifa de la habitación - Doble Confort Room",
  "externalRelationKind": "ROOM",
  "serviceDate": "2023-01-31",
  "businessDate": "2023-02-02",
  "account": {
    "id": "...",
    "description": "...",
    "name": "...",
    "category": "DEPOSITS",
    "chartOfAccountType": "REVENUE"
  }
}
```

**Lo que esto aporta y la v1.3 no:**

| Campo | Valor para el plan |
|---|---|
| **`generalLedgerCustomCode`** | **El c\u00f3digo contable del hotel, ya resuelto, POR TRANSACCI\u00d3N.** Es el `source_key` directo para `zoho_account_maps` |
| `account.chartOfAccountType` | `REVENUE` / `EXPENSES` / `ASSETS` / `LIABILITIES` / `EQUITY` \u2014 **clasifica la l\u00ednea contablemente** |
| `internalTransactionCode` | El `internalCode` (`1000`, `8000`), como campo **estructurado** (no texto) |
| `businessDate` | La **fecha contable** del negocio (alineada al night audit), no la `transactionDate` |
| `parentId` / `originId` | La jerarqu\u00eda: cu\u00e1l l\u00ednea es hija de cu\u00e1l (impuesto sobre tarifa) |
| `quantity` | Cantidad (la v1.3 no la trae) |
| `customerId` | ID del huésped (la v1.3 solo trae el `guestName` de texto) |
| `externalRelationKind` | `ROOM`, `PAYMENT`, `ITEM`, `TAX`, `FEE`, `ADDON`... \u2014 **clasificaci\u00f3n de la l\u00ednea** |

> **Consecuencia:** con `read:payment`, la resoluci\u00f3n de cuentas deja de
> depender de encadenar cat\u00e1logos y pasa a ser **directa**: cada transacci\u00f3n
> trae su `generalLedgerCustomCode`. El `zoho_account_maps` se llenaria
> autom\u00e1ticamente con `source_key = generalLedgerCustomCode`.
>
> **Pero** la unidad es la **m\u00ednima** (`amount: 6300` = 63.00 USD) y hay que
> dividir por `10^currencyScale` (R11).

#### 3.8.3 Sobre `write:payment`

El `initialize` de los custom transaction codes (`POST
/accounting/v1.0/custom-transaction-codes/initialize`) exige **`write:payment`**
\u2014 no `read:payment`. Es la **\u00fanica** operaci\u00f3n de escritura que
necesitar\u00edamos, y es **idempotente** (*"If codes have already been
initialized, this endpoint has no additional effect"*).

> **Recomendaci\u00f3n:** pedir **`read:payment` + `write:payment`** + `read:item`
> en la re-autorizaci\u00f3n. `write:payment` no se usa para escribir nada en
> el plan \u2014 solo para el `initialize` \u00fcnico, que crea los registros vac\u00edos
> de c\u00f3digos por tipo de transacci\u00f3n (los que CloudBeds luego rellena
> con los GL codes del hotel en MFD).

### 3.9 Estado tras la re-autorización (verificado 2026-10-28, 14:45)

**La conexión 61 (org 208) fue re-autorizada** con `read:payment`. Estado real:

| Dato | Valor |
|---|---|
| `scope` configurado | `read:hotel read:reservation write:reservation read:item read:payment` |
| `scp` real del token | `read:payment, offline_access, read:item, read:hotel, write:reservation, read:reservation` |
| `auth_time` / `exp` | 2026-10-28 14:45:22 → 22:45:35 (**vigente**) |
| `write:payment` | **NO concedido** (falta) |

**La Accounting API ya responde 200 en sus endpoints de lectura:**

| Endpoint | HTTP | Resultado |
|---|---|---|
| `GET /custom-general-ledger-codes` | **200** | **3 GL codes** |
| `GET /internal-transaction-codes` | **200** | Catálogo completo de códigos internos |
| `GET /custom-transaction-codes` | **200** | **21 transaction codes** |
| `POST /transactions` | **200** | Transacciones con jerarquía completa |

#### 3.9.1 HALLAZGO CRÍTICO: el hotel NO tiene la contabilidad configurada

**Solo hay 3 GL codes**, y **ninguno es de ingreso**:

| `code` | `name` | `group` |
|---|---|---|
| `AR` | `Accounts receivable` | `accounts_receivable_transfers` |
| `""` | `""` | `deposit_transfers` |
| `""` | `""` | `current_ledger` |

Y los **21 custom transaction codes tienen `code: null`** y
`customGeneralLedgerCodeId: null` — **el hotel nunca asignó un código
contable a sus tipos de transacción**.

**Los `internalTransactionCode` reales** (catálogo completo del hotel):

| Código | `group` | Descripción |
|---|---|---|
| `1000` | `ROOM_REVENUE_RATE` | Tarifa de la habitación |
| `8000` / `8000R` | `TAX` | IVA |
| `8995V` | `GRATUITY` | Gratuity - Void |
| `9000A` | `PAYMENT` | Refund |
| `9100R` | `PAYMENT` | Routed Payment (Cash) |
| `4000A` | `CUSTOM_ITEM` | Custom Item (POS) - Adjust... |
| ... | ... | (21 transaction codes en total: `reservations`, `payments`, `taxes_fees`, `custom_item`) |

#### 3.9.2 Consecuencia: `generalLedgerCustomCode` viene `NULL`

Verificado sobre las transacciones reales:

```
internalTransactionCode: 1000
customTransactionCode:   (null)
generalLedgerCustomCode: (null)     <-- el código contable del hotel NO está
amount: 63   currencyScale: 2   currency: USD
quantity: 1  externalRelationKind: ROOM
businessDate: 2023-01-30   serviceDate: 2023-01-30
account: null
```

> **Esto **desmonta** la hipótesis de §3.8.2:** el endpoint
> `POST /transactions` **no** entrega el código contable del hotel, porque
> **el hotel no lo tiene configurado**. `generalLedgerCustomCode` es `null`
> en las 2 transacciones de la reserva de prueba, igual que
> `customTransactionCode`.

#### 3.9.3 CORRECCIÓN a R11: los importes NO vienen en centavos

El plan decía (R11) que la Accounting API devuelve la unidad mínima
(centavos). **Verificado: es FALSO para este hotel.**

```
amount: 63   currencyScale: 2   currency: USD
```

63 USD con `currencyScale: 2` → el importe **ya viene en unidades
monetarias** (decimales), no en centavos. Coincide con la *Fiscal Documents
API* (`amount: 63`, `documentFiscalizedAmount: 63`).

> **El `currencyScale` no es un divisor, es un metadato.** Aplicar
> `amount / 10^currencyScale` daría **0.63 USD** — un error de 100x.
> **No convertir.** La conversión solo aplica si algún hotel tiene
> `currencyScale: 0` con importes en centavos, lo que **no** ocurre aquí.

##### CORRECCIÓN: sí existe API de tipos de habitación (`getRoomTypes`)

> **Corrección (2026-10-28):** la v3 afirmaba que "CloudBeds no expone el
> catálogo de tipos de habitación" y que había que capturarlo a mano. **Es
> falso.** Existe `GET /api/v1.3/getRoomTypes` (scope `read:room`, que la v1.3
> **no valida**, §3.8) y **devuelve el catálogo completo y estructurado**.

**Verificado en vivo (propiedad 256244):**

| `roomTypeID` | `roomTypeName` | `roomTypeNameShort` | `roomTypeUnits` | `maxGuests` |
|---|---|---|---|---|
| `493816` | Suite Grand | `01` | 1 | 3 |
| `493821` | Duplex Confort | `02` | 1 | 3 |
| `493885` | Doble Suite | `03` | 1 | 5 |
| `493887` | luxury Suite | `04` | 1 | 3 |
| `493891` | Executive Duplex | `05` | 1 | 3 |
| `493892` | Elite Suite | `06` | 1 | 3 |
| `493893` | Royal Suite | `07` | 1 | 3 |
| `493897` | **Doble Confort Room** | `09` | 1 | 2 |

**Y lo más importante: `originId` de la transacción ES el `roomTypeID`.**

```
transacción:  originId = 493897   externalRelationKind = ROOM
              description = "Tarifa de la habitación - Doble Confort Room (Flexibilidad total)"
catálogo:     roomTypeID = 493897  roomTypeName = "Doble Confort Room"
```

> **No hay que parsear el `description`.** El vínculo
> `internalTransactionCode` + `originId` → `roomTypeID` → `roomTypeName` es
> **estructurado y determinista**, exactamente como el
> `Category_ID` → `codigo` de InvuPOS.

#### Otros catálogos verificados (v1.3)

| Endpoint | Scope doc | Resultado |
|---|---|---|
| `GET /getRoomTypes` | `read:room` | **8 tipos de habitación** con ID y nombre |
| `GET /getPackageNames` | `read:package` | `Cloudbeds Premier` (1) |
| `GET /getTaxesAndFees` | `read:taxesAndFees` | **2**: `IVA` 10% (`feeID 66282`, `availableFor: ["rate"]`) y otro |
| `GET /getItemCategories` | `read:item` | 1: `comida` (`categoryCode ""`) |
| `GET /getRooms` | `read:room` | 1 (paginación por defecto) |
| `GET /getRatePlans` | `read:rate` | **exige `startDate`** → `{"success":false,"message":"Parameter startDate is required"}` |
| `GET /item/v1/custom-items` (v2) | `read:item` | `{"data":[],"total":0}` |

> `getTaxesAndFees` da el `feeID` (`66282`) y el `internalTransactionCode` del
> IVA es `8000`/`8000R` — **el impuesto también se puede mapear por ID**, no
> solo por `description`.

#### Correspondencia con los patrones de InvuPOS

| InvuPOS | CloudBeds (con la API) | Antes (sin la API) |
|---|---|---|
| `Itemcategoryinvupos.codigo` + `nombre` | **`getRoomTypes[]`: `roomTypeID` + `roomTypeName`** | ❌ había que parsear el `description` |
| `accounts.categories[]` (bucket) | `accounts.room_types[]` (bucket) | — |
| `Category_ID` en la línea de venta | **`originId`** en la transacción | ❌ solo `description` |
| `DataProvider::categories()` | `DataProvider::roomTypes()` (nuevo) | — |

> **Consecuencia: el "modo 2" (§4.1.1) deja de ser una extensión frágil** y
> pasa a ser **una réplica exacta del patrón de InvuPOS**: bucket
> `room_types[]` con `roomTypeID` como llave, match por `originId`.

##### 3.9.5 Modelo de claves contables — VERIFICADO sobre 1000 transacciones

Se descargaron **1000 transacciones** de la Accounting API (rango
`transaction_datetime` 2020-2030, paginando con `nextPageToken`) y se hizo
join contra los catálogos de la v1.3. **El resultado invalida la suposición de
que "solo hay 2 internalCodes".**

| `internalTransactionCode` | `group` | `originId` apunta a | `externalRelationKind` | n | Importe |
|---|---|---|---|---|---|
| `1000` | `ROOM_REVENUE_RATE` | **`roomTypeID`** (8 tipos) | `ROOM` | 584 | ~41.500 |
| `8000` | `TAX` | `203970` (feeID del IVA) | `ROOM` | 378 | 3.060,31 |
| `8100` | `FEE` | `66142` / `65237` (feeID) | `ROOM` | 5 | 50,58 |
| `3000` | `ADDON` | `168490` (addon) | `ADDON` | 1 | 10,00 |
| `9000` | `PAYMENT` | `1` (payment method) | `PAYMENT` | 3 | −320,00 |
| `9100` | `PAYMENT` | `cash` (payment method) | `PAYMENT` | 1 | −110,00 |

**Los 4 hallazgos:**

1. **El `internalTransactionCode` es la clave primaria contable**, y hay **79 en
   el catálogo** del hotel (ver abajo). Los 4 grupos con datos reales en esta
   propiedad son `ROOM_REVENUE_RATE`, `TAX`, `FEE`, `ADDON` y `PAYMENT`.
2. **El `originId` es polimórfico**: apunta al `roomTypeID` en `1000`, al
   `feeID` del impuesto en `8000`, al `feeID` de la tasa en `8100`, al
   `addon` en `3000` y al **payment method** en `9000`/`9100`.
   **El `internalTransactionCode` dice de qué tipo es; el `originId` dice de
   cuál.**
3. **El signo ya viene en la transacción**: los pagos son **negativos**
   (`-320.00`, `-110.00`). No hay que derivarlo del `description`.
4. **El `parentId` es la jerarquía**: las 378 líneas de IVA tienen `parentId`
   != null → **el IVA cuelga de la tarifa**. Los 378 hijos de `8000` son
   exactamente los 378 del `8000`, lo que confirma el árbol.

> **⚠️ El `8000` tiene `originId: 203970` que NO aparece en
> `getTaxesAndFees`** (que devuelve `feeID 66282` para `IVA` y un `tax` sin
> `feeID`). Es un `taxID` de la Accounting API, no un `feeID` de la v1.3.
> **Hay que resolver el impuesto por `internalTransactionCode` (`8000`), no
> por `originId`.**

#### El catálogo real de internal transaction codes (79)

El hotel tiene **79 códigos internos**, no 2. Los grupos con `transactions`
reales:

| `group` | Códigos |
|---|---|
| `ROOM_REVENUE_RATE` | `1000` (Rate), `1000A` (Adjust), `1000R` (Routed), `1000V` (Void) |
| `TAX` | `8000`, `8000A`, `8000R`, `8000V` |
| `FEE` | `8100`, `8100A`, `8100R`, `8100V` |
| `ITEM_SERVICE` | `2000`, `2000A`, `2000R`, `2000V` |
| `ADDON` | `3000`, `3000A`, `3000R`, `3000V` |
| `PAYMENT` | `9000`, `9100`, `9200`, `9300`, `6000` + variantes `A`/`R`/`V` |
| `ROOM_REVENUE_MANUAL` | `1100`, `1100A`, `1100R`, `1100V` |
| `ROOM_REVENUE_NO_SHOW` | `1200`, `1200A`, `1200R` |
| `ROOM_REVENUE_CANCELLATION` | `5000`, `5000A`, `5000R`, `5000V` |
| `CUSTOM_ITEM` | `4000`, `4000A`, `4000R`, `4000V` |
| `SERVICE_CHARGE` | `8999`, `8999A`, `8999R`, `8999V` |
| `GRATUITY` | `8995`, `8995A`, `8995R`, `8995V` |
| `CHANNEL_COMMISSION` | `8800`, `8800A`, `8800R`, `8800V` |
| `SPACE` | `2900`, `2900A`, `2900R`, `2900V` |
| `ACCOUNTS_RECEIVABLE` | `7000` |

> **El sufijo es una convención consistente:**
> `A` = Adjustment, `R` = Routed, `V` = Void.
> **El `group` es la clave contable natural** (equivalente a la "categoría" de
> InvuPOS), y el `internalTransactionCode` es el equivalente de la
> "subcategoría".

#### Los 8 room types y un room type faltante

`getRoomTypes` devuelve **8** tipos, pero el join detectó un `originId`
`493895` = *"Superior Loft"* (**28 transacciones, 2.387,75**) que **NO está**
en el catálogo — ni siquiera con `includeArchived=true`.

> **→ Hay un room type huérfano.** O está archivado de otra forma, o es un
> tipo que CloudBeds no expone. **El job debe tolerar `originId` no
> encontrado** y reportarlo, no fallar.

#### Otros catálogos verificados

| Endpoint | Resultado | Útil para el plan |
|---|---|---|
| `getRatePlans` (con `startDate`/`endDate`) | **7 rate plans** con `rateID`, `roomTypeID`, `roomTypeName`, `roomRate` | Precio por tipo de habitación. **Exige fechas** |
| `getTaxesAndFees` | 2: `IVA` 10% (`feeID 66282`, `availableFor:["rate"]`) + 1 `tax` | `tax_id` de Zoho por porcentaje |
| `getPaymentMethods` | **14 métodos** con `code` | `code` = `originId` de los pagos (`cash`, `1`, `ebanking`...) |
| `getCurrencySettings` | `default: USD` | `currency_id` de Zoho |
| `getSources` | 1 | Canales de reserva |
| `getCustomFields` | **0** | No hay campos personalizados |
| `getItems` / `custom-items` | **0** | Confirma: sin ítems de stock |
| `getGroups` / `getHouseAccountList` | 0 | Sin grupos ni house accounts |
| `getRooms` | 1 (paginación) | — |
| `getPackages` | 1 (`Cloudbeds Premier`) | — |
| `getGuestList` | 100 | — |
| **v2** (`item/v1/*`, `rate/v1/*`, `room/v1/*`, `check/v1/*`, `amenity/v1/*`) | **404 / sin datos** | **La v2 no aporta nada aquí.** Todo está en v1.3 + Accounting API |

#### El modelo de claves que queda (definitivo)

````
transacción
  ├─ internalTransactionCode  '1000'        → ¿qué tipo de cargo?  (79 posibles)
  ├─ originId                 '493897'      → ¿de cuál? (roomTypeID | feeID | addon | método de pago)
  ├─ externalRelationKind     'ROOM'        → naturaleza de la relación
  ├─ parentId                 '195747...'   → jerarquía (IVA colgado de la tarifa)
  ├─ amount                   -320.00       → signo ya viene (pagos negativos)
  ├─ businessDate             '2023-01-30'  → fecha contable (night audit)
  └─ quantity                 1
       │
       ├─ roomTypeID ──► getRoomTypes  → roomTypeName  ('Doble Confort Room')
       ├─ feeID      ──► getTaxesAndFees → IVA 10%
       └─ payment    ──► getPaymentMethods → 'Cash'
````

> **Las 2 piezas que faltan** para cerrar el círculo contable:
> 1. **`feeID 203970`** (IVA) no aparece en `getTaxesAndFees` → resolver el
>    impuesto por `internalTransactionCode`, no por `originId`.
> 2. **El room type `493895` (Superior Loft)** no aparece en `getRoomTypes` →
>    el job debe tolerar `originId` no encontrado.

#### 3.9.4 Lo que sí aporta la Accounting API (aún sin contabilidad configurada)

| Campo | Valor | Ú til |
|---|---|---|
| `internalTransactionCode` | `1000` | **La clave contable real** (2 á categorías en esta propiedad) |
| `externalRelationKind` | `ROOM`, `PAYMENT`, `ITEM`, `TAX`... | Clasificación de la línea (más fiable que el texto) |
| `businessDate` | `2023-01-30` | **Fecha contable** (night audit), distinta de `transactionDate` |
| `serviceDate` | `2023-01-30` | Fecha de servicio (puede diferir del cargo) |
| `originId` | `493897` | ID del origen (la tarifa) |
| `rootId` / `parentId` | `19574752739487` / `null` | Jerarquía: cuál línea es hija de cuál (impuesto sobre tarifa) |
| `quantity` | `1` | Cantidad (la v1.3 no la trae) |
| `customerId` | `67656668` | ID del huésped (la v1.3 solo trae `guestName` de texto) |
| `currencyScale` | `2` | Decimales de la moneda (metadato, no divisor) |

#### 3.7.5 Consecuencia de diseño

Con C1+C2+C3, el pedido del proveedor se resuelve **sin inventar nada**:

| Pedido del proveedor (Apcon Consulting, 2026-10-26) | Cómo se resuelve | Estado |
|---|---|---|
| *"tenemos que cargar los items"* | **No hay catálogo que cargar** (v1.3 y v2 vacíos, §3.7.4). Se **crean en Zoho** uno por `internalCode` (`1000`, `8000`), con `income_account_id` según el GL code | ✅ sin scope nuevo |
| *"y vincular cuentas — categorias"* | `GET /accounting/v1.0/custom-general-ledger-codes` + `custom-transaction-codes` → `zoho_account_maps` con `source_module='cloudbeds'`, `source_key` = el `code` del GL code | ⚠️ **requiere `read:payment`** |
| *"a partir de ahi tomas las cuentas"* | La cascada §4.1 resuelve el `code` del GL code contra el CoA de Zoho cacheado | ✅ sin scope nuevo |
| *(más preciso)* | **`POST /accounting/v1.0/transactions`** trae **`generalLedgerCustomCode` por transacción**: resolución **directa**, sin encadenar catálogos (§3.8.2) | ⚠️ **requiere `read:payment`** |

## 4. Decisiones de diseño

### 4.1 Decisión A - Resolución de cuentas (REVISADA en v3)

**Problema real:** el código contable que manejan los módulos es **local**
(`GL_Account` en InvuPOS, GL code de CloudBeds) y hay que convertirlo en un
`account_id` de Zoho. No hay match directo posible (§3.3).

**Elegido: descarga del CoA de Zoho + tabla de mapeo administrable, por
organización y por módulo.**

| Aspecto | Decisión |
|---|---|
| Origen de la verdad | **El CoA de Zoho**, descargado en runtime y cacheado en `connection.settings['zoho_coa_cache']` (TTL 7 días, mismo patrón que `getTaxes()` / `getCurrencies()`) |
| Persistencia del mapeo | **`zoho_account_maps`** en la BD **principal** (no multi-tenant), porque el mapeo es *entre* el catálogo local y el de Zoho |
| Filas | `(organization_id, source_module, source_key, zoho_account_id, zoho_account_name, zoho_account_code, source, updated_at)` — **clave única `(organization_id, source_module, source_key)`** |
| `source_module` | `invupos` \| `cloudbeds` (permite que los dos módulos usen la misma tabla sin colisionar) |
| `source_key` | La clave **local** del módulo: `GL_Account` en InvuPOS; el `code` del GL code de CloudBeds en CloudBeds |
| `source` | `manual` (alta desde el panel) o `auto` (resuelto por el job) |
| Resolución en runtime | Cascada: **(1) `zoho_account_maps`** → **(2) match exacto `source_key` = `account_code` de Zoho** → **(3) match exacto `source_key` = `account_name` de Zoho**. **⚠️ Los pasos 2 y 3 deben validar el `account_type` esperado** (`income` para ingresos, `expense` para gastos, `accounts_receivable` para AR): sin eso, `3000` (ADDON) resolvería a `PATRIMONIO` (un `equity`). Ver §17.5-17.6 |
| Cache de Zoho | `connection.settings['zoho_coa_cache']` — alimenta los pasos 2 y 3 |
| Sin coincidencia | **Fail-fast**: se rechaza la línea con error explícito. Nunca se envía un journal o invoice con cuenta inventada |
| Persistencia en `Chart_Exp` | **Fuera de alcance.** Se documenta como deuda técnica (§12, D1) |

**Por qué una tabla y no solo el cache:**

El cache resuelve el match **por código exacto de Zoho**, que es lo que falla
(formatos incompatibles, §3.3). El problema real es que **el hotelero conoce su
cuenta de Zoho** (la ve en su pantalla) pero DocuCenter solo tiene el código
local. Sin una tabla administrable, cada cuenta sin match bloquea el asiento o
la factura entera sin forma de arreglarlo salvo editar código.

**Por qué no solo un campo en `Configurationinvuposorganization`:** porque el
mapeo es **1:N** (muchas cuentas locales → muchas de Zoho), no un par.

**Por qué `source_module` es parte de la clave:** InvuPOS y CloudBeds manejan
espacios de códigos **distintos** (`1104` local en uno puede no existir en el
otro). Separarlos por módulo evita que una cuenta resuelta para un POS se
aplique por error a un hotelero.

**Atribución de la resolución (quién propone el `account_id`):**

| Módulo | De dónde sale el `source_key` | De dónde sale el `account_id` de Zoho |
|---|---|---|
| **InvuPOS** | `GJE_Detail_Imp.GL_Account` (texto, capturado por el operador) | Cascada §4.1 sobre el CoA de Zoho. **El hotelero configura el texto que coincida con su `account_code` de Zoho** |
| **CloudBeds** | **`internalTransactionCode`** de la transacción (`1000`, `8000`, `8100`, ...) — la **clave primaria contable**, con 79 códigos en el hotel (§3.9.5). Opcionalmente el **`originId`** (`roomTypeID` | `feeID` | método de pago) para el sub-nivel | Cascada §4.1 sobre el CoA de Zoho. **El mapeo se configura en DocuCenter** (`zoho_account_maps`), porque **el hotel no tiene contabilidad configurada en CloudBeds** (§3.9.1) |

> **⚠️ CORRECCIÓN IMPORTANTE (v3, verificada §3.9.1):** la v3 asumía que
> CloudBeds ya traía el vínculo cuentas↔categorías. **Es falso para
> esta propiedad:** el hotel solo tiene **3 GL codes** (ninguno de ingreso) y sus
> **21 transaction codes tienen `code: null`**. El
> `generalLedgerCustomCode` por transacción también viene `null`.
>
> **Consecuencia:** el flujo B **no depende de CloudBeds** para la contabilidad.
> El `source_key` es el `internalTransactionCode` (2 categorías en esta
> propiedad: `1000` habitación, `8000` IVA) y el mapeo hacia la cuenta de
> Zoho **se captura y administra en DocuCenter**, igual que InvuPOS.
>
> **Lo que CloudBeds sí aporta** (y es valioso): el `internalTransactionCode`
> **estructurado**, el `externalRelationKind`, el `businessDate` (fecha contable
> de night audit), la jerarquía `parentId`/`originId` y el `quantity`.
> flujo de CloudBeds es *menos* dependiente de la tabla de mapeo: la mayoría
> de las cuentas se resuelven solas, y la tabla solo cubre los casos donde el
> código del hotel no coincide con el `account_code` de Zoho.

**Frontera con el alcance B:** el mismo `zoho_account_maps` sirve para el
mapeo de `GL_Sales_Acct` de `Sales_Detail_Imp` (flujo CloudBeds → invoice),
usando `source_module = 'cloudbeds'`.

### 4.1.1 Decisión I - Granularidad de cuentas en CloudBeds (patrón InvuPOS)

**Pregunta P14:** ¿una sola cuenta de ingreso para todas las habitaciones, o una por tipo de habitación?

**InvuPOS ya resuelve ese mismo dilema** con dos mecanismos distintos, y son el molde a replicar.

#### El patrón de InvuPOS (verificado en el código)

**Nivel 1 — Interruptor binario global vs por categoría.** El flag
`useCategoryToAssignAccount` decide si el ítem toma la cuenta global o la de su
categoría:

```php
// app/Jobs/Invupos/ItemMenuJob.php:134-140
$useCategoryToAssignAccount = $this->filterVar(
    ImportConfigurationInvupos::getAccountInfo('useCategoryToAssignAccount', $orgActive->getKey()),
    FILTER_VALIDATE_BOOL);
$glSalesAccount = ($useCategoryToAssignAccount === false)
    ? ImportConfigurationInvupos::getAccountInfo('glSalesAccount', $this->configuration->organization_id)
    : null;
$glInventoryAccount = ($useCategoryToAssignAccount === false)
    ? ImportConfigurationInvupos::getAccountInfo('glInventoryAccount', ...) : null;
$glCostOfSalesAccount = ($useCategoryToAssignAccount === false)
    ? ImportConfigurationInvupos::getAccountInfo('glCostOfSalesAccount', ...) : null;
$accounts = ($useCategoryToAssignAccount === true)
    ? (array) ImportConfigurationInvupos::getAccountInfo('categories', $orgActive->getKey())
    : [];
```

Y la escritura, con **fallback a la cuenta global** si la categoría no tiene
cuenta:

```php
// app/Jobs/Invupos/ItemMenuJob.php:166-168
'GL_Sales_Acct'       => empty($account) ? $glSalesAccount        : array_get($account, 'cashAccountID'),
'GL_Inventory_Acct'   => empty($account) ? $glInventoryAccount    : array_get($account, 'glInventoryAccount'),
'GL_CostOfSales_Acct' => empty($account) ? $glCostOfSalesAccount  : array_get($account, 'glCostOfSalesAccount'),
```

**Nivel 2 — Granularidad del agrupamiento.** `grouping_type`
(`'category'` \| `'subcategory'`) decide **qué tan fino** se imputa. El default
es `subcategories` si viene `null` o vacío.

**Nivel 3 — El ítem NO tiene cuenta propia.** En InvuPOS el ítem **no**
configura cuenta: la deriva de la global o de su categoría, y se **congela** en
`Products_Imp.GL_Sales_Acct` al sincronizar. `Custom_field1..5` quedan siempre
en `null`.

**Nivel 4 — Dos momentos de resolución (importante):**

| Nivel | Dónde | Fuente | Momento |
|---|---|---|---|
| Línea de venta (`Sales_Detail_Imp.GL_Sales_Acct`) | `SalesOrdersJob` | `accounts.categories[]` / `accounts.subcategories[]` | **Al importar** (congelada) |
| Cabecera de pago (`CustomerReceiptHeaderImp.CashAccountID`) | `SalesOrdersJob` | `accounts.details[]` (tipo de pago) | **Al importar** (congelada) |
| Asiento diario (`GJEDetailImp.GL_Account`) | `CreateSalesOrderSummaryJob` | Config fresca + `Category_ID` | **Al resumir** (re-resuelto) |

> **Consecuencia operativa:** si el operador cambia la cuenta de una categoría
> **después** de importar, las líneas ya importadas **no se actualizan**
> (hay que reimportar). El job de resumen sí lee la config fresca.

#### Aplicado a CloudBeds

La analogía es directa, porque CloudBeds tiene la misma estructura de
"tipos de transacción" que InvuPOS tiene "categorías":

| InvuPOS | CloudBeds | Equivalente |
|---|---|---|
| `grouping_type` (category/subcategory) | granularidad del `internalTransactionCode` | **Nivel 2** |
| `useCategoryToAssignAccount` (binario) | `use_transaction_type_account` (binario) | **Nivel 1** |
| `accounts.categories[]` (bucket) | `accounts.transaction_codes[]` (bucket) | **Nivel 1** |
| `accounts.glSalesAccount` (global) | `accounts.glSalesAccount` (global) | **Nivel 1** |
| `Category_ID` / `Sub_Category_ID` en la línea | `internalCode` en la línea | Origen |

**Elegido: los DOS modos, conmutables, como InvuPOS.**

| Configuración | Efecto | Coste |
|---|---|---|
| `use_transaction_type_account = 0` (**modo simple**) | **Una** cuenta de ingreso para todos los cargos (`internalCode 1000`) + cuentas globales fijas (IVA, AR) | 1 entrada en el mapeo |
| `use_transaction_type_account = 1` (**modo granular**) | **Una cuenta por `internalTransactionCode`** | N entradas (aquí 2: `1000`, `8000`) |
| `use_transaction_type_account = 2` (**modo por tipo de habitación**) | **Una cuenta por tipo de habitación**, con llave `roomTypeID` (de `getRoomTypes`) y match por `originId` | N entradas |

> **✅ Corrección (2026-10-28):** el modo 2 **deja de ser una extensión
> frágil**. Existe `GET /api/v1.3/getRoomTypes` que devuelve el catálogo
> estructurado de tipos de habitación (8 en la propiedad 256244), y el
> **`originId` de la transacción es el `roomTypeID`** (§3.9.4). **No hay que
> parsear el `description`.**
>
> Con esto, el modo 2 es una **réplica exacta** del patrón de InvuPOS: bucket
> `room_types[]` con `roomTypeID` como llave, match por `originId` — el mismo
> mecanismo que `Category_ID` → `codigo` de InvuPOS.

**Implementación recomendada (3 modos, el 3º ahora viable):**

````
import_cloudbeds_settings.accounts
  ├─ glSalesAccount              ← cuenta de ingreso ÚNICA (modo 0)
  ├─ itbmsAccount                ← cuenta de ITBMS (trazabilidad; el IVA lo
  │                                 calcula Zoho por tax_id)
  ├─ arAccount                   ← cuenta de cuentas por cobrar (P7)
  ├─ use_transaction_type_account  ← 0 = global, 1 = por transaction_code,
  │                                 2 = por room type
  ├─ transaction_codes[]           ← bucket: un ítem por internalTransactionCode
  │    ├─ itemCode                 ← '1000', '8000', ...
  │    ├─ cashAccountID            ← cuenta de Zoho (texto, como InvuPOS)
  │    └─ cashAccountCR            ← cuenta de crédito (opcional)
  └─ room_types[]                  ← bucket (modo 2): catálogo de getRoomTypes
       ├─ itemId                   ← roomTypeID ('493897' = Doble Confort Room)
       ├─ itemName                 ← roomTypeName (solo display)
       └─ cashAccountID            ← cuenta de Zoho
````

> **El `cashAccountID` se guarda en TEXTO**, igual que InvuPOS, y se resuelve
> a `account_id` en runtime con la cascada §4.1. **No** se guarda el
> `account_id` de Zoho en la config: si el hotel cambia de cuenta en Zoho, el
> mapeo sigue siendo válido.
>
> **Los ítems de Zoho** se siguen creando **por `internalTransactionCode`**
> (2 ítems: `1000`, `8000`), **no** por tipo de habitación: en Zoho el ingreso
> va por el `income_account_id` del ítem, y la línea lleva el
> `description` real ("Tarifa de la habitación - Elite Suite"). El tipo de
> habitación es un **dato descriptivo de la línea**, no un ítem.

### 4.2 Decisión B - Estado de export

`EzeeExport` es un único booleano. Si la misma organización exporta a **ambos**
destinos, el segundo no encontraría los asientos.

**Elegido: columnas de estado separadas**, aplicadas a las tablas dinámicas
multi-tenant vía el comando `db:add-column-to-organizations-table` (no migración
Laravel, porque `GJE_Header_Imp` **no existe en el esquema Laravel**).

| Tabla | Columna nueva | Tipo | Significado |
|---|---|---|---|
| `GJE_Header_Imp` | `ZohoExport` | bit default 0 | Exportado a Zoho Books |
| `GJE_Header_Imp` | `ZohoJournalId` | varchar(64) | `journal_id` devuelto por Zoho, para trazabilidad y reenvío |
| `GJE_Header_Imp` | `ZohoExportError` | TEXT | Último error, para depuración en el panel. **Verificado en las 7 BD con la tabla: `TEXT`** (el stub también lo declara así) |
| `Sales_Header_Imp` | `ZohoExport` | bit default 0 | *(solo en fase B)* |
| `Sales_Header_Imp` | `ZohoInvoiceId` | varchar(64) | *(solo en fase B)* |

`EzeeExport` se mantiene intacto para no romper el flujo de QuickBooks.

> La v1 proponía una "migración Laravel". **Incorrecto**: las tablas
> `GJE_Header_Imp` / `GJEDetail_Imp` / `Sales_Header_Imp` se crean por
> organización desde stubs SQL
> ([app/Models/stubs/GJE_Header_Imp.sql.stub`../../app/Models/stubs/GJE_Header_Imp.sql.stub`,
> y el mecanismo real de alteration es
> `db:add-column-to-organizations-table {table} {column} {type}`.

> **Nota operativa:** el stub `GJE_Header_Imp.sql.stub` también debe
> actualizarse, para que las **orgs nuevas** nazcan con las columnas.

### 4.3 Decisión C - Draft + publish

Zoho crea el journal en estado `draft`. Se publica en el mismo job con
`POST /journals/{journal_id}/status/publish`.

- Si el create es exitoso pero el publish falla → el journal queda `draft` en
  Zoho, se registra el error en `ZohoExportError` y el asiento **no** se marca
  como exportado (`ZohoExport` sigue en `false`).
- El reintento detecta el journal existente por `reference_number` y publica
  el ya creado en vez de duplicarlo.

> **Verificado:** el endpoint de publish existe y responde `201` con
> `{"code": 0, "message": "Journal has been published."}`.
> También existe **publish masivo**: `POST /journals/status/publish` con
> `journal_ids` (máx. 10). **Útil** si un lote tiene varios asientos.

### 4.4 Decisión D - Idempotencia

Zoho no tiene `Id`/`SyncToken` como QuickBooks. Se usa `reference_number`
(= `GJE_Header_Imp.Reference`) como clave natural:

1. `GET /journals?reference_number={ref}&organization_id={id}` antes de crear.
2. Si existe → se reutiliza el `journal_id`; no se duplica.
3. Si no existe → `POST /journals`.

**Caveat verificado (E3):** un `Reference` puede agrupar **varios asientos**
(`org=176`, `ref=PRUEBA-INNOVA-001` → 2 `TransactionID`).

**Elegido:** cuando un `Reference` tiene **más de un** asiento:

| Escenario | Comportamiento |
|---|---|
| 1 asiento por Reference (caso normal, verificado en org 80/131/195) | 1 journal por Reference, idempotencia simple |
| N>1 asientos por Reference | Se **agrupan en un solo journal** (varias `line_items`), que es lo contablemente correcto: es un asiento con N líneas de detalle |

> Esto **resuelve** el problema en lugar de esquivarlo: si el Reference agrupa
> N asientos, se emiten N `line_items` en un único journal, y la
> idempotencia por `reference_number` sigue siendo 1:1.
>
> **Consecuencia:** `ZohoJournalId` se guarda en **todos** los headers de ese
> Reference (son el mismo journal).

### 4.5 Decisión E - Configuración (REVISADA)

**UI de referencia:** `/admin/configurationinvuposorganization/create` y
`/update/{id}` → grupo **"Integracion contable"** (jobs habilitados) y el
panel `/settings/invupos` (flags de QB).

> **Hallazgo de diseño (importante):** el grupo *"Integracion contable"* de
> `Create.php` / `Update.php` es una lista de **jobs habilitables**
> (`jobs_enabled`), no de destinos. El destino real se decide con los flags
> `write_quickbooks_online` / `how_write_quickbooks_online`, que viven en
> **`app/Http/Livewire/Setting/Invupos.php`** (panel `/settings/invupos`),
> **no** en el CRUD de `configurationinvuposorganization`.
>
> La v1 proponía agregar los campos Zoho al CRUD `Create/Update` de
> `configurationinvuposorganization`, que es **otro formulario distinto**.
> Para mantener la simetría con QuickBooks, los flags Zoho van en
> **`Setting/Invupos.php` + `Setting/InvuposEnhanced.php`**, y el job
> habilitable va en el grupo *"Integracion contable"*.

| Campo | Ubicación | Valores | Default |
|---|---|---|---|
| `write_zoho_books` | `Setting/Invupos.php` (fila de la org elegida) | `1` / `0` | `0` |
| `how_write_zoho_books` | `Setting/Invupos.php` (fila de la org elegida) | `transactional` \| `generaljournal` | `generaljournal` |
| `upload_sales_general_diary_zoho` | `Create/Update.php` (`AVAILABLE_JOBS`) | bool en `jobs_enabled` | `true` |

> **La organización destino se elige en el mismo formulario:** el selector de
> organización del panel `/settings/invupos` (`onSelectOrganization()`) carga
> la fila de configuración de esa organización y sus flags. Al activar
> "Write in Zoho Books" se habilita **solo para esa organización**. Por eso
> `zoho_account_maps` lleva `organization_id` como parte de la clave: el
> mapeo de cuentas es **por organización** (§4.1).

**Estructura de la UI (radio + select), replicando QuickBooks:**

````
Write in Zoho Books:  [ Sí ]  [ No ]
  └─ (si Sí) How to write in Zoho Books:
       [ --SELECCIONAR-- ]
       [ General Journal ] → journals  (flujo A - InvuPOS)
````

> El flujo A (InvuPOS) solo actúa con `generaljournal`. El flujo B
> (CloudBeds) tiene su **propia configuración** (`import_cloudbeds_settings`,
> §4.8.2) y su propio select: `transactional` → `POST /invoices`. Se
> replican así los flags de QuickBooks, pero **no se mezclan en el mismo
> formulario**: son módulos distintos con orgs potencialmente distintas.

### 4.6 Decisión F - Motor de resumen y prefijos de `Reference` (REVISADA)

`Configurationinvuposorganization.summary_source` puede ser `docucenter` o
`invupos`, y cada uno genera un `Reference` distinto:

| Motor | Job que genera el GJE | Prefijo `Reference` |
|---|---|---|
| `docucenter` | `CreateSalesOrderSummaryJob` | `vta-` |
| `docucenter` | `CreateCreditNotesSummaryJob` | `cn-` |
| `invupos` | `CreateJournalEntrySummaryJob` | `je-` |

**Prefijos reales observados en toda la BD** (61 References):
`je` (6), `VENTA` (50), `CT` (2), `PRUEBA` (1), `vta` (1), `DOC` (1).

**Elegido:**

| Prefijo | ¿Job Zoho? | Razón |
|---|---|---|
| `vta-` | **Sí** | Motor `docucenter` (ventas) — es el flujo principal de resumen |
| `cn-` | **Sí** | Motor `docucenter` (notas de crédito) — mismo resumen, no se debe omitir |
| `je-` | **Sí** | Motor `invupos` (API Journal Entry) — la v1 lo excluyó; es un motor activo (configs 27, 36, 37, 44) |
| `VENTA-`, `CT-`, `DOC-`, `PRUEBA-` | **No** | Flujos secundarios (Aloha, consolidado, pruebas). Se documentan como extensión pendiente |

> **Corrección importante (E2):** el job de QB genera el `Reference` con
> `generateReference('vta', $org, $fecha)` usando `$org->name`, que **no
> existe** (la columna es `nombre`). Por eso los `Reference` reales son
> `vta--195-260731` / `je--80-260101`.
>
> **Consecuencia para Zoho:** el job de Zoho **NO puede regenerar** el
> `Reference` (produciría `vta-HARPOK-195-260731`, que no existe en la BD).
> Debe **consultar los headers por fecha** y agrupar por el `Reference`
> **leído de la BD**.
>
> **Bono:** esto de paso permite corregir el bug de `$org->name` en los jobs
> de resumen (D3), lo que haría los References futuros legibles. Se propone
> como fix independiente (F14-bis), **no** como requisito del flujo Zoho (que
> debe funcionar con los References históricos tal como están).

### 4.7 Decisión G - Cola (REVISADA)

La cola `zoho` ya existe y tiene worker dedicado
([docker/supervisor/laravel-worker.conf:306-327`../../docker/supervisor/laravel-worker.conf`:
`queue:work redis --queue=zoho --timeout=3600`.

**Elegido:** el job de Zoho se despacha a la cola **`zoho`**.

> **Corrección:** la v1 decía "el job se despacha ahí" pero el job de QB se
> encadena en `issue_mass_invoices` (`UpdateInvuPosModule.php:139`).
>
> **Problema:** si el job de Zoho va a la cola `zoho` pero está **encadenado**
> con `Bus::chain()` desde `UpdateInvuPosModule`, la cadena respeta la cola
> de cada job (Laravel propaga la cola al siguiente si no se indica otra).
> Es viable: `(new UploadSalesGeneralDiaryZohoJob(...))->onQueue('zoho')`
> dentro del chain.
>
> **PERO** hay un riesgo operativo: la cola `zoho` tiene **timeout 3600** y
> `--max-jobs=150`, mientras `issue_mass_invoices` tiene `--tries=2`.
> Si el job de Zoho falla y reintenta, **bloquea la cadena** de InvuPOS para
> esa org.
>
> **Elegido:** el job de Zoho va a la cola `zoho` (aislada), y en el chain se
> coloca **al final**, de modo que un fallo de Zoho no impida los jobs de
> QuickBooks. Además el propio job captura sus errores por asiento y
> **no lanza excepción** salvo fallo de token (§8), de modo que no rompe la
> cadena.

### 4.8 Decisión H - Organización destino configurable (REVISADA en v3)

**La organización a la que se envía NO es una variable global: se decide en la
configuración del módulo de origen**, igual que el destino QuickBooks.

#### 4.8.1 Flujo A — InvuPOS

**Verificado:** `Configurationinvuposorganization` es una fila por
`(organization_id, api_type)`. El panel `/settings/invupos` permite elegir la
organización (`Setting/Invupos.php::onSelectOrganization()`, L119-146) y
guarda/lee los flags de destino **de esa fila**:

````
Configurationinvuposorganization
  ├─ organization_id            ← la org de InvuPOS (invariante)
  ├─ api_type                   ← 'sale' | 'purchase'
  ├─ write_quickbooks_online    ← destino QB (existente)
  ├─ how_write_quickbooks_online
  ├─ write_zoho_books           ← NUEVO: destino Zoho
  └─ how_write_zoho_books       ← NUEVO: 'generaljournal'
````

#### 4.8.2 Flujo B — CloudBeds

**Verificado:** la `Connection` con `application='cloudbeds'` **ya tiene**
`organization_id` (`app/Models/Connection.php:77`, relación `organization()`).
Además guarda `settings['property_id']`, que es la propiedad de CloudBeds.

**No hay `Configurationinvuposorganization` en este flujo.** Se crea una
configuración propia, siguiendo el patrón de los otros módulos:

````
import_cloudbeds_settings
  ├─ organization_id            ← la org del hotel
  ├─ accounts                   ← serialized (patrón Magaya/InvuPOS)
  ├─ write_zoho_books           ← NUEVO: destino Zoho
  ├─ how_write_zoho_books       ← NUEVO: 'transactional'
  ├─ ar_account                 ← NUEVO: cuenta de AR en Zoho (P7)
  └─ write_quickbooks_online    ← (reservado; hoy NO aplica, ver D14)
````

> **El destino de un `Connection` CloudBeds es 1:1 con su `organization_id`.**
> No hay configuración multi-org que resolver, a diferencia de InvuPOS.

**Consecuencias del diseño (comunes a ambos flujos):**

| Aspecto | Decisión |
|---|---|
| Org destino | **Es la `organization_id` del propio módulo.** El job la toma de la fila de configuración (A) o de la `Connection` (B). No hay un campo separado ni un "org destino" global |
| Conexión Zoho | Se resuelve por `Connection::where('application','zoho-self-client')->where('organization_id', $organizationId)->first()` — **patrón canónico ya usado en 11 archivos** (`ProcessZohoPurchaseOrderJob.php:106`, `ProcessZohoChartOfAccountsJob.php:69`, `CreateSalesOrderApconectaJob.php:56`, etc.) |
| Token / `zoho_organization_id` | Salen de `connection.settings` (`access_token`, `zoho_organization_id`). El `organization_id` de Zoho es el de la **conexión Zoho**, distinto del `organization_id` de DocuCenter |
| Cardinalidad | Verificado: **1 conexión Zoho por organización**. No hay ambigüedad |
| Multi-destino | Una org puede tener **QB y Zoho activos a la vez**: son flags independientes y columnas de estado separadas (`EzeeExport` vs `ZohoExport`) |
| Habilitación | `write_zoho_books = 0` → el job se auto-aborta (fail-safe), igual que hace QB con `how_write_quickbooks_online` |
| **Cruce A/B** | **Si la misma org usa InvuPOS y CloudBeds**, los dos flujos no deben apuntar al mismo destino contable (§1.1). La tabla `zoho_account_maps` lo separa por `source_module` |

> **⚠️ No usar `organization->connection`.** La relación
> `Organization::connection()` (`app/Models/Organization.php:349-352`) es un
> `hasOne` **sin filtro de `application`**: si la org tuviera más de una
> conexión, devolvería una arbitraria. Para Zoho hay que filtrar
> explícitamente por `application = 'zoho-self-client'`.

> **Verificado (dato actual):** de las 30 configuraciones InvuPOS `api_type=sale`,
> **ninguna** tiene conexión Zoho (`tiene_zoho=NO` en las 30). Y de las 5
> conexiones Zoho, solo la org 104 tiene `settings.organization_id` poblado;
> 106, 121, 176 y 210 lo tienen en `NULL` (ese campo no lo usa el service,
> que lee `zoho_organization_id`).

---

## 5. Alcance de la implementación

### 5.1 Archivos nuevos

#### Núcleo compartido (ambos flujos)

| # | Archivo | Responsabilidad |
|---|---|---|
| 1 | `app/Models/ZohoAccountMap.php` | Modelo del mapeo local → Zoho (BD principal). Campos: `organization_id`, `source_module`, `source_key`, `zoho_account_id`, `zoho_account_name`, `zoho_account_code`, `source`. |
| 2 | `database/migrations/2026_XX_XX_XXXXXX_create_zoho_account_maps_table.php` | Tabla del mapeo, con **clave única `(organization_id, source_module, source_key)`** |
| 3 | `app/Services/Zoho/ZohoAccountResolver.php` | Resuelve `source_key` → `account_id` con la cascada (§4.1). Cachea el CoA de Zoho (`zoho_coa_cache`). |
| 4 | `app/Http/Livewire/Admin/Zoho/AccountMapManager.php` | Panel para administrar el mapeo de cuentas (filtro por módulo). |
| 5 | `app/Console/Commands/Zoho/ResolveZohoAccountCommand.php` | `zoho:resolve-account {key} {--organization_id=} {--module=invupos|cloudbeds}` para resolver y **persistir** un mapeo desde consola. |

#### Flujo A — InvuPOS → Diario general (GJE) → Zoho

| # | Archivo | Responsabilidad |
|---|---|---|
| 6 | `app/Services/Zoho/ZohoGjeJournalTransformer.php` | Transforma GJE header+details → payload Zoho. Resuelve `GL_Account` → `account_id`. Calcula débito/crédito. |
| 7 | `app/Services/Zoho/ZohoGjeJournalImporter.php` | Orquesta: cambiar BD, resolver cuentas, crear, publicar, marcar `ZohoExport`. |
| 8 | `app/Jobs/Invupos/UploadSalesGeneralDiaryZohoJob.php` | Espejo de `UploadSalesGeneralDiaryIntuitJob`. Lee GJE → Zoho → marca `ZohoExport`. |
| 9 | `app/Console/Commands/Integrations/UploadSalesGeneralDiaryZohoCommand.php` | Comando manual `word:upload-sales-general-diary-zoho`. |
| 10 | `tests/Unit/Services/ZohoGjeJournalTransformerTest.php` | Tests unitarios del transformer y la resolución de cuentas. |

#### Flujo B — CloudBeds → Factura → Zoho (nuevo en v3)

| # | Archivo | Responsabilidad |
|---|---|---|
| 11 | `app/Services/Cloudbeds/CloudbedsCatalogService.php` | **`getRoomTypes()`** (tipos de habitación), `getTaxesAndFees()`, la **Accounting API** (`custom-general-ledger-codes`, `custom-transaction-codes`, `internal-transaction-codes`) y **`POST /accounting/v1.0/transactions`**. Cachea en `connection.settings`. |
| 11b | `app/Services/Cloudbeds/CloudbedsLineClassifier.php` | Clasifica la linea por `internalTransactionCode` contra el catalogo: `income`, `tax` o `payment`. Normaliza los sufijos A/R/V. |
| 12 | `app/Models/CloudbedsItemMap.php` | Vínculo de ítems de CloudBeds ↔ ítems de Zoho (`item_id` de Zoho). BD principal. Distingue `transaction_code` de `room_type` (§17.0.5). |
| 12b | `app/Services/Zoho/ZohoCloudbedsItemService.php` | Resuelve o crea el ítem de Zoho con la cuenta de ingreso resuelta por la cascada §4.1. Implementa los 3 modos de granularidad de §4.1.1. |
| 13 | `app/Services/Zoho/ZohoCloudbedsInvoiceTransformer.php` | `Sales_Header_Imp`/`Sales_Detail_Imp` (`origin='cloudbeds'`) → payload `POST /invoices`. Resuelve ítem, cliente, impuesto y cuenta de ingreso. |
| 14 | `app/Services/Zoho/ZohoCloudbedsInvoiceImporter.php` | Orquesta: resolver/crear ítems y clientes, crear invoice + `customerpayments`, guardar `zoho_invoice_id`. |
| 15 | `app/Jobs/Cloudbeds/UploadSalesZohoJob.php` | Toma las facturas de CloudBeds ya importadas y las espeja en Zoho. |
| 16 | `app/Console/Commands/Cloudbeds/UploadSalesZohoCommand.php` | `cloudbeds:upload-sales-zoho`. |
| 17 | `tests/Unit/Services/ZohoCloudbedsInvoiceTransformerTest.php` | Tests del transformer de CloudBeds. |

#### Configuración de CloudBeds (nuevo en v3)

| # | Archivo | Responsabilidad |
|---|---|---|
| 18 | `app/Models/ImportConfigurationCloudbeds.php` | Configuración por organización (patrón `ImportConfigurationMagaya` / `ImportConfigurationInvupos`): `accounts` serializado con `glSalesAccount`, `itbmsAccount`, `arAccount`, `use_transaction_type_account` y los buckets `transaction_codes[]` y `room_types[]` (§4.1.1) + `write_zoho_books` / `how_write_zoho_books`. |
| 19 | `database/migrations/2026_XX_XX_XXXXXX_create_import_configuration_cloudbeds_table.php` | Tabla `import_cloudbeds_settings` (BD principal). |
| 20 | `app/Support/helper.php` | Helper `all_import_cloudbeds_configuration(int $organizationId)`. |
| 21 | `app/Http/Livewire/Setting/Cloudbeds.php` | Panel de configuración de CloudBeds: destino Zoho + **radio de granularidad de cuentas** (3 modos, §4.1.1) + tablas `transaction_codes[]` y `room_types[]` con el `cashAccountID` de cada una, **replicando la UI de InvuPOS** |

### 5.2 Archivos a modificar

#### Flujo A — InvuPOS

| # | Archivo | Cambio |
|---|---|---|
| 1 | `app/Services/ZohoSelfClientService.php` | `createJournal()`, `publishJournal()`, `publishJournalsBulk()`, `getJournalByReference()`, `getJournals()`, + cache `zoho_coa_cache`. |
| 2 | `app/Models/GJEHeaderImp.php` | Propiedades `ZohoExport`, `ZohoJournalId`, `ZohoExportError` + `fillable`. |
| 3 | `app/Models/stubs/GJE_Header_Imp.sql.stub` | Agregar las 3 columnas (para orgs nuevas). |
| 4 | `app/Models/Configurationinvuposorganization.php` | `write_zoho_books`, `how_write_zoho_books` + `fillable`. |
| 5 | `app/Http/Livewire/Setting/Invupos.php` | Campos `write_zoho_books` / `how_write_zoho_books`, validación, persistencia, `onSelectZohoBooks()`. |
| 6 | `app/Http/Livewire/Setting/Enhanced/InvuposEnhanced.php` | Los mismos campos (panel admin equivalente, L63-68 y L128-129). |
| 7 | `resources/views/livewire/setting/invupos.blade.php` | Radio + select de destino Zoho. |
| 8 | `resources/views/livewire/setting/enhanced/invupos.blade.php` *(o equivalente)* | Ídem. |
| 9 | `app/Http/Livewire/Admin/Configurationinvuposorganization/Create.php` | `AVAILABLE_JOBS`: añadir `upload_sales_general_diary_zoho`. |
| 10 | `app/Http/Livewire/Admin/Configurationinvuposorganization/Update.php` | Ídem + `mount()` (carga de `jobs_enabled`). |
| 11 | `resources/views/livewire/admin/configurationinvuposorganization/create.blade.php` | Grupo "Integracion contable" con la entrada nueva. |
| 12 | `resources/views/livewire/admin/configurationinvuposorganization/update.blade.php` | Ídem. |
| 13 | `app/Console/Commands/POS/UpdateInvuPosModule.php` | Encadenar el job de Zoho al final de la cadena. |
| 14 | `app/Http/Livewire/Admin/Reports/AccountingMappingManager.php` | Acción de reenvío a Zoho (además de QB). |
| 15 | `resources/views/livewire/admin/reports/accounting-mapping-manager.blade.php` | Botón y estado visual por destino. |
| 16 | `app/Http/Livewire/Admin/Processmanagement/Manage.php` | Entrada en el catálogo de comandos. |
| 17 | `app/Models/GJEDetailImp.php` | **Corregir bug latente**: `generalJournalEntry()` apunta a `User::class` en vez de `GJEHeaderImp::class`. |

#### Flujo B — CloudBeds (nuevo en v3)

| # | Archivo | Cambio |
|---|---|---|
| 18 | `app/Services/Cloudbeds/CloudbedsService.php` | Métodos **`getRoomTypes()`** (tipos de habitación, scope `read:room`) y `getTaxesAndFees()` (API v1.3) + `getCustomGeneralLedgerCodes()`, `getCustomTransactionCodes()`, `getInternalTransactionCodes()`, `listTransactions()` (Accounting API). |
| 19 | `app/Jobs/Cloudbeds/ImportInvoicesJob.php` | Escribir `GL_Sales_Acct` y `Category_ID` en `Sales_Detail_Imp` (hoy quedan `NULL`), y `origin`/`zoho_*` de estado. Clasificar la línea de IVA **por `internalCode`** en vez de por texto. |
| 20 | `app/Models/SalesHeaderImp.php` | Propiedades `ZohoExport`, `ZohoInvoiceId`, `ZohoExportError` + `fillable`. |
| 21 | `app/Models/stubs/Sales_Header_Imp.sql.stub` | Agregar las 3 columnas (para orgs nuevas). |
| 22 | `app/Models/ProductsExp.php` | `Custom_field3` = `zoho_item_id` (ya existe el campo; falta documentar su uso en este flujo). |
| 23 | `app/Http/Livewire/Admin/Connection/Create.php` / `Update.php` | Default de scope CloudBeds: `read:hotel read:reservation write:reservation read:item read:payment write:payment` (el valor actual de la UI es `read:hotel read:reservation`, **más restrictivo** que el real) |
| 24 | `resources/views/livewire/admin/connection/create.blade.php` | Texto de ayuda del scope actualizado con `read:item` y `read:payment` (hoy solo menciona `read:hotel read:reservation`, L287-299). |
| 25 | `app/Console/Kernel.php` | Schedule de `cloudbeds:upload-sales-zoho` (diario) + el `cloudbeds:download-invoices` que hoy **falta** (§13, D10). |

#### Transversal

| # | Archivo | Cambio |
|---|---|---|
| 26 | `app/Services/Zoho/ZohoChartOfAccountsImporter.php` | *(Deuda técnica, §12)* Guardar el `account_id` real en columna nueva. |
| 27 | `app/Services/Webhook/WebhookCapabilities.php` | *(Fase 2)* Operación `journalentries.create`. |


### 5.3 Flujo de datos del job

````
UploadSalesGeneralDiaryZohoJob::handle()
  │
  ├─ Guard: batch cancelado
  ├─ Guard: api_type === 'sale'
  ├─ Guard: create_summary === true
  ├─ Guard: how_write_zoho_books === 'generaljournal'
  ├─ Guard: write_zoho_books === true (flag de la config de la org)
  ├─ Guard: existe Connection application='zoho-self-client'
  │         para $configuration->organization_id
  ├─ Guard: settings.access_token presente
  │
  ├─ Cambiar a BD del tenant ($configuration->organization->database)
  ├─ Determinar la fecha base: $executionDate ?: ayer
  ├─ SELECT headers WHERE ZohoExport = false
  │     AND Date dentro del dia de $fechaBase
  │     AND Reference LIKE 'vta-%' OR 'cn-%' OR 'je-%'
  ├─ Agrupar por Reference (cada grupo = 1 journal)
  │    └─ Si un grupo tiene >1 TransactionID → un journal con N line_items
  │
  └─ Por cada grupo:
       ├─ Cargar details de todos los TransactionID del grupo
       ├─ Resolver GL_Account → account_id (cascada §4.1)
       │    └─ Si no resuelve: log ERROR + omitir la linea; si TODAS fallan,
       │       abortar el journal (fail-fast) y registrar ZohoExportError
       ├─ Construir payload Zoho (journal_date, reference_number, notes,
       │    journal_type=both, line_items[])
       ├─ GET /journals?reference_number=...  → si existe, reutilizar journal_id
       ├─ POST /journals  → obtener journal_id
       ├─ POST /journals/{id}/status/publish
       ├─ Marcar ZohoExport = true, ZohoJournalId = {id}
       │   (en TODOS los headers del grupo)
       └─ Limpiar ZohoExportError
````

### 5.4 Flujo de datos del job B (CloudBeds → Zoho)

````
UploadSalesZohoJob::handle()
  │
  ├─ Guard: batch cancelado
  ├─ Guard: existe Connection application='cloudbeds' para la org
  │         (organization_id de la propia Connection)
  ├─ Guard: existe Connection application='zoho-self-client' para la org
  ├─ Guard: settings.access_token (Zoho) presente
  ├─ Guard: write_zoho_books === true (config de la org)
  │
  ├─ Cambiar a BD del tenant ($org->database)
  ├─ SELECT headers WHERE origin = 'cloudbeds'
  │     AND ZohoExport = false
  │     AND Date dentro del día de $fechaBase
  │
  └─ Por cada factura:
       ├─ Cargar details (Sales_Detail_Imp)
       ├─ Para cada línea:
       │    ├─ Clasificar la línea por internalCode
       │    │    (internal-transaction-codes → TAX / FEE / ITEM_SERVICE / PAYMENT)
       │    ├─ Resolver el ÍTEM de Zoho:
       │    │    ├─ CloudbedsItemMap (cacheado) → zoho_item_id
       │    │    ├─ Products_Exp.Custom_field3 → zoho_item_id
       │    │    ├─ searchItemBySku(sku de CloudBeds) → zoho_item_id
       │    │    └─ (si no existe) createItem() → zoho_item_id
       │    │         └─ El income_account_id del ítem se deriva del
       │    │            GL code de la categoría (§3.7)
       │    ├─ Resolver el CLIENTE:
       │    │    ├─ Customers_Exp.Custom_field2 (zoho contact_id)
       │    │    ├─ searchCustomerByName()
       │    │    └─ createCustomer()
       │    ├─ Resolver el IMPUESTO por porcentaje (getTaxes())
       │    └─ Resolver la CUENTA DE INGRESO del ítem (fallback explícito):
       │         └─ cascada §4.1 con source_module='cloudbeds'
       │
       ├─ Construir payload Zoho (invoice_number, customer_id, date,
       │    line_items[], tax_id)
       ├─ GET /invoices?invoice_number=... → si existe, reutilizar
       ├─ POST /invoices → obtener invoice_id
       ├─ (opcional) POST /customerpayments por los pagos de la factura
       ├─ Marcar ZohoExport = true, ZohoInvoiceId = {id}
       └─ Limpiar ZohoExportError
````

> **Nota sobre `Sales_Detail_Imp.GL_Sales_Acct`:** hoy CloudBeds deja esa
> columna en `NULL`. El job B la usa como **cuenta de ingreso explícita** de la
> línea, resuelta desde el GL code de la categoría de CloudBeds. Si viene
> `NULL`, el ingreso se toma del `income_account_id` del ítem de Zoho (que es
> lo natural en Zoho) y **no** se requiere cuenta adicional.

---

## 6. Contrato del payload Zoho

### 6.1 Creación

````json
POST https://www.zohoapis.com/books/v3/journals?organization_id=939361259
Authorization: Zoho-oauthtoken {token}
X-com-zoho-books-organizationid: {zoho_organization_id}
Content-Type: application/json

{
  "journal_date": "2026-10-19",
  "reference_number": "je--80-260819",
  "notes": "Asiento 20 - je--80-260819",
  "journal_type": "both",
  "line_items": [
    {
      "account_id": "1270692000000101359",
      "description": "dr-payment-Efectivo",
      "amount": 81.28,
      "debit_or_credit": "debit"
    },
    {
      "account_id": "1270692000000109972",
      "description": "cr-subcategory-BEERS",
      "amount": 6.00,
      "debit_or_credit": "credit"
    }
  ]
}
````

> `organization_id` va en query string. `X-com-zoho-books-organizationid` lo
> agrega automáticamente `ZohoSelfClientService::apiRequest()` (L332-335) si
> `settings['zoho_organization_id']` existe.

### 6.2 Publicación

````
POST https://www.zohoapis.com/books/v3/journals/{journal_id}/status/publish?organization_id=X
→ 201 {"code": 0, "message": "Journal has been published."}
````

**Publicación masiva** (útil si hay varios journals pendientes):

````
POST https://www.zohoapis.com/books/v3/journals/status/publish?organization_id=X&journal_ids=id1,id2
→ máx. 10 por llamada
````

### 6.3 Búsqueda para idempotencia

````
GET https://www.zohoapis.com/books/v3/journals?reference_number={ref}&organization_id=X&per_page=5
→ {"journals": [...], "page_context": {"search_criteria": [{"column_name": "reference_number", "comparator": "equal"}]}}
````

### 6.4 Mapeo de campos GJE → Zoho

| Origen (GJE) | Destino (Zoho) | Transformación |
|---|---|---|
| `GJE_Header_Imp.Date` | `journal_date` | `Y-m-d` (día contable) |
| `GJE_Header_Imp.Reference` | `reference_number` | **directo, leído de la BD** (no regenerado) |
| `GJE_Header_Imp.TransactionID` | `notes` | `"Asiento {id} - {Reference}"` |
| - | `journal_type` | constante `both` |
| `GJE_Detail_Imp.GL_Account` | `line_items[].account_id` | **resolución en cascada** (§4.1) |
| `GJE_Detail_Imp.Description` | `line_items[].description` | directo |
| `GJE_Detail_Imp.Amount` (signo) | `line_items[].debit_or_credit` | `> 0` → `debit`, `< 0` → `credit` |
| `abs(GJE_Detail_Imp.Amount)` | `line_items[].amount` | `abs()`, 2 decimales |

> **Sobre el signo:** verificado en org 80, los asientos balancean
> (`dr = cr = 1446.71` en `je--80-260810`). El signo de `Amount` es la única
> fuente de débito/crédito. **Un `Amount` en 0** produce una línea de importe
> 0: hay que decidir si se incluye. *Elegido:* se **incluye** (Zoho la acepta;
> hay asientos reales con `Amount = 0.0000`, p. ej. `3-propina-Transferencia`).

---

## 7. Requisitos previos (operativos)

| # | Requisito | Estado real |
|---|---|---|
| R1 | Scope OAuth con `ZohoBooks.accountants.CREATE` y `.READ` | **✅ RESUELTO (verificado 2026-10-28, §17.1).** El refresh del token de la conexión Zoho 62 devuelve `scope: ZohoBooks.fullaccess.all`, que es **super-scope** e incluye `ZohoBooks.accountants.CREATE`/`.READ`. **No hace falta re-autorizar.** El `access_token` almacenado está vencido (401) pero el refresh funciona y `ZohoSelfClientService::getValidAccessToken()` ya lo resuelve |
| R2 | `zoho_organization_id` configurado en la Connection | 4 de 5 lo tienen (`881365662`, `894083358`, `923476233`, `939361259`). **Org 106 no lo tiene.** Verificado en la conexión 62 (org 210): `939361259` = "Honey Badger Leadgen Corp", **el mismo negocio que la conexión CloudBeds (org 208)** |
| R3 | Token válido | `ZohoSelfClientService::getValidAccessToken()` ya refresca (TTL con margen de 5 min) |
| R4 | Las cuentas configuradas en el panel InvuPOS deben existir en Zoho | Validación en el job con error explícito + tabla de mapeo administrable **por organización** |
| R5 | Plan de cuentas de Zoho accesible | Se consulta en runtime y se cachea (no requiere import previo a `Chart_Exp`) |
| R6 | **La organización destino debe tener conexión `zoho-self-client`** | **✅ CUMPLIDO para el flujo B (verificado §17.7).** La conexión Zoho (62) se movió a la **org 208**, que es la misma que tiene la conexión CloudBeds y la BD `db_15571993122022_51`. **Para el flujo A** (verificado 2026-10-30, §17.0.29): de las 32 configs InvuPOS `api_type='sale'`, **ninguna** tiene conexión Zoho. La validación se hizo creando una config temporal en la org 208 (§17.0.30) |
| R7 | **La org destino debe tener `Chart_Exp` con los `GL_Account`** | Solo 176/210 la tienen y **la 210 no** (§3.6). **Por eso el mapeo debe ser administrable, no automático** |
| R8 | **Scope de CloudBeds con `read:payment`** | **✅ CUMPLIDO (verificado 2026-10-28 14:45, §3.9).** La conexión 61 fue re-autorizada. `scp` real: `read:payment, offline_access, read:item, read:hotel, write:reservation, read:reservation`. **La Accounting API responde 200** en los 4 endpoints. Falta `write:payment` (solo para el `initialize`, R10) |
| R9 | **La propiedad CloudBeds debe tener configurados los custom GL codes** | **⚠️ BLOQUEANTE (verificado §3.9.1).** Solo hay **3 GL codes** y **ninguno de ingreso** (`AR`, y dos vacíos). Los 21 transaction codes tienen `code: null`. **El hotel NO tiene la contabilidad configurada en CloudBeds.** **Alternativa (recomendada):** el mapeo se captura en `zoho_account_maps` desde DocuCenter, sin depender de CloudBeds |
| R10 | **Inicializar los custom transaction codes** | **YA HECHO (implícitamente).** Los 21 transaction codes existen. El `initialize` (que exige `write:payment`) solo hace falta si se van a **modificar** los códigos. **No se van a modificar** — la contabilidad se define en Zoho |
| R11 | **Unidades monetarias de la Accounting API** | **❌ CORRECCIÓN (verificado §3.9.3).** La doc dice "unidad mínima", pero en esta propiedad **los importes YA vienen en unidades monetarias**: `amount: 63` con `currencyScale: 2` = 63 USD. **NO dividir por 10^currencyScale** (daria 0.63, error de 100x). `currencyScale` es metadato, no divisor |

---

## 8. Manejo de errores

| Escenario | Comportamiento |
|---|---|
| Token inválido / expirado | `getValidAccessToken()` refresca; si falla, se aborta el job con excepción (reintento de cola) |
| Scope insuficiente (403) | Log `ERROR` con el body completo; se aborta (no es recuperable por reintento) |
| Cuenta no resuelve a `account_id` | Log `ERROR` con el `source_key` y los candidatos; se **omite esa línea**; si **todas** las líneas del journal fallan → el journal **no** se crea, se registra `ZohoExportError`, el asiento **no** se marca exportado |
| Journal ya existe (mismo `reference_number`) | Se reutiliza el `journal_id`; no se duplica |
| Create exitoso, publish fallido | Journal queda `draft` en Zoho; se registra en `ZohoExportError`; `ZohoExport` queda `false`; el reintento publica el existente |
| Respuesta 4xx de Zoho | Se registra el body completo; no se marca exportado |
| Error transitorio de red | `retry(10, ..., 2000)` como en el job de QuickBooks |
| **Ítem de Zoho no resoluble** (CloudBeds) | Log `ERROR` con `sku`/`itemCode`; se **omite la línea**. Si todas las líneas fallan → la factura **no** se crea |
| **Cliente de Zoho no resoluble** (CloudBeds) | Log `ERROR`; la factura **no** se crea. Nótese que los huéspedes de hotel son `PERSON` sin RUC → se usan como `CONSUMIDOR FINAL` |
| **Propiedad CloudBeds sin GL codes** (R9) | Log `WARNING` con la lista de `internalCode` sin mapear; las líneas se omiten y la factura no se envía |
| **Scope CloudBeds insuficiente** (R8) | `assertScope()` lanza con mensaje explícito que dice que hay que **re-autorizar** (no reintentar) |

> **Aislamiento de la cadena:** el job **no lanza excepción** por fallos de
> negocio (cuenta no resuelta, publish fallido). Solo lanza por fallo de
> token/scope. Así un problema de Zoho **no rompe** la cadena de InvuPOS de
> QuickBooks (§4.7).

---

## 9. Alcance de "subir ventas a Zoho" (ahora Flujo B: CloudBeds)

> **En la v3 este alcance deja de ser una "fase 2" hipotética:** pasa a ser el
> **Flujo B** del plan, alimentado por **CloudBeds** (no por InvuPOS), porque
> es el módulo que hoy **no envía nada a ningún sistema externo** y el que
> tiene el respaldo nativo de la *Accounting API* (§3.7).

**Diferencia estructural con el diario general:**

| | Diario general (A — InvuPOS) | Ventas (B — CloudBeds) |
|---|---|---|
| Tabla origen | `GJE_Header_Imp` + `GJE_Detail_Imp` | `Sales_Header_Imp` + `Sales_Detail_Imp` + `CustomerReceiptHeaderImp` |
| Filtro de origen | `Reference LIKE 'vta-%'/'cn-%'/'je-%'` | `origin = 'cloudbeds'` **y `EzeeIssued = 1`** |
| Destino Zoho | `POST /journals` | `POST /invoices` + `POST /customerpayments` |
| Cuenta | `GL_Account` (conta) | `GL_Sales_Acct` / `income_account_id` del ítem (ingreso) — **más una cuenta de AR** |
| Origen de la cuenta | Texto local del operador | **GL code nativo de CloudBeds** (§3.7) |
| Cliente | no aplica | `CustomerName` → resolver/crear `contact` en Zoho |
| Items | no aplica | `Item_id` (internalCode) / `sku` → resolver/crear `item` en Zoho |
| Impuestos | no aplica | `Itbms` → `tax_id` (usar `getTaxes()`, ya cacheado) |
| Idempotencia | `reference_number` | `invoice_number` = `Sales_Header_Imp.InvoiceNumber` (`CB-{n}`) |
| Piezas Zoho existentes | — | `ZohoInvoiceImporter::resolveCustomer()` / `resolveItems()` (**ya existen y son reutilizables**) |

**Piezas del flujo B:**

| # | Archivo | Responsabilidad |
|---|---|---|
| 1 | `app/Services/Zoho/ZohoCloudbedsInvoiceTransformer.php` | `Sales_Header_Imp` → payload `POST /invoices`. Reusa `ZohoInvoiceTransformer` como base. |
| 2 | `app/Services/Zoho/ZohoCloudbedsInvoiceImporter.php` | Resuelve cliente/item (vía `ZohoCustomFieldsHelper` y los patrones de `ZohoInvoiceImporter`), crea invoice + pagos, guarda `ZohoInvoiceId`. |
| 3 | `app/Jobs/Cloudbeds/UploadSalesZohoJob.php` | Espejo de `UploadSalesGeneralDiaryIntuitJob`, pero para `origin='cloudbeds'`. |
| 4 | `app/Console/Commands/Cloudbeds/UploadSalesZohoCommand.php` | `cloudbeds:upload-sales-zoho`. |
| 5 | `app/Services/Cloudbeds/CloudbedsCatalogService.php` | GL codes, transaction codes, internal codes y `getTaxesAndFees` (§3.7). Los ítems se **crean por `internalCode`**, no se cargan (§3.7.4). |

**Riesgos propios del flujo B:**

| Riesgo | Mitigación |
|---|---|
| **Doble contabilización del ingreso** (invoice + journal con la misma cuenta) | El cruce de destinos de §1.1: CloudBeds envía **solo** invoices. Si una org activa ambos, el panel lo advierte explícitamente |
| **Doble factura fiscal**: CloudBeds ya emite FE en Panamá | La factura de Zoho es un **espejo contable**, no una factura fiscal. El `InvoiceNumber` local ya es `CB-{n}` y conserva el `fiscal_document_number` / CUFE en `Sales_Header_Imp` |
| Resolución de cliente | Huéspedes de hotel son `PERSON` **sin RUC** → `CONSUMIDOR FINAL` (ya implementado en `ImportInvoicesJob`). El `CustomerID` es el `recipient.id` de CloudBeds o un hash determinista del nombre |
| Resolución de item | Patrón de `ZohoInvoiceImporter::resolveItems()`: `Products_Exp.Custom_field3` → `searchItemBySku()` → `createItem()`. Se cachea en `CloudbedsItemMap` |
| Impuestos ITBMS mal mapeados | Usar `getTaxes()` (cache 7 días) y match por `tax_percentage`; **`ZohoInvoiceTransformer::resolveItbmsTaxId()` hoy devuelve siempre `null`** (bug) — usar la variante de `ZohoFeBillTransformer`, que sí consulta `getTaxes()` |
| **`currency_id` inválido** | `ZohoInvoiceTransformer` usa `config('zoho.currency_id', 'USD')` y **`config/zoho.php` NO EXISTE**. En Zoho `currency_id` es un **ID numérico**, no `'USD'`. Hay que resolverlo desde `getCurrencies()` |
| **Custom fields de CUFE** | `ZohoInvoiceTransformer` usa `config('zoho.custom_fields.cufe')`, que está vacío por la misma razón. Usar la resolución por `api_name` de `ZohoFeBillTransformer` |

---

## 10. Pruebas

| Tipo | Cobertura |
|---|---|
| Unitario | Transformer A: signo débito/crédito, `abs()`, redondeo, `journal_type`, `reference_number` leído de la BD |
| Unitario | Resolución de cuentas: match por `zoho_account_maps`, fallback por `code` exacto, fallback por `name` exacto, sin match → fail-fast |
| Unitario | **Aislamiento por `source_module`**: un `source_key` resuelto para `invupos` **no** se aplica a `cloudbeds` |
| Unitario | Agrupación por `Reference`: N asientos → 1 journal con N `line_items` |
| Unitario | Idempotencia: journal existente se reutiliza |
| Unitario | Transformer B (CloudBeds): línea de IVA acumulada, `tax_id` por porcentaje, `customer_id`, `item_id` |
| Unitario | Clasificación de línea por `internalCode` (TAX vs ITEM_SERVICE vs PAYMENT) en vez de por texto de `description` |
| Feature | Job A completo con `Http::fake()`: verifica `POST /journals` y `POST /journals/{id}/status/publish` |
| Feature | El asiento NO se marca exportado si falla el publish |
| Feature | El asiento NO se marca exportado si no resuelve ninguna cuenta |
| Feature | Job B completo con `Http::fake()`: verifica `POST /invoices` y la persistencia de `zoho_invoice_id` |
| Feature | La factura de CloudBeds NO se marca exportada si no resuelve el ítem |
| Feature | El job de CloudBeds **ignora** facturas con `origin != 'cloudbeds'` |

---

## 11. Documentación a actualizar

| Archivo | Contenido |
|---|---|
| `docs/technical/modules/zoho.md` *(no existe — crearlo)* | Guía completa de la integración Zoho + Journal Entries |
| `docs/technical/modules/cloudbeds.md` *(no existe — crearlo)* | Guía de CloudBeds: catálogo de ítems, Accounting API, GL codes |
| `docs/technical/integracion-cloudbeds.md` *(existe)* | Añadir la sección de la Accounting API y el destino Zoho |
| `docs/technical/cloudbeds-bajada-facturas.md` *(existe)* | Actualizar con el destino Zoho y la clasificación por `internalCode` |
| `docs/technical/03-servicios-integraciones.md` | Mencionar los nuevos servicios Zoho y `CloudbedsCatalogService` |
| `docs/technical/04-jobs-colas.md` | Mencionar los 2 jobs nuevos y las colas `zoho` / `cloudbeds` |
| `docs/technical/07-comandos-consola.md` | Mencionar los 2 comandos nuevos |
| `docs/technical/00-indice-general.md` | Actualizar la entrada del plan a **v3** |
| `docs/technical/envio-gje-zoho-books-oauth.md` | Marcar como **superseded** por este documento |

---

## 12. Deuda técnica registrada (fuera de alcance)

| # | Deuda | Detalle |
|---|---|---|
| D1 | `Chart_Exp` mezcla dos formatos | **RESUELTA en F19 (2026-10-29).** Columnas nuevas `zoho_account_id` + `zoho_account_code`; el importer prioriza el ID real de Zoho. Ver §17.0.26 |
| D2 | `Chart_Exp` ausente en las orgs con Zoho | 121 y 210 no la tienen. El plan de cuentas local no está importado |
| D3 | `$org->name` no existe | **RESUELTA en F19 (2026-10-29).** La columna es `nombre`. Se corrigieron los 4 `generateReference()` **y los 46 usos restantes** en 30 archivos (`$organization->name`, `$orgActive->name`, ...), que incluian el `companyName` de la emision fiscal de Alanube. Ver §17.0.22 y §17.0.28 |
| D4 | Prefijos de Reference no cubiertos | `VENTA-` (50, Aloha), `CT-` (2), `DOC-` (1) no llegan a Zoho |
| D5 | `GJEDetailImp::generalJournalEntry()` mal definida | Apunta a `User::class` (`app/Models/GJEDetailImp.php:91-94`) |
| D6 | `AccountingMappingManager::resendEntries()` busca config sin filtrar `api_type` | Puede tomar la config de `api_type = 'purchase'` (`AccountingMappingManager.php:315`) |
| D7 | `UploadSalesGeneralDiaryIntuitCommand` despacha a la cola `default` | El chain usa `issue_mass_invoices` (`UpdateInvuPosModule.php:139`). El comando manual no especifica `onQueue()` |
| D8 | Reenvío de QB no valida `how_write_quickbooks_online` | `resendEntries()` despacha igual y el job se auto-aborta en la guarda, dando un falso positivo de "reenviado" |
| D9 | `write_quickbooks_online` no se usa en ningún job | El booleano es puramente cosmético; solo `how_write_quickbooks_online` decide. **El mismo patrón se replicaría para Zoho** → evitarlo en F7 |
| **D10** | ~~**`cloudbeds:download-invoices` no está en el scheduler**~~ | **YA RESUELTO (verificado 2026-10-29).** El comando **ya estaba agendado** en `app/Console/Kernel.php`: `dailyAt('03:30')` con `withoutOverlapping()`. F17 solo agrego el envio a Zoho, agendado a las **04:30** (despues de la importacion) |
| **D11** | **`TaxID` de CloudBeds se calcula y se descarta** | `ImportInvoicesJob` lee `ImportConfigurationMagaya::getAccountInfo('TaxID', ...)` (L308) pero escribe `'TaxID' => null` en el payload del header. Bug latente |
| **D12** | **`config/zoho.php` no existe** | **RESUELTA en F19 (2026-10-29).** El archivo se creo y `resolveCurrencyId()` ahora resuelve el **ID numerico** contra `GET /settings/currencies`. Ver §17.0.23 |
| **D13** | **`ZohoInvoiceTransformer::resolveItbmsTaxId()` devuelve siempre `null`** | **RESUELTA en F19 (2026-10-29).** Se resuelve por el **porcentaje real** de la linea (`dTasaITBMS` es un CODIGO, no un porcentaje). Ver §17.0.24 |
| **D14** | **`origin='cloudbeds'` no está en `allowedOriginsForQB`** | `UpdateIntuitOrdersJob.php:61-71`. Las facturas de CloudBeds **nunca** se envían a QuickBooks. Si se quiere QB + Zoho simultáneos, hay que añadirlo **a propósito** |
| **D15** | **CloudBeds no tiene modelo propio** | Todo se guarda en tablas genéricas (`Sales_*`, `Customers_Imp`). No hay `CloudbedsItem` ni catálogo propio: `Sales_Detail_Imp.Item_id` guarda el `internalCode` crudo, sin catálogo detrás |
| **D16** | ~~**Detección de línea de IVA por texto**~~ | **RESUELTA en F15 (2026-10-29).** La detección pasa a ser por el **grupo** del `internalTransactionCode` en el catálogo `internal-transaction-codes` (`TAX` = impuesto). Es determinista y no depende del idioma del hotel. Implementado en `CloudbedsLineClassifier` |
| **D17** | **138 detalles huérfanos en `Sales_Detail_Imp`** (org 208) | Sus `Sales_Header_Imp` ya no existen (el header se re-creó con otro `ID` en importaciones anteriores). El job ya los limpia al reprocesar la factura (el `delete` borra por `InvoiceNumber`), pero los que quedan son de facturas cuyo header ya no se volverá a reprocesar. **No afectan al flujo B** (lee detalles por `InvoiceNumber` + cabecera) pero contaminan reportes que agregan `Sales_Detail_Imp` sin join |

---

## 13. Plan de ejecución (orden sugerido)

El plan se ejecuta en **dos carriles** que comparten el núcleo (F1-F3, F10) y
divergen en los jobs. El orden dentro de cada carril importa; entre carriles,
son independientes.

| Fase | Contenido | Entregable |
|---|---|---|
| **F1** | Modelo `ZohoAccountMap` + migración (clave `(organization_id, source_module, source_key)`) + corrección del bug `GJEDetailImp` | Esquema listo |
| **F2** | `ZohoSelfClientService`: `createJournal()`, `publishJournal()`, `publishJournalsBulk()`, `getJournalByReference()`, `getJournals()`, cache `zoho_coa_cache` | Cliente API |
| **F3** | `ZohoAccountResolver` (cascada §4.1, **con `source_module`**) + tests | Resolución de cuentas testeada |
| **F4** | `ZohoGjeJournalTransformer` (GJE → payload Zoho) + tests | Transformer A testeado |
| **F5** | `ZohoGjeJournalImporter` (orquestación, agrupación por Reference, fail-fast) | Servicio A |
| **F6** | Columnas `ZohoExport`/`ZohoJournalId`/`ZohoExportError` en `GJE_Header_Imp` (stub + `db:add-column-to-organizations-table` en cada org) | Esquema multi-tenant listo |
| **F7** | Configuración InvuPOS: `Configurationinvuposorganization` (`write_zoho_books`, `how_write_zoho_books`) + `Setting/Invupos.php` + `Setting/InvuposEnhanced.php` + blades. **La org destino se decide en la fila de config de cada organización** (§4.8) | Configuración A |
| **F8** | `AVAILABLE_JOBS` en `Create/Update.php` + blades del CRUD | Jobs habilitables |
| **F9** | `UploadSalesGeneralDiaryZohoJob` + comando manual + encadenado en `UpdateInvuPosModule` + reenvío manual en `AccountingMappingManager` | Job A + disparo |
| **F10** | Panel `ZohoAccountMapManager` (filtro por módulo) + comando `zoho:resolve-account` | Administración del mapeo |
| **F11** | ~~Tests de integración de ambos flujos~~ — **Completada (36 tests unitarios)**; **la validación en un tenant real se hizo el 2026-10-30** (§17.0.30): journal creado en Zoho, idempotencia y fail-fast verificados. P19 cerrada | Validación |
| **F12** | ~~Documentación técnica (§11)~~ — **Completada**: `docs/technical/modulo-zoho-books.md` + índices | Docs |
| **F13** | **CloudBeds: `CloudbedsCatalogService`** — `getRoomTypes` (**catálogo de tipos de habitación**, §3.9.4), `getTaxesAndFees`, GL codes, transaction codes, internal codes y **`POST /accounting/v1.0/transactions`**. Cache en `connection.settings` | Catálogo CloudBeds |
| **F14** | ~~**CloudBeds: ítems y granularidad**~~ — **Completada (2026-10-29)**: `CloudbedsItemMap` + `ZohoCloudbedsItemService` + los 3 modos de §4.1.1. **11 tests**. Ver §17.0.5-17.0.6 (el modo 2 necesita ítems por tipo de habitación, no por código) | ítems creados |
| **F15** | ~~**CloudBeds: `ImportInvoicesJob`**~~ — **Completada (2026-10-29)**: clasificacion por `internalTransactionCode` (se elimino el fallback por texto, D16), escritura de `GL_Sales_Acct`/`Category_ID`/`Item_Code`, y columnas `ZohoExport`/`ZohoInvoiceId`/`ZohoExportError` en `Sales_Header_Imp`. **14 tests**. Ver §17.0.7-17.0.10 | Datos listos |
| **F16** | ~~**CloudBeds: `ZohoCloudbedsInvoiceTransformer` + `ZohoCloudbedsInvoiceImporter`**~~ — **Completada (2026-10-29)**: transformer + importer + **25 tests**. Factura enviada a Zoho en vivo (USD, total 83.31, idempotencia verificada). Ver §17.0.11-17.0.16 | Transformer B testeado |
| **F17** | ~~**CloudBeds: `UploadSalesZohoJob` + comando + schedule**~~ — **Completada (2026-10-29)**: `UploadSalesZohoJob` (cola `cloudbeds`), comando `cloudbeds:upload-sales-zoho` y schedule diario a las 04:30. **6 tests**. Ver §17.0.17-17.0.19 | Job B + disparo |
| **F18** | ~~**Configuración CloudBeds:** `ImportConfigurationCloudbeds` + migración + helper + `Setting/Cloudbeds.php`~~ — **Completada (2026-10-29)**: modelo + tabla `import_cloudbeds_settings` + helper + panel Livewire con radio de granularidad y los 2 buckets. **18 tests**. Ver §17.0.20-17.0.21 | Configuración B |
| **F19** | ~~**Fix opcional de D1/D3, webhook `journalentries.create`, D12/D13**~~ — **Completada (2026-10-29)**: D3 (`$org->nombre`), D12 (`config/zoho.php` + `currency_id` real), D13 (`tax_id` por porcentaje real), D1 (columna `zoho_account_id`) y la capacidad `journalentries.create`. **41 tests**. Ver §17.0.22-17.0.27 | Mejoras |

> **F6 antes de F9:** el job marca `ZohoExport`, que no existe hasta que las
> columnas están. Ejecutar F6 antes de probar F9.
>
> **F1-F3 antes que todos:** los dos carriles dependen del resolver.
>
> **F15 antes de F16:** el transformer B necesita `GL_Sales_Acct` y
> `Category_ID` poblados, y los scopes ampliados.
>
> **F13 antes de F14/F16:** sin el catálogo no hay ítems ni GL codes.

---

## 14. Riesgos

### 14.1 Comunes a ambos flujos

| Riesgo | Mitigación |
|---|---|
| El `GL_Account` local no tiene equivalente en Zoho | Tabla de mapeo administrable + fail-fast con error claro |
| Formatos de código incompatibles (local plano vs Zoho jerárquico) | **Verificado (§3.3)**: nunca usar match por prefijo. Solo exacto o mapeo explícito |
| El `Reference` no se puede regenerar | **Verificado (E2)**: el job **lee** el `Reference` de la BD, no lo recalcula |
| Varios asientos por `Reference` | **Verificado (E3)**: se agrupan en un solo journal (§4.4) |
| Scope OAuth insuficiente | Verificar en la org destino **antes** de implementar (E7) |
| La org destino no tiene conexión Zoho ni `Chart_Exp` | **Verificado (E1, §3.6)**: es un requisito operativo, no de código. La org se habilita una por una desde su config de InvuPOS (§4.8) |
| Duplicación de journals en reintentos | Idempotencia por `reference_number` (verificada en la API real) |
| Colisión con el flujo de QuickBooks | Columnas de estado separadas (`EzeeExport` vs `ZohoExport`) + job en cola `zoho` aislada |
| Un fallo de Zoho rompe la cadena de InvuPOS | El job no lanza por fallos de negocio; va al final de la cadena y en cola separada |
| Rate limits de Zoho | Un journal por llamada; cache de 7 días del CoA; publish masivo (máx. 10) |
| **Colisión de cuentas entre módulos** | `source_module` es parte de la clave de `zoho_account_maps` (§4.1) |
| **El CoA de Zoho cambia y el cache queda obsoleto** | TTL de 7 días + `forceRefresh`; la cascada reintenta en cada ejecución tras expirar |

### 14.2 Riesgos del flujo B (CloudBeds)

| Riesgo | Mitigación |
|---|---|
| **Scope de CloudBeds insuficiente** (R8) | **Solo falta `read:payment`** (verificado). Re-autorizar la conexión con `read:payment` + `read:item`. El refresh no amplia scopes: hay que rehacer el consentimiento |
| **La propiedad no tiene custom GL codes** (R9) | Log `WARNING` con los `internalCode` sin mapear; las líneas se omiten. Alternativa: captura manual en `zoho_account_maps` |
| **Custom transaction codes no inicializados** (R10) | Llamar `initialize` una vez por propiedad antes de la primera lectura; si falla, se degrada a solo GL codes |
| **Unidades monetarias mezcladas** (R11) | La Accounting API devuelve centavos; la Fiscal Documents API devuelve decimales. Se convierte explícitamente usando `currencyScale` |
| **Doble contabilización del ingreso** (invoice + journal) | Cruce de destinos de §1.1: CloudBeds envía **solo** invoices. El panel lo advierte si se habilitan ambos |
| **Doble factura fiscal** (CloudBeds ya emite FE) | La factura de Zoho es un **espejo contable**. El CUFE y el `fiscal_document_number` se conservan en `Sales_Header_Imp` |
| **Ítems duplicados en Zoho** | `searchItemBySku()` antes de `createItem()`, y persistencia del `zoho_item_id` en `CloudbedsItemMap` / `Products_Exp.Custom_field3` |
| **Clientes duplicados en Zoho** | `searchCustomerByName()` antes de `createCustomer()`, y persistencia del `contact_id` en `Customers_Exp.Custom_field2` |
| **`currency_id` inválido** (D12) | **RESUELTO (F19).** Se resuelve contra `getCurrencies()` (ID numerico), con la moneda base como fallback |
| **ITBMS sin `tax_id`** (D13) | **RESUELTO (F19).** Se resuelve por el **porcentaje real** de la linea contra `getTaxes()`. `dTasaITBMS` es un codigo ('00'/'01'/'02'/'03'), no un porcentaje |
| **Facturas de CloudBeds sin下载 programada** (D10) | El flujo B necesita el daily de `cloudbeds:download-invoices`; se agenda en F17 |

---

## 15. Decisiones pendientes de confirmación

| # | Pregunta | Impacto |
|---|---|---|
| P1 | ¿Se agrega `POST /chartofaccounts` al service para **crear** cuentas faltantes en Zoho automáticamente, o el hotelero las crea a mano? | Determina si el job puede autocorregir o solo reportar |
| P2 | ~~Qué organización es el objetivo inicial?~~ | **RESUELTA (2026-10-22):** la organización destino **es configurable en el módulo de InvuPOS** — es la `organization_id` de la fila de `Configurationinvuposorganization` donde se habilita el destino Zoho. Ver Decisión H (§4.8). Queda pendiente únicamente *qué* org se habilita primero para la prueba, y verificar su scope OAuth (R1) |
| P3 | ~~¿La fase B entra en el mismo sprint?~~ | **RESUELTA (2026-10-28):** sí, pero la fase B es **CloudBeds**, no InvuPOS. Se ejecuta en el carril B (F13-F18) |
| P4 | ¿El `notes` del journal debe llevar el `TransactionID`, el `Reference`, o ambos? | Solo cosmético. Propuesta: ambos |
| P5 | ¿Se corrige D3 (`$org->name` → `$org->nombre`) en el mismo cambio? | Mejora los References futuros; **no** es requisito del flujo Zoho |
| P6 | ¿El mapeo de cuentas se administra solo desde el panel, o también se permite la carga masiva por CSV? | Alcance de F10 |
| **P7** | **¿Qué cuenta de AR usa el flujo B?** La factura de CloudBeds necesita una cuenta de cuentas por cobrar en Zoho (`Sales_Header_Imp.AR_Account` está en `NULL`). ¿Es una sola cuenta para toda la org, o una por tipo de documento? | **RESUELTA en F18 (2026-10-29).** La cuenta de AR queda en la **configuracion de la organizacion** (`accounts.arAccount` del panel de CloudBeds), **no** en el payload: la cuenta de AR la pone Zoho a partir del `customer_id` y de la configuracion de la organizacion en Zoho. La candidata natural para este hotel es `1102-08` ("Cuentas por Cobrar-Tarjetas (POS) **Hotel Oasis**"), frente a `1102-05/06/07` de los POS Sama/Padrino/Tapeo |
| **P8** | **¿Los `custom GL codes` de CloudBeds se configuran en MFD o en DocuCenter?** **RESUELTA (2026-10-28):** **el hotel NO los tiene configurados** (3 GL codes, ninguno de ingreso; 21 transaction codes con `code: null`, §3.9.1). Por tanto **no hay nada que leer de CloudBeds**: el mapeo `internalCode → cuenta Zoho` se define **en DocuCenter** (`zoho_account_maps`) | **Define el diseño del flujo B:** `source_key` = `internalTransactionCode` (`1000`, `8000`, ...) |
| **P9** | **¿Se envía el `customerpayment` a Zoho, o solo la factura?** CloudBeds registra pagos por transacción, pero el módulo actual no los importa a `CustomerReceiptHeaderImp` | Define si el flujo B cubre el ciclo completo de cobro o solo la facturación |
| **P10** | **¿Las notas de crédito de CloudBeds van a `POST /creditnotes`?** El módulo importa `CREDIT_NOTE` con `parent_header_id`, pero el service de Zoho **no tiene** `POST /creditnotes` | Hoy las NC quedan como facturas negativas. Requiere endpoint nuevo |
| **P11** | **¿El "resumen diario" de InvuPOS y la factura de CloudBeds son del mismo hotel o de hoteles distintos?** | Si es la misma org, hay que garantizar que **solo** un destino esté activo (riesgo de doble contabilización, §1.1) |
| **P12** | **¿Cómo se obtiene el catálogo de ítems si `getItems` devuelve vacío?** **RESUELTA (2026-10-28):** no hay catálogo que obtener — la propiedad **no tiene ítems**. **Reformulación:** no se *cargan* ítems, se **crean en Zoho**: **uno por `internalCode`** (`1000`, `8000`), no uno por línea ni por tipo de habitación. El `description` real va como `description` de la línea del invoice, y la cuenta va en el `income_account_id` del ítem | **Cerrada.** Cambia el alcance de F14 |
| **P13** | ~~¿Se re-autoriza la conexión 61 con `read:payment`?~~ **RESUELTA (2026-10-28):** **SÍ, ya está hecha.** `read:payment` concedido, token vigente hasta 22:45, Accounting API responde 200. `write:payment` sigue sin conceder, pero **no hace falta** (R10). **La v1.3 NO valida scopes**, así que `read:room` (room types), `read:rate` (rate plans) y `read:item` (items) funcionan sin concederse (verificado, §3.8) | Cerrada |
| **P14** | **¿Cuántas cuentas de ingreso necesita la factura de Zoho, y cuáles?** **RESUELTA (2026-10-28, §4.1.1 + §3.9.4 + §3.9.5):** existe API de tipos de habitación (`getRoomTypes`, 8 tipos) y el **`originId` de la transacción ES el `roomTypeID`**. Además, el `internalTransactionCode` da la clave primaria (79 códigos, 5 grupos con datos reales). Se replica el patrón de InvuPOS con **3 modos** | **Ya no bloqueante.** El hotel elige el modo; por defecto el simple |
| **P15** | **¿Cómo se clasifica la línea para el `line_item` de Zoho?** La transacción trae `internalTransactionCode` (grupo `ROOM_REVENUE_RATE`/`TAX`/`FEE`/`ADDON`/`PAYMENT`) y `externalRelationKind`. Las líneas de **pago** (`9000`, `9100`) **no son ingresos**: son cobros | **RESUELTA en F16 (2026-10-29).** Las lineas del grupo `PAYMENT` **no van a la factura** (son cobros con importe negativo); van al `customerpayments`. Ver §17.0.11 |
| **P16** | **¿El IVA se manda como `tax_id` de Zoho o como línea propia?** El `internalTransactionCode 8000` tiene `originId 203970` (un `taxID` de la Accounting API, **no** el `feeID 66282` de `getTaxesAndFees`) | **RESUELTA en F16 (2026-10-29).** Opcion **A**: el IVA va como `tax_id` de Zoho en la linea, resuelto por porcentaje contra `getTaxes()`. La linea lleva `Sub_Total` (sin ITBMS) para que Zoho no lo sume dos veces. Ver §17.0.11 |
| **P17** | **¿Qué se hace con el room type huôrfano `493895` ("Superior Loft")?** 28 transacciones, 2.387,75, y **no aparece en `getRoomTypes`** ni con `includeArchived=true` | **RESUELTA en F16 (2026-10-29).** El modo 2 resuelve el room type **por nombre** dentro de la `description` de la linea, no por `originId` (que el Fiscal Documents API no devuelve). **14 de 14 descripciones resuelven**, incluido el huerfano: en su `description` aparece "Superior Loft", que no esta en el catalogo, asi que cae a la cuenta global. Ver §17.0.12 |
| **P18** | ~~¿Cómo se conecta la org de CloudBeds (208) con la de Zoho (210)?~~ **RESUELTA (2026-10-28):** se aplicó la **opción A** — la conexión Zoho (62) se movió a la **org 208**, que tiene la BD y los datos. La org 210 quedó sin conexiones (ya estaba sin BD ni datos). Ver §17.7 | **Cerrada.** El flujo B ya tiene org de datos **y** org de Zoho en la misma organización |
| **P19** | ~~**¿Qué org con InvuPOS se usa para probar el flujo A?**~~ | **RESUELTA en F19 (2026-10-30).** La validación en vivo se hizo en la **org 208** (la unica con conexión Zoho válida) con un asiento de prueba. Sewei el **bug multi-tenant** que rompia el marcado de estado. Ver §17.0.29-17.0.30 |

### 17. Estado de ejecución (verificado 2026-10-28)

#### 17.0 Fases completadas (F1-F10 del Flujo A)

| Fase | Estado | Evidencia |
|---|---|---|
| **F1** | Completada | `app/Models/ZohoAccountMap.php`, `database/migrations/2026_10_28_000001_create_zoho_account_maps_table.php`, fix de `GJEDetailImp::generalJournalEntry()` |
| **F2** | Completada | 7 metodos en `app/Services/ZohoSelfClientService.php` + `reduceChartOfAccounts()`; cache `zoho_coa_cache` con 193 cuentas (2a llamada: 0.11 ms). Migracion `2026_10_28_000002_change_connections_settings_to_mediumtext.php` |
| **F3** | Completada | `app/Services/Zoho/ZohoAccountResolver.php` — cascada de 4 pasos con validacion de `account_type`. **10 tests** |
| **F4** | Completada | `app/Services/Zoho/ZohoGjeJournalTransformer.php`. **12 tests** |
| **F5** | Completada | `app/Services/Zoho/ZohoGjeJournalImporter.php` — idempotencia por `reference_number`, fail-fast por asiento, marcado de `ZohoExport`/`ZohoJournalId`/`ZohoExportError`. **7 tests** |
| **F6** | Completada | 3 columnas en `GJE_Header_Imp` (`ZohoExport`, `ZohoJournalId`, `ZohoExportError`) aplicadas en las **8** BD que tienen la tabla. Stub actualizado |
| **F7** | Completada | Migracion `2026_10_28_000003_add_zoho_settings_to_configuration_invupos_organizations_table.php` (`write_zoho_books`, `how_write_zoho_books`) + `Setting/Invupos.php` + vista + traducciones `en_panel.json` / `es_panel.json` |
| **F8** | Completada | `upload_sales_general_diary_zoho` en `AVAILABLE_JOBS` (Create y Update) + encadenado en `UpdateInvuPosModule` |
| **F9** | Completada | `app/Jobs/Invupos/UploadSalesGeneralDiaryZohoJob.php` + `app/Console/Commands/Integrations/UploadSalesGeneralDiaryZohoCommand.php` (`word:upload-sales-general-diary-zoho`) + reenvio manual `resendToZoho()` en `AccountingMappingManager` |
| **F10** | Completada | `app/Http/Livewire/Admin/Zoho/AccountMapManager.php` + vista + ruta `admin/zoho_account_maps` + `app/Console/Commands/Zoho/ResolveZohoAccountCommand.php` (`zoho:resolve-account`) |

**Total: 29 tests unitarios pasando** (10 + 12 + 7).

**Verificacion en vivo del comando** (organizacion 208, conexion Zoho real):

````
$ php artisan zoho:resolve-account 4101-04 --organization_id=208
Clave "4101-04" resuelta:
  account_id:   1270692000000101176
  account_code: 4101-04
  account_name: Ingresos Hotel Oasis
  account_type: income
  resuelto por:  code

$ php artisan zoho:resolve-account 4101-04 --organization_id=208 --persist
Mapeo guardado (id 2) en zoho_account_maps para la organizacion 208.

$ php artisan zoho:resolve-account X --organization_id=208 --list
Cuentas en Zoho: 193
````

**Correccion aplicada durante la implementacion:** las conexiones `zoho-self-client`
**no tienen** campo `Module` en `settings` (solo las de QuickBooks). La validacion
inicial `Module === 'zoho'` habria bloqueado el flujo; se sustituyo por la
comprobacion de `settings['zoho_organization_id']`.

#### 17.0.1 Correccion de la agrupacion por Reference (F5, revision 2026-10-28)

La primera implementacion de `ZohoGjeJournalImporter` procesaba **un
`TransactionID` -> un journal**. Eso contradice la **Decision D (§4.4)**, que
exige que los N asientos que comparten `Reference` se emitan como **un solo
journal** con N `line_items` (caso E3 verificado: org 176, `PRUEBA-INNOVA-001`
-> 2 `TransactionID`).

**Consecuencia del error:** con la logica de 1:1, el primer asiento del grupo se
enviaba y el segundo se marcaba como exportado **sin haberse enviado** ->
**perdida silenciosa de lineas** en la contabilidad de Zoho.

**Correccion aplicada:**

| Pieza | Cambio |
|---|---|
| `ZohoGjeJournalTransformer::transformGroup()` | Transforma N headers a un unico payload: concatena los `line_items` y arma las `notes` como `"Asientos 20, 21 - {Reference}"` |
| `ZohoGjeJournalImporter::importHeaders()` | Agrupa por `Reference` y delega cada grupo a `importGroup()` |
| `ZohoGjeJournalImporter::importGroup()` | Idempotencia, create, publish y marcado sobre **todos** los headers del grupo |
| `ZohoGjeJournalImporter::markExported()` / `markFailed()` | Operan sobre arrays de `TransactionID` (`whereIn`) |
| `UploadSalesGeneralDiaryZohoJob::processPending()` | Usa `importHeaders()` en lugar de iterar header por header |

**Tests anadidos (6):** agrupacion de 2 asientos en 1 journal con 2 `line_items`,
References distintos -> journals distintos, fail-fast del grupo completo si una
linea no resuelve, reutilizacion del journal existente para todo el grupo,
transformGroup en el transformer (2 casos).

> **Total de tests: 36** (10 resolver + 15 transformer + 11 importer).

#### 17.0.2 Fases F11 y F12

| Fase | Estado | Evidencia |
|---|---|---|
| **F11** | Completada | 36 tests unitarios (10 + 15 + 11). No hay test de integracion con `Http::fake()` porque el `ZohoSelfClientService` usa Guzzle directamente y no el facade `Http`; la cobertura equivalente se logra con `FakeZohoSelfClientService` (subclase) |
| **F12** | Completada | `docs/technical/modulo-zoho-books.md` (guia tecnica del modulo) + actualizados `03-servicios-integraciones.md`, `04-jobs-colas.md`, `07-comandos-consola.md`, `00-indice-general.md` |
| **F13** | Completada | `app/Services/Cloudbeds/CloudbedsCatalogService.php` — room types, taxes/fees, GL codes, transaction codes, internal codes y `POST /accounting/v1.0/transactions`. Cache en `connection.settings` (TTL 7 dias). **17 tests** |



> Antes de ejecutar F1 se verificó el entorno real. **El plan es ejecutable,
> pero con 2 bloqueos operativos** que hay que resolver antes del F15.

##### 17.0.3 F13 — Hallazgos verificados al implementar el catalogo de CloudBeds

Todo verificado en vivo contra la conexion 61 (org 208, propiedad 256244) el 2026-10-28:

| Dato | Valor | Nota |
|---|---|---|
| **Room types** | **8** | `getRoomTypes` responde `{success, data[], count, total}` |
| **Impuestos y tasas** | **2** | `getTaxesAndFees` responde `{success, data[], total}` |
| **Codigos internos** | **72** | `internal-transaction-codes` responde `{content: [...]}` (clave `content`, no array directo) |
| **GL codes** | **3** | `custom-general-ledger-codes` responde **array directo** (sin clave) |
| **Transaction codes** | **21** | `custom-transaction-codes` responde **array directo** (sin clave) |
| **`POST /transactions`** | **200** | Requiere `filters` como **objeto**, no array. Respuesta: `{transactions[], nextPageToken}` |

> **⚠️ CORRECCION al plan 3.9.5 (verificada):** el `originId 203970` del
> `internalTransactionCode 8000` **SI aparece** en `getTaxesAndFees`, con
> `type: "tax"` y `taxID: "203970"` (el `feeID 66282` es el mismo IVA con
> `type: "fee"`). El plan decia que no aparecia. **Consecuencia:** el
> impuesto se puede resolver por `originId` **y** por
> `internalTransactionCode`, lo que da dos vias redundantes de resolucion.

> **⚠️ CORRECCION al plan 3.9.5 (codigos internos):** el hotel tiene **72**
> codigos internos, no 79. Distribucion por grupo (17 grupos):
> `ROOM_REVENUE_RATE` 4, `TAX` 4, `FEE` 4, `ADDON` 4, `ITEM_SERVICE` 4,
> `PAYMENT` 18, `CUSTOM_ITEM` 4, `SERVICE_CHARGE` 4, `GRATUITY` 4,
> `CHANNEL_COMMISSION` 4, `SPACE` 4, `ROOM_REVENUE_MANUAL` 4,
> `ROOM_REVENUE_NO_SHOW` 4, `ROOM_REVENUE_CANCELLATION` 4,
> `ACCOUNTS_RECEIVABLE` 1 (`7000`), `N_A` 1 (`N/A`).

> **Nota sobre la v1.3 y los scopes:** `getRoomTypes` y `getTaxesAndFees`
> **no** deben llamar a `assertScope()`: la v1.3 no valida scopes (plan 3.8)
> y los scopes documentados (`read:room`, `read:taxesAndFees`) **no estan
> concedidos** en el token actual. Con `assertScope()` la llamada falla aunque
> la API la sirva sin problema. Solo la Accounting API valida scopes.

##### 17.0.4 APIs de CloudBeds verificadas contra la documentacion oficial

> Verificado el 2026-10-28 contra `developers.cloudbeds.com` (OpenAPI de cada
> endpoint). Esto complementa la verificacion en vivo: los endpoints estaban
> descubiertos probando la API, y ahora su contrato esta contrastado con la
> documentacion.

**API v1.3** (`https://api.cloudbeds.com/api/v1.3/{method}`):

| Endpoint | Metodo | Scope documentado | Respuesta (segun OpenAPI) | Parametros relevantes |
|---|---|---|---|---|
| `/getRoomTypes` | GET | `read:room` | `{success, data[], count, total}` | `propertyIDs`, `roomTypeIDs`, `startDate`, `endDate`, `adults`, `children`, `detailedRates`, `roomTypeName`, `propertyCity`, `propertyName`, `maxGuests`, `pageNumber`, `pageSize`, `includeArchived`, `sort` |
| `/getItems` | GET | `read:item` | `{success, data[], message}` | `propertyID`, `itemCategoryID` |
| `/getItemCategories` | GET | `read:item` | `{success, data[], message}` | `propertyID` |
| `/getTaxesAndFees` | GET | `read:taxesAndFees` | `{success, data[], message, total}` | `propertyID`, `includeDeleted`, `includeExpired`, `includeCustomItemTaxes`, `availableFor`, `sourceId`, `productId`, `addonId` |

**Accounting API** (`https://api.cloudbeds.com/accounting/v1.0/{method}`).
Todos exigen el header **`X-Property-ID`** y el scope **`read:payment`**:

| Endpoint | Metodo | Respuesta (segun OpenAPI) |
|---|---|---|
| `/custom-general-ledger-codes` | GET | **array directo** de `CustomGeneralLedgerCodeModel` (`id`, `version`, `name`, `code`, `conditionalCode`, `group`, `archived`) |
| `/custom-transaction-codes` | GET | **array directo** de `CustomTransactionCodesModel` (`id`, `name`, `code`, `transactionItemCode`, `sku`, `itemGroup`, `customGeneralLedgerCodeId`, `itemId`, `posItemId`, `taxId`, `feeId`, `paymentId`, `spaceId`, `channelId`) |
| `/internal-transaction-codes` | GET | **`{content[]}`** de `InternalTransactionCodeResponse` (`id`, `code`, `description`, `group`) |
| `/transactions` | POST | `{transactions[], nextPageToken}` |

**Enums oficiales** (útiles para no adivinar valores):

| Enum | Valores |
|---|---|
| `CustomGeneralLedgerCodeModel.group` | `payments`, `products`, `reservations`, `taxes_fees`, `deposit_transfers`, `accounts_receivable_transfers`, `current_ledger`, `spaces`, `channel_commission`, `gratuity` |
| `InternalTransactionCodeGroupEnum` | `ROOM_REVENUE_RATE`, `ROOM_REVENUE_MANUAL`, `ROOM_REVENUE_CANCELLATION`, `ROOM_REVENUE_NO_SHOW`, `ITEM_SERVICE`, `ADDON`, `CUSTOM_ITEM`, `FEE`, `TAX`, `PAYMENT`, `ACCOUNTS_RECEIVABLE`, `SPACE`, `CHANNEL_COMMISSION`, `GRATUITY`, `SERVICE_CHARGE`, `N_A` |
| `TransactionItemGroup` (custom tx codes) | `items_services`, `reservations`, `taxes_fees`, `payments`, `accrual_accounting`, `custom_item`, `spaces`, `accounts_receivable_transfers`, `deposit_transfers`, `channel_commission`, `gratuity` |
| `getItems` → `itemType` | `product`, `service`, `mealplan` |
| `getTaxesAndFees` → `type` | `fee`, `tax` |
| `getTaxesAndFees` → `amountType` | `percentage`, `fixed`, `fixed_per_person`, `fixed_per_accomodation`, `fixed_per_reservation`, `percentage_rate_based`, `fixed_per_person_rate_based` |
| `getTaxesAndFees` → `availableFor` | `product`, `rate`, `fee`, `custom_item` |

> **Confirmado por la documentacion:** `getRoomTypes` tiene el parametro
> **`includeArchived`** (boolean) y el campo **`archivedAt`** en cada elemento
> ("present only when includeArchived=true; null on live rows"). Esto explica
> por que el room type `493895` ("Superior Loft") no aparecio ni con
> `includeArchived=true`: **no esta archivado**, simplemente Cloudbeds no lo
> expone (room type eliminado del inventario sin marcar como archivado).

> **Sobre los importes (correccion a R11):** la documentacion de la
> Accounting API dice *"monetary amounts are expressed in the smallest currency
> unit (e.g., cents for USD). Use the `currencyScale` field to determine the
> number of decimal places"*. Pero la **verificacion en vivo**Mostro que esta
> propiedad devuelve los importes **ya en unidades monetarias**
> (`amount: 63` con `currencyScale: 2` = 63 USD, igual que la Fiscal Documents
> API). **Se mantiene la correccion: NO dividir por 10^currencyScale.** La
> documentacion describe el comportamiento general del servicio; esta
> propiedad no lo sigue.

> **Nota sobre `getItems`:** la documentacion aclara que los campos de stock
> (`itemQuantity`, `reorderThreshold`, `stopSell`) solo vienen si
> `data.stockInventory = true`, y que los totales de impuestos/otas solo
> aparecen si el item tiene impuestos asignados. El `data: []` de esta
> propiedad significa que **no hay items de stock ni POS configurados**, no
> un problema de permisos (`read:item` esta concedido y la respuesta es
> `success: true`).

##### 17.0.5 F14 — HALLAZGO QUE CORRIGE EL ALCANCE DEL MODO 2

Verificado contra la documentacion oficial de Zoho Books el 2026-10-29
(`zoho.com/books/api/v3/items/` y `zoho.com/books/api/v3/invoices/`):

| Dato | Contrato oficial |
|---|---|
| **Item** | El campo de cuenta se llama **`account_id`** ("ID of the account to which the item has to be associated with"). **NO existe `income_account_id`** |
| **`line_items[]` de la factura** | Los atributos son `item_id`, `name`, `description`, `rate`, `quantity`, `discount`, `tax_id`, `item_order`... **NO incluye `account_id`** |

> **Consecuencia critica:** la cuenta de ingreso de una linea de factura **no
> se manda en la linea**, sale del **item** (`account_id`). Por eso la
> granularidad de §4.1.1 se resuelve **a nivel de item**, no de linea.

**Lo que esto corrige en §4.1.1:** el plan decia *"los items de Zoho se siguen
creando **por `internalTransactionCode`** (2 items: `1000`, `8000`), **no** por
tipo de habitacion"*. Eso **solo es cierto para los modos 0 y 1**.

| Modo | Keys | Items a crear | Veredicto |
|---|---|---|---|
| **0** (global) | `internalTransactionCode` | 1 por codigo | Correcto |
| **1** (por transaction code) | `internalTransactionCode` | 1 por codigo | Correcto |
| **2** (por tipo de habitacion) | `roomTypeID` | **1 por roomTypeID** | **Requiere items por habitacion** |

> **El modo 2 necesita un item por tipo de habitacion**, no uno por codigo,
> porque cada `roomTypeID` puede apuntar a una cuenta de ingreso distinta y
> **la linea de la factura no puede llevar la cuenta**.
>
> En la propiedad 256244 son **8 items** (uno por room type), no 2. Eso es
> perfectamente viable: los room types son un catalogo **estable y finito**
> (8 en esta propiedad, incluido el huerfano `493895`).

**Tambien se confirma que `createItem()` acepta el payload tal cual:** el
service ya hace `injectCompanyId('POST', $itemData)` y pasa el array a
`POST /items`, asi que `account_id` se envia sin cambios en el service.

##### 17.0.6 F14 — Implementacion

| Pieza | Estado | Evidencia |
|---|---|---|
| `app/Models/CloudbedsItemMap.php` | Completada | Vinculo `source_type` + `source_key` -> `zoho_item_id`. `source_type` distingue `transaction_code` (internalTransactionCode) de `room_type` (roomTypeID) |
| `database/migrations/2026_10_28_000004_create_cloudbeds_item_maps_table.php` | Completada | Clave unica `(organization_id, source_type, source_key)`, FK a `organizations` |
| `app/Services/Zoho/ZohoCloudbedsItemService.php` | Completada | Resuelve o crea el item con `account_id` resuelto por la cascada §4.1. **3 modos** de granularidad |
| `tests/Unit/Services/ZohoCloudbedsItemServiceTest.php` | Completada | **11 tests** |

**La cascada de resolucion de la cuenta de ingreso** (de mas especifica a mas
general), implementada en `resolveAccount()`:

````
modo 2:  room_types[roomTypeID]
          -> transaction_codes[internalTransactionCode]
          -> glSalesAccount (global)
modo 1:  transaction_codes[internalTransactionCode]
          -> glSalesAccount (global)
modo 0:  glSalesAccount (global)
ultimo recurso: la propia clave de CloudBeds como source_key
````

**Idempotencia del item:** el **SKU** es la clave natural.
`CBTC-{internalTransactionCode}` para los items por codigo y
`CBRT-{roomTypeID}` para los items por tipo de habitacion. Antes de crear, el
servicio hace `searchItemBySku($sku)`; si existe, lo reutiliza. Despues persiste
el vinculo en `cloudbeds_item_maps` para no volver a consultar a Zoho.

**Correccion de bug detectada por los tests:** la primera version de la cascada
en modo 2 saltaba del tipo de habitacion **directo** a la cuenta global,
saltandose el `transaction_codes[internalTransactionCode]`. El test
*"modo 2 sin cuenta por habitacion cae al transaction code"* lo detecto. La
cascada ahora es lineal y cada paso es un fallback real.

**Fix de D19 (bug latente):** `ZohoSelfClientService::getItems()` devuelve el
**envelope completo** de Zoho (`{code, message, items[], page_context}`), no el
array de items. **No se cambio su contrato** porque `ProductJob`
(`app/Jobs/Zoho/ProductJob.php:129`) lo consume asi. Se agregaron en su lugar:
- `getItemList(array $filters): array` — devuelve solo el array, con paginacion
- `getCachedItems(bool $forceRefresh): array` — cache en
  `connection.settings['zoho_items_cache']`, TTL 7 dias (mismo patron que
  `zoho_coa_cache`)

**Total de tests: 64** (10 resolver + 15 transformer + 11 importer + 17 catalogo
+ 11 items).

##### 17.0.7 F15 — Clasificacion por internalTransactionCode y columnas contables

| Pieza | Estado | Evidencia |
|---|---|---|
| `app/Services/Cloudbeds/CloudbedsLineClassifier.php` | Completada | Clasifica la linea por `internalTransactionCode` contra el catalogo `internal-transaction-codes`. **3 naturalezas**: `income`, `tax`, `payment` |
| `tests/Unit/Services/CloudbedsLineClassifierTest.php` | Completada | **14 tests** |
| `app/Jobs/Cloudbeds/ImportInvoicesJob.php` | Modificada | Usa el clasificador; escribe `Category_ID`, `GL_Sales_Acct` e `Item_Code`; borra detalles por `InvoiceNumber` |
| `app/Models/SalesHeaderImp.php` + stub | Modificados | Columnas `ZohoExport`, `ZohoInvoiceId`, `ZohoExportError` |
| `app/Models/stubs/Sales_Header_Imp.sql.stub` | Modificado | Las 3 columnas nuevas |

**Se elimino el fallback por texto (D16).** Antes:
`in_array($internalCode, ['8000','8000R']) || stripos($description, 'IVA')`.
Ahora la clasificacion sale del **grupo** del codigo en el catalogo
(`TAX`, `PAYMENT`, `ROOM_REVENUE_RATE`...), que es determinista.

> **Los dos casos que el fallback por texto confundia:**
> - Un producto llamado **"Pavo IVA"** (`internalCode 2000`, grupo `ITEM_SERVICE`)
>   se contabilizaba como linea de impuesto. **Ya no.**
> - Un impuesto cuya descripcion **no** menciona "IVA" (`8000A`,
>   "Impuesto sobre hospedaje") **no** se detectaba. **Ahora si.**

**Normalizacion de sufijos.** Cloudbeds usa una convencion consistente:
`A` = Adjustment, `R` = Routed, `V` = Void. El clasificador normaliza
`8000A` -> `8000` para clasificar, y conserva el sufijo para trazar.

**Grupos que defines la clasificacion** (17 grupos en el hotel):

| Naturaleza | Grupos | Efecto |
|---|---|---|
| `income` | `ROOM_REVENUE_*`, `ITEM_SERVICE`, `ADDON`, `CUSTOM_ITEM`, `FEE`, `GRATUITY`, `SERVICE_CHARGE`, `SPACE`, `CHANNEL_COMMISSION` | Linea de cargo |
| `tax` | `TAX` | Se acumula en el `Itbms` de la linea anterior |
| `payment` | `PAYMENT`, `ACCOUNTS_RECEIVABLE` | Cobro, **no** es ingreso (importe negativo) |

> **Un codigo desconocido se asume `income`** para no perder la linea, pero se
> registra un `WARNING` con el codigo para diagnostico.

##### 17.0.8 F15 — Columnas agregadas a `Sales_Header_Imp`

Aplicadas con `db:add-column-to-organizations-table` en las **13 orgs** que
tienen la tabla (la 208, la de CloudBeds, incluida).

| Columna | Tipo | Nota |
|---|---|---|
| `ZohoExport` | `bit` | Marca la factura como exportada a Zoho Books |
| `ZohoInvoiceId` | **`varchar(40)`** | Ver nota abajo |
| `ZohoExportError` | `text` | Ultimo error, para depuracion en el panel |

> **⚠️ `ZohoInvoiceId` es `varchar(40)`, no `varchar(64)`.** Con `varchar(64)`
> el `ALTER TABLE` falla en 11 de las 13 orgs con
> **`Row size too large for the used table type`**: la tabla `Sales_Header_Imp`
> ya tiene **35 columnas varchar** que suman **~59.7 KB** de los 65.535 bytes
> del limite de InnoDB. Se midio el maximo que cabe: **`varchar(40)`**.
> Un `invoice_id` de Zoho es de 19 digitos, asi que 40 es suficiente con
> holgura.
>
> **Trampa:** el comando `db:add-column-to-organizations-table` no acepta `bit`
> ni `varchar`. Los tipos son `boolean` y `string` (con `--length`).

##### 17.0.9 F15 — Hallazgo: detalles huerfanos en `Sales_Detail_Imp`

**Sintoma:** al reimportar una factura, sus lineas aparecian **duplicadas**
(con el mismo `Sequential` pero distinto `ID` de cabecera).

**Causa raiz:** hay **194 detalles huerfanos** en la org 208, cuyos
`Sales_Header_Imp` **ya no existen** (el header se re-creo con otro `ID` en
importaciones anteriores). Como el `delete` solo borraba por
`ID + InvoiceNumber`, esos detalles no se limpiaban y se acumulaban.

**Verificado que son pre-existentes, no caused por F15:** de los 194
huerfanos, **0** tienen `Category_ID` (todos los tienen en `NULL`, o sea los
creo el codigo viejo).

**Correccion aplicada:** el `delete` ahora borra por **`InvoiceNumber`**, que
cubre tanto los detalles del header actual como los huerfanos de
importaciones anteriores.

**Efecto verificado en vivo:** al reimportar `CB-4899`, los huerfanos de la
org 208 pasaron de **194 a 138**, y la factura quedo con **1 sola linea**
(`sub=84.65`, `itbms=8.47` = 10%, `Category_ID=1000`,
`GL_Sales_Acct=4101-04`).

> **Pendiente de limpieza:** los 138 huerfanos restantes son de facturas cuyo
> header ya no existe. No afectan al flujo (el job B lee detalles por
> `InvoiceNumber` + cabecera), pero contaminan los reportes queaggedan
> `Sales_Detail_Imp` sin join. Se documenta como **D17**.

##### 17.0.10 F15 — Verificacion en vivo

Ejecutado el `ImportInvoicesJob` real contra la conexion 61 (org 208,
propiedad 256244) sobre el rango `2026-09-01`:

| Verificacion | Resultado |
|---|---|
| Lineas con `Category_ID` | 7 (las reprocesadas) |
| Lineas con `GL_Sales_Acct` | 7 |
| `GL_Sales_Acct` resuelto | `4101-04` (del mapeo `zoho_account_maps` con `source_key=1000`) |
| `Category_ID` | `1000` (el `internalTransactionCode` normalizado) |
| IVA acumulado | `sub=84.65` -> `itbms=8.47` (10%) en la **misma** linea, no una linea propia |
| Lineas `8000` propias | 0 en las facturas reprocesadas |
| Totales por factura | consistentes (`sub=240` -> `itbms=24` -> `net=264`) |

**Total de tests: 78** (10 resolver + 15 transformer + 11 importer + 17 catalogo
+ 11 items + 14 clasificador).

##### 17.0.11 F16 — Transformer e importer de facturas de CloudBeds

| Pieza | Estado | Evidencia |
|---|---|---|
| `app/Services/Zoho/ZohoCloudbedsInvoiceTransformer.php` | Completada | `Sales_Header_Imp`/`Sales_Detail_Imp` -> payload `POST /invoices`. **15 tests** |
| `app/Services/Zoho/ZohoCloudbedsInvoiceImporter.php` | Completada | Resuelve cliente e items, crea la factura y los pagos, marca el estado. **10 tests** |

**Decisiones implementadas:**

| Decision | Como quedo |
|---|---|
| **P16** (IVA) | Va como **`tax_id`** de Zoho en la linea, no como linea propia. El `tax_id` se resuelve por **porcentaje** (`Itbms / Sub_Total * 100`) contra `getTaxes()`. Es lo natural en Zoho: la cuenta de ITBMS la pone Zoho |
| **P15** (pagos) | Las lineas del grupo `PAYMENT` **NO** van a la factura: son cobros, no ingresos, y sus importes ya vienen negativos. Van al `customerpayments` |
| **P7** (AR) | La cuenta de cuentas por cobrar la pone Zoho a partir del `customer_id` y la configuracion de la organizacion. No se envia en el payload |
| **Importe de la linea** | Es **`Sub_Total`** (sin ITBMS), no `Net_line`. Como el impuesto va como `tax_id` y lo calcula Zoho, usar `Net_line` lo haria sumar dos veces |

##### 17.0.12 F16 — Modo 2 (por tipo de habitacion): resolucion por nombre

> **Hallazgo (verificado en vivo):** el *Fiscal Documents API* **NO** devuelve
> `originId` ni `externalRelationKind` — solo `internalCode`. La transaccion
> real trae: `id, propertyId, sourceId, sourceIdentifier, sourceKind,
> transactionDate, guestName, description, internalCode, amount,
> availableAmount, documentFiscalizedAmount, currency, folioId, status,
> paidAmount, allocations, taxes, invoicedStatus`.
>
> Por eso el `roomTypeID` **no se puede obtener de la linea** como en la
> Accounting API (plan §3.9.4). Se resuelve por **nombre**: el
> `roomTypeName` del catalogo de `getRoomTypes` aparece dentro de la
> `description`.

**Verificado: 14 de 14 descripciones distintas resuelven.** Ejemplos reales:

| Descripcion de la linea | Room type resuelto |
|---|---|
| `Room rate - Elite Suite` | `493892` Elite Suite |
| `Room rate - Doble Confort Room` | `493897` Doble Confort Room |
| `Tarifa de la habitación - Suite Grand ((genius) Flexibilidad total - Mobile(MDot) Rate)` | `493816` Suite Grand |

> **El room type mas largo gana al mas corto:** "Doble Confort Room" debe
> ganarle a "Doble Suite". El catalogo se ordena por longitud descendente
> antes de buscar.

##### 17.0.13 F16 — TRAMPAS de la API de Zoho (verificadas en vivo)

**1. `invoice_number` propio exige `ignore_auto_number_generation=true`.**
Sin ese parametro, `POST /invoices` responde **400**:
`"El numero introducido no coincide con el numero generado automaticamente. Para
continuar, deshabilite la generacion automatica y continue."`
Corregido en `ZohoSelfClientService::createInvoice()`.

**2. Zoho IGNORA el `currency_id` del `POST /invoices`.** Se probaron **5
variantes** de payload (`currency_id` solo, `currency_id` + `exchange_rate`,
`currency_id` EUR, `currency_code`, ambos). **Las 5 devolvieron PAB**, la
moneda base de la organizacion. Un `PUT /invoices/{id}` con `currency_id`
**tampoco** cambia la moneda.

> **La moneda de la factura se HEREDA del CONTACTO.** Verificado: un contacto
> creado con `currency_id = USD` genera facturas en USD; uno creado sin
> `currency_id` queda en PAB y sus facturas salen en PAB.
>
> **Correccion aplicada:** `ensureCustomerCurrency()` consulta la moneda del
> contacto y, si no es la esperada, hace `PUT /contacts/{id}` con el
> `currency_id` correcto. Se aplica **tanto** a clientes nuevos como a
> reutilizados (que es el caso habitual: el `Custom_field2` del
> `Customers_Imp` ya tiene el id).

**3. `POST /contacts` acepta `currency_id`.** Se puede crear directamente con
la moneda correcta.

**4. El `currency_id` de Zoho es un ID numerico, no el codigo** (D12). En esta
org: `PAB` -> `1270692000000095087` (base), `USD` -> `1270692000000000097`.

##### 17.0.14 F16 — TRAMPAS de multi-tenant (verificadas en vivo)

**El `markExported` escribia en la BD equivocada.** Las llamadas a la API
(CloudBeds o Zoho) dejan la conexion de BD apuntando a la **BD principal**,
porque el refresh del token guarda la fila `connections`, que vive ahi. Como
el importer lee y escribe `Sales_Header_Imp`/`Sales_Detail_Imp` (que estan en
el tenant), el marcado de estado se perdia:
`Column not found: 'ZohoExport' in 'SET'`.

**Correccion aplicada:** el importer tiene un metodo `useTenant($tenantDatabase)`
que reapunta al tenant **antes de cada operacion** que lo toque (lectura del
header, resolucion de items, marcado de estado).

**El `ZohoSelfClientService` tambien tenia el problema.** `getCachedItems()` y
`getCachedChartOfAccounts()` hacian `$this->connection->save()` con la
conexion de BD apuntando al tenant -> `A table was not found`. Se extrajo
`persistConnectionSettings()`, que guarda **siempre** en la BD principal y
restaura despues la BD activa.

##### 17.0.15 F16 — Item cacheado que ya no existe en Zoho

> **Bug encontrado y corregido:** si el item se borra o se marca como
> inactivo desde la interfaz de Zoho, el `cloudbeds_item_maps` sigue apuntando
> a el y la API responde **400**:
> `"Factura no puede presentarse para el articulo X que se ha eliminado o
> marcado como inactivo"`. El job quedaria trabado **para siempre** en esa
> factura.
>
> **Correccion:** antes de reutilizar el item cacheado se verifica con
> `GET /items/{id}` que siga existiendo y activo. Si no, se borra el vinculo
> y se crea un item nuevo.

##### 17.0.16 F16 — Verificacion en vivo (org 208, propiedad 256244)

Enviada la factura real `CB-4802` a Zoho Books (org `939361259`):

| Verificacion | Resultado |
|---|---|
| Factura creada | `invoice_id=1270692000000270002`, `status=draft` |
| Moneda | **USD** (`1270692000000000097`) — tras corregir la del contacto |
| Totales | `sub_total=75.74` + `tax_total=7.57` = **`total=83.31`** (coincide con la factura local) |
| Linea | `item_id=1270692000000289007`, `tax_id` del 10% (`1270692000000096026`) |
| Item en Zoho | `sku=CBTC-1000`, `account_id=1270692000000101176` (**Ingresos Hotel Oasis**) |
| **Estado local** | `ZohoExport=1`, `ZohoInvoiceId=1270692000000270002` |
| **Idempotencia** | Reenvio -> `created: false`, sigue habiendo **1 sola** factura `CB-4802` en Zoho |

**Total de tests: 104** (10 resolver + 15 transformer + 11 importer + 17 catalogo
+ 12 items + 14 clasificador + 15 transformer-B + 10 importer-B).

##### 17.0.17 F17 — Job, comando y schedule

| Pieza | Estado | Detalle |
|---|---|---|
| `app/Jobs/Cloudbeds/UploadSalesZohoJob.php` | Completada | Envía las facturas con `ZohoExport = false` **y `EzeeIssued = 1`** (solo las ya emitidas fiscalmente). Cola `cloudbeds` |
| `app/Console/Commands/Cloudbeds/UploadSalesZohoCommand.php` | Completada | `cloudbeds:upload-sales-zoho` |
| `app/Console/Kernel.php` | Modificado | Schedule diario a las **04:30** |
| `tests/Unit/Services/UploadSalesZohoCommandTest.php` | Completada | **6 tests** |

**Opciones del comando:**

| Opción | Para qué |
|---|---|
| `--execution_date=` | Fecha base (Y-m-d). Sin ella se envian **todas** las pendientes |
| `--organization_id=` | Limitar a una organización |
| `--connection_id=` | Limitar a una conexión de CloudBeds |
| `--invoice_number=` | Procesar **una sola** factura (ej. `CB-4802`). Para pruebas |
| `--mode=` | Modo de granularidad (0, 1 o 2) |
| `--account=` | Cuenta de ingreso global (modo 0) |

> **El schedule no pasa `--execution_date` a proposito:** asi se envian todas
> las pendientes, y un fallo previo se reintenta solo en la siguiente corrida
> (la idempotencia la da el `invoice_number`).

**El schedule se agenda a las 04:30**, despues de `cloudbeds:download-invoices`
(03:30), para que las facturas del dia ya esten en `Sales_Header_Imp`.

> **⚠️ D10 YA ESTABA RESUELTO (verificado 2026-10-29).** El comando
> `cloudbeds:download-invoices` **ya estaba agendado** en el Kernel con
> `dailyAt('03:30')`. El plan lo daba por pendiente. F17 solo agrego el envio a
> Zoho.

**La configuracion de cuentas llega al job por constructor**, no desde una
tabla: el comando la resuelve y se la pasa. Esto permite que **F18** agregue la
tabla de configuracion sin tocar el job. Mientras tanto, el comando lee la
configuracion si existe `ImportConfigurationCloudbeds` y si no usa los
defaults (modo global, cuenta por `--account`).

##### 17.0.18 F17 — TRAMPA: `DELETE` en `apiRequest`

`ZohoSelfClientService::apiRequest()` ponia los datos en el **body** para
POST/PUT/PATCH y en la **query** para el resto. Con `DELETE` la query se
armaba bien, pero **`Guzzle` no envia body en DELETE** y Zoho exige el
`organization_id` en la URL.

**Sintoma:** `DELETE /invoices/{id}` devolvia `null` (la peticion fallaba) y
las facturas no se podian borrar.

**Correccion:** rama explicita para `DELETE` que deja los parametros en la
query sin body.

##### 17.0.19 F17 — Verificacion en vivo (solo CB-4802)

> **⚠️ La primera ejecucion del comando fue masiva** y creo **93 facturas**
> en Zoho (de las 4055 pendientes). Fue porque un `queue:work --stop-when-empty`
> quedo escuchando en segundo plano y proceso todo lo que llegaba. **Las 93
> facturas se borraron** y el estado local se reinicio. Quedo **1 sola** en Zoho:
> la de la prueba controlada.

**Prueba controlada** con `--invoice_number=CB-4802`:

| Verificacion | Resultado |
|---|---|
| Log del job | `total: 1, success: 1, failed: 0` |
| Factura en Zoho | `CB-4802`, `id=1270692000000308146`, `draft`, **USD** |
| Totales | `sub_total 75.74` + `tax 7.57` = **`total 83.31`** |
| Linea | `item_id=1270692000000301121`, `tax 10%`, `rate 75.74` |
| Estado local | `ZohoExport=1`, `ZohoInvoiceId=1270692000000308146` |

**Total de tests: 110** (104 + 6 del comando).

##### 17.0.20 F18 — Configuracion de la integracion de CloudBeds

| Pieza | Estado | Detalle |
|---|---|---|
| `app/Models/ImportConfigurationCloudbeds.php` | Completada | Bloque `accounts` serializado (patron InvuPOS/Magaya) + flag `write_zoho_books` |
| `database/migrations/2026_10_29_000001_create_import_configuration_cloudbeds_table.php` | Completada | Tabla `import_cloudbeds_settings`, indice unico por organizacion |
| `app/Support/helper.php` | Modificado | Helper `all_import_cloudbeds_configuration(int $organizationId)` |
| `app/Http/Livewire/Setting/Cloudbeds.php` | Completada | Panel con selector de organizacion, radio de granularidad y los 2 buckets |
| `resources/views/livewire/setting/cloudbeds.blade.php` | Completada | Vista del panel |
| `routes/web.php` | Modificado | Ruta `setting/extraction/cloudbeds` |
| `lang/es_panel.json` / `lang/en_panel.json` | Modificados | 19 claves nuevas |
| `tests/Unit/Services/ImportConfigurationCloudbedsTest.php` | Completada | **11 tests** |

**El bloque `accounts`:**

````
glSalesAccount                cuenta de ingreso UNICA (modo 0)
itbmsAccount                  cuenta de ITBMS (trazabilidad)
arAccount                     cuenta de cuentas por cobrar (P7)
use_transaction_type_account  0 = global, 1 = por transaction_code,
                              2 = por room type
transaction_codes[]           itemCode ('1000', '8000') + cashAccountID
room_types[]                  itemId ('493897') + itemName + cashAccountID
````

**Las cuentas se guardan en TEXTO** (el `account_code` de Zoho), igual que
InvuPOS con `cashAccountID`. Se resuelven a `account_id` en runtime con la
cascada §4.1, de modo que el mapeo sigue siendo valido si el hotel cambia de
cuenta en Zoho.

**El panel replica la UI de InvuPOS:** selector de organizacion, radio
"Sí/No" para el destino Zoho, select del modo de escritura (`transactional`),
select de granularidad y las tablas de los buckets. Los catalogos de CloudBeds
(transaction codes y room types) se cargan con un boton que consulta la API.

##### 17.0.21 F18 — El flag `write_zoho_books` controla el envio

El `UploadSalesZohoJob` ahora **se auto-aborta** si la organizacion tiene la
configuracion con `write_zoho_books = 0`. Es el fail-safe equivalente al
`write_zoho_books` de InvuPOS.

> **Una organizacion sin configuracion se permite el envio** (el comando es
> quien decide). Asi una org recien migrada no queda sin enviar por no tener
> la fila de configuracion creada.

**El comando de F17 ya leia la configuracion** (se escribio defensivo con
`class_exists`), asi que F18 fue **aditivo**: no hubo que tocar el job ni el
comando, solo crear la tabla, el modelo, el helper y el panel.

**Total de tests: 122** (110 + 11 de la configuracion + 1 nuevo del comando).

##### 17.0.22 F19 — D3: `$org->name` → `$org->nombre`

La columna de `organizations` se llama **`nombre`**, no `name`. Los 4 jobs
con `generateReference()` usaban `$org->name`, que no existe: el atributo
era `null` y el Reference salia con doble guion (`vta--195-260731`).

El Reference es la **clave de idempotencia** de los journals en Zoho (se usa
en `GET /journals?reference_number=`), asi que un Reference mal formado
rompe la trazabilidad entre el asiento local y el journal de Zoho.

| Archivo | Metodo |
|---|---|
| `app/Jobs/Invupos/CreateSalesOrderSummaryJob.php:159` | `generateReference($prefix, $org, $date)` |
| `app/Jobs/Invupos/UploadSalesGeneralDiaryIntuitJob.php:97` | `generateReference($prefix, $org, $date)` |
| `app/Jobs/Invupos/CreateCreditNotesSummaryJob.php:198` | `generateReference($prefix, $org, $date)` |
| `app/Jobs/Invupos/CreateJournalEntrySummaryJob.php:286` | `generateReference($org, $date)` |

**Verificado en la BD:** `SHOW COLUMNS FROM organizations LIKE 'name'` → vacio.
El nombre real existe (`Organization::$fillable` incluye `nombre`).

Tambien se corrigieron 3 comandos de diagnostico con el mismo bug latente
(`ValidateLightspeedCreditNoteFix`, `RunJournalEntrySummaryCommand`,
`FindPurchaseTables`) y 3 `Log::info` de jobs que registraban
`organization_name` (siempre `null`).

> **Los References ya existentes NO cambian.** Solo los futuros. Los asientos
> viejos conservan su Reference (a veces con doble guion) y siguen
> exportandose con el mismo valor, porque el idempotencia se evalua contra
> lo que ya esta en Zoho.

##### 17.0.23 F19 — D12: `config/zoho.php` + `currency_id` real

**Creado `config/zoho.php`.** Antes no existia, asi que
`config('zoho.currency_id', 'USD')` caia siempre al default `'USD'`, que
Zoho **rechaza**: `currency_id` es un **ID numerico**, no el codigo de la
moneda.

`ZohoInvoiceTransformer::resolveCurrencyId()` ahora:

1. Resuelve por codigo contra `GET /settings/currencies` (default `USD`).
2. Si no hay coincidencia, usa la **moneda base** de la organizacion.
3. Si no, usa la primera moneda.
4. Como ultimo recurso, el `zoho.currency_id` del config (fallback manual).

Los custom fields (`cufe`, `tipo_doc`) tambien se corrigieron: el config
solo guarda el ID como **override**; por defecto se resuelven por
**`api_name`** contra `GET /settings/preferences` (modulo `invoice`), que es
lo que ya hacia `ZohoFeBillTransformer` para el modulo `bill`.

##### 17.0.24 F19 — D13: `resolveItbmsTaxId()` por PORCENTAJE real

`ZohoInvoiceTransformer::resolveItbmsTaxId()` era un stub que devolvia
siempre `null`. La auditoria de los datos reales revelo **tres** hallazgos:

**1. `dTasaITBMS` NO es un porcentaje, es un CODIGO.**

| Valor | Significado | Lineas (org 171) |
|---|---|---|
| `00` | Exento | 1973 |
| `01` | 7% | 221 |
| `02` | 10% | 79 |
| `03` | 15% | 4 |

El codigo **no es confiable**: hay **446 lineas con codigo `00` que si tienen
ITBMS del 7%** (lineas de venta de productos con tasa real pero codigo
`00`). Resolver por el codigo aplicaria el impuesto equivocado.

**2. `dValTotItem` INCLUYE el ITBMS.** Verificado con la aritmetica del FE:
`rate * quantity` coincide con `dValTotItem` en solo el 62% de las lineas
con tasa, pero con `dValTotItem - dValITBMS` coincide en el **98%**.

**3. La formula del subtotal es `(dPrUnit - dPrUnitDesc) * dCantCodInt`**
(verificada en 2218/2258 lineas de la org 171, 1337/1391 de la org 90,
48/48 de la org 176). `dPrUnitDesc` es el **descuento unitario**.

Por eso el impuesto se resuelve por el **porcentaje real calculado**:

````
pct = dValITBMS / (dValTotItem - dValITBMS) * 100
````

y se busca el tax de `GET /settings/taxes` cuyo `tax_percentage` coincida
(exacto, o dentro de la tolerancia `zoho.tax_percentage_tolerance` = 0.5,
porque los importes vienen redondeados a 2 decimales: el 7% real se
calcula como 6.96% o 7.03%).

> **Mismo bug en `ZohoFeBillTransformer`:** su `resolveItbmsTaxId()` hacia
> `(float) '01'` = `1.0`, que **nunca** coincide con 7/10/15, y caia al
> fallback *"primer tax activo"* — aplicando un impuesto **arbitrario** a
> lineas exentas. Corregido con la misma logica.

##### 17.0.25 F19 — Semantica de `line_items` (verificada contra la API real)

Sonda controlada contra la API de Zoho Books (org `939361259`, 2 facturas
draft creadas y eliminadas; 0 facturas quedaron):

| Caso | Enviado | Zoho devolvio |
|---|---|---|
| A (consistente) | `rate=10 qty=3 item_total=30` | `item_total=30` |
| B (inconsistente) | `rate=10 qty=3 item_total=27` | **`item_total=30`** |

> **Zoho IGNORA el `item_total` enviado y recalcula `rate * quantity`.**

Consecuencia: el `rate` debe ser el **precio neto unitario** (con el
descuento aplicado), no el precio de lista. Si se mandara `dPrUnit` sin
descontar, la linea quedaria inflada.

Ademas, como el impuesto va como `tax_id` y lo calcula Zoho, el
`item_total` debe ser el **subtotal** (sin ITBMS): si se mandara
`dValTotItem` (que ya lo incluye), Zoho sumaria el impuesto **dos veces**.

Aplicado en **ambos** transformers (`ZohoInvoiceTransformer` y
`ZohoFeBillTransformer`):

| Campo | Valor nuevo | Razon |
|---|---|---|
| `rate` | `dPrUnit - dPrUnitDesc` | Precio neto unitario (Zoho recalcula el importe) |
| `item_total` | `dValTotItem - dValITBMS` | Subtotal: el impuesto va como `tax_id` |
| `tax_id` | Por porcentaje real | `dTasaITBMS` es un codigo, no un porcentaje |

##### 17.0.26 F19 — D1: columna `zoho_account_id` en `Chart_Exp`

`AccountId` es un `varchar(20)` que segun haya codigo o no guardaba el
`account_code` (`1103`) o el `account_id` de Zoho (`88754000000000370`),
**mezclando ambos formatos en la misma tabla**. La org 176 tenia 131 filas:
59 con codigo, 32 con ID de Zoho.

**Correccion:** dos columnas nuevas que separan los dos conceptos.

| Columna | Contenido | Tipo |
|---|---|---|
| `zoho_account_id` | El `account_id` real de Zoho (el que exigen los endpoints) | `varchar(40)` |
| `zoho_account_code` | El `account_code` | `varchar(40)` |

`AccountId` **mantiene su comportamiento historico** (codigo si existe, si
no el ID) para no romper a los consumidores existentes.

Aplicado en:

- `app/Models/stubs/Chart_Exp.sql.stub` (organizaciones nuevas).
- `app/Models/ChartExp.php` (`$fillable`).
- `app/Services/Zoho/ZohoChartOfAccountsImporter.php`: la busqueda de
  duplicados ahora prioriza `zoho_account_id`; si la organizacion aun no
  tiene la columna, el payload la omite para que el INSERT/UPDATE no falle.

**Migracion multi-tenant ejecutada** con el comando oficial
`db:add-column-to-organizations-table`: 10 de las 11 organizaciones con
`Chart_Exp` quedaron con las columnas (la 11va, `db_15570208122021_26`, no
tiene la tabla `Chart_Exp`).

> **Las columnas quedan vacias hasta la proxima importacion del plan de
> cuentas.** La org 176 (la unica con datos y con el problema D1) tiene el
> token **vencido** y su `refresh_token` devuelve `invalid_client`, asi que
> hace falta **re-autorizar** la conexion 53 en la UI para poder reimportar.
> La org 208 (token valido) **no tiene** la tabla `Chart_Exp`.

##### 17.0.27 F19 — Webhook `journalentries.create`

Nueva capacidad en `app/Services/Webhook/WebhookCapabilities.php` para el
servicio `zoho-self-client`:

| Campo | Valor |
|---|---|
| `operation` | `journalentries.create` |
| `method` | `importJournalFromWebhook` |
| `events` | `facturacion_emitida`, `facturacion_importada` |

`ZohoSelfClientService::importJournalFromWebhook()` es la fachada: resuelve
la organizacion y su conexion de Zoho, y delega a
`ZohoGjeJournalImporter` (que agrupa los asientos por `Reference` y crea
un journal por resumen diario).

Payload esperado:

````json
{
  "organization_id": 195,
  "reference": "vta-CORTE-195-260731",
  "transaction_id": 12345
}
````

`reference` y `transaction_id` son opcionales: si no viene ninguno, se
procesan **todos** los asientos pendientes (`ZohoExport = false`).

> **Deuda preexistente detectada (ajena a F19):** el catalogo de webhooks
> tiene **16 operaciones** que apuntan a metodos que nunca se
> implementaron (`updateBill`, `importChartOfAccounts`, `createContact`,
> `createPurchaseOrder`, y todas las de acicloud/quickbooks/shopify/
> lightspeed/xero). El dispatch falla en runtime con *"Metodo no existe"*.
> El test `WebhookCapabilitiesJournalEntriesTest` lo documenta y valida
> que las capacidades **nuevas** si sean correctas.

##### 17.0.28 F19 — D3 ampliado: los 46 usos restantes de `->name`

La primera pasada de D3 (17.0.22) busco `$org->name`, pero el bug estaba
en **cualquier** variable que apuntara a un modelo `Organization`. Al
buscar `$organization->name`, `$orgActive->name`, etc., aparecieron **46
usos mas en 30 archivos**.

**Verificado en runtime:**

```
nombre   : 'HONEY BADGER LEADGEN CORP'
name     : NULL
tradename: NULL
```

El modelo `Organization` **no tiene** accessor `name` (sus `$appends` son
`type_contribution_name`, `province_name`, `district_name`,
`corregimiento_name`), asi que `$organization->name` es siempre `null`.

Impacto real (no solo cosmetico):

| Archivo | Impacto |
|---|---|
| `app/Services/AlanubeDomService.php:591-592` | **`companyName` y `tradename` de la emision fiscal** caian al default `'EMPRESA'` / `null` |
| `app/Jobs/IssueMassInvoicesJob.php:194` | El `organizationName` de la emision masiva era `''` |
| `app/Jobs/DeleteFeInvoicesByFilterJob.php`, `DeleteInvoicesByFilterJob.php` | `organizationName` caia al id |
| `app/Jobs/Pac/DownloadPacFileJob.php`, `ImportXMLAccordingToCreationDateJob.php` | La notificacion a super admins mostraba `Organizacion {id}` |
| 25 comandos de consola | Mensajes y logs con el nombre vacio |

Todos corregidos a `->nombre`. El diff es mecanico (47 lineas en 31
archivos) y solo cambia `name` por `nombre`.

> **Todos los usos verificados** de que la variable sea del modelo
> `Organization`: en cada caso el objeto se usa ademas con `->id` y/o
> `->database`, que si existen, y `AlanubeDomService::buildSender()` tiene
> el typehint `Organization $organization`.

**Total de tests: 163** (122 previos + 41 nuevos de F19).

##### 17.0.29 F19 — P19: auditoría de las organizaciones candidatas

P19 era el bloqueo para validar el flujo A en vivo: de las **32** configs
InvuPOS `api_type='sale'`, **ninguna** tenia conexion `zoho-self-client`.

| Org | Config InvuPOS | BD | GJE pendientes | Conexion Zoho | Token |
|---|---|---|---|---|---|
| **195** CORTE ARGENTINO | id 57 (`docucenter`) | `db_15561668622015_39` | 1 | **no** | — |
| 95 ARTLAB STUDIOS | id 34 (`docucenter`) | `db_20418251746502_35` | **no existe** | no | — |
| 80 HARPOK | id 27 (`invupos`) | `db_15565049322017_04` | 4 | no | — |
| 131 HARPOK MARBELLA | id 44 (`invupos`) | `db_15565049322017_01` | 2 | no | — |
| 209 | — | `db_15578017222026_25` | 25 | no | — |
| **176** OSANIC | **ninguna** | `db_24299411809069_01` | 4 | **si** (conn 53) | **EXPIRADO** |
| 208 HONEY BADGER | **ninguna** | `db_15571993122022_51` | 0 | si (conn 62) | **VALIDO** |

**Conclusion:** la org 176 es la unica con GJE pendiente **y** conexion
Zoho, pero su token esta vencido y el `refresh_token` devuelve
`invalid_client` (revocado): hay que **re-autorizar** la conexion 53 desde
la UI. Las orgs 104 y 121 (con token valido) **no tienen** config de
InvuPOS ni tablas GJE.

> La validacion se hizo en la **org 208** (token valido) creando una config
> de InvuPOS temporal y las tablas GJE de prueba. Todo se limpio al final.

**El `GL_Account` es el punto de friccion real.** La cascada de resolucion
(§4.1) exige coincidencia **exacta** de `account_code`:

| Codigo local | En el CoA de Zoho | Resultado |
|---|---|---|
| `1101-01` (con guion) | si | resuelve |
| `4000` (plano) | el CoA tiene `4000-01` | **no resuelve** |

El `GL_Account` del panel InvuPOS es **texto libre** capturado por el
operador, y los catalogos usan convenciones de codigo distintas (plano vs
con guiones). Por eso el hotelero debe capturar el codigo **tal como
aparece** en Zoho, o usar el panel de mapeo (`zoho_account_maps`).

##### 17.0.30 F19 — Validacion en vivo del flujo A (y el bug multi-tenant)

**Montaje de la prueba** (todo revertido al final):

| Paso | Detalle |
|---|---|
| Asiento | 4 lineas balanceadas (dr 110, cr 110) en `GJE_Header_Imp`/`GJE_Detail_Imp` de la org 208, con `GL_Account` que **si** existen en Zoho (`1101-01`, `4101-04`, `1101-02`, `4101-05`) |
| Config | `configuration_invupos_organizations` para la org 208: `api_type='sale'`, `create_summary=1`, `write_zoho_books=1`, `how_write_zoho_books='generaljournal'` |
| Ejecucion | El job, de forma **sincrona** (sin cola, sin workers) |

**Primer intento: FALLO.** El journal se creo en Zoho
(`1270692000000317001`) pero el asiento local nunca se marco como
exportado:

````
SQLSTATE[42S02]: Table 'docucenter.GJE_Header_Imp' doesn't exist
  at ZohoGjeJournalImporter.php:378  (markFailed)
  at ZohoGjeJournalImporter.php:271
````

**Causa raiz (rastreada paso a paso):**

````
BD principal (docucenter)
  └─> resolver->resolve('1101-01')
        └─> ZohoAccountMap::findFor()      <-- lee zoho_account_maps
              └─> new ZohoAccountMap()
                    └─> __construct() -> setDefaultConnection()  <-- CAMBIA la BD
        └─> getCachedChartOfAccounts()      <-- deja la BD en la principal
  └─> markExported()                        <-- UPDATE GJE_Header_Imp
        └─> escribe en la PRINCIPAL (no existe) -> ERROR
````

`ZohoAccountMap::__construct()` llama a `setDefaultConnection()` porque la
tabla `zoho_account_maps` vive en la principal (no es multi-tenant), pero
**nunca restaura** la BD. Es la misma trampa que documentada en el flujo B
(§17.0.11), aqui en su version del flujo A.

**Fix aplicado (3 partes):**

| Archivo | Cambio |
|---|---|
| `app/Models/ZohoAccountMap.php` | `findFor()` reapunta a la principal, lee y **restaura** la BD original |
| `app/Services/Zoho/ZohoAccountResolver.php` | `persistMapping()` reapunta a la principal, escribe y **restaura** |
| `app/Services/Zoho/ZohoGjeJournalImporter.php` | Nuevo `useTenant()`: reapunta al tenant antes de `fetchHeaders()`, `markExported()` y `markFailed()`. La BD del tenant se resuelve en `forConnection()` desde la fila `organizations` |

**Resultados verificados en Zoho (org `939361259`):**

| Verificacion | Resultado |
|---|---|
| Journal creado | `1270692000000319001`, `reference_number=PRUEBA-ZOHO-A-001`, `journal_date=2026-10-30`, `journal_type=both` |
| Notas | `Asiento 900001 - PRUEBA-ZOHO-A-001` (formato de §6.4) |
| `line_items` | **4** lineas, con las 4 cuentas correctas de Zoho |
| Signos | `100.00 debit` / `90.00 credit` / `10.00 debit` / `20.00 credit` |
| Cuentas | `Caja General` (`1270692000000100981`), `Ingresos Hotel Oasis` (`1270692000000101176`), `Caja Chica Operación` (`1270692000000100985`), `Otros Ingresos` (`1270692000000101179`) |
| Estado local | `ZohoExport=1`, `ZohoJournalId=1270692000000319001`, `ZohoExportError=NULL` |
| **Idempotencia** | Al resetear el asiento y re-ejecutar: **mismo `journal_id`**, **1 solo journal** en Zoho (total 122 = 121 + 1) |
| **Fail-fast** | Con una linea `GL_Account='9999-99'` (inexistente): error explicito (`No se pudieron resolver 1 cuenta(s)...`) y **0 journals** creados en Zoho |

**Limpieza final verificada:**

| Recurso | Estado |
|---|---|
| Journals en Zoho | **121** (los 121 pre-existentes, ninguno creado hoy) |
| `GJE_Header_Imp` / `GJE_Detail_Imp` en la org 208 | **eliminadas** (no existian antes de la prueba) |
| Config InvuPOS de la org 208 | **eliminada** |
| `zoho_account_maps` | **0 filas** |

**Total de tests: 170** (163 previos + 7 nuevos del fix multi-tenant).

> El test `ZohoGjeJournalImporterTenantTest` es una **regresion real**: sin
> el fix fallan **6 de 7** tests; con el fix pasan los 7.

##### 17.0.31 F19 — Activacion del modulo de CloudBeds por organizacion

CloudBeds es una **aplicacion del modulo de conexiones**: la conexion
(`application = 'cloudbeds'`) guarda el token OAuth, la propiedad
(`property_id`) y los **catalogos cacheados** (`cloudbeds_room_types_cache`,
`cloudbeds_internal_tx_codes_cache`).

Verificado en la conexion 61 (org 208):

| Setting | Valor |
|---|---|
| `client_id` / `client_secret` / `scope` | OAuth de CloudBeds |
| `property_id` / `property_name` | `256244` / "Oasis Hotel" |
| `cloudbeds_room_types_cache` | 8 tipos de habitacion |
| `cloudbeds_internal_tx_codes_cache` | 72 internal transaction codes |

A diferencia de InvuPOS (que tiene credenciales en la conexion **y**
configuracion en dos tablas mas: `configuration_invupos_organizations` +
`import_invupos_settings`), CloudBeds solo necesita **una** tabla propia
para la parte contable: `import_cloudbeds_settings`.

**Lo que faltaba:**

| Pieza | Estado antes |
|---|---|
| Columna `feature_cloudbeds` en `organizations` | No existia |
| Toggle en `/admin/organization_plans` | No existia |
| Entrada en `organizationFeatures` | No existia |
| Entrada en `getSettingsMenuConfiguration()` (menu lateral) | No existia |
| **Panel de CUENTAS** | No existia (el panel de F18 mezclaba cuentas y destino Zoho) |
| Ruta de cuentas | No existia |

**Implementacion:**

| # | Archivo | Cambio |
|---|---|---|
| 1 | `database/migrations/2026_10_30_000001_add_feature_cloudbeds_to_organizations_table.php` | Columna `feature_cloudbeds` (boolean, default false, `after('feature_fikable')`). La tabla `organizations` es **solo de la BD principal** (no multi-tenant): una sola operacion |
| 2 | `app/Models/Organization.php` | `feature_cloudbeds` en el docblock, `$fillable` y los casts |
| 3 | `app/Http/Livewire/Admin/Organization/PlanManagement.php` | `availableFeatures['feature_cloudbeds'] = 'Sistema CloudBeds'` |
| 4 | `resources/views/livewire/admin/organization/plan-management.blade.php` | Columna y toggle (icono `fa-hotel`) + badge "CloudBeds" en Sistemas Activos |
| 5 | `app/Traits/OrganizationAccessControl.php` | `'setting.extraction.cloudbeds' => 'cloudbeds'` y `'setting.accounts.cloudbeds' => 'cloudbeds'`, mas las 2 entradas del menu |
| 6 | `routes/web.php` | `setting.accounts.cloudbeds` -> `Setting\ImportCloudbeds` |
| 7 | `app/Http/Livewire/Setting/ImportCloudbeds.php` | **Nuevo**: panel de CUENTAS (granularidad, `glSalesAccount`, `itbmsAccount`, `arAccount`, buckets de transaction codes y room types) |
| 8 | `resources/views/livewire/setting/import_cloudbeds.blade.php` | **Nuevo**: vista del panel de cuentas |

> El panel de F18 (`Setting\Cloudbeds`) se queda como panel de
> **integracion** (`setting.extraction.cloudbeds`): administra el destino
> Zoho (`write_zoho_books` / `how_write_zoho_books`). El panel de cuentas
> escribe **solo** el bloque `accounts` de la misma tabla y hace
> `array_merge` con lo que ya habia, para no pisar el destino Zoho.

**Verificado en vivo (org 208):**

| Verificacion | Resultado |
|---|---|
| Migracion | `feature_cloudbeds tinyint(1) NOT NULL DEFAULT 0` |
| Toggle del panel | `availableFeatures` incluye `feature_cloudbeds` -> "Sistema CloudBeds" |
| Menu lateral | 2 entradas: "CloudBeds" (`fa-cloud-download-alt`) y "Cuentas CloudBeds" (`fa-money-bill-alt`) |
| Control de acceso | `canAccessConfiguration('setting.accounts.cloudbeds')` -> `false` sin la feature, `true` con ella |
| Panel de cuentas | Carga los catalogos reales: **72 transaction codes**, **8 room types** |
| Guardado | Persiste `accounts`, **descarta las filas vacias** y **no toca** `write_zoho_books` |

**Total de tests: 161** (153 previos + 8 nuevos).

##### 17.0.32 F19 — Opcion A: el DESTINO contable vive en la conexion

La auditoria de §17.0.31 mostro que el panel de integracion (F18) y el de
cuentas (F19) eran **casi el mismo panel duplicado**: 9 de los 11 campos del
primero eran identicos al segundo, y su blade renderizaba todo el bloque de
cuentas (solo que anidado dentro del `@if` de Zoho).

Ademas se descubrio un **bug de perdida de datos**: el `mount()` del panel de
integracion **no cargaba** la configuracion (solo hacia `setCurrentLocale()`),
y su `update()` terminaba con `fill()`. Verificado:

````
Cuentas guardadas (granularidad 1, 3 filas):
  [{"itemCode":"1000",...},{"itemCode":"3000",...},{"itemCode":"8000A",...}]

Tras update SIN cargar las cuentas (estado inicial del componente):
  {"glSalesAccount":null,"itbmsAccount":null,"arAccount":null,
   "use_transaction_type_account":0,"transaction_codes":[],"room_types":[]}
````

**Decision (opcion A):** el DESTINO contable (a que sistema se envian las
facturas) se administra en el **panel de conexiones**, porque la conexion es
la que representa al modulo dentro del sistema (patron de las aplicaciones
nuevas: Booqable, Lightspeed, Xero, CloudBeds).

| Concepto | Donde vive | Quién lo administra |
|---|---|---|
| **Extraccion** (token, propiedad, catalogos) | `connections.settings` | Panel de conexiones |
| **Destino** (enviar a Zoho Books y como) | `connections.settings.write_zoho_books` + `.how_write_zoho_books` | Panel de conexiones |
| **Cuentas** (que cuenta va a cada cosa) | `import_cloudbeds_settings.accounts` | `setting.accounts.cloudbeds` |

**Implementacion:**

| # | Archivo | Cambio |
|---|---|---|
| 1 | `app/Services/Cloudbeds/CloudbedsDestinationService.php` | **Nuevo**: centraliza la lectura y escritura del destino, con fallback a la tabla vieja |
| 2 | `app/Http/Livewire/Admin/Connection/Create.php` | Campos `cloudbeds_write_zoho_books` / `cloudbeds_how_write_zoho_books` + guardado en `settings` |
| 3 | `app/Http/Livewire/Admin/Connection/Update.php` | Idem, mas la carga en `mount()` (hereda del lugar viejo si la conexion no lo tiene) |
| 4 | `resources/views/livewire/admin/connection/_cloudbeds_destination.blade.php` | **Nuevo**: bloque del destino, incluido en create y update |
| 5 | `app/Jobs/Cloudbeds/UploadSalesZohoJob.php` | `isZohoEnabled()` consulta `CloudbedsDestinationService` |
| 6 | `app/Http/Livewire/Setting/Cloudbeds.php` | **Eliminado** (panel de integracion duplicado) |
| 7 | `resources/views/livewire/setting/cloudbeds.blade.php` | **Eliminado** |
| 8 | `routes/web.php` | Se elimino `setting.extraction.cloudbeds` |
| 9 | `app/Traits/OrganizationAccessControl.php` | El mapa y el menu quedan con una sola ruta: `setting.accounts.cloudbeds` |
| 10 | `app/Models/ImportConfigurationCloudbeds.php` | Docblock actualizado: el destino ya no vive aqui |

**Compatibilidad hacia atras:** `CloudbedsDestinationService` consulta
primero la conexion y, si no tiene el dato, cae a
`import_cloudbeds_settings.write_zoho_books`. Las organizaciones configuradas
antes de F19 siguen funcionando.

**Verificado en vivo (org 208, conexion 61):**

| Verificacion | Resultado |
|---|---|
| Guardar el destino | `settings.write_zoho_books = 1`, `settings.how_write_zoho_books = 'transactional'` |
| Leer el destino | `writesToZohoBooks() = true`, `mode() = 'transactional'` |
| Preservacion | `client_id`, `property_id` (256244) y `access_token` intactos |
| Panel de conexiones | `mount()` carga el destino; `update()` lo guarda |
| Compatibilidad | Sin dato en la conexion -> cae a la tabla legacy (verificado `true`) |
| Precedencia | Con dato en la conexion -> gana la conexion sobre la tabla legacy |
| Rutas | Solo `setting/accounts/cloudbeds` (mas el auth/callback de OAuth) |

**Total de tests: 172** (161 previos + 10 del destino + 1 de activacion).

##### 17.0.34 F19 — Bug: la relacion `company` rompia la importacion de CloudBeds

**Sintoma:** una factura de CloudBeds llegaba a `transactions` pero con
`status = failed`, y el error era:

````
SQLSTATE[42S22]: Column not found: 1054 Unknown column 'ZohoExport' in 'INSERT INTO'
(SQL: insert into `Sales_Header_Imp` (..., `ZohoExport`, `ZohoInvoiceId`, `ZohoExportError`, ...))
````

**Causa raiz:** el payload del INSERT evaluaba
`$organization->company->ID_compania`. La relacion `company` es
`Companysession`, cuyo constructor llama a `setDefaultConnection()`
(`app/Models/Companysession.php:73-78`): **al evaluarla, la conexion
cambiaba a la BD PRINCIPAL justo antes del INSERT**.

Lo confuso es que en la BD principal **si existe** una tabla
`Sales_Header_Imp` (la de las facturas electronicas), pero **sin** las
columnas `ZohoExport`/`ZohoInvoiceId`/`ZohoExportError` (que son del
tenant). Por eso el error era "Unknown column" y no "table not found".

Verificado paso a paso:

````
BD tenant:                          db_15571993122022_51
tras SalesHeaderImp::query():        db_15571993122022_51
tras useDatabase(principal):         docucenter
tras TypeDocumentHelper:            docucenter
tras useDatabase(orgDb):             db_15571993122022_51
tras new CustomersImp():             db_15571993122022_51
tras $org->company:                  docucenter   <-- ¡AQUI!
````

> Solo afectaba a las facturas cuyo **cliente era nuevo**: ahi se
> evaluaba la relacion. Las demas fallaban antes por otro motivo, y por eso
> el sintoma parecia aleatorio (3 de 4 facturas pasaban).

**Fix aplicado (3 partes):**

| # | Cambio |
|---|---|
| 1 | Nueva propiedad `$companyId` en el job: el `ID_compania` se resuelve **una sola vez**, al inicio del `handle()`, cuando la sesion esta en la BD principal |
| 2 | Los 3 usos de `$organization->company->ID_compania` del job usan `$this->companyId` |
| 3 | `upsertSalesHeader()` **re-fuerza** `useDatabase($orgDb)` justo antes del `fill()`/`save()`, como red de seguridad |

**Verificado en vivo (org 208, 30-oct):**

| Factura | Antes | Despues |
|---|---|---|
| CB-5023 (Mariano Castellanos, 402.07) | **failed** | **success** |
| CB-5024 (118.80) | success | success |
| CB-5025 (245.30) | success | success |
| CB-5026 (254.55) | success | success |

CB-5023 quedo con **5 lineas**: subtotal 365.50 + ITBMS 36.57 = **402.07**,
que coincide con el `amount` de CloudBeds.

**Nota operativa (no es codigo):** el `scheduler` del contenedor `laravel.test`
**no corre** (el `supervisord.conf` solo levanta `artisan serve`: no hay
`schedule:run` ni `queue:work`). Ademas, el alias de red `mariadb` se perdio
y el scheduler fallo **87 veces** hoy con
`getaddrinfo for mariadb failed`. En produccion hay que verificar que:

| Requisito | Verificar |
|---|---|
| Scheduler | `php artisan schedule:list` + el cron que lo invoca |
| Workers | `php artisan queue:work --queue=cloudbeds` |
| Alias de red | `docker exec <app> getent hosts mariadb` |

> **Ademas:** el comando `cloudbeds:download-invoices` con `--days=0` (el
> default del schedule) importa **solo el dia de hoy**. Las facturas de hoy
> solo entran con esa opcion; con `--days >= 1` el rango es
> `[hoy-N-1, ayer]`.

**Total de tests: 192** (172 previos + 3 del bug + 17 preexistentes re-verificados).

##### 17.0.35 F19 — Pruebas E2E de ambos flujos (una factura + un journal)

Prueba end-to-end real contra la API de Zoho Books (org `939361259`),
usando **una sola factura** y **un solo journal**, y limpiando todo al
final.

**FLUJO B — CloudBeds (factura)**

| Paso | Resultado |
|---|---|
| Destino | `connections.settings.write_zoho_books = 1`, `how_write_zoho_books = 'transactional'` (via `CloudbedsDestinationService`) |
| Cuentas | `glSalesAccount = 4101-04` (Ingresos Hotel Oasis), `itbmsAccount = 2100-01` (ITBMS por Pagar 7%), `arAccount = 1102-08` (Cuentas por Cobrar Hotel Oasis), modo 0 (global) |
| Envío | Job real `UploadSalesZohoJob` con `onlyInvoiceNumber = 'CB-5023'` |
| Factura creada | `1270692000000323002`, `invoice_number = CB-5023`, cliente **Mariano Castellanos**, **USD**, `status = draft` |
| Totales Zoho | `sub_total 365.50` + `tax 36.55` = **`total 402.05`** |
| Line items | 5 lineas con `item_total` 76.50 / 72.25 x4, `tax_percentage = 10` |
| Item creado | `CBTC-1000` -> `1270692000000327001` |
| Estado local | `ZohoExport = 1`, `ZohoInvoiceId = 1270692000000323002` |

> **El ITBMS es 10%, no 7%.** Verificado: `76.50 x 10% = 7.65` exacto
> (el ITBMS de hospedaje de Panama es 10%). El `resolveTaxId()` del
> transformer calcula `Itbms / Sub_Total * 100` = 10.00% y casa con el tax
> `10%` de Zoho (`1270692000000096026`).
>
> La diferencia de **0.02** entre `402.05` (Zoho) y `402.07` (CloudBeds)
> es el redondeo del ITBMS: CloudBeds lo calcula sobre el neto y Zoho
> sobre el subtotal, linea por linea.

**FLUJO A — InvuPOS (journal)**

| Paso | Resultado |
|---|---|
| Organizacion | 208 (la unica con conexion Zoho con token valido; la 176 tiene el `refresh_token` revocado) |
| Montaje | Tablas `GJE_Header_Imp`/`GJE_Detail_Imp` en la org 208 + **un** asiento de 2 lineas balanceadas |
| Config | `configuration_invupos_organizations` con `create_summary=1`, `write_zoho_books=1`, `how_write_zoho_books='generaljournal'` |
| Envío | Job real `UploadSalesGeneralDiaryZohoJob` |
| Journal creado | `1270692000000331001`, `reference_number = PRUEBA-E2E-A-001`, `journal_type = both`, `notes = "Asiento 900002 - PRUEBA-E2E-A-001"` |
| Line items | 2 lineas: **Caja General** 100.00 `debit` + **Ingresos Hotel Oasis** 100.00 `credit` |
| Estado local | `ZohoExport = 1`, `ZohoJournalId = 1270692000000331001` |
| **Idempotencia** | Al resetear el asiento y re-ejecutar: **mismo `journal_id`**, **1 solo journal** en Zoho |

**Limpieza final verificada**

| Recurso | Estado |
|---|---|
| Zoho | `invoices 0`, `items 0`, `contacts 99`, `journals 100`, `bills 100` (sin cambios) |
| BD local | Tablas GJE de la org 208 **eliminadas**, config de InvuPOS **eliminada**, mapeos **0** |
| `zoho_account_maps` / `cloudbeds_item_maps` | **0 filas** |

> Se dejo `write_zoho_books = 1` en la conexion 61: es configuracion
> valida de produccion (sin ella el flujo B no envia nada).

**Conclusión: ambos flujos funcionan end-to-end.**

##### 17.0.33 F19 — Icono del menu: `fa-hotel` no existe en el proyecto

El menu lateral de Settings usa iconos de **FontAwesome 5** (subset de **903
clases** en `public/assets/admin/css/icons/font-awesome/css/fontawesome-all.css`).

El icono de hotel (`fa-hotel`) **se agrego en FontAwesome 6**: en la version
del proyecto **no existe**, por lo que la entrada de CloudBeds salia **sin
icono**.

| Icono | Estado |
|---|---|
| `fas fa-hotel` | **NO EXISTE** (FontAwesome 6) |
| `fas fa-bed` | **EXISTE** (FontAwesome 5) |

**Correcciones aplicadas (3):**

| Ubicacion | Cambio |
|---|---|
| `app/Traits/OrganizationAccessControl.php` | `setting.accounts.cloudbeds` -> `fas fa-bed` |
| `resources/views/livewire/admin/organization/plan-management.blade.php` | `feature_cloudbeds` -> `bed` (en el mapa de iconos del toggle) |
| `resources/views/livewire/admin/connection/update.blade.php` | 2 usos preexistentes de `fas fa-hotel` -> `fas fa-bed` |

**Auditoria completa del proyecto (verificada con python sobre el CSS):**

La libreria tiene solo 903 clases, y hay **~20 iconos rotos preexistentes**
en vistas que **no** son de este trabajo: `fa-refresh`, `fa-file-invoice`,
`fa-cash-register`, `fa-store`, `fa-robot`, `fa-wallet`, `fa-memory`,
`fa-gas-pump`, `fa-user-tie`, `fa-cloud-slash`, `fa-drafting-compass`,
`fa-file-csv`, `fa-money-bill-wave`, `fa-infinity`, `fa-external-link`,
`fa-small`.

> **Preexistente, fuera del alcance de F19.** Se documentan para que quede
> registrado. `fa-file-invoice` (el icono del toggle "FE" en
> `/admin/organization_plans`) y `fa-cash-register` (el de "Invupos") son los
> mas visibles.

**Como verificar un icono antes de usarlo:**

````bash
python3 -c "
import re
css = open('public/assets/admin/css/icons/font-awesome/css/fontawesome-all.css', encoding='utf-8', errors='replace').read()
print('fa-bed' in set(re.findall(r'\.(fa-[a-z0-9-]+)', css)))
"
````

> Ojo: `grep` no sirve con el CSS minificado (esta todo en una sola linea);
> hay que usar `re.findall` sobre el CSS sin minificar.

### 17.1 Lo que YA está listo

| Recurso | Estado verificado |
|---|---|
| **Scope de CloudBeds** | `read:payment` concedido (conexión 61, org 208). Accounting API responde 200 |
| **Datos de CloudBeds importados** | **401 facturas** (`origin='cloudbeds'`) + 824 líneas en `db_15571993122022_51` (org 208). Facturas `CB-4797`…`CB-4801` |
| **Scope de Zoho** | `ZohoBooks.fullaccess.all` → **incluye `ZohoBooks.accountants.CREATE`/`.READ`** → **R1 RESUELTO** |
| **Token de Zoho** | El `access_token` almacenado está **vencido (401)**, pero el **refresh funciona** (`POST /oauth/v2/token` → 200). `ZohoSelfClientService::getValidAccessToken()` ya lo hace |
| **Org de Zoho** | `939361259` = **"Honey Badger Leadgen Corp"** (mismo negocio que CloudBeds) |
| **Plan de cuentas de Zoho** | **193 cuentas**, **154 con `account_code`** (80%) |
| **Cuentas de ingreso** | 35 `income` + 8 `other_income`. Ejemplos: `4101` Ingresos, `4101-04` Ingresos Hotel Oasis, `4101-01` Ingresos Alimentos |
| **Cuentas de AR** | 9 `accounts_receivable`: `1102-05/06/07/08` (POS Sama/Padrino/Tapeo/Hotel Oasis), `1102-09`, `1102-50` → **P7 tiene respuesta natural** |
| **Impuestos de Zoho** | `10%` → `tax_id 1270692000000096026`, `7%` → `1270692000000096022` |
| **Contactos en Zoho** | **99** (el flujo B reutiliza `searchCustomerByName`) |
| **Items en Zoho** | **0** → confirma que hay que crearlos (F14) |

#### 17.2 BLOQUEO 1 — Las orgs de CloudBeds y Zoho son DISTINTAS ✅ RESUELTO

> **✅ RESUELTO (2026-10-28).** Se aplicó la **opción A**: la conexión
> Zoho (id 62) se movió de la org 210 a la **org 208**, que ya tiene la base
> de datos y los datos importados. Ver §17.7.

```
CloudBeds  → conexión 61  → organization_id = 208  → HONEY BADGER LEADGEN CORP
                                       → database = db_15571993122022_51  ✅
Zoho Books → conexión 62  → organization_id = 208  → HONEY BADGER LEADGEN CORP
                                       → database = db_15571993122022_51  ✅  (movida)
```

> **La org 208 no tiene conexión Zoho, y la org 210 no tiene base de datos
> ni datos importados.** El plan asumía (§4.8.2) que la org del módulo CloudBeds
> y la org de Zoho eran la misma. **No lo son.**
>
> **Esto rompe el flujo B de punta a punta** en su forma actual: el job lee
> `Sales_Header_Imp` del tenant de CloudBeds (org 208) y debe enviar a la org
> Zoho conectada a **otra** organización (210).
>
> **El plan ya lo contempla** (§4.8.2: *"El destino de un `Connection`
> CloudBeds es 1:1 con su `organization_id`"*), pero eso asumía que ambas
> conexiones cuelgan de la misma org. **Hay que decidir:**

| Opción | Descripción | Implicación |
|---|---|---|
| **A. Mover la conexión Zoho a la org 208** | `UPDATE connections SET organization_id = 208 WHERE id = 62` | **La más limpia.** La org 208 ya tiene BD, token CloudBeds y 401 facturas. La 210 quedaría huérfana (5 orgs sin BD ya existen: 29, 33, 197, 198, 210) |
| **B. Crear conexión Zoho en la org 208** | Nueva conexión con el mismo `client_id` | Duplica credenciales. La org 210 sigue sin BD |
| **C. Cross-org en el job** | El job de la org 208 usa la conexión Zoho de la org 210 | **Frágil**: el `zoho_account_maps` se keyea por `organization_id` (208) y el token es de 210. Hay que separar "org de datos" de "org de Zoho" |

> **Recomendación: A.** Es una corrección de **datos**, no de código, y deja el
> modelo del plan intacto. **✅ Aplicada — ver §17.7.**

#### 17.3 BLOQUEO 2 — La org 210 no tiene base de datos

5 orgs están sin BD: `29`, `33`, `197`, `198`, `210`. Ninguna puede ser
tenant de trabajo.

> **No bloquea el flujo B si se aplica la opción A** (el tenant es la org 208).
> Pero **sí bloquea el flujo A**: el job de InvuPOS necesita una org con
> InvuPOS **y** conexión Zoho, y hay **0** (32 configs `api_type='sale`,
> ninguna cruzada con Zoho).

#### 17.4 El flujo A (InvuPOS) no tiene org de prueba

| Verificado | Valor |
|---|---|
| Configs InvuPOS `api_type='sale'` | **32** |
| De esas, con conexión `zoho-self-client` | **0** |
| Conexiones Zoho totales | 5 (orgs 104, 106, 121, 176, 210) |
| **Cruce InvuPOS × Zoho** | **ninguno** |

> **El flujo A se puede implementar y probar** (F1-F12 no dependen de datos
> reales), pero **no se puede validar end-to-end** hasta que:
> 1. Una org con InvuPOS tenga conexión Zoho, **y**
> 2. Esa org tenga el `GL_Account` mapeado.
>
> Los candidatos son las orgs con InvuPOS que también son hoteleras
> (95, 195 según §E1, que hoy van a ACI Cloud). **Requiere decisión del
> usuario** (P19).

#### 17.5 Las claves contables NO calzan con los internalCodes de CloudBeds

Verificado contra las 193 cuentas de Zoho (`939361259`):

| `internalCode` (CloudBeds) | Match exacto en `account_code` de Zoho |
|---|---|
| `1000` (tarifa de habitación) | **NINGUNO** |
| `8000` (IVA) | **NINGUNO** |
| `8100` (fee) | **NINGUNO** |
| `3000` (addon) | **`PATRIMONIO`** ⚠️ (colisión semántica: no es un addon) |
| `9000` / `9100` (pago) | **NINGUNO** |

> **Confirma el §4.1**: el match automático `source_key → account_code` **no
> funciona**. El mapeo **tiene que ser manual** en `zoho_account_maps`.
>
> **⚠️ La colisión de `3000` → `PATRIMONIO` es un peligro real**: la cascada
> (§4.1, paso 2) haría match **automático y equivocado**. El resolver
> **debe exigir coincidencia exacta de código Y validar el tipo de cuenta**
> (`income` para ingresos, `expense` para gastos, etc.), no solo el código.
>
> **El mapeo manual que hace falta en esta org** (a confirmar por el hotel):

| `internalCode` | `group` | Cuenta de Zoho candidata |
|---|---|---|
| `1000` | `ROOM_REVENUE_RATE` | `4101-04` *Ingresos Hotel Oasis* |
| `8000` | `TAX` | la cuenta de IVA (a definir; el `tax_id` de Zoho ya calcula el 10%) |
| `8100` | `FEE` | `8100`-equivalente de Zoho (a definir) |
| `3000` | `ADDON` | `4101-01` *Ingresos Alimentos* o `4101-05` *Otros Ingresos* |
| `9000`/`9100` | `PAYMENT` | cuenta de caja/banco (`1101-01` *Caja General*, `1101-02` *Caja Chica*) |

#### 17.6 Corrección de seguridad en la cascada §4.1

El paso 2 de la cascada ("match exacto `source_key` = `account_code`") **debe
incorporar el tipo de cuenta esperado**:

````
resolve(source_key, expected_type):
  1. zoho_account_maps            → coincidencia exacta (fuente de verdad)
  2. account_code == source_key   → SOLO si account_type == expected_type
  3. account_name == source_key   → SOLO si account_type == expected_type
  4. sin coincidencia             → fail-fast
````

> Sin el paso de tipo, `3000` resolvería a `PATRIMONIO` (un `equity`) cuando
> debería ser un ingreso.



#### 17.7 Resolución del Bloqueo 1 (ejecutado 2026-10-28)

**Acción aplicada:** mover la conexión Zoho a la org que tiene BD.

````sql
UPDATE connections
   SET organization_id = 208,
       name = 'HONEY BADGER LEADGEN CORP - ZOHO BOOKS'
 WHERE id = 62;
````

**Precondiciones verificadas antes de aplicar:**

| Verificación | Resultado | Lectura |
|---|---|---|
| La org 210 tiene datos que dependan de la conexión | **No**: 0 usuarios, 0 `databases`, 0 configs de InvuPOS, 0 QB, 0 transacciones, 0 webhooks, 0 PAC, 0 tokens | Solo 1 fila en `organizations_user` |
| La org 208 tiene BD y datos | **Sí**: `db_15571993122022_51`, 1 usuario, 1 `databases`, **3916 transacciones**, 401 facturas CloudBeds | org activa |
| Otras orgs sin BD (patrón preexistente) | 5: `29`, `33`, `197`, `198`, `210` | La 210 no es un caso único |

**Respaldo:** `backups/zoho-org-fix-20261028/` con el dump de `connections` (61, 62)
y `organizations` (208, 210).

**Validación end-to-end** (con `ZohoSelfClientService` real, desde la app):

| Llamada | Resultado |
|---|---|
| `Connection::where('application','zoho-self-client')->where('organization_id',208)` | **ID 62 encontrada** (patrón canónico de §4.8) |
| `getValidAccessToken()` | **OK** (refresh automático) |
| `GET /organizations` | 1 org → **"Honey Badger Leadgen Corp"** (`939361259`) |
| `GET /chartofaccounts` | **193 cuentas** |
| `GET /settings/taxes` | 2 (10% → `1270692000000096026`, 7% → `...96022`) |
| `GET /items` | 0 (confirma F14: hay que crearlos) |
| `GET /contacts` | 99 |

> **Estado final:** las 2 conexiones de la org 208 coexisten sobre el mismo
> tenant (`db_15571993122022_51`):
>
> | id | application | org | nombre |
> |---|---|---|---|
> | 61 | `cloudbeds` | 208 | CLOUDBEDS HONEY BADGER |
> | 62 | `zoho-self-client` | 208 | HONEY BADGER LEADGEN CORP - ZOHO BOOKS |
>
> La org 210 queda **sin conexiones y sin BD**, igual que otras 4 orgs (29, 33,
> 197, 198). No se borra: puede que sirva para un hotel futuro.

##### 17.0.36 F19 — Solo se envian a Zoho las facturas de CloudBeds ya emitidas

El job B enviaba a Zoho **toda** factura de CloudBeds pendiente (`origin =
'cloudbeds' AND ZohoExport = false`), sin mirar si estaba o no emitida
fiscalmente contra el PAC.

**Auditoria del modulo de Einvoices (como marca "emitida"):**

`EzeeIssued` es la bandera de "emitido fiscalmente" del sistema. Se marca en
el modulo de Einvoices en el momento en que el PAC devuelve el CUFE:

| Ubicacion | Que marca |
|---|---|
| `app/Http/Livewire/Admin/Einvoice/CreateFast.php:1826` | `EzeeIssued = 1` + `intuit_extracted_cufe` + `fiscal_document_number` |
| `app/Http/Livewire/Admin/Einvoice/CreateFastJob.php:2551` | idem |
| `app/Http/Livewire/Admin/EinvoiceDom/Create.php:711, 1017` | idem (documentos organicos) |
| `app/Http/Livewire/Admin/Ezee/Create.php:926, 1015, 1106` | idem |

Y es el criterio que ya usa el sistema para seleccionar lo emitido:

| Ubicacion | Filtro |
|---|---|
| `app/Http/Livewire/Admin/Einvoice/Read.php:1358` | `emissionFilter === 'issued'` -> `EzeeIssued = 1` |
| `app/Http/Livewire/Admin/Einvoice/Read.php:1091, 1161, 1204` | seleccion masiva: solo `EzeeIssued != 1` |
| `app/Http/Livewire/Admin/Reports/MassEmissionMonitor.php:174` | pendientes de emitir: `EzeeIssued = false` |

**Estado real en el tenant 208 (`db_15571993122022_51`):**

| Columna | Valor en las 416 facturas de CloudBeds |
|---|---|
| `EzeeIssued` | `0` (las 416) |
| `fiscal_document_number` | `NULL` (las 416) |
| `intuit_extracted_cufe` | `NULL` (las 416) |
| `ZohoExport` | `0` (las 416) |

Es decir: **ninguna ha pasado todavia por el modulo de Einvoices**. Con el
filtro anterior, el job hubiera mandado las 416 a Zoho; con el nuevo, manda
**0** hasta que se emitan.

**Cambio aplicado** (`app/Jobs/Cloudbeds/UploadSalesZohoJob.php`):

```php
$query = \App\Models\SalesHeaderImp::query()
    ->where('origin', 'cloudbeds')
    ->where('ZohoExport', '=', false)
    ->where('EzeeIssued', '=', 1);
```

**Verificacion (org 208):**

| Escenario | Seleccionadas |
|---|---|
| Estado inicial (416 sin emitir) | 0 |
| Marcando 1 factura como `EzeeIssued = 1` | 1 (`CB-5023`) |
| Marcando 3 | 3 |
| Tras restaurar | 0 |

> **Nota sobre el orden:** la emision contra el PAC marca `EzeeIssued = 1`
> despues de recibir el CUFE. Por eso el flujo es: primero se emite la FE
> (modulo de Einvoices), y solo entonces la factura queda elegible para
> Zoho. El schedule de `cloudbeds:upload-sales-zoho` (04:30) corre despues
> del de emision, asi que recoge lo emitido ese mismo dia.

---

## 16. Referencias

### Zoho Books

- Zoho Books API - Journals: https://www.zoho.com/books/api/v3/journals/
- Zoho Books API - Chart of Accounts: https://www.zoho.com/books/api/v3/chartofaccounts/
- Zoho Books API - Invoices: https://www.zoho.com/books/api/v3/invoices/
- Zoho Books API - Items: https://www.zoho.com/books/api/v3/items/

### CloudBeds

- Accounting API - Custom General Ledger Codes: https://developers.cloudbeds.com/reference/getcustomgeneralledgercodes-1
- Accounting API - Custom Transaction Codes: https://developers.cloudbeds.com/reference/getcustomtransactioncodes-1
- Accounting API - Internal Transaction Codes: https://developers.cloudbeds.com/reference/getinternaltransactioncodes-1
- CloudBeds API v1.3 - getItems: https://developers.cloudbeds.com/reference/get_getitems-2
- CloudBeds API v1.3 - getItemCategories: https://developers.cloudbeds.com/reference/get_getitemcategories-2
- Catálogo completo de endpoints: https://developers.cloudbeds.com/llms.txt

### DocuCenter

- Análisis previo (superseded): [envio-gje-zoho-books-oauth.md](envio-gje-zoho-books-oauth.md)
- Módulo InvuPOS: `app/Jobs/Invupos/`, `app/Http/Livewire/Setting/ImportInvupos.php`
- Resolución de cuentas en InvuPOS: `app/Jobs/Invupos/CreateJournalEntrySummaryJob.php::resolveAccounts()` (L203)
- Configuración QB: `app/Http/Livewire/Setting/Invupos.php`, `resources/views/livewire/setting/invupos.blade.php`
- CRUD config InvuPOS: `app/Http/Livewire/Admin/Configurationinvuposorganization/{Create,Update}.php`
- Implementación QuickBooks equivalente: [app/Jobs/Invupos/UploadSalesGeneralDiaryIntuitJob.php`../../app/Jobs/Invupos/UploadSalesGeneralDiaryIntuitJob.php`
- Módulo CloudBeds: [app/Jobs/Cloudbeds/ImportInvoicesJob.php`../../app/Jobs/Cloudbeds/ImportInvoicesJob.php`, [app/Services/Cloudbeds/CloudbedsService.php`../../app/Services/Cloudbeds/CloudbedsService.php`
- Resolución de items/clientes en Zoho: [app/Services/Zoho/ZohoInvoiceImporter.php`../../app/Services/Zoho/ZohoInvoiceImporter.php` (`resolveItems()`, `resolveCustomer()`)
- Servicio Zoho existente: [app/Services/ZohoSelfClientService.php`../../app/Services/ZohoSelfClientService.php`
- Importador de plan de cuentas: [app/Services/Zoho/ZohoChartOfAccountsImporter.php`../../app/Services/Zoho/ZohoChartOfAccountsImporter.php`
- Stubs multi-tenant: [app/Models/stubs/GJE_Header_Imp.sql.stub`../../app/Models/stubs/GJE_Header_Imp.sql.stub`, [app/Models/stubs/Sales_Header_Imp.sql.stub`../../app/Models/stubs/Sales_Header_Imp.sql.stub`
- Comando de alteración multi-tenant: [app/Console/Commands/Configuration/AddColumnToOrganizationsTableCommand.php`../../app/Console/Commands/Configuration/AddColumnToOrganizationsTableCommand.php`
- Worker cola zoho: [docker/supervisor/laravel-worker.conf:306`../../docker/supervisor/laravel-worker.conf`
- Worker cola cloudbeds: [docker/supervisor/laravel-worker.conf:605`../../docker/supervisor/laravel-worker.conf`
