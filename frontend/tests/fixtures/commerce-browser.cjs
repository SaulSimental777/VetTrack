// Presentation-only commerce fixtures. Atomicity, prices and authorization use real local SQL tests.
module.exports=function(){
 const previous=window.fetch.bind(window),state=window.__finalSmoke,id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0')
 const json=(data,status=200)=>new Response(JSON.stringify(data),{status,headers:{'Content-Type':'application/json'}})
 const commerce=state.commerce={requests:[],sales:[],extras:[],candidates:[],stockMoves:0}
 const products=[['Alimento adulto',850,'venta_libre',true,false,'no_clasificado'],['Juguete',120,'venta_libre',true,false,'no_clasificado'],['Gasa vendible',25,'insumo',true,false,'no_clasificado'],['Medicamento con receta',100,'medicamento',true,true,'II'],['Insumo interno',20,'insumo',false,false,'no_clasificado']].map(([nombre,precio_venta,tipo_producto,venta_habilitada,requiere_receta,grupo_prescripcion],i)=>({id_producto:id(120+i),nombre,precio_venta,tipo_producto,venta_habilitada,requiere_receta,grupo_prescripcion,stock_actual:10,unidad:'unidad',activo:true}))
 state.products.push(...products)
 const total=()=>commerce.extras.reduce((n,l)=>n+l.subtotal,0)
 window.fetch=async(input,init={})=>{
  const url=new URL(typeof input==='string'?input:input.url,location.href),op=url.pathname.split('/').at(-1),body=typeof init.body==='string'?JSON.parse(init.body):{}
  if(url.pathname==='/api/sesion'){
   const response=await previous(input,init),data=await response.json()
   if(state.permissionOverride)data.permisos=state.permissionOverride
   return json(data,response.status)
  }
  if(url.pathname==='/api/operacion/orden_pago'){
   const data=await (await previous(input,init)).json()
   return json({...data,total:data.total==null?null:data.total+total(),productos_adicionales:commerce.extras})
  }
  if(url.pathname==='/api/operacion/pago_registrar'){
   const data=await (await previous(input,init)).json(),extra=total()
   data.monto+=extra;data.productos_adicionales=structuredClone(commerce.extras)
   if(data.caja)data.caja.cambio_mxn-=extra
   for(const line of commerce.extras){products.find(p=>p.id_producto===line.id_producto).stock_actual-=line.cantidad;commerce.stockMoves++}
   state.flow.payment=data
   return json(data)
  }
  if(url.pathname==='/api/inventario/producto_guardar'){
   commerce.requests.push({path:url.pathname,body});const p=products.find(p=>p.id_producto===body.id)
   if(p)Object.assign(p,body);else{const created={activo:true,...body,id_producto:id(++state.counter),stock_actual:0};products.push(created);state.products.push(created)}
   return json({})
  }
  if(['/api/inventario/producto_retirar','/api/inventario/producto_reactivar','/api/inventario/producto_eliminar'].includes(url.pathname)){
   commerce.requests.push({path:url.pathname,body});const p=products.find(p=>p.id_producto===body.id)
   if(op==='producto_eliminar'){
    if(p.stock_actual||commerce.sales.some(s=>s.detalles.some(d=>d.id_producto===p.id_producto)))return json({error:'El producto tiene existencias o historial. Utiliza Retirar producto.'},409)
    products.splice(products.indexOf(p),1);state.products.splice(state.products.indexOf(p),1)
   }else{p.activo=op==='producto_reactivar';if(!p.activo)p.retiro={motivo:body.motivo,fecha:new Date().toISOString(),usuario:'Admin Norte'}}
   return json({})
  }
  if(url.pathname==='/api/inventario/mover'&&products.some(p=>p.id_producto===body.id_producto)){
   const p=products.find(p=>p.id_producto===body.id_producto);p.stock_actual+=body.cantidad;commerce.stockMoves++;return json({})
  }
  if(!url.pathname.startsWith('/api/ventas/'))return previous(input,init)
  commerce.requests.push({path:url.pathname,body})
  if(op==='catalogo')return json(products.filter(p=>p.activo&&p.venta_habilitada).map(p=>({...p,stock_disponible:p.stock_disponible??p.stock_actual,stock_fisico:p.stock_actual,control_lotes:false})))
  if(op==='configuracion')return json({tipo_cambio_caja:20,metodos:[{id_metodopago:id(200),tipo:'Efectivo'},{id_metodopago:id(201),tipo:'Tarjeta'}]})
  if(op==='recetas')return json(commerce.candidates)
  if(op==='ventas')return json(commerce.sales.filter(s=>(!url.searchParams.get('q')||JSON.stringify(s).toLowerCase().includes(url.searchParams.get('q').toLowerCase()))&&(!url.searchParams.get('estado')||s.estado===url.searchParams.get('estado'))))
  if(op==='orden_productos')return json(commerce.extras)
  if(op==='orden_producto'){
   const p=products.find(p=>p.id_producto===body.id_producto)
   if(body.cantidad>p.stock_actual)return json({error:'Existencias insuficientes.'},409)
   commerce.extras=commerce.extras.filter(l=>l.id_producto!==body.id_producto)
   if(body.cantidad>0)commerce.extras.push({id_detalle:id(900+commerce.extras.length),id_producto:p.id_producto,nombre:p.nombre,cantidad:body.cantidad,precio_unitario:p.precio_venta,subtotal:p.precio_venta*body.cantidad})
   return json(commerce.extras)
  }
  if(op==='confirmar'){
   if(body.detalles.some(l=>l.cantidad>products.find(p=>p.id_producto===l.id_producto).stock_actual))return json({error:'Existencias insuficientes.'},409)
   const amount=body.detalles.reduce((n,l)=>n+l.cantidad*products.find(p=>p.id_producto===l.id_producto).precio_venta,0)
   body.detalles.forEach(l=>{products.find(p=>p.id_producto===l.id_producto).stock_actual-=l.cantidad;commerce.stockMoves++})
   const rate=body.moneda_recibida==='USD'?20:1
   const sale={id_venta:id(950+commerce.sales.length),id_pago:id(960+commerce.sales.length),estado:'pagada',creado_en:new Date().toISOString(),monto:amount,detalles:body.detalles.map(d=>({...d,nombre:products.find(p=>p.id_producto===d.id_producto).nombre})),cliente_nombre:body.cliente_nombre||null,...(body.moneda_recibida?{caja:{cambio_mxn:body.monto_recibido*rate-amount}}:{})}
   commerce.sales.push(sale)
   return json(sale)
  }
  throw Error('Unknown commerce operation '+op)
 }
}
