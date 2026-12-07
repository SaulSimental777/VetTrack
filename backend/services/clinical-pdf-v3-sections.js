const present=value=>value!==null&&value!==undefined&&String(value).trim()!==''
function sectionsFor(document){
 const data=document.contenido,c=data.consulta||{},sections=[]
 const add=(title,entries)=>{const rows=entries.filter(e=>present(e.value));if(rows.length)sections.push({title,entries:rows})}
 const fields=(object,labels)=>Object.entries(labels).map(([key,label])=>({label,value:object[key]}))
 if(document.tipo==='nota_consulta'){
  add('MOTIVO DE CONSULTA',[{label:'Motivo',value:c.motivo_consulta}])
  add('EXPLORACIÓN FÍSICA',[{label:'Exploración',value:c.exploracion_fisica}])
  add('SIGNOS VITALES',fields(c,{temperatura:'Temperatura (°C)',frecuencia_cardiaca:'Frecuencia cardiaca (lpm)',frecuencia_respiratoria:'Frecuencia respiratoria (rpm)',peso:'Peso (kg)'}))
  add('DIAGNÓSTICO',(data.diagnosticos||[]).map(d=>({label:d.tipo==='definitivo'?'Definitivo':'Presuntivo',value:d.descripcion})))
 }
 if(['nota_consulta','plan_tratamiento'].includes(document.tipo)){
  add('TRATAMIENTO E INDICACIONES',(data.tratamientos||[]).flatMap((v,i)=>fields(v,{descripcion:`${i+1}. Tratamiento`,indicaciones:'Indicaciones',duracion:'Duración',observaciones:'Observaciones'})))
  add('INDICACIONES',[{label:'Indicaciones generales',value:c.indicaciones}])
  if(document.tipo==='plan_tratamiento')add('SEGUIMIENTO',[{label:'Próxima cita sugerida',value:c.proxima_cita}])
 }
 if(document.tipo==='receta_simple')add('OBSERVACIONES',[{label:'Indicaciones generales',value:data.receta?.indicaciones},{label:'Observaciones',value:data.receta?.observaciones}])
 if(document.tipo==='orden_recepcion'){
  add('SERVICIOS',(data.servicios||[]).map(s=>({label:s.nombre,value:`$${Number(s.precio_aplicado).toFixed(2)} MXN`})))
  add('PRODUCTOS PARA ENTREGA',(data.productos||[]).map(p=>({label:p.nombre,value:`Cantidad: ${p.cantidad}${p.precio_unitario!=null?` · Precio unitario: $${Number(p.precio_unitario).toFixed(2)} MXN`:''}`})))
  add('CIERRE ADMINISTRATIVO',[{label:'Subtotal de servicios',value:`$${(data.servicios||[]).reduce((n,s)=>n+Number(s.precio_aplicado||0),0).toFixed(2)} MXN`},{label:'Observaciones',value:data.observaciones_administrativas},{label:'Próxima cita sugerida',value:data.proxima_cita}])
 }
 return sections
}
module.exports={sectionsFor}
