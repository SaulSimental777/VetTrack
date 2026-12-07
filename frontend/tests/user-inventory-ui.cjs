// Local browser smoke: fake Auth/API environment overrides, no Supabase traffic.
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const net = require('node:net');
async function freePort() { const listener=net.createServer(); await new Promise((resolve,reject)=>listener.once('error',reject).listen(0,'127.0.0.1',resolve)); const port=listener.address().port; await new Promise(resolve=>listener.close(resolve)); return port; }
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'vettrack-user-inventory-browser-'));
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
  const click=s=>evaluate(`(()=>{const scope=[...document.querySelectorAll('dialog[open]')].at(-1)||document;const b=[...scope.querySelectorAll('button')].find(b=>b.textContent.includes(${JSON.stringify(s)})&&!b.disabled);if(!b)throw Error('Missing action '+${JSON.stringify(s)});b.click()})()`);
  const fill=(selector,value)=>evaluate(`(()=>{const e=document.querySelector(${JSON.stringify(selector)});Object.getOwnPropertyDescriptor(e.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:HTMLInputElement.prototype,'value').set.call(e,${JSON.stringify(value)});e.dispatchEvent(new Event('input',{bubbles:true}))})()`);
  const route=async p=>{await evaluate('location.hash='+JSON.stringify(p));await wait(90);await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")&&!document.querySelector(".users-loading")&&!document.querySelector(".content").innerText.includes("Cargando módulo")'),'module '+p);};
  const shot=async(name,full=false)=>{await wait(240);const metrics=full?await cdp('Page.getLayoutMetrics'):null;const result=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:full,...(full?{clip:{x:0,y:0,width:metrics.cssContentSize.width,height:metrics.cssContentSize.height,scale:1}}:{})});fs.writeFileSync(path.join(temp,name+'.png'),Buffer.from(result.data,'base64'));};
  const login=async role=>{await cdp('Page.navigate',{url:base+'/?as='+role+'#'+(role==='superadmin'?'/superadmin/dashboard':'/dashboard')});await until(()=>text('Iniciar sesión'),'login');await fill('input[type=email]',role+'@example.test');await fill('input[type=password]','MockOnly123!');await click('Iniciar sesión');await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")'),'workspace');await wait(180);};
  const select = (selector,value) => evaluate(`(async()=>{const el=document.querySelector(${JSON.stringify(selector)});if(!el)throw Error('Missing selector');if(el.getAttribute('role')==='combobox'){for(let i=0;i<30&&el.matches(':disabled');i++)await new Promise(r=>setTimeout(r,50));el.focus();el.click();await new Promise(r=>setTimeout(r,80));const option=[...el.closest('.searchable-select').querySelectorAll('[role=option]')].find(o=>o.getAttribute('data-option-value')===${JSON.stringify(value)});if(!option)throw Error('Missing option '+${JSON.stringify(value)});option.click()}else{el.value=${JSON.stringify(value)};el.dispatchEvent(new Event('change',{bubbles:true}))}})()`);

  await cdp('Page.addScriptToEvaluateOnNewDocument',{source:'('+require('./fixtures/governance-browser.cjs').toString()+')('+JSON.stringify(permissionFixture)+');'});
  const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
  const rowAction=(name,action)=>evaluate(`(()=>{const r=[...document.querySelectorAll('tbody tr')].find(r=>r.innerText.includes(${JSON.stringify(name)}));const b=[...r.querySelectorAll('button')].find(b=>b.textContent===${JSON.stringify(action)});if(!b||b.disabled)throw Error('Unavailable row action');b.click()})()`);
  await login('admin');await route('/configuracion/usuarios');await until(()=>text('Administrador principal'),'primary badge');
  await evaluate('document.querySelector(\'[aria-label="Permisos de Principal"]\').click()');await until(()=>text('Realizar ventas'),'friendly permission names');
  const saleMode='select[aria-label="Modo de permiso: Realizar ventas"]';
  assert.equal(await evaluate('document.querySelector('+JSON.stringify(saleMode)+').disabled'),false,'admin own permissions editable');
  await select(saleMode,'deny');await click('Guardar permisos');await until(()=>text('Permisos personalizados guardados.'),'admin deny saved');
  assert.equal(await evaluate('window.__finalSmoke.governance.overrides['+JSON.stringify(id(23))+']["inventario.vender"]'),false);
  await select(saleMode,'inherit');await click('Guardar permisos');await until(()=>evaluate('!Object.hasOwn(window.__finalSmoke.governance.overrides['+JSON.stringify(id(23))+'],"inventario.vender")'),'admin inherit restored');await click('Cerrar');
  await evaluate('document.querySelector(\'[aria-label="Permisos de Secundario"]\').click()');await until(()=>text('Realizar ventas'),'secondary permissions editable by principal');await click('Cerrar');
  await evaluate('window.__finalSmoke.governance.actor='+JSON.stringify(id(26))+';window.dispatchEvent(new Event("vettrack:access-changed"))');await until(()=>evaluate('document.querySelector(\'[aria-label="Permisos de Principal"]\')?.disabled'),'secondary cannot manage principal');
  assert.equal(await evaluate('!!document.querySelector(\'[aria-label="Editar a Principal"]\')'),false);assert.equal(await evaluate('document.querySelector(\'[aria-label="Permisos de Secundario"]\').disabled'),false);
  await shot('usuarios-proteccion-principal');
  await route('/inventario');await click('Productos de venta');await rowAction('Alimento adulto','Retirar producto');await until(()=>text('Este producto todavía tiene existencias registradas.'),'stock-retirement warning');
  assert.equal(await evaluate('[...document.querySelectorAll("dialog button")].find(b=>b.textContent==="Retirar producto").disabled'),true,'reason required');
  await select('#product-lifecycle-reason','Producto descontinuado');await click('Retirar producto');await until(()=>evaluate('!document.querySelector("dialog[open]")'),'product retired');
  assert.equal(await evaluate('window.__finalSmoke.products.find(p=>p.id_producto==='+JSON.stringify(id(120))+').stock_actual'),10);assert.equal(await evaluate('window.__finalSmoke.commerce.stockMoves'),0);assert.equal(await text('Alimento adulto'),false);
  await select('#inventory-state','inactivos');await until(()=>text('Alimento adulto'),'inactive filter');await click('Stock / lotes');await until(()=>text('Físico: 10'),'retired physical stock visible');assert.equal(await text('Producto descontinuado'),true);
  await rowAction('Alimento adulto','Eliminar definitivamente');await select('#product-lifecycle-reason','Producto creado por error');await click('Eliminar definitivamente');await until(()=>text('El producto tiene existencias o historial.'),'unsafe delete blocked');await click('Cancelar');
  await route('/ventas');await until(()=>text('Nueva venta'),'POS excludes inactive');await evaluate('document.querySelector("#sale-product").click()');await wait(80);assert.equal(await evaluate('[...document.querySelectorAll("[role=option]")].some(o=>o.textContent.includes("Alimento adulto"))'),false);await evaluate('document.activeElement.blur()');
  await route('/inventario');await select('#inventory-state','inactivos');await click('Productos de venta');await rowAction('Alimento adulto','Reactivar producto');await select('#product-lifecycle-reason','Corrección administrativa');await click('Reactivar producto');await until(()=>evaluate('!document.querySelector("dialog[open]")'),'reactivated');await select('#inventory-state','activos');await until(()=>text('Alimento adulto'),'active again');
  await click('Crear producto');await fill('#inventory-nombre','Producto por error');await select('#inventory-tipo_producto','venta_libre');await select('#inventory-unidad','otra');await fill('#inventory-unit-custom','blister especial');await click('Guardar cambios');await until(()=>text('Producto creado. Stock actual: 0.'),'creation stock-zero notice');
  const created=await evaluate('window.__finalSmoke.products.find(p=>p.nombre==="Producto por error")');assert.equal(created.stock_actual,0);assert.equal(created.unidad,'blister especial');
  await rowAction('Producto por error','Retirar producto');await select('#product-lifecycle-reason','otro');await fill('#product-lifecycle-detail','Registro accidental');await click('Retirar producto');await until(()=>evaluate('!document.querySelector("dialog[open]")'),'unused retired');await select('#inventory-state','inactivos');await rowAction('Producto por error','Eliminar definitivamente');await select('#product-lifecycle-reason','Producto creado por error');await click('Eliminar definitivamente');await until(()=>evaluate('!document.querySelector("dialog[open]")'),'unused deleted');assert.equal(await evaluate('window.__finalSmoke.products.some(p=>p.nombre==="Producto por error")'),false);
  await select('#inventory-state','todos');await shot('inventario-retiro-filtros',true);
  for(const role of ['recepcionista','medico']){
    await login(role);await evaluate('window.__finalSmoke.permissionOverride='+JSON.stringify([...permissionFixture.admin])+';window.dispatchEvent(new Event("vettrack:access-changed"))');await route('/configuracion/usuarios');await until(()=>text('Usuarios de la clínica'),'delegated users view');assert.equal(await evaluate('[...document.querySelectorAll("button")].some(b=>b.getAttribute("aria-label")?.startsWith("Permisos de"))'),false,'non-admin cannot see permission manager even with gifted key');
  }
  assert.deepEqual(exceptions,[]);assert.deepEqual(await evaluate('window.__finalSmoke.unknown'),[]);
  console.log('PASS user/inventory UI: editable admin overrides, restore inheritance, protected primary vs secondary, role barrier, compact catalog, custom unit, zero initial stock, retirement warning/reason, physical stock and history retention, active/inactive/all filters, inactive excluded from POS, reactivation, safe-delete refusal and never-used deletion.');console.log('Screenshots: '+temp);
})().catch(async error=>{if(diagnose)console.error(JSON.stringify(await diagnose()));console.error(error.stack||error);process.exitCode=1;}).finally(()=>{clearTimeout(deadline);ws?.close();for(const child of children)child.kill();});
