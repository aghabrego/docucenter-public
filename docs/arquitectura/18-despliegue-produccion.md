# 18 - Despliegue y Producción

> Cómo se despliega DocuCenter: la topología de producción (nginx + PHP-FPM
> **sin Docker**), el cron, los workers, y los scripts de operación.

---

## 📑 Índice

1. [Dos topologías](#1-dos-topologias)
2. [Producción: nginx + PHP-FPM](#2-produccion-nginx-php-fpm)
3. [El aislamiento entre sitios](#3-el-aislamiento-entre-sitios)
4. [El cron del scheduler](#4-el-cron-del-scheduler)
5. [Los workers](#5-los-workers)
6. [Los scripts de operación](#6-los-scripts-de-operacion)
7. [Diagnóstico](#7-diagnostico)
8. [Checklist de despliegue](#8-checklist-de-despliegue)

---

## 1. Dos topologías

| | Desarrollo | Producción |
|---|-----------|-------------|
| **Runtime** | Docker (Sail) | **nginx + PHP-FPM, sin Docker** |
| **Config** | `docker-compose.yml` | `deploy/nginx/` + `/etc/nginx/` |
| **Script** | `docker compose up -d` | `scripts/install-nginx-production.sh` |
| **Procesos** | Contenedor único con supervisord | nginx + php-fpm + supervisor + cron |

> 🔑 **`docker-compose.yml` es SOLO para desarrollo.** En producción el
> sistema corre con nginx y PHP-FPM nativos.

### 1.1 El servidor de producción

`debian-s-1vcpu-2gb-amd-nyc1-01` — **un solo nginx sirve 5 sitios**:

| Sitio | Ruta | Backend |
|-------|------|---------|
| `apconpanama.me` | `/home/desarrollo/code/docucenter/public` | `php8.3-fpm.sock` |
| `postfixadmin.apconpanama.me` | `/var/www/html/postfixadmin/postfixadmin/public` | `php8.3-fpm.sock` |
| `apconecta.com` | `/home/desarrollo/code/apconecta/public` | `php8.3-fpm.sock` |
| `model.apconecta.com` | proxy a `127.0.0.1:5000` | — |
| `home.apconpanama.me` | `/home/desarrollo/code/home` | `php8.2-fpm.sock` |

**Datos críticos del `nginx.conf`:**

```nginx
user  nginx;              # NO es www-data
worker_processes  auto;
worker_connections  1024;
```

---

## 2. Producción: nginx + PHP-FPM

### 2.1 La estructura de archivos

| Archivo | Ubicación en el servidor | Propósito |
|---------|--------------------------|-----------|
| `nginx.conf` | `/etc/nginx/nginx.conf` | **NO tocar**: compartido por los 5 sitios |
| vhost | `/etc/nginx/sites-available/docucenter.conf` | Configuración de DocuCenter |
| snippets | `/etc/nginx/snippets/docucenter-*.conf` | Bloques reutilizables |
| hardening | `/etc/nginx/conf.d/docucenter-hardening.conf` | Solo lo que exige contexto `http` |
| página de error | `/etc/nginx/html/nginx-error.html` | Error 502/503/504 |

> ⚠️ **Nunca se sobrescribe `/etc/nginx/nginx.conf`.** El endurecimiento global
> se aplica vía `conf.d/`, que ya está incluido en el `http { }` del servidor.

### 2.2 Los snippets

En `deploy/nginx/snippets/`:

| Snippet | Qué hace |
|---------|----------|
| `docucenter-security-headers.conf` | Cabeceras de seguridad |
| `docucenter-static-assets.conf` | Serve de assets estáticos |
| `docucenter-storage.conf` | Serve de archivos subidos |
| `docucenter-laravel-frontend.conf` | Front controller de Laravel |

### 2.3 El instalador

```bash
sudo bash scripts/install-nginx-production.sh
```

**Variables de entorno (opcionales):**

| Variable | Default |
|----------|---------|
| `DOMAIN` | `apconpanama.me` |
| `PROJECT_DIR` | `/home/desarrollo/code/docucenter` |
| `FPM_SOCKET` | `/run/php/php8.3-fpm.sock` |
| `FPM_VERSION` | `8.3` |
| `NGINX_USER` | `nginx` |
| `CERT_NAME` | `${DOMAIN}-0001` |
| `RUN_USER` | `www-data` |

> 🔑 **El script mueve los vhosts a `sites-disabled/`** porque `sites-enabled/*`
> **no filtra por extensión**: un archivo `.bak` ahí sigue siendo cargado por
> nginx.

---

## 3. El aislamiento entre sitios

Este es el punto más delicado del despliegue: **una directiva mal puesta
afecta a los 5 sitios**.

### 3.1 Qué debe vivir en `conf.d/` (contexto `http`)

| Directiva | Contexto | Motivo |
|-----------|----------|--------|
| `limit_req_zone` | `http` (obligatorio) | Las zonas de rate limiting |
| `limit_conn_zone` | `http` (obligatorio) | Límite de conexiones |
| `log_format docucenter` | `http` (obligatorio) | Formato de log propio |
| `map $http_upgrade` | `http` (obligatorio) | Soporte WebSocket |

### 3.2 Qué debe vivir en el vhost

| Directiva | Efecto en los otros 4 sitios |
|-----------|------------------------------|
| `server_tokens off` | Ninguno (siguen mostrando `nginx/1.30.5`) |
| `resolver` | Ninguno (usan IP o socket fijo) |
| `limit_req_status 429` | Ninguno |
| Cabeceras de seguridad | Ninguno |
| `client_max_body_size` | Ninguno |
| Timeouts FastCGI | Ninguno |

> 🔑 **Las zonas se prefijan con `docucenter_`** para no colisionar con la
> zona `api_limit` que ya usa el vhost de `model.apconecta.com`.

### 3.3 La verificación

El procedimiento de despliegue incluye replicar el `nginx.conf` real con los
**5 vhosts** y comparar las respuestas antes y después:

| Sitio | Baseline | Con los cambios | Resultado |
|-------|----------|-----------------|-----------|
| `postfixadmin.apconpanama.me` | 404 / 301 | 404 / 301 | Sin cambios |
| `apconecta.com` | 502 / 301 | 502 / 301 | Sin cambios |
| `model.apconecta.com` | 502 / 301 | 200 / 301 | Sin cambios (el 502 era el mock) |
| `home.apconpanama.me` | 404 / 301 | 404 / 301 | Sin cambios |
| `apconpanama.me` | 502 / 301 | 404 / 301 | **Corregido** |

Y se verifica la cabecera `Server:`:

```
DocuCenter:                   Server: nginx          (versión oculta)
postfixadmin.apconpanama.me:  Server: nginx/1.30.5   (sin cambios)
apconecta.com:                Server: nginx/1.30.5   (sin cambios)
```

---

## 4. El cron del scheduler

```bash
* * * * * www-data cd $PROJECT_DIR && php artisan schedule:run >> /dev/null 2>&1
```

Se instala con:

```bash
sudo bash scripts/setup-production-cron.sh
```

> 🔑 **El cron corre como `www-data`, no como `root` ni como `desarrollo`.**
> El motivo es concreto: el rotador diario de Monolog escribe en
> `storage/logs`, y si corre como otro usuario, los permisos se rompen y el
> logging de la aplicación deja de funcionar.

### 4.1 Las tareas programadas

~35 tareas definidas en `app/Console/Kernel.php`. Ver la tabla completa en
[01 - Arquitectura general](01-arquitectura-general.md#65-cron-del-scheduler).

**Las críticas para la operación:**

| Tarea | Frecuencia | Por qué importa |
|-------|-----------|-----------------|
| `word:update-intuit-orders` | 02:00 | Sincroniza con QuickBooks |
| `word:update-invu-pos-module` | Cada 30 min | 21 jobs de sincronización |
| `word:update-lightspeed-module` | Cada 5 h | Ventas del POS |
| `cloudbeds:download-invoices` | 03:30 | Baja las facturas del hotel |
| `cloudbeds:upload-sales-zoho` | 04:30 | Las sube a Zoho |
| `fe:verify-or-issue-faith-from-issuance` | Cada 5 min | Verifica las FE emitidas |
| `digifact:refresh-token` | 07:00 | Renueva el token del PAC |

---

## 5. Los workers

### 5.1 En Docker (desarrollo)

`docker/supervisor/laravel-worker.conf` — **28 colas × 2 procesos = 56 workers**.

| Prioridad | Colas |
|-----------|-------|
| 100 (alta) | `sales`, `fe_verification`, `pac_processing`, `high` |
| 150 (media) | `intuit`, `zoho`, `sql_server`, `panama`, `cloudbeds`, `lightspeed`, `booqable` |
| 200 (baja) | `maintenance`, `reports`, `tokens`, `emails_backup`, `email_extraction` |

**Colas aisladas** (workers propios): `webhooks` (4), `notifications`,
`email_extraction`, `docuclickai` (2 + 2 poll).

### 5.2 El throughput

> **400–500 jobs por hora.** Si el backlog crece, el problema no es la
> velocidad del job sino el **número de workers** o un job atascado.

### 5.3 El monitor

`/admin/system/job_monitor` — el panel Livewire para ver jobs en cola,
fallidos y en progreso.

---

## 6. Los scripts de operación

13 archivos en `scripts/`.

| Script | Propósito |
|--------|-----------|
| `install-nginx-production.sh` | Instala nginx + PHP-FPM para producción |
| `diagnose-nginx-502.sh` | Diagnóstico de 502 por capas |
| `setup-production-cron.sh` | Crea `/etc/cron.d/docucenter` |
| `setup-testing-db.sh` | Prepara la BD de pruebas |
| `setup-testing-multitenant-tables.sh` | Crea las tablas multi-tenant de pruebas |
| `find_missing_db_orgs.php` | Detecta organizaciones sin BD |
| `find_test_org.php`, `inspect_org_195.php` | Utilidades de inspección |
| `diagnose_tenders_migration.php` | Diagnóstico de la migración de tenders |
| `test_ensure_customer.php`, `test_qb_duplicate_fix.php`, `test_tenders_json_import.php` | Pruebas puntuales |
| `analysis/` | Análisis varios |
| `README.md` | Documentación de los scripts |

### 6.1 Los comandos de artisan en producción

```bash
# En el servidor (producción = sin Docker)
cd /home/desarrollo/code/docucenter
php artisan <comando>

# Si necesitas correrlo como www-data (mismo usuario que el cron)
sudo -u www-data php artisan <comando>
```

---

## 7. Diagnóstico

### 7.1 El 502

```bash
sudo bash scripts/diagnose-nginx-502.sh
```

El script diagnostica **por capas**:

| Capa | Qué verifica |
|------|--------------|
| Servicios | ¿Está nginx activo? ¿PHP-FPM? ¿Redis? ¿MariaDB? |
| Socket FPM | ¿Existe el socket? ¿Coincide con el del vhost? |
| Pool `www` | ¿El usuario del pool tiene permisos sobre el proyecto? |
| Vhosts duplicados | ¿Hay dos vhosts para el mismo dominio? |
| FastCGI | ¿Los parámetros están bien? |
| Redis / MariaDB | ¿Las dependencias responden? |
| Logs | ¿Qué dicen `error.log` y `laravel.log`? |

### 7.2 Los logs

| Log | Ubicación |
|-----|-----------|
| Laravel | `storage/logs/laravel.log` |
| nginx (acceso) | `/var/log/nginx/access.log` |
| nginx (error) | `/var/log/nginx/error.log` |
| PHP-FPM | `/var/log/php8.3-fpm.log` |
| Supervisor | `/var/log/supervisor/supervisord.log` |

---

## 8. Checklist de despliegue

> 📖 Los commits se hacen **en local** y se despliegan ya verificados. Nunca
> se ajusta en producción.

| # | Paso | Verificación |
|---|------|--------------|
| 1 | `git pull` en el servidor | — |
| 2 | `composer install --no-dev --optimize-autoloader` | — |
| 3 | `php artisan migrate --force` | Solo migra la BD principal |
| 4 | Comandos de migración de tenant (si aplica) | Con `--organization_id` primero |
| 5 | `php artisan config:cache` y `route:cache` | ⚠️ **Recordar `config:clear` si se toca `.env`** |
| 6 | `php artisan queue:restart` | Reinicia los workers |
| 7 | Reiniciar php-fpm | `sudo systemctl restart php8.3-fpm` |
| 8 | `nginx -t` | **Antes** de recargar |
| 9 | `sudo systemctl reload nginx` | — |
| 10 | Verificar la salud del panel | Cargar la URL y revisar `laravel.log` |

### 8.1 Las trampas del despliegue

| Trampa | Consecuencia | Solución |
|--------|--------------|----------|
| `config:cache` con un `.env` viejo | Cambios de configuración ignorados | `php artisan config:clear` |
| Olvidar `queue:restart` | Los workers siguen con el código viejo | `php artisan queue:restart` |
| `php artisan migrate` en producción | Afecta **solo** la BD principal | Las tablas del tenant necesitan comandos propios |
| `nginx -t` sin ejecutar | Un reinicio deja nginx caído | Siempre `nginx -t` primero |
| Editar `nginx.conf` | Rompe los 5 sitios | Usa `conf.d/` y el vhost |
| Permisos de `storage/logs` | El logging deja de funcionar | Todo como `www-data` |

---

> Anterior: [17 - Configuración y providers](17-configuracion-providers.md) ·
> Siguiente: [19 - Integración QuickBooks](19-integracion-quickbooks.md)
