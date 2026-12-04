# 11 - Dominio de Negocio y Entidades

> Las entidades que maneja DocuCenter, qué significa cada una y qué invariantes
> debe cumplir cada agente antes de modificar el sistema.

---

## 📑 Índice

1. [Los cinco dominios](#1-los-cinco-dominios)
2. [Facturación electrónica](#2-facturacion-electronica)
3. [Clientes y proveedores](#3-clientes-y-proveedores)
4. [Ventas, compras y órdenes](#4-ventas-compras-y-ordenes)
5. [Contabilidad y tesorería](#5-contabilidad-y-tesoreria)
6. [Inventario y productos](#6-inventario-y-productos)
7. [RRHH y planilla](#7-rrhh-y-planilla)
8. [Configuración de organización](#8-configuracion-de-organizacion)
9. [Webhooks y trazabilidad](#9-webhooks-y-trazabilidad)
10. [Clasificación de documentos](#10-clasificacion-de-documentos)
11. [Las invariantes del sistema](#11-las-invariantes-del-sistema)

---

## 1. Los cinco dominios

```
┌────────────────────────────────────────────────────────────┐
│  FACTURACIÓN ELECTRÓNICA                                   │
│  FE Panamá · Documentos fiscales Rep. Dominicana           │
│  fe_header · fe_detail · fe_payment · Pacconnection        │
├────────────────────────────────────────────────────────────┤
│  COMERCIAL                                                  │
│  Clientes · Proveedores · Ventas · Compras · Órdenes        │
│  Customers_* · Vendors_* · Sales_* · Purchase_* · PurOrdr_*│
├────────────────────────────────────────────────────────────┤
│  CONTABILIDAD                                               │
│  Plan de cuentas · Diario general · Tesorería               │
│  Chart_Exp · GJE_* · Vendor_Payment_* · Customer_Receipt_*  │
├────────────────────────────────────────────────────────────┤
│  OPERATIVO                                                  │
│  Inventario · Productos · Planilla · Fuel station           │
│  Products_* · InventoryAdjust_Imp · Jobs_* · ST*            │
├────────────────────────────────────────────────────────────┤
│  PLATAFORMA                                                 │
│  Organizaciones · Configuración · Webhooks · Trazabilidad    │
│  Organization · *_configuration · Webhook* · Transaction    │
└────────────────────────────────────────────────────────────┘
```

---

## 2. Facturación electrónica

### 2.1 La factura (`fe_header`)

Es la **entidad central** del sistema. 57 columnas que contienen:

| Concepto | Campos |
|----------|--------|
| Identificación fiscal | `cufe`, `gDFRef_dCUFERef`, `iDoc`, `dNroDF`, `dPtoFacDF` |
| Emisor | `gEmis_dRuc`, `gEmis_dDV`, `gEmis_dNombEm`, `gEmis_dSucEm` |
| Receptor | `gDatRec_dRuc`, `gDatRec_dDV`, `gDatRec_dNombRec`, `gDatRec_iTipoRec`, `gDatRec_dTipoRuc`, `gDatRec_cPaisRec` |
| Dinero | `subtotal`, `totalNeto`, `totalItbms` |
| Estado | `Error`, `ErrorPT`, `ErrorAciFepa`, `AciFepaStatus`, `Enviado`, `Export_date` |
| Sincronización | `ImportIntuit`, `fe_sync_status`, `fe_sync_step`, `fe_customer_id`, `fe_invoice_id` |
| Referencias | `ApplyToPO`, `gPedComlr_dNroPed`, `thirdPartyCustomerVendorId` |

### 2.2 Los tres estados de una factura

```
        ┌──────────┐
        │ PENDIENTE│  Error = 0, Enviado = 0
        └────┬─────┘
             │
     ┌───────┴────────┐
     ▼                ▼
┌─────────┐     ┌─────────┐
│ EMITIDA │     │  ERROR  │  Error = 1, ErrorPT = mensaje
│ cufe ok │     └────┬────┘
└────┬────┘          │
     │               │ reintento
     │               └──────► PENDIENTE
     ▼
┌─────────────┐
│ SINCRONIZADA│  fe_sync_status = 'completed'
│ con QB      │
└─────────────┘
```

> 🔑 **`Error` y `ErrorPT` son el par importante:** `Error` es el booleano y
> `ErrorPT` (1024 chars) guarda el mensaje textual del fallo. Juntos son lo que
> el panel muestra al usuario.

### 2.3 La conexión con el PAC

`pac_connections` (tabla `pac_connections`) — una por organización:

| Campo | Propósito |
|-------|-----------|
| `name` | `alanube`, `hka`, `digifact` — determina el flujo de emisión |
| `endpoint` | URL del PAC (determina también `iAmb`) |
| token / user / pass | Credenciales |
| `branch_code` | Código de sucursal (emisión multi-sucursal) |
| `billing_point` | Punto de facturación por defecto |
| `expiration` | Vencimiento de las credenciales |

---

## 3. Clientes y proveedores

### 3.1 La pareja Exp/Imp

| | `CustomersExp` | `CustomersImp` |
|---|---|---|
| **Dirección** | Sage50 → DocuCenter | DocuCenter → Sage50 |
| **PK** | `ID` | `ID` |
| **Tabla** | `Customers_Exp` | `Customers_Imp` |
| **Estado** | — | `Enviado` / `Error` |

### 3.2 Campos de un cliente

| Campo | Contenido |
|-------|-----------|
| `ID` | Id en el ERP |
| `CustomerID` | Código del cliente |
| `Customer_Bill_Name` | Nombre para la factura |
| `PriceLevel` | Nivel de precio (determina los precios de venta) |
| `Phone_Number`, `Contact`, `Email` | Contacto |
| `Balance`, `CreditLimit` | Estado financiero |
| `AddressLine1`, `AddressLine2`, `City`, `State` | Ubicación |

### 3.3 `PriceLevel` — el detalle que importa

El `PriceLevel` del cliente determina **qué lista de precios** se le aplica en
las ventas. Es de los campos que más se tocan sin entender su efecto.

> 🔑 **Al cambiar un precio, revisa el `PriceLevel` del cliente**, no solo el
> del producto.

### 3.4 La asignación de sucursal

`CustomerSupplierBranchAssignment` (`customer_supplier_branch_assignments`)
asocia un cliente o proveedor con una sucursal, para la emisión multi-sucursal.

---

## 4. Ventas, compras y órdenes

### 4.1 Las tres entidades de venta

| Entidad | Modelos | Significado |
|---------|---------|-------------|
| **Orden de venta** | `SalesOrderHeaderExp/Imp`, `SalesOrderDetailExp/Imp` | El pedido (puede no facturarse) |
| **Factura de venta** | `SalesInvoiceHeaderExp`, `SalesInvoiceDetailExp` | La factura ya emitida |
| **Venta** | `SalesHeaderImp`, `SalesDetailImp` | La venta registrada en el ERP |

### 4.2 Los estados de la orden de venta

`SalesOrderHeaderImp` define estados numéricos:

| Estado | Valor | Significado |
|--------|-------|-------------|
| `COMPLETADO` | 0 | La orden se completó |
| `ENVIADO` | 1 | Se envió al ERP |
| `BORRADOR` | 2 | Está en borrador |
| `PROCESANDO` | 3 | Se está procesando |

> 🔑 **El orden no es correlativo:** `COMPLETADO = 0` y `BORRADOR = 2`. No
> asumas que el mayor es el más avanzado.

### 4.3 Las compras

| Entidad | Modelos |
|---------|---------|
| Compra | `PurchaseHeaderExp/Imp`, `PurchaseDetailExp/Imp` |
| Orden de compra | `PurOrdrHeaderExp`, `PurOrdrDetailExp` |

**Claves primarias:**

| Modelo | PK |
|--------|-----|
| `PurchaseHeaderExp` | `PurchaseID` |
| `PurchaseDetailExp` | `RowIndex` |
| `PurchaseHeaderImp` | `TransactionID` |
| `PurchaseDetailImp` | `DetailID` |
| `PurOrdrHeaderExp` | (del ERP) |
| `PurOrdrDetailExp` | (del ERP) |

### 4.4 El vínculo entre venta y factura

`Sales_Header_Imp` incluye campos de **sincronización con QuickBooks**:
`ImportIntuit`, `thirdPartyAccountId`, `thirdPartyCustomerVendorId`, `ApplyToPO`.

Y las FE guardan el vínculo inverso: `fe_customer_id`, `fe_invoice_id`,
`fe_sync_status`, `fe_sync_step`.

> 🔑 **Esa bidireccionalidad es la que permite reintentar la sincronización
> sin volver a emitir la factura.** Si rompes una mitad, la otra queda
> huérfana.

---

## 5. Contabilidad y tesorería

### 5.1 El plan de cuentas (`Chart_Exp`)

El modelo más grande del sistema (1,285 líneas, 123 métodos, ~136 columnas).

**Particularidad: 24 periodos de saldo.** Cada cuenta guarda:

| Campo | Significado |
|-------|-------------|
| `BegBalance` | Saldo inicial |
| `Period` | Saldo del periodo actual |
| `PeriodHist` | Historial de saldos |

Por eso hay ~100 mutadores: cada columna tiene su accessor.

> 🔑 **Si agregas un periodo, debes extender los 24 accesores.** Si agregas
> una columna nueva, el mutador correspondiente se autogenera.

### 5.2 El diario general (GJE)

| Modelo | Tabla | PK |
|--------|-------|-----|
| `GJEHeaderExp` | `gje_header_exp` | `['ID_compania', 'Transaction_Id']` |
| `GJEDetailExp` | `gje_detail_exp` | `['ID_compania', 'Transaction_Id', 'Row_Index']` |
| `GJEHeaderImp` | `GJE_Header_Imp` | compuesta |
| `GJEDetailImp` | `GJE_Detail_Imp` | compuesta |

**PK compuestas:** el asiento se identifica por compañía + transacción + índice
de línea. Esto significa que **el `Transaction_Id` es único solo dentro de una
compañía**.

### 5.3 Tesorería

| Concepto | Exportado | Importado |
|----------|-----------|-----------|
| Pago a proveedor | `VendorPaymentHeaderExp` (`TransactionID`) | `VendorPaymentHeaderImp` (`UniquePaymentID`) |
| Detalle del pago | `VendorPaymentDetailExp` (`RowIndex`) | `VendorPaymentDetailImp` |
| Recibo de cliente | `CustomerReceiptHeaderExp` (`Transaction_Id`) | `CustomerReceiptHeaderImp` (`UniqueReceiptID`) |
| Detalle del recibo | `CustomerReceiptDetailExp` (`Row_Index`) | `CustomerReceiptDetailImp` |
| Nota de crédito | — | `CustomerCreditMemoHeaderImp` (`TransactionID`) |

> 🔑 **Los PK `Unique*` existen porque los IDs del ERP pueden repetirse entre
> organizaciones.** El `Unique` garantiza la unicidad dentro del tenant.

---

## 6. Inventario y productos

### 6.1 Productos

`ProductsExp` (`Products_Exp`) y `ProductsImp` (`Products_Imp`), PK `ID`.

**`ProductsExp` tiene 10 mutadores de precio** — el sistema aplica los
descuentos y márgenes según el `PriceLevel` del cliente.

### 6.2 El ajuste de inventario

`InventoryadjustImp` (`InventoryAdjust_Imp`), PK `UniqueInvAdjID`.

---

## 7. RRHH y planilla

| Modelo | Tabla | Rol |
|--------|-------|-----|
| `JobsExp` | `Jobs_Exp` | Planilla de empleados |
| `JobsImp` | `Jobs_Imp` | Planilla importada |
| `JobPhasesExp` | `Job_Phases_Exp` | Fases del jornal |
| `JobCostCodesExp` | `Job_Cost_Codes_Exp` | Códigos de costo |
| `UserByProductClass` | `user_by_item_class` | Relación usuario ↔ clase de ítem |

### 7.1 La entrada diaria de Panamá

El comando `word:panama-daily-entry` busca los asientos de diario de la
"Entrada Diaria" de Panamá, con soporte de pausa por paso
(`--pause_at_every_step=2`) para depurar el proceso.

Se valida con `word:validate-panama-daily-entry`.

---

## 8. Configuración de organización

### 8.1 La organización como agregado

`Organization` es el **agregado raíz**: casi todo cuelga de ella.

| Grupo | Columnas |
|-------|----------|
| Identidad | `ruc`, `dv`, `nombre` |
| Tenancy | `database` |
| País | `codigo_sistema` (Panamá / Rep. Dominicana) |
| Features | `feature_fe`, `feature_invupos`, `feature_sage50`, `feature_sql_server`, `feature_fikable`, `feature_cloudbeds` |
| Sucursales | `codigo_sucursal` (JSON) |
| Presentación | `logo_path` |
| Comportamiento | `apply_discounts`, `customer_id_match_mode`, `respect_declared_d_tipo_ruc` |
| Reportes | `send_daily_report`, `daily_report_*` |
| Drive | `google_drive_*` |

### 8.2 El PAC

La relación `Organization → pacConnection` es **hasOne**. Es lo primero que se
verifica al emitir.

---

## 9. Webhooks y trazabilidad

### 9.1 `webhook_subscriptions`

| Campo | Contenido |
|-------|-----------|
| `organization_id` | Dueño |
| `event` | Evento que dispara el webhook (ej. `facturacion.emitida`) |
| `mode` | Modo de entrega |
| `connection_id` | Conexión asociada |
| `operation` | Operación relacionada |
| `url` | Destino |
| `secret` | Secreto para firmar |
| `headers` | Cabeceras adicionales |
| `active` | Activo/inactivo |
| `retry_count` | Reintentos configurados |
| `description` | Descripción libre |

### 9.2 `webhook_logs`

Registro de cada webhook enviado (éxito/fallo, respuesta, duración).

### 9.3 `transactions`

| Campo | Contenido |
|-------|-----------|
| `status` | `pending` / `processing` / `success` / `failed` |
| `error_message` | Detalle del fallo |
| `success_message` | Confirmación |
| `attempts` | Intentos |
| `last_attempt_at` | Último intento |
| `completed_at` | Finalización |

### 9.4 `archives`

Los archivos XML/PDF descargados de los PAC, para poder servirlos sin volver
a llamar al PAC.

---

## 10. Clasificación de documentos

`document_classifications` — el resultado de la clasificación asíncrona.

| Campo | Contenido |
|-------|-----------|
| `job_id` | UUID de correlación |
| `status` | Estado del trabajo |
| `suffix` | Sufijo del documento |
| `customer` | Cliente |
| `database` | BD del tenant |
| `context` | Contexto (JSON) |
| `result_code` | Código del resultado |
| `result_doc_type` | Tipo de documento detectado |
| `result_label` | Etiqueta legible |
| `result_category` | Categoría |
| `result_confidence` | Confianza |
| `result_method` | Método de detección |
| `result_model` | Modelo usado |
| `text_chars` | Caracteres extraídos |
| `error_message` | Error si falló |
| `api_created_at` / `completed_at` | Tiempos |

---

## 11. Las invariantes del sistema

Estas son las propiedades que **nunca deben romperse**. Si un cambio las
rompe, el fallo aparece semanas después, en producción.

| # | Invariante | Cómo se rompe |
|---|-----------|---------------|
| 1 | **Toda factura pertenece a la organización que la emite** | Emitir sin `check.activate.organization`, o con un RUC distinto al de la org activa |
| 2 | **La suma de pagos cuadra exactamente con el total** | Usar `round()` en vez de `truncateToDecimals`, o saltarse el ajuste del 0.2% |
| 3 | **`gTot` cuadra con la fórmula DGI** | Modificar el cálculo de totales sin actualizar `CreateFastJobCalculation` |
| 4 | **El XML firmado no se altera después de firmarlo** | Generar el QR antes de firmar |
| 5 | **El CUFE es único y corresponde a esa factura** | Reutilizar un CUFE; `CufeAlreadyExistsException` lo previene |
| 6 | **La conexión vuelve a la BD principal** | Olvidar `setDefaultConnection()` en el `finally` |
| 7 | **El tipo de contribuyente del XML manda** | Deducirlo solo del formato del RUC e ignorar `dTipoRuc` |
| 8 | **`iDest = 1` ⇒ `cPaisRec = PA`** | Enviar exportación con `cPaisRec = PA` o viceversa |
| 9 | **El estado del job siempre termina en `COMPLETED`** | Dejar estados intermedios sin cerrar en la ruta de error |
| 10 | **El webhook nunca invalida la operación principal** | Lanzar la excepción del webhook y abortar la emisión |

---

> Siguiente: [12 - Catálogo de integraciones](12-catalogo-integraciones.md)
