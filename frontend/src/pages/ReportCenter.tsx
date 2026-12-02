import { useState } from 'react'
import { usePermissions } from '../lib/permissions'
import { clinicToday, useOperationResource } from '../lib/operations'
import { OperationsPage, OperationNotice } from '../components/OperationsUI'
import { ExportExcelButton } from '../components/ExportExcelButton'
import { reportPeriod, comparedPeriod } from '../lib/report-periods'
import type { Period, Comparison } from '../lib/report-periods'
import './Reports.css'

type Entry={id:string;title:string;area:string;permission:string}
type Column={key:string;label:string;type:string}
type Report={id:string;title:string;total:number;filas:Record<string,string|number|null>[];columns:Column[];summary:Record<string,string|number>;filters:Record<string,string>}
type Series={desde:string;hasta:string;total:number;registros:number;puntos:{fecha:string;label:string;valor:number}[]}
type EvolutionData={indicador:string;agrupacion:string;moneda:boolean;actual:Series;anterior:Series|null;variacion:number|null}
const indicators=[['consultas','Consultas'],['citas','Citas'],['pacientes','Pacientes nuevos'],['propietarios','Propietarios nuevos'],['pagos','Ingresos registrados'],['servicios_realizados','Servicios realizados'],['compras','Compras'],['uso_inventario','Consumo de productos']]
const snapshots=['pacientes','pacientes_frecuentes','propietarios','perfil_clientes','inventario','stock_bajo','servicios','usuarios','proveedores','caducidades']
const date=(s:string)=>s.split('-').reverse().join('/')
const number=(n:number,money=false)=>new Intl.NumberFormat('es-MX',money?{style:'currency',currency:'MXN',maximumFractionDigits:2}:{maximumFractionDigits:2}).format(n)
const periodNames:Record<Period,string>={semana:'Esta semana',mes:'Este mes','30dias':'Últimos 30 días',anio:'Este año',personalizado:'Personalizado'}
const comparisonNames:Record<Comparison,string>={'':'Sin comparación',anterior:'Periodo anterior',semana:'Semana anterior',mes:'Mes anterior',anio:'Año anterior',equivalente:'Periodo equivalente anterior'}

function Evolution({data,title}:{data:EvolutionData;title:string}){
 const a=data.actual,b=data.anterior,max=Math.max(1,...a.puntos.map(p=>p.valor),...(b?.puntos.map(p=>p.valor)||[])),count=Math.max(a.puntos.length,b?.puntos.length||0,2)
 const x=(i:number)=>70+i*850/(count-1),y=(n:number)=>230-n*190/max
 const points=(s:Series)=>s.puntos.map((p,i)=>`${x(i)},${y(p.valor)}`).join(' ')
 const change=!b?'':data.variacion===null?'Sin base de comparación':`${data.variacion>0?'+':''}${data.variacion.toFixed(1)} %`
 return <section className="users-card report-evolution"><span className="eyebrow">Actividad de la clínica</span><h4>Evolución de la veterinaria</h4><p>{title} · Por {data.agrupacion==='mes'?'mes':data.agrupacion==='semana'?'semana':'día'}</p>
  <div className="report-totals"><div><span>Actual</span><strong>{number(a.total,data.moneda)}</strong><small>{date(a.desde)} – {date(a.hasta)}</small></div>{b&&<><div><span>Anterior</span><strong>{number(b.total,data.moneda)}</strong><small>{date(b.desde)} – {date(b.hasta)}</small></div><div><span>Variación</span><strong className={data.variacion!=null&&data.variacion<0?'report-decrease':''}>{change}</strong><small>Respecto al periodo comparado</small></div></>}</div>
  <div className="report-chart-scroll"><svg viewBox="0 0 960 280" role="img" aria-label={`${title}. Actual ${number(a.total,data.moneda)}${b?`, anterior ${number(b.total,data.moneda)}, variación ${change}`:''}`}>
   {[0,.5,1].map(v=><g key={v}><line x1="70" x2="930" y1={y(v*max)} y2={y(v*max)} stroke="#e1e9e5" strokeDasharray="4 5"/><text x="58" y={y(v*max)+4} textAnchor="end">{number(v*max,data.moneda)}</text></g>)}
   {b&&<polyline points={points(b)} fill="none" stroke="#7aaac0" strokeWidth="3" strokeDasharray="7 4"/>}<polyline points={points(a)} fill="none" stroke="#226548" strokeWidth="3"/>
   {a.puntos.map((p,i)=><g key={p.fecha}><circle cx={x(i)} cy={y(p.valor)} r="3.5" fill="#226548"><title>{p.label}: {number(p.valor,data.moneda)}</title></circle>{(i===0||i===a.puntos.length-1||i%Math.max(1,Math.ceil(a.puntos.length/6))===0)&&<text x={x(i)} y="257" textAnchor="middle">{p.label}</text>}</g>)}
  </svg></div><div className="report-chart-legend"><span><i/>Periodo actual</span>{b&&<span><i className="previous"/>Periodo comparado</span>}</div>{a.registros===0&&<p className="users-help">No hay registros fechados para este indicador en el periodo seleccionado.</p>}
 </section>
}

export default function ReportCenter(){
 const {can}=usePermissions(),catalog=useOperationResource<Entry[]>('/api/reportes/catalogo')
 const [requestedType,setType]=useState('consultas'),[requestedIndicator,setIndicator]=useState('consultas'),[preset,setPreset]=useState<Period>('mes'),[custom,setCustom]=useState(()=>reportPeriod('mes',clinicToday())),[comparison,setComparison]=useState<Comparison>(''),[patient,setPatient]=useState(''),[page,setPage]=useState(0),[area,setArea]=useState(''),[expiry,setExpiry]=useState('todas')
 const [previewPreset,setPreviewPreset]=useState<Period>('mes'),[previewCustom,setPreviewCustom]=useState(()=>reportPeriod('mes',clinicToday()))
 const previewRange=previewPreset==='personalizado'?previewCustom:reportPeriod(previewPreset,clinicToday()),previewValid=Boolean(previewRange.desde&&previewRange.hasta&&previewRange.desde<=previewRange.hasta)
 const type=catalog.data?.some(r=>r.id===requestedType)?requestedType:catalog.data?.[0]?.id||''
 const indicator=indicators.some(([id])=>id===requestedIndicator&&catalog.data?.some(r=>r.id===id))?requestedIndicator:indicators.find(([id])=>catalog.data?.some(r=>r.id===id))?.[0]||''
 const range=preset==='personalizado'?custom:reportPeriod(preset,clinicToday()),valid=Boolean(range.desde&&range.hasta&&range.desde<=range.hasta)
 const prev=valid?comparedPeriod(range.desde,range.hasta,comparison,preset):null
 const chartQuery=new URLSearchParams({indicador:indicator,...range,periodo:preset,...(prev?{anterior_desde:prev.desde,anterior_hasta:prev.hasta}:{})})
 const chart=useOperationResource<EvolutionData>(indicator&&valid?`/api/reportes/evolucion?${chartQuery}`:null)
 const patients=useOperationResource<{id_mascota:string;nombre:string}[]>(type==='historial'?'/api/pacientes':null)
 const filters={...(!snapshots.includes(type)?previewRange:{}),...(type==='historial'?{id_mascota:patient}:{}),...(type==='caducidades'?{caducidad:expiry}:{})}
 const preview=useOperationResource<Report>(type&&(snapshots.includes(type)||previewValid)&&(type!=='historial'||patient)?`/api/reportes/${type}?${new URLSearchParams({...filters,pagina:String(page)})}`:null)
 const selected=catalog.data?.find(r=>r.id===type),groups=[...new Set(catalog.data?.map(r=>r.area))],activeArea=area||selected?.area||groups[0]
 const choose=(id:string)=>{setType(id);setPage(0)}
 const options=(Object.keys(comparisonNames) as Comparison[]).filter(id=>preset==='personalizado'||!['semana','anio'].includes(preset)||!['semana','mes'].includes(id)||id===preset)
 return <div className="report-center"><OperationsPage title="Reportes" description="Conoce la salud de tu clínica: actividad, ingresos registrados y recursos.">
  <section className="users-card report-control-card"><div className="report-controls">
   <div className="users-field"><label htmlFor="report-indicator">Indicador de evolución</label><select id="report-indicator" value={indicator} onChange={e=>setIndicator(e.target.value)}>{indicators.filter(([id])=>catalog.data?.some(r=>r.id===id)).map(([id,title])=><option key={id} value={id}>{title}</option>)}</select></div>
   <div className="users-field"><label htmlFor="report-period">Periodo</label><select id="report-period" value={preset} onChange={e=>{setPreset(e.target.value as Period);setComparison('')}}>{Object.entries(periodNames).map(([id,title])=><option key={id} value={id}>{title}{id===preset&&id!=='personalizado'?` (${date(range.desde)} – ${date(range.hasta)})`:''}</option>)}</select></div>
   <div className="users-field"><label htmlFor="report-comparison">Comparar con</label><select id="report-comparison" value={comparison} onChange={e=>setComparison(e.target.value as Comparison)}>{options.map(id=><option key={id} value={id}>{comparisonNames[id]}</option>)}</select></div>
   <button type="button" className="primary-button" disabled={!valid||!indicator||chart.loading} onClick={chart.reload}>Consultar</button>
  </div>{preset==='personalizado'&&<div className="report-custom-range"><div className="users-field"><label htmlFor="report-start">Desde</label><input id="report-start" type="date" value={custom.desde} onChange={e=>{setCustom({...custom,desde:e.target.value})}}/></div><div className="users-field"><label htmlFor="report-end">Hasta</label><input id="report-end" type="date" min={custom.desde} value={custom.hasta} onChange={e=>{setCustom({...custom,hasta:e.target.value})}}/></div></div>}{!valid&&<OperationNotice error>Selecciona un periodo válido.</OperationNotice>}{catalog.error&&<OperationNotice error>{catalog.error}</OperationNotice>}</section>
  {chart.loading&&<p role="status" className="users-loading">Consultando evolución…</p>}{chart.error&&<OperationNotice error>{chart.error}</OperationNotice>}{chart.data&&!chart.loading&&<Evolution data={chart.data} title={indicators.find(([id])=>id===chart.data?.indicador)?.[1]||'Actividad'}/>}
  <section className="users-card report-catalog"><h4>Reportes disponibles</h4><div className="report-category-tabs" role="group" aria-label="Categorías de reportes">{groups.map(group=><button type="button" className={group===activeArea?'active':''} key={group} onClick={()=>setArea(group)}>{group}</button>)}</div><div className="report-options">{catalog.data?.filter(r=>r.area===activeArea).map(r=><button key={r.id} className={type===r.id?'active':''} type="button" onClick={()=>choose(r.id)}><span>{r.title}</span><span aria-hidden="true">↗</span></button>)}</div></section>
  <section className="users-card report-preview"><div className="users-card-header"><div><span className="eyebrow">Vista previa</span><h4>{selected?.title||'Selecciona un reporte'}</h4><p>{snapshots.includes(type)?'Listado actual':`${date(previewRange.desde)} – ${date(previewRange.hasta)}`}{preview.data?` · ${preview.data.total} resultados`:''}</p></div>{preview.data&&!preview.loading&&can('reportes.exportar')&&<ExportExcelButton report={preview.data.id} filters={preview.data.filters}/>}</div>
   {!snapshots.includes(type)&&<><div className="users-field"><label htmlFor="preview-period">Periodo del reporte</label><select id="preview-period" value={previewPreset} onChange={e=>{setPreviewPreset(e.target.value as Period);setPage(0)}}>{Object.entries(periodNames).map(([id,title])=><option key={id} value={id}>{title}</option>)}</select></div>{previewPreset==='personalizado'&&<div className="report-custom-range"><div className="users-field"><label htmlFor="preview-start">Desde del reporte</label><input id="preview-start" type="date" value={previewCustom.desde} onChange={e=>{setPreviewCustom({...previewCustom,desde:e.target.value});setPage(0)}}/></div><div className="users-field"><label htmlFor="preview-end">Hasta del reporte</label><input id="preview-end" type="date" min={previewCustom.desde} value={previewCustom.hasta} onChange={e=>{setPreviewCustom({...previewCustom,hasta:e.target.value});setPage(0)}}/></div></div>}{!previewValid&&<OperationNotice error>Selecciona un periodo válido para el reporte.</OperationNotice>}</>}
   {type==='historial'&&<div className="users-field"><label htmlFor="report-patient">Paciente</label><select id="report-patient" value={patient} disabled={patients.loading} onChange={e=>{setPatient(e.target.value);setPage(0)}}><option value="">Selecciona paciente</option>{patients.data?.map(p=><option key={p.id_mascota} value={p.id_mascota}>{p.nombre}</option>)}</select>{patients.error&&<OperationNotice error>{patients.error}</OperationNotice>}</div>}
   {type==='caducidades'&&<div className="report-expiry-filters" role="group" aria-label="Caducidades">{[['todas','Todos los lotes'],['vencidos','Vencidos'],['30','30 días'],['60','60 días'],['90','90 días']].map(([id,title])=><button key={id} type="button" className={expiry===id?'active':''} onClick={()=>{setExpiry(id);setPage(0)}}>{title}</button>)}</div>}
   <p className="users-help">{snapshots.includes(type)?'Listado actual con conteos históricos. La gráfica utiliza el periodo seleccionado.':'El periodo del reporte es independiente del periodo de la gráfica.'}{type==='citas'?' El importe de servicios no confirma un pago.':''}</p>
   {preview.loading&&<p role="status" className="users-loading">Consultando reporte…</p>}{preview.error&&<OperationNotice error>{preview.error}</OperationNotice>}{preview.data&&!preview.loading&&<><dl className="report-summary">{Object.entries(preview.data.summary).slice(0,4).map(([key,value])=><div key={key}><dt>{key}</dt><dd>{typeof value==='number'?number(value,/ingreso|importe|ticket/i.test(key)):value}</dd></div>)}</dl>{!preview.data.total?<p className="users-empty">Sin registros para esta selección.</p>:<div className="users-table-scroll"><table className="users-table"><thead><tr>{preview.data.columns.map(c=><th key={c.key}>{c.label}</th>)}</tr></thead><tbody>{preview.data.filas.map((row,i)=><tr key={i}>{preview.data!.columns.map(c=><td key={c.key} className={c.type==='money'||c.type==='percent'?'report-number':''}>{row[c.key]==null||row[c.key]===''?'—':c.type==='money'?number(Number(row[c.key]),true):c.type==='percent'?`${number(Number(row[c.key])*100)} %`:row[c.key]}</td>)}</tr>)}</tbody></table></div>}<div className="report-pagination"><span>{preview.data.total} registros · Página {page+1} de {Math.max(1,Math.ceil(preview.data.total/25))}</span><div><button className="users-secondary-button" type="button" disabled={!page} onClick={()=>setPage(page-1)}>Anterior</button><button className="users-secondary-button" type="button" disabled={(page+1)*25>=preview.data.total} onClick={()=>setPage(page+1)}>Siguiente</button></div></div></>}
  </section>
 </OperationsPage></div>
}
