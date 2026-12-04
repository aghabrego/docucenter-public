# 07 - Livewire y Panel Admin

> Los **277 componentes Livewire** que implementan el panel administrativo, su
> organización por módulo y las convenciones que rigen sus cambios.

---

## 📑 Índice

1. [Qué es Livewire en este proyecto](#1-que-es-livewire-en-este-proyecto)
2. [Estructura del panel](#2-estructura-del-panel)
3. [Catálogo por módulo](#3-catalogo-por-modulo)
4. [Módulos principales](#4-modulos-principales)
5. [Convenciones](#5-convenciones)
6. [Componentes transversales](#6-componentes-transversales)

---

## 1. Qué es Livewire en este proyecto

El panel administrativo **no** usa controladores CRUD clásicos. Es una
aplicación **Livewire 2** con componentes PHP que renderizan Blade y se
comunican con el navegador por AJAX.

```
routes/web.php
   → /admin/{modulo}/{accion}
      → Componente Livewire (app/Http/Livewire/Admin/{Modulo}/)
         → render()  →  vista Blade
         → métodos públicos  ←  llamados por wire:click, wire:model, etc.
```

### 1.1 El patrón CRUD del framework base

La casa tiene un framework propio (`weirdolabs/weirdopanel`) que provee los
componentes CRUD base. Los 33 componentes en `app/CRUD/` son la implementación
concreta:

```
app/Http/Livewire/Admin/Province.php   ← el componente
app/CRUD/ProvinceComponent.php          ← su lógica CRUD reutilizable
```

> 🔑 **Regla:** el CRUD de un catálogo (provincias, distritos, métodos de pago)
> se implementa una vez en `app/CRUD/` y se reutiliza. No reimplementes listados
> CRUD desde cero.

---

## 2. Estructura del panel

| Ruta | Componentes | Propósito |
|------|-------------|-----------|
| `/admin/*` | ~250 | Panel administrativo |
| `/setting/*` | 12 | Configuración de la cuenta y las integraciones |
| `/reports/*` | 5 | Módulo de reportes (raíz) |
| `/notifications/*` | 1 | Centro de notificaciones |

### 2.1 El Dashboard

`app/Http/Livewire/Admin/Dashboard.php` es el único archivo suelto en
`Admin/`. Muestra el estado de la organización: facturas emitidas, errores
pendientes, estado de las integraciones.

---

## 3. Catálogo por módulo

| Módulo | Componentes | Módulo | Componentes |
|--------|------------|--------|-------------|
| **Sage50** | **31** | Reports | 10 |
| **Einvoice** | **10** | SqlServer | 5 |
| Organization | 5 | Ezee | 5 |
| Connection | 5 | Zoho | 3 |
| WebhookSubscription | 4 | FE | 3 |
| **Catálogos fiscales (17 módulos × 4)** | **68** | EinvoiceDom | 3 |
| DomSerie | 4 | Database | 3 |
| Pacconnection | 4 | DatabaseUser | 3 |
| Planillapanama | 4 | Personalaccess | 3 |
| Connection (email) | 4 | ReceivedInvoice | 3 |
| Configurationinvupos | 4 | IssuedInvoice | 2 |
| Configurationemail | 4 | ReceivedTaxinvoice | 2 |
| Configurationsql | 4 | Emissionaci | 2 |
| Companysession | 4 | Chatbot | 2 |
| Admins | 4 | Archive | 2 |
| Role | 4 | SageeventReport | 2 |
| Table | 4 | Transactions | 1 |
| User | 4 | System | 1 |
| Destinationoperation | 4 | Processmanagement | 1 |
| Destinationcountryoperation | 4 | Notifications | 1 |
| Deliveryform | 4 | ImportSettings | 1 |
| Corregimiento | 4 | DocumentAI | 1 |
| Contributortype | 4 | | |
| District | 4 | | |
| Province | 4 | | |
| Natureoperation | 4 | | |
| Objectretention | 4 | | |
| Paymenttime | 4 | | |
| Receivertype | 4 | | |
| Typeoperation | 4 | | |
| Typedocument | 4 | | |
| Typesalestransaction | 4 | | |
| Typepaymentmethod | 4 | | |
| Typepaymentinvupos | 4 | | |
| Typepaymentlightspeed | 4 | | |
| Typepaymentfikable | 4 | | |
| Typediscountinvupos | 4 | | |
| Taxinvupos | 4 | | |
| Purchasecategoryinvupos | 4 | | |
| Itemcategoryinvupos | 4 | | |
| Itemsubcategoryinvupos | 4 | | |
| Itemclass | 4 | | |
| JournalCashierItemInvupos | 4 | | |

### 3.1 El patrón de los 4 componentes

17 catálogos fiscales comparten exactamente **4 componentes** cada uno:

| Componente | Rol |
|------------|-----|
| `{Modulo}.php` | Listado (tabla, filtros, paginación) |
| `Create.php` | Formulario de alta |
| `Update.php` | Formulario de edición |
| `Read.php` / `Single.php` | Lectura del detalle |

> 🔑 **Consecuencia:** un catálogo nuevo son 4 componentes + 1 entrada en
> `app/CRUD/`. Si solo hay 3 o 5 componentes en un módulo, es porque alguno se
> fusionó o se splitter.

---

## 4. Módulos principales

### 4.1 Sage50 — 31 componentes

El módulo más grande del panel: es la interfaz con el ERP local.

| Grupo | Componentes |
|-------|-------------|
| **Clientes** | `Customer`, `CustomerExp`, `Customersingle`, `Customerexpsingle` |
| **Proveedores** | `Vendor` |
| **Productos** | `Product`, `ProductExp` |
| **Ventas** | `SaleOrden`, `SaleOrdenShow`, `SaleSeat`, `Saleseatsingle`, `Salesingle`, `Salesrepidsingle`, `SaleOrderExport`, `SaleSeatExport`, `SaleOrdenExport` |
| **Compras** | `PurchaseOrden`, `PurchaseSeat`, `Purchaseseatsingle`, `PurchaseOrderExport`, `PurchaseSeatExport` |
| **Diario** | `DailyEntry`, `DailyEntryExport` |
| **Fuel station** | `CreateFuelSale` |
| **Configuración** | `GeneralSettings` |
| **Otros** | `Import`, `UserByProductClass`, `UserBySalesRepId`, `HelperTrait` |

> Nota: `SaleOrden` y `PurchaseOrden` usan la grafía con **"n"** al final
> (`Orden`), no `Order`. Es una inconsistencia heredada del código original.

### 4.2 Einvoice — 10 componentes

Gestión de facturas electrónicas: emitidas, recibidas, recibidas con impuesto,
series DOM y configuración de la conexión PAC.

| Componente | Rol |
|------------|-----|
| `Create.php`, `Read.php`, `Show.php`, `Single.php` | CRUD de facturas |
| `CreateFast.php`, `CreateFastJob.php` | Emisión rápida (sincrónica y por job) |
| `Configuration.php` | Configuración de facturación de la organización |
| `CustomerSupplier.php` | Asignación de cliente/proveedor |
| `AssignBranch.php` | Asignación de sucursal |

El módulo `EinvoiceDom` (3 componentes) gestiona los documentos fiscales de
República Dominicana, y `Pacconnection` (4) la conexión con el PAC.

### 4.3 Reports — 10 componentes

Módulo de reportes y monitoreo:

| Componente | Rol |
|------------|-----|
| `PacErrorsDashboard.php` | Dashboard de errores del PAC |
| `AccountingMappingManager.php` | Mapeo contable |
| `MassEmissionMonitor.php` | Monitoreo de emisiones masivas |
| `QuickBooksSyncMonitor.php` | Monitoreo de sync con QuickBooks |
| `ZohoSyncMonitor.php` | Monitoreo de sync con Zoho |
| `AiUsageMonitor.php` | Uso de IA |
| `ServerMonitor.php` | Estado del servidor |
| `FuelSalesReport.php`, `FuelRangeReport.php`, `FuelShiftsReport.php` | Reportes de fuel station |

### 4.4 Configuración (`/setting/*`) — 12 componentes

| Componente | Configura |
|------------|-----------|
| `Profile` | Perfil del usuario |
| `LoginSecurity` | 2FA |
| `Extraction` | Extracción de configuración |
| `Import` | Importación genérica |
| `ImportInvupos` / `Invupos` | Módulo InvuPOS |
| `ImportSage50` | Módulo Sage 50 |
| `ImportSqlserver` | Módulo SQL Server |
| `ImportCloudbeds` | Módulo Cloudbeds |
| `ImportFikable` | Módulo Fikable |
| `Enhanced/InvuposEnhanced` | Versión mejorada de InvuPOS |
| `Enhanced/ImportEnhanced` | Versión mejorada de importación |

### 4.5 Módulos de operaciones especiales

| Módulo | Componentes | Propósito |
|--------|-------------|-----------|
| `DocumentAI` | 1 | `TrainingManager` — gestión del entrenamiento de modelos |
| `Chatbot` | 2 | Configuración del chatbot y reportes |
| `Processmanagement` | 1 | Gestión de procesos (pausa/reanudación por paso) |
| `SqlServer` | 5 | Módulo fuel station |
| `Ezee` | 5 | Facturación de huéspedes (PMS Ezeete): `Create`, `Read`, `Show`, `Single`, `RegisteredOrders` |
| `Zoho` | 3 | Mapeo de cuentas a Zoho |
| `Connection` | 5 | Conexiones a sistemas externos |
| `Planillapanama` | 4 | Planilla Panamá |
| `Archive` | 2 | Archivos históricos |
| `Transactions` | 1 | Trazabilidad de operaciones |

---

## 5. Convenciones

### 5.1 Reglas obligatorias

| Regla | Detalle |
|-------|---------|
| **Nunca** modificar `->layout()` de un componente existente | Rompe el layout del panel. El layout se cambia en la vista Blade, no en el componente |
| Propiedades públicas = estado del componente | Se serializan al navegador; no poner datos sensibles ahí |
| Los métodos públicos son la API del componente | Lo que el JS puede invocar |
| `use Livewire\WithPagination` para listados | La paginación server-side es el estándar |
| Comentarios y textos en español | Convención del proyecto |

### 5.2 Estructura típica de un componente

```php
<?php

namespace App\Http\Livewire\Admin;

use Livewire\Component;
use Livewire\WithPagination;

class Province extends Component
{
    use WithPagination;

    // Propiedades públicas: estado visible en el navegador
    public $search = '';
    public $selectedProvinceId = null;

    // Render: la vista Blade asociada
    public function render()
    {
        return view('livewire.admin.province', [
            'provinces' => ...,
        ]);
    }
}
```

> 🔑 **Al agregar un componente:** el nombre de la clase debe coincidir con el
> nombre del archivo, y el componente debe estar en el subdirectorio del módulo
> dentro de `Admin/`.

---

## 6. Componentes transversales

### 6.1 Reportes (raíz)

| Componente | Rol |
|------------|-----|
| `Report.php` | Generador de reportes |
| `Chart.php` | Gráficos |
| `Viewreport.php` | Vista de un reporte |
| `Singleviewreport.php` | Vista de un registro individual |
| `ReportFilters.php` | Filtros guardados (con `FilterReport`) |

### 6.2 Notificaciones

`app/Http/Livewire/Notifications/NotificationCenter.php` — centro de
notificaciones del usuario, alimentado por la tabla `notifications` de Laravel.

### 6.3 Trait `DataViewer`

Usado por ~20 modelos del tenant para el filtrado y la paginación server-side
en el panel:

| Modelo | Estado |
|--------|--------|
| `CustomersImp`, `VendorsImp`, `ProductsImp` | Listados del ERP con filtros |
| `SalesHeaderImp`, `PurchaseHeaderExp` | Ventas y compras |
| `CustomerReceiptHeaderExp`, `CustomerReceiptHeaderImp` | Recibos |
| `VendorPaymentHeaderExp`, `VendorPaymentHeaderImp` | Pagos a proveedores |

> 🔑 `DataViewer` + `UpdateSentAndError` son la combinación de un modelo
> "listable en el panel" y "sincronizable con el ERP".

---

> Siguiente: [08 - Migraciones y base de datos](08-migraciones-bd.md)
