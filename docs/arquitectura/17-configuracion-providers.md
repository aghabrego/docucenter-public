# 17 - Configuración, Providers y CRUD

> Los **31 archivos de `config/`**, los **7 service providers**, los **33
> componentes CRUD** y el pipeline de exportación Excel: la capa que une todo
> lo demás.

---

## 📑 Índice

1. [Los service providers](#1-los-service-providers)
2. [Los eventos y sus listeners](#2-los-eventos-y-sus-listeners)
3. [Los archivos de configuración](#3-los-archivos-de-configuracion)
4. [Los componentes CRUD](#4-los-componentes-crud)
5. [Exports e Imports](#5-exports-e-imports)
6. [Las vistas](#6-las-vistas)
7. [Las traducciones](#7-las-traducciones)

---

## 1. Los service providers

7 providers en `app/Providers/`.

### 1.1 `AppServiceProvider` — el coordinador

| Método | Qué hace |
|--------|----------|
| `register()` | **Registra los servicios automáticamente** vía `RegisterService::register($this->app)` |
| `register()` | Define los facades (`__defineFacades()`) |
| `register()` | **Resuelve la BD por organization** vía un `PDO` con `USE \`$databaseName\`;` |
| `boot()` | `Schema::defaultStringLength(255)` |
| `boot()` | `Sanctum::usePersonalAccessTokenModel(Personalaccesstoken::class)` |
| `boot()` | Registra el `SettingMenuComposer` en dos layouts |
| `boot()` | Aplica el idioma a las vistas de autenticación |

> 🔑 **El `PDO` con `USE \`$databaseName\``** es lo que permite que un solo
> proceso maneje varias bases de datos de tenant sin recargar la conexión.

#### El composer de idioma

Las vistas de autenticación **no pasan por el trait `SetLocale`** (no son
componentes Livewire), así que el idioma se aplica por composer:

```php
View::composer('layouts.auth', SettingMenuComposer::class);
View::composer('auth.login', SettingMenuComposer::class);
// ... auth.2fa_verify, auth.2fa_settings, auth.verify, auth.register
```

> ⚠️ Se registra **en cada vista Y en el layout**, porque la vista hija se
> renderiza **antes** que el layout: un composer solo en el layout llegaría
> tarde para el contenido de la tarjeta.

### 1.2 `RouteServiceProvider` — las rutas y el rate limit

```php
public const HOME = '/admin';

public function boot()
{
    $this->configureRateLimiting();

    Route::pattern('customer', '\s+');   // ← permite espacios en el slug

    $this->routes(function () {
        Route::middleware('api')->prefix('api')->group(base_path('routes/api.php'));
        Route::middleware('web')->group(base_path('routes/web.php'));
    });
}

protected function configureRateLimiting()
{
    RateLimiter::for('api', function (Request $request) {
        return Limit::perMinute(60)->by($request->user()?->id ?: $request->ip());
    });
}
```

**Detalles importantes:**

| Detalle | Significado |
|---------|-------------|
| `HOME = '/admin'` | La ruta raíz del panel |
| `Route::pattern('customer', '\s+')` | **Permite espacios** en el parámetro `customer` (los nombres tienen espacios) |
| Rate limit | 60/min, por **usuario** si hay sesión, por **IP** si no |

### 1.3 `EventServiceProvider` — el mapa de eventos

Mapea los eventos del sistema a sus listeners:

| Evento | Listener |
|--------|----------|
| `Registered` | `SendEmailVerificationNotification` |
| `Login` | `LogSuccessfulLogin` |
| `Logout` | `LogSuccessfulLogout` |
| `CreateOrderEvent` (Fikable) | `RegisterEventHandler` |
| `JobProcessed` | `JobCompletedListener` |
| `FacturacionIniciada` | `DispatchFacturacionWebhook` |
| `FacturacionEmitida` | `DispatchFacturacionWebhook` |
| `FacturacionError` | `DispatchFacturacionWebhook` |
| `FacturacionImportada` | `DispatchFacturacionWebhook` |
| `FacturacionImportacionError` | `DispatchFacturacionWebhook` |

> 🔑 **Los 5 eventos de facturación disparan el mismo listener**
> (`DispatchFacturacionWebhook`). Ese es el mecanismo que notifica a las
> integraciones externas.

### 1.4 Los demás

| Provider | Rol |
|----------|-----|
| `AuthServiceProvider` | Policies y guards |
| `PanelComponentsServiceProvider` | Registro de los componentes del panel (framework `weirdopanel`) |
| `BroadcastServiceProvider` | Eventos de broadcast |
| `CloudVisionProvider` | Cliente de Google Cloud Vision |

---

## 2. Los eventos y sus listeners

### 2.1 Los 6 eventos del sistema

| Evento | Namespace | Cuándo |
|--------|-----------|--------|
| `FacturacionIniciada` | `App\Events\Facturacion` | Comienza una emisión |
| `FacturacionEmitida` | `App\Events\Facturacion` | La factura fue emitida (con CUFE) |
| `FacturacionError` | `App\Events\Facturacion` | Error en la emisión |
| `FacturacionImportada` | `App\Events\Facturacion` | Factura importada |
| `FacturacionImportacionError` | `App\Events\Facturacion` | Error en la importación |
| `CreateOrderEvent` | `App\Events\Fikable` | Se creó una orden en Fikable |

### 2.2 Los listeners

| Listener | Rol |
|----------|-----|
| `DispatchFacturacionWebhook` | Envía el webhook saliente correspondiente |
| `RegisterEventHandler` | Registra la orden de Fikable |
| `JobCompletedListener` | Notificación de job completado |
| `LogSuccessfulLogin` / `LogSuccessfulLogout` | Auditoría de sesión |

### 2.3 El patrón de los eventos de facturación

```php
// app/Jobs/EmitObjectJob.php
try {
    event(new FacturacionEmitida(
        organizationId:        $this->organization->id,
        organizationNombre:    $orgNombre,
        organizacionRuc:       $this->organization->ruc,
        invoiceNumber:         $emissionResult['invoiceNumber'],
        pacName:               $pacConfiguration->name,
        numeroDocumentoFiscal: $emissionResult['numeroDocumentoFiscal'],
        puntoFacturacion:      $emissionResult['puntoFacturacion'],
        fechaEmision:          $emissionResult['fechaEmision'],
        cufe:                  $emissionResult['cufe'],
        tipoDocumento:         $emissionResult['tipoDocumento'],
        receptorNombre:        $emissionResult['receptorNombre'],
        receptorRuc:           $emissionResult['receptorRuc'],
        totalNeto:             $emissionResult['totalNeto'],
        totalItbms:            $emissionResult['totalItbms'],
        total:                 $emissionResult['total'],
    ));
} catch (\Throwable $webhookEx) {
    Log::warning('Error al disparar evento FacturacionEmitida', [...]);
}
```

> 🔑 **El `try/catch` alrededor del evento es obligatorio.** Si el webhook
> falla, la factura **ya emitida** no debe invalidarse. Solo se registra un
> `Log::warning`.

---

## 3. Los archivos de configuración

31 archivos en `config/`. Los de Laravel estándar son conocidos; estos son los
**propios del proyecto** y los que afectan el comportamiento:

### 3.1 Configuraciones de integraciones

| Archivo | Qué configura |
|---------|---------------|
| `config/docuclickai.php` | Pipeline OCR de notas de crédito: colas, workers, umbrales |
| `config/zoho.php` | Credenciales y endpoints de Zoho Books |
| `config/weirdo_panel.php` | El framework base del panel (`weirdolabs/weirdopanel`) |
| `config/weirdbot.php` | El chatbot: modelo de IA, prompts, límites |
| `config/weirdo_helper.php` | Utilidades del framework helper |

### 3.2 Configuraciones de operación

| Archivo | Qué configura |
|---------|---------------|
| `config/dynamicACL.php` | Los roles y permisos (paquete DynamicAcl) |
| `config/sidebar.php` | El menú lateral del panel |
| `config/imap.php` | La conexión IMAP para leer emails (configuración y respaldos) |
| `config/request-docs.php` | La documentación autogenerada de la API |
| `config/webhook-server.php` | La firma y verificación de webhooks (Spatie) |
| `config/google2fa.php` | El segundo factor de autenticación |
| `config/cors.php` | Los orígenes permitidos |
| `config/helper.php` | Configuración del helper |

### 3.3 Las de Laravel estándar relevantes

| Archivo | Nota |
|---------|------|
| `config/database.php` | Las conexiones: `mysql`, `sqlsrv`, `redis`, `catalog` |
| `config/queue.php` | Redis como driver de cola |
| `config/sanctum.php` | La expiración de los tokens |
| `config/rate-limiting.php` | Los limitadores |
| `config/excel.php` | Maatwebsite Excel (imports/exports) |
| `config/mail.php` | El envío de correo |
| `config/logging.php` | Los canales de log |
| `config/livewire.php` | Livewire |
| `config/filesystems.php` | Los discos (local, Drive) |
| `config/broadcasting.php` | Los broadcasts |
| `config/cache.php`, `config/session.php`, `config/view.php`, `config/hashing.php`, `config/auth.php`, `config/app.php`, `config/testing.php` | Estándar de Laravel |

### 3.4 `config/supervisor/`

4 configuraciones de cola que definen las **prioridades**:

| Archivo | Prioridad |
|---------|-----------|
| `laravel-worker-batch.conf` | Media — procesos por lotes |
| `laravel-worker-high.conf` | **Alta** (100) — `sales`, `fe_verification`, `pac_processing` |
| `laravel-worker-default.conf` | Por defecto (200) |
| `laravel-worker-light.conf` | Baja — tareas de mantenimiento |

> 📖 Ver el detalle de las colas en
> [04 - Jobs y colas](04-jobs-colas.md).

---

## 4. Los componentes CRUD

33 componentes en `app/CRUD/` que implementan la lógica CRUD reutilizable de
los catálogos del panel.

### 4.1 El patrón

```
app/Http/Livewire/Admin/Province.php     ← el componente Livewire
app/CRUD/ProvinceComponent.php            ← su lógica CRUD
```

El componente Livewire delega la lógica al componente CRUD.

### 4.2 Los 33 componentes

| Grupo | Componentes |
|-------|-------------|
| **Geografía** | `ProvinceComponent`, `DistrictComponent`, `CorregimientoComponent` |
| **Fiscales** | `ContributortypeComponent`, `ReceivertypeComponent`, `TypeoperationComponent`, `NatureoperationComponent`, `DestinationoperationComponent`, `DestinationcountryoperationComponent`, `PaymenttimeComponent`, `TypepaymentmethodComponent`, `ObjectretentionComponent`, `ItemclassComponent`, `TypedocumentComponent` |
| **InvuPOS** | `ItemcategoryinvuposComponent`, `ItemsubcategoryinvuposComponent`, `PurchasecategoryinvuposComponent`, `TypepaymentinvuposComponent`, `TypediscountinvuposComponent`, `TaxinvuposComponent`, `JournalCashierItemInvuposComponent`, `TypepaymentfikableComponent`, `TypepaymentlightspeedComponent` |
| **Configuración** | `ConfigurationemailorganizationComponent`, `ConfigurationinvuposorganizationComponent`, `ConfigurationsqlorganizationComponent` |
| **Otros** | `OrganizationComponent`, `EmissionaciComponent`, `DeliveryformComponent`, `CompanysessionComponent`, `ArchiveComponent` |

> 🔑 **Para agregar un catálogo nuevo:** copia el patrón de `Province` —
> 4 componentes Livewire + 1 componente CRUD + 1 entrada en el nav.

---

## 5. Exports e Imports

### 5.1 El export

`app/Exports/` — un solo export. El flujo completo:

```
DatabaseExportController
  ├─ genera el Excel
  ├─ lo guarda en el storage
  └─ el usuario lo descarga por /database/export/download/{filename}
       └─ middleware `signed` (URL firmada)
```

**El `cleanup()`** de `DatabaseExportController` corre **cada hora** y borra
los archivos temporales. Sin él, el storage crecería sin control.

### 5.2 Los 9 imports

Todos usan Maatwebsite Excel:

| Import | Qué importa |
|--------|-------------|
| `CustomerMagayaImport` | Clientes de Magaya |
| `VendorMagayaImport` | Proveedores de Magaya |
| `ProductMagayaImport` | Productos de Magaya |
| `SalePriceMagayaImport` | Precios de venta de Magaya |
| `SalePriceMagayaArrayImport` | Precios de venta (array, no Excel) |
| `PurchaseSeatImport` | Asientos de compra |
| `DailyEntrySage50Import` | Asientos de diario (Excel) |
| `DailyEntrySage50ArrayImport` | Asientos de diario (array) |
| `DailyEntrySage50TendersJsonImport` | Asientos de diario (tenders en JSON) |

> 🔑 **Las variantes "array" existen para cuando los datos vienen de la API,
> no de un archivo Excel.** El import de Excel es solo la envoltura.

---

## 6. Las vistas

365 archivos en `resources/`, de los cuales 356 son Blade.

| Ubicación | Contenido |
|-----------|-----------|
| `resources/views/livewire/admin/*` | Vistas de los componentes del panel |
| `resources/views/layouts/*` | Layouts (`app-setting`, `app-setting-new`, `auth`) |
| `resources/views/auth/*` | Login, 2FA, registro, verificación |

> ⚠️ **Regla del proyecto:** nunca modificar el `->layout()` de un componente
> Livewire existente. El layout se cambia en la vista Blade, no en el
> componente.

---

## 7. Las traducciones

10 archivos en `lang/`:

| Archivo | Contenido |
|---------|-----------|
| `lang/es/auth.php` | Mensajes de autenticación en español |
| `lang/es/passwords.php` | Restablecimiento de contraseña |
| `lang/es/pagination.php` | Paginación |
| `lang/es/validation.php` | **Mensajes de validación** (los que ve el usuario) |
| `lang/es/app.php` | Mensajes generales |
| `lang/en/*` | Los mismos en inglés |
| `lang/es_panel.json` | **Diccionario del panel** (menús, botones) |
| `lang/en_panel.json` | El panel en inglés |

> 🔑 **Los mensajes de validación son los que ve el usuario final**, así que
> deben estar en español. Los archivos `en/` existen como fallback.

---

> Anterior: [16 - Arquitectura de testing](16-testing.md) ·
> Siguiente: [18 - Despliegue y producción](18-despliegue-produccion.md)
