const {readRows,filters}=require('./reports')
const {calendar}=require('./report-presentation')
const {fallar}=require('../controllers/operacion.shared')
const indicators=['consultas','citas','pacientes','propietarios','pagos','servicios_realizados','compras','uso_inventario']
async function evolution(req,query){
 if(Object.keys(query).some(k=>!['indicador','desde','hasta','anterior_desde','anterior_hasta','periodo'].includes(k)))fallar(400,'Filtro de evolución no permitido.')
 const id=query.indicador
 if(!indicators.includes(id))fallar(400,'Indicador no permitido.')
 const current=filters({desde:query.desde,hasta:query.hasta})
 if(!current.desde||!current.hasta)fallar(400,'Selecciona un periodo completo.')
 const prev=query.anterior_desde||query.anterior_hasta?filters({desde:query.anterior_desde,hasta:query.anterior_hasta}):null
 if(prev&&(!prev.desde||!prev.hasta))fallar(400,'Comparación incompleta.')
 const days=(Date.parse(current.hasta)-Date.parse(current.desde))/86400000+1
 const grouping=query.periodo==='anio'||days>180?'mes':days>45?'semana':'dia'
 const [actual,anterior]=await Promise.all([readRows(req,id,current),prev?readRows(req,id,prev):null])
 const summarize=(report,range)=>{
  if(!report)return null
  const cursor=new Date(range.desde+'T12:00:00Z'),end=new Date(range.hasta+'T12:00:00Z'),values=new Map()
  const bucket=date=>grouping==='mes'?date.slice(0,7):grouping==='semana'?String(Math.floor((Date.parse(date)-Date.parse(range.desde))/86400000/7)):date
  while(cursor<=end){const d=cursor.toISOString().slice(0,10),key=bucket(d);if(!values.has(key))values.set(key,{fecha:d,label:grouping==='mes'?new Intl.DateTimeFormat('es-MX',{month:'short',timeZone:'UTC'}).format(cursor):d.slice(8,10)+'/'+d.slice(5,7),valor:0});cursor.setUTCDate(cursor.getUTCDate()+1)}
  for(const row of report.rows){const date=calendar(row.fecha),key=date&&bucket(date);if(!values.has(key))continue;const amount=id==='pagos'?Number(row.monto)||0:id==='uso_inventario'?Math.abs(Number(row.cantidad)||0):1;values.get(key).valor+=amount}
  const puntos=[...values.values()];return{...range,registros:report.rows.length,total:puntos.reduce((n,p)=>n+p.valor,0),puntos}
 }
 const a=summarize(actual,current),b=summarize(anterior,prev)
 return {indicador:id,agrupacion:grouping,moneda:id==='pagos',actual:a,anterior:b,variacion:b?(b.total?((a.total-b.total)/b.total)*100:a.total?null:0):null}
}
module.exports={evolution,indicators}
