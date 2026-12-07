const ExcelJS=require('exceljs')
const {presentReport,dateLabel}=require('./report-presentation')
const {addChart}=require('./workbook-chart')
const {summary:reportSummary}=require('./report-summary')

async function workbook(report){
 const book=new ExcelJS.Workbook();book.creator='VetTrack'
 const sheet=book.addWorksheet('Reporte'),view=presentReport(report),columns=view.columns
 const width=Math.max(1,columns.length)
 sheet.addRow([report.title.toUpperCase()]);sheet.mergeCells(1,1,1,width)
 sheet.getRow(1).font={size:17,bold:true,color:{argb:'FF174B3A'}};sheet.getRow(1).height=30
 sheet.addRow([report.clinic||'Clínica']);sheet.mergeCells(2,1,2,width);sheet.getRow(2).font={size:12,bold:true}
 const filters=report.filters||{},period=filters.desde||filters.hasta?`${dateLabel(filters.desde)} a ${dateLabel(filters.hasta)}`:'Listado actual'
 const generated=new Intl.DateTimeFormat('es-MX',{timeZone:'America/Tijuana',dateStyle:'short',timeStyle:'short'}).format(new Date())
 const selection=[filters.q&&`Búsqueda: ${filters.q}`,filters.estado&&`Estado: ${filters.estado}`,filters.caducidad&&`Caducidad: ${filters.caducidad==='vencidos'?'Vencidos':filters.caducidad==='todas'?'Todas':filters.caducidad+' días'}`].filter(Boolean).join(' · ')
 sheet.addRow([`${period} · Generado: ${generated} · ${view.rows.length} registros${selection?' · '+selection:''}`]);sheet.mergeCells(3,1,3,width);sheet.getRow(3).alignment={wrapText:true};sheet.getRow(3).height=34
 const kpis=['ventas','ingresos_ventas','productos_vendidos','inventario','productos_utilizados','movimientos_inventario','compras'].includes(report.id)?Object.entries(reportSummary(report)):[]
 sheet.addRow([])
 for(const [label,value] of kpis){const row=sheet.addRow([label,value]);row.getCell(1).font={bold:true};if(typeof value==='number'&&/ingreso|importe|ticket/i.test(label))row.getCell(2).numFmt='"$"#,##0.00" MXN"'}
 if(kpis.length)sheet.addRow([])
 const headerRow=sheet.rowCount+1
 const actualColumns=columns.length?columns:[{key:'resultado',label:'Resultado',width:35,type:'text'}]
 const value=(row,column)=>{
  const item=row[column.key]
  if(column.type==='date'&&item){const [d,m,y]=String(item).split('/').map(Number);return new Date(Date.UTC(y,m-1,d))}
  return item??''
 }
 sheet.addTable({name:'Datos',ref:'A'+headerRow,headerRow:true,style:{theme:'TableStyleMedium4',showRowStripes:true},columns:actualColumns.map(c=>({name:c.label,filterButton:true})),rows:view.rows.map(row=>actualColumns.map(column=>value(row,column)))})
 actualColumns.forEach((column,i)=>{
  const col=sheet.getColumn(i+1);col.width=column.width;col.alignment={vertical:'top',wrapText:true}
  if(column.type==='date')col.numFmt='dd/mm/yyyy'
  if(column.type==='money')col.numFmt='"$"#,##0.00" MXN"'
  if(column.type==='percent')col.numFmt='0.0%'
 })
 for(let row=headerRow+1;row<headerRow+1+view.rows.length;row++)sheet.getRow(row).eachCell(cell=>{cell.alignment={vertical:'top',wrapText:true,horizontal:typeof cell.value==='number'?'right':'left'}})
 sheet.views=[{state:'frozen',ySplit:headerRow}]
 if(!view.rows.length)sheet.getCell('A'+(headerRow+1)).value='Sin registros para esta selección.'
 sheet.pageSetup={orientation:'landscape',fitToPage:true,fitToWidth:1,fitToHeight:0,printTitlesRow:'1:'+headerRow}
 const summary=book.addWorksheet('Resumen');summary.columns=[{width:42},{width:24},{width:20}]
 summary.addRow(['RESUMEN',report.title]);summary.addRow(['Registros',view.rows.length]);summary.getRow(1).font={bold:true,color:{argb:'FF174B3A'}}
 kpis.forEach(([label,value])=>summary.addRow([label,value]))
 let breakdown=[],title=''
 if(['pacientes','pacientes_frecuentes'].includes(report.id)){
  breakdown=report.rows.filter(r=>r.consultas!=null).map(r=>[r.nombre||r.paciente,Number(r.consultas)]).sort((a,b)=>b[1]-a[1]);title='Consultas por paciente'
 }else if(['servicios_solicitados','metodos_pago','servicios_ingreso','productos_utilizados','productos_vendidos'].includes(report.id)){
  breakdown=report.rows.map(r=>[r.servicio||r.metodo||r.producto,Number(r.cantidad??r.total)||0]);title=report.title
 }else if(['inventario','stock_bajo'].includes(report.id)){
  const counts=new Map();view.rows.forEach(r=>counts.set(r.estado_stock,(counts.get(r.estado_stock)||0)+1));breakdown=[...counts];title='Estado del stock'
 }
 if(breakdown.length){
  const total=breakdown.reduce((n,r)=>n+r[1],0);summary.addRow([]);summary.addRow(['Desglose',title,'Porcentaje'])
  breakdown.forEach(([name,n])=>summary.addRow([name,n,total?n/total:0]));summary.getColumn(3).numFmt='0.0%'
  if(breakdown.length>20)summary.addRow(['La gráfica presenta los primeros 20; la tabla conserva todos.'])
 }
 const buffer=Buffer.from(await book.xlsx.writeBuffer())
 // The OOXML helper targets the second worksheet regardless of its visible name.
 return breakdown.length?addChart(buffer,breakdown.slice(0,20),title):buffer
}
module.exports={workbook}
