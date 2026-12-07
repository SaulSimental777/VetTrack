const test=require('node:test'),assert=require('node:assert/strict'),ExcelJS=require('exceljs'),JSZip=require('jszip')
const {filters,authorize,readRows,workbook,transform}=require('../services/reports')
const {presentReport}=require('../services/report-presentation')
const {evolution}=require('../services/report-evolution')
const request=permissions=>({clinicAccess:{permisos:permissions}})
test('reports deny missing export/source permissions and untrusted tenant filters',()=>{
 assert.throws(()=>authorize(request(['reportes.ver']),'pacientes'))
 assert.throws(()=>authorize(request(['reportes.ver','pacientes.ver']),'pacientes',true))
 assert.throws(()=>filters({id_veterinaria:'foreign'}))
 for(const range of [{desde:'2026-02-30'},{desde:'2026-11-10',hasta:'2026-11-01'}])assert.throws(()=>filters(range))
 assert.deepEqual(filters({desde:'2026-11-01',hasta:'2026-11-30'}),{desde:'2026-11-01',hasta:'2026-11-30'})
})
test('complete exports read beyond the visible page, forwarding filters without caller tenant',async()=>{
 const calls=[],req=request(['reportes.exportar','pacientes.ver']);req.supabase={rpc:async(name,args)=>{calls.push({name,args});return {data:{filas:Array.from({length:args.p_offset?2:500},(_,i)=>({nombre:`Tenant A ${args.p_offset+i}`,consultas:i})),hay_mas:args.p_offset===0},error:null}}}
 const result=await readRows(req,'pacientes',{q:'Tenant A'},true)
 assert.equal(result.rows.length,502);assert.deepEqual(calls.map(c=>c.args.p_offset),[0,500]);assert.equal(calls[0].args.p_filters.q,'Tenant A');assert.equal(calls[0].args.p_export,true)
 assert.equal(result.rows.some(r=>r.nombre.includes('Tenant B')),false)
})
for(const length of [0,1,1200])test(`real xlsx roundtrip with ${length} rows, table, and chart when useful`,async()=>{
 const buffer=await workbook({id:'pacientes',title:'Pacientes',filters:{},rows:Array.from({length},(_,i)=>({nombre:i===0?'=SUM(A1:A2)':`Paciente ${i}`,consultas:i}))})
 assert.equal(buffer.subarray(0,2).toString(),'PK')
 const book=new ExcelJS.Workbook();await book.xlsx.load(buffer)
 assert.equal(book.getWorksheet('Reporte').getCell('A1').value,'PACIENTES')
 if(length){assert.equal(book.getWorksheet('Reporte').getCell('A6').value,'=SUM(A1:A2)');assert.equal(book.getWorksheet('Reporte').getCell('A6').type,ExcelJS.ValueType.String)}
 const zip=await JSZip.loadAsync(buffer);assert.equal(Boolean(zip.file('xl/charts/chart1.xml')),length>0)
})
test('financial aggregates use recorded payments, averages handle zero, stock uses actual thresholds',()=>{
 assert.deepEqual(transform('ticket_promedio',[]),[{pagos:0,ingresos_registrados:0,ticket_promedio:0}])
 assert.equal(transform('metodos_pago',[{metodo:'Efectivo',monto:10},{metodo:'Efectivo',monto:20}])[0].total,30)
 assert.equal(transform('stock_bajo',[{stock_actual:0,stock_minimo:1},{stock_actual:4,stock_minimo:1}]).length,1)
})
test('week/month/custom periods and leap-year comparisons use calendar boundaries',async()=>{
 const {reportPeriod,comparedPeriod}=await import('../../frontend/src/lib/report-periods.ts')
 assert.deepEqual(reportPeriod('semana','2026-11-30'),{desde:'2026-11-30',hasta:'2026-11-30'})
 assert.deepEqual(reportPeriod('mes','2026-11-30'),{desde:'2026-11-01',hasta:'2026-11-30'})
 assert.deepEqual(comparedPeriod('2026-11-10','2026-11-14','anterior'),{desde:'2026-11-05',hasta:'2026-11-09'})
 assert.deepEqual(comparedPeriod('2024-02-29','2024-02-29','anio'),{desde:'2023-02-28',hasta:'2023-02-28'})
 assert.equal(comparedPeriod('2026-11-01','2026-11-30',''),null)
})

test('human projection excludes internal IDs and JSON and formats financial aggregates',()=>{
 const report={id:'historial',rows:[{fecha:'2026-11-30',tipo:'consulta',paciente:'Sol',medico:'Ana',descripcion:'Revisión',datos:{secret:'internal'},id_consulta:'70000000-0000-4000-8000-000000000001'}]}
 const view=presentReport(report)
 assert.deepEqual(view.columns.map(c=>c.key),['fecha','tipo','paciente','medico','descripcion','indicacion'])
 assert.equal(view.rows[0].fecha,'30/11/2026');assert.ok(!JSON.stringify(view.rows).includes('internal'))
 assert.equal(presentReport({id:'metodos_pago',rows:[{metodo:'Efectivo',total:45}]}).columns.find(c=>c.key==='total').type,'money')
 assert.ok(!presentReport({id:'inventario',hideCosts:true,rows:[]}).columns.some(c=>c.key==='precio_compra'))
})

test('evolution aggregates in backend with tenant context, calendar buckets and zero-safe comparisons',async()=>{
 const req=request(['reportes.ver','pagos.ver']);const calls=[]
 req.supabase={rpc:async(name,args)=>{calls.push(args);return{data:{filas:args.p_filters.desde==='2026-11-01'?[{fecha:'2026-11-02T18:00:00Z',monto:25},{fecha:'2026-11-02T20:00:00Z',monto:75}]:[],hay_mas:false},error:null}}}
 const result=await evolution(req,{indicador:'pagos',desde:'2026-11-01',hasta:'2026-11-30',anterior_desde:'2026-10-01',anterior_hasta:'2026-10-31'})
 assert.equal(result.actual.total,100);assert.equal(result.actual.puntos.length,30);assert.equal(result.anterior.total,0);assert.equal(result.variacion,null)
 assert.ok(calls.every(c=>!('id_veterinaria' in c)))
 await assert.rejects(()=>evolution(request(['reportes.ver']),{indicador:'pagos',desde:'2026-11-01',hasta:'2026-11-30'}))
})
