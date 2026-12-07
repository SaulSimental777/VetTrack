const legacy = require('./consultation-note')
const { value } = legacy
const fields = (row, definitions) => definitions.filter(([key]) => value(row[key])).map(([key, label]) => `${label}: ${value(row[key])}`).join('\n')
function consultationNote(document) {
  if (document.tipo !== 'nota_consulta' || Number(document.contenido?.pdf_version) !== 6) throw Error('Formato de nota no válido.')
  const data = document.contenido, c = data.consulta || {}
  const base = legacy.consultationNote({ ...document, contenido: { ...data, pdf_version: 4 } })
  return { clinic: base.clinic, doctor: base.doctor, owner: base.owner, patient: base.patient, age: base.age, weight: base.weight, date: base.date,
    diagnoses: base.diagnoses.map(d => ({ type: d.type, description: d.description })),
    medications: (data.receta?.detalles || []).map(m => ({ name: value(m.nombre_medicamento), presentation: [m.concentracion, m.presentacion].map(value).filter(Boolean).join(', '), dose: value(m.dosis), frequency: value(m.frecuencia), duration: value(m.duracion), route: value(m.via_administracion), instructions: value(m.indicaciones), directions: fields(m, [['dosis', 'Dosis'], ['frecuencia', 'Frecuencia'], ['duracion', 'Duración'], ['via_administracion', 'Vía'], ['indicaciones', 'Indicaciones']]) })).filter(m => m.name),
    instructions: value(c.indicaciones), nextDate: value(c.proxima_cita),
    vaccines: (data.vacunas || []).filter(v => v.registro_tipo === 'aplicacion' && v.id_consulta === c.id_consulta).map(v => fields(v, [['nombre', 'Vacuna'], ['fecha_aplicacion', 'Fecha de aplicación'], ['proxima_aplicacion', 'Próxima aplicación'], ['observaciones', 'Observaciones']])),
    dewormings: (data.desparasitaciones || []).filter(d => d.registro_tipo === 'aplicacion' && d.id_consulta === c.id_consulta).map(d => fields(d, [['producto', 'Producto'], ['dosis', 'Dosis'], ['fecha', 'Fecha de aplicación'], ['proxima_fecha', 'Próxima aplicación'], ['observaciones', 'Observaciones']])),
  }
}
module.exports = { consultationNote, value, present: legacy.present }
