# 09 - Traits, Utils y Helpers

> Las **16 traits**, los **14 utils**, los **12 helpers**, los **4 facades**, las
> **11 reglas** de validación propias y los **6 transformers** que sostienen el
> sistema.

---

## 📑 Índice

1. [Traits](#1-traits)
2. [Utils](#2-utils)
3. [Helpers](#3-helpers)
4. [Reglas de validación](#4-reglas-de-validacion)
5. [Facades](#5-facades)
6. [Transformers](#6-transformers)
7. [Imports y Exports](#7-imports-y-exports)
8. [Events, Listeners y Notifications](#8-events-listeners-y-notifications)

---

## 1. Traits

Viven en `app/Traits/`. Son el **mecanismo de reutilización transversal** del
proyecto.

### 1.1 `CustomConnection` — el núcleo del multi-tenancy

**7 métodos.** El trait más importante del sistema.

| Método | Propósito |
|--------|-----------|
| `setCustomConnection(int $userId = null)` | Cambia a la BD del tenant del usuario/organización |
| `setCustomConnectionWithoutUser(string $connection = null, int $userId = null)` | Cambia a una BD concreta y sincroniza la caché del usuario |
| `setDefaultConnection()` | Vuelve a la BD principal |
| `establishCustomConnection(): bool` | Verifica si ya está en una BD no-default |
| `customDisconnect(int $userId = null)` | Cierra la conexión personalizada |
| `getUserAuthId(): int` | Resuelve el id del usuario autenticado |

**Implementación:** `DB::connection()->useDatabase($org->database)`.

> 🔑 **Usado por 106 de los 125 modelos**, y además por Livewire, jobs y
> comandos. Es el trait más extendido del proyecto.

### 1.2 `CatalogConnection` — lectura sin ensuciar

**1 método.** Abre un **segundo PDO** a la BD principal (conexión `'catalog'`).

Sobrescribe el **método** `getConnectionName()`, no la propiedad `$connection`.

> ⚠️ Asignar la propiedad `$connection` genera **error fatal** en PHP 8. Esta
> es una de las trampas más sutiles del código.

### 1.3 `Fillable` — creación de base de datos y stubs

**4 métodos.**

| Método | Propósito |
|--------|-----------|
| `getFillableStubs()` | Devuelve los stubs SQL del modelo |
| `createDatabase($name)` | Crea la BD del tenant desde `Create_Database.sql.stub` |

### 1.4 `ActiveCreateTables` — tablas dinámicas

Marcador (sin métodos) para los modelos cuyas tablas se crean **bajo demanda**
desde su `.sql.stub`, no por migración.

### 1.5 `DataViewer` — listados en el panel

**11 métodos.** Habilita el filtrado y la paginación server-side en el panel.

**Usado por:** `CustomersImp`, `VendorsImp`, `ProductsImp`, `SalesHeaderImp`,
`PurchaseHeaderExp`, `CustomerReceiptHeaderExp/Imp`,
`VendorPaymentHeaderExp/Imp`.

### 1.6 `UpdateSentAndError` — tracking de sincronización

**2 métodos.** Marca `Enviado` / `Error` en los modelos `Imp` después de
intentar el envío al ERP.

### 1.7 `CreateFastJobCalculation` — el motor de totales

**22 métodos.** Calcula los totales de la factura y mapea los métodos de pago.

| Responsabilidad | Detalle |
|-----------------|---------|
| `calcularTotales()` | Produce subtotal, ITBMS, ISC, descuento y precio final |
| `mapPaymentMethodToNumber()` | Traduce `Method_of_payment` a los códigos DGI |

> 🔑 Este trait implementa el **cuadre de totales** que la DGI exige. Cualquier
> modification del cálculo de ITBMS pasa por aquí.

### 1.8 `OrganizationAccessControl` — features por organización

**9 métodos.**

```php
$org->canAccessConfiguration($routeName);   // verifica la feature del módulo
```

Features: `fe`, `invupos`, `sage50`, `sql_server`, `fikable`, `cloudbeds`.

### 1.9 `SafeUnserialize` — deserialización segura

**1 método.** Deserializa de forma segura (con lista de clases permitidas).

**Usado por:** `Pacconnection`, para el token del PAC.

> 🔑 **Nunca** deserialices datos de BD sin este trait: permite object
> injection.

### 1.10 Los demás traits

| Trait | Métodos | Propósito |
|-------|---------|-----------|
| `FractalTrait` | 6 | Integración con League Fractal (transformadores de API) |
| `TableDetailsTrait` | 1 | Introspección de esquema en SQL Server (Doctrine SchemaManager) |
| `FileUpload` | 1 | Subida de archivos |
| `HandlesFeResponses` | 2 | Normalización de respuestas de FE entre PAC |
| `UpdateIntuitOrdersTrait` | 12 | Sincronización de órdenes con QuickBooks |
| `SetLocale` | 1 | Idioma de la interfaz |
| `DateHelperTrait` | 4 | Manejo de fechas y zonas horarias |

---

## 2. Utils

Viven en `app/Utils/`.

| Util | Propósito |
|------|-----------|
| `ImportData` | **El núcleo de la importación.** Pipeline de XML/PDF/OCR: `setDatabaseConnection()`, `getDataXML()`, `getDataPDF()`, `setDataFile()`, `buildHeaderSnapshot()` |
| `XML` | Lectura de XML: `XMLToArrayFlat`, `xpath //dgi:feDatosMsg` |
| `CSV` | Lectura y escritura de CSV |
| `CloudVision` | OCR de facturas con Google Cloud Vision |
| `ImportMagaya` | Importación de datos de Magaya |
| `ImportSage50` | Importación del ERP local |
| `CustomQueryBuilder` | Constructor de consultas |
| `DataProvider` | Proveedores de datos (para reportes y DataTables) |
| `TCPDF` | Generación de PDF |
| `GuatemalaFormat` | Formateo fiscal de Guatemala |
| `Helper` | Utilidades generales |
| `RegisterService` | Binding automático de contratos a implementaciones |
| `AlanubeEmissionHelper` | Formateo de emisiones para Alanube Panamá |
| `AlanubeDomEmissionHelper` | Formateo de emisiones para Alanube DOM |
| `hka/` | **9 DTOs** para el PAC HKA |

### 2.1 Los DTOs de HKA

`app/Utils/hka/` contiene los objetos de transferencia hacia TheFactory:

| DTO | Contenido |
|-----|-----------|
| `Cliente` | Datos del receptor |
| `ComercialGlobal` | Datos comerciales |
| `DatosTransaccion` | Datos de la transacción |
| `DescuentoBonificacion` | Descuentos y bonificaciones |
| `DocumentoElectronico` | Envoltura del documento |
| `Exportable` | Datos de exportación |
| `FormaPago` | Formas de pago |
| `Item` | Línea de detalle |
| `Totales` | Totales de la factura |

> 🔑 Estos DTOs son la **traducción entre el modelo interno de DocuCenter y el
> XML del PAC**. Al agregar un campo a la factura, hay que agregarlo aquí
> también.

---

## 3. Helpers

Viven en `app/Helpers/`. Son las **reglas de negocio reutilizables**.

### 3.1 `PanamaRucHelper` — el RUC panameño

**3 métodos públicos:**

| Método | Propósito |
|--------|-----------|
| `verifyPersonalID()` | Valida un RUC de persona natural |
| `detectContributorType()` | Devuelve `1` (natural) o `2` (jurídica) |
| `getRucInfo()` | Extrae la información del RUC |

**Los 11 formatos de persona natural que reconoce:**

| Formato | Ejemplo | Tipo |
|---------|---------|------|
| Regular | `8-123-456` | Persona natural |
| Extranjero | `E-8-123456` | Extranjero con carné |
| No tributario | `NT-1-1234` | No tributario |
| Pasaporte | `P-1234567` | Pasaporte |
| Indígena | `PI-1-1234` | Indígena |
| Naturalizado | `N-12-1234` | Naturalizado |
| Residencia | `R-8-123456` | Residente |
| Sin renta | `SR-1-1234` | Sin renta |
| Formalizado | `F-1-1234` | Formalizado |
| Por horas | `TPH-1-1234` | Trabajador por horas |
| Profesional | `PC-1-1234` | Profesional |

**Además:**

| Formato | Patrón |
|---------|---------|
| Gubernamental | `provincia-NT/PA/GO/ED/SA-componente-secuencia` (4 partes) |
| Empresa | `\d{1,9}-\d{1,3}-\d{1,7}` (3 partes) → jurídica |

### 3.2 `PaymentCalculationHelper` — la precisión de los pagos

**11 métodos.** Resuelve el problema clásico: la suma de los pagos debe cuadrar
exactamente con el total de la factura, sin perder ni un centavo.

| Método | Propósito |
|--------|-----------|
| `truncateToDecimals($value, $decimals)` | **Trunca** a 6 decimales (sin redondear) |
| `adjustPaymentDistribution($payments, $target)` | Ajusta proporcionalmente si la diferencia < 0.2% |
| `calcularPorcentajeDiferencia($a, $b)` | Calcula la diferencia porcentual |
| `sumWithoutRounding($payments)` | Suma sin redondear en cada paso |
| `forceExactTotal($payments, $target)` | Fuerza el total exacto |
| `processPaymentsWithExactTotal()` | Pipeline completo de pagos con total exacto |
| `normalizePaymentValues()` | Normaliza los valores de pago |
| `formatPaymentValuesForDisplay()` | Formato para mostrar en la interfaz |

> 🔑 **Regla:** los pagos se **truncan**, no se redondean. Si la diferencia
> entre la suma y el total es **menor al 0.2%**, se ajusta
> proporcionalmente. Escribir esto de otra forma produce facturas que la DGI
> rechaza.

### 3.3 Los demás helpers

| Helper | Propósito |
|--------|-----------|
| `CufeValidationHelper` | Valida el formato del CUFE |
| `CountryCodeHelper` | Códigos de país (ISO) |
| `ReceiverTypeHelper` | Determina el tipo de receptor |
| `TypeDocumentHelper` | Tipos de documento fiscal |
| `CustomFieldsValidator` | Valida los campos personalizados (estándar global) |
| `EmailValidationHelper` | Validación de emails |
| `OrderInterestHelper` | Cálculo de interés de órdenes |
| `LightspeedStatusHelper` | Estados de Lightspeed |
| `AlanubeFormatterHelper` | Formateo de datos para Alanube |
| `IntelephenseHelperContract` | Contrato del helper de Intelephense |

### 3.4 Helpers globales

`app/Support/helper.php` contiene funciones globales. Todas siguen el patrón
`all_import_[sistema]_configuration($organizationId)`:

| Helper | Retorna |
|--------|---------|
| `all_import_invupos_configuration($orgId)` | `ImportConfigurationInvupos` |
| `all_import_magaya_configuration($orgId, $userId)` | `ImportConfigurationMagaya` |
| `all_import_sql_server_configuration($orgId)` | `ImportConfigurationSqlserver` |
| `all_import_fikable_configuration($orgId)` | `ImportConfigurationFikable` |
| `all_import_lightspeed_configuration($orgId)` | `Lightspeedconfiguration` |
| `get_quickbooks_webhook_status_by_realm_and_org_id($realmId, $orgId)` | Estado del webhook QB |
| `get_lightspeed_serie_r_shop_config($orgId)` | `LightspeedSerieRShopConfiguration` |

---

## 4. Reglas de validación

Las **11 reglas** de `app/Rules/`:

| Rule | Propósito |
|------|-----------|
| `ValidDPtoFacDF` | El punto de facturación no puede ser `0`; solo dígitos (`/^[0-9]+$/`) |
| `ValidateRUCReceiver` | El RUC del XML debe coincidir con el de la organización activa (mensaje bilingüe es/en) |
| `ValidInvoiceWithOrganization` | La factura pertenece a la organización |
| `ValidPaisRec` | Validación del país del receptor |
| `CustomerExists` | El cliente existe |
| `CustomerUnique` | El cliente es único |
| `VendorExists` | El proveedor existe |
| `VendorUnique` | El proveedor es único |
| `ProductExists` | El producto existe |
| `ProductUnique` | El producto es único |
| `ConnectionApplicationUnique` | La conexión por aplicación es única |

> 📖 El detalle de las ~120 reglas de la emisión de FE está en
> [13 - Reglas de negocio y validaciones](13-reglas-negocio-validaciones.md).

---

## 5. Facades

| Facade | Resuelve a | Propósito |
|--------|-----------|-----------|
| `OrganizationFacade` | `OrganizationService` | Organización activa y transacciones |
| `ImportDataFacade` | `ImportData` | Pipeline de importación |
| `HelperFacade` | `Helper` | Utilidades generales |
| `BaseFacade` | — | Base común |

---

## 6. Transformers

Los **6 transformers** de `app/Transformers/` (League Fractal) controlan la
forma de las respuestas de la API:

| Transformer | Entidad |
|-------------|---------|
| `OrganizationTransform` | Organización |
| `OrganizationArrTransform` | Arreglo de organizaciones |
| `UserTransform` | Usuario |
| `SalesOrderHeaderTransform` | Cabecera de orden de venta |
| `PurchaseExpTransform` | Compra exportada |
| `PurOrdrHeaderTransform` | Cabecera de orden de compra |

---

## 7. Imports y Exports

### 7.1 Los 9 imports (Maatwebsite Excel)

| Import | Importa |
|--------|---------|
| `CustomerMagayaImport` | Clientes de Magaya |
| `VendorMagayaImport` | Proveedores de Magaya |
| `ProductMagayaImport` | Productos de Magaya |
| `SalePriceMagayaImport` | Precios de venta de Magaya |
| `SalePriceMagayaArrayImport` | Precios de venta (array) |
| `PurchaseSeatImport` | Asientos de compra |
| `DailyEntrySage50Import` | Asientos de diario (Excel) |
| `DailyEntrySage50ArrayImport` | Asientos de diario (array) |
| `DailyEntrySage50TendersJsonImport` | Asientos de diario (tenders JSON) |

### 7.2 Export

`app/Exports/` — exporta de BD a Excel (`DatabaseExportController`).

> 🔑 El sistema de exportación tiene su propio ciclo: `DatabaseExportController`
> + `cleanup()` horario + descarga firmada (`/database/export/download/{filename}`,
> middleware `signed`).

---

## 8. Events, Listeners y Notifications

### 8.1 Eventos

| Evento | Cuándo |
|--------|--------|
| `Facturacion\FacturacionIniciada` | Comienza una emisión |
| `Facturacion\FacturacionEmitida` | La factura fue emitida (con CUFE) |
| `Facturacion\FacturacionError` | Error durante la emisión |
| `Facturacion\FacturacionImportada` | Factura importada correctamente |
| `Facturacion\FacturacionImportacionError` | Error en la importación |
| `Fikable\CreateOrderEvent` | Se creó una orden en Fikable |

### 8.2 Listeners

| Listener | Rol |
|----------|-----|
| `Listeners\Facturacion\*` | Reaccionan a los eventos de facturación |
| `Listeners\Fikable\*` | Reaccionan a la creación de órdenes |
| `JobCompletedListener` | Notificación de job completado |
| `LogSuccessfulLogin` | Log de inicio de sesión |
| `LogSuccessfulLogout` | Log de cierre de sesión |

### 8.3 Notificaciones

| Notificación | Cuándo |
|--------------|--------|
| `TokenExpiringNotification` | Un token está por expirar |
| `FeValidationFailedNotification` | Una FE falló la validación |
| `PacProcessAuditNotification` | Auditoría del proceso PAC |
| `PacDownloadStartedNotification` | Inicio de descarga masiva del PAC |
| `BulkInvoiceEmissionCompleted` | Terminó una emisión masiva |
| `BulkInvoicesDeletionCompleted` | Terminó una eliminación masiva |

---

> Siguiente: [10 - Flujos de facturación electrónica](10-flujos-facturacion-electronica.md)
