// Source permissions are checked again inside the database RPC.
const groups = [
 ['Clientes y pacientes', [['propietarios','Propietarios','propietarios'],['pacientes','Pacientes','pacientes'],['pacientes_frecuentes','Pacientes frecuentes','pacientes'],['perfil_clientes','Perfil de clientes','propietarios']]],
 ['Citas y operación', [['citas','Agenda de citas','citas'],['actividad_citas','Actividad de citas','citas'],['servicios_solicitados','Servicios más solicitados','citas'],['demanda_horario','Demanda por horario','citas']]],
 ['Clínica', [['consultas','Consultas','consultas'],['diagnosticos','Diagnósticos','diagnosticos'],['medicamentos','Medicamentos','recetas'],['vacunas','Vacunas','vacunas'],['desparasitaciones','Desparasitación','desparasitacion'],['estudios','Estudios clínicos','estudios'],['historial','Expediente','expediente'],['tratamientos','Tratamientos','tratamientos']]],
 ['Médicos', [['actividad_medico','Actividad por médico','consultas'],['carga_trabajo','Carga de trabajo','citas'],['servicios_medico','Servicios por médico','citas']]],
 ['Finanzas', [['ingresos','Ingresos registrados','pagos'],['pagos','Pagos','pagos'],['metodos_pago','Métodos de pago','pagos'],['servicios_ingreso','Servicios con mayor ingreso registrado','pagos'],['ticket_promedio','Ticket promedio','pagos'],['clientes_gasto','Clientes con mayor gasto registrado','pagos']]],
 ['Inventario y compras', [['inventario','Inventario actual','inventario'],['stock_bajo','Stock crítico','inventario'],['uso_inventario','Productos más utilizados','inventario'],['productos_comprados','Productos más comprados','compras'],['caducidades','Lotes y caducidades','inventario'],['compras','Compras','compras'],['proveedores','Proveedores','proveedores']]],
 ['Administración', [['ordenes','Órdenes de cobro','orden_recepcion'],['servicios','Servicios','servicios'],['usuarios','Usuarios','usuarios']]],
]
const catalog = groups.flatMap(([area, items]) => items.map(([id,title,module]) => ({ id,title,area,permission:`${module}.ver` })))
catalog.push({id:'servicios_realizados',title:'Servicios realizados',area:'Citas y operación',permission:'citas.ver'})
catalog.push({id:'productos_utilizados',title:'Productos más utilizados',area:'Inventario y compras',permission:'inventario.movimientos'})
const movements=catalog.find(r=>r.id==='uso_inventario');movements.title='Movimientos de consumo';movements.permission='inventario.movimientos'
const source = { pacientes_frecuentes:'pacientes',perfil_clientes:'propietarios',actividad_citas:'citas',servicios_solicitados:'citas',demanda_horario:'citas',actividad_medico:'consultas',carga_trabajo:'citas',servicios_medico:'citas',ingresos:'pagos',metodos_pago:'pagos',servicios_ingreso:'pagos',ticket_promedio:'pagos',clientes_gasto:'pagos',stock_bajo:'inventario',productos_comprados:'compras' }
source.actividad_medico='citas';source.servicios_realizados='citas'
source.productos_utilizados='uso_inventario'
catalog.push({id:'productos_vendidos',title:'Productos más vendidos',area:'Inventario y compras',permission:'inventario.movimientos'})
source.productos_vendidos='productos_vendidos'
catalog.push({id:'movimientos_inventario',title:'Movimientos de inventario',area:'Inventario y compras',permission:'inventario.movimientos'})
source.movimientos_inventario='movimientos'
module.exports = { catalog, source }
// Sales lines and their paid income share one authorized commercial source.
for (const [id,title] of [['ventas','Ventas'],['ingresos_ventas','Ingresos por ventas']]) {
 catalog.push({id,title,area:'Finanzas',permission:'inventario.vender',permissions:['inventario.ver','pagos.ver'],roles:['admin','recepcionista']})
 source[id]='ventas'
}
