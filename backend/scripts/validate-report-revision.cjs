// Read-only RPC snapshot supplied explicitly; never loads environment secrets.
const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),assert=require('node:assert/strict')
const ExcelJS=require('exceljs')
const {readRows,workbook,summary}=require('../services/reports')
const {presentReport}=require('../services/report-presentation')
const {catalog}=require('../services/report-catalog')
const {evolution}=require('../services/report-evolution')
async function main(){
 const data=JSON.parse(fs.readFileSync(process.argv[2],'utf8')),output=fs.mkdtempSync(path.join(os.tmpdir(),'vettrack-real-reports-'))
 const req={clinicAccess:{permisos:data.permissions},supabase:{rpc:async(name,args)=>({data:name==='vettrack_medicos'?data.doctors:args.p_source==='historial'?data.history:data.sources[args.p_source],error:null})}}
 const payload={catalog:catalog.filter(r=>data.permissions.includes(r.permission)),reports:{},charts:{},clinic:data.clinic}
 for(const entry of payload.catalog){
  const selection=entry.id==='historial'?{id_mascota:data.sources.pacientes.filas[0].id_mascota}:{}
  const report=await readRows(req,entry.id,selection,true);report.clinic=data.clinic
  const buffer=await workbook(report),book=new ExcelJS.Workbook();await book.xlsx.load(buffer)
  const sheet=book.getWorksheet('Reporte');assert.equal(sheet.getCell('A2').value,data.clinic)
  assert.ok(sheet.views[0].ySplit===5)
  sheet.eachRow(row=>row.eachCell(cell=>{if(typeof cell.value==='string'){assert.ok(!/^[0-9a-f]{8}-[0-9a-f-]{27,}$/i.test(cell.value),'UUID');assert.ok(!/^\s*[\[{]\s*"/.test(cell.value),'JSON');assert.ok(!cell.value.includes('[object Object]'))}}))
  const view=presentReport(report)
  assert.ok(view.columns.every(c=>c.width>=20&&!/^(_id|id_)/.test(c.key)))
  fs.writeFileSync(path.join(output,entry.id+'.xlsx'),buffer)
  payload.reports[entry.id]={id:entry.id,title:entry.title,filas:view.rows,total:view.rows.length,columns:view.columns,summary:summary(report),filters:report.filters}
 }
 for(const id of ['consultas','citas','pacientes','propietarios','pagos','servicios_realizados','compras','uso_inventario']){
  // Snapshot rows are real; interval filtering is only the offline transport adapter.
  const original=req.supabase.rpc
  req.supabase.rpc=async(name,args)=>{const result=await original(name,args);if(name!=='vettrack_report_rows')return result;const {calendar}=require('../services/report-presentation'),f=args.p_filters;return{data:{...result.data,filas:result.data.filas.filter(r=>(!f.desde||calendar(r.fecha)>=f.desde)&&(!f.hasta||calendar(r.fecha)<=f.hasta))},error:null}}
  payload.charts[id]=await evolution(req,{indicador:id,desde:'2026-11-01',hasta:'2026-11-30',anterior_desde:'2026-10-01',anterior_hasta:'2026-10-31'})
  req.supabase.rpc=original
 }
 fs.writeFileSync(path.join(output,'browser-data.json'),JSON.stringify(payload))
 console.log(JSON.stringify({result:'PASS',workbooks:payload.catalog.length,output,realCounts:Object.fromEntries(Object.entries(data.sources).map(([key,value])=>[key,value.filas.length]))}))
}
main().catch(error=>{console.error(error.stack);process.exitCode=1})
