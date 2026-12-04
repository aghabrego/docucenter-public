# 08 - Migraciones y Base de Datos

> Las **156 migraciones** de `database/migrations/`, el esquema real del sistema
> y la diferencia crítica entre las tablas de la BD principal y las del tenant.

---

## 📑 Índice

1. [Las dos capas de persistencia](#1-las-dos-capas-de-persistencia)
2. [Las migraciones](#2-las-migraciones)
3. [Cronología](#3-cronologia)
4. [Migraciones por dominio](#4-migraciones-por-dominio)
5. [El esquema del tenant: stubs vs migraciones](#5-el-esquema-del-tenant-stubs-vs-migraciones)
6. [Patrones de migración](#6-patrones-de-migracion)
7. ["Correr" migraciones contra todos los tenants](#7-correr-migraciones-contra-todos-los-tenants)

---

## 1. Las dos capas de persistencia

| Capa | Base de datos | Creación del esquema | Migraciones |
|------|---------------|----------------------|-------------|
| **Principal** | `mysql` | **Migraciones de Laravel** | 156 |
| **Tenant** | `9_734_1672_56` (una por org) | **Stubs `.sql.stub`** | Ninguna |

```
┌─────────────────────────────────────┐
│  BD PRINCIPAL                       │
│  156 migraciones de Laravel         │
│  + 51 stubs (solo para crear el DB) │
└──────────────┬──────────────────────┘
               │  useDatabase($org->database)
               ▼
┌─────────────────────────────────────┐
│  BD TENANT                          │
│  Esquema definido en stubs .sql     │
│  Tablas replicadas por organización │
└─────────────────────────────────────┘
```

> 🔑 **Consecuencia práctica:** una migración de Laravel solo altera la **BD
> principal**. Para alterar una tabla del tenant hay que escribir un
> **comando Artisan** que itere las organizaciones (ver
> [sección 7](#7-correr-migraciones-contra-todos-los-tenants)).

---

## 2. Las migraciones

| Métrica | Valor |
|---------|-------|
| Total | **156** |
| Rango temporal | `2024_04_25` → `2026_11_06` |
| Crea tablas (`create_*`) | 62 |
| Agrega columnas/índices (`add_*`) | 66 |
| Otras (renombres, drops, datos) | 16 |

### 2.1 Convención de nombres

```bash
YYYY_MM_DD_HHMMSS_descripcion_en_espanol.php
```

| Ejemplo | Qué hace |
|---------|----------|
| `2026_05_02_000001_create_dom_series_table.php` | Crea la tabla `dom_series` |
| `2026_08_20_155936_create_taxes_invupos_table.php` | Crea `taxes_invupos` |
| `2026_08_03_210000_add_id_categoria_padre_to_item_sub_categories_invupos_table.php` | Agrega una columna |
| `2026_07_24_120000_add_indexes_to_jobs_tables.php` | Agrega índices |

---

## 3. Cronología

| Año | Migraciones | Periodo activo |
|-----|-------------|-----------------|
| 2024 | 40 | Estructura inicial: InvuPOS, configuración, catálogos |
| 2025 | 50 | QuickBooks, Lightspeed, Zoho, transacciones, features |
| 2026 | 54 | Digifact, DOM, Cloudbeds, índices, optimizaciones |

### 3.1 Hitos

| Fecha | Migración / cambio | Significado |
|-------|-------------------|-------------|
| 2024-05-31 | `create_configurationinvuposorganizations_table` | Arranque del módulo InvuPOS |
| 2024-09-27 | `create_import_configuration_magayas_table` | Importación Magaya |
| 2024-12-29 | `create_configuration_sql_server_organizations_table` | Módulo SQL Server |
| 2025-01-23 | `create_quickbooks_configurations_table` | QuickBooks Online |
| 2025-02-10 | `create_import_configuration_fikables_table` | Fikable |
| 2025-03-27 | `create_lightspeed_configurations_table` | Lightspeed Retail |
| 2025-09-09 | `add_system_features_to_organizations_table` | **Feature flags por organización** |
| 2026-07-24 | `add_indexes_to_jobs_tables` | Optimización de las colas |
| 2026-10-29 | `create_import_configuration_cloudbeds_table` | Cloudbeds |
| 2026-10-30 | `add_feature_cloudbeds_to_organizations_table` | Feature de Cloudbeds |
| 2026-11-06 | `add_zoho_customer_to_zoho_account_maps_table` | Mapeo de clientes Zoho |

---

## 4. Migraciones por dominio

### 4.1 Configuración por organización

| Tabla | Migración |
|-------|-----------|
| `configuration_invupos_organizations` | `2024_05_31_215344_create_...` + 12 incremental |
| `configuration_email_organizations` | + `2025_04_20_151252_add_doccucenter_mail_as_additional_...` |
| `configuration_sql_server_organizations` | `2024_12_29_154311_create_...` |
| `import_invupos_settings` | `2024_06_29_154219_create_...` + 3 incremental |
| `import_magaya_settings` | `2024_09_27_023619_create_...` |
| `import_sql_server_settings` | `2025_01_04_192841_create_...` |
| `import_f_f_settings` | `2025_01_12_162329_create_...` |
| `import_fikables_settings` | `2025_02_10_005116_create_...` |
| `import_cloudbeds_settings` | `2026_10_29_000001_create_...` |
| `quickbooks_configurations` | `2025_01_23_000000_create_...` |
| `lightspeed_configurations` | `2025_03_27_183552_create_...` |
| `lightspeed_serie_r_shop_configurations` | — |
| `zoho_account_maps` | + `2026_11_06_000001_add_zoho_customer_...` |
| `cloudbeds_item_maps` | `2026_10_28_000004_create_...` |

> 🔑 **La tabla `organizations` acumula ~25 migraciones.** Cada integración
> nueva agrega sus columnas de configuración ahí: `document_number`,
> `purchase_order_number`, `feature_*`, `codigo_sucursal`, `logo_path`,
> `apply_discounts`, `customer_id_match_mode`, `respect_declared_d_tipo_ruc`,
> `daily_report_*`, `google_drive_*`, `send_daily_report`.

### 4.2 Transacciones y trazabilidad

| Tabla | Nota |
|-------|------|
| `transactions` | Creada en `2025_04_20_223516`; ampliada en `2025_08_20` y `2025_09_13` con `status`, `error_message`, `success_message`, `attempts`, `last_attempt_at`, `completed_at` |

### 4.3 Integración InvuPOS

| Migración | Qué hace |
|-----------|----------|
| `2026_08_11_000001_create_journal_cashier_items_invupos_table` | Crea la tabla de ítems de caja |
| `2026_08_20_155936_create_taxes_invupos_table` | Crea los impuestos de InvuPOS |
| `2026_08_03_20351x_add_id_externo_to_*` | **5 migraciones** que agregan `id_externo` a 5 tablas |
| `2026_08_03_210000_add_id_categoria_padre_to_item_sub_categories_invupos_table` | Jerarquía de categorías |

> La nomenclatura `id_externo` es clave: es el identificador del **otro
> sistema** (InvuPOS), usado para emparejar registros sin depender del
> autoincremental de DocuCenter.

### 4.4 Features del sistema

| Migración | Qué hace |
|-----------|----------|
| `2025_09_09_055646_add_system_features_to_organizations_table` | Agrega las columnas `feature_*` a `organizations` |
| `2026_10_30_000001_add_feature_cloudbeds_to_organizations_table` | Agrega `feature_cloudbeds` |

### 4.5 Índices

| Migración | Qué hace |
|-----------|----------|
| `2026_07_24_120000_add_indexes_to_jobs_tables` | Optimiza las consultas sobre las colas |

### 4.6 Módulo Fuel Station

Las 7 migraciones de las tablas `ST*` están en **`tests/Feature/Migrations/`**,
no en `database/migrations/`:

| Migración | Tabla |
|-----------|-------|
| `create_st_invoice_headers_table.php` | `ST_InvoiceHeaders` |
| `create_st_invoice_details_table.php` | `ST_InvoiceDetails` |
| `create_st_vendors_table.php` | `ST_Vendors` |
| `create_st_cost_of_goods_table.php` | `ST_CostOfGoods` |
| `create_st_food_cost_by_item_table.php` | `ST_FoodCostByItem` |
| `create_st_theoretical_costof_goods_by_date_table.php` | `ST_TheoreticalCostofGoodsByDate` |
| `create_st_site_sub_period_table.php` | `ST_SiteSubPeriod` |

> 🔑 **Por qué están en `tests/`:** las tablas `ST*` viven en un **SQL Server
> externo**, no en MariaDB. Sus "migraciones" son fixtures de test que
> reconstruyen el esquema en el entorno de pruebas.

---

## 5. El esquema del tenant: stubs vs migraciones

### 5.1 Las tablas del tenant NO tienen migraciones

El esquema de las tablas de negocio del tenant está definido en **51 stubs
`.sql.stub`** en `app/Models/stubs/`.

| Stub | Tabla |
|------|-------|
| `fe_header.sql.stub` | `fe_header` (57 columnas + 12 índices) |
| `fe_detail.sql.stub` | `fe_detail` |
| `fe_payment.sql.stub` | `fe_payment` |
| `Chart_Exp.sql.stub` | `Chart_Exp` (~136 columnas) |
| `Customers_Exp.sql.stub` / `Customers_Imp.sql.stub` | Clientes |
| `Vendors_Exp.sql.stub` / `Vendors_Imp.sql.stub` | Proveedores |
| `Products_Exp.sql.stub` / `Products_Imp.sql.stub` | Productos |
| `Sales_Header_Imp.sql.stub`, `Sales_Detail_Imp.sql.stub`, `Sales_Detail_Imp_Discounts.sql.stub` | Ventas |
| `SalesOrder_Header_Exp/Imp.sql.stub`, `SalesOrder_Detail_Exp/Imp.sql.stub` | Órdenes de venta |
| `SalesInvoice_Header_Exp.sql.stub`, `SalesInvoice_Detail_Exp.sql.stub` | Facturas de venta |
| `Purchase_Header_Exp/Imp.sql.stub`, `Purchase_Detail_Exp/Imp.sql.stub` | Compras |
| `PurOrdr_Header_Exp.sql.stub`, `PurOrdr_Detail_Exp.sql.stub` | Órdenes de compra |
| `GJE_Header_Imp.sql.stub`, `GJE_Detail_Imp.sql.stub`, `gje_header_exp.sql.stub`, `gje_detail_exp.sql.stub` | Diario general |
| `Vendor_Payment_Header_Exp/Imp.sql.stub`, `Vendor_Payment_Detail_Exp/Imp.sql.stub` | Pagos a proveedores |
| `customer_receipt_header_imp.sql.stub`, `customer_receipt_detail_imp.sql.stub`, `Customer_Receipt_Header_Exp.sql.stub`, `Customer_Receipt_Detail_Exp.sql.stub` | Recibos |
| `Customer_Credit_Memo_Header_Imp.sql.stub`, `Customer_Credit_Memo_Detail_Imp.sql.stub` | Notas de crédito |
| `Jobs_Exp.sql.stub`, `Jobs_Imp.sql.stub`, `Job_Phases_Exp.sql.stub`, `Job_Cost_Codes_Exp.sql.stub` | Planilla |
| `InventoryAdjust_Imp.sql.stub` | Inventario |
| `CompanySession.sql.stub` | Sesión Sage50 |
| `customer_note.sql.stub` | Notas de cliente |
| `SageConnectTransferSummary.sql.stub` | Resumen de transferencias |
| `migrations.sql.stub` | Control de migraciones del tenant |
| `sessions.sql.stub` | Sesiones del tenant |
| `Create_Database.sql.stub` | **Crea la base de datos** |

### 5.2 El flujo de creación

```
Fillable::createDatabase($nombre)
   └─ lee Create_Database.sql.stub → CREATE DATABASE

Modelo con trait ActiveCreateTables
   └─ al primer acceso verifica que la tabla exista
      └─ si falta, la crea desde su .sql.stub

Comando Core/InicializarTablasOrganizacion
   └─ crea las 42 tablas faltantes de un tenant
```

### 5.3 ⚠️ La trampa de los stubs

> **Editar un `.sql.stub` NO altera las bases ya creadas.**
> El stub solo se usa al **crear** la tabla. Para cambiar el esquema de los
> tenants existentes hay que escribir un **comando Artisan** que itere todas
> las organizaciones (ver [sección 7](#7-correr-migraciones-contra-todos-los-tenants)).

Los stubs de `fe_header`, `Chart_Exp` y `fe_detail` **sí** tienen su ALTER en
comandos dedicados (por ejemplo `fe-header:expand-dnrodf` para ampliar
`dNroDF` de `varchar(10)` a `varchar(29)`).

---

## 6. Patrones de migración

### 6.1 Migración estándar de Laravel

```php
// database/migrations/2026_05_02_000001_create_dom_series_table.php
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('dom_series', function (Blueprint $table) {
            $table->id();
            $table->string('code')->unique();
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('dom_series');
    }
};
```

### 6.2 Migración con datos de ejemplo

Cuando la tabla es un catálogo fiscal, la migración inserta las filas base:

```php
public function up(): void
{
    Schema::create('type_documents', function (Blueprint $table) { /* ... */ });

    TypeDocument::insert([
        ['id' => 1, 'code' => '01', 'name' => 'Factura'],
        // ...
    ]);
}
```

### 6.3 Migración "alter en todas las BDs"

Cuando la migración afecta una tabla que existe en la BD principal **y** en
los tenants, el patrón es iterar:

```php
public function up(): void
{
    Schema::table('organizations', function (Blueprint $table) {
        $table->boolean('feature_cloudbeds')->default(false);
    });
}
```

> Para las tablas del tenant, esto **no aplica**: se resuelve con un comando
> Artisan dedicado.

---

## 7. "Correr" migraciones contra todos los tenants

Como las tablas del tenant no tienen migraciones, el sistema usa **comandos
Artisan** que recorren las organizaciones.

### 7.1 El patrón

```php
// Un comando de Maintenance o Configuration:
// 1. Obtiene todas las organizaciones
// 2. Por cada una: setCustomConnection() → altera → setDefaultConnection()
// 3. Reporta el resultado por organización
```

Comandos representativos:

| Comando | Qué altera |
|---------|-----------|
| `db:add-column-to-organizations-table {table} {column} {type}` | Columnas en `organizations` |
| `db:add-index-to-organizations-table` | Índices en `organizations` |
| `db:alter-column-type` | Tipo de dato, en todas las BD |
| `db:alter-increment {table} {column}` | Auto-incremental |
| `fe-header:expand-dnrodf` | Amplía `dNroDF` en `fe_header` |
| `maintenance:add-parent-header-id-sales-header-imp` | Agrega `parent_header_id` + backfill |

### 7.2 Reglas de seguridad

> ⚠️ **Estos comandos tocan TODAS las bases de datos de los clientes.**

| Regla | Detalle |
|-------|---------|
| Prueba primero en una organización | Usa `--organization_id=` |
| Pide confirmación interactiva | Salvo que se pase `--force` |
| Es idempotente | Verifica si la columna ya existe antes de agregarla |
| Reporta por organización | Para saber a quién le aplicó y a quién no |

---

> Siguiente: [09 - Traits, utils y helpers](09-traits-utils-helpers.md)
