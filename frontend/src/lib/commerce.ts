import { apiFetch } from './api'
export interface SaleLine { unidad?: string; id_detalle?: string; id_producto: string; nombre?: string; cantidad: number; precio_unitario?: number; subtotal?: number; id_orden_receta?: string; id_receta_detalle?: string }
export interface PrescriptionSale { id_orden: string; id_detalle: string; id_producto: string; nombre: string; cantidad: number; paciente: string; propietario: string }
export interface SaleResult { id_venta: string; id_pago: string; monto: number; ya_registrado: boolean; caja?: { cambio_mxn: number; moneda_recibida: string; monto_recibido: number } | null }
export interface SaleRecord { id_orden?: string | null; fecha?: string; id_venta: string; estado: string; cliente_nombre: string | null; creado_en: string; id_pago: string | null; monto: number | null; detalles?: SaleLine[] }
export interface SaleConfig { tipo_cambio_caja: number | null; metodos: { id_metodopago: string; tipo: string }[] }
export const commerceAction = <T = unknown>(operation: string, data: object, signal?: AbortSignal) => apiFetch<T>('/api/ventas/'+operation, { method: 'POST', body: JSON.stringify(data), signal })
