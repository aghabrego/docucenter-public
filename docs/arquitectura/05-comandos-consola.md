# 05 - Comandos de Consola

> Los **171 comandos Artisan** de `app/Console/Commands/`, agrupados por
> categoría, con su firma completa y su propósito.

---

## 📑 Índice

1. [Cómo se registran y ejecutan](#1-como-se-registran-y-ejecutan)
2. [Resumen por categoría](#2-resumen-por-categoria)
3. [Catálogo completo](#3-catalogo-completo)
4. [Comandos más usados](#4-comandos-mas-usados)

---

## 1. Cómo se registran y ejecutan

Los comandos viven en `app/Console/Commands/` y se registran automáticamente
por el **autodescubrimiento** de Laravel: cualquier clase que extienda
`Command` dentro de ese directorio queda disponible.

### 1.1 Los 16 grupos

La carpeta `app/Console/Commands/` tiene 16 subdirectorios. Cada uno agrupa los
comandos de un dominio:

| Grupo | Propósito |
|-------|-----------|
| `Analysis` | Diagnóstico, OCR, Document AI, trazas |
| `Cloudbeds` | Sincronización con Cloudbeds |
| `Configuration` | Migraciones de esquema y configuración por organización |
| `Core` | Comandos centrales del sistema |
| `Digifact` | Token y operaciones del PAC Digifact |
| `Docuclickai` | Pipeline OCR de notas de crédito |
| `Integrations` | Google Drive, emails, backends externos |
| `Invupos` | Módulo InvuPOS |
| `Maintenance` | Limpieza, backfills y reparación de datos |
| `POS` | Comandos de los distintos POS |
| `PlusMovil` | Facturación móvil |
| `Sage50` | ERP local |
| `Test` | Pruebas y fixtures |
| `Testing` | Utilidades de testing |
| `Xero` | Contabilidad Xero |
| `Zoho` | Contabilidad Zoho |

### 1.2 Ejecución

```bash
# Dentro del contenedor de desarrollo
docker exec -it docucenter_laravel.test php artisan <comando>

# Listar todos los comandos disponibles
php artisan list

# Ver la ayuda de un comando
php artisan help <comando>

# Modo simulación (cuando el comando lo soporta)
php artisan <comando> --dry-run
```

> 🔑 **Regla:** los comandos destructivos (`db:alter-column-type`,
> `db:add-column-to-organizations-table`, los backfills de `Maintenance`)
> **no llevan `--force` por defecto**. Pide confirmación interactiva salvo que
> se pase el flag. En producción, ejecuta primero contra **una** organización
> para validar.

---

## 2. Resumen por categoría
| Grupo | Comandos |
|---|---|
| `Analysis` | 15 |\n| `Cloudbeds` | 3 |\n| `Configuration` | 15 |\n| `Core` | 18 |\n| `Digifact` | 5 |\n| `Docuclickai` | 4 |\n| `Integrations` | 18 |\n| `Invupos` | 1 |\n| `Maintenance` | 19 |\n| `POS` | 33 |\n| `PlusMovil` | 5 |\n| `Sage50` | 7 |\n| `Test` | 13 |\n| `Testing` | 5 |\n| `Xero` | 4 |\n| `Zoho` | 6 |\n
---

## 3. Catálogo completo
### Analysis (15 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `AddAnnotationsToImportedDocuments` | `documentai:add-annotations {operation_name}` | Agregar anotaciones a documentos ya importados usando la metadata de la operación | `app/Console/Commands/Analysis/AddAnnotationsToImportedDocuments.php` |
| `CheckDocumentAIImportStatus` | `documentai:check-import-status {operation?}` | Verificar estado de operación de import a Document AI Workbench | `app/Console/Commands/Analysis/CheckDocumentAIImportStatus.php` |
| `CheckPurchaseDetails` | `check:purchase-details {--bill_number=} {--transaction_id=} {--org_id=}` | Verificar detalles de compras creados por Zoho en la base de datos correcta | `app/Console/Commands/Analysis/CheckPurchaseDetails.php` |
| `DebugOCRProcess` | `documentai:debug-ocr {--document=1 : ID del documento a depurar}` | Depura el proceso de OCR en detalle | `app/Console/Commands/Analysis/DebugOCRProcess.php` |
| `DeleteWorkbenchDocuments` | `documentai:delete-workbench-docs {--all : Eliminar todos los documentos}` | Eliminar documentos del dataset de Workbench | `app/Console/Commands/Analysis/DeleteWorkbenchDocuments.php` |
| `DiagnoseEmailAttachmentsCommand` | `emails:diagnose-attachments {organization_id : ID de la organización} {--limit=5 : Número de emails a revisar}` | Diagnosticar qué adjuntos tienen los emails en el servidor | `app/Console/Commands/Analysis/DiagnoseEmailAttachmentsCommand.php` |
| `FindPurchaseTables` | `find:purchase-tables {--org_id=}` | Encontrar qué base de datos tiene las tablas Purchase_Header_Imp y Purchase_Detail_Imp | `app/Console/Commands/Analysis/FindPurchaseTables.php` |
| `GenerateDocumentAIJSONFiles` | `docai:generate-json-files {--limit=20}` | Genera archivos JSON con OCR y anotaciones para importar a Document AI Workbench | `app/Console/Commands/Analysis/GenerateDocumentAIJSONFiles.php` |
| `GenerateTrainingDataWithOCR` | `documentai:generate-training-with-ocr {--timestamp= : Timestamp del directorio de PDFs (ej: 20251126005110)} {--limit=20 : Número máximo de documentos a procesar}` | Genera dataset de training con textAnchor real usando OCR | `app/Console/Commands/Analysis/GenerateTrainingDataWithOCR.php` |
| `ImportAnnotationsToPanel` | `documentai:import-annotations-to-panel` | Importa PDFs con annotations a la base de datos del panel de training | `app/Console/Commands/Analysis/ImportAnnotationsToPanel.php` |
| `PanamaDailyEntryCommand` | `word:panama-daily-entry {--organization_id=} {--pause_at_every_step=2} {--start_date=} {--end_date=}` | Busca los sientos de diario. | `app/Console/Commands/Analysis/PanamaDailyEntryCommand.php` |
| `PreFillAnnotationsWithOCR` | `documentai:prefill-annotations {--timestamp=20251126005110 : Timestamp del directorio de PDFs} {--limit=20 : Número máximo de documentos}` | Pre-llena annotations usando OCR + Invoice Parser de Google | `app/Console/Commands/Analysis/PreFillAnnotationsWithOCR.php` |
| `TraceInvoiceNumberFlow` | `trace:invoice-number-flow {--org-id=22 : ID de la organización} {--user-id=1 : ID del usuario}` | Trazar el flujo completo del InvoiceNumber desde request hasta BD | `app/Console/Commands/Analysis/TraceInvoiceNumberFlow.php` |
| `ValidatePanamaDailyEntryCommand` | `word:validate-panama-daily-entry {--organization_id= : ID de la organización} {--start_date="2026-05-28" : Fecha inicio (YYYY-MM-DD)} {--end_date="2026-05-28" : Fecha fin (YYYY-MM-DD)}` | Validar coincidencia entre asientos del sistema y API Panama Daily Entry | `app/Console/Commands/Analysis/ValidatePanamaDailyEntryCommand.php` |
| `VerifyDocumentAISetupCommand` | `documentai:verify` | Verificar configuracion de Google Document AI | `app/Console/Commands/Analysis/VerifyDocumentAISetupCommand.php` |

### Cloudbeds (3 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `CloudbedsAuthCommand` | `cloudbeds:auth {--list : Lista todas las Connections de Cloudbeds} {--authorize= : organization_id para generar URL de autorizacion} {--refresh= : connection_id para refrescar el access_token} {--refresh-all : refresca los tokens de todas las Connections} {--show= : connection_id para mostrar estado detallado} {--revoke= : connection_id para limpiar tokens}` | Gestiona la conexion OAuth con Cloudbeds desde linea de comandos | `app/Console/Commands/Cloudbeds/CloudbedsAuthCommand.php` |
| `DownloadInvoices` | `cloudbeds:download-invoices {--connection_id= : Procesar solo una Connection especifica} {--organization_id= : Filtrar por organizacion (todas sus conexiones cloudbeds)} {--days=1 : Dias hacia atras a importar (default 1). Use 0 para hoy} {--kinds=INVOICE,CREDIT_NOTE : Kinds a importar separados por coma}` | Importar facturas fiscales de Cloudbeds (Fiscal Documents API) a Sales_Header_Imp (Einvoice) | `app/Console/Commands/Cloudbeds/DownloadInvoices.php` |
| `UploadSalesZohoCommand` | `cloudbeds:upload-sales-zoho {--execution_date= : Fecha base (Y-m-d). Si se omite, se envian todas las pendientes.} {--organization_id= : Limitar a una organizacion} {--connection_id= : Limitar a una conexion de CloudBeds} {--invoice_number= : Procesar solo esta factura (ej. CB-4802)} {--mode= : Modo de granularidad de cuentas (0, 1 o 2)} {--account= : Cuenta de ingreso global (modo 0)}` | Enviar a Zoho Books las facturas importadas desde CloudBeds | `app/Console/Commands/Cloudbeds/UploadSalesZohoCommand.php` |

### Configuration (15 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `AddColumnToOrganizationsTableCommand` | `db:add-column-to-organizations-table {table} {column} {type} {--unsigned=0} {--length=} {--nullable=1} {--default=} {--autoIncrement=0} {--total=} {--places=} {--precision=} {--index=0}` | Comando utilizado para agregar una columna a la tabla de organizaciones. | `app/Console/Commands/Configuration/AddColumnToOrganizationsTableCommand.php` |
| `AddIndexToOrganizationsTableCommand` | `db:add-index-to-organizations-table {table : Tabla a indexar} {column : Columna a indexar} {--index= : Nombre del indice. Por defecto se arma con la tabla y la columna} {--organization_id= : Limitar a una organizacion}` | Agrega un indice a una columna existente en la tabla de las organizaciones. | `app/Console/Commands/Configuration/AddIndexToOrganizationsTableCommand.php` |
| `AddNewSourceColumnsCommand` | `db:sync-source-columns {--consolidation : Solo agregar a todas las DBs de consolidación} {--organizations : Solo agregar a DBs organizacionales}` | Sincronizar org_source_id y todas las columnas source_*_id con UNIQUE constraints para consolidación (autodescubierto desde stubs) - Procesa TODAS las compañías con consolidación habilitada | `app/Console/Commands/Configuration/AddNewSourceColumnsCommand.php` |
| `AlterColumnIncrementCommand` | `db:alter-increment {table} {column}` | Comando utilizado para alterar una columna a auto-incremento. | `app/Console/Commands/Configuration/AlterColumnIncrementCommand.php` |
| `AlterColumnTypeCommand` | `db:alter-column-type {table : Nombre de la tabla} {column : Nombre de la columna} {type : Tipo de dato destino (BIGINT, INT, VARCHAR, TEXT, DECIMAL, DATETIME, DATE, BIT, BOOLEAN)} {--length= : Largo para VARCHAR} {--total= : Total de digitos para DECIMAL} {--places= : Decimales para DECIMAL} {--nullable=1 : 1 permite NULL, 0 NOT NULL} {--default= : Valor por defecto (opcional)}` | Modifica el tipo de dato de una columna en todas las bases de datos de las organizaciones. | `app/Console/Commands/Configuration/AlterColumnTypeCommand.php` |
| `AlterFeHeaderDnroDfCommand` | `fe-header:expand-dnrodf {--organization-id= : ID específico de organización a procesar} {--dry-run : Mostrar qué se procesaría sin ejecutar}` | Amplía la columna dNroDF en fe_header de varchar(10) a varchar(29) en todas las bases de datos de organizaciones (necesario para XMLs Guatemala con Serie-Numero) | `app/Console/Commands/Configuration/AlterFeHeaderDnroDfCommand.php` |
| `CreateTableFromStubCommand` | `db:create-table-from-stub {stub : Nombre del archivo stub (ej: Customers_Imp)} {--organization_id= : ID específico de organización (opcional)} {--database= : Nombre específico de base de datos (opcional)} {--force : Forzar creación aunque la tabla ya exista}` | Crear tabla desde archivo stub en bases de datos de organizaciones | `app/Console/Commands/Configuration/CreateTableFromStubCommand.php` |
| `ExpandDCantCodIntField` | `db:expand-dcantcodint {--dry-run : Mostrar qué se haría sin ejecutar cambios} {--org= : ID de organización específica para procesar}` | Expandir campo dCantCodInt de DECIMAL(11,6) a DECIMAL(18,6) en fe_detail de todas las organizaciones | `app/Console/Commands/Configuration/ExpandDCantCodIntField.php` |
| `ExpandInvoiceNoteField` | `db:expand-invoice-note {--dry-run : Mostrar qué se haría sin ejecutar cambios} {--org= : ID de organización específica para procesar}` | Agregar columna InvoiceNoteJson MEDIUMTEXT en todas las organizaciones | `app/Console/Commands/Configuration/ExpandInvoiceNoteField.php` |
| `ExpandSalesDetailDescriptionField` | `db:expand-sales-detail-description {--dry-run : Mostrar qué se haría sin ejecutar cambios} {--org= : ID de organización específica para procesar}` | Expandir campo Description de VARCHAR(160) a VARCHAR(500) en tabla Sales_Detail_Imp en todas las organizaciones | `app/Console/Commands/Configuration/ExpandSalesDetailDescriptionField.php` |
| `RemoveColumnToOrganizationsTableCommand` | `db:remove-columns {table?} {columns?*}` | Elimina columnas específicas de una tabla en todas las bases de datos disponibles. | `app/Console/Commands/Configuration/RemoveColumnToOrganizationsTableCommand.php` |
| `RemoveColumnsGjeHeaderImp` | `db:remove-columns-gje-header-imp` | Elimina las columnas CS_ID, CS_MOD, CS_ALTERNO y CD_ALTERNO_STRING de la tabla GJE_Header_Imp | `app/Console/Commands/Configuration/RemoveColumnsGjeHeaderImp.php` |
| `RenameColumnInOrganizationsTableCommand` | `db:rename-column-in-organizations-table {table} {oldColumn} {newColumn} {--type=VARCHAR(12) DEFAULT NULL : Tipo de columna para el ALTER TABLE}` | Renombra una columna en una tabla en todas las bases de datos de organizaciones | `app/Console/Commands/Configuration/RenameColumnInOrganizationsTableCommand.php` |
| `UpdateStubColumnCommand` | `db:update-stub-org-source-id {table : Nombre de la tabla del stub}` | Agregar columna org_source_id y su índice a un archivo stub SQL | `app/Console/Commands/Configuration/UpdateStubColumnCommand.php` |
| `UpdateStubSourceColumnCommand` | `db:update-stub-source-column {table : Nombre de la tabla del stub} {column : Nombre de la columna source (ej: source_transaction_id)} {--after= : Columna después de la cual insertar (default: org_source_id)}` | Agregar columna source_* y su índice UNIQUE a un archivo stub SQL | `app/Console/Commands/Configuration/UpdateStubSourceColumnCommand.php` |

### Core (18 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `AsignarOrganizacionImportConfiguration` | `import-config:asignar-organizacion {--dry-run : Solo mostrar lo que se haría sin aplicar cambios} {--user= : Procesar solo el usuario con este ID}` | Asigna organization_id a las configuraciones de importación existentes en import_settings | `app/Console/Commands/Core/AsignarOrganizacionImportConfiguration.php` |
| `CompanySyncCommand` | `company:sync {--organization= : ID de la organización a sincronizar} {--company= : ID de la compañía destino} {--all : Sincronizar cada organización con SU compañía habilitada para consolidación}` | Sincronizar datos de organizaciones a su compañía consolidada (cada org con SU compañía) | `app/Console/Commands/Core/CompanySyncCommand.php` |
| `CorrectElectronicInvoicesWithErrors` | `word:correct-electronic-invoices-with-errors {--organization_id=}` | Proceso encargado de verificar las facturas electronicas marcado con error | `app/Console/Commands/Core/CorrectElectronicInvoicesWithErrors.php` |
| `CreateAccessTokenCommand` | `word:create-access-token {--organization_id=}` | Comando de creación de token en INVUPOS. | `app/Console/Commands/Core/CreateAccessTokenCommand.php` |
| `CreateAccessTokenPacCommand` | `word:create-access-token-apc {--organization_id=}` | Comando de creación de token en PAC. | `app/Console/Commands/Core/CreateAccessTokenPacCommand.php` |
| `CreateAccessTokenSerieRCommand` | `word:create-access-token-serie-r {--organization_id=}` | Comando de creación de token en Lightspeed Serie R. | `app/Console/Commands/Core/CreateAccessTokenSerieRCommand.php` |
| `DocuclickaiPollSummary` | `docuclickai:poll-summary {--once : Ejecuta una sola pasada y sale} {--interval=10 : Segundos entre pasadas (loop)} {--stale=30 : Segundos sin cambios para considerar finalizado} {--limit=50 : Maximo de imports a procesar por pasada} {--sync : Forzar dispatchSync del Job consolidado (cuando el worker NO corre)}` | Lee transfers.json del disco y finaliza imports que el Pub/Sub no cerro (respaldo robusto). | `app/Console/Commands/DocuclickaiPollSummary.php` |
| `DocuclickaiReprocessFromJson` | `docuclickai:reprocess-from-json {--import= : ID del pdf_transfer_import a reprocesar (requerido)} {--sync : Forzar dispatchSync en lugar de cola (cuando el worker no corre)}` | Lee transfers.json del disco y crea los GJE_Header_Imp/GJE_Detail_Imp en la BD org destino. Util cuando el listener+worker fallan. | `app/Console/Commands/DocuclickaiReprocessFromJson.php` |
| `ExtractOrganizationConfigurationEmailsCommand` | `word:extract-organization-configuration-emails {--organization_id=}` | Extraer facturas de los correos configurado | `app/Console/Commands/Core/ExtractOrganizationConfigurationEmailsCommand.php` |
| `ExtractOrganizationConfigurationPacCommand` | `word:extract-organization-configuration-pac {--organization_id=} {--pause_at_every_step=2} {--fecha_inicio= : Fecha inicio en formato Y-m-d H:i:s o Y-m-d (default: hace 24 horas)} {--fecha_fin= : Fecha fin en formato Y-m-d H:i:s o Y-m-d (default: ahora)} {--user_id= : ID del usuario a notificar al iniciar (si se omite, notifica a todos los super_admin)}` | Descarga e importa facturas electrónicas certificadas desde TheFactoryHKA PAC (por día) | `app/Console/Commands/Core/ExtractOrganizationConfigurationPacCommand.php` |
| `EzeeteCommand` | `word:sales-ezeete` | Este comando es utilizado para obtener las venta - EZEE | `app/Console/Commands/Core/EzeeteCommand.php` |
| `InicializarTablasOrganizacion` | `org:inicializar-tablas {organization_id : ID de la organización}` | Crea las tablas faltantes en la base de datos de una organización | `app/Console/Commands/Core/InicializarTablasOrganizacion.php` |
| `MigrateOAuthTokenToDatabase` | `oauth:migrate-token {--clean : Limpiar tokens expirados}` | Migrar token OAuth de caché a base de datos o limpiar tokens expirados | `app/Console/Commands/Core/MigrateOAuthTokenToDatabase.php` |
| `SendDailyReportCommand` | `reports:send-daily {--organization_id= : ID de una organización específica} {--date= : Fecha del reporte en formato YYYY-MM-DD (si se omite, el servicio decide el comportamiento)} {--force : Enviar aunque send_daily_report esté deshabilitado}` | Genera y envía el reporte de fin de día a todas las organizaciones que lo tienen habilitado | `app/Console/Commands/Core/SendDailyReportCommand.php` |
| `ToggleSidebar` | `sidebar:toggle {state? : on/off to enable/disable new sidebar}` | Toggle between old and new sidebar structure | `app/Console/Commands/Core/ToggleSidebar.php` |
| `ValidateCustomerFieldsCommand` | `customers:validate-fields {--organization= : ID de organización específica} {--fix : Aplicar correcciones automáticas} {--limit=100 : Límite de clientes por organización} {--verbose : Mostrar detalles de cada cliente}` | Valida consistencia de Custom Fields en clientes existentes | `app/Console/Commands/Core/ValidateCustomerFieldsCommand.php` |
| `VerificarBorradores` | `borrador:verificar {organization_id}` | Verificar borradores en una organización específica | `app/Console/Commands/Core/VerificarBorradores.php` |
| `VerifyOrIssueFaithFromIssuanceCommand` | `fe:verify-or-issue-faith-from-issuance` | Verifica o emite la fe desde la emisión | `app/Console/Commands/Core/VerifyOrIssueFaithFromIssuanceCommand.php` |

### Digifact (5 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `CreateTestInvoiceDigifact` | `digifact:create-test-invoice {organization_id}` | Crear factura de prueba para testing de Digifact | `app/Console/Commands/Digifact/CreateTestInvoiceDigifact.php` |
| `DigifactTestCommand` | `digifact:test {action=menu : Action to perform (menu, auth, transform, info)} {--taxid= : RUC/Tax ID} {--username= : Username} {--password= : Password} {--token= : Authentication token}` | Probar conexión y autenticación con Digifact PAC API v2 | `app/Console/Commands/Digifact/DigifactTestCommand.php` |
| `FixDigifactConnection` | `pacconnection:fix-digifact {connection_id}` | Corregir conexión Digifact incompleta agregando username, password y endpoint | `app/Console/Commands/Digifact/FixDigifactConnection.php` |
| `RefreshTokenCommand` | `digifact:refresh-token {organization_id? : ID de la organización (omitir para renovar todas)} {--organization_id= : ID de la organización (alternativa via opcion para gestion de procesos)}` | Renovar token JWT de Digifact PAC para una o todas las organizaciones | `app/Console/Commands/Digifact/RefreshTokenCommand.php` |
| `TestConnectionCommand` | `digifact:test-connection {organization_id}` | Probar conexión con Digifact PAC para una organización específica | `app/Console/Commands/Digifact/TestConnectionCommand.php` |

### Docuclickai (4 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `DispatchPending` | `docuclickai:dispatch-pending {--all : Incluir registros de mas de 24h} {--force : Forzar dispatch fuera de la ventana nocturna} {--org= : Limitar a una organizacion especifica} {--limit=100 : Maximo de jobs a despachar por corrida}` | Despacha imports PDF en estado processing al Job que ejecuta el binario docuclickai. | `app/Console/Commands/Docuclickai/DispatchPending.php` |
| `HaltRunning` | `docuclickai:halt-running {--cancel : Quitar la bandera de parada (reanudar)}` | Publica una bandera en Redis para que los workers de la cola docuclickai paren de tomar nuevos jobs al final de la ventana. | `app/Console/Commands/Docuclickai/HaltRunning.php` |
| `RunNow` | `docuclickai:run-now {importId : ID del PdfTransferImport a procesar} {--force : Saltar la ventana nocturna (default: solo 00:00-07:00)} {--reset : Limpiar estado previo antes de despachar}` | Despacha un import especifico al Job de DocuClickAI de inmediato (sin esperar la ventana nocturna). | `app/Console/Commands/Docuclickai/RunNow.php` |
| `TestPdf` | `docuclickai:test-pdf {--pdf= : Path al PDF (default: storage/logs/45 -Transferencias VR.pdf)} {--out= : Path del JSON de salida (default: storage/app/docuclickai/test-pdf/transfers.json)} {--no-publish : No publicar eventos en Redis (solo guarda el JSON)} {--skip-preflight : Saltar chequeos de Ollama/modelo (util para tests)} {--timeout= : Timeout por seccion en segundos (default: config docuclickai.timeout)} {--model= : Override del modelo LLM (default: config docuclickai.model)} {--dry-run : Solo muestra el comando que se ejecutaria, sin invocar el binario}` | Prueba directa del binario docuclickai sobre un PDF. Muestra config, flags, comando final y salida cruda. | `app/Console/Commands/Docuclickai/TestPdf.php` |

### Integrations (18 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `AnalyzeQuickBooksInvoice` | `quickbooks:analyze-invoice {--json= : JSON del invoice} {--sample : Usar datos de muestra FA0000004044}` | Analizar objeto de factura QuickBooks para detectar problemas y mejoras | `app/Console/Commands/Integrations/AnalyzeQuickBooksInvoice.php` |
| `AnalyzeQuickBooksRucCapture` | `analyze:quickbooks-ruc-capture {org_id} {--sale_id=} {--debug}` | Analiza la captura de RUC en ventas de QuickBooks para diagnosticar problemas | `app/Console/Commands/Integrations/AnalyzeQuickBooksRucCapture.php` |
| `AuthorizeGoogleDriveCommand` | `drive:authorize {--code= : Código de autorización de Google} {--revoke : Revocar autorización actual}` | Autorizar acceso OAuth 2.0 a Google Drive | `app/Console/Commands/Integrations/AuthorizeGoogleDriveCommand.php` |
| `BackupEmailsToGoogleDriveCommand` | `emails:backup-to-drive {--organization_id= : ID de la organización específica} {--all : Procesar todas las organizaciones con backup habilitado} {--queue : Ejecutar en cola en lugar de inmediatamente} {--days= : Límite de días hacia atrás (default: sin límite)}` | Extrae emails leídos con archivos XML y los sube a Google Drive | `app/Console/Commands/Integrations/BackupEmailsToGoogleDriveCommand.php` |
| `CreateIntuitBills` | `word:create-intuit-bills {--organization_id=}` | Registrar las compras de DocuCenter en QuickBooks como Bills | `app/Console/Commands/Integrations/CreateIntuitBills.php` |
| `EmitKartOrderCommand` | `kart:emit-order {--org-id=6 : ID de la organización (default: 6 = KART 21, S.A.)} {--user-id=1 : ID del usuario} {--job : Usar job asíncrono en lugar de procesamiento directo} {--emit : Intentar emitir al PAC después de crear} {--event : Usar orden tipo EVENT 20674 con lineitem_number duplicados}` | Emitir orden completa de Kart21 con datos detallados para testing | `app/Console/Commands/Integrations/EmitKartOrderCommand.php` |
| `EmitKartWithCashPayment` | `kart:emit-cash-test {--org-id=6} {--user-id=1}` | Emitir con CreateFastJob pero forzando pago en efectivo | `app/Console/Commands/Integrations/EmitKartWithCashPayment.php` |
| `EmitKartWithCreateFastJobCommand` | `kart:emit-with-createfastjob {--org-id=6 : ID de la organización (default: 6 = KART 21, S.A.)} {--user-id=1 : ID del usuario} {--sale-id= : ID específico de la factura (opcional)} {--auto-create : Crear factura automáticamente si no existe}` | Emitir factura usando CreateFastJob con datos de Kart21 | `app/Console/Commands/Integrations/EmitKartWithCreateFastJobCommand.php` |
| `ForceKartInvoiceEmissionCommand` | `kart:force-emission {organization_id : ID de la organización} {invoice_id? : ID de la factura específica} {--all : Emitir todas las facturas Kart pendientes} {--dry-run : Solo mostrar qué se emitiría}` | Forzar emisión de facturas electrónicas de Kart que no se emitieron automáticamente | `app/Console/Commands/Integrations/ForceKartInvoiceEmissionCommand.php` |
| `IntuitSyncStatusCommand` | `intuit:sync-status {--database= : Base de datos específica a usar} {--organization= : ID de la organización} {--status= : Estado específico (pending, processing, completed, failed)} {--reset-failed : Resetear registros fallidos para reintento} {--detailed : Mostrar información detallada}` | Muestra y gestiona el estado de sincronización con Intuit QuickBooks | `app/Console/Commands/Integrations/IntuitSyncStatusCommand.php` |
| `ListSharedDrivesCommand` | `drive:list-shared-drives` | Lista los Shared Drives (Team Drives) disponibles para la Service Account | `app/Console/Commands/Integrations/ListSharedDrivesCommand.php` |
| `RegisterDocumentClassificationWebhook` | `weirdbot:register-document-webhook {--url= : URL completa del webhook (default: APP_URL + /api/webhook/document-classification)} {--suffix= : Sufijo del cliente (default: docucenter)}` | Registra en Apconecta el webhook que recibe los eventos de clasificacion de documentos DGI Panama | `app/Console/Commands/Integrations/RegisterDocumentClassificationWebhook.php` |
| `UpdateIntuitOrders` | `word:update-intuit-orders {--organization_id=}` | Registrar los clientes, items, ventas y compras de la tienda en Intuit | `app/Console/Commands/Integrations/UpdateIntuitOrders.php` |
| `UpdateQuickBooksInvoicesCommand` | `quickbooks:update-invoices {organization_id : ID de la organización} {--connection_id= : ID específico de conexión QuickBooks (opcional)} {--invoice_ids= : IDs específicos de facturas separados por coma (opcional)} {--dry-run : Ejecutar en modo de prueba sin realizar cambios}` | Actualiza facturas de DocuCenter en QuickBooks usando la API de Intuit | `app/Console/Commands/Integrations/UpdateQuickBooksInvoicesCommand.php` |
| `UploadSalesGeneralDiaryIntuitCommand` | `word:upload-sales-general-diary-intuit {--execution_date=} {--organization_id=}` | Creacion de diario general en quickbooks online | `app/Console/Commands/Integrations/UploadSalesGeneralDiaryIntuitCommand.php` |
| `UploadSalesGeneralDiaryZohoCommand` | `word:upload-sales-general-diary-zoho {--execution_date=} {--organization_id=}` | Creacion de diario general en Zoho Books | `app/Console/Commands/Integrations/UploadSalesGeneralDiaryZohoCommand.php` |
| `UploadSalesIntuitCommand` | `word:upload-sales-intuit {--execution_date=}` | Comando utilizado para cargar las ordenes en QB. | `app/Console/Commands/Integrations/UploadSalesIntuitCommand.php` |
| `VerifyGoogleDriveSetupCommand` | `drive:verify-setup {--test-upload : Probar subida de archivo de prueba} {--organization_id= : ID de organización para prueba}` | Verifica la configuración completa de Google Drive | `app/Console/Commands/Integrations/VerifyGoogleDriveSetupCommand.php` |

### Invupos (1 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `ImportInvuposDiscounts` | `invupos:import-discounts {--organization_id= : Organization ID destino (obligatorio)} {--org_id= : Alias de --organization_id} {--xlsx= : Ruta al archivo Excel o CSV (opcional)}` | Importa descuentos de InvuPOS desde Excel/CSV a discounts_invupos | `app/Console/Commands/Invupos/ImportInvuposDiscounts.php` |

### Maintenance (19 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `AddParentHeaderIdToSalesHeaderImp` | `maintenance:add-parent-header-id-sales-header-imp {--org= : ID de organizacion especifica (opcional)} {--dry-run : Solo muestra que se haria, sin ejecutar ALTER ni UPDATE} {--backfill : Puebla parent_header_id en hijas historicas (prefijo MC-, TC-, NC-)} {--skip-column : Omite el ALTER TABLE (asume que la columna ya existe)}` | Agrega la columna parent_header_id a Sales_Header_Imp en las BDs de las organizaciones y, opcionalmente, hace backfill de las hijas existentes. | `app/Console/Commands/Maintenance/AddParentHeaderIdToSalesHeaderImp.php` |
| `BackfillFeGenericCustomerByBranch` | `fe:backfill-generic-customer-by-branch {--org= : Procesar solo la organizacion con este ID} {--sucursal= : Procesar solo la sucursal indicada (codigo de 4 digitos)} {--dry-run : Solo mostrar lo que se haria, sin aplicar cambios} {--no-force : No sobrescribir las FE que ya tienen un cliente asignado}` | Reasigna fe_header.thirdPartyCustomerVendorId de las FE emitidas de consumidor final usando el cliente generico por sucursal configurado en /setting/accounts/fe | `app/Console/Commands/Maintenance/BackfillFeGenericCustomerByBranch.php` |
| `BackfillFePaymentAccountByBranch` | `fe:backfill-payment-account-by-branch {--org= : Procesar solo la organizacion con este ID} {--sucursal= : Procesar solo la sucursal indicada (codigo de 4 digitos)} {--dry-run : Solo mostrar lo que se haria, sin aplicar cambios} {--no-force : No sobrescribir los pagos que ya tienen una cuenta asignada}` | Reasigna fe_payment.thirdPartyAccountId de las FE emitidas usando la cuenta de pago por sucursal configurada en /setting/accounts/fe | `app/Console/Commands/Maintenance/BackfillFePaymentAccountByBranch.php` |
| `CleanFailedJobsCommand` | `command:name` | Command description | `app/Console/Commands/Maintenance/CleanFailedJobsCommand.php` |
| `CleanOldArchivesCommand` | `maintenance:clean-archives {--days=90 : Número de días de retención (mínimo 30)} {--dry-run : Ejecutar en modo de prueba sin eliminar datos}` | Elimina archivos y registros de Archive antiguos junto con sus relaciones en sales_files | `app/Console/Commands/Maintenance/CleanOldArchivesCommand.php` |
| `CleanOldNotificationsCommand` | `maintenance:clean-notifications {--days=30 : Dias de antiguedad para eliminar}` | Despacha el job de limpieza de notificaciones y logs de validacion FE | `app/Console/Commands/Maintenance/CleanOldNotificationsCommand.php` |
| `CleanOldTransactionsCommand` | `maintenance:clean-transactions {--days=90 : Días de antiguedad para limpiar} {--dry-run : Solo mostrar qué se eliminaría sin hacer cambios}` | Limpiar registros de transacciones con más de X días de antigüedad para mantenimiento de base de datos | `app/Console/Commands/Maintenance/CleanOldTransactionsCommand.php` |
| `CleanOrphanedArchives` | `archive:clean-orphaned {--dry-run : Solo mostrar sin eliminar} {--date= : Filtrar por fecha específica (Y-m-d)} {--days= : Filtrar archivos de los últimos N días} {--only-tmp : Solo archivos en la carpeta tmp (XML descargados del PAC)} {--keep-pivot : No eliminar las filas de organizations_files}` | Limpia registros de archivos en BD que no tienen el archivo físico | `app/Console/Commands/Maintenance/CleanOrphanedArchives.php` |
| `CleanProcessedEmailsCommand` | `emails:clean-processed {organization_id : ID de la organización} {--dry-run : Solo mostrar emails sin eliminar} {--limit=100 : Número máximo de emails a procesar}` | Eliminar emails que ya están en Google Drive (usa -v para detalles) | `app/Console/Commands/Maintenance/CleanProcessedEmailsCommand.php` |
| `CleanQueueJobsCommand` | `queue:clean-jobs {--queue=default : Nombre de la cola a limpiar} {--job= : Nombre de la clase de Job/Listener a eliminar (opcional, si no se especifica elimina toda la cola)} {--max= : Numero maximo de Jobs a eliminar (opcional, default: sin limite)} {--dry-run : Solo mostrar que se eliminaria sin hacer cambios}` | Limpia Jobs acumulados en una cola de Redis. Util para eliminar Jobs de listeners o tipos especificos que se acumulan y bloquean otras colas. | `app/Console/Commands/Maintenance/CleanQueueJobsCommand.php` |
| `ClearLogFile` | `word:clear-log` | Limpia Log de Laravel. | `app/Console/Commands/Maintenance/ClearLogFile.php` |
| `DeleteNoBackupEmailsCommand` | `emails:delete-no-backup {--organization_id= : ID de la organización específica} {--all : Procesar todas las organizaciones sin backup habilitado} {--chunk=100 : Tamaño del chunk para eliminar emails} {--months=1 : Antigüedad mínima en meses para eliminar (default: 1)}` | Elimina todos los emails anteriores a X meses en organizaciones sin backup, procesando en chunks de N emails | `app/Console/Commands/Maintenance/DeleteNoBackupEmailsCommand.php` |
| `FixACIcloudReceptorIssues` | `fix:acicloud-receptor-issues {--org-id= : ID de la organización} {--test-data : Usar datos de prueba corregidos} {--setup-pac : Configurar PAC si no existe} {--dry-run : Solo mostrar lo que se haría, sin ejecutar}` | Corregir problemas específicos de receptor no consumidor final en ACIcloud | `app/Console/Commands/Maintenance/FixACIcloudReceptorIssues.php` |
| `FixDocumentTypes` | `documentai:fix-types` | Corrige los tipos de documentos y invoice_type en annotations | `app/Console/Commands/Maintenance/FixDocumentTypes.php` |
| `FixJobsConfigurationCommand` | `jobs:fix-config {--category= : Categoría de jobs (facturacion, integraciones, invupos, sqlserver, booqable, lightspeed, intuit, pac, all)} {--all : Aplicar a todos los jobs} {--dry-run : Mostrar cambios sin aplicarlos} {--timeout=900 : Timeout por defecto en segundos (default: 900 = 15 min)} {--tries=3 : Número de intentos por defecto (default: 3)} {--max-exceptions=3 : Máximo de excepciones (default: 3)}` | Aplicar configuración de límites a jobs sin configurar | `app/Console/Commands/Maintenance/FixJobsConfigurationCommand.php` |
| `UpdateFiscalDocumentNumbers` | `fiscal:update-numbers {--organization-id= : ID específico de organización a procesar} {--batch : Procesar todas las organizaciones en lote} {--dry-run : Mostrar qué se procesaría sin ejecutar}` | Actualizar fiscal_document_number de TODAS las facturas (QuickBooks, Kart21, ACI Cloud, etc.) que tienen CUFE pero no número fiscal | `app/Console/Commands/Maintenance/UpdateFiscalDocumentNumbers.php` |
| `UpdateMassEmissionStatesCommand` | `mass-emission:update-states {--organization= : ID específico de organización} {--environment= : Entorno (production|development)} {--force : Forzar actualización sin confirmación}` | Actualizar estados de emisión masiva basado en EzeeIssued para producción y desarrollo | `app/Console/Commands/Maintenance/UpdateMassEmissionStatesCommand.php` |
| `UpdateTypedocuments` | `typedocuments:update {--force : Force update even if records exist} {--show : Only show what would be updated}` | Update typedocuments table with official JSch09 codes from DGI Panama | `app/Console/Commands/Maintenance/UpdateTypedocuments.php` |
| `VerificarConexionesOrganizaciones` | `docucenter:verificar-conexiones-organizaciones {--org= : Verificar solo una organizacion por id}` | Lista las organizaciones cuya base de datos no existe en el servidor MySQL | `app/Console/Commands/Maintenance/VerificarConexionesOrganizaciones.php` |

### POS (33 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `AlohaImportTendersCommand` | `aloha:import-tenders {--from= : Fecha desde en formato YYYYMMDD (por defecto: ayer)} {--to= : Fecha hasta en formato YYYYMMDD (por defecto: ayer)}` | Importa tenders (formas de pago) desde la API de Aloha y los guarda en GJE por store/organizacion | `app/Console/Commands/POS/AlohaImportTendersCommand.php` |
| `AnalyzeLightspeedCreditNoteCommand` | `lightspeed:analyze-credit-note` | Analizar estructura de nota de crédito de Lightspeed y calcular diferencias PAC | `app/Console/Commands/POS/AnalyzeLightspeedCreditNoteCommand.php` |
| `AnalyzeLightspeedWebhook` | `analyze:lightspeed-webhook {--json=}` | Analizar webhook de Lightspeed para entender estructura de datos y diferencias de redondeo | `app/Console/Commands/POS/AnalyzeLightspeedWebhook.php` |
| `CategoryInvuposCommand` | `word:category-invupos {--organization_id=}` | Extracción de categorías - INVUPOS | `app/Console/Commands/POS/CategoryInvuposCommand.php` |
| `CreateCreditNotesSummaryCommand` | `word:create-credit-notes-summary {--execution_date=}` | Comando utilizado para crear resumen de notas de creditos. | `app/Console/Commands/POS/CreateCreditNotesSummaryCommand.php` |
| `CreateSalesOrderSummary` | `word:create-sales-order-summary {--execution_date=}` | Comando utilizado para crear resumen de orden de venta de invupos - INVUPOS | `app/Console/Commands/POS/CreateSalesOrderSummary.php` |
| `CreditNotesCommand` | `word:credit-notes {--execution_date=}` | Comando utilizado para bajar las Notas de credito completas. | `app/Console/Commands/POS/CreditNotesCommand.php` |
| `CustomerInvuposCommand` | `word:customer-invupos {--organization_id=}` | Extracción de clientes | `app/Console/Commands/POS/CustomerInvuposCommand.php` |
| `DownloadLightspeedSalesCommand` | `word:download-lightspeed-sales {--organization_id= : ID de la organizacion a procesar (opcional, procesa todas si no se especifica)} {--page_size=50 : Numero maximo de ventas a descargar por conexion} {--date= : Fecha especifica a buscar en formato YYYY-MM-DD (opcional, usa el endpoint Search)}` | Descarga ventas desde Lightspeed X-Series usando el API 2026-04 con soporte de paginacion y filtrado por fecha | `app/Console/Commands/POS/DownloadLightspeedSalesCommand.php` |
| `ExportBooqableCustomersCommand` | `word:export-booqable-customers {--organization_id=} {--pause_at_every_step=1} {--force_resend=}` | Exporta clientes de DocuCenter (Customers_Exp) a Booqable (POST/PATCH /customers) | `app/Console/Commands/POS/ExportBooqableCustomersCommand.php` |
| `ExportBooqableModule` | `word:export-booqable-module {--organization_id=} {--pause_at_every_step=1} {--force_resend=}` | Exporta clientes y productos de DocuCenter a Booqable (POST/PATCH /customers y /product_groups) | `app/Console/Commands/POS/ExportBooqableModule.php` |
| `ExportBooqableProductsCommand` | `word:export-booqable-products {--organization_id=} {--pause_at_every_step=1} {--force_resend=}` | Exporta productos de DocuCenter (Products_Exp) a Booqable (POST/PATCH /product_groups) | `app/Console/Commands/POS/ExportBooqableProductsCommand.php` |
| `ExportData` | `word:export-data {--database= : Nombre de la base de datos a exportar (default: BD principal)} {--expiration=60 : Tiempo de expiración del link en minutos (default: 60)} {--legacy : Exportar sin generar link temporal (modo legacy)}` | Exportar información a SQL con link de descarga temporal | `app/Console/Commands/POS/ExportData.php` |
| `ImportData` | `word:import-data {file? : Ruta al archivo SQL a importar} {--database= : Nombre de la base de datos destino (default: BD principal)} {--latest : Importar el archivo más reciente de exports/} {--dumps : Importar desde database/dumps/ (legacy)} {--fix-mysql8-collation : Sustituir colations incompatibles de MySQL 8 (utf8mb4_0900_ai_ci) por utf8mb4_unicode_ci compatible con MariaDB 10}` | Importar información desde archivo SQL | `app/Console/Commands/POS/ImportData.php` |
| `ItemMenuCommand` | `word:item-menu {--organization_id=}` | Extracción de items - INVUPOS | `app/Console/Commands/POS/ItemMenuCommand.php` |
| `ProductInvuposCommand` | `word:product-invupos {--organization_id=}` | Extracción de productos - INVUPOS | `app/Console/Commands/POS/ProductInvuposCommand.php` |
| `ProviderInvuposCommand` | `word:provider-invupos {--organization_id=}` | Extracción de proveedores - INVUPOS | `app/Console/Commands/POS/ProviderInvuposCommand.php` |
| `PurchaseCategoryInvupos` | `word:purchase-category-invupos {--organization_id=}` | Extracción de categorías de compras - INVUPOS | `app/Console/Commands/POS/PurchaseCategoryInvupos.php` |
| `PurchaseOrdersCommand` | `word:purchase-orders {--execution_date=}` | Comando utilizado para obtener las órdenes de compra de invupos - INVUPOS | `app/Console/Commands/POS/PurchaseOrdersCommand.php` |
| `SalesOrdersCommand` | `word:sales-orders` | Comando utilizado para obtener las órdenes de venta de invupos - INVUPOS | `app/Console/Commands/POS/SalesOrdersCommand.php` |
| `SubCategoryInvuposCommand` | `word:sub-category-invupos {--organization_id=}` | Extracción de subcategorías - INVUPOS | `app/Console/Commands/POS/SubCategoryInvuposCommand.php` |
| `TestLightspeedCompatibilityCommand` | `lightspeed:test-compatibility {organization_id : ID de la organizacion con conexion a Lightspeed} {--ticket-number= : Filtra por ticket_number en la API de Lightspeed} {--invoice= : Filtra por invoice_number (interno de Lightspeed)} {--sale-id= : UUID interno de la venta en Lightspeed (consulta directa, evita la busqueda)} {--source= : Filtra por source (ej. SHOPIFY, USER). Se aplica local tras traer datos} {--statuses=CLOSED,ONACCOUNT_CLOSED,DISPATCHED_CLOSED : Estados validos separados por coma} {--limit=20 : Maximo de ordenes a evaluar}` | Prueba de compatibilidad: transforma la respuesta de la API de Lightspeed al payload de create_sale_lightspeed y valida campos sin emitir al PAC | `app/Console/Commands/POS/TestLightspeedCompatibilityCommand.php` |
| `TypePaymentInvuposCommand` | `word:type-payment-invupos {--organization_id=}` | Extracción de tipo de pagos - INVUPOS | `app/Console/Commands/POS/TypePaymentInvuposCommand.php` |
| `TypepaymentlightspeedCommand` | `word:type-payment-lightspeed` | Comando utilizado para obtener los tipos de pago de Lightspeed | `app/Console/Commands/POS/TypepaymentlightspeedCommand.php` |
| `UpdateBooqableModule` | `word:update-booqable-module {--organization_id=} {--execution_date=} {--pause_at_every_step=2}` | Registrar los clientes, items y ventas de la tienda en Booqable | `app/Console/Commands/POS/UpdateBooqableModule.php` |
| `UpdateInvuPosModule` | `word:update-invu-pos-module {--organization_id=} {--execution_date=} {--pause_at_every_step=2}` | Comando utilizado para actualizar los datos itefeacion invupos | `app/Console/Commands/POS/UpdateInvuPosModule.php` |
| `UpdateLightspeedModule` | `word:update-lightspeed-module {--pause_at_every_step=2}` | Actualizar ordenes, notas en lightspeed | `app/Console/Commands/POS/UpdateLightspeedModule.php` |
| `UpdateLightspeedSerierModule` | `word:update-lightspeed-serie-r {--organization_id=} {--pause_at_every_step=2} {--ticket_number=}` | Comando utilizado para descargar ventas de la serie R de Lightspeed. Usa --ticket_number para procesar un ticket específico | `app/Console/Commands/POS/UpdateLightspeedSerierModule.php` |
| `UpdateSQLServerModule` | `word:update-sql-server-module {--organization_id=} {--execution_date=} {--pause_at_every_step=10}` | Comando utilizado para actualizar los datos desde sql server | `app/Console/Commands/POS/UpdateSQLServerModule.php` |
| `ValidateLightspeedCreditNoteFix` | `lightspeed:validate-credit-note-fix {organization?}` | Validar que el fix para notas de crédito de Lightspeed funciona correctamente | `app/Console/Commands/POS/ValidateLightspeedCreditNoteFix.php` |
| `VerifyInvuposConfiguration` | `invupos:verify-config {organization_id?}` | Verificar y reparar configuración de Invupos que tenga arrays vacíos | `app/Console/Commands/POS/VerifyInvuposConfiguration.php` |
| `VerifyInvuposMemoryOptimization` | `invupos:verify-memory {organization_id}` | Verificar optimización de memoria en ImportInvupos - muestra qué tabs están en BD | `app/Console/Commands/POS/VerifyInvuposMemoryOptimization.php` |
| `VerifyLightspeedOrderCommand` | `lightspeed:verify-order {organization_id : ID de la organizacion con conexion a Lightspeed} {invoice_number : Numero de factura / ticket a buscar en Lightspeed} {--sale-id= : ID interno de la venta en Lightspeed (opcional, evita la busqueda por ticket)}` | Consulta directamente la API de Lightspeed para verificar el estado y datos de una orden | `app/Console/Commands/POS/VerifyLightspeedOrderCommand.php` |

### PlusMovil (5 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `EncryptPlusmovilPasswords` | `plusmovil:encrypt-passwords {--dry-run : Ejecutar sin realizar cambios} {--force : Forzar encriptación sin confirmación}` | Encriptar passwords de conexiones PlusMóvil que estén en texto plano | `app/Console/Commands/PlusMovil/EncryptPlusmovilPasswords.php` |
| `ImportInvoicesCommand` | `plusmovil:import-invoices {connection_id : ID de la conexión PlusMóvil} {--start-date= : Fecha inicio (YYYY-MM-DD)} {--end-date= : Fecha fin (YYYY-MM-DD)} {--queue : Ejecutar en cola en lugar de síncronamente}` | Importar facturas de PlusMóvil a SalesHeaderImp/SalesDetailImp | `app/Console/Commands/PlusMovil/ImportInvoicesCommand.php` |
| `TestConnectionCommand` | `plusmovil:test-connection {connection_id : ID de la conexión PlusMóvil} {--start-date= : Fecha inicio (YYYY-MM-DD)} {--end-date= : Fecha fin (YYYY-MM-DD)}` | Probar conexión y autenticación de PlusMóvil | `app/Console/Commands/PlusMovil/TestConnectionCommand.php` |
| `TestImportInvoiceCommand` | `plusmovil:test-import {organization_id : ID de la organización} {--dry-run : Solo mostrar datos sin insertar}` | Probar captura de datos de una factura PlusMóvil contra una organización | `app/Console/Commands/PlusMovil/TestImportInvoiceCommand.php` |
| `UpdatePlusMovilModule` | `word:update-plusmovil-module {--organization_id= : Filtrar por organización específica} {--days=1 : Días hacia atrás para importar (default: 1 día)}` | Importar facturas de todas las conexiones PlusMóvil activas | `app/Console/Commands/PlusMovil/UpdatePlusMovilModule.php` |

### Sage50 (7 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `MigrateCreditPaymentsToReceiptsCommand` | `fuel-station:migrate-credit-payments-to-receipts {--dry-run : Recorre las lineas CREDIT_PAYMENT y muestra un resumen sin escribir nada} {--organization= : Procesa solo la organizacion con este ID} {--from= : Procesa solo lineas con Date >= a esta fecha (YYYY-MM-DD)} {--to= : Procesa solo lineas con Date <= a esta fecha (YYYY-MM-DD)}` | Migra las lineas historicas con Item_Code=CREDIT_PAYMENT desde Sales_Detail_Imp hacia customer_receipt_* (un recibo CREDIT por linea). El recibo se vincula a la factura principal del turno y usa el CustomerID/CustomerName de la linea original. | `app/Console/Commands/Sage50/MigrateCreditPaymentsToReceiptsCommand.php` |
| `MigrateTendersToReceiptsCommand` | `fuel-station:migrate-tenders-to-receipts {--dry-run : Recorre las lineas TENDER y muestra un resumen sin escribir nada} {--organization= : Procesa solo la organizacion con este ID} {--from= : Procesa solo lineas con Date >= a esta fecha (YYYY-MM-DD)} {--to= : Procesa solo lineas con Date <= a esta fecha (YYYY-MM-DD)}` | Migra las lineas historicas con Category_ID=TENDER desde Sales_Detail_Imp hacia customer_receipt_* (un recibo por linea). Las lineas CREDIT_PAYMENT y las facturas MC-* no se tocan. | `app/Console/Commands/Sage50/MigrateTendersToReceiptsCommand.php` |
| `MoveFuelShift` | `sage50:fuel-shift-move {organization_id : ID de la organizacion} {header_id : ID de Sales_Header_Imp a reasignar} {new_turno : Nuevo turno (M, T o N)} {--force : Ejecutar sin pedir confirmacion} {--skip-time-check : Omitir validacion de hora vs turno destino}` | Reasigna una factura de combustible (jornada) de un turno a otro | `app/Console/Commands/Sage50/MoveFuelShift.php` |
| `NormalizeTaxableCommand` | `fuel-station:normalize-taxable {--dry-run : Muestra el resumen sin escribir cambios} {--organization= : Procesa solo la organizacion con este ID} {--force : Aplica tambien sobre organizaciones sin feature_sage50}` | Normaliza el campo Taxable (Tax Type de Peachtree) a valores validos 1 o 2 en Sales_Detail_Imp, customer_receipt_detail_imp y SalesOrder_Detail_Imp. Elimina el error "This happened for Field Name: Tax Type" al transferir a Peachtree. | `app/Console/Commands/Sage50/NormalizeTaxableCommand.php` |
| `ReconcileTaxableCommand` | `fuel-station:reconcile-taxable {--dry-run : Muestra el resumen sin escribir cambios} {--organization= : Procesa solo la organizacion con este ID} {--force : Aplica tambien sobre organizaciones sin feature_sage50}` | Reconcilia Taxable (Tax Type de Peachtree) con Products_Exp.TaxType en las tablas de ventas, ordenes y recibos. Corrige lineas marcadas como gravadas cuando en realidad son exentas. | `app/Console/Commands/Sage50/ReconcileTaxableCommand.php` |
| `RemoveAdjustmentLinesCommand` | `fuel-station:remove-adjustment-lines {--dry-run : Recorre las lineas ADJUSTMENT y muestra un resumen sin escribir nada} {--organization= : Procesa solo la organizacion con este ID} {--from= : Procesa solo lineas con Date >= a esta fecha (YYYY-MM-DD)} {--to= : Procesa solo lineas con Date <= a esta fecha (YYYY-MM-DD)}` | Elimina las lineas ADJUSTMENT (SOBRANTE, SOBRANTE_CONTRA, FALTANTE, FALTANTE_CONTRA) de turnos historicos. Solo elimina si el cuadre es perfecto (la suma de los 4 ajustes debe ser ~0). | `app/Console/Commands/Sage50/RemoveAdjustmentLinesCommand.php` |
| `RestoreFuelSaleDetailsCommand` | `fuel-station:restore-details {--source= : Ruta al archivo SQL del backup} {--organization= : ID de la organizacion destino (opcional, si no se pasa se infiere del nombre del archivo backup_XXX_pre_migration.sql)}` | Carga las tablas de un backup SQL de mysqldump en la base de datos de la organizacion destino. Pensado para restaurar ventas de combustible/mercancia despues de una migracion. | `app/Console/Commands/Sage50/RestoreFuelSaleDetailsCommand.php` |

### Test (13 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `RunJournalEntrySummaryCommand` | `invupos:run-journal-entry-summary {--configuration_id= : ID de Configurationinvuposorganization. Por defecto: la mas reciente de la org} {--organization_id= : organization_id (usado si no se pasa configuration_id)} {--execution_date= : Fecha (Y-m-d). Por defecto: ayer} {--keep_previous : NO limpiar el header/detalles previos antes de ejecutar}` | Ejecuta CreateJournalEntrySummaryJob para una organizacion y fecha dadas (debug) | `app/Console/Commands/Test/RunJournalEntrySummaryCommand.php` |
| `TestAlohaApiCommand` | `aloha:test-api {--from= : Fecha desde en formato YYYYMMDD (por defecto: ayer)} {--to= : Fecha hasta en formato YYYYMMDD (por defecto: ayer)} {--url= : URL base de la API (opcional, sobreescribe la predeterminada)} {--user= : Usuario de Basic Auth (opcional)} {--pass= : Contrasena de Basic Auth (opcional)} {--raw : Mostrar JSON completo sin truncar} {--store= : Filtrar por store_id especifico en la respuesta}` | Prueba la conexion a la API de Aloha (tenders by store) y analiza la estructura del JSON | `app/Console/Commands/Test/TestAlohaApiCommand.php` |
| `TestApconectaEstimateCommand` | `apconecta:test-estimate {--org=2 : ID de la organizacion} {--sync : Ejecutar de forma sincrona sin despachar el job a la cola}` | Prueba la creacion de un estimado via Apconecta con datos de ejemplo | `app/Console/Commands/Test/TestApconectaEstimateCommand.php` |
| `TestDailyReport` | `report:test-daily {--org= : ID de la organización (solo para conexion local)} {--db= : Nombre de la base de datos (ej: db_7916551491591_77)} {--date= : Fecha del reporte YYYY-MM-DD (por defecto: ayer)} {--host= : Host remoto de MySQL} {--port=3306 : Puerto MySQL del host remoto} {--user= : Usuario MySQL del host remoto} {--password= : Password MySQL del host remoto}` | Ejecutar y mostrar el reporte de fin de dia para diagnostico | `app/Console/Commands/Test/TestDailyReport.php` |
| `TestEmailDeletionCommand` | `emails:test-deletion {organization_id : ID de la organización} {--dry-run : Solo mostrar emails sin eliminar} {--limit=5 : Número máximo de emails a procesar} {--unseen : Buscar en emails NO LEÍDOS (igual que el job real)}` | Probar conexión IMAP y eliminación de emails del servidor | `app/Console/Commands/Test/TestEmailDeletionCommand.php` |
| `TestJournalEntryInvuposCommand` | `invupos:test-journal-entry {--organization_id=22 : ID de la organización} {--start_date= : Fecha de inicio (Y-m-d). Por defecto: ayer} {--end_date= : Fecha de fin (Y-m-d). Por defecto: ayer} {--token= : Token manual (sobreescribe el token almacenado en BD)} {--raw : Mostrar respuesta JSON cruda}` | Prueba el endpoint Journal Entry de InvuPOS para una organización | `app/Console/Commands/Test/TestJournalEntryInvuposCommand.php` |
| `TestLightspeedApiFailureCommand` | `test:lightspeed-api-failure {organization_id}` | Simular fallo de API de Lightspeed para verificar fallback de descripciones | `app/Console/Commands/Test/TestLightspeedApiFailureCommand.php` |
| `TestLightspeedDescriptionsCommand` | `test:lightspeed-descriptions {organization_id} {--limit=10}` | Verificar descripciones de items de Lightspeed para una organización | `app/Console/Commands/Test/TestLightspeedDescriptionsCommand.php` |
| `TestLightspeedTokenCommand` | `test:lightspeed-token {organizationId}` | Probar si el token de Lightspeed funciona para diferentes endpoints de la API | `app/Console/Commands/Test/TestLightspeedTokenCommand.php` |
| `TestQuickBooksDiscountCommand` | `quickbooks:test-discount {--org= : ID de la organizacion a usar} {--dry-run : Calcular sin persistir en la base de datos (rollback al final)} {--json= : Ruta a un archivo JSON con el payload (usa la factura de prueba si se omite)}` | Simula el procesamiento de una factura QuickBooks con descuento y muestra los valores calculados | `app/Console/Commands/Test/TestQuickBooksDiscountCommand.php` |
| `TestQuickBooksNegativeDiscountCommand` | `quickbooks:test-negative-discount {--org= : ID de la organizacion a usar} {--dry-run : Calcular sin persistir en la base de datos (rollback al final)} {--json= : Ruta a un archivo JSON con el payload (usa la factura de prueba si se omite)}` | Simula el procesamiento de una factura QuickBooks con descuento como linea negativa (Qty negativo) | `app/Console/Commands/Test/TestQuickBooksNegativeDiscountCommand.php` |
| `TestZohoBillCommand` | `zoho:test-bill {--org=2 : ID de la organizacion} {--fe= : ID del FeHeader a enviar} {--sync : Ejecutar de forma sincrona sin despachar el job}` | Prueba el envio de una factura (FE/Compra/Fiscal Recibida) a Zoho Books como bill | `app/Console/Commands/Test/TestZohoBillCommand.php` |
| `TestZohoChartOfAccountsCommand` | `zoho:test-chart-of-accounts {--org=2 : ID de la organizacion} {--truncate : Vaciar la tabla Chart_Exp antes de importar} {--sync : Ejecutar de forma sincrona sin despachar el job}` | Descarga el plan de cuentas (chart of accounts) desde Zoho Books y lo escribe en Chart_Exp | `app/Console/Commands/Test/TestZohoChartOfAccountsCommand.php` |

### Testing (5 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `TestMeyparConsumerFinalCommand` | `test:meypar-consumer-final {--token= : Bearer token para autenticacion} {--url=http://localhost/api/v1/fe/create_sale_meypar_with_emission : URL de la API} {--numero=7301 : Numero de factura} {--dry-run : Solo validar datos sin enviar peticion a la API}` | Probar emisión MEYPAR con consumidor final (222222222222) - Objeto con objectName en terminalPagoID y detalleMedioPagoList | `app/Console/Commands/Testing/TestMeyparConsumerFinalCommand.php` |
| `TestMeyparEfectivoDescuentoCommand` | `test:meypar-efectivo-descuento {--token= : Bearer token para autenticacion} {--url=http://localhost/api/v1/fe/create_sale_meypar_with_emission : URL de la API} {--numero=7301 : Numero de factura} {--dry-run : Solo validar datos sin enviar peticion a la API}` | Probar emisión MEYPAR - Efectivo (medioPago=1), referenciaPago null y precioTotalFinalDetalle distinto de precioUnitario (descuento) | `app/Console/Commands/Testing/TestMeyparEfectivoDescuentoCommand.php` |
| `TestMeyparEmissionCommand` | `test:meypar-emission {--token= : Bearer token para autenticación} {--url= : URL de la API (opcional)}` | Probar emisión MEYPAR con datos específicos de RUC empresarial | `app/Console/Commands/Testing/TestMeyparEmissionCommand.php` |
| `TestMeyparEmissionRealCommand` | `test:meypar-real {--token=14|M6Q9kR7Xn3zs75HzXzx6ymvHVeUeNHcmQ3JL8UGv0ec6471f : Bearer token para autenticación} {--url=http://localhost/api/v1/fe/create_sale_meypar_with_emission : URL de la API}` | Probar emisión MEYPAR con datos reales del ejemplo | `app/Console/Commands/Testing/TestMeyparEmissionRealCommand.php` |
| `TestPanamaDailyEntryCommand` | `word:test-panama-daily-entry {--organization_id= : ID de la organización} {--start_date="2026-05-28" : Fecha inicio (YYYY-MM-DD)} {--end_date="2026-05-28" : Fecha fin (YYYY-MM-DD)}` | Test para verificar datos del API Panama Daily Entry | `app/Console/Commands/Testing/TestPanamaDailyEntryCommand.php` |

### Xero (4 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `XeroAuthCommand` | `xero:auth {--list : Lista todas las Connections de Xero} {--authorize= : organization_id para generar URL de autorizacion} {--refresh= : connection_id para refrescar el access_token} {--show= : connection_id para mostrar estado detallado} {--revoke= : connection_id para limpiar tokens}` | Gestiona la conexion OAuth con Xero desde linea de comandos | `app/Console/Commands/Xero/XeroAuthCommand.php` |
| `XeroBackfillTypeOfSaleCommand` | `xero:backfill-typeofsale {--connection= : Procesa solo la org de esta Connection xero} {--organization= : Procesa solo esta organizacion por ID} {--dry-run : Solo mostrar que se haria, sin actualizar}` | Remedia ventas sincronizadas desde Xero que quedaron con TypeOfSale = NULL | `app/Console/Commands/Xero/XeroBackfillTypeOfSaleCommand.php` |
| `XeroSetupSchemaCommand` | `xero:setup-schema {--connection= : Procesa solo la org de esta Connection xero} {--organization= : Procesa solo esta organizacion por ID} {--dry-run : Solo mostrar que columnas faltan, sin agregar}` | Agrega columnas source_*_uuid (VARCHAR) requeridas por el webhook de Xero a las BDs de organizaciones existentes | `app/Console/Commands/Xero/XeroSetupSchemaCommand.php` |
| `XeroSimulateWebhookCommand` | `xero:simulate-webhook {--connection= : Connection ID de DocuCenter (requerido)} {--contact : Simular evento Contact.CREATE} {--invoice : Simular evento Invoice.CREATE (ACCREC)} {--credit-note : Simular evento CreditNote.CREATE} {--ruc= : RUC del contacto (para --contact o --invoice)} {--dv= : DV del RUC (Panama)} {--name= : Nombre del contacto} {--country=PA : Pais del contacto} {--customer-uuid= : GUID de Xero del contacto (si ya existe)} {--invoice-uuid= : GUID de Xero de la factura (para --credit-note)} {--xero-invoice-uuid= : GUID de Xero de la factura original (para --credit-note con allocation)} {--currency=USD : CurrencyCode de la factura (USD/PAB -> Code 01, otro -> Code 03 exportacion)} {--status=AUTHORISED : Status de Xero (AUTHORISED, PAID, VOIDED, DRAFT)}` | Simula un webhook de Xero con payload sintetico y muestra como se persiste en DocuCenter | `app/Console/Commands/Xero/XeroSimulateWebhookCommand.php` |

### Zoho (6 comandos)

| Comando | Signature | Descripción | Archivo |
|---|---|---|---|
| `MapZohoCustomerCommand` | `zoho:map-customer {key? : Clave contable local (GL_Account)} {--organization_id= : Id de la organizacion} {--module=invupos : Modulo origen (invupos|cloudbeds)} {--contact= : contact_id de Zoho a asignar} {--contact_name= : Nombre del contacto (informativo)} {--search= : Buscar un cliente por nombre y mostrar candidatos} {--list : Listar los clientes de Zoho disponibles} {--clear : Quitar el cliente asignado de la cuenta} {--pending : Listar las cuentas por cobrar sin cliente asignado}` | Asignar el contacto de Zoho a una cuenta por cobrar del mapeo de cuentas | `app/Console/Commands/Zoho/MapZohoCustomerCommand.php` |
| `ResolveZohoAccountCommand` | `zoho:resolve-account {key : Clave contable local (GL_Account, internalTransactionCode)} {--organization_id= : Id de la organizacion} {--module=invupos : Modulo origen (invupos|cloudbeds)} {--expected_type= : account_type esperado en Zoho (income, expense, accounts_receivable...)} {--persist : Guardar el resultado como mapeo explicito} {--list : Listar las cuentas de Zoho disponibles}` | Resolver una clave contable local contra el plan de cuentas de Zoho Books | `app/Console/Commands/Zoho/ResolveZohoAccountCommand.php` |
| `UpdateZohoChart` | `word:update-zoho-chart {--organization_id= : ID de la organizacion especifica} {--connection_id= : ID de la conexion Zoho especifica} {--truncate : Vaciar la tabla Chart_Exp antes de importar} {--pause_at_every_step=2 : Segundos de pausa entre paginas (default: 2)}` | Descargar el plan de cuentas (Chart of Accounts) desde Zoho Books hacia la tabla Chart_Exp | `app/Console/Commands/Zoho/UpdateZohoChart.php` |
| `UpdateZohoModule` | `word:update-zoho-module {--organization_id= : ID de la organización específica} {--connection_id= : ID de la conexión Zoho específica} {--pause_at_every_step=2 : Segundos de pausa entre páginas (default: 2)}` | Importar productos de Zoho Books a DocuCenter | `app/Console/Commands/Zoho/UpdateZohoModule.php` |
| `UpdateZohoOrganizationIds` | `zoho:update-organization-ids {--connection-id= : ID específico de conexión a actualizar} {--dry-run : Mostrar qué se actualizaría sin hacer cambios} {--force : Forzar actualización aunque ya exista zoho_organization_id}` | Actualizar conexiones Zoho con el zoho_organization_id correcto desde la API | `app/Console/Commands/Zoho/UpdateZohoOrganizationIds.php` |
| `UpdateZohoStaging` | `word:update-zoho-staging {--organization_id= : ID de la organizacion especifica} {--connection_id= : ID de la conexion Zoho especifica} {--pause_at_every_step=2 : Segundos de pausa entre paginas (default: 2)}` | Descargar vendors, customers y productos de Zoho Books hacia las tablas _Imp (VendorJob, CustomerJob, ProductJob encadenados) | `app/Console/Commands/Zoho/UpdateZohoStaging.php` |


---

## 4. Comandos más usados

Estos son los comandos que un agente o un operador necesitará con más
frecuencia.

### 4.1 Diagnóstico

| Comando | Propósito |
|---------|-----------|
| `documentai:verify` | Verificar la configuración de Google Document AI |
| `documentai:debug-ocr {--document=}` | Depurar el proceso OCR paso a paso |
| `documentai:check-import-status {operation?}` | Verificar el estado de una importación al Workbench |
| `trace:invoice-number-flow {--org-id=} {--user-id=}` | Trazar un campo desde el request hasta la BD |
| `find:purchase-tables {--org_id=}` | Localizar en qué BD están las tablas de compras |
| `check:purchase-details {--bill_number=}` | Verificar compras creadas por Zoho |
| `emails:diagnose-attachments {organization_id}` | Ver qué adjuntos tienen los emails del servidor |

### 4.2 Migraciones de esquema

| Comando | Propósito |
|---------|-----------|
| `db:add-column-to-organizations-table {table} {column} {type}` | Agregar columna a `organizations` |
| `db:add-index-to-organizations-table` | Agregar índice a una columna existente |
| `db:alter-column-type` | Cambiar el tipo de dato de una columna en **todas** las BD |
| `db:alter-increment {table} {column}` | Convertir una columna en autoincremental |
| `db:sync-source-columns` | Sincronizar las columnas `source_*_id` con sus UNIQUE |

> ⚠️ Estos comandos tocan **todas** las bases de datos de las organizaciones.
> Ejecuta primero con `--organization_id=` para validar el cambio en un solo
> tenant.

### 4.3 Mantenimiento

| Comando | Propósito |
|---------|-----------|
| `maintenance:clean-transactions --days=90` | Limpiar transacciones antiguas |
| `maintenance:clean-archives --days=90` | Limpiar archivos archivados |
| `maintenance:clean-notifications --days=30` | Limpiar notificaciones |
| `maintenance:add-parent-header-id-sales-header-imp` | Agregar `parent_header_id` a `Sales_Header_Imp` con backfill |
| `fe:backfill-generic-customer-by-branch` | Reasignar el cliente genérico por sucursal en las FE emitidas |
| `fe:backfill-payment-account-by-branch` | Reasignar la cuenta de pago por sucursal |

### 4.4 Integraciones

| Comando | Propósito |
|---------|-----------|
| `drive:authorize` | Autorizar acceso OAuth 2.0 a Google Drive |
| `emails:backup-to-drive` | Extraer emails leídos y subirlos a Drive |
| `emails:delete-no-backup` | Eliminar emails sin respaldo |
| `aloha:import-tenders` | Importar tenders de Aloha al GJE |
| `cloudbeds:auth --refresh-all` | Renovar los tokens de Cloudbeds |

---

> Siguiente: [06 - Controladores y rutas](06-controllers-rutas.md)