// Local browser smoke: fake Auth/API environment overrides, no Supabase traffic.
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const net = require('node:net');
async function freePort() { const listener=net.createServer(); await new Promise((resolve,reject)=>listener.once('error',reject).listen(0,'127.0.0.1',resolve)); const port=listener.address().port; await new Promise(resolve=>listener.close(resolve)); return port; }
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'vettrack-commerce-browser-'));
const children = [];
let ws; let diagnose;
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
async function until(task, label, timeout = 12000) {
  const start = Date.now();
  while (Date.now() - start < timeout) { try { const result = await task(); if (result) return result; } catch {} await wait(60); }
  if(diagnose) console.error(JSON.stringify(await diagnose()));
  throw new Error('Timeout: ' + label);
}
const deadline = setTimeout(() => { console.error('Smoke deadline exceeded'); for (const child of children) child.kill(); process.exit(1); }, 420000);
deadline.unref();
(async () => {
  const permissionFixture=JSON.parse(fs.readFileSync(path.join(__dirname,'fixtures/permissions.json'),'utf8'));
  permissionFixture.admin.push('reportes.exportar');
  const frontend = path.resolve(__dirname, '..');
  const vitePort=await freePort(), chromePort=await freePort();
  const base='http://127.0.0.1:'+vitePort, debug='http://127.0.0.1:'+chromePort;
  const vite = spawn(process.execPath, [path.join(frontend, 'node_modules/vite/bin/vite.js'), '--host', '127.0.0.1', '--port', String(vitePort), '--strictPort'], { cwd: frontend, windowsHide: true, env: { ...process.env, VITE_SUPABASE_URL: 'https://vettrack-smoke.invalid', VITE_SUPABASE_ANON_KEY: 'fake-anon-key', VITE_API_URL: base }, stdio: 'ignore' });
  children.push(vite);
  await until(async () => (await fetch(base, { signal: AbortSignal.timeout(1500) })).ok, 'Vite');
  const chrome = spawn(process.env.CHROME_BIN || 'C:/Program Files/Google/Chrome/Application/chrome.exe', ['--headless=new', '--disable-gpu', '--in-process-gpu', '--no-sandbox', '--disable-gpu-sandbox', '--disable-software-rasterizer', '--no-first-run', '--no-default-browser-check', '--disable-background-networking', '--disable-component-update', '--disable-extensions', '--disable-sync', '--metrics-recording-only', '--remote-debugging-port='+chromePort, '--user-data-dir=' + path.join(temp, 'chrome'), 'about:blank'], { windowsHide: true, stdio: 'ignore' });
  children.push(chrome);
  await until(async () => (await fetch(debug+'/json/version', { signal: AbortSignal.timeout(1500) })).ok, 'Chrome');
  const target = await (await fetch(debug+'/json/new?about:blank', { method: 'PUT', signal: AbortSignal.timeout(3000) })).json();
  ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { const timer = setTimeout(() => reject(new Error('WS timeout')), 5000); ws.onopen = () => { clearTimeout(timer); resolve(); }; ws.onerror = reject; });
  let nextId = 0;
  const requests = new Map();
  const exceptions = [];
  ws.onmessage = event => { const item = JSON.parse(event.data); if (item.id) { const request = requests.get(item.id); requests.delete(item.id); item.error ? request.reject(new Error(item.error.message)) : request.resolve(item.result); } else if (item.method === 'Runtime.exceptionThrown') exceptions.push(item.params.exceptionDetails.exception?.description || item.params.exceptionDetails.text); };
  const cdp = (method, params = {}) => new Promise((resolve, reject) => { const id = ++nextId; const timer = setTimeout(() => reject(new Error('CDP timeout ' + method)), 15000); requests.set(id, { resolve: result => { clearTimeout(timer); resolve(result); }, reject: error => { clearTimeout(timer); reject(error); } }); ws.send(JSON.stringify({ id, method, params })); });
  const evaluate = async expression => { const result = await cdp('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true, userGesture: true }); if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description || result.exceptionDetails.text); return result.result.value; };
  diagnose=async()=>({state:await evaluate('({body:document.body.innerText,unknown:window.__finalSmoke?.unknown,activeElement:document.activeElement.className})'),exceptions});
  await cdp('Page.enable'); await cdp('Runtime.enable');
  await cdp('Emulation.setDeviceMetricsOverride', { width: 1440, height: 1000, deviceScaleFactor: 1, mobile: false });
  const source='('+require('./fixtures/platform-browser.cjs').toString()+')('+JSON.stringify(permissionFixture)+');';
  await cdp('Page.addScriptToEvaluateOnNewDocument',{source});
  await cdp('Page.addScriptToEvaluateOnNewDocument',{source:'('+require('./fixtures/clinical-flow-browser.cjs').toString()+')();'});
  await cdp('Page.addScriptToEvaluateOnNewDocument',{source:'('+require('./fixtures/commerce-browser.cjs').toString()+')();'});
  const text=s=>evaluate('document.body.innerText.includes('+JSON.stringify(s)+')');
  const click=s=>evaluate(`(()=>{const scope=document.querySelector('dialog[open]')||document;const b=[...scope.querySelectorAll('button')].find(b=>b.textContent.includes(${JSON.stringify(s)})&&!b.disabled);if(!b)throw Error('Missing action '+${JSON.stringify(s)});b.click()})()`);
  const fill=(selector,value)=>evaluate(`(()=>{const e=document.querySelector(${JSON.stringify(selector)});Object.getOwnPropertyDescriptor(e.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:HTMLInputElement.prototype,'value').set.call(e,${JSON.stringify(value)});e.dispatchEvent(new Event('input',{bubbles:true}))})()`);
  const route=async p=>{await evaluate('location.hash='+JSON.stringify(p));await wait(90);await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")&&!document.querySelector(".users-loading")&&!document.querySelector(".content").innerText.includes("Cargando módulo")'),'module '+p);};
  const shot=async(name,full=false)=>{await wait(240);const metrics=full?await cdp('Page.getLayoutMetrics'):null;const result=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:full,...(full?{clip:{x:0,y:0,width:metrics.cssContentSize.width,height:metrics.cssContentSize.height,scale:1}}:{})});fs.writeFileSync(path.join(temp,name+'.png'),Buffer.from(result.data,'base64'));};
  const login=async role=>{await cdp('Page.navigate',{url:base+'/?as='+role+'#'+(role==='superadmin'?'/superadmin/dashboard':'/dashboard')});await until(()=>text('Iniciar sesión'),'login');await fill('input[type=email]',role+'@example.test');await fill('input[type=password]','MockOnly123!');await click('Iniciar sesión');await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")'),'workspace');await wait(180);};
  const select = (selector,value) => evaluate(`(async()=>{const el=document.querySelector(${JSON.stringify(selector)});if(!el)throw Error('Missing selector');if(el.getAttribute('role')==='combobox'){for(let i=0;i<30&&el.matches(':disabled');i++)await new Promise(r=>setTimeout(r,50));el.focus();el.click();await new Promise(r=>setTimeout(r,80));const option=[...el.closest('.searchable-select').querySelectorAll('[role=option]')].find(o=>o.getAttribute('data-option-value')===${JSON.stringify(value)});if(!option)throw Error('Missing option '+${JSON.stringify(value)});option.click()}else{el.value=${JSON.stringify(value)};el.dispatchEvent(new Event('change',{bubbles:true}))}})()`);

  const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
  const sectionAction=(kind,label)=>evaluate(`(()=>{const b=[...document.querySelector('#clinical-'+${JSON.stringify(kind)}).querySelectorAll('button')].find(b=>b.textContent.includes(${JSON.stringify(label)})&&!b.disabled);if(!b)throw Error('Missing clinical action');b.click()})()`);
  const submit=()=>evaluate("document.querySelector('.clinical-inline-editor form').requestSubmit()");
  const refreshPermissions=async permissions=>{await evaluate('window.__finalSmoke.permissionOverride='+JSON.stringify(permissions)+';window.dispatchEvent(new Event("vettrack:access-changed"))');await wait(200)};
  await login('medico');await route('/clinica?consulta='+id(70));await until(()=>text('Valoración'),'consultation');
  assert.equal(await text('Frecuencia cardiaca (lpm)'),true);assert.equal(await text('Frecuencia respiratoria (rpm)'),true);assert.equal(await text('TRC (segundos)'),true);
  assert.equal(await text('Pronóstico'),false);
  const core=await evaluate("[...document.querySelectorAll('.clinical-workspace textarea')].map(e=>e.id)");
  if(core.includes('consultation-motivo_consulta'))await fill('#consultation-motivo_consulta','Motivo sin perder');
  for(const kind of ['vacuna','desparasitacion']){
   for(const capture of ['antecedente','propietario','clinica']){
    await sectionAction(kind,'Registrar');await until(()=>evaluate('!!document.querySelector("#flow-capture")'),'capture chooser');
    assert.deepEqual(await evaluate('[...document.querySelector("#flow-capture").options].map(o=>o.value)'),['','propietario','antecedente','clinica']);
    await select('#flow-capture',capture);
    for(const selector of ['#flow-origin-origen','#clinical-registro_tipo','#clinical-evidencia','#clinical-lote','#clinical-laboratorio'])assert.equal(await evaluate('!!document.querySelector('+JSON.stringify(selector)+')'),false,'no technical field '+selector);
    const name=kind+' '+capture;
    await fill(kind==='vacuna'?'#clinical-nombre':'#clinical-producto',name);
    const date=kind==='vacuna'?'#clinical-fecha_aplicacion':'#clinical-fecha';
    if(capture==='antecedente'){assert.equal(await evaluate('document.querySelector('+JSON.stringify(date)+').required'),false);await fill(date,'');assert.equal(await evaluate('!!document.querySelector("#clinical-dosis")'),false)}
    else assert.equal(await evaluate('document.querySelector('+JSON.stringify(date)+').value.length'),10);
    if(capture==='clinica'){await select('#flow-product',id(101));await fill('#flow-stock-cantidad','1')}
    else assert.equal(await evaluate('!!document.querySelector("#flow-product")'),false);
    const before=await evaluate('window.__finalSmoke.flow.stock');await submit();await until(()=>evaluate('!document.querySelector(".clinical-inline-editor")'),'saved '+name);
    const row=await evaluate('window.__finalSmoke.flow.records.at(-1).row');assert.equal(row.captura_tipo,capture);assert.equal(row.id_consulta||null,capture==='antecedente'?null:id(70));
    assert.equal(await evaluate('window.__finalSmoke.flow.stock'),before-(capture==='clinica'?1:0));
    if(capture!=='antecedente')assert.equal(await text(name),true);
   }
  }
  assert.equal(await evaluate('window.__finalSmoke.flow.bundle.vacunas.length'),2);assert.equal(await evaluate('window.__finalSmoke.flow.bundle.desparasitaciones.length'),2);
  await sectionAction('estudio','Registrar');await until(()=>evaluate('!!document.querySelector("#clinical-nombre")'),'study editor');
  assert.equal(await evaluate("[...document.querySelector('#clinical-estudio').querySelectorAll('button')].some(b=>b.textContent==='Registrar')"),false);
  await fill('#clinical-nombre','Estudio de control');await fill('#clinical-indicacion','Seguimiento');await submit();await until(()=>text('Registrar otro estudio'),'next study action');
  await shot('preventivos-estudios',true);
  await login('recepcionista');await route('/ordenes-recepcion');await until(()=>text('Productos adicionales'),'additional products');
  await click('Agregar producto');await select('#additional-product-'+id(80),id(120));await fill('#additional-quantity-'+id(80),'1');await click('Agregar a la orden');await until(()=>text('Alimento adulto × 1'),'added extra');
  assert.equal(await evaluate('window.__finalSmoke.commerce.stockMoves'),0,'quote never moves stock');
  await click('Quitar');await until(()=>evaluate('window.__finalSmoke.commerce.extras.length===0'),'removed extra');
  await click('Agregar producto');await select('#additional-product-'+id(80),id(121));await fill('#additional-quantity-'+id(80),'99');await click('Agregar a la orden');await until(()=>text('Existencias insuficientes'),'insufficient extra');await fill('#additional-quantity-'+id(80),'2');await click('Agregar a la orden');await until(()=>text('Juguete × 2'),'valid extra');
  await route('/pagos?orden='+id(80));await until(()=>text('Total a cobrar (MXN)'),'pay order');assert.equal(await text('$770.00'),true);
  await evaluate('window.__finalSmoke.flow.delivery.estado_entrega="no_entregada"');await route('/ordenes-recepcion');await route('/pagos?orden='+id(80));await until(()=>evaluate('!!document.querySelector("#payment-method")'),'payment fields');
  await select('#payment-method',id(200));await fill('#cash-received','1000');await click('Registrar pago');await click('Confirmar pago recibido');await until(()=>text('Descargar recibo'),'extra payment');assert.equal(await evaluate('window.__finalSmoke.flow.payment.monto'),770);assert.equal(await evaluate('window.__finalSmoke.commerce.stockMoves'),1);
  await route('/ventas');await until(()=>text('Nueva venta'),'POS');
  for(const [n,q] of [[120,1],[122,2]]){await select('#sale-product',id(n));await fill('#sale-quantity',String(q));await click('Agregar al carrito')}
  await fill('#sale-customer','Cliente opcional');await select('#sale-method',id(200));await fill('#sale-cash-received','800');assert.equal(await evaluate("[...document.querySelectorAll('button')].find(b=>b.textContent==='Confirmar venta y pago').disabled"),true);
  await fill('#sale-cash-received','1000');await click('Confirmar venta y pago');await click('Confirmar entrega y pago');await until(()=>text('Venta entregada y pago registrado'),'MXN sale');assert.equal(await text('$100.00'),true);await click('Descargar recibo');
  await click('Nueva venta');await select('#sale-product',id(121));await click('Agregar al carrito');await select('#sale-cash-currency','USD');await fill('#sale-cash-received','10');await click('Confirmar venta y pago');await click('Confirmar entrega y pago');await until(()=>text('Venta entregada y pago registrado'),'USD sale');assert.equal(await text('$80.00'),true);
  const sent=await evaluate('window.__finalSmoke.commerce.requests.filter(r=>r.path.endsWith("/confirmar")).map(r=>r.body)');assert.equal(sent.length,2);assert.equal(sent[1].moneda_recibida,'USD');
  for(const body of sent)for(const key of ['id_veterinaria','id_consulta','id_cita','id_mascota','id_dueno','monto','total','precio_unitario'])assert.equal(Object.hasOwn(body,key),false,'client omits '+key);
  assert.equal(sent[0].detalles.length,2);assert.equal(sent[1].cliente_nombre,undefined);
  await shot('venta-pagada-usd');
  await click('Nueva venta');await select('#sale-product',id(123));await until(()=>text('No hay recetas pendientes de entrega para este medicamento.'),'Rx requirement');assert.equal(await evaluate("[...document.querySelectorAll('button')].find(b=>b.textContent==='Agregar al carrito').disabled"),true);assert.equal(await evaluate('!!document.querySelector("input[type=file],input[type=url]")'),false,'no external prescription');
  await evaluate('window.__finalSmoke.commerce.candidates=[{id_producto:'+JSON.stringify(id(123))+',id_orden:'+JSON.stringify(id(80))+',id_detalle:'+JSON.stringify(id(92))+',cantidad:1,paciente:"Marvin",propietario:"Jaziel"}]');await route('/inventario');await route('/ventas');await until(()=>text('Nueva venta'),'reload POS');await select('#sale-product',id(123));await select('#sale-prescription',id(92));await click('Agregar al carrito');await select('#sale-method',id(201));await click('Confirmar venta y pago');await click('Confirmar entrega y pago');await until(()=>text('Venta entregada y pago registrado'),'valid internal Rx');
  const rx=await evaluate('window.__finalSmoke.commerce.requests.filter(r=>r.path.endsWith("/confirmar")).at(-1).body.detalles[0]');assert.equal(rx.id_receta_detalle,id(92));assert.equal(rx.cantidad,1);
  await refreshPermissions(['inventario.ver']);await route('/inventario');await until(()=>text('Catálogo'),'read-only inventory');for(const label of ['Crear producto','Editar producto','Ajustar inventario','Ir a Ventas'])assert.equal(await text(label),false,'read only '+label);await route('/ventas');await until(()=>text('403'),'seller explicitly denied');
  const delegated=[...permissionFixture.recepcionista,'inventario.crear','inventario.editar','inventario.movimientos'];await refreshPermissions(delegated);await route('/inventario');await until(()=>text('Crear producto'),'delegated catalog');assert.equal(await text('Ajustar inventario'),false);await click('Medicamentos');assert.equal(await text('Editar'),true);await click('Movimientos');await until(()=>text('USUARIO'),'delegated ledger');await route('/expediente');await until(()=>text('403'),'reception clinical role barrier');
  await login('medico');await refreshPermissions([...permissionFixture.medico,'inventario.vender','pagos.ver','pagos.crear']);await route('/ventas');await until(()=>text('403'),'physician cash role barrier');
  await login('admin');
  await evaluate('window.__finalSmoke.products.find(p=>p.id_producto==='+JSON.stringify(id(123))+').venta_habilitada=false');
  await route('/inventario');await until(()=>text('Medicamento con receta'),'medicine catalog');
  await evaluate("(()=>{const tr=[...document.querySelectorAll('tr')].find(r=>r.innerText.includes('Medicamento con receta'));[...tr.querySelectorAll('button')].find(b=>b.textContent==='Editar').click()})()");
  await until(()=>evaluate('!!document.querySelector("#inventory-sale-condition")'),'condition editor');assert.equal(await evaluate('document.querySelector("#inventory-sale-condition").value'),'interno');
  await fill('#inventory-nombre','Medicamento interno editado');await click('Guardar cambios');await until(()=>evaluate('!document.querySelector("dialog[open]")'),'internal edited');assert.equal(await evaluate('window.__finalSmoke.commerce.requests.at(-1).body.requiere_receta'),true,'editing internal product preserves prescription requirement');
  await click('Crear producto');await until(()=>evaluate('!!document.querySelector("#inventory-nombre")'),'insumo form');await fill('#inventory-nombre','Insumo comercial');await select('#inventory-tipo_producto','insumo');await select('#inventory-sale-condition','permitida');await click('Guardar cambios');await until(()=>evaluate('!document.querySelector("dialog[open]")'),'insumo saved');assert.equal(await evaluate('window.__finalSmoke.commerce.requests.at(-1).body.venta_habilitada'),true);
  for(const [width,height] of [[1536,864],[390,844]]){await cdp('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false});await route('/dashboard');await route('/ventas');await until(()=>text('Nueva venta'),'responsive POS');assert.equal(await evaluate('document.documentElement.scrollWidth<=innerWidth+1'),true,'POS overflow '+width);await select('#sale-product',id(120));await click('Agregar al carrito');await shot('punto-venta-'+width,true)}
  assert.deepEqual(exceptions,[]);console.log('PASS clinical commerce browser: six preventive captures, optional antecedent date/dose, study actions, order add/remove/stock error/payment, POS cart/MXN/USD/receipt, internal Rx, delegated and denied permissions, role barriers, desktop/mobile.');console.log('Screenshots: '+temp);
})().catch(async error=>{if(diagnose)console.error(JSON.stringify(await diagnose()));console.error(error.stack||error);process.exitCode=1;}).finally(()=>{clearTimeout(deadline);ws?.close();for(const child of children)child.kill();});
