# Envio de asientos de diario (GJE) a Zoho Books via OAuth directo

> Fecha: 2026-09-23
> Estado: **SUPERSEDED** - consolidado en [plan-zoho-journal-entries.md](plan-zoho-journal-entries.md)
> Objetivo: enviar los asientos de diario (`GJE_Header_Imp` / `GJE_Detail_Imp`) a Zoho Books usando la conexion OAuth existente (`ZohoSelfClientService`), en lugar del gateway ACI Cloud.

> **Nota:** este documento se conserva como registro del analisis inicial. El
> plan vigente es [plan-zoho-journal-entries.md](plan-zoho-journal-entries.md),
> que incorpora la verificacion en vivo contra la API de Zoho y resuelve las
> decisiones que aqui quedaron pendientes (estado de export, resolucion de
> cuentas, publicacion del journal).

---

## 1. Contexto: como fluyen hoy los GJE

### 1.1 Ingreso (API acicloud)

Los asientos llegan a DocuCenter por los endpoints de la API ACIcloud:

- `POST /api/acicloud/general_journal_entry` (individual) - `routes/api.php:47`
- `POST /api/acicloud/general_journal_entries` (lote) - `routes/api.php:48`

Flujo interno:

```
ACIcloudController::generalJournalEntry()      (app/Http/Controllers/Sage/ACIcloudController.php:325)
  -> ACIcloudService::generalJournalEntry()    (app/Services/ACIcloudService.php:940)
    -> processGeneralJournalEntries()         (app/Services/ACIcloudService.php:878)
```

En `processGeneralJournalEntries()` se ejecuta una transaccion que crea:

- 1 header en `GJE_Header_Imp` (modelo `GJEHeaderImp`): `ID_compania`, `Reference`, `Date`
- N detalles en `GJE_Detail_Imp` (modelo `GJEDetailImp`): `GL_Account`, `Description`, `Amount`, `JobID`, `JobPhaseID`, `JobCostCodeID`, `CS_modulo`

Todo sobre la BD dinamica de la organizacion (`setConnection()`, multi-tenant).

Validacion (`GJEImpRequest`): `Reference` max 20 chars, `GL_Account` max 15, `Amount` decimal(0,4). No valida duplicados: cada POST crea un asiento nuevo.

### 1.2 Exportacion actual (gateway ACI -> QuickBooks)

Hoy el unico flujo de salida de los GJE es el job `UploadSalesGeneralDiaryIntuitJob` (`app/Jobs/Invupos/UploadSalesGeneralDiaryIntuitJob.php`):

1. Filtra asientos con `EzeeExport = false` y `Reference = 'vta-{ORG5}-{id}-{YYMMDD}'` (generada en `generateReference()`)
2. Convierte cada detail: `Amount > 0` -> Debit, `Amount < 0` -> Credit
3. Envia via `registerJournalEntryQB()` (`app/Traits/UpdateIntuitOrdersTrait.php:582`) al gateway:
   `https://us-central1-zoho-books-edocs-integracion.cloudfunctions.net/aciv2/create_journalentry_quickbooks`
4. Reintenta hasta 10 veces; si hay exito marca `EzeeExport = true`

El nombre del gateway ("zoho-books-edocs-integracion") es historico: el destino real es QuickBooks con credenciales basic auth (`ACI_EMAIL` / `ACI_PASSWORD`), no el OAuth de Zoho.

El patron `#sym:GJE ...` (numero de asiento visible en el sistema destino) NO se genera en DocuCenter: lo asigna el middleware externo al crear el Journal Entry. DocuCenter no envia `DocNumber` en el payload.

### 1.3 Acceso directo OAuth existente (no usado para GJE)

`ZohoSelfClientService` (`app/Services/ZohoSelfClientService.php`) es la conexion OAuth2 Self Client directa a `https://www.zohoapis.com/books/v3`, sin middleware. Hoy soporta bills, invoices, customer/vendor payments, customers, vendors, items, contacts, purchase orders, estimates y plan de cuentas.

No existe ningun metodo de journal entries en ese service: el flujo GJE nunca uso el acceso directo.

---

## 2. API de Zoho Books para journals (documentacion oficial)

Fuente: https://www.zoho.com/books/api/v3/journals/#overview

### 2.1 Endpoints relevantes

| Metodo | Endpoint | Uso |
|--------|----------|-----|
| POST | `/journals` | Crear journal (scope: `ZohoBooks.accountants.CREATE`) |
| GET | `/journals` | Listar journals (filtros por `reference_number`, `entry_number`, `date`, `status`) |
| GET | `/journals/{journal_id}` | Detalle de un journal |
| PUT | `/journals/{journal_id}` | Actualizar journal |
| DELETE | `/journals/{journal_id}` | Eliminar journal |
| POST | `/journals/{journal_id}/status/publish` | Publicar journal draft |
| POST | `/journals/{journal_id}/reverse` | Revertir journal |

Nota importante: el recurso moderno es `/journals` (NO `/journalentries`).

### 2.2 Payload de creacion

```json
{
    "journal_date": "2026-09-22",
    "reference_number": "vta-...",
    "journal_type": "both",
    "notes": "...",
    "status": "draft",
    "line_items": [
        {
            "account_id": "460000000000361",
            "description": "...",
            "amount": 5000,
            "debit_or_credit": "debit"
        }
    ]
}
```

Reglas clave:

- `journal_date` es requerido (formato `Y-m-d`)
- `amount` siempre va positivo; el signo lo da `debit_or_credit` (`debit` | `credit`)
- Cada linea exige `account_id` numerico de Zoho (NO acepta el codigo de cuenta)
- `status`: `draft` o `published` (si se omite, se crea como draft)
- `reference_number` es opcional y permite trazabilidad con la `Reference` de DocuCenter
- Se recomienda verificar respuesta `code: 0` y extraer `journal.journal_id`

### 2.3 Convencio de signos: compatibilidad directa

El convenio actual de DocuCenter (`Amount > 0` = debito, `Amount < 0` = credito) mapea 1:1 al API:

- `Amount > 0` -> `debit_or_credit: "debit"`, `amount: abs(Amount)`
- `Amount < 0` -> `debit_or_credit: "credit"`, `amount: abs(Amount)`

La misma transformacion que hoy hace `UploadSalesGeneralDiaryIntuitJob` para QuickBooks.

---

## 3. Verificacion de scopes OAuth

Las conexiones Zoho Self Client se generan con scope `ZohoBooks.fullaccess.all` (indicado en `resources/views/livewire/admin/connection/create.blade.php:382` y `update.blade.php:434`).

`ZohoBooks.fullaccess.all` es un super-scope que incluye `ZohoBooks.accountants.CREATE` / `ZohoBooks.accountants.READ` exigidos por el endpoint `/journals`.

Conclusion: no hay que regenerar tokens ni solicitar scopes nuevos. El OAuth actual sirve tal cual.

---

## 4. Punto critico: mapeo GL_Account -> account_id

### 4.1 El problema

- `GJE_Detail_Imp.GL_Account` guarda codigos de cuenta tipo Sage (ej: `"110300..."`)
- `POST /journals` exige `account_id` numerico de Zoho
- `Chart_Exp.AccountId` guarda el `account_code` de Zoho si existe, si no el `account_id` numerico (`ZohoChartOfAccountsImporter::mapZohoAccountToChartExp()`), por lo que el `account_id` numerico de Zoho no queda persistido de forma confiable en la BD org

### 4.2 Opciones evaluadas

| Opcion | Descripcion | Costo |
|--------|-------------|-------|
| A. Runtime + cache (recomendada) | Al enviar, consultar `GET /chartofaccounts` y cachear el mapeo `code -> account_id` en `connection.settings` (patron identico a `getTaxes` / `getCustomFields` / `getCurrencies`, TTL 7 dias) | Cero migraciones |
| B. Persistir en BD | Migrar `Chart_Exp` con columna `ZohoAccountId` y actualizar stub + importer | Migracion multi-tenant en todas las BDs org |

Se recomienda la opcion A por simplicidad y consistencia con los caches existentes del service.

---

## 5. Diseno propuesto

Espejo del flujo Intuit existente, reemplazando el gateway por el OAuth directo:

```mermaid
flowchart LR
    A[GJE_Header_Imp / GJE_Detail_Imp<br/>EzeeExport = false] --> B[Job upload Zoho]
    B --> C[ZohoGjeJournalTransformer<br/>Header + Details a payload /journals]
    C -->|GL_Account| D[Resolver account_id<br/>cache settings.zoho_coa_cache]
    D --> E[ZohoSelfClientService::createJournal<br/>POST /books/v3/journals OAuth]
    E --> F[Guardar journal_id<br/>EzeeExport = true]
```

### 5.1 Componentes

1. `ZohoSelfClientService::createJournal()` - wrapper del POST (mismo patron que `createInvoice()` / `createBill()`)
2. `app/Services/Zoho/ZohoGjeJournalTransformer` - transforma `GJEHeaderImp` + detalles a payload
3. `app/Services/Zoho/ZohoGjeJournalImporter` - resuelve cuentas (code -> account_id), envia, registra resultado
4. Job `UploadSalesGeneralDiaryZohoJob` - espejo de `UploadSalesGeneralDiaryIntuitJob`, cola `zoho` (worker ya existe en `docker/supervisor/laravel-worker.conf:306`)
5. Entrada en Process Management para ejecucion manual y opcion en la configuracion de la org

### 5.2 Mapeo de campos

| DocuCenter (`GJE_Header_Imp` / `GJE_Detail_Imp`) | Zoho Books (`POST /journals`) |
|---|---|
| `Date` | `journal_date` |
| `Reference` | `reference_number` |
| (comentario) | `notes` |
| `Description` (por linea) | `line_items[].description` |
| `GL_Account` | `line_items[].account_id` (via cache code -> account_id) |
| `Amount > 0` | `line_items[].debit_or_credit = "debit"`, `amount = abs(Amount)` |
| `Amount < 0` | `line_items[].debit_or_credit = "credit"`, `amount = abs(Amount)` |
| `TransactionID` | (sin equivalente directo; trazabilidad via `reference_number`) |

### 5.3 Idempotencia

- Antes de crear, consultar `GET /journals?reference_number={Reference}` para evitar duplicados en reintentos del job (el API permite filtrar journals por `reference_number`).
- Si ya existe un journal con esa referencia, saltar el envio y marcar `EzeeExport = true`.

---

## 6. Decisiones pendientes antes de implementar

1. **Estado del journal al crear**: `draft` (permite revision humana en Zoho antes de tocar el ledger) o `published` directo
2. **Bandera de exportado**: reusar `EzeeExport` como hace el job de QuickBooks (gratis, sin migraciones) o agregar columna `zoho_journal_id` en `GJE_Header_Imp` para trazabilidad (requiere migrar stubs + BDs org)
3. **Mapeo de cuentas**: confirmar Opcion A (runtime + cache) o B (persistir en `Chart_Exp`)
4. **Alcance**: solo orgs cuya connection sea `zoho-self-client`, coexistiendo con el flujo QuickBooks, o reemplaza el flujo existente

---

## 7. Referencias de codigo

| Elemento | Ubicacion |
|----------|-----------|
| Modelo detalle GJE | `app/Models/GJEDetailImp.php` |
| Modelo header GJE | `app/Models/GJEHeaderImp.php` |
| Service ACIcloud (ingreso GJE) | `app/Services/ACIcloudService.php` (`processGeneralJournalEntries`) |
| Job export QuickBooks (referencia) | `app/Jobs/Invupos/UploadSalesGeneralDiaryIntuitJob.php` |
| Trait registro QuickBooks | `app/Traits/UpdateIntuitOrdersTrait.php` (`registerJournalEntryQB`) |
| Service OAuth Zoho | `app/Services/ZohoSelfClientService.php` |
| Importer plan de cuentas Zoho | `app/Services/Zoho/ZohoChartOfAccountsImporter.php` |
| Worker cola zoho | `docker/supervisor/laravel-worker.conf` |
| API oficial journals | https://www.zoho.com/books/api/v3/journals/ |

### Nota adicional

En `app/Models/GJEDetailImp.php:100` la relacion `generalJournalEntry()` apunta a `User::class` cuando deberia apuntar a `GJEHeaderImp::class` (bug latente; la relacion inversa `generalJournalEntryDetailds()` en `GJEHeaderImp` si es correcta). Corregir junto con la implementacion.
