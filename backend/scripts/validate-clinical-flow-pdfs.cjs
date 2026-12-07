// Uses the actual snapshot emitted by the disposable PostgreSQL integration suite.
// Extra cases are explicitly synthetic pagination/omission fixtures. No remote I/O.
const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),assert=require('node:assert/strict')
const {pathToFileURL}=require('node:url')
const {generateClinicalPDF}=require('../services/clinical-pdf')
const {consultationNote}=require('../services/consultation-note-v5')
async function main(){
 const [snapshot,tools]=process.argv.slice(2),actual=JSON.parse(fs.readFileSync(snapshot,'utf8'))
 const canvas=require(path.join(tools,'node_modules/@napi-rs/canvas'));Object.assign(globalThis,{DOMMatrix:canvas.DOMMatrix,ImageData:canvas.ImageData,Path2D:canvas.Path2D})
 const pdfjs=await import(pathToFileURL(path.join(tools,'node_modules/pdfjs-dist/legacy/build/pdf.mjs')).href)
 class CanvasFactory{getNoAlphaContext(c){return c.getContext('2d',{alpha:false})}create(w,h){const canvasObject=canvas.createCanvas(w,h);return{canvas:canvasObject,context:canvasObject.getContext('2d')}}reset(target,w,h){target.canvas.width=w;target.canvas.height=h}destroy(target){target.canvas.width=0;target.canvas.height=0;target.canvas=null;target.context=null}}
 const output=fs.mkdtempSync(path.join(os.tmpdir(),'vettrack-flow-pdfs-')),results=[]
 const short=structuredClone(actual),c=short.contenido;c.consulta.indicaciones='Cuidados para casa íntegros.';c.consulta.pronostico='Reservado, según evolución';c.consulta.proxima_cita='2030-01-14';c.consulta.anamnesis='EXCLUDED_ANAMNESIS';c.consulta.exploracion_fisica='EXCLUDED_EXAM';c.consulta.observaciones_administrativas='EXCLUDED_ADMIN';c.receta.indicaciones='EXCLUDED_RX_HEADER';c.estudios=[{nombre:'EXCLUDED_STUDY',resultado:'EXCLUDED_RESULT'}];c.vacunas.push({registro_tipo:'antecedente',nombre:'EXCLUDED_ANTECEDENT'})
 const sparse=structuredClone(short);sparse.contenido={pdf_version:5,contexto:c.contexto,consulta:{fecha_inicio:c.consulta.fecha_inicio,motivo_consulta:'Prueba breve automatizada.'}}
 const long=structuredClone(short);long.contenido.tratamientos=Array.from({length:4},(_,i)=>({descripcion:'Tratamiento íntegro '+(i+1),duracion:'Periodo registrado',indicaciones:'Texto clínico completo de prueba. '.repeat(25)}));long.contenido.receta.detalles=Array.from({length:12},(_,i)=>({...c.receta.detalles[0],nombre_medicamento:'Medicamento sintético '+(i+1),indicaciones:'Indicación específica íntegra. '.repeat(20)}))
 for(const [name,document] of [['postgres_snapshot',actual],['synthetic_selected_sections',short],['synthetic_sparse',sparse],['synthetic_long',long]]){
  const before=JSON.stringify(document),bytes=await generateClinicalPDF(document),loaded=await pdfjs.getDocument({data:new Uint8Array(bytes),isEvalSupported:false,CanvasFactory,standardFontDataUrl:path.join(tools,'node_modules/pdfjs-dist/standard_fonts').replaceAll(path.sep,'/')+'/'}).promise
  assert.equal(JSON.stringify(document),before);fs.writeFileSync(path.join(output,name+'.pdf'),bytes)
  let full='',signatures=0
  for(let n=1;n<=loaded.numPages;n++){
   const page=await loaded.getPage(n),items=(await page.getTextContent()).items.filter(x=>x.str?.trim()),text=items.map(x=>x.str).join('\n');full+=text+'\n'
   assert.ok(items.length>4,'No empty page');assert.ok(text.includes(`Página ${n} de ${loaded.numPages}`))
   if(items.some(x=>x.str==='Firma')){signatures++;assert.equal(n,loaded.numPages);assert.ok(items.some(x=>!/Firma|Médico Veterinario|Cédula|Página|Fecha de consulta/.test(x.str)))}
   for(const item of items){assert.ok(item.transform[4]>=31&&item.transform[4]+item.width<=582,'Horizontal bounds: '+item.str);assert.ok(item.transform[5]>=10&&item.transform[5]<=781,'Vertical bounds: '+item.str)}
   const viewport=page.getViewport({scale:1.25}),image=canvas.createCanvas(Math.ceil(viewport.width),Math.ceil(viewport.height));await page.render({canvasContext:image.getContext('2d'),viewport}).promise
   fs.writeFileSync(path.join(output,`${name}_p${n}.png`),image.toBuffer('image/png'));fs.writeFileSync(path.join(output,`${name}_p${n}.txt`),text)
  }
  assert.equal(signatures,1);assert.ok(!full.includes('EXCLUDED_'));assert.ok(!full.includes('Solicitud original'));assert.ok(!full.includes('Antecedente sin consulta'));assert.ok(!full.includes('precio_unitario'))
  const view=consultationNote(document),normalized=full.replace(/\s/g,'')
  for(const value of [view.reason,view.instructions,view.prognosis,view.nextDate,...view.diagnoses.map(d=>d.description),...view.treatments,...view.vaccines,...view.dewormings,...view.medications.flat()].filter(Boolean))assert.ok(normalized.includes(value.replace(/\s/g,'')),'Full selected content: '+value.slice(0,100))
  if(!view.vaccines.length)assert.ok(!full.includes('Vacunación aplicada'));if(!view.medications.length)assert.ok(!full.includes('Medicamentos prescritos'))
  if(name==='synthetic_sparse')assert.equal(loaded.numPages,1);if(name==='synthetic_long')assert.ok(loaded.numPages>1)
  results.push({name,pages:loaded.numPages,medications:view.medications.length,treatments:view.treatments.length});await loaded.cleanup()
 }
 const receiptFile=path.join(path.dirname(snapshot),'sql-receipt.json')
 if(fs.existsSync(receiptFile)){
  const receipt=JSON.parse(fs.readFileSync(receiptFile,'utf8')),bytes=await require('../services/payment-receipt').generateReceipt(receipt)
  fs.writeFileSync(path.join(output,'postgres_receipt.pdf'),bytes)
  const loaded=await pdfjs.getDocument({data:new Uint8Array(bytes),isEvalSupported:false,CanvasFactory,standardFontDataUrl:path.join(tools,'node_modules/pdfjs-dist/standard_fonts').replaceAll(path.sep,'/')+'/'}).promise
  const page=await loaded.getPage(1),text=(await page.getTextContent()).items.map(x=>x.str||'').join(' ')
  assert.match(text,/Recibo de pago/);assert.match(text,/30 USD/);assert.match(text,/570.00/);assert.match(text,/30.00/);assert.ok(!text.includes('Externo no vinculado'),'Declined line is not billed')
  const viewport=page.getViewport({scale:1.25}),image=canvas.createCanvas(Math.ceil(viewport.width),Math.ceil(viewport.height));await page.render({canvasContext:image.getContext('2d'),viewport}).promise;fs.writeFileSync(path.join(output,'postgres_receipt.png'),image.toBuffer('image/png'));results.push({name:'postgres_receipt',pages:loaded.numPages,total:receipt.monto});await loaded.cleanup()
 }
 fs.writeFileSync(path.join(output,'validation.json'),JSON.stringify(results,null,2));console.log(JSON.stringify({output,results},null,2))
}
main().catch(error=>{console.error(error.stack);process.exitCode=1})
