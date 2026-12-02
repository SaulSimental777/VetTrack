# Fase 9: revisión local

> Este documento conserva el informe inicial anterior a la aplicación de SQL. Para el estado actual de Supabase, Reportes y Excel, consultar [PHASE_9_REPORTS_REVIEW.md](PHASE_9_REPORTS_REVIEW.md). La migración ya estaba aplicada al comenzar esa revisión.

Rama: `feature/fase-9-reportes-pdfs-legibilidad`.
Base aprobada: `798dfb6`. No se ha realizado commit, push, merge ni escritura remota.

## Implementación

- Centro de reportes con catálogo por áreas, periodos de semana/mes/30 días/año/personalizado, comparación opcional, una gráfica y vista previa paginada de 25 filas.
- Reportes de clientes/pacientes, citas, clínica, actividad médica, ingresos registrados, inventario y compras. Se mantienen los endpoints anteriores.
- Exportación `.xlsx` con ExcelJS: título, filtros, tabla, encabezado congelado, desglose, porcentajes de consultas por paciente y una gráfica nativa OOXML. JSZip incorpora la gráfica; no se generan macros ni enlaces externos.
- Exportación rápida en Propietarios, Pacientes, Citas, Consultas, Expediente, Órdenes de recepción, Servicios, Inventario, Proveedores, Compras, Pagos y Usuarios. No se agrega a Horarios ni Configuración. En Inventario se exporta el catálogo filtrado; las pestañas de movimientos/ventas y la vista de recepciones conservan sus flujos existentes.
- `reportes.exportar` es el único permiso nuevo. Administrador lo recibe; los demás roles requieren delegación. Exportar no concede permiso de lectura de otros módulos. Los costos requieren `compras.ver`; el consumo requiere `inventario.movimientos`. Superadmin queda excluido del acceso habitual a reportes de clínica.
- Los listados se recuperan por lotes completos, sin limitar el Excel a la página de la interfaz. Más de 100 000 filas produce un error explícito que solicita reducir filtros; no descarga un archivo incompleto. El periodo máximo es de 3 660 días.
- Los filtros y el origen de datos están en listas permitidas. La función privada verifica usuario, clínica activa, permiso de reporte/exportación y permiso del módulo; el Tenant procede del perfil autenticado. No acepta `id_veterinaria` del cliente. La API usa el cliente JWT del usuario.

## Datos y SQL pendiente

Migración nueva: `supabase/migrations/20261130090925_reports_exports_clinical_documents.sql`.

- Agrega `dueno.fecha_nacimiento` y `dueno.sexo`, opcionales y validados. La edad se calcula; no se almacena.
- Agrega fechas de registro a propietarios y pacientes. Las filas históricas quedan con fecha desconocida; el valor predeterminado aplica solamente a futuras altas.
- Agrega permiso y RPC de lectura de reportes. No cambia las políticas RLS existentes ni concede nuevos privilegios sobre tablas clínicas.
- Marca únicamente documentos nuevos con `pdf_version=3` y captura correo de la clínica. Los documentos históricos conservan sus versiones y snapshots.

**Migración preparada, no aplicada. Pruebas SQL preparadas, no ejecutadas.**

`supabase/tests/phase9_reports.sql` crea fixtures de Tenant A/B dentro de una transacción que termina en `ROLLBACK`. Comprueba aislamiento, exportación, búsqueda, rechazo de Tenant enviado por cliente y ausencia de exportación por defecto para recepción.

La migración, sus cuerpos PL/pgSQL, las 19 consultas SELECT completas y el archivo de pruebas se analizaron con el parser de PostgreSQL sin ejecutar SQL. Esa revisión no sustituye ejecutar las pruebas de integración después de aprobar la migración. No se creó una base local, no se utilizó Docker y no se modificó Supabase real.

Los nuevos campos y reportes requieren aplicar esta migración antes de probarlos contra datos reales. Las capturas y ejemplos actuales usan fixtures locales autorizados; no demuestran todavía la integración remota.

## Documentos y legibilidad

- PDF v3: nota de consulta, receta, plan de tratamiento y orden de recepción. Nombre/logo del snapshot, contacto, tipografía legible, color verde y firma agrupada con contenido.
- Nota sin próxima cita ni secciones opcionales vacías. Receta con tabla de medicamento/dosis/frecuencia/duración/indicaciones; conserva datos reales de presentación, vía y cantidad. No agrega advertencias ni vigencias inventadas. Continúan las validaciones de cédula y medicamentos del Grupo I.
- Los ejemplos cortos y mínimos caben en una página; los extensos conservan encabezados, márgenes y paginación.
- Ajuste moderado de labels, inputs, selects, placeholders y espacios en formularios. El sidebar, la navegación, Inicio y los flujos funcionales se conservan.

## Validación local

- Backend: 306 pruebas aprobadas, incluidas HTTP/permisos, exportación completa, archivos Excel con 0/1/1 200 filas, periodos y PDFs.
- Frontend lint y build aprobados.
- Navegador Fase 9: 112 comprobaciones en 1920×1080, 1536×864, 1366×768, 1280×720, 1024×768, 820×1180, 768×1024 y 390×844. Incluye formularios, vista previa, comparación y acciones de exportación.
- Regresión de clínica, consultas, inventario, pagos/reportes, plataforma y diseño global aprobada. El diseño global pasó 436 comprobaciones.
- ExcelJS leyó nuevamente los Excel; un lector independiente (openpyxl) reconoció sus tablas y gráficas nativas.
- PDF.js renderizó y verificó 19 variantes: mínimos, completos, extensos, varios medicamentos, nota sin medicamentos y con/sin logo de muestra. No se guardaron datos de prueba en Supabase.

## Ejemplos de revisión

Excel y PDFs: `C:\Users\THINKP~1\AppData\Local\Temp\vettrack-phase9-review-pwDpm6`.

- `pacientes.xlsx`, `citas.xlsx`, `inventario.xlsx`.
- `nota_consulta_corto_con_logo.pdf`, `receta_simple_corto_con_logo.pdf`.
- PNG de cada página y `validation.json` con los resultados.

Capturas: `C:\Users\THINKP~1\AppData\Local\Temp\vettrack-phase9-browser-Ir0Jdh`.

- `reportes-pacientes-comparacion-1536.png`, `reportes-pacientes-comparacion-390.png`.
- `propietarios-exportar.png`, `pacientes-exportar.png`.
- `consulta-formulario-antes.png`, `consulta-formulario-despues.png`.
- `propietario-formulario-antes.png`, `propietario-formulario-despues.png`, `propietario-formulario-mobile.png`.

“Antes/después” compara el mismo formulario con y sin las reglas nuevas de legibilidad. Los nombres, contactos y monograma de los documentos son fixtures de ejemplo, no identidad real de una clínica.

Regeneración: `node backend/scripts/validate-phase9-artifacts.cjs` requiere `PDF_TOOLS` apuntando a una instalación temporal de PDF.js y canvas. `node frontend/tests/phase9-ui.cjs` usa Chrome y APIs simuladas; nunca contacta Supabase.

## Archivos modificados

- `backend/controllers/duenos.controller.js`
- `backend/index.js`
- `backend/package-lock.json`
- `backend/package.json`
- `backend/routes/reports.routes.js`
- `backend/scripts/validate-phase9-artifacts.cjs`
- `backend/services/clinical-pdf-v3-sections.js`
- `backend/services/clinical-pdf-v3.js`
- `backend/services/clinical-pdf.js`
- `backend/services/report-catalog.js`
- `backend/services/reports.js`
- `backend/services/workbook-chart.js`
- `backend/tests/clinical-pdf-v3.test.js`
- `backend/tests/duenos.test.js`
- `backend/tests/reports-http.test.js`
- `backend/tests/reports.test.js`
- `docs/PHASE_9_LOCAL_REVIEW.md`
- `frontend/src/components/ExportExcelButton.css`
- `frontend/src/components/ExportExcelButton.tsx`
- `frontend/src/lib/report-periods.ts`
- `frontend/src/main.tsx`
- `frontend/src/pages/Citas.tsx`
- `frontend/src/pages/Clinica.tsx`
- `frontend/src/pages/Duenos.tsx`
- `frontend/src/pages/Expediente.tsx`
- `frontend/src/pages/FinalOperations.tsx`
- `frontend/src/pages/Inventario.tsx`
- `frontend/src/pages/OrdenesRecepcion.tsx`
- `frontend/src/pages/Pacientes.tsx`
- `frontend/src/pages/ReportCenter.tsx`
- `frontend/src/pages/Reports.css`
- `frontend/src/pages/Servicios.tsx`
- `frontend/src/pages/Usuarios.tsx`
- `frontend/src/styles/form-legibility.css`
- `frontend/tests/final-ux-ui.cjs`
- `frontend/tests/fixtures/reports-browser.cjs`
- `frontend/tests/global-ui.cjs`
- `frontend/tests/phase9-ui.cjs`
- `supabase/migrations/20261130090925_reports_exports_clinical_documents.sql`
- `supabase/tests/phase9_reports.sql`

## Estado Git final

`git diff --check`: aprobado. Todos los cambios permanecen sin staging. `main` sigue en `1a22a7d05c1da800e53d95eb1e2a5de961437dbc`; HEAD sigue en `798dfb6cd1778da48e16d80816e521687f566ac5`.

```text
 M backend/controllers/duenos.controller.js
 M backend/index.js
 M backend/package-lock.json
 M backend/package.json
 M backend/services/clinical-pdf.js
 M backend/tests/duenos.test.js
 M frontend/src/main.tsx
 M frontend/src/pages/Citas.tsx
 M frontend/src/pages/Clinica.tsx
 M frontend/src/pages/Duenos.tsx
 M frontend/src/pages/Expediente.tsx
 M frontend/src/pages/FinalOperations.tsx
 M frontend/src/pages/Inventario.tsx
 M frontend/src/pages/OrdenesRecepcion.tsx
 M frontend/src/pages/Pacientes.tsx
 M frontend/src/pages/Servicios.tsx
 M frontend/src/pages/Usuarios.tsx
 M frontend/tests/final-ux-ui.cjs
 M frontend/tests/global-ui.cjs
?? backend/routes/reports.routes.js
?? backend/scripts/validate-phase9-artifacts.cjs
?? backend/services/clinical-pdf-v3-sections.js
?? backend/services/clinical-pdf-v3.js
?? backend/services/report-catalog.js
?? backend/services/reports.js
?? backend/services/workbook-chart.js
?? backend/tests/clinical-pdf-v3.test.js
?? backend/tests/reports-http.test.js
?? backend/tests/reports.test.js
?? docs/PHASE_9_LOCAL_REVIEW.md
?? frontend/src/components/ExportExcelButton.css
?? frontend/src/components/ExportExcelButton.tsx
?? frontend/src/lib/report-periods.ts
?? frontend/src/pages/ReportCenter.tsx
?? frontend/src/pages/Reports.css
?? frontend/src/styles/
?? frontend/tests/fixtures/reports-browser.cjs
?? frontend/tests/phase9-ui.cjs
?? supabase/migrations/20261130090925_reports_exports_clinical_documents.sql
?? supabase/tests/phase9_reports.sql
```
