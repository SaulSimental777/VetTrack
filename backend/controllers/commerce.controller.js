const { validarCampos, validarId, texto, fechaHora, datoRPC, responderError, fallar } = require('./operacion.shared')
const { validSaleQuantity } = require('../services/product-quantity')
const { filters: reportFilters } = require('../services/reports')
const specs = {
  catalogo: ['inventario.ver', []], configuracion: ['inventario.vender', []], recetas: ['inventario.vender', []],
  ventas: ['inventario.vender', []], venta: ['inventario.vender', ['id_venta']],
  orden_productos: ['orden_recepcion.ver', ['id_orden']], orden_producto: ['inventario.vender', ['id_orden', 'id_producto', 'cantidad']],
  confirmar: ['inventario.vender', ['id_venta', 'idempotencia', 'detalles', 'cliente_nombre', 'id_metodopago', 'fecha_pago', 'moneda_recibida', 'monto_recibido']],
}
const quantity = (value, zero = false) => {
  if (typeof value !== 'number' || !Number.isFinite(value) || (zero ? value < 0 : value <= 0) || value > 999999999 || Math.abs(value * 1000 - Math.round(value * 1000)) > .00001) fallar(400, 'Cantidad no válida.')
  return value
}
function validate(op, source) {
  if (op === 'ventas') {
    const selected = reportFilters(source)
    if (Object.keys(selected).some(k => !['desde','hasta','q','estado','vista'].includes(k))) fallar(400, 'Filtro de ventas no permitido.')
    return selected
  }
  validarCampos(source, specs[op][1]); const data = {}
  for (const [key, value] of Object.entries(source)) {
    if (key === 'idempotencia' || key.startsWith('id_')) data[key] = validarId(value)
    else if (key === 'cantidad') data[key] = quantity(value, op === 'orden_producto')
    else if (key === 'monto_recibido') {
      if (typeof value !== 'number' || !Number.isFinite(value) || value < 0 || value > 999999999 || Math.abs(value * 100 - Math.round(value * 100)) > .00001) fallar(400, 'Monto recibido no válido.')
      data[key] = value
    } else if (key === 'fecha_pago') data[key] = fechaHora(value)
    else if (key === 'detalles') {
      if (!Array.isArray(value) || !value.length || value.length > 100) fallar(400, 'Agrega de uno a cien productos.')
      data.detalles = value.map(line => {
        validarCampos(line, ['id_producto', 'cantidad', 'id_orden_receta', 'id_receta_detalle'])
        if (Boolean(line.id_orden_receta) !== Boolean(line.id_receta_detalle)) fallar(400, 'Selecciona una receta válida registrada en VetTrack.')
        return { id_producto: validarId(line.id_producto), cantidad: quantity(line.cantidad), ...(line.id_orden_receta ? { id_orden_receta: validarId(line.id_orden_receta), id_receta_detalle: validarId(line.id_receta_detalle) } : {}) }
      })
      if (new Set(data.detalles.map(x => x.id_producto)).size !== data.detalles.length) fallar(400, 'No repitas un producto; cambia su cantidad.')
    } else data[key] = texto(value, key, 200)
  }
  if (['venta'].includes(op) && !data.id_venta) fallar(400, 'Selecciona una venta.')
  if (op.startsWith('orden_') && !data.id_orden) fallar(400, 'Selecciona una orden.')
  if (op === 'orden_producto' && (!data.id_producto || data.cantidad == null)) fallar(400, 'Selecciona el producto y su cantidad.')
  if (op === 'confirmar' && (!data.idempotencia || !data.id_metodopago || (!data.id_venta && !data.detalles))) fallar(400, 'Completa productos, método y clave de venta.')
  if (data.moneda_recibida && !['MXN', 'USD'].includes(data.moneda_recibida)) fallar(400, 'Selecciona MXN o USD.')
  return data
}
const execute = async (req, res) => {
  try {
    const op = req.params.operacion
    if (!Object.hasOwn(specs, op)) fallar(404, 'Operación no disponible.')
    const perms = req.clinicAccess.permisos
    if (!perms.includes(specs[op][0])) fallar(403, 'No tienes permiso para esta operación.')
    if (op !== 'catalogo' && !['admin', 'recepcionista'].includes(req.clinicAccess.rol)) fallar(403, 'Se requiere una cuenta administrativa de clínica.')
    const required = { confirmar: ['inventario.ver', 'pagos.ver', 'pagos.crear'], orden_producto: ['inventario.ver', 'orden_recepcion.ver', 'orden_recepcion.procesar', 'pagos.ver'], recetas: ['orden_recepcion.ver', 'inventario.entregar'], configuracion: ['pagos.ver'] }[op] || []
    if (required.some(p => !perms.includes(p))) fallar(403, 'Faltan permisos de venta, entrega u orden de cobro.')
    if (req.method === 'GET' && ['confirmar', 'orden_producto'].includes(op)) fallar(405, 'Esta operación requiere POST.')
    const data = validate(op, (req.method === 'GET' ? req.query : req.body) || {})
    if (op === 'confirmar' && data.detalles?.some(line => line.id_receta_detalle) && ['orden_recepcion.ver','orden_recepcion.procesar','inventario.entregar'].some(p => !perms.includes(p))) fallar(403, 'Faltan permisos para la entrega de la receta VetTrack.')
    const lines = op === 'confirmar' ? data.detalles || [] : op === 'orden_producto' && data.cantidad > 0 ? [data] : []
    if (lines.length) {
      // Product tables are intentionally not exposed to authenticated SELECT.
      // Resolve units and active eligibility through the existing guarded catalog.
      const products = datoRPC(await req.supabase.rpc('vettrack_comercio', { p_operacion: 'catalogo', p_datos: {} }))
      for (const line of lines) {
        const product = products?.find(p => p.id_producto === line.id_producto)
        if (!product) fallar(404, 'Producto no disponible en esta clínica.')
        if (!validSaleQuantity(line.cantidad, product.unidad)) fallar(400, 'Cantidad no válida para la unidad del producto. Las piezas, cajas y paquetes requieren enteros; revisa la unidad configurada.')
      }
    }
    const result = await req.supabase.rpc('vettrack_comercio', { p_operacion: op, p_datos: data })
    if (result.error?.code === '23514') {
      const messages = ['Este medicamento requiere una receta válida registrada en VetTrack.', 'Este producto es solo para uso interno', 'Existencias insuficientes', 'Configura el tipo de cambio de caja antes de recibir USD', 'El efectivo recibido no cubre el total', 'La entrega de la receta no está disponible o cambió su cantidad', 'Requiere control autorizado; no se permite esta entrega', 'El cobro ya está consolidado o la orden fue anulada', 'Clave reutilizada con otros datos', 'Resuelve el medicamento recetado desde las entregas de su orden']
      if (messages.includes(result.error.message)) fallar(409, result.error.message)
    }
    return res.json(datoRPC(result))
  } catch (error) { return responderError(res, error) }
}
module.exports = { execute, validate }
