# 02 - Modelo de Datos

> Catálogo de los **125 modelos Eloquent** de `app/Models/`, agrupados por
> dominio funcional, con sus tablas, claves primarias, traits y ubicación en el
> esquema multi-tenant.

---

## 📑 Índice

1. [Arquitectura de persistencia](#1-arquitectura-de-persistencia)
2. [Convención de nombres Exp/Imp](#2-convencion-de-nombres-expimp)
3. [Catálogo por dominio funcional](#3-catalogo-por-dominio-funcional)
4. [Detalle de los modelos clave](#4-detalle-de-los-modelos-clave)
5. [Global Scopes](#5-global-scopes)
6. [Stubs SQL: el esquema del tenant](#6-stubs-sql-el-esquema-del-tenant)
7. [Tablas más grandes](#7-tablas-mas-grandes)
8. [Catálogo completo](#8-catalogo-completo)

---

## 1. Arquitectura de persistencia

DocuCenter usa **schema-per-tenant**: cada organización tiene su **propia base
de datos física**. No hay columna `organization_id` en las tablas de negocio.

### 1.1 Las dos bases de datos

```
┌──────────────────────────────────────────────────────────────┐
│  BD PRINCIPAL                                                  │
│  (conexión `mysql` / `catalog`)                                │
│                                                              │
│  organizations · users · organizations_user · roles            │
│  pac_connections · transactions · archives                   │
│  webhook_subscriptions · webhook_logs                        │
│  pac_emission_errors · validation_failure_logs               │
│  chatbot_configurations · chatbot_reports                     │
│  document_classifications · document_ai_training_documents   │
│  configuration_*_organizations · *_configurations             │
│  import_*_settings · zoho_account_maps                        │
│  Catálogos fiscales y geografía                                │
└──────────────────────┬───────────────────────────────────────┘
                       │  DB::connection()->useDatabase($org->database)
                       ▼
┌──────────────────────────────────────────────────────────────┐
│  BD TENANT  (una por organización)                             │
│  (vía trait `CustomConnection`)                               │
│                                                              │
│  fe_header · fe_detail · fe_payment                           │
│  Customers_Exp/Imp · Vendors_Exp/Imp · Products_Exp/Imp       │
│  Sales_* · Purchase_* · PurOrdr_*                             │
│  GJE_* · Chart_Exp · Vendor_Payment_*                         │
│  Customer_Receipt_* · Customer_Credit_Memo_*                  │
│  Jobs_* · Job_Cost_Codes_Exp · InventoryAdjust_Imp            │
└──────────────────────────────────────────────────────────────┘
```

### 1.2 Distribución de los 125 modelos

| Ubicación | Trait | Cantidad | Significado |
|-----------|-------|----------|-------------|
| **Tenant** | `CustomConnection` | 106 | Datos de negocio; cambian de BD según la organización activa |
| **Principal** | `CatalogConnection` | 69 | Configuración, catálogos y auditoría; usan un segundo PDO a la BD principal |
| **Ambas** | `CustomConnection` + `CatalogConnection` | 10 | Modelos transversales que necesitan leer catálogos y escribir en el tenant |
| Sin trait de conexión | — | 7 | Modelos con conexión explícita (`sqlsrv`) o sin relación directa |

> 🔑 **Por qué `CatalogConnection` existe:** leer catálogos fiscales usando la
> conexión del tenant "ensucia" la conexión global. Con un segundo PDO a la
> BD principal, `setCustomConnection()` y `setDefaultConnection()` siguen
> siendo necesarios y seguros.

### 1.3 Los tres modelos `sqlsrv`

Los modelos del módulo Fuel Station apuntan a **SQL Server**, no a MariaDB:

| Modelo | Tabla | Contenido |
|--------|-------|-----------|
| `STInvoiceHeaders` | `ST_InvoiceHeaders` | Cabecera de facturas de estación de servicio |
| `STInvoiceDetails` | `ST_InvoiceDetails` | Detalle de las facturas |
| `STVendors` | `ST_Vendors` | Proveedores del fuel station |
| `STCostOfGoods` | `ST_CostOfGoods` | Costos de mercadería |
| `STFoodCostByItem` | `ST_FoodCostByItem` | Costo de alimentos por ítem |
| `STTheoreticalCostofGoodsByDate` | `ST_TheoreticalCostofGoodsByDate` | Costo teórico por fecha |
| `STSiteSubPeriod` | `ST_SiteSubPeriod` | Periodo por sede |

Usan el trait `TableDetailsTrait`, que hace **introspección del esquema** con
Doctrine SchemaManager sobre la conexión `sqlsrv`.

---

## 2. Convención de nombres Exp/Imp

Es la convención más importante del modelo de datos. Define la **dirección** del
sincronismo con el ERP (Sage 50 / ACI Cloud).

| Sufijo | Dirección | Significado | Tracking |
|--------|-----------|-------------|----------|
| **`Exp`** | Sage50 → DocuCenter | Datos **exportados** desde el ERP hacia DocuCenter | Lectura |
| **`Imp`** | DocuCenter → Sage50 | Datos **importados** hacia el ERP, con estado de envío | `Enviado` / `Error` |

### 2.1 Pares Exp/Imp

| Concepto | Exportado (Exp) | Importado (Imp) |
|----------|-----------------|------------------|
| Clientes | `CustomersExp` | `CustomersImp` |
| Proveedores | `VendorsExp` | `VendorsImp` |
| Productos | `ProductsExp` | `ProductsImp` |
| Ventas | — | `SalesHeaderImp`, `SalesDetailImp`, `SalesDetailImpDiscounts` |
| Órdenes de venta | `SalesOrderHeaderExp`, `SalesOrderDetailExp` | `SalesOrderHeaderImp`, `SalesOrderDetailImp` |
| Facturas de venta | `SalesInvoiceHeaderExp`, `SalesInvoiceDetailExp` | — |
| Compras | `PurchaseHeaderExp`, `PurchaseDetailExp` | `PurchaseHeaderImp`, `PurchaseDetailImp` |
| Órdenes de compra | `PurOrdrHeaderExp`, `PurOrdrDetailExp` | — |
| Diario general | `GJEHeaderExp`, `GJEDetailExp` | `GJEHeaderImp`, `GJEDetailImp` |
| Pagos a proveedores | `VendorPaymentHeaderExp`, `VendorPaymentDetailExp` | `VendorPaymentHeaderImp`, `VendorPaymentDetailImp` |
| Recibos | `CustomerReceiptHeaderExp`, `CustomerReceiptDetailExp` | `CustomerReceiptHeaderImp`, `CustomerReceiptDetailImp` |
| Notas de crédito | — | `CustomerCreditMemoHeaderImp`, `CustomerCreditMemoDetailImp` |

### 2.2 El trait `UpdateSentAndError`

Los modelos `Imp` usan este trait para registrar el resultado del envío al ERP:

| Campo | Tipo | Significado |
|-------|------|-------------|
| `Enviado` | `tinyint(1)` | ¿Se envió al ERP? |
| `Error` | `tinyint(1)` | ¿Falló el envío? |

> 🔑 **Patrón de reintento:** los jobs que fallan dejan `Error = 1`. El
> scheduler o el job de reintento (`BulkTransactionRetrySystem`) los vuelve a
> procesar. Ver [04 - Jobs y colas](04-jobs-colas.md).

### 2.3 Claves primarias compuestos

Varias tablas del tenant tienen PK compuestas (no autoincrementales):

| Modelo | Clave primaria |
|--------|----------------|
| `GJEHeaderExp` | `['ID_compania', 'Transaction_Id']` |
| `GJEDetailExp` | `['ID_compania', 'Transaction_Id', 'Row_Index']` |

Others usan PK heredadas del ERP: `CustomersExp` (`ID`), `ProductsExp` (`ID`),
`SalesHeaderImp` (`ID`), `PurchaseHeaderExp` (`PurchaseID`),
`PurchaseDetailExp` (`RowIndex`), `CustomerReceiptHeaderExp` (`Transaction_Id`),
`VendorPaymentHeaderExp` (`TransactionID`).

---

## 3. Catálogo por dominio funcional

### 3.1 Organizaciones, usuarios y seguridad

| Modelo | Tabla | PK | Rol |
|--------|-------|----|-----|
| `Organization` | `organizations` | `id` | **573 líneas.** La organización cliente: RUC, DV, base de datos, features, logo, planes, sucursales |
| `User` | `users` | `id` | **443 líneas.** Usuarios, organizaciones, preferencias, 2FA, roles, caché de org activa |
| `Role` | — | — | Extiende `DynamicAclRole` (paquete DynamicAcl) |
| `LoginSecurity` | — | — | Configuración 2FA por usuario |
| `SystemToken` | — | — | Tokens del sistema (OAuth, API keys) con expiración |
| `Personalaccesstoken` | — | — | Token Sanctum extendido con `organization_id` + `point_sale` |
| `Databases` | `databases` | `id` | Registro de bases de datos de tenants |
| `DatabaseUser` | `database_users` | `id` | Usuarios de base de datos por tenant |
| `Companysession` | `CompanySession` | `id` | **394 líneas.** Sesión de compañía Sage50, `db_password` cifrado |
| `Connection` | `connections` | `id` | **256 líneas.** Conexiones a sistemas externos |
| `Table` | `tables` | `id` | Metadatos de tablas |
| `Migration` | `migrations` | — | Control de migraciones por tenant |
| `Archive` | `archives` | `id` | Archivos históricos |
| `Transaction` | `transactions` | `id` | **251 líneas.** Trazabilidad de operaciones |

### 3.2 Facturación electrónica (Panamá)

| Modelo | Tabla | PK | Rol |
|--------|-------|----|-----|
| `FeHeader` | `fe_header` | `id` | **433 líneas, 57 columnas.** Cabecera de la factura electrónica: CUFE, emisor, receptor, totales, sync QuickBooks, retenciones |
| `FeDetail` | `fe_detail` | `id` | Líneas de detalle (producto, cantidad, precio, ITBMS) |
| `FePayment` | `fe_payment` | `id` | Formas de pago |
| `Pacconnection` | `pac_connections` | `id` | Endpoint, token, `branch_code`, `billing_point` por organización |
| `PacEmissionError` | `pac_emission_errors` | `id` | **246 líneas.** Log de errores con request/response completos |
| `DomSerie` | `dom_series` | `id` | Series DGII e-NCF por tipo y organización |
| `Emissionaci` | `emissions_aci` | `id` | Tracking de emisiones ACI |
| `Typedocument` | `type_documents` | `id` | Catálogo de tipos de documento fiscal |

### 3.3 Documentos fiscales (República Dominicana)

| Modelo | Tabla | PK | Rol |
|--------|-------|----|-----|
| `DomSerie` | `dom_series` | `id` | Series e-NCF DGII (tipos 31–47) |
| `Typedocument` | `type_documents` | `id` | Tipos de documento dominicanos |

> La distinción-PA/DOM se apoya en `Organization.codigo_sistema`.

### 3.4 ERP interno — Exp/Imp

| Concepto | Modelos | Tablas |
|----------|---------|--------|
| Clientes | `CustomersExp`, `CustomersImp` | `Customers_Exp`, `Customers_Imp` |
| Notas de cliente | `CustomerNote` | `customer_note` |
| Proveedores | `VendorsExp`, `VendorsImp` | `Vendors_Exp`, `Vendors_Imp` |
| Productos | `ProductsExp`, `ProductsImp` | `Products_Exp`, `Products_Imp` |
| Ventas | `SalesHeaderImp`, `SalesDetailImp`, `SalesDetailImpDiscounts` | `Sales_Header_Imp`, `Sales_Detail_Imp`, `Sales_Detail_Imp_Discounts` |
| Órdenes de venta | `SalesOrderHeaderExp/Imp`, `SalesOrderDetailExp/Imp` | `SalesOrder_Header_Exp/Imp`, `SalesOrder_Detail_Exp/Imp` |
| Facturas de venta | `SalesInvoiceHeaderExp`, `SalesInvoiceDetailExp` | `SalesInvoice_Header_Exp`, `SalesInvoice_Detail_Exp` |
| Vendedores | `SalesRepresentativeExp` | `Sales_Representative_Exp` |
| Compras | `PurchaseHeaderExp/Imp`, `PurchaseDetailExp/Imp` | `Purchase_Header_Exp/Imp`, `Purchase_Detail_Exp/Imp` |
| Órdenes de compra | `PurOrdrHeaderExp`, `PurOrdrDetailExp` | `PurOrdr_Header_Exp`, `PurOrdr_Detail_Exp` |
| Diario general | `GJEHeaderExp/Imp`, `GJEDetailExp/Imp` | `gje_header_exp`, `GJE_Header_Imp`, `gje_detail_exp`, `GJE_Detail_Imp` |
| Plan de cuentas | `ChartExp` | `Chart_Exp` |
| Pagos a proveedores | `VendorPaymentHeaderExp/Imp`, `VendorPaymentDetailExp/Imp` | `Vendor_Payment_*` |
| Recibos | `CustomerReceiptHeaderExp/Imp`, `CustomerReceiptDetailExp/Imp` | `Customer_Receipt_*` |
| Notas de crédito | `CustomerCreditMemoHeaderImp`, `CustomerCreditMemoDetailImp` | `Customer_Credit_Memo_*` |
| Inventario | `InventoryadjustImp` | `InventoryAdjust_Imp` |
| Importación genérica | `SaleImport` | — |
| Resumen de transferencias | `SageConnectTransferSummary` | `SageConnectTransferSummary` |
| Asignación de sucursal | `CustomerSupplierBranchAssignment` | `customer_supplier_branch_assignments` |

### 3.5 Configuración por organización

| Modelo | Tabla | Configura |
|--------|-------|-----------|
| `Configurationemailorganization` | `configuration_email_organizations` | Correo saliente por organización |
| `Configurationinvuposorganization` | `configuration_invupos_organizations` | Credenciales InvuPOS |
| `Configurationsqlorganization` | `configuration_sql_server_organizations` | Conexión SQL Server |
| `QuickbooksConfiguration` | `quickbooks_configurations` | OAuth QuickBooks + config |
| `Lightspeedconfiguration` | `lightspeed_configurations` | OAuth Lightspeed Retail |
| `LightspeedSerieRShopConfiguration` | `lightspeed_serie_r_shop_configurations` | OAuth Lightspeed Serie R |
| `AlohaApiSetting` | `aloha_api_settings` | API Aloha (fuel station) |
| `ImportConfiguration` | `import_settings` | Configuración genérica de importación |
| `ImportConfigurationInvupos` | `import_invupos_settings` | Importación InvuPOS |
| `ImportConfigurationMagaya` | `import_magaya_settings` | Importación Magaya |
| `ImportConfigurationSqlserver` | `import_sql_server_settings` | Importación SQL Server |
| `ImportConfigurationFikable` | `import_fikables_settings` | Importación Fikable |
| `ImportConfigurationFF` | `import_ff_settings` | Importación FF |
| `ImportConfigurationCloudbeds` | `import_cloudbeds_settings` | Importación Cloudbeds |
| `ZohoAccountMap` | `zoho_account_maps` | Mapeo de cuentas contables a Zoho |
| `CloudbedsItemMap` | `cloudbeds_item_maps` | Mapeo de ítems Cloudbeds |
| `PdfTransferImport` | `pdf_transfer_imports` | Importaciones vía PDF |

### 3.6 Catálogos fiscales y geografía

| Modelo | Tabla | Contenido |
|--------|-------|-----------|
| `Province` | `provinces` | Provincias de Panamá |
| `District` | `districts` | Distritos |
| `Corregimiento` | `corregimientos` | Corregimientos |
| `Contributortype` | `contributor_types` | Tipos de contribuyente |
| `Receivertype` | `type_receptors` | Tipos de receptor |
| `Typeoperation` | `type_operations` | Tipos de operación |
| `Natureoperation` | `nature_operations` | Naturaleza de la operación |
| `Destinationoperation` | `destination_operations` | Destino de la operación |
| `Destinationcountryoperation` | `destination_country_operations` | Destino por país |
| `Paymenttime` | `payment_times` | Tiempos de pago |
| `Typepaymentmethod` | `type_payment_methods` | Métodos de pago |
| `Typesalestransaction` | `type_sales_transactions` | Tipos de transacción de venta |
| `Objectretention` | `object_retentions` | Retenciones de objetos |
| `Exchangerate` | `exchange_rates` | Tasas de cambio |
| `Itemclass` | `item_class` | Clases de ítem |

### 3.7 Integración InvuPOS

| Modelo | Tabla |
|--------|-------|
| `Itemcategoryinvupos` | `item_categories_invupos` |
| `Itemsubcategoryinvupos` | `item_sub_categories_invupos` |
| `Purchasecategoryinvupos` | `purchase_categories_invupos` |
| `Typepaymentinvupos` | `payments_invupos` |
| `Typediscountinvupos` | `discounts_invupos` |
| `Taxinvupos` | `taxes_invupos` |
| `JournalCashierItemInvupos` | `journal_cashier_items_invupos` |
| `Itemcategorysqlserver` | `item_categories_sql_server` |
| `Typepaymentfikable` | `type_payment_methods_fikables` |
| `Typepaymentlightspeed` | `type_payment_methods_lightspeed` |

### 3.8 Fuel Station (modelos ST)

Ver [sección 1.3](#13-los-tres-modelos-sqlsrv). Además:
`AlohaApiSetting` (configuración API) y `JobCostCodesExp`.

### 3.9 RRHH / Planilla Panamá

| Modelo | Tabla | Rol |
|--------|-------|-----|
| `JobsExp` | `Jobs_Exp` | Planilla (empleados) |
| `JobsImp` | `Jobs_Imp` | Planilla importada |
| `JobPhasesExp` | `Job_Phases_Exp` | Fases de jornal |
| `JobCostCodesExp` | `Job_Cost_Codes_Exp` | Códigos de costo |
| `UserByProductClass` | `user_by_item_class` | Relación usuario ↔ clase de ítem |

### 3.10 Document AI, Chatbot y Webhooks

| Modelo | Tabla | Rol |
|--------|-------|-----|
| `DocumentAITrainingDocument` | `document_ai_training_documents` | Documentos de entrenamiento de Google Document AI |
| `DocumentClassification` | `document_classifications` | Clasificación asíncrona de documentos (Apconecta) |
| `ChatbotConfiguration` | `chatbot_configurations` | Configuración del chatbot WeirdBot |
| `ChatbotReport` | — | Reportes del chatbot (JSON, columnas, `chart_type`) |
| `WebhookSubscription` | `webhook_subscriptions` | Suscripciones de webhooks salientes |
| `WebhookLog` | `webhook_logs` | Log de webhooks enviados |
| `ValidationFailureLog` | `validation_failure_logs` | Log de validaciones fallidas |
| `GoogleDriveUpload` | `google_drive_uploads` | Registro de subidas a Google Drive |
| `Deliveryform` | `delivery_forms` | Formularios de entrega |

---

## 4. Detalle de los modelos clave

### `FeHeader` — la factura electrónica

| Atributo | Valor |
|----------|-------|
| Tabla | `fe_header` |
| Ubicación | Tenant |
| PK | `id` (autoincrement) |
| Líneas | 433 |
| Columnas | **57** |
| Traits | `HasFactory`, `HelperCarbon`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `Helper` |

**Grupos de columnas:**

| Grupo | Columnas |
|-------|----------|
| Identificación | `cufe`, `gDFRef_dCUFERef`, `iDoc`, `dInfEmFE`, `dNroDF`, `dPtoFacDF`, `dFechaEm` |
| Operación | `iNatOp`, `iTipoOp` |
| Emisor | `gEmis_dNombEm`, `gEmis_dSucEm`, `gEmis_dRuc`, `gEmis_dDV` |
| Receptor | `gDatRec_dRuc`, `gDatRec_dDV`, `gDatRec_dNombRec`, `gDatRec_dDirecRec`, `gDatRec_cPaisRec`, `gDatRec_iTipoRec`, `gDatRec_dTipoRuc`, `gDatRec_dCorElectRec`, `gDatRec_dTfnRec`, `gDatRec_gUbiRec` |
| Totales | `totalNeto`, `totalItbms`, `subtotal` |
| Pago | `iFormaPago` |
| Retenciones | `gRetenc_cCodRetenc`, `gRetenc_cValRetenc` |
| Integración | `thirdPartyCustomerVendorId`, `thirdPartyAccountId`, `ApplyToPO`, `gPedComlr_dNroPed` |
| Estado | `Error`, `ErrorPT`, `ErrorAciFepa`, `AciFepaStatus`, `Enviado`, `Export_date` |
| Sincronización | `ImportIntuit`, `fe_sync_status`, `fe_sync_step`, `fe_customer_id`, `fe_invoice_id`, `fe_sync_errors`, `fe_last_attempt` |
| Trazabilidad | `user_id`, `ID_compania`, `org_source_id`, `source_fe_id`, `source` |

**Índices definidos en el stub:**

```
UNIQUE uk_source_fe_id_org_source_id (source_fe_id, org_source_id)
KEY fe_headers_user_id_index (user_id)
KEY fe_headers_cufe_index (cufe)
KEY fe_header_id_compania_index (ID_compania)
KEY fe_header_org_source_id_index (org_source_id)
KEY fe_header_gdatrec_druc_index (gDatRec_dRuc)
KEY fe_header_gemis_druc_index (gEmis_dRuc)
KEY fe_header_gdatrec_dnombrec_index (gDatRec_dNombRec)
KEY fe_header_gemis_dnombem_index (gEmis_dNombEm)
KEY fe_header_dnrodf_index (dNroDF)
KEY fe_header_fe_sync_status_index (fe_sync_status)
KEY fe_header_fe_sync_step_index (fe_sync_step)
```

> ⚠️ **Al tocar `FeHeader`, recuerda** que `fe_sync_status`/`fe_sync_step`/
> `fe_sync_errors` son el mecanismo de **reintento de sincronización con
> QuickBooks**. No los borres ni los renombres sin actualizar
> `app/Jobs/Intuit/UpdateIntuitFEJob.php`.

### `ChartExp` — el plan de cuentas

| Atributo | Valor |
|----------|-------|
| Tabla | `Chart_Exp` |
| PK | `ID` |
| Líneas | **1,285** (el modelo más grande del sistema) |
| Métodos públicos | **123** (casi todos mutadores) |
| Columnas | ~136 (únicas en el stub) |

**Particularidad:** el plan de cuentas almacena **24 periodos de saldo** por
cuenta (`BegBalance` + `Period` + `PeriodHist`). Por eso el modelo tiene ~100
mutadores: cada uno traduce el nombre de la columna al accessor de Eloquent.

> 🔑 Si agregas una columna a `Chart_Exp`, el mutador correspondiente se
> autogenera; si agregas un **periodo**, debes extender los 24 accesores.

### `Organization` — la organización cliente

| Atributo | Valor |
|----------|-------|
| Tabla | `organizations` |
| Ubicación | Principal (con `CustomConnection` para leer datos del tenant) |
| Líneas | 573 |
| Propiedades documentadas | 33 |

**Columnas de negocio relevantes:**

| Columna | Rol |
|---------|-----|
| `ruc`, `dv` | Identificación fiscal; base del cálculo del dígito verificador |
| `database` | **Nombre de la BD tenant** — el campo más importante del modelo |
| `feature_fe`, `feature_invupos`, `feature_sage50`, `feature_sql_server`, `feature_fikable`, `feature_cloudbeds` | Feature flags por organización |
| `codigo_sucursal` | JSON con los códigos de sucursal (`branch_code`) |
| `codigo_sistema` | Distingue Panamá de República Dominicana |
| `logo_path` | Logo del emisor (aparece en el PDF) |
| `send_daily_report` | Habilita el reporte diario (`reports:send-daily`) |
| `google_drive_*` | Configuración de respaldo en Drive |
| `apply_discounts` | Aplica descuentos automáticos |
| `customer_id_match_mode` | Estrategia de match de clientes en integraciones |
| `respect_declared_d_tipo_ruc` | Respeta el `dTipoRuc` declarado en el XML |

### `User` — el usuario del panel

| Atributo | Valor |
|----------|-------|
| Tabla | `users` |
| Ubicación | Principal |
| Líneas | 443 |
| Métodos públicos | 22 |

**Responsabilidades:** autenticación, 2FA, roles, organizaciones, preferencias
de panel, y la **caché de la organización activa** (`putORG`, `getORG`,
`putConnectionUpdate`, `getCustomConnection`, `setConnectionAccToOrg`).

### `Pacconnection` — la conexión con el PAC

| Atributo | Valor |
|----------|-------|
| Tabla | `pac_connections` |
| Ubicación | Principal |
| Traits | `CatalogConnection`, `HasFactory`, `CustomConnection`, `HelperCarbon`, `SafeUnserialize` |

**Campos:** endpoint, token de autenticación, usuario, contraseña,
`branch_code` (sucursal), `billing_point` (punto de facturación),
expiración, `billing_data_*`, `days_back`.

> 🔑 `SafeUnserialize` es crítico: el token del PAC se deserializa de forma
> segura para evitar deserialización de objetos arbitrarios.

### `PacEmissionError` — la trazabilidad de fallos del PAC

| Atributo | Valor |
|----------|-------|
| Tabla | `pac_emission_errors` |
| Ubicación | Principal |
| Líneas | 246 |

**Scopes definidos:**

| Scope | Filtra |
|-------|--------|
| `forOrganization` | Por organización |
| `forProvider` | Por proveedor (alanube, hka, digifact) |
| `forEmissionType` | Por tipo de emisión |
| `recent` | Errores recientes |
| `dateRange` | Por rango de fechas |

---

## 5. Global Scopes

Están en `app/Models/Scopes/` y se aplican **automáticamente** a los modelos de
la BD principal.

| Scope | Filtra por | Condición |
|-------|-----------|-----------|
| `OrganizationIdFilterScope` | `organization_id` | `whereIn('organization_id', $orgIds)` |
| `UserFilterScope` | `id` de la tabla del modelo | Similar |
| `UserIdFilterScope` | `user_id` | Similar |

### 5.1 La regla del permiso `fullAccess`

```php
// app/Models/Scopes/OrganizationIdFilterScope.php
// El filtro SOLO se aplica si el usuario NO tiene el permiso `fullAccess`.
if ($user->hasPermission('fullAccess')) {
    return;   // superusuario: ve todas las organizaciones
}
// si no: whereIn('organization_id', $userOrganizations)
```

> 🔑 **Consecuencia para agentes:** un usuario con `fullAccess` ve datos de
> **todas** las organizaciones en los modelos con scope. Los modelos del tenant
> no tienen este scope porque el aislamiento lo da la base de datos separada.

### 5.2 Modelos con scope

`Archive`, `ValidationFailureLog`, `Transaction`, `PacEmissionError`,
`WebhookSubscription`, `WebhookLog`, `ChatbotConfiguration`, `ChatbotReport`,
`DocumentClassification`, `DocumentAITrainingDocument`, `DomSerie`,
`AlohaApiSetting`, `Databases`, `DatabaseUser` y las configuraciones
(`Configurationemailorganization`, `Configurationinvuposorganization`,
`Configurationsqlorganization`).

---

## 6. Stubs SQL: el esquema del tenant

**Punto crítico:** las tablas del tenant **no se crean con migraciones**. Se
crean desde **51 stubs `.sql.stub`** en `app/Models/stubs/`.

### 6.1 El flujo de creación

```
1. Fillable::createDatabase($name)
   └─ lee Create_Database.sql.stub  →  CREATE DATABASE

2. Los modelos con trait ActiveCreateTables
   └─ al acceder, verifican que la tabla exista
      └─ si falta, la crean desde su .sql.stub

3. Comando de reparación
   └─ app/Console/Commands/Core/InicializarTablasOrganizacion.php
      └─ crea las 42 tablas faltantes de un tenant
```

| Comando | Propósito |
|---------|-----------|
| `Core/InicializarTablasOrganizacion` | Crea las 42 tablas faltantes por tenant |
| `Configuration/CreateTableFromStubCommand` | Crea una tabla desde su stub |

### 6.2 Los stubs más relevantes

| Stub | Tabla | Observación |
|------|-------|-------------|
| `Create_Database.sql.stub` | — | Crea la base de datos del tenant |
| `fe_header.sql.stub` | `fe_header` | **57 columnas + 12 índices** — la mayor |
| `fe_detail.sql.stub` | `fe_detail` | Líneas de detalle |
| `fe_payment.sql.stub` | `fe_payment` | Formas de pago |
| `Chart_Exp.sql.stub` | `Chart_Exp` | ~136 columnas; 24 periodos de saldo |
| `Customers_Exp.sql.stub` / `Customers_Imp.sql.stub` | — | PK `ID` heredada del ERP |
| `Vendors_Exp.sql.stub` / `Vendors_Imp.sql.stub` | — | Ídem |
| `Products_Exp.sql.stub` / `Products_Imp.sql.stub` | — | Ídem |
| `Sales_Header_Imp.sql.stub` | — | Ventas + CUFE + campos sync QB |
| `Purchase_Header_Imp.sql.stub` / `Purchase_Detail_Imp.sql.stub` | — | Compras |
| `GJE_Header_Imp.sql.stub` / `GJE_Detail_Imp.sql.stub` | — | PK compuestas |
| `Vendor_Payment_Header_Imp.sql.stub` | — | Pagos a proveedores |
| `customer_receipt_header_imp.sql.stub` | — | Recibos |
| `Customer_Credit_Memo_Header_Imp.sql.stub` | — | Notas de crédito |
| `CompanySession.sql.stub` | `CompanySession` | `db_password` cifrado |
| `migrations.sql.stub` | `migrations` | Control de migraciones por tenant |
| `sessions.sql.stub` | `sessions` | Sesiones del tenant |

> ⚠️ **Al cambiar un stub** existente no basta con editar el `.sql.stub`: las
> bases ya creadas no se actualizan. Hay que escribir una **migración** para
> alterar la tabla en los tenants existentes.

---

## 7. Tablas más grandes

| Tabla | Columnas | Origen | Observación |
|-------|----------|--------|-------------|
| `fe_header` | **57** | `fe_header.sql.stub` | La mayor; incluye estado de sync QuickBooks |
| `Chart_Exp` | ~136 | `Chart_Exp.sql.stub` | 24 periodos de saldo por cuenta |
| `Sales_Header_Imp` | ~50 | `Sales_Header_Imp.sql.stub` | Ventas + CUFE + `ImportIntuit` |
| `Sales_Detail_Imp` | ~40 | `Sales_Detail_Imp.sql.stub` | Detalle con precio, costo y descuentos |
| `Purchase_Header_Imp` | ~35 | `Purchase_Header_Imp.sql.stub` | Cabecera de compras |
| `Purchase_Detail_Imp` | ~30 | `Purchase_Detail_Imp.sql.stub` | Detalle de compras |
| `GJE_Header_Imp` / `GJE_Detail_Imp` | ~25 | stubs GJE | Asientos con PK compuesta |
| `Customer_Receipt_Header_Imp` | ~20 | stub | Recibos |
| `Customer_Credit_Memo_Header_Imp` | ~20 | stub | Notas de crédito |
| `Vendor_Payment_Header_Imp` | ~20 | stub | Pagos a proveedores |
| `CompanySession` | ~15 | stub | Sesión Sage50 + `db_password` |
| `transactions` | ~12 | 3 migraciones incrementales | `status`, `error_message`, `success_message`, `attempts`, `last_attempt_at`, `completed_at` |
| `organizations` | ~60 | ~25 migraciones | Feature flags, sucursales, Drive, logos |

### 7.1 Índices relevantes

| Migración | Qué indexa |
|-----------|-----------|
| `2026_07_24_120000_add_indexes_to_jobs_tables.php` | Optimización de las colas (jobs) |
| `2025_09_09_055646_add_system_features_to_organizations_table.php` | Features del sistema |

---

## 8. Catálogo completo

Los **125 modelos** con su tabla, ubicación, PK y traits. Extraído directamente
del código fuente.

| Modelo | Tabla | Ubicacion | PK | Traits |
|---|---|---|---|---|
| `AlohaApiSetting` | `aloha_api_settings` | principal | `id` | `CatalogConnection`, `CustomConnection` |
| `Archive` | `archives` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection`, `Helper` |
| `ChartExp` | `Chart_Exp` | tenant | `ID` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `ChatbotConfiguration` | `chatbot_configurations` | principal | `id` | `CatalogConnection`, `HasFactory` |
| `ChatbotReport` | `—` | principal | `id` | `CatalogConnection` |
| `CloudbedsItemMap` | `cloudbeds_item_maps` | principal | `id` | `CatalogConnection`, `Fillable`, `CustomConnection` |
| `Companysession` | `CompanySession` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Configurationemailorganization` | `configuration_email_organizations` | principal | `id` | `CatalogConnection`, `HasFactory`, `HelperString`, `CustomConnection` |
| `Configurationinvuposorganization` | `configuration_invupos_organizations` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection`, `HelperCarbon` |
| `Configurationsqlorganization` | `configuration_sql_server_organizations` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection` |
| `Connection` | `connections` | principal | `id` | `CatalogConnection`, `HasFactory`, `Helper`, `CustomConnection`, `SafeUnserialize` |
| `Contributortype` | `contributor_types` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection` |
| `Corregimiento` | `corregimientos` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection` |
| `CustomerCreditMemoDetailImp` | `Customer_Credit_Memo_Detail_Imp` | tenant | `DetailID` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `CustomerCreditMemoHeaderImp` | `Customer_Credit_Memo_Header_Imp` | tenant | `TransactionID` | `HasFactory`, `Fillable`, `DataViewer`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `CustomerNote` | `customer_note` | tenant | `id` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `CustomerReceiptDetailExp` | `Customer_Receipt_Detail_Exp` | tenant | `Row_Index` | `HasFactory`, `ActiveCreateTables`, `CustomConnection`, `Helper` |
| `CustomerReceiptDetailImp` | `customer_receipt_detail_imp` | tenant | `ID` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `CustomerReceiptHeaderExp` | `Customer_Receipt_Header_Exp` | tenant | `Transaction_Id` | `HasFactory`, `DataViewer`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `CustomerReceiptHeaderImp` | `customer_receipt_header_imp` | tenant | `UniqueReceiptID` | `HasFactory`, `Fillable`, `DataViewer`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `CustomerSupplierBranchAssignment` | `customer_supplier_branch_assignments` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection` |
| `CustomersExp` | `Customers_Exp` | tenant | `ID` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `DataViewer` |
| `CustomersImp` | `Customers_Imp` | tenant | `ID` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `DatabaseUser` | `database_users` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Databases` | `databases` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Deliveryform` | `delivery_forms` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Destinationcountryoperation` | `destination_country_operations` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Destinationoperation` | `destination_operations` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `District` | `districts` | principal | `id` | `CatalogConnection`, `HasFactory` |
| `DocumentAITrainingDocument` | `document_ai_training_documents` | principal | `id` | `CatalogConnection`, `HasFactory` |
| `DocumentClassification` | `document_classifications` | principal | `id` | `CatalogConnection` |
| `DomSerie` | `dom_series` | principal | `id` | `CatalogConnection`, `HasFactory` |
| `Emissionaci` | `emissions_aci` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Exchangerate` | `exchange_rates` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection`, `FractalTrait` |
| `FeDetail` | `fe_detail` | tenant | `id` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `FeHeader` | `fe_header` | tenant | `id` | `HasFactory`, `HelperCarbon`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `Helper` |
| `FePayment` | `fe_payment` | tenant | `id` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `Helper` |
| `FilterReport` | `filter_reports` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection` |
| `GJEDetailExp` | `gje_detail_exp` | tenant | `id` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `GJEDetailImp` | `GJE_Detail_Imp` | tenant | `DetailID` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `GJEHeaderExp` | `gje_header_exp` | tenant | `id` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `GJEHeaderImp` | `GJE_Header_Imp` | tenant | `TransactionID` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `GoogleDriveUpload` | `google_drive_uploads` | principal | `id` | `CatalogConnection`, `HasFactory` |
| `ImportConfiguration` | `import_settings` | principal | `id` | `CatalogConnection`, `HasFactory`, `Helper`, `CustomConnection` |
| `ImportConfigurationCloudbeds` | `import_cloudbeds_settings` | principal | `id` | `CatalogConnection`, `Helper`, `CustomConnection` |
| `ImportConfigurationFF` | `import_ff_settings` | principal | `id` | `CatalogConnection`, `HasFactory`, `Helper`, `CustomConnection` |
| `ImportConfigurationFikable` | `import_fikables_settings` | principal | `id` | `CatalogConnection`, `HasFactory`, `Helper`, `CustomConnection` |
| `ImportConfigurationInvupos` | `import_invupos_settings` | principal | `id` | `CatalogConnection`, `HasFactory`, `Helper`, `CustomConnection` |
| `ImportConfigurationMagaya` | `import_magaya_settings` | principal | `id` | `CatalogConnection`, `HasFactory`, `Helper`, `CustomConnection` |
| `ImportConfigurationSqlserver` | `import_sql_server_settings` | principal | `id` | `CatalogConnection`, `HasFactory`, `Helper`, `CustomConnection` |
| `InventoryadjustImp` | `InventoryAdjust_Imp` | tenant | `UniqueInvAdjID` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `Itemcategoryinvupos` | `item_categories_invupos` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Itemcategorysqlserver` | `item_categories_sql_server` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection` |
| `Itemclass` | `item_class` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Itemsubcategoryinvupos` | `item_sub_categories_invupos` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `JobCostCodesExp` | `Job_Cost_Codes_Exp` | tenant | `id` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `JobPhasesExp` | `Job_Phases_Exp` | tenant | `id` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `JobsExp` | `Jobs_Exp` | tenant | `ID` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `JobsImp` | `Jobs_Imp` | tenant | `ID` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `JournalCashierItemInvupos` | `journal_cashier_items_invupos` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `LightspeedSerieRShopConfiguration` | `lightspeed_serie_r_shop_configurations` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Lightspeedconfiguration` | `lightspeed_configurations` | principal | `id` | `CatalogConnection`, `HasFactory`, `Helper`, `CustomConnection` |
| `LoginSecurity` | `—` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection` |
| `Migration` | `migrations` | tenant | `id` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `Natureoperation` | `nature_operations` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Objectretention` | `object_retentions` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Organization` | `organizations` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection`, `FractalTrait` |
| `PacEmissionError` | `pac_emission_errors` | principal | `id` | `CatalogConnection`, `HasFactory` |
| `Pacconnection` | `pac_connections` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection`, `HelperCarbon`, `SafeUnserialize` |
| `Paymenttime` | `payment_times` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `PdfTransferImport` | `pdf_transfer_imports` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection` |
| `ProductsExp` | `Products_Exp` | tenant | `ID` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `ProductsImp` | `Products_Imp` | tenant | `ID` | `HasFactory`, `DataViewer`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `Province` | `provinces` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection` |
| `PurOrdrDetailExp` | `PurOrdr_Detail_Exp` | tenant | `ID` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `PurOrdrHeaderExp` | `PurOrdr_Header_Exp` | tenant | `ID` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `DataViewer`, `CustomConnection`, `Helper` |
| `PurchaseDetailExp` | `Purchase_Detail_Exp` | tenant | `RowIndex` | `HasFactory`, `ActiveCreateTables`, `CustomConnection`, `Helper` |
| `PurchaseDetailImp` | `Purchase_Detail_Imp` | tenant | `DetailID` | `HasFactory`, `ActiveCreateTables`, `CustomConnection`, `Helper` |
| `PurchaseHeaderExp` | `Purchase_Header_Exp` | tenant | `PurchaseID` | `HasFactory`, `DataViewer`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `PurchaseHeaderImp` | `Purchase_Header_Imp` | tenant | `TransactionID` | `HasFactory`, `DataViewer`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `Purchasecategoryinvupos` | `purchase_categories_invupos` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `QuickbooksConfiguration` | `quickbooks_configurations` | principal | `id` | `CatalogConnection`, `HasFactory`, `CustomConnection`, `SafeUnserialize` |
| `Receivertype` | `type_receptors` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `STCostOfGoods` | `ST_CostOfGoods` | tenant* | `id` | `HasFactory`, `TableDetailsTrait` |
| `STFoodCostByItem` | `ST_FoodCostByItem` | tenant* | `id` | `HasFactory`, `TableDetailsTrait` |
| `STInvoiceDetails` | `ST_InvoiceDetails` | tenant* | `id` | `HasFactory`, `TableDetailsTrait` |
| `STInvoiceHeaders` | `ST_InvoiceHeaders` | tenant* | `id` | `HasFactory`, `TableDetailsTrait` |
| `STSiteSubPeriod` | `ST_SiteSubPeriod` | tenant* | `id` | `HasFactory`, `TableDetailsTrait` |
| `STTheoreticalCostofGoodsByDate` | `ST_TheoreticalCostofGoodsByDate` | tenant* | `id` | `HasFactory`, `TableDetailsTrait` |
| `STVendors` | `ST_Vendors` | tenant* | `id` | `HasFactory`, `TableDetailsTrait` |
| `SageConnectTransferSummary` | `SageConnectTransferSummary` | tenant | `Id` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `DataViewer`, `CustomConnection`, `Helper` |
| `SaleImport` | `—` | tenant | `id` | `HasFactory`, `CustomConnection` |
| `SalesDetailImp` | `Sales_Detail_Imp` | tenant | `SalesDetailId` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `Helper`, `UpdateSentAndError`, `DataViewer` |
| `SalesDetailImpDiscounts` | `Sales_Detail_Imp_Discounts` | tenant | `SalesDetailDescountId` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `Helper` |
| `SalesHeaderImp` | `Sales_Header_Imp` | tenant | `ID` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `Helper`, `UpdateSentAndError` |
| `SalesInvoiceDetailExp` | `SalesInvoice_Detail_Exp` | tenant | `id` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `SalesInvoiceHeaderExp` | `SalesInvoice_Header_Exp` | tenant | `id` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `SalesOrderDetailExp` | `SalesOrder_Detail_Exp` | tenant | `ID` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `Helper` |
| `SalesOrderDetailImp` | `SalesOrder_Detail_Imp` | tenant | `DetailId` | `HasFactory`, `HelperCarbon`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `SalesOrderHeaderExp` | `SalesOrder_Header_Exp` | tenant | `ID` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `Helper`, `DataViewer` |
| `SalesOrderHeaderImp` | `SalesOrder_Header_Imp` | tenant | `ID` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `Helper`, `UpdateSentAndError` |
| `SalesRepresentativeExp` | `Sales_Representative_Exp` | tenant | `ID` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection` |
| `SystemToken` | `—` | principal | `id` | `CatalogConnection`, `HasFactory` |
| `Table` | `tables` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Taxinvupos` | `taxes_invupos` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Transaction` | `transactions` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Typediscountinvupos` | `discounts_invupos` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Typedocument` | `type_documents` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Typeoperation` | `type_operations` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Typepaymentfikable` | `type_payment_methods_fikables` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Typepaymentinvupos` | `payments_invupos` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Typepaymentlightspeed` | `type_payment_methods_lightspeed` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Typepaymentmethod` | `type_payment_methods` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `Typesalestransaction` | `type_sales_transactions` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `UserByProductClass` | `user_by_item_class` | principal | `id` | `CatalogConnection`, `HasFactory`, `Fillable`, `CustomConnection` |
| `ValidationFailureLog` | `validation_failure_logs` | principal | `id` | `CatalogConnection`, `HasFactory` |
| `VendorPaymentDetailExp` | `Vendor_Payment_Detail_Exp` | tenant | `RowIndex` | `HasFactory`, `ActiveCreateTables`, `CustomConnection`, `Helper` |
| `VendorPaymentDetailImp` | `vendor_payment_detail_imp` | tenant | `ID` | `HasFactory`, `ActiveCreateTables`, `CustomConnection`, `Helper` |
| `VendorPaymentHeaderExp` | `Vendor_Payment_Header_Exp` | tenant | `TransactionID` | `HasFactory`, `DataViewer`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `VendorPaymentHeaderImp` | `vendor_payment_header_imp` | tenant | `UniquePaymentID` | `HasFactory`, `DataViewer`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError` |
| `VendorsExp` | `Vendors_Exp` | tenant | `ID` | `HasFactory`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `DataViewer` |
| `VendorsImp` | `Vendors_Imp` | tenant | `ID` | `HasFactory`, `DataViewer`, `Fillable`, `ActiveCreateTables`, `CustomConnection`, `UpdateSentAndError`, `Helper` |
| `WebhookLog` | `webhook_logs` | principal | `id` | `CatalogConnection` |
| `WebhookSubscription` | `webhook_subscriptions` | principal | `id` | `CatalogConnection`, `HasFactory` |
| `ZohoAccountMap` | `zoho_account_maps` | principal | `id` | `CatalogConnection`, `Fillable`, `CustomConnection` |
|--------|-------|-----------|-----|--------|

---

> Siguiente: [03 - Servicios e Integraciones](03-servicios-integraciones.md)
