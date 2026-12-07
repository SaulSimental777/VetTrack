const PDFDocument = require('pdfkit')
const amount = v => new Intl.NumberFormat('es-MX', { style: 'currency', currency: 'MXN' }).format(Number(v))
function receiptLines(data) {
  const cash = data.caja
  return [data.clinica?.nombre || 'VetTrack', 'Recibo de pago', data.clinica?.direccion, data.clinica?.telefono,
    `Recibo: ${data.id_pago}`, `Fecha: ${new Intl.DateTimeFormat('es-MX', { timeZone: 'America/Tijuana', dateStyle: 'medium', timeStyle: 'short' }).format(new Date(data.fecha_pago))}`,
    ...(data.tipo==='venta'?[data.cliente_nombre?'Cliente: '+data.cliente_nombre:'Venta de mostrador']:[`Propietario: ${data.propietario?.nombre || 'Registro histórico'}`, `Paciente: ${data.paciente?.nombre || 'Registro histórico'}`]),
    ...(data.servicios || []).map(s => `${s.nombre}: ${amount(s.precio_aplicado)}`),
    ...(data.productos_aplicados || []).map(p => `${p.nombre} × ${p.cantidad} (utilizado): ${amount(p.subtotal)}`),
    ...(data.productos || []).filter(p => p.entregado || p.entregada).map(p => `${p.nombre} × ${p.cantidad}: ${amount(p.subtotal)}`),
    ...(data.productos_adicionales || []).map(p => `${p.nombre} × ${p.cantidad}: ${amount(p.subtotal)}`),
    `Total pagado: ${amount(data.monto)}`, `Método: ${data.metodo_pago || 'Registro histórico'}`,
    ...(cash ? [`Recibido: ${cash.monto_recibido} ${cash.moneda_recibida}`, ...(cash.moneda_recibida==='MXN'?[]:[`Tipo de cambio de caja: ${cash.tipo_cambio}`, `Equivalente MXN: ${amount(cash.equivalente_mxn)}`]), `Cambio MXN: ${amount(cash.cambio_mxn)}`] : []),
    data.registrado_por_nombre && `Registró: ${data.registrado_por_nombre}`, 'Comprobante interno de pago. No es una factura fiscal.',
  ].filter(Boolean)
}
const generateReceipt = data => new Promise((resolve, reject) => {
  const pdf = new PDFDocument({ size: 'LETTER', margin: 42 }), chunks = []
  pdf.on('data', chunk => chunks.push(chunk)); pdf.on('error', reject); pdf.on('end', () => resolve(Buffer.concat(chunks)))
  for (const [i, line] of receiptLines(data).entries()) pdf.font(i < 2 ? 'Helvetica-Bold' : 'Helvetica').fontSize(i < 2 ? 15 : 10).fillColor('#123840').text(line).moveDown(.5)
  pdf.end()
})
module.exports = { generateReceipt, receiptLines }
