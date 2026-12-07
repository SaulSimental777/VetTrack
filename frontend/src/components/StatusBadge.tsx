const labels: Record<string, string> = { atrasada:'Atrasada',suspendido:'Suspendido',abierto:'Abierto',en_revision:'En revisión',en_proceso:'En proceso',resuelto:'Resuelto',cerrado:'Cerrado',baja:'Baja',normal:'Normal',alta:'Alta',no_recibida:'No recibida',programada: 'Programada', confirmada: 'Confirmada', en_espera: 'En espera', en_consulta: 'En consulta', completada: 'Completada', cancelada: 'Cancelada', no_asistio: 'No asistió', pendiente: 'Pendiente', recibida: 'Recibida', procesada: 'Procesada', anulada: 'Anulada', en_curso: 'En curso', finalizada: 'Finalizada', entregada: 'Entregada', active: 'Activo', inactive: 'Inactivo', activo: 'Activo', inactivo: 'Inactivo', vigente: 'Vigente', caducado: 'Caducado', agotado: 'Agotado', proximo_a_caducar: 'Próximo a caducar', stock_bajo: 'Stock bajo' }
Object.assign(labels, { no_entregada: 'No entregada', pagada: 'Pagada', lista_para_pago: 'Lista para pago', solicitado: 'Solicitado', finalizado: 'Finalizado', legacy: 'Histórico' })
function statusLabel(value: string) { return labels[value.toLocaleLowerCase('es').replaceAll(' ', '_').normalize('NFD').replace(/[\u0300-\u036f]/g, '')] || value.replaceAll('_', ' ') }
export function StatusBadge({ value }: { value: string }) {
 const state = value.toLocaleLowerCase('es').replaceAll(' ', '_').normalize('NFD').replace(/[\u0300-\u036f]/g, '')
 const tone = ['suspendido','alta','cancelada','caducado','inactivo','inactive','no_asistio','anulada'].includes(state) ? 'danger'
  : ['atrasada','no_recibida','abierto','en_revision','pendiente','en_espera','proximo_a_caducar','stock_bajo','agotado','solicitado','lista_para_pago','no_entregada'].includes(state) ? 'warning'
  : ['en_consulta','en_curso','en_proceso','programada','confirmada'].includes(state) ? 'progress'
  : ['resuelto','cerrado','normal','completada','recibida','procesada','finalizada','entregada','active','activo','vigente','pagada','finalizado'].includes(state) ? 'success' : 'neutral'
 return <span className={`status-badge ${tone}`}>{statusLabel(value)}</span>
}
