// Local browser smoke: fake Auth/API environment overrides, no Supabase traffic.
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const net = require('node:net');
async function freePort() { const listener=net.createServer(); await new Promise((resolve,reject)=>listener.once('error',reject).listen(0,'127.0.0.1',resolve)); const port=listener.address().port; await new Promise(resolve=>listener.close(resolve)); return port; }
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'vettrack-flow-browser-'));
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
  const text=s=>evaluate('document.body.innerText.includes('+JSON.stringify(s)+')');
  const click=s=>evaluate(`(()=>{const scope=document.querySelector('dialog[open]')||document;const b=[...scope.querySelectorAll('button')].find(b=>b.textContent.includes(${JSON.stringify(s)})&&!b.disabled);if(!b)throw Error('Missing action '+${JSON.stringify(s)});b.click()})()`);
  const fill=(selector,value)=>evaluate(`(()=>{const e=document.querySelector(${JSON.stringify(selector)});Object.getOwnPropertyDescriptor(e.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:HTMLInputElement.prototype,'value').set.call(e,${JSON.stringify(value)});e.dispatchEvent(new Event('input',{bubbles:true}))})()`);
  const route=async p=>{await evaluate('location.hash='+JSON.stringify(p));await wait(90);await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")&&!document.querySelector(".users-loading")&&!document.querySelector(".content").innerText.includes("Cargando módulo")'),'module '+p);};
  const shot=async(name,full=false)=>{await wait(240);const metrics=full?await cdp('Page.getLayoutMetrics'):null;const result=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:full,...(full?{clip:{x:0,y:0,width:metrics.cssContentSize.width,height:metrics.cssContentSize.height,scale:1}}:{})});fs.writeFileSync(path.join(temp,name+'.png'),Buffer.from(result.data,'base64'));};
  const login=async role=>{await cdp('Page.navigate',{url:base+'/?as='+role+'#'+(role==='superadmin'?'/superadmin/dashboard':'/dashboard')});await until(()=>text('Iniciar sesión'),'login');await fill('input[type=email]',role+'@example.test');await fill('input[type=password]','MockOnly123!');await click('Iniciar sesión');await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")'),'workspace');await wait(180);};
  const select = (selector,value) => evaluate(`(async()=>{const el=document.querySelector(${JSON.stringify(selector)});if(!el)throw Error('Missing selector');if(el.getAttribute('role')==='combobox'){for(let i=0;i<30&&el.matches(':disabled');i++)await new Promise(r=>setTimeout(r,50));el.focus();el.click();await new Promise(r=>setTimeout(r,80));const option=[...el.closest('.searchable-select').querySelectorAll('[role=option]')].find(o=>o.getAttribute('data-option-value')===${JSON.stringify(value)});if(!option)throw Error('Missing option '+${JSON.stringify(value)});option.click()}else{el.value=${JSON.stringify(value)};el.dispatchEvent(new Event('change',{bubbles:true}))}})()`);

  const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
  const buttonIn=(selector,label)=>evaluate("(()=>{const b=[...document.querySelector("+JSON.stringify(selector)+").querySelectorAll('button')].find(b=>b.textContent.includes("+JSON.stringify(label)+")&&!b.disabled);if(!b)throw Error('Missing section action');b.click()})()");
  const submit=()=>evaluate("document.querySelector('.clinical-inline-editor form').requestSubmit()");
  await login('medico');await route('/clinica?consulta='+id(70));await until(()=>text('Valoración'),'consultation');
  assert.equal(await text('Atención'),true);assert.equal(await text('Egreso'),true);assert.equal(await text('Observaciones administrativas para recepción'),false);
  const sections=await evaluate("[...document.querySelectorAll('.clinical-workspace > [id]')].map(e=>e.id)");assert.ok(sections.indexOf('clinical-estudio')<sections.indexOf('clinical-diagnostico'));assert.ok(sections.indexOf('clinical-servicios')<sections.indexOf('clinical-vacuna'));assert.ok(sections.indexOf('clinical-receta')<sections.indexOf('clinical-indicaciones'));
  await buttonIn('#clinical-estudio','Registrar');await until(()=>evaluate('!!document.querySelector("#clinical-estado")'),'study editor');
  assert.equal(await evaluate('!!document.querySelector("#clinical-fecha")'),false,'no performed date while requested');assert.equal(await evaluate('!!document.querySelector("#clinical-resultado")'),false);
  assert.deepEqual(await evaluate('[...document.querySelector("#flow-origin-origen").options].map(o=>o.value)'),['esta_clinica'],'requested study cannot select external origin');
  await select('#clinical-estado','finalizado');await select('#flow-origin-origen','externo');
  await select('#clinical-estado','solicitado');
  assert.equal(await evaluate('document.querySelector("#flow-origin-origen").value'),'esta_clinica','switching back to request resets external origin');
  assert.deepEqual(await evaluate('[...document.querySelector("#flow-origin-origen").options].map(o=>o.value)'),['esta_clinica']);
  assert.equal(await evaluate('!!document.querySelector("input[type=file]")'),false,'initial study has no upload');
  await fill('#clinical-nombre','Radiografía solicitada');await fill('#clinical-indicacion','Valorar lesión');await submit();await until(()=>text('Radiografía solicitada'),'study saved');
  assert.equal(await evaluate('window.__finalSmoke.flow.records.length'),1);
  const studyPayload=await evaluate('window.__finalSmoke.flow.requests.filter(r=>r.path.endsWith("/flujo/estudio")).at(-1).body');
  assert.equal(studyPayload.origen,'esta_clinica');assert.equal(studyPayload.estado,'solicitado');
  for(const key of ['archivo_adjunto','archivo_url','fecha','resultado'])assert.equal(Object.hasOwn(studyPayload,key),false,'initial requested study omits '+key);

  await buttonIn('#clinical-vacuna','Registrar');await select('#flow-capture','clinica');await fill('#clinical-nombre','Vacuna aplicada');await select('#flow-product',id(101));await fill('#flow-stock-cantidad','1');assert.equal(await evaluate('!!document.querySelector("#clinical-lote")'),false,'FEFO lot is not requested manually');await submit();await until(()=>text('Vacuna aplicada'),'application saved');assert.equal(await evaluate('window.__finalSmoke.flow.stock'),9);
  await buttonIn('#clinical-vacuna','Editar');await until(()=>text('La aplicación y su consumo ya están registrados'),'immutable application editor');await submit();await until(()=>evaluate('!document.querySelector(".clinical-inline-editor")'),'physical evidence save without exposing patient override');assert.equal(await evaluate('window.__finalSmoke.flow.stock'),9,'editing evidence does not apply again');
  await buttonIn('#clinical-receta','Registrar receta');await until(()=>text('Entregar este medicamento desde la clínica'),'recipe editor');assert.equal(await text('Al seleccionarlo, recepción podrá verificar existencias, entregar y cobrar el medicamento.'),true);assert.equal(await evaluate('!!document.querySelector("#rx-instructions")'),false);
  await fill('#rx-0-nombre_medicamento','Medicamento externo');for(const key of ['dosis','frecuencia','duracion','via_administracion'])await fill('#rx-0-'+key,'Texto médico registrado');await select('#rx-0-grupo_prescripcion','III');await fill('#rx-0-indicaciones','Con alimento');await click('Guardar receta');await until(()=>evaluate('!document.querySelector("#rx-0-dosis")'),'recipe saved');
  await shot('consulta-valoracion-atencion-egreso',true);
  await click('Finalizar consulta');await click('Confirmar finalización');await until(()=>text('Consulta finalizada.'),'closed');
  await route('/expediente?paciente='+id(50));await until(()=>text('Completar estudio original'),'original study in history');const original=await evaluate('window.__finalSmoke.flow.records[0].row.id_estudio');
  await click('Completar estudio original');await select('#clinical-estado','finalizado');await fill('#clinical-resultado','Resultado recibido después del cierre');await submit();await until(()=>text('Resultado recibido después del cierre'),'completed study');assert.equal(await evaluate('window.__finalSmoke.flow.records.filter(r=>r.kind==="estudio").length'),1);assert.equal(await evaluate('window.__finalSmoke.flow.records[0].row.id_estudio'),original);
  await click('Antecedente de vacunación');await fill('#clinical-nombre','Vacuna de cartilla');assert.equal(await evaluate('!!document.querySelector("#flow-origin-origen")'),false,'antecedents hide technical origin');await submit();await until(()=>text('Vacuna de cartilla'),'antecedent saved');assert.equal(await evaluate('window.__finalSmoke.flow.stock'),9,'antecedent does not consume');assert.equal(await evaluate('window.__finalSmoke.flow.records.at(-1).row.id_consulta??null'),null);
  await click('Estudio externo disponible');await until(()=>evaluate('document.querySelector("#clinical-estado")?.options.length===1'),'external completed-only state');await fill('#clinical-nombre','Estudio externo disponible de prueba');await fill('#clinical-resultado','Resultado externo íntegro');await submit();await until(()=>text('Estudio externo disponible de prueba'),'external result in history');assert.equal(await evaluate('window.__finalSmoke.flow.records.filter(r=>r.kind==="estudio").length'),2,'one original requested study and one independent external result');
  await shot('expediente-con-antecedente-y-estudio',true);
  await login('recepcionista');await route('/ordenes-recepcion');await until(()=>text('Producto consumido'),'billing order');assert.equal(await text('Órdenes de cobro'),true);assert.equal(await text('No entregar'),false,'consumed product has no decline action on card');await click('Revisar entregas');await until(()=>text('Recetado para llevar'),'delivery dialog');await click('No entregar');await select('#decline-reason','otro');assert.equal(await evaluate("[...document.querySelectorAll('button')].find(b=>b.textContent==='Confirmar no entrega').disabled"),true);await fill('#decline-detail','Comprará fuera de la clínica');await click('Confirmar no entrega');await until(()=>text('No entregada'),'declined');assert.equal(await evaluate('window.__finalSmoke.flow.stock'),10,'decline has no physical movement');await evaluate("document.querySelector('dialog[open] .users-close').click()");
  await route('/pagos?orden='+id(80));await until(()=>text('Total a cobrar (MXN)'),'payment detail');assert.equal(await text('Lista para pago'),true,'detail agrees with resolved order');await select('#payment-method',id(200));await select('#cash-currency','USD');await fill('#cash-received','20');assert.equal(await evaluate("[...document.querySelectorAll('button')].find(b=>b.textContent==='Registrar pago').disabled"),true);await fill('#cash-received','30');await shot('pago-usd-cambio-mxn');await click('Registrar pago');await until(()=>text('Confirmar pago recibido'),'cash confirmation');await click('Confirmar pago recibido');await until(()=>text('Descargar recibo'),'paid snapshot');assert.equal(await evaluate('window.__finalSmoke.flow.payment.caja.cambio_mxn'),70);await click('Descargar recibo');await until(()=>evaluate('window.__finalSmoke.flow.requests.some(r=>r.path.endsWith("/recibo"))'),'receipt download');
  for(const [width,height] of [[1536,864],[390,844]]){await cdp('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false});await route('/pagos?orden='+id(80));assert.ok(await evaluate('document.documentElement.scrollWidth<=innerWidth+1'),'payment overflow');await shot('pago-registrado-'+width);}
  // Explicitly exercise the same backend DTO states in list and payment UI.
  for(const scenario of [{state:'pendiente',delivery:'pendiente',paid:false,label:'Pendiente'}, {state:'pendiente',delivery:'entregada',paid:false,label:'Lista para pago'}, {state:'pendiente',delivery:'no_entregada',paid:false,label:'Lista para pago'}, {state:'procesada',delivery:'no_entregada',paid:false,label:'Lista para pago'}, {state:'procesada',delivery:'entregada',paid:true,label:'Pagada'}, {state:'anulada',delivery:'no_entregada',paid:false,label:'Anulada'}]){
   await evaluate('window.__finalSmoke.flow.order.estado='+JSON.stringify(scenario.state)+';window.__finalSmoke.flow.delivery.estado_entrega='+JSON.stringify(scenario.delivery)+';'+(!scenario.paid?'window.__finalSmoke.flow.payment=null;': 'window.__finalSmoke.flow.payment={id_pago:"fixture",monto:570,metodo:"Tarjeta",fecha_pago:new Date().toISOString()};'));
   await route('/ordenes-recepcion');await until(()=>text(scenario.label),'order status '+scenario.label);assert.equal(await text(scenario.label),true);
   await route('/pagos?orden='+id(80));await until(()=>text(scenario.label),'payment status '+scenario.label);assert.equal(await text(scenario.label),true);
   if(scenario.state==='anulada'){assert.equal(await text('Sin cobro vigente'),true);assert.equal(await evaluate('!!document.querySelector("#payment-method")'),false,'annulled order cannot collect payment');await shot('orden-anulada-sin-cobro');}
  }
  await login('admin');await route('/configuracion');await until(()=>evaluate('!!document.querySelector("#settings-exchange")'),'cash exchange setting');await fill('#settings-exchange','18.2');assert.equal(await evaluate('document.querySelector("#settings-exchange").value'),'18.2');
  await login('recepcionista');await route('/expediente');assert.equal(await evaluate('!!document.querySelector("#history-patient")'),false,'reception never gets history');
  await login('superadmin');await route('/clinica');assert.equal(await text('Valoración'),false,'global superadmin is not a clinical role');
  assert.deepEqual(exceptions,[]);console.log('PASS clinical flow browser: physician, reception, administrator, Superadmin; requested/completed study, antecedent, actual use, recipe, decline, USD cash, paid snapshot, receipt, mobile.');console.log('Screenshots: '+temp);
})().catch(async error=>{if(diagnose)console.error(JSON.stringify(await diagnose()));console.error(error.stack||error);process.exitCode=1;}).finally(()=>{clearTimeout(deadline);ws?.close();for(const child of children)child.kill();});
