const PDFDocument=require('pdfkit'),fs=require('node:fs')
const {consultationNote,value,present}=require('./consultation-note-v5')
async function generateClinicalPDFv5(document,{logoBuffer}={}){
 const note=consultationNote(document)
 return new Promise((resolve,reject)=>{
  const pdf=new PDFDocument({size:'LETTER',margins:{top:32,left:36,right:36,bottom:32},bufferPages:true,info:{Title:'Nota de Consulta Veterinaria',Author:'VetTrack',Creator:'VetTrack',CreationDate:new Date(document.creado_en)}})
  const chunks=[];pdf.on('data',c=>chunks.push(c));pdf.on('error',reject);pdf.on('end',()=>resolve(Buffer.concat(chunks)))
  try{
   const regular=['C:/Windows/Fonts/arial.ttf','/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'].find(fs.existsSync),bold=['C:/Windows/Fonts/arialbd.ttf','/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'].find(fs.existsSync)
   if(regular)pdf.registerFont('Body',regular);if(bold)pdf.registerFont('Strong',bold)
   const font=(size=10,strong=false)=>pdf.font(strong?(bold?'Strong':'Helvetica-Bold'):(regular?'Body':'Helvetica')).fontSize(size)
   const left=36,width=540,bottom=748,ink='#123840',teal='#08706c',line='#78a8ac',soft='#dcecee',footerHeight=83
   let y=32
   const wrap=(text,w,size=10,strong=false)=>{
    font(size,strong);const lines=[]
    for(const paragraph of String(text).replaceAll('\r','').split('\n')){
     let current=''
     for(let word of paragraph.split(/\s+/).filter(Boolean)){
      while(pdf.widthOfString(word)>w){if(current){lines.push(current);current=''}let cut=1;while(cut<word.length&&pdf.widthOfString(word.slice(0,cut+1))<=w)cut++;lines.push(word.slice(0,cut));word=word.slice(cut)}
      if(!word)continue
      if(current&&pdf.widthOfString(current+' '+word)>w){lines.push(current);current=word}else current=current?current+' '+word:word
     }
     lines.push(current)
    }return lines
   }
   const text=(str,x,top,w,size=10,strong=false,color=ink)=>{font(size,strong);pdf.fillColor(color).text(str||' ',x,top,{width:w,lineBreak:false})}
   const newPage=()=>{
    pdf.addPage();y=32;text(value(note.clinic.nombre)||'Clínica veterinaria',left,y,width,11,true)
    text(`Nota de Consulta Veterinaria${value(note.patient.nombre)?' · '+value(note.patient.nombre):''}`,left,y+17,width,9)
    pdf.strokeColor(line).lineWidth(.6).moveTo(left,y+32).lineTo(left+width,y+32).stroke();y+=44
   }
   const ensure=h=>{if(y+h>bottom)newPage()}
   const clinic=note.clinic,doctor=note.doctor,owner=note.owner,patient=note.patient
   const clinicX=logoBuffer?126:left,clinicWidth=logoBuffer?178:268
   const leftLines=[{text:value(clinic.nombre)||'Clínica veterinaria',size:13,strong:true},...[
    value(doctor.nombre)&&`Médico veterinario: ${value(doctor.nombre)}`,value(clinic.direccion),value(clinic.telefono)&&`Teléfono: ${value(clinic.telefono)}`,value(clinic.correo)
   ].filter(Boolean).map(text=>({text,size:9.5}))]
   let leftY=y
   for(const item of leftLines){for(const row of wrap(item.text,clinicWidth,item.size,item.strong)){text(row,clinicX,leftY,clinicWidth,item.size,item.strong);leftY+=item.size*1.3}leftY+=3}
   if(logoBuffer){try{pdf.image(logoBuffer,left,32,{fit:[78,82],align:'center',valign:'center'})}catch{/* Typographic clinic identity remains available. */}}
   const rightX=322,rightWidth=254;let rightY=y
   text('Propietario y paciente',rightX,rightY,rightWidth,12,true);rightY+=19
   const details=[['Propietario',owner.nombre],['Teléfono',owner.telefono],['Dirección',owner.direccion],['Paciente',patient.nombre],['Especie',patient.especie],['Raza',patient.raza],['Sexo',patient.sexo],['Edad',note.age],['Peso',note.weight&&`${note.weight} kg`]]
   for(const [label,v] of details.filter(([,v])=>present(v))){for(const row of wrap(`${label}: ${value(v)}`,rightWidth,9.5)){text(row,rightX,rightY,rightWidth,9.5);rightY+=12.2}}
   const headerBottom=Math.max(leftY,rightY,logoBuffer?114:0)
   pdf.strokeColor(line).lineWidth(.7).moveTo(310,32).lineTo(310,headerBottom).stroke()
   y=headerBottom+8;text('Nota de Consulta Veterinaria',left,y,width,9.5,true);y+=19
   pdf.strokeColor(teal).lineWidth(1).moveTo(left,y).lineTo(left+width,y).stroke();y+=15
   const heading=(title)=>{pdf.roundedRect(left,y,width,21,5).fill(soft);text(title,left+9,y+4,width-18,11,true);y+=21}
   const textSection=(title,content,last=false)=>{
    const lines=wrap(content,width-18,10),lh=13.5;let offset=0
    while(offset<lines.length){
     const tail=lines.length-offset,whole=21+12+tail*lh
     if(whole+(last?footerHeight:0)<=bottom-76)ensure(whole+(last?footerHeight:0))
     else ensure(21+12+Math.min(3,tail)*lh+(last&&tail<=3?footerHeight:0))
     let count=Math.min(tail,Math.floor((bottom-y-33)/lh))
     if(last&&count===tail&&y+33+count*lh+footerHeight>bottom&&count>3)count-=3
     count=Math.max(1,count);const top=y;heading(title+(offset?' (continuación)':''));y+=6
     for(const row of lines.slice(offset,offset+count)){text(row,left+9,y,width-18,10);y+=lh}
     y+=6;pdf.roundedRect(left,top,width,y-top,5).lineWidth(.6).strokeColor(line).stroke();y+=10;offset+=count
    }
   }
   const table=(title,headers,widths,rows,last=false)=>{
    const size=9.5,lh=12.7,pad=5
    const headerLines=headers.map((h,i)=>wrap(h,widths[i]-pad*2,9,true)),hh=Math.max(...headerLines.map(r=>r.length))*12+10
    const tableHeading=()=>{heading(title);pdf.rect(left,y,width,hh).fill(teal);let x=left;headerLines.forEach((lines,i)=>{lines.forEach((s,n)=>text(s,x+pad,y+5+n*12,widths[i]-pad*2,9,true,'#ffffff'));x+=widths[i]});y+=hh}
    let active=false
    for(const [index,row] of rows.entries()){
     const cells=row.map((v,i)=>wrap(v||'—',widths[i]-pad*2,size)),total=Math.max(...cells.map(c=>c.length)),rh=total*lh+10,reserve=last&&index===rows.length-1?footerHeight:0
     if(rh+hh+21+reserve<=bottom-76&&y+rh+(active?0:hh+21)+reserve>bottom){newPage();active=false}
     if(!active){ensure(21+hh+Math.min(total,2)*lh+10);tableHeading();active=true}
     let offset=0
     while(offset<total){
      if(y+lh+10>bottom){newPage();tableHeading()}
      let take=Math.min(total-offset,Math.floor((bottom-y-10)/lh))
      if(reserve&&take===total-offset&&take>3&&y+10+take*lh+reserve>bottom)take-=3
      if(reserve&&total-offset<=3&&y+10+(total-offset)*lh+reserve>bottom){newPage();tableHeading();take=total-offset}
      take=Math.max(1,take);const top=y,height=take*lh+10;let x=left
      cells.forEach((lines,i)=>{pdf.rect(x,top,widths[i],height).lineWidth(.45).strokeColor(line).stroke();lines.slice(offset,offset+take).forEach((s,n)=>text(s,x+pad,top+5+n*lh,widths[i]-pad*2,size,i===0));x+=widths[i]})
      y=top+height;offset+=take
     }
    }
    y+=10
   }
   const tasks=[]
   if(note.reason)tasks.push(last=>textSection('Motivo de consulta',note.reason,last))
   if(note.observations)tasks.push(last=>textSection('Observaciones',note.observations,last))
   if(note.vitals.some(Boolean))tasks.push(last=>table('Signos vitales',['Temperatura (°C)','Frecuencia cardiaca (lpm)','Frecuencia respiratoria (rpm)','Mucosas','TRC','Peso (kg)'],[82,104,109,104,59,82],[note.vitals],last))
   if(note.diagnoses.length)tasks.push(last=>textSection('Diagnóstico',note.diagnoses.map((d,i)=>`${note.diagnoses.length>1?i+1+'. ':''}${d.type}: ${d.description}${d.observations?'\nObservaciones diagnósticas: '+d.observations:''}`).join('\n'),last))
   if(note.treatments.length)tasks.push(last=>textSection('Tratamientos',note.treatments.join('\n\n'),last))
   if(note.vaccines.length)tasks.push(last=>textSection('Vacunación aplicada',note.vaccines.join('\n\n'),last))
   if(note.dewormings.length)tasks.push(last=>textSection('Desparasitación realizada',note.dewormings.join('\n\n'),last))
   if(note.medications.length)tasks.push(last=>table('Medicamentos prescritos',['Medicamento','Principio activo','Concentración / Presentación','Dosis / Frecuencia / Duración','Vía','Cantidad','Indicaciones'],[83,68,77,112,42,50,108],note.medications,last))
   if(note.instructions)tasks.push(last=>textSection('Indicaciones para el cuidado en casa',note.instructions,last))
   if(note.prognosis)tasks.push(last=>textSection('Pronóstico',note.prognosis,last))
   if(note.nextDate)tasks.push(last=>textSection('Próxima cita sugerida',note.nextDate,last))
   tasks.forEach((draw,i)=>draw(i===tasks.length-1))
   ensure(footerHeight);y+=7
   pdf.strokeColor(teal).lineWidth(.8).moveTo(left,y).lineTo(left+width,y).stroke();y+=13
   const date=new Intl.DateTimeFormat('es-MX',{timeZone:'America/Tijuana',dateStyle:'long',timeStyle:'short'}).format(new Date(note.date))
   wrap('Fecha de consulta: '+date,250,9.5).forEach((s,i)=>text(s,left,y+i*12.7,250,9.5))
   const sx=326,sw=250,sy=y+12;pdf.strokeColor(line).lineWidth(.6).moveTo(sx,sy).lineTo(sx+sw,sy).stroke();text('Firma',sx,sy-12,sw,8.5)
   let signatureY=sy+5
   if(value(doctor.nombre))for(const row of wrap(value(doctor.nombre),sw,10,true)){text(row,sx,signatureY,sw,10,true);signatureY+=13}
   text('Médico Veterinario',sx,signatureY,sw,9);signatureY+=13
   text(value(doctor.cedula_profesional)?'Cédula profesional: '+value(doctor.cedula_profesional):'Cédula profesional pendiente',sx,signatureY,sw,9)
   const range=pdf.bufferedPageRange()
   for(let i=range.start;i<range.start+range.count;i++){pdf.switchToPage(i);const margin=pdf.page.margins.bottom;pdf.page.margins.bottom=0;text(`Página ${i+1} de ${range.count}`,left,770,width,8,false,'#647c80');pdf.page.margins.bottom=margin}
   pdf.end()
  }catch(error){pdf.destroy();reject(error)}
 })
}
module.exports={generateClinicalPDFv5}
