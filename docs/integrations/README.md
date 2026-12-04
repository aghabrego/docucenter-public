# 🔗 Integraciones Disponibles

Documentación de todas las integraciones con sistemas externos disponibles en DocuCenter.

## 📋 Integraciones Activas

### 🏆 [Zoho Self Client](./zoho-self-client.md)
**Estado**: ✅ Implementada y funcional
- Integración completa con Zoho Books API
- Autorización directa con código (sin OAuth tradicional)
- Re-autorización sencilla para renovar tokens
- Testing automatizado completo

### 🏪 Lightspeed POS
**Estado**: ✅ Implementada
- Integración con sistema POS Lightspeed
- Sincronización de productos y ventas
- Soporte para múltiples ubicaciones

### 💰 QuickBooks
**Estado**: ✅ Implementada  
- Sincronización bidireccional
- Importación de órdenes y clientes
- Manejo de pagos y facturas
- 📖 [Arquitectura de la integración](../arquitectura/19-integracion-quickbooks.md) — los dos flujos de sincronización, estados y deduplicación

### 🛒 Shopify
**Estado**: ✅ Implementada
- Importación automática de órdenes
- Sincronización de productos
- Webhooks para actualizaciones en tiempo real

### 📚 Zoho Books
**Estado**: ✅ Implementada
- Sincronización de clientes, productos, facturas y plan de cuentas
- Envío de asientos de diario (GJE)
- Resolución de cuentas contables

**Documentación detallada:**

| Documento | Contenido |
|-----------|-----------|
| [Plan de asientos de diario](zoho/plan-zoho-journal-entries.md) | Plan de implementación v3 completo del envío de asientos a Zoho Books (3.508 líneas) |
| [Módulo Zoho Books](zoho/modulo-zoho-books.md) | Guía técnica del flujo de resolución de cuentas, payload y columnas de estado |
| [Envío de GJE por OAuth](zoho/envio-gje-zoho-books-oauth.md) | Análisis del envío de asientos con OAuth |
| [Auditoría de acciones Zoho](zoho/auditoria-acciones-zoho.md) | Auditoría de las acciones ejecutadas contra Zoho |
| [Referencia de custom fields](zoho/zoho-custom-fields-reference.md) | Estándar global de campos personalizados |
| [Zoho Self Client](zoho-self-client.md) | Cliente Zoho con código directo |

### 📊 Xero
**Estado**: ✅ Implementada
- OAuth 2.0 con renovación automática
- Contactos, facturas y notas de crédito
- Webhooks entrantes con HMAC-SHA256

**Documentación detallada:** [Integración con Xero](xero/integracion-xero.md) (695 líneas)

### 🏨 Cloudbeds
**Estado**: ✅ Implementada
- OAuth 2.0 con renovación cada 2 horas
- Baja y subida de facturas fiscales
- Clasificación de líneas y cuentas contables

**Documentación detallada:**

| Documento | Contenido |
|-----------|-----------|
| [Integración Cloudbeds](cloudbeds/integracion-cloudbeds.md) | Integración completa: OAuth, catálogos, clasificación |
| [Bajada de facturas](cloudbeds/cloudbeds-bajada-facturas.md) | Diseño de la importación de facturas fiscales a `Sales_Header_Imp` |

### 🤖 DocuClickAI
**Estado**: ✅ Implementada
- OCR de notas de crédito en PDF
- Cola y workers dedicados
- Consolidación de resultados

**Documentación detallada:** [Integración DocuClickAI](docuclickai/docuclickai-integration.md) (795 líneas)

### 🏷️ Clasificación de documentos (Apconecta)
**Estado**: ✅ Implementada
- Clasificación asíncrona por `job_id` UUID
- Webhook entrante

**Documentación detallada:** [Clasificador Apconecta](document-classifier-apconecta.md)

## 📊 Estadísticas de Integraciones

| Integración | Estado | Tipo | Complejidad | Mantenimiento |
|-------------|--------|------|-------------|---------------|
| **Zoho Self Client** | ✅ Activa | API REST | Baja | Mínimo |
| **Lightspeed** | ✅ Activa | API REST | Media | Regular |
| **QuickBooks** | ✅ Activa | OAuth + API | Alta | Regular |
| **Shopify** | ✅ Activa | Webhooks + API | Media | Mínimo |

## 🎯 Próximas Integraciones

### En Desarrollo
- **WooCommerce** - Integración con tiendas WordPress
- **Square** - Sistema POS y pagos
- **Sage 50** - ERP empresarial

### Planificadas
- **Magento** - E-commerce enterprise
- **Stripe** - Procesamiento de pagos
- **PayPal** - Gateway de pagos

## 📚 Guías de Desarrollo

### Para Desarrolladores
1. **[Zoho Self Client](./zoho-self-client.md)** - Ejemplo completo de implementación
2. Revisar patrones de autenticación existentes
3. Seguir convenciones de testing establecidas

### Para Administradores
1. Configurar credenciales en variables de entorno
2. Verificar conectividad y permisos
3. Monitorear logs de integración

## 🔧 Herramientas de Testing

Cada integración incluye:
- ✅ Scripts de testing automatizado
- ✅ Comandos Artisan personalizados  
- ✅ Documentación de troubleshooting
- ✅ Ejemplos de configuración

---

**¿Necesitas una nueva integración?** Revisa la documentación de Zoho Self Client como referencia para implementaciones similares.
