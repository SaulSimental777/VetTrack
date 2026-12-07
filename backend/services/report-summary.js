function grouped(rows,key,value=()=>1,label=key) {
 const map=new Map()
 for(const row of rows){const name=String(row[key]??'Sin dato');map.set(name,(map.get(name)||0)+Number(value(row)||0))}
 return [...map].map(([name,total])=>({[label]:name,total})).sort((a,b)=>b.total-a.total)
}
function summary(report){
 const rows=report.rows,result={Registros:rows.length},frequent=key=>grouped(rows,key)[0]?.[key]||'Sin datos'
 if(['ventas','ingresos_ventas','productos_vendidos'].includes(report.id)){
  const lines=report.raw||rows,paid=lines.filter(r=>r.id_pago&&r.estado==='pagada'),income=paid.reduce((n,r)=>n+Number(r.subtotal||0),0),products=new Map(),payments=new Map()
  for(const r of paid){const key=r.id_producto||r.producto,v=products.get(key)||{name:r.producto,quantity:0,income:0};v.quantity+=Number(r.cantidad)||0;v.income+=Number(r.subtotal)||0;products.set(key,v);payments.set(r.id_pago,r.metodo||'Sin dato')}
  const rank=field=>[...products.values()].sort((a,b)=>b[field]-a[field]||a.name.localeCompare(b.name))[0]?.name||'Sin datos'
  const method=grouped([...payments.values()].map(metodo=>({metodo})),'metodo')[0]?.metodo||'Sin datos'
  if(report.id==='ventas')return {'Ventas realizadas':new Set(lines.map(r=>r.id_venta)).size,'Ingresos por ventas':income,'Producto más vendido':rank('quantity'),'Método de pago más usado':method}
  if(report.id==='ingresos_ventas')return {'Ingresos por ventas':income,'Ticket promedio de ventas':payments.size?income/payments.size:0,'Producto con mayor ingreso':rank('income'),'Método de pago más usado':method}
  return {'Producto más vendido':rank('quantity'),'Unidades vendidas':paid.reduce((n,r)=>n+Number(r.cantidad||0),0),'Ingreso generado':income,'Número de ventas':new Set(paid.map(r=>r.id_venta)).size}
 }
 if(['pacientes','pacientes_frecuentes'].includes(report.id)){result['Especie más frecuente']=frequent('especie');result['Raza más frecuente']=frequent('raza');result['Paciente con más consultas']=[...rows].filter(r=>r.consultas!=null).sort((a,b)=>b.consultas-a.consultas)[0]?.nombre||'Sin datos autorizados'}
 if(report.id==='propietarios'){if(rows.some(r=>r.mascotas!=null))result['Con pacientes']=rows.filter(r=>Number(r.mascotas)>0).length;result['Con fecha de nacimiento']=rows.filter(r=>r.fecha_nacimiento).length}
 if(['inventario','stock_bajo'].includes(report.id)){result['Productos activos']=rows.filter(r=>r.activo).length;result['Stock bajo']=rows.filter(r=>Number(r.stock_actual)>0&&Number(r.stock_actual)<=Number(r.stock_minimo)).length;result.Agotados=rows.filter(r=>report.id==='inventario'?r.activo&&Number(r.stock_disponible??r.stock_actual)===0:Number(r.stock_actual)===0).length}
 if(report.id==='caducidades'){result.Vencidos=rows.filter(r=>r.dias_restantes!=null&&r.dias_restantes<0).length;result['Vencen en 30 días']=rows.filter(r=>r.dias_restantes!=null&&r.dias_restantes>=0&&r.dias_restantes<=30).length;result['Con cantidad disponible']=rows.filter(r=>Number(r.cantidad_actual)>0).length}
 if(report.id==='citas'){result.Completadas=rows.filter(r=>r.estado==='completada').length;result.Canceladas=rows.filter(r=>r.estado==='cancelada').length;result['No asistió']=rows.filter(r=>r.estado==='no_asistio').length}
 if(report.id==='consultas'){result.Finalizadas=rows.filter(r=>r.estado==='finalizada').length;result.Pacientes=new Set(rows.map(r=>r.id_mascota||r.paciente).filter(Boolean)).size;result['Médicos participantes']=new Set(rows.map(r=>r.id_medico||r.medico).filter(Boolean)).size}
 if(['pagos','ingresos','metodos_pago','ticket_promedio','clientes_gasto','servicios_ingreso'].includes(report.id)){const payments=report.raw||rows;delete result.Registros;result.Pagos=payments.length;result['Ingresos registrados']=payments.reduce((n,r)=>n+Number(r.monto||0),0);result['Ticket promedio']=payments.length?result['Ingresos registrados']/payments.length:0;result['Método más usado']=grouped(payments,'metodo')[0]?.metodo||'Sin datos'}
 if(report.id==='servicios_solicitados'){result['Solicitudes registradas']=rows.reduce((n,r)=>n+Number(r.cantidad||0),0);result['Servicio más solicitado']=rows[0]?.servicio||'Sin datos'}
 if(report.id==='compras'){result.Importe=rows.reduce((n,r)=>n+Number(r.importe||0),0);result.Recibidas=rows.filter(r=>r.estado==='recibida').length;result.Pendientes=rows.filter(r=>r.estado==='pendiente').length}
 return result
}
module.exports={summary}
