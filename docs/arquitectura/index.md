# 🏗️ Arquitectura de DocuCenter

> Referencia técnica completa del sistema, verificada contra el código fuente.
> Documento de entrada para agentes de IA que necesitan operar, extender o
> diagnosticar DocuCenter.

---

## 🎯 Propósito de esta sección

Esta sección documenta **cómo funciona DocuCenter por dentro**: arquitectura,
modelo de datos, servicios, flujos asíncronos, endpoints, comandos y reglas de
negocio.

> **No confundir con las demás secciones del sitio:**
> - `docs/api/` → **cómo consumir** las APIs (contrato de entrada para integradores).
> - `docs/arquitectura/` (esta sección) → **cómo está construido** el sistema
>   (referencia interna para quien modifica el código).
> - `docs/troubleshooting/` → **qué hacer** cuando algo falla.
> - `docs/testing/` → **cómo verificar** un cambio.

---

## 📊 Métricas del sistema

Valores verificados por conteo directo sobre el código fuente.

| Métrica | Cantidad | Ubicación |
|---------|----------|-----------|
| Archivos PHP en `app/` | 1,034 | `app/` |
| Líneas de código PHP | ~248,700 | `app/` |
| Modelos Eloquent | 125 | `app/Models/` |
| Global Scopes | 3 | `app/Models/Scopes/` |
| Stubs SQL (esquema tenant) | 51 | `app/Models/stubs/` |
| Servicios | 75 | `app/Services/` |
| Contracts (interfaces) | 18 | `app/Contracts/` |
| Jobs asíncronos | 101 | `app/Jobs/` |
| Comandos Artisan | 171 | `app/Console/Commands/` |
| Componentes Livewire | 277 | `app/Http/Livewire/` |
| Controladores HTTP | 30 | `app/Http/Controllers/` |
| Form Requests | 62 | `app/Http/Requests/` |
| Middleware | 15 | `app/Http/Middleware/` |
| Traits transversales | 16 | `app/Traits/` |
| Utils | 14 | `app/Utils/` |
| Helpers | 12 | `app/Helpers/` |
| Reglas de validación propias | 11 | `app/Rules/` |
| Migraciones | 156 | `database/migrations/` |
| Endpoints API REST | 60 | `routes/api.php` |
| Rutas web (panel admin) | ~150 | `routes/web.php` |
| Colas de trabajo | 34 | `docker/supervisor/` |
| Archivos de prueba | ~140 | `tests/` |

---

## 🧭 Mapa de navegación

### 1. Fundamentos

| # | Documento | Contenido |
|---|-----------|-----------|
| 00 | [Índice general](00-indice-general.md) | Métricas, convenciones del proyecto, glosario |
| 01 | [Arquitectura general](01-arquitectura-general.md) | Stack, multi-tenancy, conexiones, colas, despliegue |
| 02 | [Modelo de datos](02-modelos-datos.md) | Los 125 modelos por dominio, tablas, scopes |
| 03 | [Servicios e integraciones](03-servicios-integraciones.md) | Los 75 servicios, contratos, facades |

### 2. Capas operativas

| # | Documento | Contenido |
|---|-----------|-----------|
| 04 | [Jobs y colas](04-jobs-colas.md) | Los 101 jobs, colas, estados, reintentos |
| 05 | [Comandos de consola](05-comandos-consola.md) | Los 171 comandos Artisan por categoría |
| 06 | [Controladores y rutas](06-controllers-rutas.md) | Los 30 controladores, rutas web y API |
| 07 | [Livewire y panel admin](07-livewire-panel-admin.md) | Los 277 componentes del panel |
| 08 | [Migraciones y base de datos](08-migraciones-bd.md) | 156 migraciones, esquema, tenancy |
| 09 | [Traits, utils y helpers](09-traits-utils-helpers.md) | 16 traits, 14 utils, 12 helpers |

### 3. Lógica de negocio

| # | Documento | Contenido |
|---|-----------|-----------|
| 10 | [Flujos de facturación electrónica](10-flujos-facturacion-electronica.md) | Emisión PA/DOM por PAC, importación, errores |
| 11 | [Dominio de negocio y entidades](11-dominio-negocio.md) | FE, compras, ventas, contabilidad, RRHH, invariantes |
| 12 | [Catálogo de integraciones](12-catalogo-integraciones.md) | Las 25+ integraciones externas |
| 13 | [Reglas de negocio y validaciones](13-reglas-negocio-validaciones.md) | ITBMS, RUC, cuadre de totales, DGI |
| 14 | [Referencia API completa](14-referencia-api.md) | Los 75 endpoints con contrato |

### 4. Cobertura transversal

| # | Documento | Contenido |
|---|-----------|-----------|
| 15 | [Módulos funcionales](15-modulos-funcionales.md) | Los 25 módulos del panel y del negocio |
| 16 | [Arquitectura de testing](16-testing.md) | Los 137 tests, 40 fixtures, cobertura y huecos |
| 17 | [Configuración y providers](17-configuracion-providers.md) | 31 configs, 7 providers, 33 CRUD, exports |
| 18 | [Despliegue y producción](18-despliegue-produccion.md) | nginx + PHP-FPM, cron, workers, checklist |
| 19 | [Integración QuickBooks](19-integracion-quickbooks.md) | Los dos flujos de sync, estados, deduplicación |

---

## 🧩 El sistema en 60 segundos

DocuCenter es un **sistema de facturación electrónica multi-país y multi-tenant**
(Laravel 9) para Panamá (principal) y República Dominicana, con integraciones a
ERP, POS, e-commerce y contabilidad.

### Arquitectura de dos bases de datos

```
┌─────────────────────────────────────────────┐
│  BD PRINCIPAL (mysql)                       │
│  organizations · users · pac_connections    │
│  webhooks · transactions · dom_series       │
│  catálogos fiscales (provinces, districts)  │
└──────────────┬──────────────────────────────┘
               │ DB::connection()->useDatabase($org->database)
               ▼
┌─────────────────────────────────────────────┐
│  BD TENANT (una por organización)            │
│  fe_header · fe_detail · fe_payment         │
│  Customers_Exp/Imp · Vendors_Exp/Imp        │
│  Sales_Header_Imp · Purchase_Header_Imp     │
│  GJE_Header_Imp · Chart_Exp                 │
└─────────────────────────────────────────────┘
```

> 🔑 **Regla de oro:** los datos de negocio viven en la BD del tenant. La BD
> principal solo guarda configuración, identidades y catálogos. Cambiar de
> conexión es **explícito** y siempre se hace con `CustomConnection`.

### El pipeline de emisión

```
API / Panel
   → Validación (FormRequest + ~120 reglas DGI)
   → Transacción registrada (tabla `transactions`)
   → Job a la cola `sales` (respuesta inmediata al cliente)
   → XML firmado (RSA-SHA256) → SOAP/REST al PAC
   → CUFE + QR persistidos en `fe_header`
   → Webhook saliente notificado
```

---

## 🔑 Reglas para agentes

Si vas a modificar DocuCenter, estas son las restricciones que no se negocian:

| Regla | Por qué |
|-------|---------|
| **Nunca** escribas en la BD principal lo que es del tenant | El aislamiento por org se rompe |
| **Siempre** envuelve cambios de conexión en `try/finally` con `setDefaultConnection()` | Una fuga de conexión filtra datos de otra organización |
| **Nunca** edites un componente Livewire sin revisar su `->layout()` | Rompe el layout del panel |
| **Los mensajes de error al usuario final van en español** | La documentación y la UI son en español |
| **Nada de emojis en código, logs ni mensajes de commit** | Convención estricta del proyecto |
| **Los commits sonConventional Commits en español** | `tipo: descripción` (sin emojis) |
| **Al tocar `FeHeader` verifica los 60+ campos** | La tabla tiene sincronización con QuickBooks y 24 campos más |
| **Al agregar un endpoint, respeta `check.activate.organization`** | Sin ese middleware la petición no conmuta al tenant correcto |

---

## 📚 Documentos relacionados

- [Índice general de la documentación](../index.md)
- [APIs](../api/index.md) — contrato para integradores
- [Integraciones](../integrations/README.md)
- [Troubleshooting](../troubleshooting/index.md)
