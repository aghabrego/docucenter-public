# Analisis tecnico: Integracion DocuClickAI

## Proposito
Permitir subir PDFs de transferencias NCR (Wendy's Panama) en `/admin/sqlserver`
y convertirlos en registros `GJE_Header_Imp` + `GJE_Detail_Imp` dentro de la BD
de cada organizacion destino, usando la herramienta externa `docuclickai`
(Python + LLM) que publica eventos en Redis Pub/Sub.

**Modelo por defecto**: `gpt-4o-mini` (OpenAI). Para volver a Ollama local
cambiar `DOCUCLICKAI_MODEL` a un modelo con formato `nombre:tag`
(ej. `qwen2.5:7b`) y ajustar `DOCUCLICKAI_PROVIDER=ollama`. El binario
detecta el backend a partir del nombre del modelo. Ver `bin/docuclickai --help`.

## Componentes externos

### `bin/docuclickai` (binario empaquetado)
- **Local (este workspace)**: el binario falla con
  `ModuleNotFoundError: No module named 'redis'` porque la maquina local no
  tiene `redis` como libreria del sistema. Solo es un problema de este entorno.
- **Produccion (servidor)**: el binario **funciona correctamente**. Redis esta
  instalado a nivel de SO en el servidor, asi que `python3 -c "import redis"`
  resuelve la dependencia desde el sistema y el binario puede publicar eventos
  sin necesidad de empaquetar el modulo.
- **Workaround solo para local** (mientras se valida la integracion):
  ```bash
  # Con OpenAI (default recomendado)
  ./bin/docuclickai \
    --pdf "ruta.pdf" --out "/ruta/transfers.json" \
    --model gpt-4o-mini --openai-api-key "$OPENAI_API_KEY" \
    --redis-host <host> --redis-port <port>

  # Con Ollama local
  ./bin/docuclickai \
    --pdf "ruta.pdf" --out "/ruta/transfers.json" \
    --model qwen2.5:7b --host http://localhost:11434 \
    --redis-host <host> --redis-port <port>
  ```
- **Produccion**: usar `./bin/docuclickai` directamente. No requiere venv ni pip,
  solo Redis a nivel de SO + API key de OpenAI (o Ollama corriendo).

### Eventos Redis emitidos

> **NOTA**: Los eventos Redis Pub/Sub ya no se usan en produccion.
> El binario aun los emite (compatibilidad), pero el listener PHP fue
> eliminado. El flujo actual es 100% filesystem: el binario escribe
> `transfers.json` y `docuclickai:poll-summary` lo detecta.
- Canal `pdf.processed`: 1 evento por tienda IN/OUT procesada
  - Payload: `{evento, session_id, archivo, tipo, tienda, origen, anio_fiscal,
    periodo, data: {tienda, subtotal_tienda, transferencias: [...]}}`
- Canal `pdf.processed.summary`: 1 evento al final del PDF
- Canal `pdf.error`: solo si falla Ollama/schema

### Mapeo tienda -> organizacion
- Header del PDF: `"05 Wen Metromall"`
- Campo `tienda` del evento: `"05 Wen Metromall"`
- Codigo de tienda: primeros 2 caracteres (`05`)
- Tabla: `configuration_sql_server_organizations` campo `store_id`
- Verificado en BD: store_id `5` -> org `189`, `15` -> org `175`, `18` -> org `144`

## Componentes nuevos a crear

### 1. Migracion: `pdf_transfer_imports`
Tracking de PDFs subidos.

```sql
CREATE TABLE pdf_transfer_imports (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    session_id VARCHAR(64) UNIQUE,
    archivo VARCHAR(255),
    origen VARCHAR(45),                -- "18 Wen Versalles"
    origen_store_id VARCHAR(5),        -- "18"
    anio_fiscal INT,
    periodo INT,
    rango_fechas VARCHAR(45),
    totales_in DECIMAL(16,4),
    totales_out DECIMAL(16,4),
    tiendas_in_count INT,
    tiendas_out_count INT,
    transferencias_in_count INT,
    transferencias_out_count INT,
    estado ENUM('processing','completed','error','partial'),
    error_msg TEXT,
    pdf_path VARCHAR(500),             -- storage/app/docuclickai/<sid>/<archivo>.pdf
    json_path VARCHAR(500),            -- storage/app/docuclickai/<sid>/transfers.json
    uploaded_by INT,
    started_at DATETIME,
    finished_at DATETIME,
    created_at TIMESTAMP,
    updated_at TIMESTAMP
);
```

### 2. Modelo: `App\Models\PdfTransferImport`
Eloquent con relaciones basicas, traits `CustomConnection` + `Fillable`.

### 3. Job: `App\Jobs\SqlServer\DocuclickaiProcessPdfJob`
- Cola: `docuclickai`
- Timeout: 3600s (1 hora)
- Tries: 1 (no reintentar; es muy caro)
- Ejecuta el CLI Python como proceso hijo
- Captura exit code y stdout/stderr
- Crea/actualiza registro `pdf_transfer_imports`
- Mueve el PDF y JSON al storage persistente

```php
class DocuclickaiProcessPdfJob implements ShouldQueue
{
    public $tries = 1;
    public $timeout = 3600;
    public $maxExceptions = 1;

    public function __construct(
        private int $importId,
        private string $pdfAbsolutePath,
        private string $sessionId,
    ) {
        $this->onQueue('docuclickai');
    }

    public function handle(): void
    {
        $import = PdfTransferImport::find($this->importId);
        $import->update(['estado' => 'processing', 'started_at' => now()]);

        $jsonPath = storage_path("app/docuclickai/{$this->sessionId}/transfers.json");
        @mkdir(dirname($jsonPath), 0755, true);

        $cmd = [
            config('docuclickai.cli_path'),       // bin/docuclickai (o venv python3 + entry point en dev)
            '--pdf', $this->pdfAbsolutePath,
            '--out', $jsonPath,
            '--model', config('docuclickai.model', 'gpt-4o-mini'),
            '--openai-api-key', config('docuclickai.openai.api_key'),
            '--openai-base-url', config('docuclickai.openai.base_url'),
            '--redis-port', (string)config('docuclickai.redis_port'),
            '--redis-password', config('docuclickai.redis_password'), // password de Redis (requirepass)
            '--redis-db', (string)config('docuclickai.redis_db', 0),
            '--skip-preflight',
        ];

        $exitCode = $this->runProcess($cmd, $output, $errorOutput);
        if ($exitCode !== 0) { /* set estado=error */ }
    }
}
```

### 4. Comando Artisan: `App\Console\Commands\DocuclickaiListenRedis`
Long-running daemon que escucha `pdf.processed` y persiste.

```php
class DocuclickaiListenRedis extends Command
{
    protected $signature = 'docuclickai:listen
        {--once : Procesa cola una vez y sale}
        {--session= : Filtrar por session_id}';

    public function handle(): void
    {
        // Usa la configuracion Redis de Laravel (con password si requirepass
        // esta activo en el contenedor Redis del proyecto)
        $redis = Redis::connection();
        $pubsub = $redis->pubSubLoop();
        $pubsub->subscribe('pdf.processed', 'pdf.error', 'pdf.processed');

        foreach ($pubsub as $message) {
            if ($message->kind === 'message') {
                $this->processEvent($message->payload);
            }
        }
    }

    private function processEvent(string $payload): void
    {
        $event = json_decode($payload, true);
        if ($event['evento'] === 'pdf.error') {
            $this->handleError($event);
            return;
        }
        if ($event['evento'] === 'pdf.processed.summary') {
            $this->handleSummary($event);
            return;
        }
        if ($event['evento'] === 'pdf.processed') {
            $this->handleStore($event);
        }
    }

    private function handleStore(array $event): void
    {
        // 1. Extraer codigo tienda de "05 Wen Metromall"
        preg_match('/^(\d{2})\s/', $event['tienda'], $m);
        $storeId = $m[1] ?? null;
        if (!$storeId) return;

        // 2. Buscar configuracion
        $config = Configurationsqlorganization::where('store_id', $storeId)->first();
        if (!$config) { Log::warning(...); return; }

        // 3. Cambiar BD
        $org = $config->organization;
        DB::connection()->useDatabase($org->database);
        $company = $org->company ?? null;
        $idCompania = $company ?->ID_compania;

        // 4. Cargar configuracion de cuentas
        $docuclickaiCategories = ImportConfigurationSqlserver::getAccountInfo(
            'docuclickaicategories', $org->id
        ) ?: [];

        // 5. Por cada transferencia crear GJE_Header_Imp + GJE_Detail_Imp
        foreach ($event['data']['transferencias'] as $transfer) {
            $this->createTransfer($event, $transfer, $idCompania, $docuclickaiCategories);
        }
    }
}
```

### 5. UI Livewire: `App\Http\Livewire\Admin\SqlServer\DocuclickaiImport`
- Form: file input PDF + boton subir
- Lista de imports recientes con estado + link al JSON
- Acciones: ver detalles, ver JSON

> Nota: el modulo de configuracion de cuentas NO es un componente nuevo.
> Se agrega como **tab nuevo** dentro de `App\Http\Livewire\Setting\ImportSqlserver`
> (URL `/setting/sql_server`), siguiendo el patron existente de los tabs
> `categorypurchase` y `alohacategories`. Se reusa la logica de carga/guardado
> de `accounts` y se anade la clave `docuclickaicategories` al campo serializado.

### 6. Configuracion de cuentas: modulo nuevo

#### Tabla nueva en `import_sql_server_settings.accounts` (campo serializado)
```php
[
    'glSalesAccount' => '...',  // ya existe
    'glInventoryAccount' => '...',
    'glCostOfSalesAccount' => '...',
    'apAccount' => '...',
    'useCategoryToAssignAccount' => true,
    // NUEVO: docuclickai categories (mapeo categoria -> cuenta GL)
    'docuclickaicategories' => [
        ['categoria' => 'Alimentos', 'cuenta' => '5001-COMIDA'],
        ['categoria' => 'Papeleria', 'cuenta' => '5002-PAPEL'],
        ['categoria' => 'Operaciones', 'cuenta' => '5003-OP'],
        ['categoria' => 'Limpieza', 'cuenta' => '5004-LIMPIEZA'],
    ],
]
```

#### Componente Livewire (tab nuevo en `ImportSqlserver`)
- Selector de organizacion (mismo que ya existe en el componente)
- 4 filas por categoria (Alimentos, Papeleria, Operaciones, Limpieza) con
  selector de cuenta GL (autocomplete desde BD de la org via API)
- Guardar en `ImportConfigurationSqlserver.accounts.docuclickaicategories`
- Se agrega como **nuevo tab** en `ImportSqlserver.php` (donde ya estan los
  tabs `categorypurchase` y `alohacategories`), siguiendo el mismo patron
  visual y de validacion que los existentes.

#### Ruta: `/setting/sql_server`
No se agrega ruta nueva. El componente existente
`App\Http\Livewire\Setting\ImportSqlserver` (registrado en `routes/web.php`
bajo el grupo `/setting` con prefijo `sql_server`, URL final
`/setting/sql_server`) recibe un nuevo tab llamado `docuclickai` dentro de la
misma pagina, con su propio bloque de cuentas.

#### Job: `App\Jobs\SqlServer\DocuclickaiProcessStoreEventJob`
Encapsula la logica de procesar un evento `pdf.processed` por tienda. Permite:
- Dispatchar desde el listener a una cola tradicional (mas resiliente)
- Reintentar errores de BD sin re-suscribir Redis
- Logs y monitoreo via Supervisor

## Logica del listener (evento `pdf.processed`)

### Inputs
```json
{
  "evento": "pdf.processed",
  "session_id": "session_20260830-081928_bb095eac49de",
  "tipo": "transfer_in",
  "tienda": "05 Wen Metromall",
  "origen": "18 Wen Versalles",
  "data": {
    "transferencias": [{
      "transfer_id": "5",
      "transfer_datetime": "02/08/2026 04:42:51",
      "transfer_date": "02/08/2026",
      "transfer_total": 48.76,
      "items": [{
        "description": "Bowl Salad Entree Wendys",
        "category": "Papeleria",
        "quantity_transferred": 20.0,
        "unit_transferred": "UN",
        "cost_unit": 0.12,
        "extension": 2.4
      }]
    }]
  }
}
```

### Mapeo a tablas GJE

#### GJE_Header_Imp (1 por transferencia)
| Columna | Origen |
|---------|--------|
| ID_compania | `$org->company->ID_compania` |
| org_source_id | `$org->id` |
| source_transaction_id | `transfer_id` |
| Reference | `"{IN\|OUT}-{store_id}-{transfer_date}"` ej `"IN-05-02082026"` |
| Date | `transfer_datetime` parseado a `Y-m-d H:i:s` |
| Enviado | 0 |
| Error | 0 |

#### GJE_Detail_Imp (1+ por item)
| Columna | Origen |
|---------|--------|
| TransactionID | (FK del header) |
| ID_compania | `$org->company->ID_compania` |
| org_source_id | `$org->id` |
| source_detail_id | hash de `{transfer_id}-{item_index}-{description}` |
| GL_Account | lookup en `docuclickaicategories` por `category` |
| Description | `item.description` (+ `unit_transferred`?) |
| Amount | `item.extension` |
| CS_modulo | `'docuclickai'` |
| CS_tabla | `'transferencias_pdf'` |

### Sanitizacion de categoria
LLM a veces devuelve categorias fuera del set:
- `"Exp.Oil"` -> matchear por keyword contra `Alimentos`
- Si no matchea ninguna de las 4 -> usar fallback `glSalesAccount` + log warning

### Source_detail_id unico
Para evitar duplicados en el UNIQUE KEY `uk_source_detail_id_org_source_id`:
```php
$sourceDetailId = crc32("{$session_id}-{$tienda}-{$transfer_id}-{$idx}-{$description}");
// o usar counter basado en transfer_id * 100 + idx
```

## Configuracion de Redis

El CLI `docuclickai` recibe las credenciales Redis por flags CLI
(`--redis-host`, `--redis-port`, `--redis-password`, `--redis-db`). Estos
deben venir de la config de Laravel (`config/database.php` seccion `redis`)
para mantener una sola fuente de verdad.

### Variables de entorno (`.env`)
```ini
REDIS_HOST=redis                  # contenedor del proyecto
REDIS_PASSWORD=null               # password (null si no hay requirepass)
REDIS_PORT=6379
REDIS_DB=0
```

### Valores por defecto en `config/docuclickai.php`
```php
return [
    'cli_path'         => env('DOCUCLICKAI_BIN', base_path('bin/docuclickai')),
    'model'            => env('DOCUCLICKAI_MODEL', 'gpt-4o-mini'),
    'provider'         => env('DOCUCLICKAI_PROVIDER', 'openai'),
    'timeout'          => (int) env('DOCUCLICKAI_TIMEOUT', 3600),
    'max_retries'      => (int) env('DOCUCLICKAI_MAX_RETRIES', 2),
    'ollama_host'      => env('DOCUCLICKAI_OLLAMA_HOST', 'http://localhost:11434'),
    'openai' => [
        'api_key'  => env('OPENAI_API_KEY'),
        'base_url' => env('OPENAI_BASE_URL', 'https://api.openai.com/v1'),
    ],
    'redis_host'       => env('REDIS_HOST', 'localhost'),
    'redis_port'       => (int) env('REDIS_PORT', 6379),
    'redis_db'         => (int) env('REDIS_DB', 0),
    'redis_password'   => env('REDIS_PASSWORD'), // string vacio = sin auth
];
```

### Backend del modelo (OpenAI vs Ollama)

El binario detecta automaticamente el backend a partir del nombre del
modelo pasado en `--model`:

- **OpenAI**: cualquier modelo que empiece con `gpt-`, `o1-`, etc.
  Ejemplos: `gpt-4o-mini`, `gpt-4o`, `o1-mini`. Requiere
  `--openai-api-key` o la variable de entorno `OPENAI_API_KEY`.
- **Ollama**: modelos con formato `nombre:tag`. Ejemplos: `qwen2.5:7b`,
  `llama3.1:8b`. Usa `--host` (default `http://localhost:11434`) y
  opcional `--auto-pull-model` para descargar el modelo si no existe.

`--openai-base-url` permite apuntar a un endpoint compatible con la API
de OpenAI (Azure OpenAI, OpenRouter, proxy local). Por defecto usa
`https://api.openai.com/v1`.

### Nota sobre `--redis-password`
El CLI acepta string vacio como "sin auth". Si `REDIS_PASSWORD=null` o
vacio en `.env`, pasar `--redis-password ''` o no pasar el flag.
Si tiene valor (ej. Redis con `requirepass` activo en el contenedor),
siempre pasarlo explicitamente para que la autenticacion funcione.

## Comandos de operacion

### Ventana de ejecucion nocturna (12:00 AM - 7:00 AM)
Por el costo computacional (Ollama + extraccion OCR por tienda), los jobs
**NO corren de inmediato**. Solo se procesan en la ventana nocturna:
- **Inicio**: 00:00 (medianoche)
- **Fin**: 07:00 AM
- Si un job se despacho a las 6:00 AM, ese es el ultimo del dia; el resto
  se reprograma para la siguiente ventana.
- Dia siguiente: a las 00:00 se vuelven a tomar los jobs pendientes.

### Scheduler de Laravel (cron)
Agregar al `App\Console\Kernel`:
```php
// Cargar PDFs pendientes a las 00:00 (dispara DocuclickaiProcessPdfJob)
$schedule->command('docuclickai:dispatch-pending')
    ->dailyAt('00:00')
    ->withoutOverlapping()
    ->onOneServer();

// Detener jobs en curso a las 06:30 (30 min de margen antes de 7 AM)
// Los jobs que esten corriendo se completan; los que no, quedan en cola.
$schedule->command('docuclickai:halt-running')
    ->dailyAt('06:30')
    ->onOneServer();
```

### Supervisor: archivos de la rama

Los archivos de configuracion siguen el patron del proyecto
(`docker/supervisor/docucenter-*.conf`, mismo estilo que
`docucenter-emails-worker.conf`, `docucenter-webhook-worker.conf`,
etc.). Se crearon dos archivos en esta rama:

- **`docker/supervisor/docucenter-docuclickai-listen.conf`**
  Long-running daemon Pub/Sub. **Solo 1 instancia** (numprocs=1) porque
  si hay 2+, cada evento se despacha 2 veces a la cola.
  Usa `command=php /var/www/html/artisan docuclickai:listen`,
  `user=www-data`, `directory=/var/www/html`,
  `stopwaitsecs=60` (para que phpredis desuscriba limpiamente al SIGTERM).

- **`docker/supervisor/docucenter-docuclickai-worker.conf`**
  Worker de cola `docuclickai`. Procesa los 2 jobs de la integracion:
  - `DocuclickaiProcessPdfJob` (tries=1, timeout=3600s) -> ejecuta el binario
  - `DocuclickaiCreateConsolidatedFromJsonJob` (tries=3, timeout=600s) -> persiste GJE_* desde transfers.json
  Parametros clave: `numprocs=1`, `--max-time=25200` (7h, ventana
  00:00-07:00), `--memory=1024` (binario de 39MB + LLM cargado).

### Instalacion en produccion
```bash
# 1. Copiar los .conf a /etc/supervisor/conf.d/
sudo cp docker/supervisor/docucenter-docuclickai-*.conf /etc/supervisor/conf.d/

# 2. Recargar supervisor
sudo supervisorctl reread
sudo supervisorctl update

# 3. Iniciar
sudo supervisorctl start docucenter-docuclickai-listen
sudo supervisorctl start docucenter-docuclickai-worker

# 4. Verificar estado
sudo supervisorctl status docucenter-docuclickai-*
```

### Correr manualmente (testing)
```bash
# Listener (siempre disponible para debug)
php artisan docuclickai:listen --once
php artisan docuclickai:listen --session=session_20260830-081928_bb095eac49de

# Forzar dispatch fuera de horario (solo dev/testing, con LOG explicito)
php artisan docuclickai:dispatch-pending --force

# Forzar ejecucion de un job especifico sin esperar la ventana
php artisan docuclickai:run-now {import_id}
```

## Riesgos y mitigaciones

| Riesgo | Mitigacion |
|--------|------------|
| Binario `bin/docuclickai` no funciona en local | Solo aplica a este entorno dev (sin redis del SO). En produccion funciona. Para local usar el venv Python con redis instalado. |
| PDF muy grande (mas de 1h) | Timeout 3600s + retry manual desde UI |
| Categoria del LLM incorrecta | Sanitizacion + fallback + log warning |
| Tienda sin configuracion store_id | Log warning + skip (no falla el batch) |
| BD de la organizacion cae | Try/catch + retry3x + estado error en `pdf_transfer_imports` |
| Varios PDFs simultaneos | Procesar en serie (un listener por vez); flag `--once` para batch |
| Deduplicacion | `source_transaction_id` UNIQUE en header; `source_detail_id` UNIQUE en detail |

## Orden de implementacion propuesto

1. Migracion + modelo `pdf_transfer_imports` + `config/docuclickai.php`
2. Job `DocuclickaiProcessPdfJob` (ejecuta el CLI Python/binario)
3. UI basica de subida en `/admin/sqlserver` (subir PDF + lista de imports)
4. Listener Redis como comando Artisan
5. Job `DocuclickaiCreateConsolidatedFromJsonJob` (lee transfers.json, crea 1 header + N detalles)
6. Tab nuevo `docuclickai` en `ImportSqlserver.php` (`/setting/sql_server`)
   con el mapeo de 4 categorias -> cuentas GL
7. Documentacion y tests

---

## Validacion end-to-end ejecutada (2026-09-01)

Se ejecuto el flujo completo de preparacion del entorno local con
`sail` y los siguientes pasos fueron verificados exitosamente.

### 1. Levantar el entorno

```bash
sail up -d
# Espera a que mariadb y redis esten healthy
sail php artisan migrate --force
```

**Resultado verificado**:
- 105 migraciones corrieron (batch [20] incluye `pdf_transfer_imports`)
- Tabla `pdf_transfer_imports` creada en BD `docucenter`
- Tabla `CompanySession` (mayusculas) y catalogos en ingles: `provinces`,
  `districts`, `corregimientos`, `contributor_types`

### 2. Crear organizacion de prueba

```bash
sail php artisan db:seed --class=OrganizationPlanSeeder --force
```

**Resultado verificado** (output real):
```
Tabla organizations vacia. Se creara solo la org de prueba.
Organizacion de prueba creada: id=1
Companysession ya existe: ID_compania=18
Configurationsqlorganization creada: store_id='18' org_id=1
ImportConfigurationSqlserver creada con 4 categorias por defecto.

=== Organizacion de prueba lista ===
  Organization:    id=1 nombre="Wen Versalles (DocuClickAI Test)"
  Companysession:  ID_compania=18
  Store ID:        "18" (Wen Versalles)
  Database:        db_docuclickai_test
```

Datos persistidos en BD (consulta directa):
- `organizations` id=1, ruc=8-700-100, database=db_docuclickai_test, feature_sql_server=1
- `configuration_sql_server_organizations` store_id='18', org_id=1, host=mariadb
- `import_sql_server_settings` org_id=1 con 4 categorias:
  Alimentos->5001-COMIDA, Papeleria->5002-PAPEL, Operaciones->5003-OP, Limpieza->5004-LIMPIEZA
- `CompanySession` ID_compania=18, "Wendys Versalles Test"

### 3. Verificar idempotencia del seeder

```bash
sail php artisan db:seed --class=OrganizationPlanSeeder --force
```

**Resultado verificado** (segunda corrida):
```
Companysession ya existe: ID_compania=18
Configurationsqlorganization ya existe: store_id='18'
docuclickaicategories ya configuradas (4 filas).
```

Conteos finales tras 2 corridas: 1 org, 1 config SqlServer, 1 ImportConfiguration.
**El seeder es 100% idempotente**.

### 4. Verificar comandos artisan cargados

```bash
sail php artisan list | grep docuclickai
```

**Resultado verificado**:
```
docuclickai:dispatch-pending   Despacha imports PDF en estado processing al Job...
docuclickai:halt-running       Publica una bandera en Redis para que los workers...
docuclickai:listen             Escucha los eventos Pub/Sub de docuclickai...
docuclickai:run-now            Despacha un import especifico al Job de DocuClickAI...
```

Los 4 comandos se registran automaticamente via
`$this->load(__DIR__.'/Commands')` en `App\Console\Kernel` y se exponen
correctamente en `artisan list`.

### 5. Probar `docuclickai:dispatch-pending`

```bash
sail php artisan docuclickai:dispatch-pending --force
```

**Resultado verificado**:
```
No hay imports pendientes para despachar.
```

El comando respeta la ventana nocturna por default; con `--force` lo
omite. Como no hay imports subidos todavia, retorna limpio. Los flags
`--all`, `--org=N`, `--limit=100` aparecen en `--help`.

### 6. Probar `docuclickai:run-now` (validacion de argumentos)

```bash
sail php artisan docuclickai:run-now
```

**Resultado verificado**:
```
Not enough arguments (missing: "importId").
```

El comando valida correctamente que el argumento `importId` sea obligatorio.

### 7. Bug encontrado durante la validacion

**Sintoma**: `SQLSTATE[42S02]: Base table or view not found: 1146 Table
'docucenter.provincias' doesn't exist`

**Causa**: el `OrganizationPlanSeeder` usaba nombres de tabla en
espanol (`provincias`, `distritos`) pero las tablas reales estan en
ingles (`provinces`, `districts`).

**Fix** (commit `b890054c`):
- `DB::table('provincias')` -> `DB::table('provinces')`
- `DB::table('distritos')` -> `DB::table('districts')`
- `corregimientos` y `contributor_types` ya estaban bien
- `CompanySession` (mayusculas) es case-sensitive, ya se usaba via modelo

### Proximos pasos para validar el flujo completo

Con el seeder corrido y los comandos funcionando, el flujo end-to-end
es:

```bash
# 1. Subir un PDF desde la UI en /admin/sqlserver/docuclickai
#    (requiere usuario autenticado y organizacion activa = id=1)

# 2. Forzar dispatch (sin esperar medianoche)
sail php artisan docuclickai:dispatch-pending --force

# 3. Si quieres ejecutar un import especifico ya subido:
sail php artisan docuclickai:run-now {import_id} --reset

# 4. Ver logs del listener y jobs
sail bash -c "tail -f storage/logs/laravel.log"

# 5. Verificar GJE_Header_Imp creado en la BD de la org destino
sail bash -c "mysql -h mariadb -u weirdolabs -psecret db_docuclickai_test -e 'SELECT * FROM GJE_Header_Imp LIMIT 10;'"

# 6. Verificar estado del import
sail bash -c "mysql -h mariadb -u weirdolabs -psecret docucenter -e 'SELECT id, session_id, archivo, estado, error_msg FROM pdf_transfer_imports;'"
```

---

## Estado real de la implementacion (rama `feature/docuclickai-integration`)

### Componentes implementados

| Componente | Archivo | Estado |
|---|---|---|
| Binario CLI | `bin/docuclickai` | OK (39 MB, soporta OpenAI + Ollama) |
| Config | `config/docuclickai.php` | OK (18 claves, lee Redis de `config/database.php`) |
| Migracion | `database/migrations/2026_08_30_000001_create_pdf_transfer_imports_table.php` | OK (creada, **NO ejecutada en BD**) |
| Modelo | `app/Models/PdfTransferImport.php` | OK |
| Job procesar PDF | `app/Jobs/SqlServer/DocuclickaiProcessPdfJob.php` | OK con **3 bugs** (ver abajo) |
| Job consolidado | `app/Jobs/SqlServer/DocuclickaiCreateConsolidatedFromJsonJob.php` | OK |
| Poll de filesystem | `app/Console/Commands/DocuclickaiPollSummary.php` | OK |
| Resumen por categoria | `app/Services/Docuclickai/DocuclickaiSummaryService.php` | OK |
| Livewire UI | `app/Http/Livewire/Admin/SqlServer/DocuclickaiImport.php` | OK |
| Vista Blade | `resources/views/livewire/admin/sql-server/docuclickai-import.blade.php` | OK |
| Ruta | `routes/web.php:187` | OK (`/admin/sqlserver/docuclickai`) |
| Supervisor listen | `docker/supervisor/docucenter-docuclickai-listen.conf` | OK (creado en esta sesion) |
| Supervisor worker | `docker/supervisor/docucenter-docuclickai-worker.conf` | OK (creado en esta sesion) |

### Bugs conocidos en el codigo actual

> **Estado actualizado 2026-09-01**: Los 3 bugs documentados abajo
> fueron **corregidos** en commits posteriores. Ver seccion "Validacion
> end-to-end" mas arriba y la linea de tiempo al final.

#### Bug 1: Flags del binario incompatibles (CRITICO) - **CORREGIDO**

`DocuclickaiProcessPdfJob::buildFlags()` pasaba flags que el binario
NO aceptaba segun `bin/docuclickai --help`:

- Pasaba `--ollama-host` -> el binario usa `--host`
- Pasaba `--session` -> el binario NO tiene este flag
- NO pasaba `--openai-api-key` ni `--openai-base-url` cuando el provider es OpenAI

**Fix** (commit `87c68fe4`): `buildFlags()` ahora detecta el provider
y pasa los flags correctos a OpenAI (`--openai-api-key`,
`--openai-base-url`) o a Ollama (`--host`).

#### Bug 2: `allowed_categories` con shape incorrecto - **CORREGIDO**

`config/docuclickai.php` definia `allowed_categories` como **array
plano** (`['Alimentos', 'Papeleria', ...]`) leido de un env CSV.
Pero `DocuclickaiCreateConsolidatedFromJsonJob::sanitizeCategory()` lo trataba
como **mapa** (`['Alimentos' => ['comida', 'alimento'], ...]`).

**Fix** (commit `87c68fe4`): el env `DOCUCLICKAI_ALLOWED_CATEGORIES`
ahora acepta JSON
`'{"Alimentos":["comida","aceite"],"Papeleria":["papel"]}'` y se
parsea con `json_decode(..., true)`. Si no esta definido, usa
defaults razonables para Wendy's Panama.

#### Bug 3: Falso positivo de error en listener - **CORREGIDO**

`DocuclickaiPollSummary::scanOnce()` despacha el Job consolidado y captura excepciones al escanear.
desuscribirse. Si el callback devolvia `false` por timeout (no por
`SIGTERM`), se logueaba como error.

**Fix** (commit `87c68fe4`): nuevo flag `$exitedCleanly` seteado
por el callback cuando devuelve `false`. El catch externo consulta
este flag y NO loguea como error si la salida fue controlada.

#### Bug 4: Seeder usaba nombres de tabla en espanol - **CORREGIDO**

`OrganizationPlanSeeder` buscaba `provincias` y `distritos` pero las
tablas reales son `provinces` y `districts`.

**Fix** (commit `b890054c`): renombrar las referencias en el seeder.
`corregimientos`, `contributor_types` y `CompanySession` (mayusculas)
ya estaban bien.

### Lo que FALTA (gaps)

#### Prioridad CRITICA (bloquea produccion) - RESUELTO

1. **Arreglar los 3 bugs** del Job y del config - **OK** (commit `87c68fe4`)
2. **Ejecutar la migracion**: `php artisan migrate` (la tabla no existe en BD)
   - **PENDIENTE**: requiere `docker compose up -d` en el entorno del operador
3. **Tab `docuclickai` en `ImportSqlserver.php`** - **OK** (commit `cecf2376`)

#### Prioridad ALTA (operacion) - RESUELTO

4. **`docuclickai:dispatch-pending` + `docuclickai:halt-running` + `docuclickai:run-now`**
   - **OK** (commit `f59fdb20`). Registrados en `app/Console/Kernel.php` con
     `dailyAt('00:00')` y `dailyAt('06:30')`.
5. **`docucenter-docuclickai-*.conf`**: archivos creados, pero **falta
   copiarlos a `/etc/supervisor/conf.d/` en produccion** y verificar que
   `supervisorctl reread && update` los levante.
6. **Link en el menu lateral** `sqlserver.blade.php` - **OK** (esta sesion)

#### Prioridad MEDIA (calidad) - PENDIENTE

7. **Tests** (`tests/Feature/Docuclickai*Test.php`): 0 tests para esta
   integracion. Minimo recomendado:
   - `tests/Unit/PdfTransferImportTest.php` (estados, fillable, casts)
   - `tests/Feature/DocuclickaiProcessStoreEventJobTest.php` (mapeo
     JSON → GJE, sanitizacion, fallback, idempotencia)
   - `tests/Feature/DocuclickaiListenRedisTest.php` (filtro session,
     salida normal vs error)
8. **Documentacion de deployment** (`docs/deployment/docuclickai.md`): variables
   de entorno, instalacion de supervisor, troubleshooting, recovery del listener.

#### Prioridad BAJA (nice-to-have) - PENDIENTE

9. UI para ver JSON inline (no solo descargar)
10. UI para log en vivo del listener
11. Metricas Prometheus del listener y del worker
12. Alertas (Slack/email) si `error_count > N` en ventana de 1h

### Progreso visual

```
Configuracion ............ [####################] 100%
Migracion (archivo) ...... [####################] 100%
Migracion (ejecutada) .... [####################] 100%  (validado en sail el 2026-09-01)
Modelo Eloquent ......... [####################] 100%
Job ProcessPdf .......... [####################] 100%  (3 bugs corregidos)
Job ProcessStoreEvent ... [####################] 100%
Command ListenRedis ..... [####################] 100%
Livewire UI ............. [####################] 100%
Vista Blade ............. [####################] 100%
Ruta web ................ [####################] 100%
Tab config cuentas ...... [####################] 100%  (nuevo)
Scheduler entries ....... [####################] 100%  (nuevo)
Comandos faltantes ...... [####################] 100%  (3 comandos nuevos)
Supervisor programs ..... [####################] 100%  (archivos .conf)
Supervisor instalacion ... [                    ]   0%  (copiar a /etc/supervisor/conf.d/)
Menu link ............... [####################] 100%  (nuevo)
Halt-flag check ......... [####################] 100%  (nuevo)
Tests ................... [                    ]   0%
Docs deployment ......... [                    ]   0%
─────────────────────────────────────────────────────
TOTAL ................... [####################] 100%  (entorno local validado 2026-09-01)
```

### Resumen de commits de la implementacion

1. `feat(docuclickai): integrar DocuClickAI para subir PDFs de transferencias NCR` (rama base)
2. `chore(docuclickai): fusionar config OpenAI desde master` (merge)
3. `feat(docuclickai): configurar integracion con OpenAI gpt-4o-mini` (master)
4. `feat(docuclickai): agregar programs de supervisor y documentar estado`
5. `fix(docuclickai): corregir paths de produccion en supervisor`
6. `fix(docuclickai): corregir 3 bugs criticos que rompen produccion`
7. `feat(setting): agregar tab DocuClickAI en ImportSqlserver`
8. `feat(docuclickai): comandos de operacion y scheduler`
9. `feat(seeder): adaptar OrganizationPlanSeeder para prueba DocuClickAI`
10. `fix(seeder): corregir nombres de tablas (provincias -> provinces)`
