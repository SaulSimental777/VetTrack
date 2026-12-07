// Local browser smoke: fake Auth/API environment overrides, no Supabase traffic.
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const net = require('node:net');
async function freePort() { const listener=net.createServer(); await new Promise((resolve,reject)=>listener.once('error',reject).listen(0,'127.0.0.1',resolve)); const port=listener.address().port; await new Promise(resolve=>listener.close(resolve)); return port; }
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'vettrack-phase9-browser-'));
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

  // Automated rendering of an actual read-only Supabase snapshot. Auth is isolated.
  const real=JSON.parse(fs.readFileSync(process.argv[2],'utf8'))
  await cdp('Page.addScriptToEvaluateOnNewDocument',{source:'('+function(data){
   const previous=window.fetch.bind(window),state=window.__finalSmoke
   state.settings.nombre=data.clinic
   state.reportRequests=[]
   const json=(data,status=200)=>new Response(JSON.stringify(data),{status,headers:{'Content-Type':'application/json'}})
   window.fetch=async(input,init={})=>{
    const u=new URL(typeof input==='string'?input:input.url,location.href)
    if(u.pathname.startsWith('/api/reportes/'))state.reportRequests.push({path:u.pathname,query:Object.fromEntries(u.searchParams)})
    if(u.pathname==='/api/reportes/catalogo')return json(data.catalog)
    if(u.pathname==='/api/reportes/evolucion')return json(data.charts[u.searchParams.get('indicador')])
    if(u.pathname.startsWith('/api/reportes/')){
     const id=u.pathname.split('/')[3]
     if(u.pathname.endsWith('/excel'))return state.failExport?json({error:'No fue posible generar el archivo. Intenta nuevamente.'},500):new Response(new Uint8Array([80,75]),{status:200})
     const report=data.reports[id],page=Number(u.searchParams.get('pagina')||0)
     const filters=Object.fromEntries(u.searchParams);delete filters.pagina
     return json({...report,filters,filas:report.filas.slice(page*25,page*25+25)})
    }
    return previous(input,init)
   }
  }.toString()+')('+JSON.stringify(real)+');'});
  const text=s=>evaluate('document.body.innerText.includes('+JSON.stringify(s)+')');
  const click=s=>evaluate(`(()=>{const scope=document.querySelector('dialog[open]')||document;const b=[...scope.querySelectorAll('button')].find(b=>b.textContent.includes(${JSON.stringify(s)})&&!b.disabled);if(!b)throw Error('Missing action '+${JSON.stringify(s)});b.click()})()`);
  const fill=(selector,value)=>evaluate(`(()=>{const e=document.querySelector(${JSON.stringify(selector)});Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(e,${JSON.stringify(value)});e.dispatchEvent(new Event('input',{bubbles:true}))})()`);
  const route=async p=>{await evaluate('location.hash='+JSON.stringify(p));await wait(90);await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")&&!document.querySelector(".users-loading")&&!document.querySelector(".content").innerText.includes("Cargando módulo")'),'module '+p);};
  const shot=async(name,full=false)=>{await wait(240);const metrics=full?await cdp('Page.getLayoutMetrics'):null;const result=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:full,...(full?{clip:{x:0,y:0,width:metrics.cssContentSize.width,height:metrics.cssContentSize.height,scale:1}}:{})});fs.writeFileSync(path.join(temp,name+'.png'),Buffer.from(result.data,'base64'));};
  const login=async role=>{await cdp('Page.navigate',{url:base+'/?as='+role+'#'+(role==='superadmin'?'/superadmin/dashboard':'/dashboard')});await until(()=>text('Iniciar sesión'),'login');await fill('input[type=email]',role+'@example.test');await fill('input[type=password]','MockOnly123!');await click('Iniciar sesión');await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")'),'workspace');await wait(180);};

  const selectReport=id=>require('./fixtures/select-report.cjs')(evaluate,until,require('../../backend/services/report-catalog').catalog,id)
  const choose=(selector,value)=>evaluate(`(()=>{const e=document.querySelector(${JSON.stringify(selector)});e.value=${JSON.stringify(value)};e.dispatchEvent(new Event('change',{bubbles:true}))})()`)
  const ready=()=>until(()=>evaluate('!!document.querySelector(".report-preview table,.report-preview .users-empty")&&!document.querySelector(".users-loading")'),'report ready')
  await login('admin');await route('/reportes');await ready()
  assert.equal(await evaluate('document.querySelectorAll("#report-indicator").length'),1)
  assert.equal(await evaluate('!!document.querySelector("#report-type,.report-indicator-bar")'),false)
  assert.equal(await evaluate('document.querySelectorAll(".report-controls select").length'),3)
  const reportRequests=()=>evaluate('window.__finalSmoke.reportRequests')
  const chartCount=async()=>(await reportRequests()).filter(r=>r.path.endsWith('/evolucion')).length
  const previewCount=async()=>(await reportRequests()).filter(r=>r.path==='/api/reportes/consultas').length
  let chartBefore=await chartCount(),previewBefore=await previewCount()
  await choose('#report-indicator','citas');await ready()
  assert.ok(await chartCount()>chartBefore);assert.equal(await previewCount(),previewBefore)
  assert.equal((await reportRequests()).filter(r=>r.path.endsWith('/evolucion')).at(-1).query.indicador,'citas')
  chartBefore=await chartCount();await choose('#report-period','semana');await ready();assert.ok(await chartCount()>chartBefore)
  chartBefore=await chartCount();await choose('#report-comparison','anterior');await ready();assert.ok(await chartCount()>chartBefore)
  assert.equal(await evaluate('!!document.querySelector("#report-start")'),false)
  await choose('#report-period','personalizado');await fill('#report-start','2026-11-01');await fill('#report-end','2026-11-30');await choose('#report-comparison','mes');await ready()
  assert.equal(await evaluate('!!document.querySelector("#report-start")'),true)
  const graphRequest=(await reportRequests()).filter(r=>r.path.endsWith('/evolucion')).at(-1)
  assert.equal(graphRequest.query.desde,'2026-11-01');assert.equal(graphRequest.query.hasta,'2026-11-30')
  await choose('#report-indicator','consultas');await ready()
  chartBefore=await chartCount();previewBefore=await previewCount();await click('Consultar');await ready()
  assert.equal(await chartCount(),chartBefore+1);assert.equal(await previewCount(),previewBefore)
  chartBefore=await chartCount();await choose('#preview-period','personalizado');await fill('#preview-start','2026-11-10');await fill('#preview-end','2026-11-20');await ready()
  assert.equal(await chartCount(),chartBefore)
  const previewRequest=(await reportRequests()).filter(r=>r.path==='/api/reportes/consultas').at(-1)
  assert.equal(previewRequest.query.desde,'2026-11-10');assert.equal(previewRequest.query.hasta,'2026-11-20')
  await click('Exportar Excel');await until(async()=>(await reportRequests()).some(r=>r.path==='/api/reportes/consultas/excel'),'preview export')
  const exportRequest=(await reportRequests()).find(r=>r.path==='/api/reportes/consultas/excel')
  assert.equal(exportRequest.query.desde,'2026-11-10');assert.equal(exportRequest.query.hasta,'2026-11-20')
  await fill('#preview-start','2026-11-01');await fill('#preview-end','2026-11-30');await ready()
  assert.equal(await text('Evolución de la veterinaria'),true)
  assert.equal(await evaluate('document.querySelectorAll(".report-evolution circle").length'),30)
  await shot('reportes-consultas-desktop',true)
  await choose('#report-indicator','pagos');await ready();await shot('reportes-ingresos',true)
  for(const id of ['stock_bajo','caducidades','pacientes','servicios_solicitados']){
   chartBefore=await chartCount()
   await selectReport(id);await ready();await evaluate('document.querySelector(".report-preview").scrollIntoView()');await shot('reportes-'+id,true)
   assert.equal(await chartCount(),chartBefore);assert.equal(await evaluate('document.querySelector("#report-indicator").value'),'pagos')
  }
  for(const [width,height] of [[1920,1080],[1536,864],[1366,768],[1280,720],[1024,768],[820,1180],[768,1024],[390,844]]){
   await cdp('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false});await evaluate('scrollTo(0,0)');await ready()
   const geometry=await evaluate('({width:innerWidth,scroll:document.documentElement.scrollWidth})');assert.ok(geometry.scroll<=geometry.width+1,JSON.stringify(geometry))
   await shot('reportes-'+width,true)
  }
  await cdp('Emulation.setDeviceMetricsOverride',{width:1536,height:864,deviceScaleFactor:1,mobile:false})
  for(const page of ['/propietarios','/pacientes','/citas']){await route(page);assert.equal(await text('Exportar Excel'),true);await shot(page.slice(1)+'-exportar')}
  await route('/propietarios')
  const buttons=()=>evaluate('JSON.stringify([...document.querySelectorAll(".users-header button,.export-actions button")].map(b=>{const r=b.getBoundingClientRect();return {text:b.textContent,x:r.x,y:r.y,width:r.width,height:r.height}}))')
  const before=await buttons();await evaluate('window.__finalSmoke.failExport=true');await click('Exportar Excel');await until(()=>evaluate('!!document.querySelector(".export-feedback")'),'independent error')
  assert.equal(await buttons(),before,'export errors must preserve button geometry');await shot('exportar-error-sin-deformacion')
  assert.deepEqual(exceptions,[])
  console.log('PASS independent chart/report controls and periods, automatic updates, manual graph-only refresh, catalog selection, Excel filters, single indicator selector, 8 viewport sizes. Isolated browser transport; no Supabase requests.')
  console.log('Screenshots: '+temp)
})().catch(async error=>{if(diagnose)console.error(JSON.stringify(await diagnose()));console.error(error.stack||error);process.exitCode=1;}).finally(()=>{clearTimeout(deadline);ws?.close();for(const child of children)child.kill();});
