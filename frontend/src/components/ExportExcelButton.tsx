import { useState } from 'react'
import { createPortal } from 'react-dom'
import { downloadApiFile } from '../lib/api'
import { usePermissions } from '../lib/permissions'
import './ExportExcelButton.css'

export function ExportExcelButton({ report, filters = {} }: { report: string; filters?: Record<string, string | undefined> }) {
 const { can } = usePermissions(), [pending, setPending] = useState(false), [error,setError]=useState('')
 if (!can('reportes.exportar')) return null
 const download = async () => {
  if(pending)return
  setPending(true);setError('')
  try { const query = new URLSearchParams(Object.entries(filters).filter((entry):entry is [string,string]=>Boolean(entry[1])))
   await downloadApiFile(`/api/reportes/${report}/excel?${query}`, `vettrack-${report}.xlsx`)
  } catch(cause) { setError(cause instanceof Error?cause.message:'No se pudo exportar el archivo.') } finally { setPending(false) }
 }
 return <span className="report-export"><button type="button" className="users-secondary-button" aria-busy={pending} aria-label={pending?'Preparando Excel':'Exportar Excel'} disabled={pending} onClick={()=>void download()}>Exportar Excel</button>{error&&createPortal(<div role="alert" className="export-feedback"><div><strong>No fue posible generar el archivo.</strong><p>{error}</p></div><button type="button" aria-label="Cerrar aviso de exportación" onClick={()=>setError('')}>×</button></div>,document.body)}</span>
}
