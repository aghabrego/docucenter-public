# 14 - Referencia API

> Los **75 endpoints** de `routes/api.php`, agrupados por dominio, con su
> middleware, su autenticación y su propósito.

> 📖 Para los **detalles de payload, ejemplos y respuestas**, ver la sección
> [APIs](../api/index.md) del sitio.

---

## 📑 Índice

1. [Autenticación](#1-autenticacion)
2. [Facturación electrónica](#2-facturacion-electronica)
3. [Sage ACI Cloud](#3-sage-aci-cloud)
4. [Organizaciones y ubicaciones](#4-organizaciones-y-ubicaciones)
5. [Webhooks entrantes](#5-webhooks-entrantes)
6. [Mapa de middleware](#6-mapa-de-middleware)
7. [Convenciones de respuesta](#7-convenciones-de-respuesta)

---

## 1. Autenticación

### 1.1 Login

````http
POST /api/v1/auth/login
Content-Type: application/json

{
  "email": "usuario@empresa.com",
  "password": "••••••••"
}
````

**Proceso interno:**

```
V1\AuthController@login
  ├─ verifica las credenciales
  ├─ LicenseVerificationService@verifyLicense()
  │    └─ valida la licencia por RUC + punto de venta
  ├─ crea un Personalaccesstoken (Sanctum) con:
  │    ├─ organization_id
  │    ├─ point_sale
  │    └─ expiración ligada a la licencia
  └─ devuelve el token
```

### 1.2 Refresh

````http
POST /api/v1/auth/refresh_token
Authorization: Bearer <token>
````

### 1.3 Login de Meypar

````http
POST /api/v1/auth/meypar-login
````

Login dedicado para el POS Meypar (Colombia).

### 1.4 User

````http
GET /api/user
Authorization: Bearer <token>
````

---

## 2. Facturación electrónica

Prefijo `/api/v1/fe`. Middleware: `auth:sanctum` + `check.activate.organization`.

| Método | Ruta | Propósito | Notas |
|--------|------|-----------|-------|
| POST | `/emit_json_object` | **Emite la factura** | Devuelve 200 inmediato; el trabajo real va a la cola `sales` |
| POST | `/import_xml` | Importa facturas | Multipart; `mimes:xml,txt,pdf`; `max:32768` KB |
| GET | `/check_ruc/{ruc}` | Valida un RUC | Devuelve el tipo de contribuyente |
| GET | `/valida_adquiriente` | Valida el adquirente | |
| GET | `/emission_fe` | Datos de una emisión | |
| GET | `/download_base64_document/{id}` | Descarga el XML/PDF en base64 | |
| POST | `/create_sale_kart21` | Crea venta desde Kart21 | |
| POST | `/create_sale_maxgym` | Crea venta desde MaxGym | |
| POST | `/create_sale_shopify` | Crea venta desde Shopify | |
| POST | `/create_sale_lightspeed` | Crea venta desde Lightspeed | |
| POST | `/create_sale_acicloud` | Crea venta desde ACI Cloud | |
| POST | `/create_sale_acicloud_without_issuing` | Crea venta **sin** emitir FE | |
| POST | `/create_sale_acicloud_with_emission` | Crea venta **y** emite FE | |
| POST | `/create_sale_quickbooks` | Crea venta desde QuickBooks | |
| POST | `/create_credit_note_quickbooks` | Crea nota de crédito desde QB | |
| POST | `/validate_quickbooks_contact` | Valida un contacto de QuickBooks | |
| POST | `/create_sale_meypar` | Crea venta desde Meypar | |
| POST | `/create_sale_meypar_with_emission` | Crea venta Meypar y emite FE | |

### 2.1 El ejemplo de emisión

````http
POST /api/v1/fe/emit_json_object
Authorization: Bearer <token>
Content-Type: application/json

{
  "dGen": {
    "iDoc": 1,
    "dNroDF": "00000001",
    "dPtoFacDF": "1",
    "dFechaEm": "2026-12-03",
    "iNatOp": "01",
    "iTipoOp": "1",
    "iDest": "1",
    "gEmis": {
      "gRucEmi": { "dTipoRuc": "2", "dRuc": "8-123-456", "dDV": "7" },
      "gUbiEm": { "dCodUbi": "0101", "dProv": "Panamá", "dDistr": "Panamá", "dCorreg": "Panamá" },
      "dNombEm": "MI EMPRESA S.A.",
      "dSucEm": "001",
      "dCoordEm": "9.0000,8.0000",
      "dDirecEm": "Calle 1"
    },
    "gDatRec": {
      "iTipoRec": "01",
      "gRucRec": { "dTipoRuc": "2", "dRuc": "9-876-543", "dDV": "2" },
      "dNombRec": "CLIENTE S.A.",
      "cPaisRec": "PA"
    }
  },
  "gItem": [
    {
      "dDescProd": "Servicio de consultoría",
      "dCantCodInt": "1.0000",
      "dSecItem": "1",
      "dCodProd": "SRV-001",
      "gPrecios": { "dPrUnit": "100.00", "dPrItem": "100.00", "dValTotItem": "100.00" },
      "gITBMSItem": { "dTasaITBMS": "01", "dValITBMS": "7.00" }
    }
  ],
  "gTot": {
    "dTotNeto": "100.00", "dTotITBMS": "7.00", "dTotISC": "0.00",
    "dTotGravado": "100.00", "dTotDesc": "0.00", "dTotAcar": "0.00",
    "dTotSeg": "0.00", "dVTot": "107.00", "dTotRec": "107.00",
    "dVuelto": "0.00", "iPzPag": "1", "dNroItems": "1", "dVTotItems": "107.00",
    "gFormaPago": [{ "iFormaPago": "01", "dVlrCuota": "107.00" }]
  },
  "gPedComGl": { "dNroPed": 1, "dNumAcept": 1, "dInfEmPedGI": "Pedido 1" }
}
````

> ⚠️ **La respuesta 200 no confirma la emisión.** Consulta por CUFE o por el
> `transaction_id`.

### 2.2 La importación

````http
POST /api/v1/fe/import_xml
Authorization: Bearer <token>
Content-Type: multipart/form-data

file=@factura.xml
````

---

## 3. Sage ACI Cloud

Prefijo `/api/acicloud`. Middleware: `auth:sanctum` +
`check.activate.organization`.

### 3.1 Clientes y proveedores

| Método | Ruta |
|--------|------|
| GET | `/customers` |
| GET | `/customer` |
| GET | `/customers_imp` |
| GET | `/customer_imp/{identifier}` |
| GET | `/customer_imp/{id}` |
| GET | `/vendors` |
| GET | `/vendor` |
| GET | `/vendors_imp` |

### 3.2 Productos

| Método | Ruta |
|--------|------|
| GET | `/products` |
| GET | `/product` |
| GET | `/products_imp` |
| GET | `/product_imp/{identifier}` |
| GET | `/product_imp/{id}` |

### 3.3 Ventas y órdenes

| Método | Ruta | Propósito |
|--------|------|-----------|
| GET | `/sales` | Ventas |
| GET | `/sales_imp` | Ventas importadas |
| GET | `/sales_imp/{identifier}` | Venta por identificador |
| GET | `/sales_order` | Órdenes de venta |
| GET | `/sales_order_status/{salesOrderNumber}` | Estado de una orden |
| GET | `/invoices` | Facturas |

### 3.4 Compras

| Método | Ruta |
|--------|------|
| GET | `/purchase` |
| GET | `/purchases` |
| GET | `/purchases_imp` |
| GET | `/purchase_order` |

### 3.5 Contabilidad

| Método | Ruta |
|--------|------|
| GET | `/general_journal_entry` |
| GET | `/general_journal_entries` |
| GET | `/general_journal_entry_imp` |

### 3.6 Inventario

| Método | Ruta |
|--------|------|
| GET | `/inventory_adjustment_imp` |
| GET | `/inventory_adjust` |

### 3.7 Tesorería

| Método | Ruta |
|--------|------|
| GET | `/customer_receipt_imp` |
| GET | `/customer_receipt` |
| GET | `/customer_receipts_imp` |
| GET | `/customer_receipts` |
| GET | `/customer_credit_memo` |
| GET | `/customer_credit_memo_imp` |
| GET | `/vendor_payment` |
| GET | `/vendor_payment_imp` |

### 3.8 Planilla y Zoho

| Método | Ruta |
|--------|------|
| GET | `/jobs` |
| GET | `/job` |
| GET | `/jobs_imp` |
| POST | `/create_sale_order_zoho` |
| POST | `/create_purchase_zoho` |

> 📖 Detalle por endpoint en
> [api/sage-acicloud/](../api/sage-acicloud/index.md).

---

## 4. Organizaciones y ubicaciones

### 4.1 Organizaciones

| Método | Ruta | Middleware | Propósito |
|--------|------|-----------|-----------|
| GET | `/api/v1/organizations/{ruc}` | `auth:sanctum` | Información de la organización por RUC |

### 4.2 Ubicaciones (sin autenticación)

| Método | Ruta | Propósito |
|--------|------|-----------|
| GET | `/api/v1/locations/` | Listado de ubicaciones |
| GET | `/api/v1/locations/provincies` | Provincias de Panamá |
| GET | `/api/v1/locations/provincies/{codec}` | Detalle de una provincia |
| GET | `/api/v1/locations/distritos/{codec}` | Distritos de una provincia |
| GET | `/api/v1/locations/corregimientos/{codec}` | Corregimientos de un distrito |

> 📖 Ver [api/locations/](../api/locations/index.md).

---

## 5. Webhooks entrantes

### 5.1 Xero

````http
POST /api/xero/webhook
````

**Autenticación:** HMAC-SHA256 en el header. El controlador
`Api\XeroWebhookController` valida la firma y encola el procesamiento.

### 5.2 Chatbot

````http
POST /api/webhook/chatbot/{config}/{token}
````

**Autenticación:** token en la URL, comparado con `hash_equals` (timing-safe).

### 5.3 Clasificación de documentos

````http
POST /api/webhook/document-classification

{
  "event": "document.classified",
  "job_id": "9f1c2e4a-...",
  "suffix": "invoice-001",
  "customer": "Cliente S.A.",
  "data": {
    "result": {
      "code": "01",
      "doc_type": "invoice"
    }
  }
}
````

**Autenticación:** correlación por `job_id` (UUID).

> 🔑 **Este webhook fuerza la BD principal** con `try/finally`, porque la tabla
> `document_classifications` es global, no del tenant.

### 5.4 Errores del PAC

````http
GET /api/pac-errors/{id}
````

Middleware: closure con `auth()->user()`.

---

## 6. Mapa de middleware

| Prefijo | `auth:sanctum` | `check.activate.organization` | Rate limit |
|---------|:--------------:|:------------------------------:|-----------|
| `/api/acicloud/*` | ✅ | ✅ | 60/min |
| `/api/v1/fe/*` | ✅ | ✅ | 60/min |
| `/api/v1/organizations/*` | ✅ | — | 60/min |
| `/api/v1/auth/login` | — | — | 60/min |
| `/api/v1/auth/refresh_token` | ✅ | — | 60/min |
| `/api/v1/auth/meypar-login` | — | — | 60/min |
| `/api/v1/locations/*` | — | — | 60/min |
| `/api/v1/apconecta/*` | ✅ | — | 60/min |
| `/api/user` | ✅ | — | 60/min |
| `/api/pac-errors/{id}` | closure | — | 60/min |
| `/api/xero/webhook` | HMAC | — | 60/min |
| `/api/webhook/chatbot/*` | token URL | — | 60/min |
| `/api/webhook/document-classification` | UUID | — | 60/min |

> 🔑 **`check.activate.organization` es lo que conmuta a la BD del tenant.**
> Sin él, la petición opera contra la BD principal y no encuentra los datos
> de la organización.

---

## 7. Convenciones de respuesta

### 7.1 Emisión asíncrona

| Situación | Respuesta |
|-----------|-----------|
| Factura aceptada para procesar | `200` con un mensaje de proceso en segundo plano |
| Validación fallida | `422` con el detalle de los errores + notificación a la organización |
| Sin configuración PAC | Excepción al validar (`No se ha configurado el PAC para esta organización`) |

### 7.2 Errores del PAC

Los errores de emisión se registran en `pac_emission_errors` con el request y
el response completos. Se consultan en `/admin/reports/pac_errors`.

---

> Anterior: [13 - Reglas de negocio y validaciones](13-reglas-negocio-validaciones.md) ·
> Volver al [índice](index.md)
