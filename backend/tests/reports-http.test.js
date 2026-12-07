const {test,before,after,beforeEach}=require('node:test'),assert=require('node:assert/strict'),Module=require('node:module'),express=require('express')
const state={permissions:[],active:true,superadmin:false,calls:[],tenant:'A'}
const client={from(table){return{select(){return this},eq(){return this},maybeSingle:async()=>({data:table==='veterinaria'?{nombre:`Clinic ${state.tenant}`}:{id:'actor',id_veterinaria:state.tenant,rol:state.role||'admin',activo:state.active},error:null})}},rpc:async(name,args)=>{
 if(name==='get_my_permissions')return{data:state.permissions,error:null}
 state.calls.push({name,args});return{data:{filas:state.rows||Array.from({length:state.rowCount||1},(_,i)=>({nombre:`Only tenant ${state.tenant}${i?' '+i:''}`,consultas:1})),hay_mas:false},error:null}
}}
const configPath=require.resolve('../config/supabase'),fake=new Module(configPath);fake.loaded=true;fake.exports={createUserClient:()=>client,supabaseAdmin:{auth:{getUser:async()=>({data:{user:{id:'actor',app_metadata:{super_admin:state.superadmin}}},error:null})}}};require.cache[configPath]=fake
const app=express();app.use('/api/reportes',require('../routes/reports.routes'));let server,base
before(async()=>{server=app.listen(0,'127.0.0.1');await new Promise(resolve=>server.once('listening',resolve));base=`http://127.0.0.1:${server.address().port}/api/reportes`})
after(async()=>{await new Promise(resolve=>server.close(resolve))})
beforeEach(()=>Object.assign(state,{permissions:['reportes.ver','reportes.exportar','pacientes.ver'],active:true,superadmin:false,calls:[],tenant:'A',rowCount:1,rows:null,role:'admin'}))
const get=(path,authorized=true)=>fetch(base+path,{headers:authorized?{Authorization:'Bearer mock-user'}:{}})
test('report HTTP authentication, active clinic and Superadmin restrictions fail before data RPC',async()=>{
 assert.equal((await get('/pacientes',false)).status,401);state.active=false;assert.equal((await get('/pacientes')).status,403);state.active=true;state.superadmin=true;assert.equal((await get('/pacientes')).status,403);assert.equal(state.calls.length,0)
})
test('report HTTP independently enforces view/export and module grants',async()=>{
 state.permissions=['reportes.ver'];assert.equal((await get('/pacientes')).status,403)
 state.permissions=['pacientes.ver','reportes.exportar'];assert.equal((await get('/pacientes')).status,403);assert.equal((await get('/pacientes/excel')).status,200)
 state.permissions=['pacientes.ver','reportes.ver'];assert.equal((await get('/pacientes/excel')).status,403)
})
test('report HTTP never accepts a caller tenant and only forwards the authenticated client context',async()=>{
 assert.equal((await get('/pacientes?id_veterinaria=B')).status,400);assert.equal(state.calls.length,0)
 for(const tenant of ['A','B']){state.tenant=tenant;const response=await get('/pacientes');assert.equal(response.status,200);const body=await response.json();assert.equal(body.filas[0].paciente,`Only tenant ${tenant}`);assert.equal(body.columns[0].label,'Paciente')}
 assert.ok(state.calls.every(call=>!('id_veterinaria' in call.args)))
})

test('preview is paginated while the filtered Excel retains every matching row',async()=>{
 state.rowCount=52
 const preview=await (await get('/pacientes?pagina=1&q=Only')).json()
 assert.equal(preview.total,52);assert.equal(preview.filas.length,25);assert.equal(preview.filas[0].paciente,'Only tenant A 25')
 const response=await get('/pacientes/excel?q=Only'),book=new(require('exceljs').Workbook)()
 assert.equal(response.status,200);await book.xlsx.load(Buffer.from(await response.arrayBuffer()))
 assert.equal(book.getWorksheet('Reporte').getCell('A57').value,'Only tenant A 51')
 assert.equal(book.getWorksheet('Reporte').getCell('A2').value,'Clinic A')
 assert.ok(state.calls.every(call=>call.args.p_filters.q==='Only'))
})

test('sales preview and Excel share source, frozen lines, filters and commercial identifiers',async()=>{
 state.permissions=['reportes.ver','reportes.exportar','inventario.vender','inventario.ver','pagos.ver'];state.rows=[
 {id_venta:'sale-a',folio_venta:'V-sale-a',fecha:'2026-12-06T18:00:00Z',tipo_venta:'mostrador',cliente:'Buyer A',producto:'Food frozen',cantidad:1,precio_unitario:25,subtotal:25,total_venta:45,total_pago:45,id_pago:'pay-a',estado:'pagada',moneda:'USD',tipo_cambio:20,metodo:'Efectivo',usuario:'Reception A'},
 {id_venta:'sale-a',folio_venta:'V-sale-a',fecha:'2026-12-06T18:00:00Z',tipo_venta:'mostrador',cliente:'Buyer A',producto:'Toy frozen',cantidad:2,precio_unitario:10,subtotal:20,total_venta:45,total_pago:45,id_pago:'pay-a',estado:'pagada',moneda:'USD',tipo_cambio:20,metodo:'Efectivo',usuario:'Reception A'},
 {id_venta:'sale-b',folio_venta:'V-sale-b',fecha:'2026-12-06T18:10:00Z',tipo_venta:'consulta',producto:'Food with consultation',cantidad:1,precio_unitario:450,subtotal:450,total_venta:450,total_pago:950,id_pago:'pay-b',estado:'pagada',moneda:'MXN',tipo_cambio:1,metodo:'Tarjeta',usuario:'Reception B'},
 {id_venta:'pending',folio_venta:'V-pending',fecha:'2026-12-06T18:20:00Z',tipo_venta:'mostrador',producto:'Pending product',cantidad:1,precio_unitario:100,subtotal:100,total_venta:100,id_pago:null,estado:'pendiente'}];
 const selection='?desde=2026-12-01&hasta=2026-12-06&vista=todas&q=Food';
 const response=await get('/ventas'+selection);assert.equal(response.status,200);const view=await response.json();assert.equal(view.total,4);assert.equal(view.summary['Ventas realizadas'],3);assert.equal(view.summary['Ingresos por ventas'],495);assert.equal(view.summary['Producto más vendido'],'Toy frozen');assert.equal(view.summary['Método de pago más usado'],'Efectivo');
 const excel=await get('/ventas/excel'+selection),book=new(require('exceljs').Workbook)();assert.equal(excel.status,200);await book.xlsx.load(Buffer.from(await excel.arrayBuffer()));const sheet=book.getWorksheet('Reporte');
 const header=Number(sheet.getTable('Datos').table.tableRef.split(':')[0].slice(1));const column=key=>view.columns.findIndex(c=>c.key===key)+1;assert.equal(sheet.getCell(header+1,column('folio_venta')).value,'V-sale-a');assert.equal(sheet.getCell(header+2,column('producto')).value,'Toy frozen');assert.equal(sheet.getCell(header+2,column('precio_unitario')).value,10);assert.equal(sheet.getCell(header+1,column('tipo_cambio')).value,20);assert.equal(sheet.getCell(header+1,column('usuario')).value,'Reception A');assert.equal(sheet.getCell(header+4,column('estado')).value,'Pendiente');
 assert.equal(sheet.getCell(header+2,column('total_venta')).value,'');assert.equal(sheet.getCell(header+2,column('total_pago')).value,'');
 assert.ok(state.calls.every(c=>c.args.p_source==='ventas'&&c.args.p_filters.q==='Food'&&c.args.p_filters.vista==='todas'));
 const income=await(await get('/ingresos_ventas'+selection)).json();assert.equal(income.filas[0].total,495);
})
test('sales exports and catalog enforce effective export, sale, inventory and payment grants',async()=>{
 const grants=['reportes.ver','reportes.exportar','inventario.ver','inventario.vender','pagos.ver'];
 for(const denied of ['reportes.exportar','inventario.ver','inventario.vender','pagos.ver']){state.permissions=grants.filter(p=>p!==denied);assert.equal((await get('/ventas/excel')).status,403)}
 state.permissions=grants.filter(p=>p!=='inventario.vender');const catalog=await(await get('/catalogo')).json();assert.equal(catalog.some(r=>['ventas','ingresos_ventas'].includes(r.id)),false);assert.deepEqual(state.calls,[]);
})

test('delegated physician sale/export permissions do not cross the administrative role boundary',async()=>{state.role='medico';state.permissions=['reportes.ver','reportes.exportar','inventario.ver','inventario.vender','pagos.ver'];assert.equal((await get('/ventas')).status,403);assert.equal((await get('/ventas/excel')).status,403);assert.deepEqual(state.calls,[])})
