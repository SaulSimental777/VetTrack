const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const names={nombre:'Nombre',fecha:'Fecha',hora:'Hora',paciente:'Paciente',propietario:'Propietario',medico:'Médico',telefono:'Teléfono',correo:'Correo',direccion:'Dirección',fecha_nacimiento:'Fecha de nacimiento',edad:'Edad (años)',sexo:'Sexo',mascotas:'Cantidad de pacientes',nombres_mascotas:'Pacientes',fecha_registro:'Fecha de registro',especie:'Especie',raza:'Raza',peso_actual:'Peso (kg)',citas:'Citas',consultas:'Consultas',ultima_consulta:'Última consulta',servicio_mas_frecuente:'Servicio más frecuente',servicios:'Servicios',importe_registrado:'Importe registrado',estado:'Estado',motivo:'Motivo',diagnostico_principal:'Diagnóstico principal',tipo:'Tipo',descripcion:'Descripción',indicacion:'Diagnóstico / indicación',producto:'Producto',sku:'SKU',stock_actual:'Stock actual',stock_minimo:'Stock mínimo',estado_stock:'Estado de stock',precio_compra:'Precio de compra',precio_venta:'Precio de venta',valor_stock:'Valor estimado (costo)',precio:'Precio',duracion_minutos:'Duración (min)',activo:'Activo',importe:'Importe',cantidad:'Cantidad',productos:'Productos',proveedor:'Proveedor',referencia:'Referencia',monto:'Ingreso registrado',metodo:'Método de pago',numero_lote:'Número de lote',cantidad_actual:'Cantidad disponible',dias_restantes:'Días restantes',diagnostico:'Diagnóstico',frecuencia:'Frecuencia',medicamento:'Medicamento',principio_activo:'Principio activo',prescripciones:'Prescripciones',pacientes:'Pacientes',medicos:'Médicos',vacuna:'Vacuna',proxima_aplicacion:'Próxima aplicación',proxima_fecha:'Próximo control',resultado:'Resultado',duracion:'Duración',indicaciones:'Indicaciones',compras:'Compras',monto_recibido:'Importe recibido',productos_suministrados:'Productos suministrados',rol:'Rol',total:'Cantidad',porcentaje:'Porcentaje',tipo_salida:'Tipo de salida',perfil:'Perfil',citas_completadas:'Citas completadas',consultas_atendidas:'Consultas atendidas',pacientes_atendidos:'Pacientes atendidos',servicios_realizados:'Servicios realizados',pagos:'Pagos',ingresos_registrados:'Ingresos registrados',ticket_promedio:'Ticket promedio',servicio:'Servicio'}
Object.assign(names,{folio_venta:'Venta',tipo_venta:'Origen de venta',cliente:'Cliente',precio_unitario:'Precio unitario congelado',subtotal:'Subtotal de producto',total_venta:'Total de productos de la venta',total_pago:'Total del pago',moneda:'Moneda recibida',tipo_cambio:'Tipo de cambio aplicado',usuario:'Registró',stock_disponible:'Stock disponible',stock_no_disponible:'Stock no disponible',unidad:'Unidad'})
const layouts={
 propietarios:'nombre telefono correo direccion fecha_nacimiento edad sexo mascotas nombres_mascotas fecha_registro',
 pacientes:'paciente especie raza sexo fecha_nacimiento edad peso_actual propietario citas consultas ultima_consulta servicio_mas_frecuente',
 citas:'fecha hora paciente propietario medico servicios importe_registrado estado motivo',
 consultas:'fecha paciente propietario medico motivo diagnostico_principal estado',
 historial:'fecha tipo paciente medico descripcion indicacion',
 inventario:'producto tipo sku stock_disponible stock_actual stock_no_disponible unidad stock_minimo estado_stock precio_compra precio_venta valor_stock activo',
 compras:'fecha proveedor productos cantidad importe estado referencia',
 pagos:'fecha propietario paciente metodo monto',
 ventas:'fecha folio_venta tipo_venta cliente producto cantidad precio_unitario subtotal total_venta total_pago moneda tipo_cambio metodo usuario estado',
 ingresos_ventas:'fecha total',
 ordenes:'fecha paciente propietario estado',
 servicios:'nombre descripcion precio duracion_minutos activo',
 caducidades:'producto numero_lote cantidad_actual fecha dias_restantes estado',
 proveedores:'nombre telefono correo direccion compras monto_recibido productos_suministrados activo',
 usuarios:'nombre correo telefono rol activo',
 diagnosticos:'fecha diagnostico tipo paciente medico frecuencia',
 medicamentos:'medicamento principio_activo prescripciones pacientes medicos',
 vacunas:'fecha vacuna paciente proxima_aplicacion',
 desparasitaciones:'fecha producto paciente proxima_fecha',
 estudios:'fecha tipo nombre paciente resultado',
 tratamientos:'fecha paciente descripcion indicaciones duracion',
 uso_inventario:'fecha producto tipo cantidad motivo',
 servicios_solicitados:'servicio cantidad porcentaje',
 servicios_medico:'medico total',
 servicios_realizados:'fecha paciente medico servicio precio_aplicado duracion_aplicada',
 productos_utilizados:'producto cantidad tipo_salida',
 productos_vendidos:'ranking producto cantidad numero_ventas ingreso_generado precio_promedio participacion ultima_venta',
}
Object.assign(names,{ranking:'Ranking',numero_ventas:'Número de ventas',ingreso_generado:'Ingreso generado',precio_promedio:'Precio promedio de venta',participacion:'Participación sobre ingreso vendido',ultima_venta:'Última venta'})
layouts.movimientos_inventario='fecha producto tipo cantidad motivo usuario'
const aliases={pacientes_frecuentes:'pacientes',stock_bajo:'inventario'}
names.precio_aplicado='Importe registrado';names.duracion_aplicada='Duración'
const labels={masculino:'Masculino',femenino:'Femenino',otro:'Otro',no_especificado:'Prefiero no especificar',admin:'Administrador',recepcionista:'Recepcionista',medico:'Médico',programada:'Programada',confirmada:'Confirmada',en_espera:'En espera',en_consulta:'En consulta',completada:'Completada',cancelada:'Cancelada',no_asistio:'No asistió',en_curso:'En curso',finalizada:'Finalizada',pendiente:'Pendiente',recibida:'Recibida',no_recibida:'No recibida',procesada:'Procesada',anulada:'Anulada',realizado:'Realizado',medicamento:'Medicamento',insumo:'Insumo',venta_libre:'Venta libre',consulta:'Consulta',diagnostico:'Diagnóstico',receta:'Receta',tratamiento:'Tratamiento',vacuna:'Vacuna',desparasitacion:'Desparasitación',estudio:'Estudio',servicio:'Servicio',uso_clinico:'Uso clínico',venta:'Venta registrada',salida:'Otra salida',entrada:'Entrada',ajuste:'Ajuste',compra:'Compra',vencido:'Vencido',proximo:'Próximo a vencer',vigente:'Vigente',presuntivo:'Presuntivo',definitivo:'Definitivo',laboratorio:'Laboratorio',radiografia:'Radiografía',ultrasonido:'Ultrasonido'}
Object.assign(labels,{mostrador:'Punto de Venta',pagada:'Pagada',entregada_sin_pago:'Entregada sin pago registrado'})
const isDate=key=>['fecha','fecha_nacimiento','fecha_registro','ultima_consulta','ultima_venta','proxima_aplicacion','proxima_fecha'].includes(key)
const isMoney=key=>key==='ingreso_generado'||/precio|importe|monto|ingresos|ticket|valor_stock|subtotal|total_venta|total_pago/.test(key)
const calendar=value=>{
 if(!value)return null
 const s=String(value)
 if(s.length>10&&/(Z|[+-]\d\d:\d\d)$/.test(s))return new Intl.DateTimeFormat('en-CA',{timeZone:'America/Tijuana',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(s))
 return s.slice(0,10)
}
const dateLabel=value=>{const d=calendar(value);return d?d.split('-').reverse().join('/'):''}
const clean=value=>value==null?'':typeof value==='boolean'?(value?'Sí':'No'):typeof value==='object'?'':typeof value==='string'&&UUID.test(value)?'':value
function presentReport(report){
 const id=aliases[report.id]||report.id
 const keys=(layouts[id]?.split(' ')||[...new Set(report.rows.flatMap(Object.keys))].filter(k=>names[k])).filter(k=>!(report.hideCosts&&['precio_compra','valor_stock'].includes(k)))
 const financial=['ingresos_ventas','ingresos','metodos_pago','servicios_ingreso','clientes_gasto'].includes(id)
 const columns=keys.map(key=>({key,label:id==='productos_vendidos'&&key==='cantidad'?'Cantidad vendida':key==='usuario'&&id==='movimientos_inventario'?'Realizado por':key==='total'&&financial?'Ingreso registrado':key==='fecha'&&id==='caducidades'?'Fecha de caducidad':names[key]||key,type:isDate(key)?'date':isMoney(key)||(key==='total'&&financial)?'money':['porcentaje','participacion'].includes(key)?'percent':'text',width:['descripcion','indicacion','direccion','productos','servicios','medicamento','indicaciones'].includes(key)?48:['telefono','correo','nombre','paciente','propietario','medico','servicio','producto','perfil'].includes(key)?30:22}))
 const rows=report.rows.map(row=>Object.fromEntries(keys.map(key=>{
  const original=row[key]??(key==='paciente'&&id==='pacientes'?row.nombre:key==='edad'?row.edad_anios:key==='producto'&&id==='inventario'?row.nombre:undefined)
  const value=clean(original);const duration=key==='duracion_aplicada'&&value!==''?`${Math.floor(Number(value)/60)?Math.floor(Number(value)/60)+' h ':''}${Number(value)%60} min`:value
  return [key,isDate(key)?dateLabel(value):key==='duracion_aplicada'?duration:['sexo','rol','estado','tipo','tipo_salida','tipo_venta'].includes(key)?labels[value]||value:value]
 })))
 return {columns,rows}
}
module.exports={presentReport,calendar,dateLabel,labels,isDate,isMoney}
