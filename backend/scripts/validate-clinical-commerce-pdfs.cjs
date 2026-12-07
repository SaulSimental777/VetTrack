// Render/export synthetic local SQL evidence only. Never contacts Supabase.
const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),assert=require('node:assert/strict')
const {pathToFileURL}=require('node:url'),{generateClinicalPDF}=require('../services/clinical-pdf'),{consultationNote}=require('../services/consultation-note-v6')
async function main(){
 const [snapshot,tools]=process.argv.slice(2),actual=JSON.parse(fs.readFileSync(snapshot,'utf8'))
 const canvas=require(path.join(tools,'node_modules/@napi-rs/canvas'));Object.assign(globalThis,{DOMMatrix:canvas.DOMMatrix,ImageData:canvas.ImageData,Path2D:canvas.Path2D})
 const pdfjs=await import(pathToFileURL(path.join(tools,'node_modules/pdfjs-dist/legacy/build/pdf.mjs')).href)
 class CanvasFactory{getNoAlphaContext(c){return c.getContext('2d',{alpha:false})}create(w,h){const c=canvas.createCanvas(w,h);return{canvas:c,context:c.getContext('2d')}}reset(t,w,h){t.canvas.width=w;t.canvas.height=h}destroy(t){t.canvas.width=0;t.canvas.height=0;t.canvas=null;t.context=null}}
 const output=fs.mkdtempSync(path.join(os.tmpdir(),'vettrack-commerce-pdfs-')),results=[]
 const normal=structuredClone(actual);normal.contenido.vacunas=[];normal.contenido.desparasitaciones=[];normal.contenido.receta.detalles=normal.contenido.receta.detalles.slice(0,1)
 const sparse=structuredClone(actual);sparse.contenido={pdf_version:6,contexto:actual.contenido.contexto,consulta:{fecha_inicio:actual.contenido.consulta.fecha_inicio}}
 const long=structuredClone(actual);long.contenido.receta.detalles=Array.from({length:12},(_,i)=>({...actual.contenido.receta.detalles[0],nombre_medicamento:'Medicamento completo '+(i+1)+' '+ 'Nombre extenso '.repeat(12),indicaciones:'Instrucciones médicas completas, sin resumir. '.repeat(40)}))
 const parse=bytes=>pdfjs.getDocument({data:new Uint8Array(bytes),isEvalSupported:false,CanvasFactory,standardFontDataUrl:path.join(tools,'node_modules/pdfjs-dist/standard_fonts').replaceAll(path.sep,'/')+'/'}).promise
 for(const [name,document] of [['postgres_v6',actual],['normal',normal],['sparse',sparse],['long_blocks',long]]){
  const before=JSON.stringify(document),bytes=await generateClinicalPDF(document),loaded=await parse(bytes);assert.equal(JSON.stringify(document),before);fs.writeFileSync(path.join(output,name+'.pdf'),bytes)
  let full='',signatures=0,tableHeaders=0
  for(let n=1;n<=loaded.numPages;n++){
   const page=await loaded.getPage(n),items=(await page.getTextContent()).items.filter(x=>x.str?.trim()),text=items.map(x=>x.str).join('\n');full+=text+'\n'
   if(items.some(x=>x.str==='Dosis'))tableHeaders++;
   assert.ok(items.length>4);assert.ok(text.includes('Página '+n+' de '+loaded.numPages));if(items.some(x=>x.str==='Firma')){signatures++;assert.equal(n,loaded.numPages)}
   for(const item of items){assert.ok(item.transform[4]>=31&&item.transform[4]+item.width<=582,'Horizontal bounds: '+item.str);assert.ok(item.transform[5]>=10&&item.transform[5]<=781,'Vertical bounds: '+item.str)}
   const viewport=page.getViewport({scale:1.25}),image=canvas.createCanvas(Math.ceil(viewport.width),Math.ceil(viewport.height));await page.render({canvasContext:image.getContext('2d'),viewport}).promise;fs.writeFileSync(path.join(output,name+'_p'+n+'.png'),image.toBuffer('image/png'))
  }
  if(document.contenido.pdf_medication_layout==='table_v1'&&name==='long_blocks')assert.ok(tableHeaders>1,'Medication table repeats column headers across pages');
  assert.equal(signatures,1);assert.ok(!full.includes('EXCLUDED_'));for(const label of ['Motivo de consulta','Signos vitales','Tratamientos','Pronóstico','Principio activo','Cantidad','precio_unitario','Orden de cobro','Dosis / Frecuencia'])assert.equal(full.includes(label),false,label)
  const view=consultationNote(document),normalized=full.replace(/\s/g,'')
  for(const value of [view.instructions,view.nextDate,...view.diagnoses.map(d=>d.description),...view.vaccines,...view.dewormings,...view.medications.flatMap(m=>[m.name,m.presentation,m.dose,m.frequency,m.duration,m.route,m.instructions])].filter(Boolean))assert.ok(normalized.includes(value.replace(/\s/g,'')),'Full selected text: '+value.slice(0,90))
  if(view.medications.length)for(const label of ['Medicamento','Dosis','Frecuencia'])assert.ok(full.includes(label),'Medication table heading '+label);
  if(!view.vaccines.length)assert.ok(!full.includes('Vacunación aplicada'));if(!view.medications.length)assert.ok(!full.includes('Medicamento 1'))
  if(['normal','sparse'].includes(name))assert.equal(loaded.numPages,1,'normal/sparse notes should fit one page');if(name==='long_blocks')assert.ok(loaded.numPages>1)
  results.push({name,pages:loaded.numPages,medications:view.medications.length});await loaded.cleanup()
 }
 const receipt=JSON.parse(fs.readFileSync(path.join(path.dirname(snapshot),'sql-receipt.json'),'utf8')),bytes=await require('../services/payment-receipt').generateReceipt(receipt),loaded=await parse(bytes)
 const page=await loaded.getPage(1),text=(await page.getTextContent()).items.map(x=>x.str||'').join(' ')
 assert.ok(text.includes('Recibo de pago'));assert.ok(text.includes('Cliente opcional'));assert.ok(text.includes('Gasas vendibles'));assert.ok(!text.includes('Paciente:'));assert.ok(!text.includes('Propietario:'));assert.ok(text.includes('3 USD'));assert.ok(text.includes('50.00'));assert.ok(text.includes('10.00'))
 fs.writeFileSync(path.join(output,'standalone_receipt.pdf'),bytes);results.push({name:'standalone_receipt',pages:loaded.numPages});await loaded.cleanup()
 fs.writeFileSync(path.join(output,'validation.json'),JSON.stringify(results,null,2));console.log(JSON.stringify({output,results},null,2))
}
main().catch(error=>{console.error(error.stack);process.exitCode=1})
