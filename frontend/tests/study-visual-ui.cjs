// Local browser smoke: fake Auth/API environment overrides, no Supabase traffic.
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const net = require('node:net');
async function freePort() { const listener=net.createServer(); await new Promise((resolve,reject)=>listener.once('error',reject).listen(0,'127.0.0.1',resolve)); const port=listener.address().port; await new Promise(resolve=>listener.close(resolve)); return port; }
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'vettrack-study-visual-browser-'));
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
  await cdp('Page.addScriptToEvaluateOnNewDocument',{source:'('+require('./fixtures/governance-browser.cjs').toString()+')('+JSON.stringify(permissionFixture)+');'});
  await cdp('Page.addScriptToEvaluateOnNewDocument',{source:'('+require('./fixtures/reports-browser.cjs').toString()+')('+JSON.stringify(require('../../backend/services/report-catalog').catalog)+');'});
  const text=s=>evaluate('document.body.innerText.includes('+JSON.stringify(s)+')');
  const click=s=>evaluate(`(()=>{const scope=[...document.querySelectorAll('dialog[open]')].at(-1)||document;const b=[...scope.querySelectorAll('button')].find(b=>b.textContent.includes(${JSON.stringify(s)})&&!b.disabled);if(!b)throw Error('Missing action '+${JSON.stringify(s)});b.click()})()`);
  const fill=(selector,value)=>evaluate(`(()=>{const e=document.querySelector(${JSON.stringify(selector)});Object.getOwnPropertyDescriptor(e.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:HTMLInputElement.prototype,'value').set.call(e,${JSON.stringify(value)});e.dispatchEvent(new Event('input',{bubbles:true}))})()`);
  const route=async p=>{await evaluate('location.hash='+JSON.stringify(p));await wait(90);await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")&&!document.querySelector(".users-loading")&&!document.querySelector(".content").innerText.includes("Cargando módulo")'),'module '+p);};
  const shot=async(name,full=false)=>{await wait(240);const metrics=full?await cdp('Page.getLayoutMetrics'):null;const result=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:full,...(full?{clip:{x:0,y:0,width:metrics.cssContentSize.width,height:metrics.cssContentSize.height,scale:1}}:{})});fs.writeFileSync(path.join(temp,name+'.png'),Buffer.from(result.data,'base64'));};
  const login=async role=>{await cdp('Page.navigate',{url:base+'/?as='+role+'#'+(role==='superadmin'?'/superadmin/dashboard':'/dashboard')});await until(()=>text('Iniciar sesión'),'login');await fill('input[type=email]',role+'@example.test');await fill('input[type=password]','MockOnly123!');await click('Iniciar sesión');await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")'),'workspace');await wait(180);};
  const select = (selector,value) => evaluate(`(async()=>{const el=document.querySelector(${JSON.stringify(selector)});if(!el)throw Error('Missing selector');if(el.getAttribute('role')==='combobox'){for(let i=0;i<30&&el.matches(':disabled');i++)await new Promise(r=>setTimeout(r,50));el.focus();el.click();await new Promise(r=>setTimeout(r,80));const option=[...el.closest('.searchable-select').querySelectorAll('[role=option]')].find(o=>o.getAttribute('data-option-value')===${JSON.stringify(value)});if(!option)throw Error('Missing option '+${JSON.stringify(value)});option.click()}else{el.value=${JSON.stringify(value)};el.dispatchEvent(new Event('change',{bubbles:true}))}})()`);

  // Dispatch actual pointer input, rather than invoking the handler through element.click().
  const pointer = async label => {
    const point = await evaluate(`(()=>{const b=[...document.querySelectorAll('button')].find(b=>b.textContent===${JSON.stringify(label)}&&!b.disabled);if(!b)throw Error('Missing button');b.scrollIntoView({block:'center'});const r=b.getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2}})()`);
    await cdp('Input.dispatchMouseEvent',{type:'mouseMoved',...point});
    await cdp('Input.dispatchMouseEvent',{type:'mousePressed',...point,button:'left',clickCount:1});
    await cdp('Input.dispatchMouseEvent',{type:'mouseReleased',...point,button:'left',clickCount:1});
    await wait(160);
  };
  const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
  await login('admin');
  const original={id_estudio:id(500),id_mascota:id(50),id_consulta:id(70),id_veterinaria:id(1),nombre:'Estudio solicitado original',tipo:'laboratorio',estado:'solicitado',origen:'esta_clinica',fecha_solicitud:'2026-11-01',indicacion:'Control original del paciente',observaciones:'Observaciones originales'};
  await evaluate(`(()=>{const f=window.__finalSmoke.flow;f.bundle.consulta.estado='finalizada';f.bundle.documentos=[{id_documento:${JSON.stringify(id(95))},revision:1,tipo:'nota_consulta',contenido:{estudio:'Solicitud emitida'}}];f.records=Array.from({length:8},(_,i)=>({kind:'vacuna',row:{id_vacuna:'antecedente-'+i,nombre:'Antecedente '+i,registro_tipo:'legacy',observaciones:'Registro previo conservado'}}));f.records.push({kind:'estudio',row:${JSON.stringify(original)}});f.bundle.estudios=[f.records.at(-1).row]})()`);
  const protectedBefore=await evaluate('JSON.stringify({order:window.__finalSmoke.flow.order,payment:window.__finalSmoke.flow.payment,stock:window.__finalSmoke.flow.stock,notes:window.__finalSmoke.flow.bundle.documentos})');
  await route('/expediente?paciente='+id(50));
  await until(()=>text('Completar estudio original'),'requested study');
  await pointer('Completar estudio original');
  await until(()=>evaluate('!!document.querySelector(".clinical-inline-editor form")'),'study editor mounted');
  const editorPosition=await evaluate('(()=>{const r=document.querySelector(".clinical-inline-editor").getBoundingClientRect();return {top:r.top,bottom:r.bottom,viewport:innerHeight,scrollY}})()');
  console.log('Editor position after real click: '+JSON.stringify(editorPosition));
  await shot('estudio-editor-clic-real');
  assert.ok(editorPosition.top>=0&&editorPosition.top<editorPosition.viewport-80,'The editor must be visible after the real click, even in a long expediente');
  assert.equal(await evaluate('document.querySelector(".clinical-inline-editor").contains(document.activeElement)'),true,'keyboard focus follows the editor');
  assert.equal(await evaluate('document.querySelector("#clinical-nombre").value'),original.nombre);
  assert.equal(await evaluate('document.querySelector("#clinical-tipo").value'),original.tipo);
  assert.equal(await evaluate('document.querySelector("#clinical-observaciones").value'),original.observaciones);
  assert.ok(await text(original.fecha_solicitud));assert.ok(await text(original.indicacion));
  await select('#clinical-estado','finalizado');await fill('#clinical-fecha','2026-12-06');await fill('#clinical-resultado','Resultado del estudio original');await fill('#clinical-observaciones','Observaciones originales; resultado agregado');
  await pointer('Guardar registro');await until(()=>evaluate('!document.querySelector(".clinical-inline-editor")'),'same study saved');
  const saved=await evaluate('window.__finalSmoke.flow.records.filter(r=>r.kind==="estudio").map(r=>r.row)');
  assert.equal(saved.length,1);for(const key of ['id_estudio','id_mascota','id_consulta','id_veterinaria','nombre','tipo','fecha_solicitud','indicacion','origen'])assert.equal(saved[0][key],original[key],key+' preserved');
  assert.equal(saved[0].estado,'finalizado');assert.equal(saved[0].fecha,'2026-12-06');assert.equal(saved[0].resultado,'Resultado del estudio original');assert.equal(saved[0].observaciones,'Observaciones originales; resultado agregado');
  const writes=await evaluate('window.__finalSmoke.flow.requests.filter(r=>r.method!=="GET")');assert.equal(writes.length,1);assert.equal(writes[0].body.id,original.id_estudio);assert.equal(writes[0].body.idempotencia,undefined);
  assert.equal(await evaluate('JSON.stringify({order:window.__finalSmoke.flow.order,payment:window.__finalSmoke.flow.payment,stock:window.__finalSmoke.flow.stock,notes:window.__finalSmoke.flow.bundle.documentos})'),protectedBefore,'issued note and billing/inventory untouched');
  await until(()=>evaluate('!!document.querySelector(".study-attachments input[type=file]")'),'private attachments after completing original');
  const pdf=path.join(temp,'Resultado original.pdf');fs.writeFileSync(pdf,'%PDF-1.4\nOriginal\n%%EOF');
  const root=await cdp('DOM.getDocument'),input=await cdp('DOM.querySelector',{nodeId:root.root.nodeId,selector:'.study-attachments input[type=file]'});
  await cdp('DOM.setFileInputFiles',{nodeId:input.nodeId,files:[pdf]});await until(()=>text('Archivo adjuntado.'),'private original attachment');
  assert.equal(await evaluate('window.__finalSmoke.flow.records.filter(r=>r.kind==="estudio").length'),1);
  assert.equal(await evaluate('Object.values(window.__finalSmoke.files).find(f=>f.categoria==="estudios_resultado")?.contexto_id'),original.id_estudio);
  await shot('estudio-original-finalizado',true);
  // Exercise the actual shared component, then measure its computed styles in the app.
  const ts=require('typescript'),React=require('react'),{renderToStaticMarkup}=require('react-dom/server'),compiled={exports:{}};
  const sourceBadge=ts.transpileModule(fs.readFileSync(path.join(frontend,'src/components/StatusBadge.tsx'),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,jsx:ts.JsxEmit.ReactJSX}}).outputText;
  new Function('require','module','exports',sourceBadge)(require,compiled,compiled.exports);
  const cases={pendiente:'warning',solicitado:'warning',stock_bajo:'warning',caducado:'danger',cancelada:'danger',pagada:'success',activo:'success',finalizado:'success',en_curso:'progress',confirmada:'progress',legacy:'neutral',desconocido:'neutral'};
  const markup=Object.entries(cases).map(([value,tone])=>{const html=renderToStaticMarkup(React.createElement(compiled.exports.StatusBadge,{value}));assert.ok(html.includes('status-badge '+tone));return html}).join('')+['success','warning','error','info'].map(t=>`<p class="users-notice ${t}">${t}</p>`).join('')+'<button class="users-secondary-button">Acción secundaria</button>';
  await evaluate(`(()=>{const host=document.createElement('section');host.id='shared-visual-probe';host.innerHTML=${JSON.stringify(markup)};document.querySelector('.content').append(host)})()`);
  const contrasts=await evaluate(`(()=>{const luminance=c=>{const a=c.match(/[0-9.]+/g).slice(0,3).map(v=>{v=Number(v)/255;return v<=.04045?v/12.92:((v+.055)/1.055)**2.4});return .2126*a[0]+.7152*a[1]+.0722*a[2]};return [...document.querySelectorAll('#shared-visual-probe>*')].map(e=>{const s=getComputedStyle(e),a=luminance(s.color),b=luminance(s.backgroundColor);return {text:e.textContent,color:s.color,background:s.backgroundColor,ratio:(Math.max(a,b)+.05)/(Math.min(a,b)+.05)}})})()`);
  for(const c of contrasts)assert.ok(c.ratio>=4.5,JSON.stringify(c));
  console.log('Shared text contrast minimum: '+Math.min(...contrasts.map(c=>c.ratio)).toFixed(2)+':1');
  await evaluate('document.querySelector("#shared-visual-probe").remove()');
  const pages=[['inicio','/dashboard'],['consultas','/clinica?consulta='+id(70)],['expediente','/expediente?paciente='+id(50)],['inventario','/inventario'],['ventas','/ventas'],['compras','/compras'],['ordenes','/ordenes-recepcion'],['pagos','/pagos'],['reportes','/reportes'],['usuarios','/configuracion/usuarios']];
  const tour=[];
  for(const [width,height] of [[1440,1000],[820,1180],[390,844]]){
    await cdp('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false});
    for(const [name,url] of pages){
      await route(url);await wait(160);await evaluate('window.scrollTo(0,0)');
      assert.equal(await evaluate('document.documentElement.scrollWidth<=innerWidth+1'),true,name+' overflow at '+width);
      assert.equal(await evaluate('!!document.querySelector(".access-denied")'),false);
      await shot(name+'-'+width,true);tour.push({name,width});
    }
  }
  // The same entry also opens in a narrow viewport, with keyboard focus retained.
  await evaluate('Object.assign(window.__finalSmoke.flow.records.at(-1).row,'+JSON.stringify(original)+')');
  await route('/expediente?paciente='+id(50));await until(()=>text('Completar estudio original'),'mobile requested study');await pointer('Completar estudio original');
  const mobilePosition=await evaluate('(()=>{const r=document.querySelector(".clinical-inline-editor").getBoundingClientRect();return {top:r.top,bottom:r.bottom,scrollY,height:innerHeight,menuBottom:document.querySelector(".mobile-menu").getBoundingClientRect().bottom}})()');console.log('Mobile editor position: '+JSON.stringify(mobilePosition));await shot('mobile-editor-position');assert.ok(mobilePosition.top>mobilePosition.menuBottom&&mobilePosition.top<mobilePosition.height-80,'editor heading clears the fixed mobile menu');
  assert.equal(await evaluate('document.querySelector(".clinical-inline-editor").contains(document.activeElement)'),true);
  await cdp('Input.dispatchKeyEvent',{type:'keyDown',key:'Tab',code:'Tab',windowsVirtualKeyCode:9});await cdp('Input.dispatchKeyEvent',{type:'keyUp',key:'Tab',code:'Tab',windowsVirtualKeyCode:9});
  assert.equal(await evaluate('document.querySelector(".clinical-inline-editor").contains(document.activeElement)'),true);
  await shot('estudio-editor-movil');await pointer('Cancelar');
  fs.writeFileSync(path.join(temp,'visual-checks.json'),JSON.stringify({tour,contrasts},null,2));
  assert.deepEqual(exceptions,[]);assert.deepEqual(await evaluate('window.__finalSmoke.unknown'),[]);
  console.log('PASS original study: real pointer, visible focused editor, original data, same ID finalized, no extra study/charge/note change, private attachment.');
  console.log('PASS shared visuals: 12 badge states, 4 notices, secondary action; contrast >= 4.5; 10 screens at 1440/820/390, no overflow; mobile editor and keyboard.');
  console.log('Screenshots: '+temp);
})().catch(async error=>{if(diagnose)console.error(JSON.stringify(await diagnose()));console.error(error.stack||error);process.exitCode=1;}).finally(()=>{clearTimeout(deadline);ws?.close();for(const child of children)child.kill();});
