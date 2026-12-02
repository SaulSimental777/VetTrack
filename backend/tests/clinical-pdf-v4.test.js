const test=require('node:test'),assert=require('node:assert/strict')
const {generateClinicalPDF}=require('../services/clinical-pdf')
const {consultationNote,age}=require('../services/consultation-note')
const {sample}=require('../scripts/validate-phase7-pdfs.cjs')
const note=()=>{const d=sample('nota_consulta');d.contenido.pdf_version=4;return d}
test('v4 projection includes actual observations, six vital signs and every medication without technical fields',()=>{
 const d=note(),c=d.contenido.consulta;c.observaciones='Observación final';c.anamnesis='EXCLUDED_ANAMNESIS';c.exploracion_fisica='EXCLUDED_EXAM';c.mucosas='Rosadas';c.trc='2 s'
 d.contenido.receta.detalles.push({...d.contenido.receta.detalles[0],nombre_medicamento:'Segundo medicamento'})
 const before=JSON.stringify(d),view=consultationNote(d),text=JSON.stringify(view)
 assert.equal(view.observations,'Observación final');assert.equal(view.medications.length,2);assert.equal(view.vitals.length,6)
 assert.ok(!text.includes('EXCLUDED_'));assert.ok(!text.includes('id_consulta'));assert.equal(JSON.stringify(d),before)
})
test('v4 never substitutes anamnesis for missing observations and supports missing optional sections',async()=>{
 const d=note();d.contenido={pdf_version:4,contexto:{},consulta:{fecha_inicio:d.creado_en,anamnesis:'Not printed'}}
 assert.equal(consultationNote(d).observations,'');const b=await generateClinicalPDF(d);assert.equal(b.subarray(0,4).toString(),'%PDF')
})
test('v4 renders many medications without changing the frozen source or clinical records',async()=>{
 const d=note();d.contenido.receta.detalles=Array.from({length:30},(_,i)=>({...d.contenido.receta.detalles[0],nombre_medicamento:'Medicamento '+i,indicaciones:'Texto de prueba '.repeat(35)}))
 const before=JSON.stringify(d),buffer=await generateClinicalPDF(d);assert.ok(buffer.length>10000);assert.equal(JSON.stringify(d),before)
})
test('v4 rejects other document types while legacy formats remain dispatchable',async()=>{
 const d=note();d.tipo='plan_tratamiento';await assert.rejects(()=>generateClinicalPDF(d))
 d.contenido.pdf_version=3;assert.equal((await generateClinicalPDF(d)).subarray(0,4).toString(),'%PDF')
})
test('age is calculated at consultation time, never fabricated without a birth date',()=>{
 assert.equal(age(null,'2026-12-01T20:00:00Z'),'');assert.equal(age('2023-12-02','2026-12-01T20:00:00Z'),'2 años');assert.equal(age('2026-11-01','2026-12-01T20:00:00Z'),'1 mes')
})
