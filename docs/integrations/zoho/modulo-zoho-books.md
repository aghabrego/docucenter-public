# Integración con Zoho Books — Journal Entries (Flujo A: InvuPOS)

> Fecha: 2026-10-28
> Plan maestro: [plan-zoho-journal-entries.md](plan-zoho-journal-entries.md)
> Alcance: **Flujo A** (InvuPOS → diario general → `POST /journals`).
> El **Flujo B** (CloudBeds → factura → `POST /invoices`) está planificado en
> el documento maestro (F13–F18) y **no está implementado**.

---

## 1. Qué hace

DocuCenter genera el **diario general** de las ventas en las tablas
multi-tenant `GJE_Header_Imp` + `GJE_Detail_Imp`. Cada asiento tiene un
`Reference` que lo identifica. Esta integración **espeja esos asientos en
Zoho Books** como *journals*, resolviendo cada cuenta local (`GL_Account`) al
`account_id` numérico que exige la API.

> **Por qué no es un copia/pega del job de QuickBooks:** QuickBooks acepta
> `AccountName` (texto libre). Zoho **solo** acepta `account_id` (19 dígitos).
> De ahí la capa de resolución de cuentas.

---

## 2. Piezas del sistema

| Pieza | Archivo | Rol |
|---|---|---|
| Modelo del mapeo | `app/Models/ZohoAccountMap.php` | Tabla `zoho_account_maps` (BD principal) |
| Resolvedor de cuentas | `app/Services/Zoho/ZohoAccountResolver.php` | Cascada de 4 pasos (§4) |
| Transformer | `app/Services/Zoho/ZohoGjeJournalTransformer.php` | GJE → payload Zoho |
| Importador | `app/Services/Zoho/ZohoGjeJournalImporter.php` | Orquestación: idempotencia, create, publish, marcado |
| Job | `app/Jobs/Invupos/UploadSalesGeneralDiaryZohoJob.php` | Lee GJE y llama al importador |
| Comando manual | `app/Console/Commands/Integrations/UploadSalesGeneralDiaryZohoCommand.php` | `word:upload-sales-general-diary-zoho` |
| Panel de mapeo | `app/Http/Livewire/Admin/Zoho/AccountMapManager.php` | Administración del mapeo |
| Comando de mapeo | `app/Console/Commands/Zoho/ResolveZohoAccountCommand.php` | `zoho:resolve-account` |
| Cliente API | `app/Services/ZohoSelfClientService.php` | `createJournal()`, `publishJournal()`, `getJournalByReference()`, cache del CoA |

---

## 3. Configuración por organización

El destino se habilita **por organización**, en la fila de
`Configurationinvuposorganization` de esa organización (mismo patrón que
QuickBooks):

| Campo | Valores | Default |
|---|---|---|
| `write_zoho_books` | `1` / `0` | `0` |
| `how_write_zoho_books` | `generaljournal` | `generaljournal` |

Se edita en el panel **`/settings/invupos`** (radio + select), igual que
`write_quickbooks_online`.

Además, el job debe estar **habilitado** en el CRUD de la configuración
(`AVAILABLE_JOBS`):

```
upload_sales_general_diary_zoho  →  "Subir diario general a Zoho Books"
```

> **El destino de QuickBooks y el de Zoho son independientes.** Una
> organización puede tener ambos activos: cada uno usa su propia columna de
> estado (`EzeeExport` vs `ZohoExport`), de modo que no interfieren.

---

## 4. Resolución de cuentas (lo más importante)

### 4.1 El problema

`GJE_Detail_Imp.GL_Account` es el código contable **local** del hotel
(`1104`, `4000`, `4220-INGRESOS-P`). El `account_code` de Zoho usa otro
formato (`1101-01`, `4101-04`). **No hay match directo posible.**

### 4.2 La cascada

`ZohoAccountResolver::resolve($sourceKey, $sourceModule, $expectedType)`
intenta, en orden:

| Paso | Fuente | Condición |
|---|---|---|
| 1 | `zoho_account_maps` | Coincidencia exacta de `(organization_id, source_module, source_key)` |
| 2 | CoA de Zoho cacheado | `account_code == source_key` **y** el `account_type` coincide con el esperado |
| 3 | CoA de Zoho cacheado | `account_name == source_key` **y** el `account_type` coincide con el esperado |
| 4 | — | **Fail-fast**: devuelve `null` y el asiento se rechaza |

> **⚠️ Por qué el paso 2 valida el tipo:** el código `3000` (ADDON en
> CloudBeds) existe en Zoho como `PATRIMONIO`, que es un `equity`. Sin la
> validación de tipo, el resolver haría match **automático y equivocado** y
> mandaría un ingreso a una cuenta de patrimonio.

### 4.3 El CoA de Zoho

Se descarga en runtime y se cachea en `connection.settings['zoho_coa_cache']`
(TTL 7 días, mismo patrón que `getTaxes()` / `getCurrencies()`).

> **⚠️ `connections.settings` es TEXT (64 KB).** Cachear las 193 cuentas
> completas lo desbordaba y **corrompía** la fila (perdía el `refresh_token`).
> Por eso:
> 1. `reduceChartOfAccounts()` deja solo 4 campos por cuenta
>    (`account_id`, `account_code`, `account_name`, `account_type`).
> 2. La migración `2026_10_28_000002_change_connections_settings_to_mediumtext.php`
>    cambia la columna a MEDIUMTEXT.

### 4.4 Administrar el mapeo

**Desde consola** (recomendado para la puesta en marcha):

````bash
# Ver las 193 cuentas de Zoho
php artisan zoho:resolve-account X --organization_id=208 --list

# Resolver una clave local
php artisan zoho:resolve-account 4101-04 --organization_id=208
# → account_id: 1270692000000101176 (Ingresos Hotel Oasis, income, match por code)

# Resolver y guardar el mapeo explícito
php artisan zoho:resolve-account 4101-04 --organization_id=208 --persist

# Con tipo esperado (evita colisiones como 3000 → PATRIMONIO)
php artisan zoho:resolve-account 3000 --organization_id=208 --expected_type=income
````

**Desde el panel:** `/admin/zoho_account_maps` — listado filtrable por
módulo (`invupos` / `cloudbeds`), búsqueda, alta y borrado.

---

## 5. El flujo del job

````
UploadSalesGeneralDiaryZohoJob::handle()
  │
  ├─ Guard: batch cancelado
  ├─ Guard: api_type === 'sale'
  ├─ Guard: create_summary === true
  ├─ Guard: write_zoho_books === true
  ├─ Guard: how_write_zoho_books === 'generaljournal'
  ├─ Guard: existe Connection application='zoho-self-client' de la org
  ├─ Guard: settings.zoho_organization_id presente
  │
  ├─ Cambiar a la BD del tenant
  ├─ SELECT headers WHERE ZohoExport = false
  │
  └─ Agrupar por Reference  ← §6
       └─ Por cada grupo:
            ├─ Transformar a payload Zoho (resolver cuentas)
            │    └─ Si alguna línea no resuelve → fail-fast, NO se envía
            ├─ GET /journals?reference_number=... → si existe, reutilizar
            ├─ POST /journals → journal_id
            ├─ POST /journals/{id}/status/publish
            └─ Marcar ZohoExport = true, ZohoJournalId = {id}
               en TODOS los headers del grupo
````

### 5.1 Cola

El job se encadena en `UpdateInvuPosModule` dentro de la cola
`issue_mass_invoices` (la misma que el resto de InvuPOS). Existe además una
cola `zoho` aislada en el supervisor para jobs Zoho independientes.

> **Aislamiento de la cadena:** el job **no lanza excepción** por fallos de
> negocio (cuenta no resuelta, publish fallido). Solo lanza por fallo de
> token. Así un problema de Zoho no rompe la cadena de QuickBooks.

### 5.2 Errores

| Escenario | Comportamiento |
|---|---|
| Token expirado | `getValidAccessToken()` refresca automáticamente |
| Cuenta no resuelve | El **asiento completo** se rechaza (fail-fast). `ZohoExportError` guarda el motivo |
| El journal ya existe | Se reutiliza el `journal_id`. No se duplica |
| Create OK, publish falla | El journal queda `draft`. Se marca como exportado (reenviarlo crearía un duplicado) y se registra el error |
| Respuesta 4xx de Zoho | Se registra el body. `ZohoExport` queda en `false` |

---

## 6. Agrupación por Reference

**Un `Reference` puede agrupar varios `TransactionID`** (verificado en la org
176: `PRUEBA-INNOVA-001` agrupa 2 asientos).

Un Reference es contablemente **un solo asiento** con N líneas. Por eso:

- Se agrupan los asientos por `Reference`.
- Se emite **un solo journal** con las `line_items` de todos ellos.
- El `journal_id` se guarda en **todos** los headers del grupo.
- La idempotencia por `reference_number` sigue siendo 1:1.

El `notes` refleja el grupo: `"Asiento 20 - je--80-260819"` o
`"Asientos 20, 21 - PRUEBA-INNOVA-001"`.

---

## 7. Columnas de estado

| Columna | Tipo | Significado |
|---|---|---|
| `ZohoExport` | `tinyint(1)` default 0 | Exportado a Zoho Books |
| `ZohoJournalId` | `varchar(64)` | `journal_id` devuelto por Zoho |
| `ZohoExportError` | `text` | Último error, para depuración |

> **Estas tablas son multi-tenant y no existen en el esquema Laravel.** Se
> crean por organización desde
> `app/Models/stubs/GJE_Header_Imp.sql.stub` y se alteran con:
>
> ````bash
> php artisan db:add-column-to-organizations-table GJE_Header_Imp ZohoExport boolean --default=0
> php artisan db:add-column-to-organizations-table GJE_Header_Imp ZohoJournalId string --length=64 --nullable=1
> php artisan db:add-column-to-organizations-table GJE_Header_Imp ZohoExportError text --nullable=1
> ````
>
> ⚠️ El comando **no soporta el tipo `bit`**: usar `boolean`.

---

## 8. Contrato del payload

````json
POST https://www.zohoapis.com/books/v3/journals?organization_id=939361259
Authorization: Zoho-oauthtoken {token}
X-com-zoho-books-organizationid: {zoho_organization_id}

{
  "journal_date": "2026-08-19",
  "reference_number": "je--80-260819",
  "notes": "Asiento 20 - je--80-260819",
  "journal_type": "both",
  "line_items": [
    {
      "account_id": "1270692000000101176",
      "description": "cr-subcategory-BEERS",
      "amount": 103.50,
      "debit_or_credit": "credit"
    }
  ]
}
````

| Origen (GJE) | Destino (Zoho) | Transformación |
|---|---|---|
| `GJE_Header_Imp.Date` | `journal_date` | `Y-m-d` |
| `GJE_Header_Imp.Reference` | `reference_number` | **Leído de la BD**, nunca regenerado |
| `GJE_Header_Imp.TransactionID` | `notes` | `"Asiento {id} - {Reference}"` |
| — | `journal_type` | constante `both` |
| `GJE_Detail_Imp.GL_Account` | `line_items[].account_id` | Cascada de resolución (§4) |
| `GJE_Detail_Imp.Description` | `line_items[].description` | Directo |
| `GJE_Detail_Imp.Amount` (signo) | `line_items[].debit_or_credit` | `> 0` → `debit`, `< 0` → `credit` |
| `abs(GJE_Detail_Imp.Amount)` | `line_items[].amount` | `abs()`, 2 decimales |

> **El `Reference` no se puede regenerar.** El job de QuickBooks lo construye
> con `$org->name`, que **no existe** (la columna es `nombre`), por eso los
> References reales son `vta--195-260731`. El job de Zoho **lee** el valor de
> la BD.

---

## 9. Puesta en marcha

1. **Verificar la conexión Zoho** de la organización:
   ````bash
   php artisan zoho:resolve-account X --organization_id=<org> --list
   ````
2. **Mapear las cuentas** que usa el hotel:
   ````bash
   php artisan zoho:resolve-account <GL_Account> --organization_id=<org> --expected_type=income --persist
   ````
   Repetir para cada `GL_Account` distinto que aparezca en los asientos.
3. **Habilitar el destino** en `/settings/invupos`:
   `write_zoho_books = Sí`, `how_write_zoho_books = General Journal`.
4. **Habilitar el job** en el CRUD de configuración de InvuPOS.
5. **Probar** con el comando manual:
   ````bash
   php artisan word:upload-sales-general-diary-zoho --organization_id=<org>
   ````
6. **Revisar** los errores en la columna `ZohoExportError` y el panel
   `/admin/reports/accounting-mapping-manager` (botón "Reenviar a Zoho").

---

## 10. Pruebas

````bash
docker exec -e DB_PASSWORD=weirdolabs docucenter_laravel.test php artisan test \
  tests/Unit/Services/ZohoAccountResolverTest.php \
  tests/Unit/Services/ZohoGjeJournalTransformerTest.php \
  tests/Unit/Services/ZohoGjeJournalImporterTest.php
````

**36 tests** cubren: la cascada de resolución (incluida la colisión
`3000` → `PATRIMONIO`), el aislamiento por módulo, el signo débito/crédito,
el redondeo, las líneas en cero, el fail-fast por cuenta sin resolver, la
idempotencia, la agrupación por Reference y el manejo de fallos de publicación.

> Los tests **no** usan `RefreshDatabase`: el esquema del proyecto depende de
> tablas que solo existen en los dumps SQL, por lo que la base de pruebas no
> se puede construir con `php artisan migrate`. Se usa
> `scripts/setup-testing-db.sh` y los tests reutilizan una organización
> existente.

---

## 11. Limitación actual

**El flujo A no se puede validar end-to-end todavía.** No existe ninguna
organización que tenga **a la vez**:

- una configuración de InvuPOS con `api_type = 'sale'` (hay 32), y
- una conexión `zoho-self-client` (el cruce es **0**).

El código está completo y probado por unidades, pero hace falta un tenant de
prueba para la validación real. Los candidatos son las orgs hoteleras que hoy
envían a ACI Cloud (95 y 195).

---

## 12. Referencias

- Plan maestro: [plan-zoho-journal-entries.md](plan-zoho-journal-entries.md)
- API de Zoho Books — Journals: https://www.zoho.com/books/api/v3/journals/
- API de Zoho Books — Chart of Accounts: https://www.zoho.com/books/api/v3/chartofaccounts/
- Análisis previo (superseded): [envio-gje-zoho-books-oauth.md](envio-gje-zoho-books-oauth.md)
- Implementación equivalente en QuickBooks: `app/Jobs/Invupos/UploadSalesGeneralDiaryIntuitJob.php`
