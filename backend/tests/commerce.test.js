const assert = require('node:assert/strict')
const { before, after, beforeEach, test } = require('node:test')
const Module = require('node:module')
const express = require('express')
const id = n => `10000000-0000-4000-8000-${String(n).padStart(12, '0')}`
const state = { calls: [], plans: [] }
const client = {
  from(table) {
    assert.notEqual(table, 'producto', 'Product table SELECT is revoked; use the authorized catalog RPC')
    assert.equal(table, 'perfilusuario'); return { select() { return this }, eq() { return this }, maybeSingle: async () => ({ data: state.profile, error: null }) }
  },
  async rpc(name, args) {
    if (name === 'get_my_permissions') return { data: state.permissions, error: null }
    if(name==='vettrack_comercio' && args.p_operacion==='catalogo' && state.plans[0]?.operation!=='catalogo') { state.reads.push(args); return {data:(state.productIds||[id(22)]).map(id_producto=>({id_producto,unidad:state.unit})),error:state.catalogError||null} }
    state.calls.push({ name, args }); const expected = state.plans.shift(); assert.ok(expected, `Unexpected commerce RPC ${name}`)
    assert.equal(name, 'vettrack_comercio'); expected.check?.(args); return { data: expected.data, error: expected.error || null }
  },
}
const configPath = require.resolve('../config/supabase'), fake = new Module(configPath); fake.loaded = true
fake.exports = { createUserClient: () => client, supabaseAdmin: { auth: { getUser: async token => token === 'valid' ? { data: { user: { id: id(1), app_metadata: state.metadata } }, error: null } : { data: { user: null }, error: { message: 'invalid' } }, admin: new Proxy({}, { get() { throw Error('Commerce must never use Auth Admin') } }) } } }
require.cache[configPath] = fake
const app = express(); app.use(express.json()); app.use('/api/ventas', require('../routes/commerce.routes'))
let server, base
before(async () => { server = app.listen(0, '127.0.0.1'); await new Promise(resolve => server.once('listening', resolve)); base = `http://127.0.0.1:${server.address().port}` })
after(async () => { await new Promise(resolve => server.close(resolve)) })
beforeEach(() => {
  state.calls = []; state.plans = [];state.reads=[];state.catalogError=null; state.metadata = {};state.unit='unidad';state.productIds=null; state.profile = { id: id(1), id_veterinaria: id(2), rol: 'recepcionista', activo: true }
  state.permissions = ['inventario.ver', 'inventario.vender', 'inventario.entregar', 'orden_recepcion.ver', 'orden_recepcion.procesar', 'pagos.ver', 'pagos.crear']
})
const plan = (data, check, error, operation) => state.plans.push({ data, check, error, operation })
const request = async (path, method = 'GET', body, token = 'valid') => {
  const response = await fetch(base + '/api/ventas' + path, { method, headers: { ...(token ? { Authorization: 'Bearer ' + token } : {}), ...(body ? { 'Content-Type': 'application/json' } : {}) }, ...(body ? { body: JSON.stringify(body) } : {}) })
  return { status: response.status, body: await response.json() }
}
const sale = () => ({ idempotencia: id(20), id_metodopago: id(21), detalles: [{ id_producto: id(22), cantidad: 1 }] })
test('commerce authenticates and excludes inactive and global Superadmin accounts', async () => {
  assert.equal((await request('/catalogo', 'GET', undefined, null)).status, 401)
  state.profile.activo = false; assert.equal((await request('/catalogo')).status, 403)
  state.profile.activo = true; state.metadata = { super_admin: true }; assert.equal((await request('/catalogo')).status, 403)
  assert.deepEqual(state.calls, [])
})
test('effective permissions separate catalog reading, order reading and selling', async () => {
  state.permissions = ['inventario.ver']
  plan([], args => assert.deepEqual(args, { p_operacion: 'catalogo', p_datos: {} }), null, 'catalogo'); assert.equal((await request('/catalogo')).status, 200)
  assert.equal((await request('/confirmar', 'POST', sale())).status, 403)
  assert.equal((await request('/orden_producto', 'POST', { id_orden: id(30), id_producto: id(22), cantidad: 1 })).status, 403)
  state.permissions = ['orden_recepcion.ver']
  plan([], args => assert.equal(args.p_datos.id_orden, id(30))); assert.equal((await request('/orden_productos?id_orden=' + id(30))).status, 200)
  assert.equal((await request('/orden_producto', 'POST', { id_orden: id(30), id_producto: id(22), cantidad: 1 })).status, 403)
})
test('physician cannot become a cashier through individually delegated sale/payment permissions', async () => {
  state.profile.rol = 'medico'
  assert.equal((await request('/confirmar', 'POST', sale())).status, 403)
  assert.equal((await request('/ventas')).status, 403)
  plan([], null, null, 'catalogo'); assert.equal((await request('/catalogo')).status, 200)
})
test('standalone sale sends no clinic, appointment, patient or owner; preserves request key on retry', async () => {
  for (let retry = 0; retry < 2; retry++) {
    plan({ id_venta: id(40), id_pago: id(41), monto: 850 }, args => assert.deepEqual(args, { p_operacion: 'confirmar', p_datos: sale() }))
    assert.equal((await request('/confirmar', 'POST', sale())).status, 200)
  }
  for (const extra of [{ id_veterinaria: id(99) }, { id_cita: id(99) }, { id_consulta: id(99) }, { id_dueno: id(99) }, { total: 1 }, { tipo_cambio: 1 }, { receta_externa: true }]) assert.equal((await request('/confirmar', 'POST', { ...sale(), ...extra })).status, 400)
})
test('cart rejects caller prices, duplicated products, invalid quantities and arbitrary prescription data', async () => {
  for (const line of [{ id_producto: id(22), cantidad: 1, precio_unitario: 0 }, { id_producto: id(22), cantidad: 0 }, { id_producto: id(22), cantidad: -1 }, { id_producto: id(22), cantidad: 1.0001 }, { id_producto: id(22), cantidad: 1, id_orden_receta: id(30) }, { id_producto: id(22), cantidad: 1, prescripcion_snapshot: {} }]) assert.equal((await request('/confirmar', 'POST', { ...sale(), detalles: [line] })).status, 400)
  assert.equal((await request('/confirmar', 'POST', { ...sale(), detalles: [...sale().detalles, ...sale().detalles] })).status, 400)
  assert.deepEqual(state.calls, [])
})
test('order additional mutations require all sale/order permissions, accept removal and reject browser totals', async () => {
  const body = { id_orden: id(30), id_producto: id(22), cantidad: 0 }
  for (const missing of ['inventario.vender', 'orden_recepcion.ver', 'orden_recepcion.procesar', 'pagos.ver']) {
    const previous = state.permissions; state.permissions = previous.filter(p => p !== missing)
    assert.equal((await request('/orden_producto', 'POST', body)).status, 403); state.permissions = previous
  }
  plan([], args => assert.deepEqual(args.p_datos, body)); assert.equal((await request('/orden_producto', 'POST', body)).status, 200)
  assert.equal((await request('/orden_producto', 'POST', { ...body, precio_unitario: 1 })).status, 400)
  assert.equal((await request('/orden_producto?id_orden=' + id(30))).status, 405)
})
test('MXN/USD validates received precision and leaves authoritative cash totals to SQL', async () => {
  const body = { ...sale(), moneda_recibida: 'USD', monto_recibido: 50 }
  for (const extra of [{ monto_recibido: 1.001 }, { monto_recibido: '50' }, { monto_recibido: -1 }, { moneda_recibida: 'EUR' }]) assert.equal((await request('/confirmar', 'POST', { ...body, ...extra })).status, 400)
  plan(null, undefined, { code: '23514', message: 'Configura el tipo de cambio de caja antes de recibir USD' }); assert.equal((await request('/confirmar', 'POST', body)).status, 409)
  plan({ monto: 850, caja: { cambio_mxn: 150 } }, args => assert.deepEqual(args.p_datos, body)); assert.equal((await request('/confirmar', 'POST', body)).status, 200)
})
test('internal VetTrack prescription uses scoped IDs and enforces delivery permissions before RPC', async () => {
  const body = { ...sale(), detalles: [{ ...sale().detalles[0], id_orden_receta: id(30), id_receta_detalle: id(31) }] }
  for (const missing of ['inventario.entregar', 'orden_recepcion.ver', 'orden_recepcion.procesar']) {
    const previous = state.permissions; state.permissions = previous.filter(p => p !== missing)
    assert.equal((await request('/confirmar', 'POST', body)).status, 403); state.permissions = previous
  }
  plan({}, args => assert.deepEqual(args.p_datos.detalles, body.detalles)); assert.equal((await request('/confirmar', 'POST', body)).status, 200)
  plan(null, undefined, { code: '23514', message: 'Este medicamento requiere una receta válida registrada en VetTrack.' }); const blocked = await request('/confirmar', 'POST', sale()); assert.equal(blocked.status, 409); assert.match(blocked.body.error, /receta válida registrada en VetTrack/)
})
test('admin uses same permission checks; explicit vendor deny cannot be bypassed by viewing inventory', async () => {
  state.profile.rol = 'admin'; state.permissions = state.permissions.filter(p => p !== 'inventario.vender')
  assert.equal((await request('/confirmar', 'POST', sale())).status, 403)
  state.permissions.push('inventario.vender'); plan({}); assert.equal((await request('/confirmar', 'POST', sale())).status, 200)
})

test('commercial whole units reject fractions, zero and malformed quantities before mutation RPC',async()=>{
 for(const cantidad of [0,-1,1.5,5.005,null,'',Number.NaN])assert.equal((await request('/confirmar','POST',{...sale(),detalles:[{id_producto:id(22),cantidad}]})).status,400)
 assert.equal((await request('/orden_producto','POST',{id_orden:id(30),id_producto:id(22),cantidad:1.5})).status,400)
 assert.deepEqual(state.calls,[])
 for(const cantidad of [1,5,20]){plan({});assert.equal((await request('/confirmar','POST',{...sale(),detalles:[{id_producto:id(22),cantidad}]})).status,200)}
})
test('measured sales use the tenant product unit and preserve permitted fractions',async()=>{
 state.unit='g';for(const cantidad of [1.5,5.005]){plan({});assert.equal((await request('/confirmar','POST',{...sale(),detalles:[{id_producto:id(22),cantidad}]})).status,200)}
 state.unit='50';assert.equal((await request('/confirmar','POST',sale())).status,400)
 state.productIds=[];assert.equal((await request('/confirmar','POST',sale())).status,404)
})
test('sales list accepts only shared report filters and cannot receive a caller tenant',async()=>{
 plan([],args=>assert.deepEqual(args.p_datos,{q:'Stock',estado:'pagada',vista:'mostrador',desde:'2026-12-01',hasta:'2026-12-06'}));assert.equal((await request('/ventas?q=Stock&estado=pagada&vista=mostrador&desde=2026-12-01&hasta=2026-12-06')).status,200)
 assert.equal((await request('/ventas?id_veterinaria='+id(99))).status,400)
})

test('admin confirms through the guarded catalog with product table SELECT revoked and no legacy sale grants',async()=>{state.profile.rol='admin';plan({id_pago:id(41)});assert.equal((await request('/confirmar','POST',sale())).status,200);assert.equal(state.reads.length,1);assert.equal(state.calls.length,1);assert.ok(!state.permissions.some(p=>p.startsWith('venta_libre.')));state.catalogError={code:'42501',message:'denied'};assert.equal((await request('/confirmar','POST',sale())).status,403);assert.equal(state.calls.length,1)});
