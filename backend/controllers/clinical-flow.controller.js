const { validarCampos, validarId, texto, fecha, datoRPC, responderError, fallar } = require('./operacion.shared')
const fields = {
  vacuna: ['captura_tipo', 'registro_tipo', 'origen', 'evidencia', 'nombre', 'laboratorio', 'lote', 'fecha_aplicacion', 'proxima_aplicacion', 'observaciones', 'id_producto', 'cantidad', 'archivo_adjunto'],
  desparasitacion: ['captura_tipo', 'registro_tipo', 'origen', 'evidencia', 'producto', 'dosis', 'peso', 'fecha', 'proxima_fecha', 'observaciones', 'id_producto', 'cantidad', 'archivo_adjunto'],
  estudio: ['tipo', 'nombre', 'indicacion', 'fecha_solicitud', 'estado', 'origen', 'fecha', 'resultado', 'observaciones', 'archivo_adjunto', 'archivo_url'],
}
const validateFlow = (kind, body) => {
  if (!Object.hasOwn(fields, kind)) fallar(400, 'Tipo de registro no válido.')
  validarCampos(body, ['id', 'id_consulta', 'idempotencia', ...fields[kind]])
  if (kind === 'estudio' && !body.id && ['archivo_adjunto', 'archivo_url'].some(key => Object.hasOwn(body, key))) fallar(400, 'Guarda el estudio antes de adjuntar un archivo.')
  const data = {}
  for (const [key, value] of Object.entries(body)) {
    if (value == null) { data[key] = null; continue }
    if (['id', 'id_consulta', 'id_producto', 'archivo_adjunto', 'idempotencia'].includes(key)) data[key] = validarId(value)
    else if (key.includes('fecha') || key.includes('aplicacion')) data[key] = fecha(value)
    else if (['cantidad', 'peso'].includes(key)) {
      if (typeof value !== 'number' || !Number.isFinite(value) || value <= 0 || value > 999999 || Math.abs(value * 1000 - Math.round(value * 1000)) > 0.00001) fallar(400, 'Cantidad o peso no válido.')
      data[key] = value
    } else data[key] = texto(value, key.replaceAll('_', ' '), 20000)
  }
  if (!data.id && !data.idempotencia) fallar(400, 'La clave de operación es obligatoria.')
  if (kind !== 'estudio' && data.captura_tipo) {
    if (!['antecedente', 'propietario', 'clinica'].includes(data.captura_tipo)) fallar(400, 'Selecciona qué deseas registrar.')
    const previous = data.captura_tipo === 'antecedente'
    if ((previous && data.id_consulta) || (data.captura_tipo !== 'clinica' && (data.id_producto || data.cantidad))) fallar(400, 'El antecedente y el producto del propietario no consumen inventario de la clínica.')
    if (!previous && !data.id_consulta) fallar(400, 'La aplicación actual requiere consulta.')
    if (data.captura_tipo === 'clinica' && (!data.id_producto || !data.cantidad)) fallar(400, 'Selecciona el producto y la cantidad utilizados.')
    Object.assign(data, { registro_tipo: previous ? 'antecedente' : 'aplicacion', origen: data.captura_tipo === 'clinica' ? 'esta_clinica' : 'propietario', evidencia: previous ? 'referida' : 'verificada' })
  }
  const enums = kind === 'estudio'
    ? { tipo: ['radiografia', 'ultrasonido', 'laboratorio', 'otro'], estado: ['solicitado', 'finalizado'], origen: ['esta_clinica', 'externo'] }
    : { registro_tipo: ['antecedente', 'aplicacion'], origen: ['esta_clinica', 'externo', 'cartilla', 'propietario'], evidencia: ['verificada', 'referida'] }
  for (const [key, allowed] of Object.entries(enums)) if (!allowed.includes(data[key])) fallar(400, 'Selecciona estado, origen y evidencia válidos.')
  const required = kind === 'vacuna' ? ['nombre', ...(data.registro_tipo === 'aplicacion' ? ['fecha_aplicacion'] : [])] : kind === 'desparasitacion' ? ['producto', ...(data.registro_tipo === 'aplicacion' ? ['fecha'] : [])] : ['tipo', 'nombre']
  if (kind === 'estudio') required.push(...(data.estado === 'solicitado' ? ['indicacion', 'fecha_solicitud', 'id_consulta'] : ['fecha', 'resultado']))
  if (required.some(key => !data[key])) fallar(400, 'Completa los datos obligatorios del registro.')
  if (kind === 'estudio' && data.estado === 'solicitado' && (data.origen !== 'esta_clinica' || data.fecha || data.resultado || data.archivo_adjunto || data.archivo_url)) fallar(400, 'Una solicitud pertenece a esta clínica y no admite resultado, fecha de realización ni archivo.')
  if (kind === 'estudio' && !data.id_consulta && (data.estado !== 'finalizado' || data.origen !== 'externo')) fallar(400, 'El estudio sin consulta debe ser un resultado externo finalizado.')
  if (data.archivo_url) { let url; try { url = new URL(data.archivo_url) } catch { fallar(400, 'URL no válida.') }; if (url.protocol !== 'https:' || url.username || url.password) fallar(400, 'URL no válida.') }
  return data
}
const save = async (req, res) => {
  try {
    const kind = req.params.tipo
    const data = validateFlow(kind, req.body)
    const module = { vacuna: 'vacunas', desparasitacion: 'desparasitacion', estudio: 'estudios' }[kind]
    if (!req.clinicAccess.permisos.includes(`${module}.${data.id ? 'editar' : 'crear'}`)) fallar(403, 'No tienes permiso para este registro.')
    data.id_mascota = validarId(req.params.id)
    const result = await req.supabase.rpc('vettrack_flujo_clinico', { p_tipo: kind, p_datos: data })
    const conflicts = {
      'Existencias insuficientes': 'Existencias insuficientes. El registro clínico y el consumo no se guardaron.',
      'Existencias vigentes insuficientes; hay lotes caducados o inactivos': 'No hay suficientes existencias vigentes. Revisa los lotes antes de registrar la aplicación.',
      'La aplicación física es inmutable': 'La aplicación ya registra un consumo físico. Puedes asociar evidencia; registra otra aplicación para un consumo nuevo.',
      'La solicitud original se conserva': 'Conserva el origen y la fecha de la solicitud original al completar el resultado.',
    }
    if (result.error?.code === '23514' && Object.hasOwn(conflicts, result.error.message)) fallar(409, conflicts[result.error.message])
    return res.json(datoRPC(result))
  } catch (error) { return responderError(res, error) }
}
module.exports = { save, validateFlow }
