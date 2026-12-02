const present=v=>v!==null&&v!==undefined&&String(v).trim()!==''
const value=v=>present(v)&&['string','number'].includes(typeof v)&&!/^[0-9a-f]{8}-[0-9a-f-]{27}$/i.test(String(v))?String(v):''
function age(birth,at){
 if(!/^\d{4}-\d{2}-\d{2}$/.test(birth||'')||!at)return ''
 const date=new Date(at);if(Number.isNaN(date.getTime()))return ''
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Tijuana',year:'numeric',month:'2-digit',day:'2-digit'}).format(date)
 if(birth>day)return ''
 const years=Number(day.slice(0,4))-Number(birth.slice(0,4))-(day.slice(5)<birth.slice(5)?1:0)
 if(years)return `${years} ${years===1?'año':'años'}`
 const months=(Number(day.slice(0,4))-Number(birth.slice(0,4)))*12+Number(day.slice(5,7))-Number(birth.slice(5,7))-(day.slice(8)<birth.slice(8)?1:0)
 if(months)return `${months} ${months===1?'mes':'meses'}`
 const days=Math.round((Date.parse(day)-Date.parse(birth))/86400000);return `${days} ${days===1?'día':'días'}`
}
function consultationNote(document){
 if(document.tipo!=='nota_consulta'||Number(document.contenido?.pdf_version)!==4)throw Error('Formato de nota no válido.')
 const data=document.contenido,c=data.consulta||{},context=data.contexto||{},patient=context.paciente||{}
 return {clinic:context.clinica||{},doctor:context.medico||{},owner:context.propietario||{},patient,
  date:c.fecha_inicio||document.creado_en,age:age(patient.fecha_nacimiento,c.fecha_inicio||document.creado_en),weight:present(c.peso)?value(c.peso):'',
  reason:value(c.motivo_consulta),observations:value(c.observaciones),
  vitals:[c.temperatura,c.frecuencia_cardiaca,c.frecuencia_respiratoria,c.mucosas,c.trc,c.peso].map(value),
  // Keep recorded order and diagnostic classification; do not invent a priority.
  diagnoses:(data.diagnosticos||[]).filter(d=>value(d.descripcion)).map(d=>({type:d.tipo==='definitivo'?'Definitivo':d.tipo==='presuntivo'?'Presuntivo':'Diagnóstico',description:value(d.descripcion),observations:value(d.observaciones)})),
  medications:(data.receta?.detalles||[]).map(m=>[value(m.nombre_medicamento),value(m.principio_activo),[m.concentracion,m.presentacion].map(value).filter(Boolean).join('\n'),[m.dosis,m.frecuencia,m.duracion].map(value).filter(Boolean).join('\n'),value(m.via_administracion),value(m.cantidad),[m.indicaciones,m.tiempo_retiro&&`Tiempo de retiro: ${value(m.tiempo_retiro)}`].map(value).filter(Boolean).join('\n')]),
  instructions:value(c.indicaciones)}
}
module.exports={consultationNote,age,value,present}
