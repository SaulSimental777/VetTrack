const { test } = require('node:test')
const assert = require('node:assert/strict')
const { consultationNote } = require('../services/consultation-note-v6')
const { generateClinicalPDF } = require('../services/clinical-pdf')
const { receiptLines } = require('../services/payment-receipt')
const source = () => ({ tipo: 'nota_consulta', creado_en: '2026-12-05T18:00:00Z', contenido: { pdf_version: 6, contexto: { clinica: { nombre: 'Clínica de prueba' }, medico: { nombre: 'MVZ Ejemplo', cedula_profesional: '12345678' }, propietario: { nombre: 'Propietario' }, paciente: { nombre: 'Paciente', especie: 'Perro', raza: 'Mestizo', sexo: 'Macho' } }, consulta: { id_consulta: 'consultation', peso: 10, motivo_consulta: 'EXCLUIR_MOTIVO', anamnesis: 'EXCLUIR_ANAMNESIS', exploracion_fisica: 'EXCLUIR_EXPLORACION', observaciones: 'EXCLUIR_OBSERVACIONES', temperatura: 40, pronostico: 'EXCLUIR_PRONOSTICO', indicaciones: 'Cuidados completos registrados', proxima_cita: '2026-12-20' }, diagnosticos: [{ tipo: 'definitivo', descripcion: 'Diagnóstico registrado' }], tratamientos: [{ descripcion: 'EXCLUIR_TRATAMIENTO' }], estudios: [{ resultado: 'EXCLUIR_ESTUDIO' }], receta: { indicaciones: 'EXCLUIR_CABECERA', detalles: [{ nombre_medicamento: 'Medicamento completo', concentracion: '10 mg', presentacion: 'Tableta', dosis: '1 tableta', frecuencia: 'Cada 24 horas', duracion: '3 días', via_administracion: 'Oral', indicaciones: 'Administrar con alimento sin resumir', principio_activo: 'EXCLUIR_PRINCIPIO', cantidad: 98765 }] }, vacunas: [{ nombre: 'Vacuna de hoy', registro_tipo: 'aplicacion', id_consulta: 'consultation', fecha_aplicacion: '2026-12-05' }, { nombre: 'EXCLUIR_ANTECEDENTE', registro_tipo: 'antecedente', id_consulta: null }], desparasitaciones: [{ producto: 'Producto del propietario', registro_tipo: 'aplicacion', id_consulta: 'consultation' }] } })
test('v6 projects only owner instructions and current prevention, excluding technical clinical sections', () => {
  const data = source(), frozen = JSON.stringify(data), note = consultationNote(data), text = JSON.stringify(note)
  for (const excluded of ['EXCLUIR_', '98765', 'vitals', 'reason', 'prognosis', 'treatments']) assert.equal(text.includes(excluded), false, excluded)
  for (const included of ['Diagnóstico registrado', 'Cuidados completos registrados', 'Medicamento completo', '10 mg', 'Tableta', '1 tableta', 'Cada 24 horas', '3 días', 'Oral', 'Administrar con alimento sin resumir', 'Vacuna de hoy', 'Producto del propietario', '2026-12-20']) assert.equal(text.includes(included), true, included)
  assert.equal(JSON.stringify(data), frozen)
})
test('v6 long medicine blocks paginate without summarizing or changing previous versions', async () => {
  const data = source(); data.contenido.receta.detalles = Array.from({ length: 12 }, (_, i) => ({ ...data.contenido.receta.detalles[0], nombre_medicamento: 'Medicamento largo ' + i + ' '.repeat(1) + 'Nombre completo '.repeat(20), indicaciones: 'Texto completo del médico. '.repeat(130) }))
  const frozen = JSON.stringify(data), bytes = await generateClinicalPDF(data)
  assert.equal(bytes.subarray(0, 5).toString(), '%PDF-'); assert.ok((bytes.toString('latin1').match(/\/Type \/Page\b/g) || []).length > 2)
  assert.equal(JSON.stringify(data), frozen)
  assert.throws(() => consultationNote({ ...data, contenido: { ...data.contenido, pdf_version: 5 } }), /Formato/)
})

test('new v6 medication table uses a frozen layout marker and preserves legacy v6 blocks',async()=>{
 const data=source();data.contenido.pdf_medication_layout='table_v1';data.contenido.receta.detalles=Array.from({length:8},(_,i)=>({...data.contenido.receta.detalles[0],nombre_medicamento:'Medicamento '+i,indicaciones:'Texto íntegro multilínea\n'.repeat(60)}))
 const before=JSON.stringify(data),bytes=await generateClinicalPDF(data);assert.equal(JSON.stringify(data),before);assert.ok((bytes.toString('latin1').match(/\/Type \/Page\b/g)||[]).length>1)
 const historical=source();assert.equal(historical.contenido.pdf_medication_layout,undefined);assert.equal((await generateClinicalPDF(historical)).subarray(0,5).toString(),'%PDF-')
})
test('standalone receipt has no invented patient/owner and includes frozen sold lines', () => {
  const lines = receiptLines({ tipo: 'venta', id_pago: 'payment', fecha_pago: '2026-12-05T18:00:00Z', monto: 100, productos_adicionales: [{ nombre: 'Caja vendida', cantidad: 1, subtotal: 100 }] }).join('\n')
  assert.ok(lines.includes('Venta de mostrador')); assert.ok(lines.includes('Caja vendida')); assert.equal(lines.includes('Propietario:'), false); assert.equal(lines.includes('Paciente:'), false)
})
