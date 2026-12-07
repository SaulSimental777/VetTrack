const test = require('node:test'), assert = require('node:assert/strict')
const { consultationNote } = require('../services/consultation-note-v5')
const { generateClinicalPDF } = require('../services/clinical-pdf')
const { receiptLines } = require('../services/payment-receipt')
const { sample } = require('../scripts/validate-phase7-pdfs.cjs')
const note = () => {
  const doc = sample('nota_consulta'); doc.contenido.pdf_version = 5; doc.contenido.consulta.id_consulta = doc.id_consulta
  return doc
}
test('v5 selects complete clinical text and only current explicitly applied prevention', () => {
  const doc = note(), data = doc.contenido
  data.consulta.indicaciones = 'Cuidados para casa íntegros'; data.consulta.pronostico = 'Reservado, según evolución'
  data.consulta.anamnesis = 'EXCLUDED_ANAMNESIS'; data.consulta.exploracion_fisica = 'EXCLUDED_EXAM'; data.consulta.observaciones_administrativas = 'EXCLUDED_ADMIN'
  data.receta.indicaciones = 'EXCLUDED_RECIPE_HEADER'; data.estudios = [{ resultado: 'EXCLUDED_STUDY' }]
  data.diagnosticos = [{ tipo: 'presuntivo', descripcion: 'Texto primero\nCompleto' }, { tipo: 'definitivo', descripcion: 'Texto segundo íntegro' }]
  data.vacunas = [{ registro_tipo: 'antecedente', nombre: 'EXCLUDED_ANTECEDENT' }, { registro_tipo: 'aplicacion', id_consulta: doc.id_consulta, nombre: 'Vacuna aplicada', lote: 'Lote actual' }]
  data.desparasitaciones = [{ registro_tipo: 'aplicacion', id_consulta: doc.id_consulta, producto: 'Preventivo actual', dosis: 'Texto médico', fecha: '2026-12-03' }]
  const before = JSON.stringify(doc), view = consultationNote(doc), selected = JSON.stringify(view)
  assert.equal(view.diagnoses.length, 2); assert.equal(view.diagnoses[0].description, 'Texto primero\nCompleto'); assert.equal(view.treatments.length, 1)
  assert.equal(view.vaccines.length, 1); assert.equal(view.dewormings.length, 1); assert.equal(view.instructions, data.consulta.indicaciones); assert.equal(view.prognosis, data.consulta.pronostico)
  assert.ok(!selected.includes('EXCLUDED_')); assert.equal(JSON.stringify(doc), before)
})
test('v5 renders long treatments, all medications and empty optional sections without changing the source', async () => {
  const doc = note(); doc.contenido.tratamientos = Array.from({ length: 10 }, (_, i) => ({ descripcion: `Tratamiento ${i}`, indicaciones: 'Texto completo de prueba. '.repeat(100) }))
  doc.contenido.receta.detalles = Array.from({ length: 20 }, (_, i) => ({ ...doc.contenido.receta.detalles[0], nombre_medicamento: `Medicación ${i}`, indicaciones: 'Instrucción íntegra. '.repeat(40) }))
  const before = JSON.stringify(doc), bytes = await generateClinicalPDF(doc)
  assert.equal(bytes.subarray(0, 4).toString(), '%PDF'); assert.equal(JSON.stringify(doc), before)
  doc.contenido = { pdf_version: 5, consulta: { fecha_inicio: doc.creado_en }, contexto: {} }
  assert.equal((await generateClinicalPDF(doc)).subarray(0, 4).toString(), '%PDF')
})
test('receipt projection keeps received USD, frozen rate, MXN change and actual delivered lines', () => {
  const text = receiptLines({ id_pago: 'Test receipt', monto: 850, fecha_pago: '2026-12-03T20:00:00Z', metodo_pago: 'Efectivo', caja: { moneda_recibida: 'USD', monto_recibido: 50, tipo_cambio: 18.2, equivalente_mxn: 910, cambio_mxn: 60 }, productos: [{ nombre: 'EXCLUDED_DECLINED', estado_entrega: 'no_entregada' }, { nombre: 'Entregado', entregada: true, cantidad: 1, subtotal: 40 }] }).join('\n')
  assert.match(text, /50 USD/); assert.match(text, /18.2/); assert.match(text, /60.00/); assert.match(text, /Entregado/); assert.ok(!text.includes('EXCLUDED_'))
})
