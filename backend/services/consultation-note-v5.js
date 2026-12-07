const legacy = require('./consultation-note')
const { value } = legacy
const fields = (row, definitions) => definitions.filter(([key]) => value(row[key])).map(([key, label]) => `${label}: ${value(row[key])}`).join('\n')
function consultationNote(document) {
  if (document.tipo !== 'nota_consulta' || Number(document.contenido?.pdf_version) !== 5) throw Error('Formato de nota no válido.')
  const data = document.contenido, c = data.consulta || {}
  const base = legacy.consultationNote({ ...document, contenido: { ...data, pdf_version: 4 } })
  return { ...base,
    treatments: (data.tratamientos || []).map(t => fields(t, [['descripcion', 'Tratamiento'], ['duracion', 'Duración'], ['indicaciones', 'Indicaciones'], ['observaciones', 'Observaciones']])).filter(Boolean),
    vaccines: (data.vacunas || []).filter(v => v.registro_tipo === 'aplicacion' && v.id_consulta === c.id_consulta).map(v => fields(v, [['nombre', 'Vacuna'], ['laboratorio', 'Laboratorio'], ['lote', 'Lote'], ['fecha_aplicacion', 'Fecha de aplicación'], ['proxima_aplicacion', 'Próxima aplicación']])),
    dewormings: (data.desparasitaciones || []).filter(d => d.registro_tipo === 'aplicacion' && d.id_consulta === c.id_consulta).map(d => fields(d, [['producto', 'Producto'], ['dosis', 'Dosis'], ['peso', 'Peso (kg)'], ['fecha', 'Fecha'], ['proxima_fecha', 'Próxima aplicación'], ['observaciones', 'Observaciones']])),
    prognosis: value(c.pronostico), nextDate: value(c.proxima_cita),
  }
}
module.exports = { consultationNote, value, present: legacy.present }
