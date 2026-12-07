import { useEffect, useRef, useState } from 'react'
import { downloadApiFile } from '../lib/api'
import { fileSize, openStoredFile, uploadFile } from '../lib/files'
import { clinicDateTime, operationError, useOperationResource } from '../lib/operations'
import { usePermissions } from '../lib/permissions'
import type { StoredFile } from '../lib/files'
interface Attachment extends StoredFile { creado_en: string; cargado_por: string | null }
export function StudyAttachments({study,state}:{study:string;state?:unknown}) {
 const {can}=usePermissions(),resource=useOperationResource<Attachment[]>(can('estudios.ver')?'/api/archivos/estudio/'+study:null)
 const [busy,setBusy]=useState(false),[error,setError]=useState(''),[status,setStatus]=useState(''),request=useRef<AbortController|null>(null)
 useEffect(()=>()=>request.current?.abort(),[])
 const upload=async(files:FileList|null)=>{
  if(!files?.length||busy)return
  const controller=new AbortController();request.current=controller;setBusy(true);setError('');setStatus('Cargando archivos…');let uploaded=0
  try{for(const file of Array.from(files)){await uploadFile(file,'estudios_resultado',study,controller.signal);uploaded++}if(!controller.signal.aborted)setStatus(uploaded===1?'Archivo adjuntado.':`${uploaded} archivos adjuntados.`)}catch(cause){if(!controller.signal.aborted){setError(operationError(cause));setStatus(uploaded?`${uploaded} archivos adjuntados. Vuelve a seleccionar solo los pendientes.`:'')}}finally{if(!controller.signal.aborted){setBusy(false);resource.reload()}}
 }
 const action=async(file:Attachment,download:boolean)=>{setError('');try{if(download)await downloadApiFile('/api/archivos/'+file.id_archivo+'?descargar=1',file.nombre);else await openStoredFile(file.id_archivo)}catch(cause){setError(operationError(cause))}}
 return <section className="study-attachments" aria-label="Archivos adjuntos"><h4>Archivos adjuntos</h4>{resource.loading&&<p role="status">Consultando archivos…</p>}{resource.error&&<p role="alert" className="users-field-error">{resource.error}</p>}{resource.data?.map(file=><div className="study-attachment" key={file.id_archivo}><div><strong>{file.nombre}</strong><p className="users-help">{({'application/pdf':'PDF','image/jpeg':'JPG/JPEG','image/png':'PNG','application/vnd.ms-excel':'XLS','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet':'XLSX','text/csv':'CSV'} as Record<string,string>)[file.mime]||file.mime} · {fileSize(file.tamano)} · {clinicDateTime(file.creado_en)} · {file.cargado_por||'Usuario registrado'}</p></div><div className="operations-actions"><button type="button" className="users-link-button" onClick={()=>void action(file,false)}>Abrir</button><button type="button" className="users-link-button" onClick={()=>void action(file,true)}>Descargar</button></div></div>)}{!resource.loading&&!resource.error&&!resource.data?.length&&<p className="users-help">Sin archivos adjuntos.</p>}{can('estudios.editar')&&state!=='solicitado'&&<label className="users-field">Adjuntar archivos<input type="file" multiple disabled={busy} accept=".pdf,.jpg,.jpeg,.png,.xls,.xlsx,.csv" onChange={e=>{void upload(e.target.files);e.target.value=''}}/><small className="users-help">PDF, JPG/JPEG, PNG, XLS, XLSX o CSV · hasta 10 MB por archivo.</small></label>}{status&&<p role="status" className="users-help">{status}</p>}{error&&<p role="alert" className="users-field-error">{error}</p>}</section>
}
