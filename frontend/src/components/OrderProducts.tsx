import { validSaleQuantity, fractionalUnit } from '../lib/product-quantity'
import { useState } from 'react'
import { usePermissions } from '../lib/permissions'
import { commerceAction } from '../lib/commerce'
import type { SaleLine } from '../lib/commerce'
import type { Product } from '../lib/inventory'
import { money, operationError, useOperationMutation, useOperationResource } from '../lib/operations'
import { SearchableSelect } from './SearchableSelect'
import { OperationNotice } from './OperationsUI'

export function OrderProducts({ order, closed = false, onChanged }: { order: string; closed?: boolean; onChanged: () => void }) {
  const { can, access } = usePermissions()
  const allowed = ['admin','recepcionista'].includes(access.rol) && can('orden_recepcion.ver')
  const editable = allowed && can('inventario.vender') && can('orden_recepcion.procesar') && can('pagos.ver') && !closed
  const rows = useOperationResource<SaleLine[]>(allowed?'/api/ventas/orden_productos?id_orden='+order:null)
  const catalog = useOperationResource<Product[]>(editable && can('inventario.ver')?'/api/ventas/catalogo':null)
  const [product,setProduct]=useState(''),[quantity,setQuantity]=useState('1'),[adding,setAdding]=useState(false),[error,setError]=useState('')
  const mutation=useOperationMutation()
  const save=async(id:string,amount:number)=>{
    const controller=mutation.start();if(!controller)return;setError('')
    try{await commerceAction('orden_producto',{id_orden:order,id_producto:id,cantidad:amount},controller.signal);if(!controller.signal.aborted){rows.reload();onChanged();setAdding(false);setProduct('');setQuantity('1')}}catch(cause){if(!controller.signal.aborted)setError(operationError(cause))}finally{mutation.finish(controller)}
  }
  if(!allowed)return null
  const selected=catalog.data?.find(p=>p.id_producto===product)
  const selectable=catalog.data?.filter(p=>p.tipo_producto!=='medicamento'||(!p.requiere_receta&&p.grupo_prescripcion==='III'))
  return <section className="operations-form-section"><h4>Productos adicionales</h4>{rows.data?.map(line=><div className="operations-service-option" key={line.id_detalle}><span>{line.nombre} × {line.cantidad}</span><strong>{money(line.subtotal||0)}</strong>{editable&&<button type="button" className="users-link-button" disabled={mutation.pending} onClick={()=>void save(line.id_producto,0)}>Quitar</button>}</div>)}{rows.error&&<OperationNotice error>{rows.error}</OperationNotice>}{!closed&&!rows.data?.length&&<p className="users-help">Puedes agregar productos de venta antes de cobrar. No se descuenta stock hasta confirmar el pago.</p>}{editable&&!adding&&<button type="button" className="users-secondary-button" onClick={()=>setAdding(true)}>+ Agregar producto</button>}{editable&&adding&&<div><div className="users-form-grid"><div className="users-field"><label htmlFor={'additional-product-'+order}>Producto vendible</label><SearchableSelect id={'additional-product-'+order} value={product} onChange={e=>setProduct(e.target.value)} options={selectable?.map(p=>({value:p.id_producto,label:p.nombre+' · '+money(p.precio_venta)+' · Stock '+p.stock_actual}))||[]}/></div><div className="users-field"><label htmlFor={'additional-quantity-'+order}>Cantidad</label><input id={'additional-quantity-'+order} type="number" min={selected&&fractionalUnit(selected.unidad)?0.001:1} step={selected&&fractionalUnit(selected.unidad)?0.001:1} value={quantity} onChange={e=>setQuantity(e.target.value)}/></div></div>{selected&&<p>Importe estimado: {money(Number(selected.precio_venta)*Number(quantity))}</p>}<p className="users-help">Los medicamentos que requieren receta se resuelven en las entregas de su orden VetTrack.</p><div className="operations-actions"><button type="button" className="primary-button" disabled={!selected||!validSaleQuantity(Number(quantity),selected.unidad)||mutation.pending} onClick={()=>void save(product,Number(quantity))}>Agregar a la orden</button><button type="button" className="users-secondary-button" onClick={()=>setAdding(false)}>Cancelar producto</button></div>{catalog.error&&<OperationNotice error>{catalog.error}</OperationNotice>}</div>}{error&&<OperationNotice error>{error}</OperationNotice>}</section>
}
