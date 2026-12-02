// Browser-only authorized sample data. Never sends requests to Supabase.
module.exports=function installReportFixtures(catalog){
 const previous=window.fetch.bind(window),state=window.__finalSmoke
 state.reportRequests=[]
 window.fetch=async(input,init={})=>{
  const url=new URL(typeof input==='string'?input:input.url,location.href)
  if(!url.pathname.startsWith('/api/reportes/'))return previous(input,init)
  state.reportRequests.push({path:url.pathname,filters:Object.fromEntries(url.searchParams)})
  const json=data=>new Response(JSON.stringify(data),{status:200,headers:{'Content-Type':'application/json'}})
  if(url.pathname.endsWith('/catalogo'))return json(catalog)
  if(url.pathname.endsWith('/evolucion')){
   const desde=url.searchParams.get('desde'),hasta=url.searchParams.get('hasta'),series={desde,hasta,total:1,puntos:[{fecha:desde,label:'Inicio',valor:1},{fecha:hasta,label:'Fin',valor:0}]}
   return json({indicador:url.searchParams.get('indicador'),agrupacion:'dia',moneda:false,actual:series,anterior:null,variacion:null})
  }
  const id=url.pathname.split('/')[3],entry=catalog.find(r=>r.id===id)
  const start=url.searchParams.get('desde')||new Date().toISOString().slice(0,10)
  const rows=id==='pacientes'?[{nombre:'Marvin',especie:'Gato',raza:'Mestizo',propietario:'Jaziel',consultas:3,ultima_consulta:start}]:id==='inventario'?[{nombre:'Producto de prueba',stock_actual:12,stock_minimo:5}]:[{fecha:start,paciente:'Marvin',propietario:'Jaziel',medico:'MVZ Norte',estado:'completada',monto:450,duracion_aplicada:1203}]
  if(url.pathname.endsWith('/excel'))return new Response(new Uint8Array([80,75]),{status:200,headers:{'Content-Type':'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'}})
  if(id==='servicios_realizados')rows[0].duracion_aplicada='20 h 3 min'
  const columns=Object.keys(rows[0]).map(key=>({key,label:key.replaceAll('_',' '),type:'text'}))
  return json({id,title:entry?.title||id,total:rows.length,filas:rows,columns,filters:Object.fromEntries(url.searchParams),summary:{Registros:rows.length,'Especie más frecuente':'Gato','Paciente con más consultas':'Marvin'}})
 }
}
