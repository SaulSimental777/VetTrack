// UI DTOs only. Actual authorization, concurrency and persistence are SQL/HTTP tests.
module.exports=function(roles){
 const previous=window.fetch.bind(window),state=window.__finalSmoke,id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0')
 const g=state.governance={actor:id(23),principal:id(23),overrides:{},requests:[]}
 state.users=[['Principal','admin',23],['Secundario','admin',26],['Recepcion','recepcionista',22],['Medico','medico',21]].map(([nombre,rol,n])=>({id:id(n),nombre,rol,activo:true,correo:nombre.toLowerCase()+'@example.test',telefono:null,especialidades:[],creado_en:'2026-11-07T18:00:00Z',ultimo_acceso:null}))
 const json=(value,status=200)=>new Response(JSON.stringify(value),{status,headers:{'Content-Type':'application/json'}})
 const dto=uid=>{const user=state.users.find(u=>u.id===uid),keys=roles.admin,porRol=Object.fromEntries(keys.map(k=>[k,roles[user.rol].includes(k)])),overrides=g.overrides[uid]||{};return {catalogo:keys.map(clave=>({clave,modulo:clave.split('.')[0],accion:clave.split('.')[1],descripcion:clave})),porRol,overrides,efectivos:Object.fromEntries(keys.map(k=>[k,overrides[k]??porRol[k]]))}}
 window.fetch=async(input,init={})=>{
  const url=new URL(typeof input==='string'?input:input.url,location.href),body=typeof init.body==='string'?JSON.parse(init.body):{}
  if(url.pathname==='/api/sesion'){const r=await previous(input,init),v=await r.json();if(state.role==='admin'){v.id=g.actor;v.nombre=g.actor===g.principal?'Principal':'Secundario'}return json(v,r.status)}
  if(url.pathname==='/api/usuarios/gobierno')return json({administrador_principal_id:g.principal,administradores_funcionales:2})
  if(/^\/api\/usuarios\/[^/]+\/permisos$/.test(url.pathname)){
   const uid=url.pathname.split('/')[3];g.requests.push({uid,body,method:init.method||'GET'})
   if(init.method==='PUT'){g.overrides[uid]=Object.fromEntries(Object.entries({...g.overrides[uid],...body}).filter(([,v])=>v!==null));return json({message:'Permisos actualizados',permisos:dto(uid)})}
   return json(dto(uid))
  }
  return previous(input,init)
 }
}
