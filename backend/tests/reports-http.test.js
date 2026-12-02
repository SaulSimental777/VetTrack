const {test,before,after,beforeEach}=require('node:test'),assert=require('node:assert/strict'),Module=require('node:module'),express=require('express')
const state={permissions:[],active:true,superadmin:false,calls:[],tenant:'A'}
const client={from(table){return{select(){return this},eq(){return this},maybeSingle:async()=>({data:table==='veterinaria'?{nombre:`Clinic ${state.tenant}`}:{id:'actor',id_veterinaria:state.tenant,rol:'admin',activo:state.active},error:null})}},rpc:async(name,args)=>{
 if(name==='get_my_permissions')return{data:state.permissions,error:null}
 state.calls.push({name,args});return{data:{filas:Array.from({length:state.rowCount||1},(_,i)=>({nombre:`Only tenant ${state.tenant}${i?' '+i:''}`,consultas:1})),hay_mas:false},error:null}
}}
const configPath=require.resolve('../config/supabase'),fake=new Module(configPath);fake.loaded=true;fake.exports={createUserClient:()=>client,supabaseAdmin:{auth:{getUser:async()=>({data:{user:{id:'actor',app_metadata:{super_admin:state.superadmin}}},error:null})}}};require.cache[configPath]=fake
const app=express();app.use('/api/reportes',require('../routes/reports.routes'));let server,base
before(async()=>{server=app.listen(0,'127.0.0.1');await new Promise(resolve=>server.once('listening',resolve));base=`http://127.0.0.1:${server.address().port}/api/reportes`})
after(async()=>{await new Promise(resolve=>server.close(resolve))})
beforeEach(()=>Object.assign(state,{permissions:['reportes.ver','reportes.exportar','pacientes.ver'],active:true,superadmin:false,calls:[],tenant:'A',rowCount:1}))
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
