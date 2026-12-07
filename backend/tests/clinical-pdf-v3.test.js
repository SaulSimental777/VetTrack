const test=require('node:test'),assert=require('node:assert/strict')
const {generateClinicalPDF}=require('../services/clinical-pdf')
const {sectionsFor}=require('../services/clinical-pdf-v3-sections')
const {sample}=require('../scripts/validate-phase7-pdfs.cjs')
test('v3 consultation note includes only approved clinical sections, omits next appointment and empty sections',()=>{
 const doc=sample('nota_consulta');doc.contenido.pdf_version=3
 const sections=sectionsFor(doc),text=JSON.stringify(sections)
 assert.ok(text.includes('SIGNOS VITALES'));assert.ok(!text.includes('Próxima cita'));assert.ok(!text.includes('VACUNACIÓN'));assert.ok(!text.includes('SERVICIOS'))
 const sparse={tipo:'nota_consulta',contenido:{consulta:{},diagnosticos:[],tratamientos:[]}}
 assert.deepEqual(sectionsFor(sparse),[])
})
test('v3 generates all document types and long prescriptions without altering snapshots',async()=>{
 for(const type of ['nota_consulta','receta_simple','plan_tratamiento','orden_recepcion']){
  const doc=sample(type,true);doc.contenido.pdf_version=3;const before=JSON.stringify(doc)
  const buffer=await generateClinicalPDF(doc);assert.equal(buffer.subarray(0,4).toString(),'%PDF');assert.equal(JSON.stringify(doc),before)
 }
})
