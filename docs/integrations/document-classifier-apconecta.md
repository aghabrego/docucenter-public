# Clasificador DGI Panamá — Apconecta Async

Fecha: 2026-08-18
Versión del proyecto: workspace local /home/weirdolabs/code/docucenter

## Resumen

Integración asíncrona con el endpoint `POST /v1/documents/classify/async` de
[model.apconecta.com](https://model.apconecta.com) para clasificar documentos
electrónicos DGI Panamá (códigos B06 01-09).

La API encola el job y responde `HTTP 202` con un `job_id` en milisegundos;
Phi-4 (Ollama local en el servidor Apconecta) procesa el texto en background
5-60s y dispara un webhook cuando termina.

Esta implementación es **no bloqueante**: el flujo de importación de facturas
NO espera el resultado. El resultado llega por webhook y solo se persiste en
BD para correlación posterior (`Solo stored + log`, decisión de diseño).

## Componentes

### 1. Tabla `document_classifications`

Migración: `database/migrations/2026_08_18_120000_create_document_classifications_table.php`

Campos clave:
- `job_id` UUID único devuelto por el API
- `status` (`pending`/`running`/`completed`/`failed`)
- `suffix`, `customer` contexto enviado
- `context` JSON libre (filename, source, etc.)
- `result_code` (01-09), `result_doc_type`, `result_label`, `result_category`,
  `result_confidence`, `result_method`, `result_model`
- `text_chars`, `error_message`, `api_created_at`, `completed_at`

Modelo Eloquent: `app/Models/DocumentClassification.php`

### 2. Servicio extendido + Helper

`app/Services/WeirdBotService.php` — método nuevo: `classifyDocumentAsync()`

```php
$weirdBot->classifyDocumentAsync(
    $text,                       // string OCR completo / XML crudo
    (string) $organizationId,    // customer (orgId)
    'docucenter',                // suffix fijo
    ['source' => '...', 'filename' => '...']  // context libre
);
```

Retorna `['success' => bool, 'job_id' => ?string, 'classification_id' => ?int]`.

Persiste el job en `document_classifications` con `status = pending` antes de
devolver, para que el webhook pueda actualizarlo al llegar.

**Helper publico** (`app/Support/helper.php`):

```php
dispatch_document_classification(
    string $text,
    $customer = null,
    string $suffix = 'docucenter',
    array $context = [],
    bool $throwOnError = false
): array|false
```

Wrapper que:
- es mas facil de invocar (sin `app(WeirdBotService::class)`),
- nunca bloquea el flujo por excepcion (retorna `false` en error salvo `throwOnError=true`),
- encapsula la logica `if (empty(text)) return false`,
- esta disponible globalmente via autoload de composer (sin import explicito).

### 3. Receptor del webhook

`app/Http/Controllers/Api/DocumentClassificationWebhookController.php`

Ruta pública: `POST /api/webhook/document-classification`

Eventos manejados:
| Evento | Acción |
|---|---|
| `document_classification_started` | `status = running` |
| `document_classification_completed` | `status = completed` + poblar `result_*`, `result_model`, `completed_at` |
| `document_classification_failed` | `status = failed` + poblar `error_message`, `completed_at` |

Si el `job_id` no existe en BD, se hace log warning y se responde 200 para no
generar reintentos innecesarios en Apconecta.

### 4. Disparador

En `app/Utils/ImportData.php` método `getDataPDF()`:

1. Se hace OCR (CloudVision → `textDetection`) como siempre.
2. Antes del parseo real, se extrae el texto consolidado de la primera
   anotación (`textAnnotation[0]->getDescription()`).
3. Se llama a `dispatch_document_classification()` (helper global):
   ```php
   dispatch_document_classification(
       $ocrFullText,
       (string) $orgActive->id,
       'docucenter',
       ['source' => 'importData::getDataPDF', 'filename' => $file->getClientOriginalName()]
   );
   ```
4. El helper gestiona errores internamente; si Apconecta esta caido
   simplemente retorna `false` y el flujo de importacion continua.

## Activación

### Prerequisitos en `.env`

```bash
WEIRDBOT_ENABLED=true
WEIRDBOT_API_URL=https://model.apconecta.com
WEIRDBOT_API_TOKEN=<bearer token>
```

Sin estos valores, `classifyDocumentAsync()` retorna `success=false` con el
mensaje *"El servicio de chatbot no está habilitado"* y no afecta el flujo.

### Migración

```bash
# Dentro del contenedor Docker
docker exec -it docucenter-app-1 php artisan migrate
```

### Verificación end-to-end

1. Subir un PDF en cualquier pantalla de ImportData
2. Verificar `storage/logs/laravel.log` → buscar `WeirdBot classifyDocumentAsync encolado`
3. Esperar 5-60 segundos
4. Verificar log → `DocumentClassificationWebhook: clasificacion completada`
5. Verificar BD:
   ```sql
   SELECT job_id, status, result_code, result_doc_type, result_method
   FROM document_classifications
   ORDER BY id DESC LIMIT 10;
   ```

## Limitaciones conocidas

- **Solo `getDataPDF()`**: por ahora solo se dispara desde el flujo de previsualización
  de PDF. Los flujos `xml()` y `xmlGT()` no lo disparan todavía (son datos estructurados
  directamente del XML; la decisión original fue arrancar por OCR).
- **No hay fallback si Apconecta falla**: el job nunca se reintenta localmente;
  la falla queda registrada como warning en log.
- **Webhook sin firma HMAC**: cualquier request al endpoint es aceptada si trae un
  `job_id` válido. En producción, idealmente colocar la ruta detrás de un firewall
  o agregar verificación de IP origen (Apconecta publica rangos específicos).
- **`text` muy largo**: Phi-4 tiene un límite de contexto. Facturas PDF típicas
  (~5000 chars) caben sin problema. Documentos muy largos podrían truncarse.
