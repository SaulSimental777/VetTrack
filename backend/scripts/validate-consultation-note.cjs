// Generate local previews from real immutable snapshots plus explicitly marked
// synthetic cases for pagination. No database writes and no environment secrets.
const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),assert=require('node:assert/strict')
const {pathToFileURL}=require('node:url')
const {generateClinicalPDF}=require('../services/clinical-pdf')
const {consultationNote}=require('../services/consultation-note')
let output
async function main(){
 const docs=JSON.parse(fs.readFileSync(process.argv[2],'utf8')),logoFile=process.argv[3],tools=process.argv[4]
 output=fs.mkdtempSync(path.join(os.tmpdir(),'vettrack-note-v4-'))
 const canvas=require(path.join(tools,'node_modules/@napi-rs/canvas'));Object.assign(globalThis,{DOMMatrix:canvas.DOMMatrix,ImageData:canvas.ImageData,Path2D:canvas.Path2D})
 const pdfjs=await import(pathToFileURL(path.join(tools,'node_modules/pdfjs-dist/legacy/build/pdf.mjs')).href)
 const real=structuredClone(docs.find(d=>d.contenido.receta?.detalles?.length));real.contenido.pdf_version=4
 const noRx=structuredClone(docs.find(d=>!d.contenido.receta?.detalles?.length));noRx.contenido.pdf_version=4
 const image=await canvas.loadImage(fs.readFileSync(logoFile)),pngCanvas=canvas.createCanvas(image.width+200,image.height)
 pngCanvas.getContext('2d').drawImage(image,100,0)
 const png=pngCanvas.toBuffer('image/png'),jpg=fs.readFileSync(logoFile)
 // PNG keeps transparent side margins and the actual logo unchanged; this is
 // an encoding/aspect-ratio test, not a replacement logo or a branding change.
 const synthetic={tipo:'nota_consulta',revision:1,creado_en:'2026-12-01T20:00:00Z',contenido:{pdf_version:4,contexto:{clinica:{nombre:'Clínica de prueba automatizada'},paciente:{nombre:'Paciente de prueba'},medico:{nombre:'Profesional de prueba'}},consulta:{fecha_inicio:'2026-12-01T20:00:00Z',motivo_consulta:'Caso automatizado. No corresponde a una consulta real.',observaciones:'Datos sintéticos exclusivamente para verificar la composición del PDF.',temperatura:38,frecuencia_cardiaca:90,frecuencia_respiratoria:20,mucosas:'Dato de prueba',trc:'Dato de prueba',peso:10,indicaciones:'Indicaciones de prueba. No constituyen instrucciones clínicas.'},diagnosticos:[{tipo:'definitivo',descripcion:'Diagnóstico de prueba'}],receta:{detalles:Array.from({length:2},(_,i)=>({nombre_medicamento:'Medicamento de prueba '+(i+1),principio_activo:'Principio de prueba',concentracion:'Concentración de prueba',presentacion:'Presentación de prueba',dosis:'Dosis de prueba',frecuencia:'Frecuencia de prueba',duracion:'Duración de prueba',via_administracion:'Vía de prueba',cantidad:i+1,indicaciones:'Texto de prueba'}))}}}
 const sparse={tipo:'nota_consulta',revision:1,creado_en:synthetic.creado_en,contenido:{pdf_version:4,contexto:{clinica:{nombre:'Clínica de prueba automatizada'}},consulta:{fecha_inicio:synthetic.creado_en,motivo_consulta:'Prueba automatizada de campos opcionales vacíos.'}}}
 const variants=[['real_logo_jpg',real,jpg],['real_logo_png_transparente',real,png],['real_sin_logo',real,null],['real_sin_medicamentos',noRx,jpg],['PRUEBA_dos_medicamentos',synthetic,null],['PRUEBA_campos_opcionales',sparse,null]]
 const results=[]
 async function inspect(name,document,logo,render=true){
  const frozen=JSON.stringify(document),bytes=await generateClinicalPDF(document,{logoBuffer:logo});assert.equal(JSON.stringify(document),frozen)
  const loaded=await pdfjs.getDocument({data:new Uint8Array(bytes),isEvalSupported:false}).promise
  if(render){fs.writeFileSync(path.join(output,name+'.pdf'),bytes)}
  let full='',signatures=0
  for(let i=1;i<=loaded.numPages;i++){
   const page=await loaded.getPage(i),items=(await page.getTextContent()).items.filter(x=>x.str?.trim()),text=items.map(x=>x.str).join('\n');full+=text+'\n'
   assert.ok(items.length>3,'No blank pages');assert.ok(text.includes(`Página ${i} de ${loaded.numPages}`))
   if(items.some(x=>x.str==='Firma')){signatures++;assert.equal(i,loaded.numPages);assert.ok(items.some(x=>!/Firma|Médico Veterinario|Cédula|Página|Fecha de consulta/.test(x.str)))}
   for(const item of items){assert.ok(item.transform[4]>=31&&item.transform[4]+item.width<=582,'Horizontal bounds: '+item.str);assert.ok(item.transform[5]>=10&&item.transform[5]<=781,'Vertical bounds: '+item.str)}
   if(render){const viewport=page.getViewport({scale:1.5}),target=canvas.createCanvas(Math.ceil(viewport.width),Math.ceil(viewport.height));await page.render({canvasContext:target.getContext('2d'),viewport}).promise;fs.writeFileSync(path.join(output,`${name}_p${i}.png`),target.toBuffer('image/png'));fs.writeFileSync(path.join(output,`${name}_p${i}.txt`),text)}
  }
  assert.equal(signatures,1)
  assert.ok(!/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i.test(full),'No UUID')
  for(const forbidden of ['Anamnesis','EXPLORACIÓN FÍSICA','Estudios clínicos','IMPORTANTE','RETENIDA','id_consulta','archivo_adjunto'])assert.ok(!full.includes(forbidden),'Excluded: '+forbidden)
  const expected=consultationNote(document)
  for(const medication of expected.medications)assert.ok(full.replace(/\s/g,'').includes(medication[0].replace(/\s/g,'')),'All medications printed')
  if(!expected.medications.length)assert.ok(!full.includes('Medicamentos prescritos'))
  const pages=loaded.numPages;await loaded.cleanup();return {name,pages,bytes:bytes.length,medications:expected.medications.length}
 }
 for(const [name,doc,logo] of variants)results.push(await inspect(name,doc,logo))
 for(let count=8;count<=20;count++){
  const long=structuredClone(synthetic);long.contenido.receta.detalles=Array.from({length:count},(_,i)=>({...synthetic.contenido.receta.detalles[i%2],nombre_medicamento:'Medicamento de prueba '+(i+1)}))
  const result=await inspect('PRUEBA_dos_paginas',long,null,false)
  if(result.pages===2){results.push(await inspect('PRUEBA_dos_paginas',long,null));break}
  if(count===20)throw Error('Two-page fixture not found')
 }
 const oversized=structuredClone(synthetic);oversized.contenido.receta.detalles=oversized.contenido.receta.detalles.slice(0,1);oversized.contenido.receta.detalles[0].indicaciones='Texto de prueba de paginación. '.repeat(150)
 results.push(await inspect('PRUEBA_fila_extensa',oversized,null,false))
 fs.writeFileSync(path.join(output,'validation.json'),JSON.stringify(results,null,2));console.log(JSON.stringify({output,results},null,2))
}
main().catch(error=>{console.error('Output: '+output);console.error(error.stack);process.exitCode=1})
