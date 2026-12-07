import type { Product } from '../lib/inventory'
import { validUnit } from '../lib/product-quantity'
import { clinicDateTime } from '../lib/operations'
export function StockBalance({ product }: { product: Product }) {
  const available=Number(product.stock_disponible??product.stock_actual),physical=Number(product.stock_fisico??product.stock_actual)
  return <div className="stock-balance"><strong>Disponible: {available}</strong><span>Físico: {physical}</span><span>{validUnit(product.unidad)?'Unidad: '+product.unidad:'Revisar unidad: '+product.unidad}</span>{product.venta_habilitada===false&&<small>Solo uso interno / no vendible</small>}{product.motivo_disponibilidad&&<small>{product.motivo_disponibilidad}</small>}{!product.activo&&product.retiro&&<small>Retirado: {clinicDateTime(product.retiro.fecha)} · {product.retiro.usuario||'Usuario registrado'} · {product.retiro.motivo}</small>}</div>
}
