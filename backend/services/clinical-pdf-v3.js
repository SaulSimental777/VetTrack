const PDFDocument=require('pdfkit')
const fs=require('node:fs')
const {titles,validatePrescription}=require('./clinical-pdf-legacy')
const present=value=>value!==null&&value!==undefined&&String(value).trim()!==''
const money=value=>new Intl.NumberFormat('es-MX',{style:'currency',currency:'MXN'}).format(Number(value)||0)
const date=value=>{
 if(!value)return ''
 if(/^\d{4}-\d{2}-\d{2}$/.test(value))return value.split('-').reverse().join('/')
 return new Intl.DateTimeFormat('es-MX',{timeZone:'America/Tijuana',dateStyle:'medium',timeStyle:'short'}).format(new Date(value))
}
const { sectionsFor } = require('./clinical-pdf-v3-sections')
function generateClinicalPDFv3(document,{logoBuffer}={}){
 const title=document.tipo==='nota_consulta'?'NOTA DE CONSULTA VETERINARIA':titles[document.tipo],data=document.contenido
 if(!title||!data)throw Error('Documento clínico no válido.')
 if(document.tipo==='receta_simple')validatePrescription(data)
 return new Promise((resolve,reject)=>{
  const pdf=new PDFDocument({size:'LETTER',margins:{top:44,bottom:60,left:44,right:44},bufferPages:true,info:{Title:title,Author:'VetTrack',Creator:'VetTrack · documentos clínicos v3',CreationDate:new Date(document.creado_en),Subject:`Consulta ${document.id_consulta} · documento ${document.id_documento} · revisión ${document.revision}`}})
  const chunks=[];pdf.on('data',c=>chunks.push(c));pdf.on('error',reject);pdf.on('end',()=>resolve(Buffer.concat(chunks)))
  try{
   const normal=['C:/Windows/Fonts/arial.ttf','/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'].find(p=>fs.existsSync(p))
   const bold=['C:/Windows/Fonts/arialbd.ttf','/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'].find(p=>fs.existsSync(p))
   if(normal)pdf.registerFont('Body',normal);if(bold)pdf.registerFont('Strong',bold)
   const bodyFont=normal?'Body':'Helvetica',boldFont=bold?'Strong':'Helvetica-Bold'
   const ctx=document.tipo==='orden_recepcion'?data:data.contexto||{},clinic=ctx.clinica||{},patient=ctx.paciente||{},doctor=ctx.medico||{},consultation=data.consulta||{}
   const left=44,width=524,ink='#19352b',green='#176447',muted='#52665d',signatureHeight=86
   const setFont=(size=10,strong=false)=>pdf.font(strong?boldFont:bodyFont).fontSize(size)
   const wrap=(value,maxWidth=width,size=10,strong=false)=>{
    setFont(size,strong);const lines=[]
    for(const paragraph of String(value).replaceAll('\r','').split('\n')){
     if(!paragraph.trim()){lines.push('');continue}
     let line=''
     for(let word of paragraph.split(/\s+/)){
      while(pdf.widthOfString(word)>maxWidth){
       if(line){lines.push(line);line=''}
       let cut=1;while(cut<word.length&&pdf.widthOfString(word.slice(0,cut+1))<=maxWidth)cut++
       lines.push(word.slice(0,cut));word=word.slice(cut)
      }
      if(!word)continue
      const next=line?line+' '+word:word
      if(pdf.widthOfString(next)>maxWidth){lines.push(line);line=word}else line=next
     }
     if(line)lines.push(line)
    }return lines.length?lines:['']
   }
   const runningHeader=()=>{
    setFont(9,true);pdf.fillColor(green).text(clinic.nombre||'Clínica veterinaria',left,35,{lineBreak:false,width});setFont(8);pdf.fillColor(muted).text(title,left,51,{lineBreak:false,width})
    pdf.strokeColor('#d4e3da').lineWidth(.6).moveTo(left,69).lineTo(left+width,69).stroke();pdf.y=84
   }
   const ensureSpace=height=>{if(pdf.y+height>pdf.page.height-60){pdf.addPage();runningHeader()}}
   const paragraph=(value,{size=10,strong=false,color=ink,reserve=0,x=left,available=width}={})=>{
    const lines=wrap(value,available,size,strong),lineHeight=size*1.35+1
    for(let i=0;i<lines.length;i++){
     // Keep at least the final three content lines with the signature block.
     if(reserve&&lines.length-i<=3)ensureSpace((lines.length-i)*lineHeight+reserve)
     else ensureSpace(lineHeight)
     const y=pdf.y;setFont(size,strong);pdf.fillColor(color).text(lines[i]||' ',x,y,{lineBreak:false,width:available});pdf.y=y+lineHeight
    }
   }
   let headerX=left,headerWidth=width
   if(logoBuffer){try{pdf.image(logoBuffer,left,44,{fit:[64,64],align:'center',valign:'center'});headerX=124;headerWidth=444}catch{/* Safe fallback for a missing or unreadable historical logo. */}}
   pdf.y=44
   paragraph(clinic.nombre||'Clínica veterinaria',{size:17,strong:true,color:green,x:headerX,available:headerWidth})
   if(present(clinic.direccion))paragraph(clinic.direccion,{size:9,color:muted,x:headerX,available:headerWidth})
   if(present(clinic.telefono))paragraph('Teléfono: '+clinic.telefono,{size:9,color:muted,x:headerX,available:headerWidth})
   if(present(clinic.correo))paragraph(clinic.correo,{size:9,color:muted,x:headerX,available:headerWidth})
   pdf.y=Math.max(pdf.y,logoBuffer?104:76)+12
   paragraph(title,{size:15,strong:true,color:green});paragraph(date(consultation.fecha_fin||consultation.fecha_inicio||document.creado_en),{size:9,color:muted})
   pdf.y+=6;pdf.strokeColor('#c9ded1').lineWidth(.8).moveTo(left,pdf.y).lineTo(left+width,pdf.y).stroke();pdf.y+=15
   const grid=[['Consulta',document.id_consulta?.slice(0,8)],['Médico veterinario',doctor.nombre],['Cédula profesional',doctor.cedula_profesional||'Pendiente de registro'],['Fecha',date(consultation.fecha_fin||consultation.fecha_inicio||document.creado_en)],['Propietario',ctx.propietario?.nombre],['Teléfono del propietario',ctx.propietario?.telefono],['Paciente',patient.nombre],['Especie',patient.especie],['Raza',patient.raza],['Sexo',document.tipo==='receta_simple'?null:patient.sexo],['Peso de la consulta',present(consultation.peso)?consultation.peso+' kg':null]].filter(([,v])=>present(v))
   for(let i=0;i<grid.length;i+=3){
    const pair=grid.slice(i,i+3),height=Math.max(...pair.map(([,v])=>wrap(v,160,10).length))*14.5+14;ensureSpace(height)
    const top=pdf.y
    pair.forEach(([label,value],col)=>{const x=left+col*178;setFont(8,true);pdf.fillColor(muted).text(label.toUpperCase(),x,top,{lineBreak:false,width:160});const lines=wrap(value,160,10);lines.forEach((line,n)=>{setFont(10);pdf.fillColor(ink).text(line,x,top+13+n*14.5,{lineBreak:false,width:160})})})
    pdf.y=top+height
   }
   if(document.tipo==='receta_simple'){
    const columns=[['Medicamento','nombre_medicamento',116],['Dosis','dosis',78],['Frecuencia','frecuencia',86],['Duración','duracion',76],['Indicaciones','indicaciones',168]]
    const tableHeader=()=>{ensureSpace(48);const top=pdf.y;pdf.rect(left,top,width,25).fill('#edf4ef');let x=left+5;for(const [label,,w] of columns){setFont(8,true);pdf.fillColor(green).text(label,x,top+7,{width:w-10,lineBreak:false});x+=w}pdf.y=top+32}
    tableHeader()
    for(const [medicationIndex,medication] of data.receta.detalles.entries()){
     const values={...medication,nombre_medicamento:[medication.nombre_medicamento,medication.principio_activo,medication.concentracion,medication.presentacion].filter(present).join(' · '),indicaciones:[medication.via_administracion&&`Vía: ${medication.via_administracion}`,present(medication.cantidad)&&`Cantidad: ${medication.cantidad}`,medication.indicaciones,medication.tiempo_retiro&&`Tiempo de retiro: ${medication.tiempo_retiro}`].filter(present).join(' · ')}
     const cells=columns.map(([,key,w])=>wrap(values[key]||'—',w-10,9)),total=Math.max(...cells.map(c=>c.length));let line=0
     const reserveSignature=medicationIndex===data.receta.detalles.length-1&&!present(data.receta.indicaciones)&&!present(data.receta.observaciones)
     while(line<total){
      if(reserveSignature&&total-line<=3){const page=pdf.page;ensureSpace((total-line)*14+9+signatureHeight);if(page!==pdf.page)tableHeader()}
      if(pdf.y+32>pdf.page.height-60){pdf.addPage();runningHeader();tableHeader()}
      const capacity=Math.max(1,Math.floor((pdf.page.height-65-pdf.y)/14));let take=Math.min(total-line,capacity)
      if(reserveSignature&&take===total-line&&take>3&&pdf.y+take*14+9+signatureHeight>pdf.page.height-60)take-=3
      const top=pdf.y;let x=left+5
      cells.forEach((lines,col)=>{for(let n=0;n<take;n++){if(lines[line+n]){setFont(9);pdf.fillColor(ink).text(lines[line+n],x,top+n*14,{width:columns[col][2]-10,lineBreak:false})}}x+=columns[col][2]})
      pdf.y=top+take*14+9;line+=take
      pdf.strokeColor('#dce7e0').moveTo(left,pdf.y-4).lineTo(left+width,pdf.y-4).stroke()
     }
    }
   }
   const sections=sectionsFor(document)
   for(let si=0;si<sections.length;si++){
    const section=sections[si],sectionHeight=section.entries.reduce((n,e)=>n+wrap(`${e.label}: ${e.value}`).length*14.5+3,0)
    ensureSpace(sectionHeight<230?sectionHeight+34+(si===sections.length-1?signatureHeight+10:0):70);pdf.y+=7
    paragraph(section.title,{size:11,strong:true,color:green});pdf.y+=4
    for(let ei=0;ei<section.entries.length;ei++){
     const entry=section.entries[ei],last=si===sections.length-1&&ei===section.entries.length-1
     const tail=section.entries.slice(ei+1),tailHeight=tail.reduce((sum,e)=>sum+wrap(`${e.label}: ${e.value}`).length*14.5+5,0)
     const reserve=si===sections.length-1&&tail.length<=3&&tailHeight<250?signatureHeight+10+tailHeight:last?signatureHeight+10:0
     paragraph(`${entry.label}: ${entry.value}`,{reserve});pdf.y+=3
    }
   }
   if(!sections.length)ensureSpace(signatureHeight)
   // The last paragraph reserved this space, so signature cannot be orphaned.
   ensureSpace(signatureHeight);pdf.y+=14
   paragraph('Firma del MVZ __________________________________',{size:10})
   if(present(doctor.nombre))paragraph(doctor.nombre,{size:10,strong:true})
   paragraph('Médico Veterinario',{size:9,color:muted})
   paragraph(doctor.cedula_profesional?'Cédula profesional: '+doctor.cedula_profesional:'Cédula profesional pendiente',{size:9,color:muted})
   const range=pdf.bufferedPageRange()
   for(let i=range.start;i<range.start+range.count;i++){
    pdf.switchToPage(i);const bottom=pdf.page.margins.bottom;pdf.page.margins.bottom=0
    pdf.strokeColor('#d4e3da').lineWidth(.5).moveTo(left,pdf.page.height-45).lineTo(left+width,pdf.page.height-45).stroke()
    setFont(8);pdf.fillColor(muted).text(`VetTrack · Página ${i+1}/${range.count} · Revisión ${document.revision}`,left,pdf.page.height-32,{lineBreak:false,width,align:'center'});pdf.page.margins.bottom=bottom
   }
   pdf.end()
  }catch(error){pdf.destroy();reject(error)}
 })
}
module.exports={generateClinicalPDFv3,sectionsFor}
