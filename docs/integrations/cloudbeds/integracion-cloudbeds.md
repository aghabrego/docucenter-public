# Integración con Cloudbeds - OAuth 2.0

> Estado: flujo completo. Authorization code + refresh automatico, persistencia de tokens, selector de propiedad multi-tenant con listado de `getHotels`.

DocuCenter implementa el flujo OAuth 2.0 de **Technology Partner** de Cloudbeds segun la documentacion oficial en [developers.cloudbeds.com](https://developers.cloudbeds.com/docs/alternative-oauth-20-authentication-method).

---

## Endpoints expuestos

| Metodo | URL | Nombre de ruta | Controlador |
|--------|-----|----------------|-------------|
| GET | `/cloudbeds/auth` | `cloudbeds.auth` | `App\Http\Controllers\CloudbedsAuthController@redirectToProvider` |
| GET, POST | `/cloudbeds/callback` | `cloudbeds.callback` | `App\Http\Controllers\CloudbedsAuthController@handleProviderCallback` |

La URL `https://{APP_URL}/cloudbeds/callback` debe registrarse como **Redirect URI** en el portal de partners de Cloudbeds
([https://developers.cloudbeds.com/](https://developers.cloudbeds.com/)) al crear la aplicacion OAuth 2.0. Cloudbeds **requiere HTTPS**.

## Endpoints externos consumidos

| Operacion | URL | Scope |
|-----------|-----|-------|
| Authorization (redirect user-agent) | `GET https://api.cloudbeds.com/oauth` | - |
| Intercambio code -> tokens / refresh  | `POST https://api.cloudbeds.com/api/v1.3/access_token` (form-urlencoded) | - |
| Listado de propiedades del grupo | `GET https://api.cloudbeds.com/api/v1.3/getHotels` | `read:hotel` |
| Detalle de una propiedad | `GET https://api.cloudbeds.com/api/v1.3/getHotelDetails` | `read:hotel` |
| Info del usuario autorizante | `GET https://api.cloudbeds.com/api/v1.3/userinfo` | - |
| Documentos fiscales (listado) | `GET https://api.cloudbeds.com/fiscal-document/v1/fiscal-documents` | `read:reservation` |
| Transacciones de un documento | `GET https://api.cloudbeds.com/fiscal-document/v1/fiscal-documents/{id}/transactions` | `read:reservation` |
| Features de la propiedad | `GET https://api.cloudbeds.com/fiscal-document/v1/property/features` | `write:reservation` |

### Scopes requeridos

| Scope | Habilita |
|-------|----------|
| `read:hotel` | Listar propiedades del grupo y ver sus detalles |
| `read:reservation` | Listar documentos fiscales (facturas, notas de credito) y sus transacciones |
| `write:reservation` | Crear, actualizar o anular documentos fiscales y consultar las features de la propiedad |

El scope por defecto de DocuCenter es **`read:hotel read:reservation`**. Sin
`read:reservation` el endpoint de documentos fiscales responde **HTTP 403
ACCESS_DENIED**. El scope `write:reservation` se agrega solo si la propiedad
necesita crear o actualizar documentos.

### Trampa de los scopes: el refresh NO amplia permisos

El access_token de Cloudbeds es un JWT con los scopes concedidos en el
**consentimiento original** (claim `scp`). El endpoint de refresh de Cloudbeds
**hereda esos scopes**: renovar el token nunca agrega permisos.

Esto genera un caso trampa:

1. El operador edita `settings['scope']` en el formulario y escribe
   `read:hotel read:reservation write:reservation`.
2. El token sigue teniendo los scopes del consentimiento anterior.
3. La API responde **403 ACCESS_DENIED** y no hay reintento que lo solucione.

**Solo un nuevo consentimiento (re-autorizacion) cambia los scopes.** El
refresh con `grant_type=refresh_token` no los cambia.

Por eso DocuCenter:

- guarda `settings['granted_scopes']` con lo realmente concedido;
- valida el `scp` del token contra el scope solicitado **antes de gastar
  paginas de API** (`CloudbedsService::assertScope()` y
  `ImportInvoicesJob`);
- registra un `Log::error` explicito cuando el token refrescado sigue sin
  tener los scopes pedidos;
- genera el claim `auth_time` en el mensaje de error, que es la fecha del
  consentimiento original y permite saber desde cuando el token arrastra
  los permisos viejos.

Helper de inspeccion del token: `App\Services\Cloudbeds\CloudbedsTokenHelper`
(decodifica el JWT sin validar la firma, solo para lectura de metadatos).

### Politica de reintentos y timeout

`CloudbedsService` aplica:

- **Timeout de 60 segundos** por peticion (sin esto, cURL abortaba a los 30s).
- **Reintentos con backoff incremental** (3s, 6s, 9s, hasta 3 intentos) ante
  **HTTP 403, 429 y 5xx**.

El 403 de Cloudbeds (`errorCode: ACCESS_DENIED`) se usa tambien para senalar
rate limit, por lo que es transitorio y conviene reintentarlo. Durante la
importacion masiva de documentos fiscales el job realiza muchas llamadas
seguidas, por lo que este reintento evita que la importacion se caiga.

## Organizaciones (grupo) de Cloudbeds

**No existe un endpoint `getOrganizations`.** La organizacion (llamada *group account*, *association* o *organization* en la documentacion de Cloudbeds) no es un recurso consultable por nombre. Se obtiene de dos fuentes:

| Fuente | Campo | Notas |
|--------|-------|-------|
| `POST /api/v1.3/access_token` | `resources[].type === "association"` | Es la fuente directa del `organizationID` del grupo. |
| `GET /api/v1.3/getHotels` | `data[].organizationID` | Devuelve el grupo al que pertenece cada propiedad. |

En cuentas de una sola propiedad ambos valores coinciden (`organizationID == propertyID`). En cuentas de grupo divergen: el `associationID` identifica al grupo y cada propiedad tiene su propio `propertyID`.

Consecuencia en el codigo: la clave `settings['association_id']` guarda el ID del grupo de Cloudbeds. **No** se usa `settings['organization_id']` porque en otras integraciones de DocuCenter (Zoho, ACI Cloud) esa clave ya significa el `organization_id` **de DocuCenter**.

## Variables de entorno

**No se usan.** Las credenciales se configuran **por Connection** desde el formulario
de `/admin/connections` y se guardan en la columna `settings` de la tabla `connections`.
Esto aísla cada organización/organización sin depender de variables globales del `.env`.

## Configuracion de la Connection en DocuCenter

En el panel `/admin/connections`:

1. Click **Create**.
2. Seleccionar organizacion, nombre, **Application = Cloudbeds**.
3. Completar los campos:
   - `Client ID` (de developers.cloudbeds.com)
   - `Client Secret` (idem)
   - `Redirect URI` (por defecto `${APP_URL}/cloudbeds/callback`, requerido HTTPS)
   - `Scope` (por defecto `read:hotel read:reservation`, separado por espacios)
4. Guardar -> redirige al listado.
5. En la fila de la nueva conexion, click en el icono **Autorizar con Cloudbeds** (o desde el formulario Update).

> **Al crear, el flujo es de un solo paso:** `Create::create()` detecta `application=cloudbeds` y redirige directamente a `/cloudbeds/auth?organization_id=X`, de modo que el operador no tiene que volver al listado a pulsar el boton de autorizacion.

El boton de autorizacion dirige a `/cloudbeds/auth?organization_id=X`, que:

1. Verifica que la organizacion existe y la Connection `application=cloudbeds` esta creada.
2. Guarda `organization_id` y `state` (CSRF) en cache por usuario, TTL 10 min.
3. Redirige al usuario a `https://api.cloudbeds.com/oauth` con `client_id`, `redirect_uri`, `state`, `response_type=code`, `scope`.

Cloudbeds valida, muestra scopes, y redirige a `{APP_URL}/cloudbeds/callback?code=...&state=...`.

## Callback (`/cloudbeds/callback`)

`CloudbedsAuthController::handleProviderCallback()`:

1. Verifica sesion (auth requerida).
2. Si `error` esta presente, registra `Log::warning` y redirige a la pantalla Update de la Connection con un flash de error.
3. Si no hay `code`, responde 400.
4. Valida `state` contra CSRF usando `hash_equals` (Cache pull).
5. Recupera `organization_id` del cache.
6. Carga la Connection `application=cloudbeds` y toma `client_id`/`client_secret`/`redirect_uri` de `connection.settings`. Si falta alguno, responde 400 con mensaje claro.
7. `POST https://api.cloudbeds.com/api/v1.3/access_token` con `grant_type=authorization_code`, `code`, `redirect_uri`, `client_id`, `client_secret`.
8. Persiste en `connection.settings`:
   - `access_token`
   - `refresh_token`
   - `expires_in` (28800 segundos por defecto)
   - `token_obtained_at` (UNIX)
   - `token_expires_at` (Y-m-d H:i:s)
   - `token_type` (Bearer)
   - `properties` (lista enrichida desde `getHotels`: `property_id`, `property_name`, `organization_id`, `timezone`, `currency`)
   - `association_id` (ID del grupo de Cloudbeds, desde `resources[type=association]`)
   - `property_id` (auto-seleccionado si solo hay una propiedad)
   - `property_name` y `property_organization_id` (datos de la propiedad vinculada)
9. Si hay >1 propiedad, marca sesion `cloudbeds_needs_property_selection=true` y redirige al Update para que el operador elija.
10. Invalida la cache `cloudbeds_properties_{connection_id}` para que la pantalla Update use el listado recien sincronizado.
11. Si todo OK, redirige al formulario Update con mensaje de exito.

## Selector de propiedad multi-tenant

Si el token da acceso a multiples propiedades Cloudbeds, el operador debe elegir una desde el formulario Update:

- Dropdown muestra `properties[]` con el nombre de la propiedad y el `property_id` entre parentesis.
- Boton **Vincular Propiedad Seleccionada** llama a `selectCloudbedsProperty()` que guarda en `connection.settings`:
  - `property_id`
  - `property_name`
  - `property_organization_id`

## Listado de propiedades (`getHotels`)

El formulario Update muestra una tabla con todas las propiedades accesibles al token, obtained via `GET /api/v1.3/getHotels`:

| Columna | Origen |
|---------|--------|
| Property ID | `data[].propertyID` |
| Nombre | `data[].propertyName` |
| Organizacion | `data[].organizationID` |
| Moneda | `data[].propertyCurrency.currencyCode` |
| Zona horaria | `data[].propertyTimezone` |

- **Refresco automatico:** `Update::mount()` llama a `refreshCloudbedsProperties()` si ya hay `access_token`. La consulta se cachea **10 minutos** (`CLOUDBEDS_PROPERTIES_CACHE_TTL`) porque Cloudbeds tiene limites de rate estrictos.
- **Boton "Refrescar lista":** llama `refreshCloudbedsProperties(true)`, que invalida la cache y fuerza la consulta a la API.
- Si la API falla se conserva la cache local y se muestra el error en un `alert warning`; la autorizacion nunca se bloquea por un fallo de `getHotels`.

## Refresh automatico de tokens

`CloudbedsAuthController::refreshAccessToken(Connection $connection): bool`:

- Es idempotente. Si el `token_expires_at` esta a mas de `ACCESS_TOKEN_REFRESH_MARGIN` (5 min) del futuro, no hace nada.
- Si esta a <5min de expirar (o ya expiro), llama a `POST /access_token` con `grant_type=refresh_token`.
- Actualiza `access_token`, `refresh_token`, `expires_in`, `token_obtained_at`, `token_expires_at`.
- Registra `Log::info` con el resultado.

Cloudbeds entrega un `refresh_token` permanente (vence a los 365 dias de inactividad). El comando artisan mantiene los tokens frescos en todas las Connections.

## CloudbedsService

Ubicacion: `app/Services/Cloudbeds/CloudbedsService.php`.

```php
use App\Services\Cloudbeds\CloudbedsService;

$service = new CloudbedsService($connection);
$service->ensureFreshToken();
$response = $service->apiCall('GET', '/api/v1.3/getHotels');
```

- `ensureFreshToken(): bool` -> llama al refresh si es necesario.
- `apiCall(string $method, string $path, array $options)` -> ejecuta peticion autenticada con `Bearer ${access_token}`. Si recibe `401`, reintenta una vez tras refresh forzado.
- `listProperties(): array` -> devuelve la lista cacheada de propiedades accesibles.
- `getHotels(array $filters = []): array` -> consulta `GET /api/v1.3/getHotels` y devuelve las propiedades con `property_id`, `property_name`, `organization_id`, `timezone` y `currency`. Acepta los filtros de la API (`propertyIDs`, `propertyName`, `propertyCity`, `pageNumber`, `pageSize`).
- `syncProperties(array $filters = []): array` -> llama a `getHotels()` y persiste el resultado en `connection.settings['properties']`, preservando el `organization_id` cacheado cuando `getHotels` no lo entrega.
- `getPropertyId(): ?string` / `setPropertyId(string)` -> lectura/escritura del propertyID vinculado.

## Comando artisan

```
php artisan cloudbeds:auth --list                 # Lista todas las Connections cloudbeds
php artisan cloudbeds:auth --authorize=ORG_ID    # Genera URL de autorizacion para abrir en navegador
php artisan cloudbeds:auth --refresh=CONN_ID     # Refresca el access_token de una Connection
php artisan cloudbeds:auth --refresh-all         # Refresca todas (tambien corre via scheduler cada 2h)
php artisan cloudbeds:auth --show=CONN_ID        # Muestra estado detallado
php artisan cloudbeds:auth --revoke=CONN_ID      # Limpia tokens (fuerza re-auth)
```

## Scheduler

`App\Console\Kernel::schedule()` ejecuta:

```php
$schedule->command('cloudbeds:auth --refresh-all')
    ->everyTwoHours()
    ->withoutOverlapping()
    ->runInBackground();
```

Mantiene los `access_token` frescos de todas las Connections en background. El margen de 5min previo a `token_expires_at` evita carreras cuando dos invocaciones coinciden.

## UI en `/admin/connections`

- **Listado (`single.blade.php`)**: badge "Sin autorizado / Sin propiedad / Conectado" segun `access_token` y `property_id`. Cuando hay propiedad vinculada muestra el **nombre del hotel** en el badge. Boton "Autorizar con Cloudbeds" cuando no hay token.
- **Formulario Create**: opcion `Cloudbeds` en el dropdown de aplicaciones; campos client_id / client_secret / scope. El `redirect_uri` es readonly con el valor fijo del callback. Al guardar redirige automaticamente al flujo OAuth.
- **Formulario Update**: panel de estado OAuth (con expiracion, propiedad activa y organizacion), alerta de "Autorizacion Requerida" o "Conexion OAuth activa" con expiracion y propiedad actual, URL a registrar en developers.cloudbeds.com, tabla de propiedades de Cloudbeds con boton "Refrescar lista", y selector de propiedad post-autorizacion.

## Logs / debugging

Buscar en `storage/logs/laravel.log`:

| Evento | Nivel |
|--------|-------|
| `Cloudbeds OAuth: tokens guardados` | INFO |
| `Cloudbeds OAuth: el token recibido no tiene todos los scopes solicitados` | ERROR |
| `Cloudbeds refresh: token refrescado` | INFO |
| `Cloudbeds refresh: el token refrescado no tiene todos los scopes solicitados. Re-autorice la conexion.` | ERROR |
| `Cloudbeds: el access_token no tiene el scope requerido por el endpoint` | ERROR |
| `Cloudbeds-Import: el access_token no tiene los scopes necesarios para leer documentos fiscales` | ERROR |
| `Cloudbeds refresh: fallo al refrescar token` | ERROR |

## Limitaciones conocidas

- **Multi-property por Connection**: actualmente se vincula una sola `property_id` por Connection. Si una organizacion de DocuCenter necesita sincronizar varias propiedades Cloudbeds, hay que crear varias Connections (cada una con su propia organizacion y propiedad).
- **HTTPS obligatorio**: Cloudbeds no acepta redirect_uri con `http://` en produccion. Para desarrollo local usar tunel (`ngrok`, `cloudflared`) con HTTPS.
- **Wildcards prohibidos**: `https://*.midominio.com` no es valido como redirect_uri.
