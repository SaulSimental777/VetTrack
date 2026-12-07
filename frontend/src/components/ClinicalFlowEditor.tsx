import { useState } from 'react'
import type { FormEvent } from 'react'
import { apiFetch } from '../lib/api'
import { clinicalSections } from '../lib/clinical'
import type { ClinicalRow, ClinicalField, ClinicalBundle } from '../lib/clinical'
import type { Product } from '../lib/inventory'
import { clinicToday, operationError, useOperationMutation, useOperationResource } from '../lib/operations'
import { usePermissions } from '../lib/permissions'
import { ClinicalFields } from '../pages/Clinica'
import { FileUpload } from './FileUpload'
import { OperationFooter, OperationNotice } from './OperationsUI'
import { SearchableSelect } from './SearchableSelect'

type Kind = 'vacuna' | 'desparasitacion' | 'estudio'
export interface FlowResult { registro: ClinicalRow; consulta: ClinicalBundle | null; ya_registrado: boolean }
export function ClinicalFlowEditor({ kind, patient, consultation, row, onClose, onSaved }: { kind: Kind; patient: string; consultation?: string | null; row?: ClinicalRow; onClose: () => void; onSaved: (result: FlowResult) => void }) {
 const { can } = usePermissions(), base = clinicalSections.find(s => s.kind === kind)!
 const isStudy = kind === 'estudio', physical = Boolean(row?.id_movimiento)
 const [capture, setCapture] = useState(String(row?.captura_tipo || (row?.registro_tipo === 'antecedente' || !consultation ? 'antecedente' : row ? row.id_producto ? 'clinica' : 'propietario' : '')))
 const [values, setValues] = useState<Record<string,string>>(() => ({
  ...Object.fromEntries(Object.entries(row || {}).filter(([,v])=>typeof v==='string'||typeof v==='number').map(([k,v])=>[k,String(v)])),
  estado:String(row?.estado==='solicitado'?'solicitado':row?'finalizado':consultation?'solicitado':'finalizado'),
  origen:String(row?.origen||(consultation?'esta_clinica':'externo')),tipo:String(row?.tipo||'laboratorio'),
  fecha_solicitud:String(row?.fecha_solicitud||clinicToday()),fecha:String(row?.fecha||(!consultation&&!isStudy?'':clinicToday())),
  fecha_aplicacion:String(row?.fecha_aplicacion||(!consultation?'':clinicToday())),cantidad:'1',
 }))
 const [key] = useState(()=>crypto.randomUUID()), [attachment,setAttachment] = useState<string|null>(typeof row?.archivo_adjunto==='string'?row.archivo_adjunto:null)
 const [uploadBusy,setUploadBusy]=useState(false),[error,setError]=useState('')
 const mutation=useOperationMutation(),requested=isStudy&&values.estado==='solicitado',previous=!isStudy&&capture==='antecedente'
 const catalog=useOperationResource<Product[]>(!isStudy&&capture==='clinica'&&can('inventario.uso_clinico')?(can('inventario.ver')?'/api/inventario/productos':'/api/inventario/medicamentos'):null)
 const preventive:ClinicalField[] = [
  {key:kind==='vacuna'?'nombre':'producto',label:kind==='vacuna'?'Vacuna':'Producto / desparasitante',required:true},
  ...(!previous&&kind==='desparasitacion'?[{key:'dosis',label:'Dosis (si corresponde)'}]:[]),
  {key:kind==='vacuna'?'fecha_aplicacion':'fecha',label:previous?'Fecha de aplicación (si la conoce)':'Fecha de aplicación',type:'date',required:!previous},
  ...(!previous?[{key:kind==='vacuna'?'proxima_aplicacion':'proxima_fecha',label:'Próxima aplicación (opcional)',type:'date' as const}]:[]),
  {key:'observaciones',label:'Observaciones (opcional)',type:'textarea'},
 ]
 const fields:ClinicalField[] = isStudy?[
  {key:'estado',label:'Estado',type:'select',options:!consultation||(row&&row.estado!=='solicitado')?[['finalizado','Finalizado']]:[['solicitado','Solicitado'],['finalizado','Finalizado']],required:true},
  ...base.fields.filter(f=>!['fecha','resultado','observaciones'].includes(f.key)),
  ...(!row?.indicacion?[{key:'indicacion',label:'Motivo / indicación',type:'textarea' as const,required:requested}]:[]),
  ...(requested?row?.fecha_solicitud?[]:[{key:'fecha_solicitud',label:'Fecha de solicitud',type:'date' as const,required:true}]:[{key:'fecha',label:'Fecha de realización',type:'date' as const,required:true},{key:'resultado',label:'Resultado',type:'textarea' as const,required:true}]),
  {key:'observaciones',label:'Observaciones (opcional)',type:'textarea'},
 ]:preventive
 const change=(k:string,v:string)=>setValues(old=>({...old,[k]:v,...(isStudy&&k==='estado'&&v==='solicitado'?{origen:'esta_clinica'}:{})}))
 const selectCapture=(value:string)=>{setCapture(value);setValues(old=>({...old,id_producto:'',cantidad:'1',fecha:value==='antecedente'?'':clinicToday(),fecha_aplicacion:value==='antecedente'?'':clinicToday()}))}
 const save=async(event:FormEvent)=>{
  event.preventDefault();if(uploadBusy||(!isStudy&&!capture))return
  const controller=mutation.start();if(!controller)return;setError('')
  try {
   const body:Record<string,unknown>=physical?{...(row?.solicitud as unknown as Record<string,unknown>)}:Object.fromEntries(fields.map(f=>[f.key,values[f.key]?f.type==='number'?Number(values[f.key]):values[f.key]:null]))
   delete body.id_mascota
   Object.assign(body,row?{id:row.id_estudio||row.id_vacuna||row.id_desparasitacion}:{idempotencia:key})
   const cid=row?row.id_consulta:previous?null:consultation
   if(cid)body.id_consulta=cid;else delete body.id_consulta
   if(row)body.archivo_adjunto=attachment
   if(isStudy){
    body.origen=values.origen
    if(row?.fecha_solicitud)body.fecha_solicitud=row.fecha_solicitud
    if(row?.indicacion)body.indicacion=row.indicacion
   } else if(!physical){
    if(!row||Boolean((row.solicitud as unknown as {captura_tipo?:string})?.captura_tipo))body.captura_tipo=capture
    else Object.assign(body,{registro_tipo:row.registro_tipo,origen:row.origen,evidencia:row.evidencia})
    if(capture==='clinica'&&!row)Object.assign(body,{id_producto:values.id_producto,cantidad:Number(values.cantidad)})
   }
   const result=await apiFetch<FlowResult>('/api/clinica/pacientes/'+patient+'/flujo/'+kind,{method:'POST',body:JSON.stringify(body),signal:controller.signal})
   if(!controller.signal.aborted)onSaved(result)
  }catch(cause){if(!controller.signal.aborted)setError(operationError(cause))}finally{mutation.finish(controller)}
 }
 return <section className="clinical-inline-editor"><h4>{row?'Actualizar':isStudy?'Nuevo estudio':'Nuevo registro'} · {base.label}</h4><form onSubmit={save}><div className="users-dialog-body">
  {!isStudy&&!row&&consultation&&<div className="users-field"><label htmlFor="flow-capture">¿Qué deseas registrar?</label><select id="flow-capture" required value={capture} onChange={e=>selectCapture(e.target.value)} disabled={mutation.pending}><option value="">Selecciona una opción</option><option value="propietario">{kind==='vacuna'?'Vacuna traída por el propietario para aplicar hoy':'Producto traído por el propietario para aplicar hoy'}</option><option value="antecedente">{kind==='vacuna'?'Vacuna aplicada anteriormente':'Desparasitación aplicada anteriormente'}</option><option value="clinica" disabled={!can('inventario.uso_clinico')}>{kind==='vacuna'?'Aplicar vacuna de la clínica hoy':'Aplicar producto de la clínica hoy'}</option></select></div>}
  {(isStudy||capture)&&<>
   <p className="users-help">{isStudy?'Guarda la solicitud y completa después ese mismo estudio, incluso si la consulta ya finalizó.':previous?'Se guardará como antecedente en el expediente. No registra una aplicación de esta consulta, consumo ni cobro.':capture==='propietario'?'Aplicación durante esta consulta con producto del propietario. No utiliza inventario de la clínica ni cobra el producto.':'Aplicación con inventario de la clínica. VetTrack resuelve el lote FEFO, stock y precio para la orden de cobro.'}</p>
   {isStudy&&row?.fecha_solicitud&&<p>Solicitud original: {String(row.fecha_solicitud)} · {String(row.indicacion||'')}</p>}
   {!physical&&<ClinicalFields fields={fields} values={values} disabled={mutation.pending} onChange={change}/>}
   {isStudy&&<ClinicalFields prefix="flow-origin" fields={[{key:'origen',label:'Origen',type:'select',required:true,options:requested?[['esta_clinica','Esta clínica']]:consultation?[['esta_clinica','Esta clínica'],['externo','Externo']]:[['externo','Externo']]}]} values={values} disabled={mutation.pending||Boolean(row?.origen)} onChange={change}/>}
   {!isStudy&&capture==='clinica'&&!row&&<><div className="users-field"><label htmlFor="flow-product">Producto de inventario *</label><SearchableSelect id="flow-product" required value={values.id_producto||''} onChange={e=>change('id_producto',e.target.value)}><option value="">Selecciona el producto</option>{catalog.data?.filter(p=>p.activo).map(p=><option key={p.id_producto} value={p.id_producto}>{p.nombre} · Stock {p.stock_actual} {p.unidad}</option>)}</SearchableSelect></div><ClinicalFields prefix="flow-stock" fields={[{key:'cantidad',label:'Cantidad utilizada',type:'number',step:'0.001',required:true}]} values={values} onChange={change}/>{catalog.error&&<OperationNotice error>{catalog.error}</OperationNotice>}</>}
   {physical&&<p>La aplicación y su consumo ya están registrados. Puedes asociar evidencia sin modificar el movimiento físico.</p>}
   {!isStudy&&row&&!requested&&row.estado!=='solicitado'&&<FileUpload category={kind==='vacuna'?'vacunas':kind==='desparasitacion'?'desparasitacion':'estudios_resultado'} contextId={String(row.id_vacuna||row.id_desparasitacion||row.id_estudio)} label="Archivo privado (opcional)" value={attachment} persistedValue={typeof row.archivo_adjunto==='string'?row.archivo_adjunto:null} onChange={setAttachment} onBusyChange={setUploadBusy} disabled={mutation.pending}/>}
   {isStudy&&<p className="users-help">Guarda primero el registro. Después podrás adjuntar archivos al resultado finalizado.</p>}
  </>}
  {error&&<OperationNotice error>{error}</OperationNotice>}
 </div><OperationFooter pending={mutation.pending||uploadBusy} disabled={!isStudy&&!capture} onClose={onClose} label={row?'Guardar registro':isStudy?'Guardar estudio':previous?'Guardar antecedente':'Guardar aplicación'}/></form></section>
}
