# Nota única de Consulta — revisión local

Rama: `feature/fase-9-reportes-pdfs-legibilidad`. Cambios locales, sin commit, push ni merge. Proyecto de referencia: `yugbrcyrztwksiewzuvy`.

## Estado de aplicación

**La implementación local está preparada. El cambio SQL NO está aplicado.** El Supabase real todavía conserva su cierre anterior que crea los cuatro tipos de snapshots y filtra los productos por `entregar`. No se afirma que la nueva generación ni el envío de todos los medicamentos estén activos en producción.

Para activar el flujo futuro se debe revisar y aplicar únicamente:

`supabase/migrations/20261201090000_single_consultation_note.sql`

La migración sustituye dos funciones existentes, sin cambiar tablas, RLS, permisos ni datos históricos:

- `private.cl_finish(uuid)`: conserva autorización, bloqueo, validaciones clínicas, finalización, actualización de cita/servicios e idempotencia; crea la orden interna y solo el snapshot `nota_consulta`. Los tratamientos, recetas/detalles, estudios, adjuntos y demás registros siguen existiendo.
- `private.phase9_document_style()`: congela `pdf_version=4`, fecha de nacimiento del paciente y dirección del propietario exclusivamente en notas nuevas. Conserva correo de clínica y la integración con el trigger anterior que captura el logo.

`CREATE OR REPLACE` conserva propietario y privilegios existentes de las funciones, según [PostgreSQL](https://www.postgresql.org/docs/current/sql-createfunction.html). Se mantienen `SECURITY DEFINER`, `search_path` vacío y las guardas existentes. No hay `GRANT`, `REVOKE` ni políticas nuevas.

Las migraciones anteriores, incluida `20261130090925_reports_exports_clinical_documents.sql`, permanecen intactas.

## Presentación nueva y documentos históricos

- Nuevo renderizador **v4** para `Nota de Consulta Veterinaria`.
- Las versiones históricas sin versión, v2 y v3 conservan exactamente sus renderizadores y snapshots. No se reconstruyen con datos actuales al descargar.
- Express solo pre-renderiza la Nota al cerrar. Conserva metadatos históricos; no los borra.
- En la sección Documentos se muestra solo la Nota de la revisión actual. Los datos históricos no se eliminan; sus endpoints protegidos siguen disponibles para acceso archivado autorizado.
- Se retira el botón PDF de la orden de recepción. Se conservan revisión de pago, entregas físicas y procesamiento de orden.

## Diseño de la Nota

Referencia visual utilizada: imagen adjunta del usuario, sin copiar sus nombres, cédula, logo ni contenido clínico.

Encabezado compacto en dos columnas: identidad de clínica y propietario/paciente. Logo real con `fit`, sin estirar ni recortar; sin logo se utiliza identidad tipográfica. Título discreto, separador y encabezados suaves sin iconos decorativos.

Contenido: motivo, observaciones reales cuando existen, tabla de seis signos vitales, diagnósticos en su orden y clasificación registrados, tabla con todos los medicamentos, indicaciones generales y pie con fecha real de inicio de consulta, nombre del médico, cédula disponible y línea de firma. No se generó firma falsa. No había firma en los snapshots utilizados para revisión.

La edad se calcula con la fecha de nacimiento congelada y la fecha de consulta; se omite si no existe nacimiento. No se infiere del aspecto del paciente ni se guarda edad persistente.

Se excluyen anamnesis, exploración física, estudios y adjuntos, próxima cita, JSON, UUID, IDs internos, bloques administrativos y sellos/advertencias decorativas. Los datos excluidos del PDF continúan en consulta/expediente/historial.

Las secciones vacías se omiten; las celdas opcionales usan `—`. No se usa anamnesis para completar observaciones faltantes. Tipografía de texto de 10 pt y medicamentos de 9.5 pt, sin reducirla para forzar una página.

La paginación reserva encabezados y líneas de contenido, repite cabeceras de tablas y mantiene filas juntas cuando caben en una página. Una celda extraordinariamente extensa puede continuar en varias páginas para conservar todo su texto. El pie de firma comparte página con contenido clínico.

## Orden interna de recepción

La nueva proyección SQL incluye propietario, paciente, consulta/revisión, servicios, subtotal y todos los medicamentos estructurados con nombre, concentración, presentación y cantidad. No duplica captura ni incluye dosis, diagnósticos, anamnesis, exploración, estudios o indicaciones clínicas extensas.

La inclusión automática de medicamentos **no descuenta existencias** ni cambia `entregar`. La bandera y las restricciones actuales siguen controlando la entrega física desde inventario. No se amplían permisos ni se permite entregar productos controlados mediante este cambio.

Las órdenes históricas no se rellenan retroactivamente con nuevos productos. El comportamiento nuevo corresponde a cierres futuros tras aplicar el SQL.

## Pruebas y alcance real

- Backend completo: **318/318**. Pruebas de clínica/v4 repetidas después de ajustes del renderizador: **18/18**.
- Frontend lint y build: **PASS**.
- `git diff --check`: **PASS**; solo avisos previos de normalización LF/CRLF.
- Navegador clínico: **PASS** para evaluación/diagnósticos/tratamientos, receta múltiple, guardado simulado, servicio adicional, cierre con un PDF, expediente, privacidad de recepción, entrega física y guardas.
- Navegador de Documentos/orden: **PASS** en escritorio y móvil; una descarga de Nota, ningún PDF de orden, servicios y medicamentos con cantidad/presentación, orden sin medicamentos y acciones de pago/entrega conservadas.
- Parser PostgreSQL y parser PL/pgSQL: **PASS** para migración, los dos cuerpos de función y bloque DO de la prueba.
- `supabase/tests/single_consultation_note.sql`: **preparada, no ejecutada**. Todo queda en una transacción terminada en `ROLLBACK`; comprueba un único documento v4, orden con/sin medicamentos, proyección mínima, registros conservados, reintentos sin duplicados y ausencia de movimientos de stock.

Supabase solo se consultó en lectura. Se obtuvieron snapshots con las RPC protegidas usando contexto autenticado existente y se descargó el logo real autorizado con una herramienta de lectura de Storage. No se cerraron consultas ni se crearon datos reales para probar estilos. No se imprimieron credenciales ni se modificó `.env`.

Los PDF principales se renderizaron localmente desde copias de snapshots reales de TECVETE. El cambio a versión 4 en esas copias es una vista previa, no una modificación de los documentos históricos. El logo JPG proviene de Storage. La variante PNG conserva el mismo logo con márgenes transparentes para probar proporción no cuadrada; no sustituye la identidad en Supabase.

Solo se encontraron snapshots reales con cero o un medicamento. Para verificar dos medicamentos, ocho medicamentos y contenido excepcionalmente largo se usan casos **PRUEBA**, claramente sintéticos y sin nombres/cédulas de profesionales reales. No se agregan medicamentos ficticios a la consulta de un paciente real.

Los navegadores usan autenticación/transporte simulados y proyecciones del flujo propuesto. Las capturas no prueban que el nuevo SQL esté aplicado en Supabase ni sustituyen una prueba posterior de cierre real autorizada.

## Archivos de esta tarea

Producción:

- `backend/controllers/clinical.controller.js`
- `backend/services/clinical-pdf.js`
- `backend/services/clinical-pdf-v4.js`
- `backend/services/consultation-note.js`
- `frontend/src/pages/Clinica.tsx` — únicamente sección Documentos y texto de estado.
- `frontend/src/pages/OrdenesRecepcion.tsx`
- `frontend/src/lib/clinical.ts` — campos opcionales de presentación/concentración.

Pruebas, herramientas y revisión:

- `backend/tests/clinical.test.js`
- `backend/tests/clinical-pdf-v4.test.js`
- `backend/scripts/read-note-logo.cjs`
- `backend/scripts/validate-consultation-note.cjs`
- `frontend/tests/clinical-ui.cjs`
- `frontend/tests/consultation-documents-ui.cjs`
- `supabase/migrations/20261201090000_single_consultation_note.sql`
- `supabase/tests/single_consultation_note.sql`
- Este informe.

No se tocaron Reportes, Excel, Inicio, sidebar, formularios clínicos, reglas de inventario ni almacenamiento de estudios. Los otros cambios que muestra Git ya estaban presentes antes de esta tarea.

## Artefactos fuera de Git

PDF, imágenes y resultados de validación:

`C:\Users\THINKP~1\AppData\Local\Temp\vettrack-note-v4-fJOJWf`

Capturas de Documentos y recepción:

`C:\Users\THINKP~1\AppData\Local\Temp\vettrack-phase9-browser-PrUkU7`

No se subieron datos clínicos ni imágenes al repositorio. Los procesos locales de pruebas terminaron al finalizar.


## Subsequent authorized verification (2026-12-02)

The initial review above is historical. After approval, only the patient/owner JOIN in remote private.phase9_document_style() was corrected. The local SQL now matches that correction; private.cl_finish and function ACLs were unchanged.

A real Supabase transaction tested authenticated finalization with temperature 38.66, two medications (entregar true/false), and a second case without medications. Both produced only nota_consulta version 4 and an internal reception order, completed the appointment, preserved anamnesis/examination and passed idempotence without inventory movements. The transaction ended with ROLLBACK. Historical document count remained 31 and the content fingerprint was unchanged; no test tenant remained. This verified database records, not browser PDF rendering.

The clinical form now aligns temperature min with step 0.01; weight keeps its existing three-decimal precision and heart/respiratory rates remain integers. The closing modal names the single note and removes the obsolete simple-prescription PDF warning. Reception separates explicitly non-deliverable prescriptions from physical delivery requests.

Local verification: backend 321/321, frontend lint and build passed, browser regression accepted 38.2 and 38.66, and git diff --check passed with line-ending notices.
