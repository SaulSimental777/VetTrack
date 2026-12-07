const {summary}=require('./report-summary')
const {workbook}=require('./report-workbook')
const { catalog, source } = require('./report-catalog')
const { datoRPC, fallar } = require('../controllers/operacion.shared')
const {calendar}=require('./report-presentation')
const day = calendar
function ageInYears(birth,asOf=new Date().toISOString().slice(0,10)){
 if(!birth)return null
 const years=Number(asOf.slice(0,4))-Number(birth.slice(0,4))
 return years-(asOf.slice(5)<birth.slice(5)?1:0)
}
function filters(query) {
 const allowed=['desde','hasta','q','estado','id_medico','id_mascota','tipo','activo','vista','caducidad','agotados']
 if(Object.keys(query).some(k=>!allowed.includes(k)))fallar(400,'Filtro de reporte no permitido.')
 const result={}
 for(const [key,value] of Object.entries(query)) {
  if(typeof value!=='string'||value.length>160)fallar(400,'Filtro de reporte inválido.')
  if(['desde','hasta'].includes(key)&&(!/^\d{4}-\d{2}-\d{2}$/.test(value)||Number.isNaN(Date.parse(value))||new Date(value).toISOString().slice(0,10)!==value))fallar(400,'Periodo inválido.')
  if(key.startsWith('id_')&&!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value))fallar(400,'Identificador inválido.')
  if(value)result[key]=value
 }
 if(result.desde&&result.hasta&&result.desde>result.hasta)fallar(400,'Periodo inválido.')
 if(result.desde&&result.hasta&&(Date.parse(result.hasta)-Date.parse(result.desde))/86400000>3659)fallar(400,'El periodo máximo es de diez años. Reduce las fechas.')
 if(result.agotados&&!['true','false'].includes(result.agotados))fallar(400,'Filtro de agotados inválido.')
 if(result.caducidad&&!['todas','vencidos','30','60','90'].includes(result.caducidad))fallar(400,'Filtro de caducidad inválido.')
 return result
}
function allowedEntry(access,entry) {
 const permissions=access?.permisos||[]
 return permissions.includes(entry.permission)&&(entry.permissions||[]).every(p=>permissions.includes(p))&&(!entry.roles||entry.roles.includes(access?.rol))
}
function authorize(req,id,exporting=false) {
 const entry=catalog.find(r=>r.id===id)
 if(!entry)fallar(404,'Reporte no encontrado.')
 const permissions=req.clinicAccess?.permisos||[]
 if(!permissions.includes(exporting?'reportes.exportar':'reportes.ver')||!allowedEntry(req.clinicAccess,entry))fallar(403,'No tienes permiso para consultar este reporte.')
 return entry
}
async function readRows(req,id,query,exporting=false) {
 const entry=authorize(req,id,exporting), selection=filters(query), rows=[]
 if(selection.agotados&&id!=='inventario')fallar(400,'El filtro de agotados corresponde al inventario actual.')
 let patientName=''
 for(let offset=0;;offset+=(id==='historial'?200:500)) {
  const rpcFilters={...selection};delete rpcFilters.caducidad;delete rpcFilters.agotados
  const response=await req.supabase.rpc('vettrack_report_rows',{p_source:source[id]||id,p_filters:rpcFilters,p_offset:offset,p_export:exporting})
  if(response.error)console.error('Error consultando reporte:',{source:source[id]||id,code:response.error.code,message:response.error.message})
  const batch=datoRPC(response)
  if(!Array.isArray(batch?.filas)||typeof batch.hay_mas!=='boolean')fallar(502,'Respuesta de reporte inválida.')
  rows.push(...batch.filas)
  patientName=batch.paciente?.nombre||patientName
  if(!batch.hay_mas)break
  if(rows.length>=100000)fallar(413,'El reporte supera 100 000 registros. Reduce los filtros para exportarlo completo.')
 }
 let matching=id==='historial'?rows.filter(r=>(!selection.tipo||r.tipo===selection.tipo)&&(!selection.desde||calendar(r.fecha)>=selection.desde)&&(!selection.hasta||calendar(r.fecha)<=selection.hasta)):rows
 if(id==='inventario'&&selection.agotados==='true')matching=matching.filter(r=>r.activo&&Number(r.stock_disponible??r.stock_actual)===0)
 let doctors=[]
 if(id==='historial'&&rows.length&&req.clinicAccess.permisos.includes('medicos.ver'))doctors=datoRPC(await req.supabase.rpc('vettrack_medicos',{}))||[]
 const today=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Tijuana',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date())
 if(id==='caducidades'&&selection.caducidad&&selection.caducidad!=='todas')matching=matching.filter(r=>{const days=Math.round((Date.parse(calendar(r.fecha))-Date.parse(today))/86400000);return Number(r.cantidad_actual)>0&&(selection.caducidad==='vencidos'?days<0:days>=0&&days<=Number(selection.caducidad))})
 const report={...entry,filters:selection,raw:matching,rows:transform(id,matching),patientName,hideCosts:!req.clinicAccess.permisos.includes('compras.ver')}
 const doctorMap=new Map(doctors.map(d=>[d.id||d.id_medico,d.nombre])),consultationDoctors=new Map(rows.filter(r=>r.tipo==='consulta').map(r=>[r.id_consulta,r.datos?.id_medico]))
 report.rows=report.rows.map(r=>{
  if(['propietarios','pacientes','pacientes_frecuentes'].includes(id))return {...r,fecha_registro:r.fecha,edad:ageInYears(r.fecha_nacimiento,today),paciente:r.nombre}
  if(['inventario','stock_bajo'].includes(id)){const available=Number(r.stock_disponible??r.stock_actual);return {...r,producto:r.nombre,estado_stock:id==='inventario'&&!r.activo?'Inactivo':available===0?'Agotado':available<=Number(r.stock_minimo)?'Stock bajo':'Normal',valor_stock:r.precio_compra!=null?Number(r.precio_compra)*Number(r.stock_actual):null}}
  if(id==='citas')return {...r,hora:String(r.fecha||'').slice(11,16)||r.hora,importe_registrado:(r.servicios_detalle||[]).filter(s=>s.estado!=='cancelado').reduce((n,s)=>n+Number(s.precio_aplicado||0),0)}
  if(id==='caducidades'){const days=r.fecha?Math.round((Date.parse(calendar(r.fecha))-Date.parse(today))/86400000):null;return {...r,dias_restantes:days,estado:days===null?'Sin fecha':days<0?'Vencido':days<=Number(selection.caducidad||30)?'Próximo a vencer':'Vigente'}}
  if(id==='historial'){
   const d=r.datos||{},details=r.tipo==='receta'?(d.detalles||[]).map(m=>[m.nombre_medicamento,m.dosis,m.frecuencia,m.duracion,m.indicaciones].filter(Boolean).join(' · ')).join('; '):d.indicaciones||d.resultado||d.descripcion||d.exploracion_fisica||''
   return {fecha:r.fecha,tipo:r.tipo,paciente:patientName,medico:doctorMap.get(d.id_medico||consultationDoctors.get(r.id_consulta))||'',descripcion:r.descripcion||d.motivo_consulta||d.nombre||'',indicacion:details}
  }
  return r
 })
 return report
}
function grouped(rows,key,value=()=>1,label=key) {
 const map=new Map()
 for(const row of rows){const name=String(row[key]??'Sin dato');map.set(name,(map.get(name)||0)+Number(value(row)||0))}
 return [...map].map(([name,total])=>({[label]:name,total})).sort((a,b)=>b.total-a.total)
}
function transform(id,rows) {
 if(id==='ventas'){
  const seen=new Set()
  return rows.map(r=>{const first=!seen.has(r.id_venta);seen.add(r.id_venta);return {...r,total_venta:first?r.total_venta:null,total_pago:first?r.total_pago:null}})
 }
 if(id==='diagnosticos')return rows.map(r=>({...r,frecuencia:rows.filter(v=>v.diagnostico===r.diagnostico).length}))
 if(id==='medicamentos'){
  const names=[...new Set(rows.map(r=>r.medicamento))]
  return names.map(medicamento=>{const matches=rows.filter(r=>r.medicamento===medicamento);return {medicamento,principio_activo:[...new Set(matches.map(r=>r.principio_activo).filter(Boolean))].join(', '),prescripciones:matches.length,pacientes:[...new Set(matches.map(r=>r.paciente).filter(Boolean))].join(', '),medicos:[...new Set(matches.map(r=>r.medico).filter(Boolean))].join(', ')}})
 }
 if(id==='stock_bajo')return rows.filter(r=>Number(r.stock_disponible??r.stock_actual)<=Number(r.stock_minimo))
 if(id==='ingresos_ventas')return grouped(rows.filter(r=>r.id_pago&&r.estado==='pagada').map(r=>({...r,fecha:day(r.fecha)})),'fecha',r=>r.subtotal)
 if(id==='productos_vendidos'){
  const groups=new Map(),total=rows.reduce((n,r)=>n+Number(r.subtotal||0),0)
  for(const r of rows){const key=r.id_producto||r.producto,v=groups.get(key)||{producto:r.producto,cantidad:0,ventas:new Set(),ingreso_generado:0,ultima_venta:null};v.cantidad+=Number(r.cantidad)||0;v.ventas.add(r.id_venta);v.ingreso_generado+=Number(r.subtotal)||0;if(!v.ultima_venta||r.fecha>v.ultima_venta)v.ultima_venta=r.fecha;groups.set(key,v)}
  return [...groups.values()].sort((a,b)=>b.cantidad-a.cantidad||a.producto.localeCompare(b.producto)).map((v,i)=>({...v,ranking:i+1,numero_ventas:v.ventas.size,ventas:undefined,precio_promedio:v.cantidad?v.ingreso_generado/v.cantidad:0,participacion:total?v.ingreso_generado/total:0}))
 }
 if(id==='productos_utilizados'){
  const groups=new Map()
  for(const r of rows.filter(r=>id==='productos_utilizados'?r.tipo==='uso_clinico':r.tipo==='venta'||(r.tipo==='salida'&&r.id_receta_detalle))){const key=JSON.stringify([r.producto,r.tipo]);const value=groups.get(key)||{producto:r.producto,tipo_salida:r.tipo,cantidad:0};value.cantidad+=Math.abs(Number(r.cantidad)||0);groups.set(key,value)}
  return [...groups.values()].sort((a,b)=>b.cantidad-a.cantidad)
 }
 if(id==='pacientes_frecuentes')return [...rows].sort((a,b)=>Number(b.consultas)-Number(a.consultas))
 if(id==='perfil_clientes')return grouped(rows.map(r=>{const age=ageInYears(r.fecha_nacimiento);return {...r,perfil:`${r.sexo||'Sin información'} · ${age===null?'Sin información':age<18?'Menores de 18':age<=25?'18–25':age<=35?'26–35':age<=45?'36–45':age<=60?'46–60':'61+'}`}}),'perfil')
 if(id==='actividad_citas')return grouped(rows,'estado')
 if(id==='demanda_horario')return grouped(rows,'hora')
 if(id==='metodos_pago')return grouped(rows,'metodo',r=>r.monto)
 if(id==='clientes_gasto')return grouped(rows,'propietario',r=>r.monto)
 if(id==='actividad_medico'||id==='carga_trabajo')return [...new Set(rows.map(r=>r.medico))].map(medico=>{const matches=rows.filter(r=>r.medico===medico),attended=matches.filter(r=>r.consulta_id);return {medico:medico||'Sin asignar',citas:matches.length,citas_completadas:matches.filter(r=>r.estado==='completada').length,consultas_atendidas:new Set(attended.map(r=>r.consulta_id)).size,pacientes_atendidos:new Set(attended.map(r=>r.id_mascota)).size,servicios_realizados:matches.reduce((n,r)=>n+(r.servicios_detalle||[]).filter(s=>s.estado==='realizado').length,0)}})
 if(id==='servicios_realizados')return rows.flatMap(r=>(r.servicios_detalle||[]).filter(s=>s.estado==='realizado').map(s=>({fecha:r.fecha,paciente:r.paciente,medico:r.medico,servicio:s.nombre,precio_aplicado:s.precio_aplicado,duracion_aplicada:s.duracion_aplicada})))
 if(id==='ingresos')return grouped(rows.map(r=>({...r,fecha:day(r.fecha)})),'fecha',r=>r.monto)
 if(id==='ticket_promedio')return [{pagos:rows.length,ingresos_registrados:rows.reduce((n,r)=>n+Number(r.monto),0),ticket_promedio:rows.length?rows.reduce((n,r)=>n+Number(r.monto),0)/rows.length:0}]
 if(id==='servicios_solicitados'||id==='servicios_medico'){
  const groupedRows=grouped(rows.flatMap(r=>(r.servicios_detalle||[]).filter(s=>id==='servicios_medico'?s.estado==='realizado':s.estado!=='cancelado').map(s=>({servicio:s.nombre,medico:id==='servicios_medico'?`${r.medico||'Sin asignar'} · ${s.nombre}`:r.medico}))),id==='servicios_medico'?'medico':'servicio')
  const total=groupedRows.reduce((n,r)=>n+r.total,0)
  return id==='servicios_solicitados'?groupedRows.map(r=>({...r,cantidad:r.total,porcentaje:total?r.total/total:0})):groupedRows
 }
 if(id==='servicios_ingreso')return grouped(rows.flatMap(r=>(r.servicios_detalle||[]).map(s=>({servicio:s.nombre,importe:s.precio_aplicado}))), 'servicio',r=>r.importe)
 if(id==='productos_comprados')return grouped(rows.filter(r=>r.estado==='recibida').flatMap(r=>r.productos_detalle||[]),'producto',r=>r.cantidad)
 return rows
}

module.exports={filters,authorize,allowedEntry,readRows,transform,workbook,day,summary,ageInYears}
