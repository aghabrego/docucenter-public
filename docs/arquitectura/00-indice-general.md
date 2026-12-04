# 00 - Índice General y Convenciones

> Punto de partida para qualquer agente que trabaje sobre DocuCenter. Define el
> alcance del sistema, las convenciones obligatorias y el glosario de dominio.

---

## 1. ¿Qué es DocuCenter?

DocuCenter es un **sistema de facturación electrónica multi-país y multi-tenant**
que centraliza la emisión de documentos fiscales, la ingesta de compras y la
sincronización con ERP, POS y plataformas contables.

| País | Rol | Entidad reguladora | Formato |
|------|-----|--------------------|---------|
| **Panamá** | Principal | DGI (Dirección General de Ingresos) | XML `dgi:FE` con CUFE, 9 tipos de documento (01–10) |
| **República Dominicana** | Secundario | DGII | e-NCF, 10 tipos de documento (31–47) |

**Código fuente del sistema:** `/home/weirdolabs/code/docucenter` (repo privado)
**Sitio de documentación:** https://aghabrego.github.io/docucenter-public/

---

## 2. Stack tecnológico

| Capa | Tecnología |
|------|-----------|
| Framework | Laravel 9.19 (`laravel/framework: ^9.19`) |
| Lenguaje | PHP `^8.0.2` |
| Panel admin | Livewire 2 + Blade + Vite + Sass |
| API REST | Laravel Sanctum 3 (tokens personales) |
| 2FA | `pragmarx/google2fa-laravel` |
| BD principal | MariaDB 10 (conexión `mysql`) |
| BD tenant | MariaDB — **una base de datos física por organización** |
| BD externa | SQL Server (`sqlsrv`) — módulo Fuel Station |
| Cache / Colas | Redis |
| Asíncrono | Laravel Queue + Supervisor |
| Despliegue dev | Docker (Sail) — `docker-compose.yml` |
| Despliegue prod | nginx + PHP-FPM **sin Docker** — `deploy/nginx/` |
| Transformadores | League Fractal |
| Excel | Maatwebsite Excel |
| HTTP | Guzzle 7 (`SafeHttpClient` con reintentos) |
| Webhooks | Spatie Webhook Server |
| PDF | TCPDF + FPDI |
| OCR / IA | Google Cloud Vision, Google Document AI |
| Base framework | `weirdolabs/weirdopanel` + `weirdolabs/helper` |

---

## 3. Convenciones obligatorias del proyecto

Estas reglas están **escritas en el `AGENTS.md` del repositorio** y se verifican
en revisión de código. Violarlas causa rechazo del PR.

### 3.1 Código y commits

| Regla | Ejemplo correcto | Ejemplo incorrecto |
|-------|------------------|---------------------|
| Commits en español, formato Conventional Commits | `fix: corregir cuadre de ITBMS en notas de crédito` | `Added new file` |
| **Sin emojis** en commits | `docs: agregar guia de integracion QuickBooks` | `📝 Update docs` |
| **Sin emojis** en logs, mensajes de error y comentarios | `throw new \Exception('No se encontro la factura');` | `throw new \Exception('❌ Factura no encontrada');` |
| Comentarios y documentación en español | `// Cambia a la BD del tenant` | `// Switch to tenant DB` |
| Layouts Livewire: **nunca** modificar `->layout()` de componentes existentes | — | — |

### 3.2 Tipos de commit aceptados

```
docs:    cambios de documentación
fix:     correcciones (enlaces, typos, errores)
feat:    nueva funcionalidad o documentación
refactor: reorganización de contenido
```

### 3.3 Documentación Markdown

Los archivos `.md` **sí** usan emojis para navegación visual (son parte de la
experiencia del sitio), pero el código no.

---

## 4. Reglas de oro para agentes

Estas son las restricciones arquitectónicas que, de violarlas, rompen el sistema
de forma silenciosa.

### 4.1 Aislamiento multi-tenant

```php
// ✅ Correcto: conmutar explícitamente y restaurar siempre
public function handle()
{
    try {
        (new SomeTenantModel())->setCustomConnection($this->userId);
        // ... trabajo sobre datos del tenant
    } finally {
        (new SomeTenantModel())->setDefaultConnection();
    }
}

// ❌ Incorrecto: se filtra la conexión del tenant a la siguiente petición
public function handle()
{
    (new SomeTenantModel())->setCustomConnection($this->userId);
    // sin finally -> la conexión queda sucia
}
```

> 🔑 El trait `CustomConnection` es el **único** mecanismo sanctioned para
> cambiar de base de datos. Nunca escribas `DB::useDatabase()` a mano.

### 4.2 Middleware obligatorio en endpoints API

Toda ruta que toque datos de organización debe llevar:

```php
Route::group(['prefix' => 'v1/fe', 'middleware' => ['auth:sanctum', 'check.activate.organization']], function () {
    // ...
});
```

| Middleware | Efecto |
|------------|--------|
| `auth:sanctum` | Valida el token personal |
| `check.activate.organization` | Resuelve la org del token y **conmuta a su BD tenant** |
| `check.active.organization` | (web) Redirige si no hay organización activa |
| `check.tenant.database` | (web) Maneja BD tenant eliminada (MySQL 1049) |

### 4.3 Reglas de negocio que no se negocian

| Regla | Detalle |
|-------|---------|
| **ITBMS** | Tasa según `dTasaITBMS`: `00`=0%, `01`=7%, `02`=10%, `03`=15% |
| **Cuadre de totales** | `dTotNeto + dTotITBMS + dTotISC - dTotDesc + dTotAcar + dTotSeg = dTotInf` |
| **Precision de pagos** | Truncado a 6 decimales; ajuste proporcional si la diferencia < 0.2% |
| **RUC de la organización** | Toda factura emitida debe pertenecer a la org activa (`ValidateRUCReceiver`) |
| **Tipo de contribuyente** | El `dTipoRuc` explícito del XML **manda** sobre la deducción por formato |
| **Consumidor final** | RUC `222222222222` (Panamá) / `22222222222` (Rep. Dominicana) |

---

## 5. Glosario de dominio

### 5.1 Fiscal

| Término | Significado |
|---------|-------------|
| **FE** | Factura Electrónica (documento fiscal panameño) |
| **CUFE** | Código Único de Factura Electrónica — identificador único del documento ante la DGI |
| **QR** | Código QR fiscal que contiene el CUFE y la clave pública del emisor |
| **dGen** | Nodo raíz del XML que contiene los datos generales del documento |
| **gDatRec** | Datos del receptor (contribuyente, consumidor final, gobierno, extranjero) |
| **gTot** | Nodo de totales (neto, ITBMS, ISC, descuento, acarreo, seguro) |
| **PAC** | Proveedor Autorizado de Certificación (intermediario autorizado por la DGI) |
| **punto de facturación** | `dPtoFacDF` — código del terminal que emite; no puede ser `0` |
| **iTipoRec** | Tipo de receptor: `01` contribuyente, `02` consumidor final, `03` gobierno, `04` extranjero |
| **e-NCF** | Número de Control de Factura (República Dominicana) |
| **ITBMS** | Impuesto a la Transferencia de Bienes Corporales Muebles y la Prestación de Servicios (Panamá) |
| **ISC** | Impuesto Selectivo al Consumo |
| **DV** | Dígito Verificador del RUC |

### 5.2 Sistema

| Término | Significado |
|---------|-------------|
| **Tenant** | Organización cliente; cada una tiene su propia base de datos |
| **Exp / Imp** | Sufijo de modelos: `Exp` = exportado desde Sage50 hacia DocuCenter; `Imp` = importado hacia Sage50 (con tracking `Enviado`/`Error`) |
| **PAC connection** | Registro de la conexión con el proveedor de certificación de una organización |
| **GJE** | General Journal Entry — asiento de diario general |
| **Bulk transaction** | Transacción masiva que agrapa miles de operaciones bajo un `transaction_id` |
| **Transaction** | Registro de trazabilidad de una operación (éxito / fallo / procesando) |
| **Series** | Numeración autorizada de documentos (`DomSerie`) por tipo y organización |
| **Custom fields** | Campos externos mapeados a campos internos según estándar global |

### 5.3 Integraciones

| Sigla | Significado |
|-------|-------------|
| **ACI / ACI Cloud** | ERP de la casa (API `/api/acicloud/*`) |
| **Sage 50** | ERP local; sincronización vía archivos Excel/JSON |
| **InvuPOS** | POS con catálogo propio (13 catálogos, 21 jobs) |
| **Lightspeed** | POS retail (X-Series) y restaurante (Serie R) |
| **Zoho Books** | Contabilidad en la nube (OAuth2 Self Client) |
| **QuickBooks Online** | Contabilidad Intuit |
| **Xero** | Contabilidad (OAuth2 + webhooks HMAC) |
| **Document AI** | Google Document AI — OCR estructurado de facturas y asientos |
| **DocuClickAI** | Pipeline OCR de notas de crédito en PDF |

---

## 6. Mapa de responsabilidades por archivo

Para saber **dónde tocar** según el tipo de cambio:

| Si necesitas... | Ve a... |
|------------------|---------|
| Cambiar la forma de una factura | `app/Models/FeHeader.php`, `app/Http/Requests/V1/Fe/FeFormRequest.php` |
| Agregar un campo a la factura | `app/Models/stubs/fe_header.sql.stub` + migración |
| Cambiar la lógica de emisión | `app/Services/AlanubeService.php`, `app/Services/FEXmlService.php` |
| Agregar un endpoint | `routes/api.php` + `app/Http/Controllers/V1/` |
| Agregar un job asíncrono | `app/Jobs/` + `docker/supervisor/` + `app/Console/Kernel.php` |
| Cambiar una integración externa | `app/Services/<Proveedor>/` o `app/Services/<Proveedor>Service.php` |
| Cambiar la pantalla del panel | `app/Http/Livewire/Admin/<Modulo>/` |
| Agregar una validación | `app/Rules/` o `app/Http/Requests/` |
| Cambiar el plan de cuentas | `app/Models/ChartExp.php` (24 periodos de saldo) |
| Cambiar el cálculo de totales | `app/Traits/CreateFastJobCalculation.php`, `app/Helpers/PaymentCalculationHelper.php` |
| Agregar un comando | `app/Console/Commands/<Grupo>/` + `app/Console/Kernel.php` |

---

## 7. Documentos de esta sección

| # | Documento |
|---|-----------|
| 00 | [Índice general y convenciones](00-indice-general.md) ← **estás aquí** |
| 01 | [Arquitectura general](01-arquitectura-general.md) |
| 02 | [Modelo de datos](02-modelos-datos.md) |
| 03 | [Servicios e integraciones](03-servicios-integraciones.md) |
| 04 | [Jobs y colas](04-jobs-colas.md) |
| 05 | [Comandos de consola](05-comandos-consola.md) |
| 06 | [Controladores y rutas](06-controllers-rutas.md) |
| 07 | [Livewire y panel admin](07-livewire-panel-admin.md) |
| 08 | [Migraciones y base de datos](08-migraciones-bd.md) |
| 09 | [Traits, utils y helpers](09-traits-utils-helpers.md) |
| 10 | [Flujos de facturación electrónica](10-flujos-facturacion-electronica.md) |
| 11 | [Dominio de negocio y entidades](11-dominio-negocio.md) |
| 12 | [Catálogo de integraciones](12-catalogo-integraciones.md) |
| 13 | [Reglas de negocio y validaciones](13-reglas-negocio-validaciones.md) |
| 14 | [Referencia API completa](14-referencia-api.md) |

---

> Siguiente: [01 - Arquitectura General](01-arquitectura-general.md)
