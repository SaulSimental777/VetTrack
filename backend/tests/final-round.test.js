const {test}=require('node:test'),assert=require('node:assert/strict'),ExcelJS=require('exceljs'),JSZip=require('jszip')
const {summary,readRows,transform,workbook}=require('../services/reports')
const {presentReport}=require('../services/report-presentation')
const {validateFile}=require('../services/file-content')
const {receiptLines}=require('../services/payment-receipt')
const paid=[
 {id_venta:'pos',id_pago:'payment1',id_producto:'a',producto:'A',cantidad:3,subtotal:30,metodo:'Tarjeta',estado:'pagada',tipo_venta:'mostrador',fecha:'2026-12-06T18:00:00Z'},
 {id_venta:'order',id_pago:'payment2',id_producto:'a',producto:'A',cantidad:2,subtotal:20,metodo:'Efectivo',estado:'pagada',tipo_venta:'consulta',fecha:'2026-12-06T19:00:00Z'},
 {id_venta:'order',id_pago:'payment2',id_producto:'b',producto:'B',cantidad:1,subtotal:100,metodo:'Efectivo',estado:'pagada',tipo_venta:'consulta',fecha:'2026-12-06T19:00:00Z'},
]
test('commercial KPIs count each payment once and use paid product income, not order services',()=>{
 const raw=[...paid,{id_venta:'pending',producto:'Unpaid',cantidad:900,subtotal:9000,estado:'pendiente'}]
 const sale=summary({id:'ventas',rows:raw,raw});assert.deepEqual(sale,{'Ventas realizadas':3,'Ingresos por ventas':150,'Producto más vendido':'A','Método de pago más usado':'Tarjeta'})
 assert.deepEqual(summary({id:'ingresos_ventas',rows:[],raw}),{'Ingresos por ventas':150,'Ticket promedio de ventas':75,'Producto con mayor ingreso':'B','Método de pago más usado':'Tarjeta'})
 const ranked=transform('productos_vendidos',paid);assert.equal(ranked.length,2);assert.equal(ranked[0].cantidad,5);assert.equal(ranked[0].numero_ventas,2);assert.equal(ranked[0].ingreso_generado,50);assert.equal(ranked[0].precio_promedio,10);assert.equal(ranked[0].participacion,1/3);assert.equal(ranked[1].ranking,2)
 assert.deepEqual(summary({id:'productos_vendidos',rows:ranked,raw:paid}),{'Producto más vendido':'A','Unidades vendidas':6,'Ingreso generado':150,'Número de ventas':2})
 assert.ok(presentReport({id:'productos_vendidos',rows:ranked}).columns.some(c=>c.key==='participacion'&&c.type==='percent'))
})
test('Excel contains the identical screen KPIs before the detail and in its summary',async()=>{
 for(const id of ['ventas','ingresos_ventas','productos_vendidos']){
  const report={id,title:id,raw:paid,rows:transform(id,paid)},book=new ExcelJS.Workbook();await book.xlsx.load(await workbook(report));
  const sheet=book.getWorksheet('Reporte'),extra=book.getWorksheet('Resumen'),metrics=Object.entries(summary(report));
  metrics.forEach(([label,value],i)=>{assert.equal(sheet.getCell(i+5,1).value,label);assert.equal(sheet.getCell(i+5,2).value,value);assert.equal(extra.getCell(i+3,1).value,label);assert.equal(extra.getCell(i+3,2).value,value)})
  assert.ok(Number(sheet.getTable('Datos').table.tableRef.split(':')[0].slice(1))>metrics.length+4)
 }
})
test('Payments metrics and Excel structure retain their previous contract',async()=>{
 const report={id:'pagos',title:'Pagos',raw:[{monto:100,metodo:'Efectivo'},{monto:200,metodo:'Tarjeta'}],rows:[{fecha:'2026-12-06',monto:100,metodo:'Efectivo'}]}
 assert.deepEqual(summary(report),{Pagos:2,'Ingresos registrados':300,'Ticket promedio':150,'Método más usado':'Efectivo'})
 const book=new ExcelJS.Workbook();await book.xlsx.load(await workbook(report));assert.equal(book.getWorksheet('Reporte').getTable('Datos').table.tableRef.split(':')[0],'A5');assert.equal(book.getWorksheet('Reporte').getCell('E6').value,100)
})
test('out-of-stock drilldown matches active usable-zero KPI and excludes retired stock',async()=>{
 const rows=[{nombre:'Expired but physical',stock_actual:10,stock_disponible:0,activo:true},{nombre:'Actually empty',stock_actual:0,stock_disponible:0,activo:true},{nombre:'Retired',stock_actual:0,stock_disponible:0,activo:false},{nombre:'Usable',stock_actual:2,stock_disponible:2,activo:true}]
 const calls=[],req={clinicAccess:{permisos:['reportes.ver','inventario.ver']},supabase:{rpc:async(name,args)=>{calls.push(args);return {data:{filas:rows,hay_mas:false},error:null}}}}
 const all=await readRows(req,'inventario',{}),empty=await readRows(req,'inventario',{agotados:'true'});assert.equal(summary(all).Agotados,2);assert.equal(empty.rows.length,2);assert.equal(summary(empty).Agotados,2);assert.ok(calls.every(c=>!('agotados' in c.p_filters)));assert.equal(all.rows.find(r=>r.nombre==='Retired').estado_stock,'Inactivo')
 const movement=presentReport({id:'movimientos_inventario',rows:[{usuario:'Administrador de prueba'}]});assert.equal(movement.columns.find(c=>c.key==='usuario').label,'Realizado por');assert.equal(movement.rows[0].usuario,'Administrador de prueba')
})
test('receipt display hides redundant MXN conversion while USD and frozen input remain intact',()=>{
 const data={id_pago:'payment',fecha_pago:'2026-12-06T18:00:00Z',monto:1792,caja:{moneda_recibida:'MXN',monto_recibido:2000,tipo_cambio:1,equivalente_mxn:2000,cambio_mxn:208}},before=JSON.stringify(data),text=receiptLines(data).join('\n')
 assert.ok(text.includes('2000 MXN'));assert.ok(text.includes('208.00'));assert.ok(!text.includes('Tipo de cambio'));assert.ok(!text.includes('Equivalente MXN'));assert.equal(JSON.stringify(data),before)
 const usd=receiptLines({...data,caja:{moneda_recibida:'USD',monto_recibido:100,tipo_cambio:20,equivalente_mxn:2000,cambio_mxn:208}}).join('\n');assert.ok(usd.includes('100 USD'));assert.ok(usd.includes('Tipo de cambio de caja: 20'));assert.ok(usd.includes('Equivalente MXN'))
})
test('study uploads validate original XLS/XLSX/CSV bytes and reject spoofed files and other categories',async()=>{
 const zip=new JSZip();zip.file('[Content_Types].xml','<Types><Override ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/></Types>');zip.file('xl/workbook.xml','<workbook/>');const xlsx=await zip.generateAsync({type:'nodebuffer',compression:'DEFLATE'}),xls=Buffer.alloc(512);Buffer.from('d0cf11e0a1b11ae1','hex').copy(xls);xls.writeUInt16LE(65534,28);xls.writeUInt16LE(9,30);Buffer.from('Workbook\0','utf16le').copy(xls,128)
 for(const [mime,buffer] of [['application/vnd.ms-excel',xls],['application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',xlsx],['text/csv',Buffer.from('Estudio,Resultado\nHemoglobina,10\n')]]){
  const before=Buffer.from(buffer),meta={mime,tamano:buffer.length,categoria:'estudios_resultado'};assert.equal(validateFile(buffer,meta).mime,mime);assert.deepEqual(buffer,before);assert.throws(()=>validateFile(buffer,{...meta,categoria:'compras'}));assert.throws(()=>validateFile(Buffer.alloc(buffer.length,0),meta));assert.throws(()=>validateFile(buffer,{...meta,tamano:buffer.length+1}))
 }
 const fake=new JSZip();fake.file('not-a-workbook.txt','test');const bytes=await fake.generateAsync({type:'nodebuffer'});assert.throws(()=>validateFile(bytes,{mime:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',tamano:bytes.length,categoria:'estudios_resultado'}))
})
