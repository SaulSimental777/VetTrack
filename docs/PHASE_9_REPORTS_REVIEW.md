# Revisión de Reportes y Excel — 1 de diciembre de 2026

Rama: `feature/fase-9-reportes-pdfs-legibilidad`. HEAD sin cambios: `798dfb6cd1778da48e16d80816e521687f566ac5`. Trabajo local sin staging, commit, push ni merge. Los cambios previos de Fase 9 permanecen en el árbol; este informe no atribuye todos ellos a esta corrección.

## Cambio remoto autorizado

Proyecto: `yugbrcyrztwksiewzuvy`.

Se añadió **un solo carácter `)`** a la definición existente de `private.report_rows(text,jsonb,integer,boolean)`. Cierra la condición OR de búsqueda por nombre de mascota de propietarios. El final del fragmento dinámico pasó de `||''%''))` a `||''%'')))`.

La ausencia de ese cierre producía `42601: syntax error at or near ORDER`, porque la consulta se ensamblaba dinámicamente para todas las fuentes. Era la causa común de los errores de exportación. No se reaplicó la migración ni se creó una nueva. No se modificaron otras funciones, tablas, datos, permisos ni políticas.

La operación comprobó una única coincidencia, un incremento de exactamente un carácter y coincidencia exacta con la definición esperada después. Comparó los metadatos de `pg_proc`, excepto el cuerpo, antes y después: propietario, ACL, configuración, seguridad y resto de atributos permanecieron iguales.

## Cambios locales

- `backend/services/reports.js`: lectura por lotes completos; enriquecimiento de columnas humanas; edades calculadas; fechas locales; resúmenes; historial sin JSON; filtro de vencimientos; movimientos separados por tipo real. Sin nuevas escrituras.
- `backend/services/report-presentation.js`: proyección explícita por reporte, etiquetas, fechas, estados, protección de costos y exclusión de identificadores técnicos/objetos.
- `backend/services/report-workbook.js`: título, clínica real consultada con el cliente JWT, periodo, generación, filtros, tabla, anchos, ajuste de texto, fechas Excel, moneda MXN, porcentajes, encabezado congelado y resumen/gráfica cuando aportan valor.
- `backend/services/report-evolution.js`: ocho indicadores calculados en backend, series diarias/semanales/mensuales y comparación con base cero segura. Una petición HTTP para la gráfica; sin devolver el conjunto completo al navegador.
- `backend/routes/reports.routes.js`: catálogo autorizado; evolución; preview de 25 filas; Excel completo con filtros, separado de la paginación visual. No acepta un Tenant suministrado por el cliente.
- `backend/services/report-catalog.js`: categorías y productos vendidos/utilizados por permisos existentes.
- `frontend/src/pages/ReportCenter.tsx` y `Reports.css`: controles compactos, fechas solo en Personalizado, gráfica, categorías, preview, indicadores y lotes vencidos/30/60/90 días. En móvil la gráfica y las tablas permiten desplazamiento interno para mantener legibilidad.
- `frontend/src/components/ExportExcelButton.tsx` y `.css`: alerta independiente mediante portal, sin alterar geometría de acciones; etiqueta del botón estable durante la descarga.
- `frontend/src/lib/report-periods.ts`: comparación equivalente según el periodo elegido.
- Pruebas actualizadas/agregadas en `backend/tests/reports*.test.js`, `frontend/tests/fixtures/reports-browser.cjs`, `frontend/tests/phase9-ui.cjs` y `frontend/tests/report-revision-ui.cjs`.
- Generador/verificador de artefactos reales: `backend/scripts/validate-report-revision.cjs`.

No se tocaron PDFs durante esta corrección. Los archivos PDF modificados que aparecen en Git ya pertenecían al trabajo previo de Fase 9.

## Verificación real y límites

Se ejecutaron únicamente lecturas después del arreglo puntual. Las RPC reales se probaron en transacciones READ ONLY con contexto `authenticated` de un administrador existente de TECVETE; no se generaron tokens ni usuarios.

Todas las 19 fuentes responden. Resultados sin filtros: propietarios 2, pacientes 1, citas 7, consultas 5, inventario 1, servicios 2, compras 2, pagos 2, proveedores 1, órdenes 5, usuarios 3, lotes 3, movimientos de consumo 0, diagnósticos 1, medicamentos 1, vacunas 1, desparasitaciones 0, estudios 1 y tratamientos 1. Expediente: 15 eventos. Lectura adicional de médicos: 1.

Se probaron búsquedas reales y exportaciones RPC con periodo noviembre de 2026. Los filtros de fecha se respetan, incluidos resultados vacíos. Los listados de catálogo actuales no reciben indebidamente el periodo de actividad. No se reconstruyeron fechas históricas de pacientes. Los dos pagos reales tienen monto cero: ingresos de $0.00 es un resultado real, no un error ni una cifra sustituida.

La prueba real termina en la RPC. El procesamiento de esos resultados reales y los 38 Excel se validaron localmente. Las capturas de Reportes renderizan una copia de las respuestas reales; su autenticación y transporte se aíslan en un navegador automatizado. Las capturas de botones de otros módulos usan sus fixtures automatizados. **No equivalen a una prueba completa de descarga desde la sesión habitual del usuario. Esa comprobación manual sigue pendiente.** No se afirma un HTTP 200 real del backend con una sesión que no se ha podido observar.

Las pruebas de permisos/aislamiento HTTP usan dobles de prueba, con dos contextos de Tenant, permisos independientes, bloqueo de Superadmin y rechazo de `id_veterinaria` del cliente. No se crearon fixtures persistentes en Supabase.

## Resultados

- Backend completo: **313/313** pruebas; después del ajuste de estado vacío, las **13/13** pruebas de reportes y HTTP volvieron a pasar.
- Frontend lint: **PASS**.
- Frontend build: **PASS**, 112 módulos.
- `git diff --check`: **PASS**; Git solo avisa de normalización LF/CRLF en archivos anteriores.
- Smoke Phase 9: **112** comprobaciones de viewport, acciones, permisos y formularios: **PASS**.
- Smoke Final UX: **PASS**; incluye reportes, roles y flujos existentes con mocks automatizados.
- Render de reportes con snapshot real: **PASS** en 1920×1080, 1536×864, 1366×768, 1280×720, 1024×768, 820×1180, 768×1024 y 390×844, sin overflow global.
- Error simulado de Excel: alerta independiente y rectángulos de botones iguales antes/después: **PASS**.
- **38 XLSX** generados con respuestas reales y abiertos con ExcelJS: **PASS**. La tanda también se abrió con el lector independiente openpyxl. Incluye Propietarios, Pacientes, Citas, Consultas, Expediente, Inventario, Compras, Pagos y Órdenes. Se comprobaron ausencia de JSON/UUID internos, columnas, anchos y encabezado congelado.

## Artefactos locales fuera de Git

Últimos Excel y datos de render: `C:\Users\THINKP~1\AppData\Local\Temp\vettrack-real-reports-H4UTvZ`.

Capturas finales: `C:\Users\THINKP~1\AppData\Local\Temp\vettrack-phase9-browser-OWBjkk`.

Contienen datos clínicos de revisión; no se añadieron al repositorio. Los scripts de pruebas no contienen claves ni tokens reales. Todos los procesos de los navegadores de prueba y sus servidores Vite finalizaron al terminar cada prueba.

No se requiere ni se ha aplicado otro cambio persistente en Supabase para estos ajustes locales. No se ha escrito en `companero` ni modificado `main`.

## Git status final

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
?? backend/scripts/validate-report-revision.cjs
?? backend/services/clinical-pdf-v3-sections.js
?? backend/services/clinical-pdf-v3.js
?? backend/services/report-catalog.js
?? backend/services/report-evolution.js
?? backend/services/report-presentation.js
?? backend/services/report-workbook.js
?? backend/services/reports.js
?? backend/services/workbook-chart.js
?? backend/tests/clinical-pdf-v3.test.js
?? backend/tests/reports-http.test.js
?? backend/tests/reports.test.js
?? docs/PHASE_9_LOCAL_REVIEW.md
?? docs/PHASE_9_REPORTS_REVIEW.md
?? frontend/src/components/ExportExcelButton.css
?? frontend/src/components/ExportExcelButton.tsx
?? frontend/src/lib/report-periods.ts
?? frontend/src/pages/ReportCenter.tsx
?? frontend/src/pages/Reports.css
?? frontend/src/styles/
?? frontend/tests/fixtures/reports-browser.cjs
?? frontend/tests/phase9-ui.cjs
?? frontend/tests/report-revision-ui.cjs
?? supabase/migrations/20261130090925_reports_exports_clinical_documents.sql
?? supabase/tests/phase9_reports.sql
```

Galería local de las 18 capturas: C:\Users\THINKP~1\AppData\Local\Temp\vettrack-phase9-browser-OWBjkk\index.html
