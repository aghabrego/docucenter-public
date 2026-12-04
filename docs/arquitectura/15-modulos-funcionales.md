# 15 - Módulos Funcionales

> Los **25 módulos funcionales** del sistema: qué resuelve cada uno, qué
> archivos lo componen y por dónde se entra.

> 📖 Este documento cierra una deuda: el índice de la documentación técnica
> interna prometía `docs/technical/modules/*.md` con 25 módulos, pero esa
> carpeta **nunca se creó**. Aquí está el mapa real.

---

## 📑 Índice

1. [Mapa de los módulos](#1-mapa-de-los-módulos)
2. [Facturación electrónica](#2-facturación-electrónica)
3. [ERP y ventas](#3-erp-y-ventas)
4. [Contabilidad](#4-contabilidad)
5. [POS e integraciones comerciales](#5-pos-e-integraciones-comerciales)
6. [Operación y plataforma](#6-operación-y-plataforma)
7. [Catálogos y configuración](#7-catálogos-y-configuración)
8. [Documentos internos por módulo](#8-documentos-internos-por-módulo)

---

## 1. Mapa de los módulos

| # | Módulo | Componentes Livewire | Propósito |
|---|--------|----------------------|-----------|
| 1 | **Einvoice** | 10 | Facturas electrónicas: CRUD, emisión rápida, configuración |
| 2 | **EinvoiceDom** | 3 | Documentos fiscales de República Dominicana |
| 3 | **FE** | 3 | Exportación de facturas emitidas |
| 4 | **Sage50** | 31 | ERP local: clientes, productos, ventas, compras, diario |
| 5 | **Zoho** | 3 | Mapeo de cuentas contables a Zoho |
| 6 | **SqlServer** | 5 | Fuel station + importación DocuClickAI |
| 7 | **Ezee** | 5 | Facturación de huéspedes (PMS Ezeete) |
| 8 | **Reports** | 11 | Reportes y monitores |
| 9 | **Connection** | 5 | Conexiones a sistemas externos |
| 10 | **Pacconnection** | 4 | Configuración del PAC |
| 11 | **DomSerie** | 4 | Series de documentos fiscales |
| 12 | **Organization** | 5 | Datos de la organización |
| 13 | **Admins / Role / Personalaccess** | 11 | Administración de usuarios, roles y tokens |
| 14 | **Processmanagement** | 1 | Pausa y reanudación de procesos por paso |
| 15 | **Transactions** | 1 | Trazabilidad de operaciones |
| 16 | **Archive** | 2 | Archivos históricos |
| 17 | **DocumentAI** | 1 | Entrenamiento de modelos |
| 18 | **Chatbot** | 2 | Chatbot con IA |
| 19 | **Planillapanama** | 4 | Planilla Panamá |
| 20 | **System** | 1 | Monitor de jobs |
| 21 | **Emissionaci** | 2 | Tracking de emisiones ACI |
| 22 | **IssuedInvoice** | 2 | Facturas emitidas (listado) |
| 23 | **ReceivedInvoice** | 3 | Facturas recibidas |
| 24 | **ReceivedTaxinvoice** | 2 | Facturas recibidas con impuesto |
| 25 | **Database / Table / DatabaseUser** | 10 | Gestión de bases de datos |

**Más los 17 catálogos fiscales** de 4 componentes cada uno (68 componentes):
`Province`, `District`, `Corregimiento`, `Contributortype`, `Receivertype`,
`Typeoperation`, `Natureoperation`, `Destinationoperation`,
`Destinationcountryoperation`, `Paymenttime`, `Typepaymentmethod`,
`Typesalestransaction`, `Objectretention`, `Itemclass`, `Taxinvupos`,
`Typediscountinvupos`, `Purchasecategoryinvupos`.

**Y los 9 catálogos de InvuPOS** de 4 componentes cada uno (36 componentes):
`Itemcategoryinvupos`, `Itemsubcategoryinvupos`, `JournalCashierItemInvupos`,
`Typepaymentinvupos`, `Typepaymentfikable`, `Typepaymentlightspeed`.

---

## 2. Facturación electrónica

### 2.1 Einvoice — 10 componentes

El módulo central de facturación.

| Componente | Rol |
|------------|-----|
| `Create.php` | Alta de factura |
| `Read.php` | Listado de facturas |
| `Show.php` | Detalle de una factura |
| `Single.php` | Vista individual |
| `CreateFast.php` | Emisión rápida (síncrona) |
| `CreateFastJob.php` | Emisión rápida (por job) |
| `Configuration.php` | Configuración de facturación de la organización |
| `CustomerSupplier.php` | Asignación de cliente/proveedor |
| `AssignBranch.php` | Asignación de sucursal |

**Los dos modos de emisión rápida** son relevantes: `CreateFast` emite en el
mismo request, `CreateFastJob` encola. Para operaciones masivas, la segunda
evita agotar el timeout.

### 2.2 EinvoiceDom — 3 componentes

`Create.php`, `Read.php`, `Show.php` — los documentos fiscales dominicanos
(tipos 31–47 de la DGII).

### 2.3 FE — 3 componentes

| Componente | Rol |
|------------|-----|
| `Create.php` | — |
| `Show.php` | — |
| `IssuedExport.php` | **Exportación de facturas emitidas** |

### 2.4 Pacconnection — 4 componentes

Configuración de la conexión con el PAC: endpoint, token, `branch_code`,
`billing_point`, credenciales.

**Es el punto más sensible:** un `endpoint` mal configurado manda las facturas
al ambiente equivocado. `EmitObjectRequest::prepareForValidation()` decide el
`iAmb` (1 producción / 2 pruebas) según la URL del endpoint.

### 2.5 DomSerie — 4 componentes

Series de numeración de documentos por tipo y organización.

---

## 3. ERP y ventas

### 3.1 Sage50 — 31 componentes

El módulo más grande del panel.

| Grupo | Componentes |
|-------|-------------|
| **Clientes** | `Customer`, `CustomerExp`, `Customersingle`, `Customerexpsingle` |
| **Proveedores** | `Vendor` |
| **Productos** | `Product`, `ProductExp` |
| **Ventas** | `SaleOrden`, `SaleOrdenShow`, `SaleSeat`, `Saleseatsingle`, `Salesingle`, `Salesrepidsingle` |
| **Exportaciones** | `SaleOrderExport`, `SaleSeatExport`, `SaleOrdenExport` |
| **Compras** | `PurchaseOrden`, `PurchaseSeat`, `Purchaseseatsingle` |
| **Exportaciones** | `PurchaseOrderExport`, `PurchaseSeatExport` |
| **Diario** | `DailyEntry`, `DailyEntryExport` |
| **Fuel** | `CreateFuelSale` |
| **Configuración** | `GeneralSettings` |
| **Otros** | `Import`, `UserByProductClass`, `UserBySalesRepId`, `HelperTrait` |

> ⚠️ **Grafía heredada:** `SaleOrden` y `PurchaseOrden` llevan **"n"** al
> final. No es `SaleOrder`.

---

## 4. Contabilidad

### 4.1 Zoho — 3 componentes

| Componente | Rol |
|------------|-----|
| `AccountMapManager.php` | Gestiona el mapeo de cuentas locales → `account_id` de Zoho |
| `ZohoJournalAccountMapper.php` | Mapea las cuentas de los asientos de diario |
| `ZohoReceivableCustomerPicker.php` | Selector de clientes por cobrar |

**Relacionado:** [19 - Integración QuickBooks](19-integracion-quickbooks.md)
documenta la integración equivalente con Intuit, que usa un mecanismo
paralelo.

---

## 5. POS e integraciones comerciales

| Módulo | Componentes | Contenido |
|--------|-------------|-----------|
| **SqlServer** | 5 | `STInvoices`, `STVendorsList`, `STCostOfGoodsList`, `ManagementConfiguration`, `DocuclickaiImport` |
| **Ezee** | 5 | `Create`, `Read`, `Show`, `Single`, `RegisteredOrders` — facturación de huéspedes |
| **InvuPOS** | 36 (9 catálogos × 4) | Catálogos del POS; la operación vive en los 20 jobs de `app/Jobs/Invupos/` |

> **Nota:** el módulo InvuPOS **no tiene** componentes Livewire propios: su
> operación es 100% asíncrona por jobs, y el panel solo expone los catálogos.

---

## 6. Operación y plataforma

### 6.1 Processmanagement — 1 componente

`Manage.php` — **pausa y reanudación de procesos por paso**. Es la pieza que
permite depurar un proceso largo deteniéndolo en un paso concreto.

Relacionado: `process-management-pause-step-fix.md` (documento interno).

### 6.2 Transactions — 1 componente

`Manage.php` — trazabilidad de operaciones: la tabla `transactions` con sus
estados `pending` / `processing` / `success` / `failed`.

### 6.3 System — 1 componente

El **monitor de jobs** (`/admin/system/job_monitor`).

### 6.4 Archive — 2 componentes

Los archivos XML/PDF descargados de los PAC.

### 6.5 IssuedInvoice / ReceivedInvoice / ReceivedTaxinvoice

| Módulo | Componentes | Rol |
|--------|-------------|-----|
| `IssuedInvoice` | 2 | Facturas emitidas |
| `ReceivedInvoice` | 3 | Facturas recibidas |
| `ReceivedTaxinvoice` | 2 | Facturas recibidas con impuesto |

### 6.6 Emissionaci — 2 componentes

Tracking de emisiones ACI (sincronización con el ERP de la casa).

---

## 7. Catálogos y configuración

### 7.1 Los 17 catálogos fiscales

Cada uno tiene 4 componentes con el mismo patrón:

```
{Modulo}.php        → listado con filtros y paginación
Create.php          → alta
Update.php          → edición
Read.php / Single.php → detalle
```

Y un componente CRUD en `app/CRUD/{Modulo}Component.php` con la lógica
reutilizable.

> 🔑 **Para crear un catálogo nuevo:** copia el patrón de `Province` (4
> componentes + 1 CRUD + 1 entrada en el nav).

### 7.2 Connection — 5 componentes

`Create.php`, `Lists.php`, `Single.php`, `Update.php`, `HelperTrait.php` — las
conexiones a sistemas externos (ERP, POS, webhooks).

### 7.3 Organization — 5 componentes

Datos de la organización: RUC, DV, logo, sucursales, features.

### 7.4 Database / Table / DatabaseUser — 10 componentes

| Módulo | Componentes | Rol |
|--------|-------------|-----|
| `Database` | `Create`, `Lists`, `Single` | Crear y listar bases de datos de tenants |
| `Table` | 4 | Metadatos de tablas |
| `DatabaseUser` | 3 | Usuarios de base de datos por tenant |

---

## 8. Documentos internos por módulo

La documentación técnica interna del repo Laravel tiene análisis que **no
están publicados** en el sitio. Este es el mapa por módulo:

| Módulo | Documento interno | Líneas |
|--------|-------------------|--------|
| **Zoho** | `plan-zoho-journal-entries.md` | **3,508** |
| | `modulo-zoho-books.md` | 324 |
| | `envio-gje-zoho-books-oauth.md` | — |
| | `auditoria-acciones-zoho.md` | 492 |
| | `zoho-custom-fields-reference.md` | — |
| **Xero** | `integracion-xero.md` | 695 |
| **Cloudbeds** | `integracion-cloudbeds.md` | — |
| | `cloudbeds-bajada-facturas.md` | 398 |
| **DocuClickAI** | `docuclickai-integration.md` | **795** |
| **QuickBooks** | `create-intuit-bills-job.md` | — |
| | `taxtype-peachtree-tax-type.md` | 395 |
| **Clasificación** | `document-classifier-apconecta.md` | — |
| **Catálogos** | `analisis-catalogo-productos-cpbs.md` | **842** |
| **Pagos** | `analisis-migracion-otros-pagos-customer-receipt.md` | **607** |
| **Descuentos** | `descuentos-manuales-invupos-analisis.md` | — |
| **Propuesta** | `analisis-propuesta-integracion-marketman-innova-apcon.md` | 333 |
| **Fuel** | `fuel-station-sales-analysis.md` | — |
| **Identidad** | `d-tipo-ruc-control-flag.md` | — |
| **Marca** | `organization-logo.md` | — |
| **Procesos** | `process-management-pause-step-fix.md` | — |
| **Jobs** | `job-monitor-optimization.md` | — |
| **Colas** | `redis-queues-configuration.md` | — |
| **Cron** | `cron-configuration.md` | — |
| **Producción** | `nginx-production-deployment.md` | **582** |
| **Sistema** | `DOCUCENTER-SYSTEM-ANALYSIS.md` | **922** |
| | `CAMBIOS_IMPLEMENTADOS.md` | — |
| | `COUNTRY_CODE_FIX.md` | — |

> 📖 Estos documentos están en el repositorio del código fuente
> (`docucenter/docs/technical/`). Ver
> [18 - Despliegue y producción](18-despliegue-produccion.md) para los de
> infraestructura.

---

> Anterior: [14 - Referencia API](14-referencia-api.md) ·
> Siguiente: [16 - Arquitectura de testing](16-testing.md)
