# 13 - Reglas de Negocio y Validaciones

> Las reglas que el sistema **no puede violar**: validación de FE, cálculo de
> ITBMS, cuadre de totales, formatos de RUC y las reglas condicionales del
> destino y el país.

---

## 📑 Índice

1. [Dónde vive cada validación](#1-donde-vive-cada-validacion)
2. [Las reglas de la emisión de FE](#2-las-reglas-de-la-emision-de-fe)
3. [El fallo de validación](#3-el-fallo-de-validacion)
4. [Cálculo de ITBMS y totales](#4-calculo-de-itbms-y-totales)
5. [El cuadre de totales](#5-el-cuadre-de-totales)
6. [La precisión de los pagos](#6-la-precision-de-los-pagos)
7. [Los formatos de RUC](#7-los-formatos-de-ruc)
8. [Las reglas cruzadas](#8-las-reglas-cruzadas)
9. [Las reglas propias](#9-las-reglas-propias)

---

## 1. Dónde vive cada validación

| Ubicación | Cantidad | Tipo de validación |
|-----------|----------|--------------------|
| `app/Http/Requests/` | 62 | Form Requests (validación de entrada) |
| `app/Rules/` | 11 | Reglas de Laravel reutilizables |
| `app/Helpers/` | 12 | Cálculos y reglas de dominio |
| `app/Traits/CreateFastJobCalculation.php` | 1 trait | Cálculo de totales |
| `app/Utils/ImportData.php` | — | Validación durante la importación |
| `app/Services/` | — | Validaciones embebidas (4 enhancements DOM) |

### 1.1 La jerarquía de los Form Requests de FE

```
FeFormRequest (abstracto)
  ├─ failedValidation()   ← registra el fallo, notifica, devuelve 422
  ├─ resolveSource()      ← infiere el sistema de origen (kart21, shopify…)
  └─ rules()              ← abstracto, lo implementa cada hijo
       │
       └── EmitObjectRequest   ← ~90 reglas para la emisión
```

> 🔑 **Por qué `FeFormRequest` es abstracto:** todas las rutas de emisión
> (directa, Shopify, Lightspeed, QuickBooks, Kart21…) comparten la misma
> estructura del XML y las mismas validaciones. Lo que cambia es el
> `source`, que se usa para saber de qué sistema vino la factura.

---

## 2. Las reglas de la emisión de FE

`app/Http/Requests/EmitObjectRequest.php` define ~90 reglas. Esta es la
referencia completa.

### 2.1 Datos generales (`dGen`)

| Campo | Regla | Motivo |
|-------|-------|--------|
| `dGen` | `required\|array` | Nodo raíz obligatorio |
| `dGen.iDoc` | `required\|integer\|in:01,02,03,04,05,06,07,08,09,10` | Tipo de documento DGI |
| `dGen.dNroDF` | `required\|string\|max:10` | Número del documento |
| `dGen.dPtoFacDF` | `required\|string` + `ValidDPtoFacDF` | Punto de facturación (no puede ser `0`) |
| `dGen.dFechaEm` | `required\|date` | Fecha de emisión |
| `dGen.iNatOp` | `required\|integer\|in:01,02,03,04,10,11,12,13,14,20,21` | Naturaleza de la operación |
| `dGen.iTipoOp` | `required\|integer\|in:1,2` | Interna / externa |
| `dGen.iDest` | `required\|integer\|in:1,2` | Consumo local / exportación |
| `dGen.iTipoTranVenta` | `sometimes\|integer\|in:1,2,3,4` | Tipo de transacción de venta |
| `dGen.dInfEmFE` | `sometimes\|string\|max:5000` | Información adicional |

### 2.2 Emisor (`dGen.gEmis`)

| Campo | Regla | Motivo |
|-------|-------|--------|
| `gEmis.gRucEmi.dTipoRuc` | `required\|string\|in:1,2` | 1 = natural, 2 = jurídica |
| `gEmis.gRucEmi.dRuc` | `required\|string\|max:30` | RUC del emisor |
| `gEmis.gRucEmi.dDV` | `required\|string\|max:2` | Dígito verificador |
| `gEmis.gUbiEm.dCodUbi` | `required\|string\|max:8` | Código de ubicación DGII |
| `gEmis.gUbiEm.dCorreg` | `required\|string\|max:50` | Corregimiento |
| `gEmis.gUbiEm.dDistr` | `required\|string\|max:50` | Distrito |
| `gEmis.gUbiEm.dProv` | `required\|string\|max:50` | Provincia |
| `gEmis.dNombEm` | `required\|string\|max:150` | Nombre del emisor |
| `gEmis.dSucEm` | `required\|string\|max:4` | Sucursal |
| `gEmis.dCoordEm` | `required\|string\|max:22` | Coordenadas |
| `gEmis.dDirecEm` | `required\|string\|max:100` | Dirección |
| `gEmis.dTfnEm` | `sometimes\|string\|regex:/^\d{3,4}-\d{4}$/` | Teléfono (formato `####-####`) |
| `gEmis.dCorElectEmi` | `sometimes\|email` | Correo del emisor |

### 2.3 Receptor (`dGen.gDatRec`)

| Campo | Regla | Motivo |
|-------|-------|--------|
| `gDatRec.iTipoRec` | `required\|integer\|in:01,02,03,04` | 01 contribuyente, 02 cons. final, 03 gobierno, 04 extranjero |
| `gDatRec.gRucRec` | `required_if:iTipoRec,1,3\|array` | Solo para contribuyente y gobierno |
| `gDatRec.gRucRec.dTipoRuc` | `required_if:iTipoRec,1,3\|integer\|in:1,2` | Tipo del receptor |
| `gDatRec.gRucRec.dRuc` | `required_if:iTipoRec,1,3\|string\|max:30` | RUC del receptor |
| `gDatRec.gRucRec.dDV` | `required_if:iTipoRec,1,3\|string\|max:2` | DV del receptor |
| `gDatRec.dNombRec` | `required\|string\|max:150` | Nombre del receptor |
| `gDatRec.dDirecRec` | `sometimes\|string\|max:100` | Dirección |
| `gDatRec.gUbiRec.*` | `required_if:iTipoRec,01,03` | Ubicación: solo contribuyente y gobierno |
| `gDatRec.dTfnRec` | `sometimes\|string\|regex:/^\d{3,4}-\d{4}$/` | Teléfono |
| `gDatRec.dCorElectRec` | `sometimes\|email\|max:50` | Correo |
| `gDatRec.cPaisRec` | `required\|string\|max:2` + closure | **Regla cruzada con `iDest`** |
| `gDatRec.dPaisRecDesc` | `required_if:cPaisRec,!PA\|string\|max:50` | Obligatorio si el país no es Panamá |

### 2.4 Referencia (`dGen.gDFRef`)

| Campo | Regla | Motivo |
|-------|-------|--------|
| `gDFRef` | `required_if:iDoc,04,05\|array` | Obligatorio en notas de crédito (04) y débito (05) |
| `gDFRef.dNombEmRef` | `nullable\|string\|max:100` | Nombre del emisor referenciado |
| `gDFRef.dFechaDFRef` | `nullable\|date` | Fecha del documento referido |
| `gDFRef.gDFRefNum.dCUFERef` | `nullable\|string` | CUFE de la factura referenciada |
| `gDFRef.gDFRefNum.dNroFacPap` | `nullable\|string` | Número de factura en papel |
| `gDFRef.gDFRefNum.dNroFacIE` | `nullable\|string` | Número de factura electrónica |

### 2.5 Ítems (`gItem`)

| Campo | Regla | Motivo |
|-------|-------|--------|
| `gItem` | `required\|array` | Al menos una línea |
| `gItem.*.dDescProd` | `required\|string\|max:500` | Descripción del producto |
| `gItem.*.cUnidad` | `sometimes\|string\|max:20` | Unidad de medida |
| `gItem.*.dCantCodInt` | `required\|numeric\|regex:/^\d+(\.\d{1,4})?$/` | **Hasta 4 decimales, sin negativos** |
| `gItem.*.cUnidadCPBS` | `sometimes\|string\|max:30` | Código CPBS (catálogo DGI) |
| `gItem.*.dSecItem` | `required\|integer` | Sección del ítem (catálogo) |
| `gItem.*.dCodProd` | `required\|string` | Código del producto |
| `gItem.*.gPrecios.dPrUnit` | `required\|numeric` | Precio unitario |
| `gItem.*.gPrecios.dPrItem` | `required\|numeric` | Precio sin impuestos |
| `gItem.*.gPrecios.dValTotItem` | `required\|numeric` | Total de la línea |
| `gItem.*.gITBMSItem.dTasaITBMS` | `required\|numeric\|in:00,01,02,03` | **Tasa de ITBMS** |
| `gItem.*.gITBMSItem.dValITBMS` | `sometimes\|numeric` | Monto del ITBMS |
| `gItem.*.gISCItem.*` | `sometimes\|array\|numeric` | ISC (opcional) |

### 2.6 Totales (`gTot`)

| Campo | Regla |
|-------|-------|
| `gTot.dTotNeto` | `required\|numeric` |
| `gTot.dTotITBMS` | `required\|numeric` |
| `gTot.dTotISC` | `required\|numeric` |
| `gTot.dTotGravado` | `required\|numeric` |
| `gTot.dTotDesc` | `required\|numeric` |
| `gTot.dTotAcar` | `required\|numeric` |
| `gTot.dTotSeg` | `required\|numeric` |
| `gTot.dVTot` | `required\|numeric` |
| `gTot.dTotRec` | `required\|numeric` |
| `gTot.dVuelto` | `required\|numeric` |
| `gTot.iPzPag` | `required\|integer` — número de pagos |
| `gTot.dNroItems` | `required\|integer` |
| `gTot.dVTotItems` | `required\|numeric` |
| `gTot.gFormaPago.*.iFormaPago` | `required\|string\|in:01..10,99` |
| `gTot.gFormaPago.*.dVlrCuota` | `required\|numeric` |
| `gTot.gRetenc` | `nullable\|array` |
| `gTot.gPagPlazo` | `nullable\|array` |

### 2.7 Retenciones (`gTot.gRetenc`)

| Campo | Regla |
|-------|-------|
| `gTot.gRetenc` | `nullable\|array` |
| `gTot.gRetenc.cCodRetenc` | Código del catálogo de objetos de retención |
| `gTot.gRetenc.cValRetenc` | Monto de la retención |

> 🔑 **La retención no se pide en la venta: es un atributo del cliente.**
> El código vive en `Customers_Imp.RetencionCodigo` y se resuelve contra el
> catálogo `object_retentions`.
>
> **Los 6 códigos válidos de la DGI:** `1`, `2`, `3`, `4`, `7`, `8`.
> Cualquier otro valor se **descarta** porque el PAC rechaza con la
> **validación DGI 2650**.
>
> 📖 El flujo completo (las dos bases de cálculo y el orden de hidratación)
> está en
> [19 - Integración QuickBooks](19-integracion-quickbooks.md#6-retenciones-de-itbms).

### 2.8 Pedido de compra (`gPedComGl`)

| Campo | Regla | Nota |
|-------|-------|------|
| `gPedComGl` | `required\|array` | **Obligatorio** |
| `gPedComGl.dNroPed` | `required\|integer` | Número de pedido |
| `gPedComGl.dNumAcept` | `required\|integer` | Número de aceptación |
| `gPedComGl.dInfEmPedGI` | `required\|string` | Información del emisor del pedido |

> 📖 El campo fue **renombrado** de `gPedComGl_dNroPed` a `gPedComlr_dNroPed`.
> Ver [gPedComlr-dNroPed-rename.md](../testing/gPedComlr-dNroPed-rename.md).

---

## 3. El fallo de validación

`FeFormRequest::failedValidation()` intercepta **todas** las validaciones
fallidas de FE. Hace tres cosas:

```
1. Registra el fallo en `validation_failure_logs`
   ├─ organization_id, user_id, endpoint, source
   ├─ errors (array), request_data (sin password/token/api_key)
   └─ ip_address

2. Notifica a TODOS los usuarios de la organización
   └─ FeValidationFailedNotification(endpoint, source, errors, organizationId, logId)

3. Devuelve 422 con los errores
```

### 3.1 El campo `source`

`resolveSource()` infiere el sistema de origen a partir de la ruta:

| Source | Origen |
|--------|--------|
| `kart21` | POST `/api/v1/fe/create_sale_kart21` |
| `shopify` | POST `/api/v1/fe/create_sale_shopify` |
| `lightspeed` | POST `/api/v1/fe/create_sale_lightspeed` |
| `quickbooks` | POST `/api/v1/fe/create_sale_quickbooks` |
| `acicloud` | POST `/api/v1/fe/create_sale_acicloud*` |
| `meypar` | POST `/api/v1/fe/create_sale_meypar*` |
| `maxgym` | POST `/api/v1/fe/create_sale_maxgym` |

> 🔑 **Los datos sensibles se excluyen:** `password`, `token` y `api_key` nunca
> se guardan en el log de validación.

---

## 4. Cálculo de ITBMS y totales

### 4.1 El trait `CreateFastJobCalculation`

`app/Traits/CreateFastJobCalculation.php` (22 métodos) implementa el cálculo.

| Método | Responsabilidad |
|--------|-----------------|
| `calcularTotales()` | Produce subtotal, ITBMS, ISC, descuento y precio final |
| `mapPaymentMethodToNumber()` | Traduce `Method_of_payment` a los códigos DGI |

### 4.2 Las tasas de ITBMS

El campo `dTasaITBMS` acepta solo cuatro valores:

| Código | Tasa | Uso típico |
|--------|------|------------|
| `00` | 0% | Productos exentos, bienes de capital, exportaciones |
| `01` | 7% | Bienes de capital |
| `02` | 10% | Bienes y servicios en general |
| `03` | 15% | Bienes y servicios de consumo (alimentos, medicina) |

### 4.3 El ISC

`gISCItem` es **opcional** (`sometimes`), a diferencia del ITBMS que es
obligatorio. El ISC aplica solo a bienes específicos (bebidas gaseosas,
tabacos, Etc.).

> ⚠️ El PAC Digifact rechazaba el ISC cuando se enviaba con valor `0` en
> documentos de exportación. Ver
> [troubleshooting/error-pac-valorISC-invalido.md](../troubleshooting/error-pac-valorISC-invalido.md).

---

## 5. El cuadre de totales

La fórmula que la DGI exige:

```
dVTot = dTotNeto + dTotITBMS + dTotISC - dTotDesc + dTotAcar + dTotSeg
```

| Símbolo | Significado | Campo |
|---------|-------------|-------|
| `dTotNeto` | Total neto (antes de impuestos) | `gTot.dTotNeto` |
| `dTotITBMS` | Total del ITBMS | `gTot.dTotITBMS` |
| `dTotISC` | Total del ISC | `gTot.dTotISC` |
| `dTotDesc` | Descuentos | `gTot.dTotDesc` |
| `dTotAcar` | Acarreo | `gTot.dTotAcar` |
| `dTotSeg` | Seguro | `gTot.dTotSeg` |
| `dVTot` | Total a pagar | `gTot.dVTot` |

### 5.1 La Relationship del pago

| Símbolo | Significado |
|---------|-------------|
| `dTotRec` | Total recibido |
| `dVuelto` | Vuelto (cambio) |
| `iPzPag` | Número de pagos (cuotas) |

> 🔑 Si `dTotRec > dVTot`, entonces `dVuelto = dTotRec - dVTot`. Si
> `dTotRec < dVTot`, la diferencia es **saldo pendiente** y se refleja en
> `gPagPlazo`.

---

## 6. La precisión de los pagos

`app/Helpers/PaymentCalculationHelper.php` (11 métodos).

### 6.1 El algoritmo

```
1. Truncar cada pago a 6 decimales   (truncateToDecimals, NO round)
2. Sumar sin redondear              (sumWithoutRounding)
3. Calcular la diferencia            (calcularPorcentajeDiferencia)
4. Si |diferencia| < 0.2%  → ajustar proporcionalmente
                                          (adjustPaymentDistribution)
5. Forzar el total exacto            (forceExactTotal)
```

### 6.2 Por qué truncar y no redondear

El redondeo introduce sesgos acumulativos: con 50 pagos redondeados, la
diferencia final puede llegar a varios centavos. **Truncando**, la suma nunca
excede el total, y el ajuste proporcional final (que es determinístico) lleva
la suma exactamente al objetivo.

> 🔑 **Regla:** nunca uses `round()` en los cálculos de pago de una factura.
> Usa `truncateToDecimals`.

### 6.3 El umbral del 0.2%

| Diferencia | Acción |
|------------|--------|
| < 0.2% | Ajuste proporcional (automático) |
| ≥ 0.2% | **Error**: los pagos no cuadran. Revisar el input. |

---

## 7. Los formatos de RUC

`app/Helpers/PanamaRucHelper.php` — 3 métodos públicos:
`verifyPersonalID()`, `detectContributorType()`, `getRucInfo()`.

### 7.1 Persona natural — los prefijos del helper

El patrón real de `PanamaRucHelper` es:

```
/^(PE|E|N|R|SR|F|TPH|PC|[23456789](?:AV|PI)?|1[0123]?(?:AV|PI)?)-(\d{1,4})-(\d{1,6})$/i
```

| Prefijo | Tipo | Ejemplo |
|---------|------|---------|
| (ninguno) | Panameño regular | `8-123-456` |
| `E-` | Extranjero con carné | `E-8-123456` |
| `PE-` | Panameño en el extranjero | `PE-1234-12345` |
| `N-` | Naturalizado | `N-12-1234` |
| `R-` | Residente | `R-8-123456` |
| `SR-` | Sin renta | `SR-1-1234` |
| `F-` | Formalizado | `F-1-1234` |
| `TPH-` | Trabajador por horas | `TPH-1-1234` |
| `PC-` | Profesional | `PC-1-1234` |
| `NT-` | No tributario | `NT-1-1234` |
| `P-` | Pasaporte | `P-1234567` |
| `PI-` | Indígena | `PI-1-1234` |
| `1AV-`…`13AV-` | Antes de vigencia (provincia + `AV`) | `1AV-1234-12345` |
| `1PI-`…`13PI-` | Provincia + `PI` | `1PI-1234-12345` |

### 7.2 Gubernamental — 4 partes

```
provincia-tipo-componente-secuencia
```

| Tipo | Significado |
|------|-------------|
| `NT` | Persona natural |
| `PA` | Persona jurídica |
| `GO` | Gobierno |
| `ED` | Establecimiento |
| `SA` | Sucursal |

### 7.3 Empresa

```
\d{1,9}-\d{1,3}-\d{1,7}
```

Tres partes separadas por guiones → **jurídica** (tipo 2).

### 7.4 `detectContributorType()`

Devuelve:

| Valor | Significado |
|-------|-------------|
| `1` | Persona natural |
| `2` | Persona jurídica |

> 📖 Guía completa de formatos:
> [api/ruc-formats-guide.md](../api/ruc-formats-guide.md).

---

## 8. Las reglas cruzadas

Estas reglas dependen de **más de un campo** a la vez. Son las que más
problemas causan.

### 8.1 Destino ↔ País

```php
// dGen.gDatRec.cPaisRec
function ($attribute, $value, $fail) {
    if ($this->input('dGen.iDest') == 1 && $value !== 'PA') {
        $fail('El campo ' . $attribute . ' debe ser "PA" cuando iDest es 1.');
    }
    if ($this->input('dGen.iDest') == 2 && $value === 'PA') {
        $fail('El campo ' . $attribute . ' no puede ser "PA" cuando iDest es 2.');
    }
}
```

| `iDest` | Significado | `cPaisRec` |
|---------|-------------|------------|
| `1` | Consumo local | **Debe** ser `PA` |
| `2` | Exportación | **No puede** ser `PA` |

Además, `dPaisRecDesc` es obligatorio cuando `cPaisRec != PA`.

### 8.2 Tipo de receptor ↔ Campos requeridos

| `iTipoRec` | Significado | RUC y ubicación |
|------------|-------------|----------------|
| `01` | Contribuyente | **Requeridos** |
| `02` | Consumidor final | No requeridos |
| `03` | Gobierno | **Requeridos** |
| `04` | Extranjero | No requeridos |

### 8.3 Tipo de documento ↔ Referencia

| `iDoc` | Tipo | `gDFRef` |
|--------|------|----------|
| `04` | Nota de crédito | **Requerida** |
| `05` | Nota de débito | **Requerida** |
| Otros | — | Opcional |

### 8.4 RUC del receptor ↔ RUC de la organización

`ValidateRUCReceiver` comprueba que el RUC del receptor (o del emisor, según
el caso) **coincida con el de la organización activa**.

> 🔑 Esto impide que una organización emita una factura en nombre de otra a
> través de la API.

### 8.5 Tipo de contribuyente del receptor

En la **importación** de XML, la resolución es (`ImportData::resolveReceiverContributorType()`):

```
1. Si el XML trae dTipoRuc explícito → ESE manda
2. Si iTipoRec = 4 (extranjero)  → NULL
3. Si no, deducir del RUC:
     · 3 partes          → natural (1)
     · 9+ dígitos       → jurídica (2)
```

> 🔑 La organización tiene el flag `respect_declared_d_tipo_ruc` para decidir
> si respeta el `dTipoRuc` declarado o aplica su propia política.

---

## 9. Las reglas propias

Las 11 reglas de `app/Rules/`:

| Rule | Qué hace |
|------|----------|
| `ValidDPtoFacDF` | El punto de facturación no puede ser `0`; solo dígitos |
| `ValidateRUCReceiver` | El RUC del XML debe coincidir con el de la organización (mensaje bilingüe es/en) |
| `ValidInvoiceWithOrganization` | La factura pertenece a la organización |
| `ValidPaisRec` | Valida el país del receptor |
| `CustomerExists` / `CustomerUnique` | Existencia y unicidad de cliente |
| `VendorExists` / `VendorUnique` | Existencia y unicidad de proveedor |
| `ProductExists` / `ProductUnique` | Existencia y unicidad de producto |
| `ConnectionApplicationUnique` | Unicidad de la conexión por aplicación |

---

> Siguiente: [14 - Referencia API completa](14-referencia-api.md)
