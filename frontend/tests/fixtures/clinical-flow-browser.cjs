// Presentation fixtures only. Business invariants are tested with real local SQL.
module.exports=function(){
 const previous=window.fetch.bind(window),state=window.__finalSmoke,id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0')
 const now=new Date().toISOString(),json=data=>new Response(JSON.stringify(data),{headers:{'Content-Type':'application/json'}})
 const context={clinica:{nombre:'Clínica Norte',direccion:'Domicilio de prueba'},medico:{id:id(21),nombre:'MVZ Norte',cedula_profesional:'12345678'},paciente:{nombre:'Marvin',especie:'Gato'},propietario:{nombre:'Jaziel'}}
 const bundle={consulta:{id_consulta:id(70),id_mascota:id(50),id_medico:id(21),id_cita:id(61),fecha_inicio:now,estado:'en_curso',revision:1,motivo_consulta:'Consulta de prueba'},contexto:context,diagnosticos:[],tratamientos:[],estudios:[],vacunas:[],desparasitaciones:[],servicios:[{nombre:'Consulta general',precio_aplicado:450,duracion_aplicada:30}],receta:null,documentos:[]}
 const delivery={id_detalle:id(92),id_producto:id(101),nombre:'Recetado para llevar',cantidad:1,entregada:false,entregado:false,estado_entrega:'pendiente',stock_actual:10,grupo_prescripcion:'III',subtotal:null}
 const order={id_orden:id(80),id_consulta:id(70),revision:1,estado:'pendiente',estado_cobro:'pendiente',creado_en:now,contenido:{paciente:context.paciente,propietario:context.propietario,medico:context.medico,servicios:bundle.servicios,productos:[{nombre:delivery.nombre,cantidad:1,entregar:true}],productos_aplicados:[{nombre:'Producto consumido',cantidad:2,subtotal:80}],observaciones_administrativas:null,proxima_cita:null}}
 state.products.push({...state.products[0],id_producto:id(101),nombre:'Medicación vinculada',tipo_producto:'medicamento',grupo_prescripcion:'III',stock_actual:10})
 const flow=state.flow={bundle,order,delivery,requests:[],records:[],stock:10,payment:null}
 const billingState=()=>order.estado==='anulada'?'anulada':flow.payment?'pagada':delivery.estado_entrega==='pendiente'?'pendiente':'lista_para_pago'
 const preview=()=>({id_orden:order.id_orden,id_consulta:id(70),id_cita:id(61),propietario:context.propietario,paciente:context.paciente,medico:context.medico,fecha:now,estado:order.estado,estado_cobro:billingState(),total:order.estado==='anulada'?null:530+(delivery.entregada?40:0),servicios:bundle.servicios,productos:[delivery],productos_aplicados:order.contenido.productos_aplicados,entregas_pendientes:delivery.estado_entrega==='pendiente'?1:0,tipo_cambio_caja:20,pago:flow.payment})
 window.fetch=async(input,init={})=>{
  const url=new URL(typeof input==='string'?input:input.url,location.href),method=init.method||'GET',body=typeof init.body==='string'?JSON.parse(init.body):{}
  const handled=url.pathname.includes('/flujo/')||url.pathname.startsWith('/api/clinica/consultas/')||url.pathname.endsWith('/expediente')||url.pathname==='/api/clinica/ordenes'||url.pathname.startsWith('/api/inventario/receta_')||url.pathname==='/api/inventario/entregas_receta'||['/api/operacion/orden_pago','/api/operacion/metodos_pago','/api/operacion/pago_registrar','/api/operacion/pagos'].includes(url.pathname)||url.pathname.endsWith('/recibo')
  if(!handled)return previous(input,init)
  flow.requests.push({path:url.pathname,body,method})
  if(url.pathname.includes('/flujo/')){
   if(Object.hasOwn(body,'id_mascota'))return new Response(JSON.stringify({error:'Patient is canonical in the route'}),{status:400,headers:{'Content-Type':'application/json'}})
   if(body.captura_tipo){body.registro_tipo=body.captura_tipo==='antecedente'?'antecedente':'aplicacion';body.origen=body.captura_tipo==='clinica'?'esta_clinica':'propietario';body.evidencia=body.captura_tipo==='antecedente'?'referida':'verificada'}
   const kind=url.pathname.split('/').at(-1),pk=kind==='vacuna'?'id_vacuna':kind==='desparasitacion'?'id_desparasitacion':'id_estudio'
   let record=body.id?flow.records.find(r=>r.row[pk]===body.id):undefined
   if(record)Object.assign(record.row,body,kind==='estudio'&&body.estado==='finalizado'?{completado_en:now}:{})
   else {record={kind,row:{...body,id_mascota:id(50),solicitud:{...body,id_mascota:id(50)},[pk]:id(++state.counter),registrado_en:now}};flow.records.push(record);if(body.id_producto){flow.stock-=body.cantidad;record.row.id_movimiento=id(++state.counter)}}
   bundle[{vacuna:'vacunas',desparasitacion:'desparasitaciones',estudio:'estudios'}[kind]]=flow.records.filter(r=>r.kind===kind&&r.row.id_consulta===id(70)).map(r=>r.row)
   return json({registro:record.row,consulta:body.id_consulta?bundle:null,ya_registrado:false})
  }
  if(url.pathname.endsWith('/expediente'))return json({paciente:context.paciente,entradas:flow.records.map(r=>({id:r.row.id_estudio||r.row.id_vacuna||r.row.id_desparasitacion,tipo:r.kind,fecha:now,id_consulta:r.row.id_consulta||null,descripcion:r.row.nombre||r.row.producto,datos:r.row})),hay_mas:false})
  if(url.pathname.endsWith('/registros/receta')){bundle.receta={detalles:body.detalles.map((d,i)=>({...d,id_detalle:id(90+i)}))};return json(bundle)}
  if(url.pathname.endsWith('/finalizar')){bundle.consulta.estado='finalizada';bundle.documentos=[{id_documento:id(95),revision:1,tipo:'nota_consulta',creado_en:now}];return json(bundle)}
  if(url.pathname.startsWith('/api/clinica/consultas/')){if(method==='PUT')Object.assign(bundle.consulta,body);return json(bundle)}
  if(url.pathname==='/api/clinica/ordenes')return json([{...order,estado_cobro:billingState()}])
  if(url.pathname.endsWith('/entregas_receta'))return json([delivery])
  if(url.pathname.endsWith('/receta_no_entregar')){delivery.estado_entrega='no_entregada';delivery.motivo_no_entrega=body.motivo;delivery.detalle_no_entrega=body.detalle;order.estado_cobro='lista_para_pago';return json({})}
  if(url.pathname.endsWith('/receta_entregar')){delivery.estado_entrega='entregada';delivery.entregada=true;delivery.subtotal=40;flow.stock--;return json({})}
  if(url.pathname.endsWith('/orden_pago'))return json(preview())
  if(url.pathname.endsWith('/metodos_pago'))return json([{id_metodopago:id(200),tipo:'Efectivo'},{id_metodopago:id(201),tipo:'Tarjeta'}])
  if(url.pathname.endsWith('/pago_registrar')){const total=preview().total,rate=body.moneda_recibida==='USD'?20:1;flow.payment={id_pago:id(96),monto:total,fecha_pago:now,metodo:'Efectivo',caja:{moneda_recibida:body.moneda_recibida,monto_recibido:body.monto_recibido,tipo_cambio:rate,equivalente_mxn:body.monto_recibido*rate,cambio_mxn:body.monto_recibido*rate-total}};order.estado_cobro='pagada';return json(flow.payment)}
  if(url.pathname.endsWith('/recibo'))return new Response('%PDF-1.4\nMock receipt',{headers:{'Content-Type':'application/pdf'}})
  if(url.pathname==='/api/operacion/pagos')return json({pagos:flow.payment?[{...flow.payment,id_orden:id(80),paciente:context.paciente,propietario:context.propietario}]:[],pendientes:flow.payment?[]:[{id_orden:id(80),fecha:now,paciente:context.paciente,propietario:context.propietario}]})
  return previous(input,init)
 }
}
