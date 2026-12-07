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
  // Presentation fixtures only: never contact production Auth/API/Storage.
  await cdp('Page.addScriptToEvaluateOnNewDocument',{source:'('+function(roles){
    const fetchBefore=window.fetch.bind(window),state=window.__finalSmoke,id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0')
    const today=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Tijuana',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date())
    state.settings.nombre='TECVETE'
    state.flowCount=5
    const appointment=state.appointments.find(c=>c.fecha_inicio.startsWith(today))
    const cases=n=>Array.from({length:n},(_,i)=>({id_consulta:id(700+i),id_mascota:id(50),paciente:i%2?'Marvin':'Solovino',propietario:'Jaziel',medico:'MVZ Norte',estado:'en_curso',fecha_inicio:today+'T18:00:00Z'}))
    state.products.push({...state.products[0],id_producto:id(101),nombre:'Medicamento de prueba',tipo_producto:'medicamento',sku:'MED-001',grupo_prescripcion:'no_clasificado'})
    state.users=[{id:id(23),nombre:'Administrador TECVETE',correo:'administrador@tecvete.example',rol:'admin',activo:true,especialidades:[],creado_en:null,ultimo_acceso:null},{id:id(21),nombre:'María Fernanda López',correo:'maria.fernanda@tecvete.example',rol:'medico',activo:true,especialidades:[],creado_en:'2026-11-01',ultimo_acceso:null}]
    const json=data=>new Response(JSON.stringify(data),{status:200,headers:{'Content-Type':'application/json'}})
    window.fetch=async(input,init={})=>{
      const url=new URL(typeof input==='string'?input:input.url,location.href)
      const perms=roles[state.role]||[]
      if(url.pathname==='/api/operacion/dashboard')return json({fecha:today,citas:[],metricas:[
        ...(perms.includes('citas.ver')?[{titulo:'Citas del día',valor:state.flowCount,ruta:'/citas'},{titulo:'Citas pendientes',valor:state.flowCount,ruta:'/citas'}]:[]),
        ...(perms.includes('consultas.ver')&&['admin','medico'].includes(state.role)?[{titulo:'Consultas en curso',valor:state.flowCount,ruta:'/clinica'}]:[]),
        ...(perms.includes('pacientes.ver')?[{titulo:'Pacientes registrados',valor:state.patients.length,ruta:'/pacientes'}]:[]),
        ...(perms.includes('pagos.ver')?[{titulo:'Pagos pendientes',valor:state.flowCount,ruta:'/pagos'}]:[]),
        ...(perms.includes('inventario.ver')?[{titulo:'Stock bajo',valor:0,ruta:'/inventario'},{titulo:'Lotes próximos a caducar',valor:2,ruta:'/inventario'}]:[]),
        ...(perms.includes('orden_recepcion.ver')?[{titulo:'Órdenes pendientes',valor:1,ruta:'/ordenes-recepcion'}]:[]),
        ...(perms.includes('compras.ver')?[{titulo:'Recepciones de los últimos 7 días',valor:0,ruta:'/compras'}]:[])]})
      if(url.pathname==='/api/citas')return json(Array.from({length:state.flowCount},(_,i)=>({...appointment,id_cita:id(800+i),paciente:i%2?'Marvin':'Solovino'})))
      // Simulate a capped clinical list: its total must still come from the aggregate.
      if(url.pathname==='/api/clinica/consultas'&&(init.method||'GET')==='GET')return json(cases(Math.min(state.flowCount,5)))
      if(url.pathname==='/api/operacion/pagos')return json({pagos:[],pendientes:Array.from({length:state.flowCount},(_,i)=>({id_orden:id(900+i),fecha:today+'T18:00:00Z',paciente:{nombre:i%2?'Marvin':'Luna'},propietario:{nombre:'Jaziel'}}))})
      if(/\/api\/usuarios\/[^/]+\/permisos$/.test(url.pathname)){
        const catalogo=roles.admin.map(clave=>({clave,modulo:clave.split('.')[0],accion:clave.split('.')[1],descripcion:clave==='orden_recepcion.procesar'?'Procesar órdenes de recepción':clave==='orden_recepcion.ver'?'Ver órdenes administrativas':clave==='dashboard.ver'?'Ver Dashboard':clave.replaceAll('_',' ').replaceAll('.',' · ')}))
        const porRol=Object.fromEntries(catalogo.map(p=>[p.clave,roles.medico.includes(p.clave)]))
        return json({catalogo,porRol,overrides:{},efectivos:porRol})
      }
      return fetchBefore(input,init)
    }
  }.toString()+')('+JSON.stringify(permissionFixture)+');'});

  await cdp('Page.addScriptToEvaluateOnNewDocument',{source:'('+require('./fixtures/reports-browser.cjs').toString()+')('+JSON.stringify(require('../../backend/services/report-catalog').catalog)+');'});
  const text=s=>evaluate('document.body.innerText.includes('+JSON.stringify(s)+')');
  const click=s=>evaluate(`(()=>{const scope=document.querySelector('dialog[open]')||document;const b=[...scope.querySelectorAll('button')].find(b=>b.textContent.includes(${JSON.stringify(s)})&&!b.disabled);if(!b)throw Error('Missing action '+${JSON.stringify(s)});b.click()})()`);
  const fill=(selector,value)=>evaluate(`(()=>{const e=document.querySelector(${JSON.stringify(selector)});Object.getOwnPropertyDescriptor(e instanceof HTMLTextAreaElement?HTMLTextAreaElement.prototype:HTMLInputElement.prototype,'value').set.call(e,${JSON.stringify(value)});e.dispatchEvent(new Event('input',{bubbles:true}))})()`);
  const route=async p=>{await evaluate('location.hash='+JSON.stringify(p));await wait(90);await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")&&!document.querySelector(".users-loading")&&!document.querySelector(".content").innerText.includes("Cargando módulo")'),'module '+p);};
  const shot=async(name,full=false)=>{await wait(240);const metrics=full?await cdp('Page.getLayoutMetrics'):null;const result=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:full,...(full?{clip:{x:0,y:0,width:metrics.cssContentSize.width,height:metrics.cssContentSize.height,scale:1}}:{})});fs.writeFileSync(path.join(temp,name+'.png'),Buffer.from(result.data,'base64'));};
  const login=async role=>{await cdp('Page.navigate',{url:base+'/?as='+role+'#'+(role==='superadmin'?'/superadmin/dashboard':'/dashboard')});await until(()=>text('Iniciar sesión'),'login');await fill('input[type=email]',role+'@example.test');await fill('input[type=password]','MockOnly123!');await click('Iniciar sesión');await until(()=>evaluate('!!document.querySelector(".content h3,.home-page")'),'workspace');await wait(180);};

  const baseline=fs.readFileSync(process.argv[2],'utf8')
  const formShot=async(name,width,phase)=>{
   const clip=await evaluate(`(()=>{const e=document.querySelector('dialog[open],.dueno-modal')||document.querySelector('#clinical-'+${JSON.stringify(name)});const r=e.getBoundingClientRect();return {x:r.left+scrollX,y:r.top+scrollY,width:r.width,height:r.height,scale:1}})()`)
   const result=await cdp('Page.captureScreenshot',{format:'png',captureBeyondViewport:true,clip})
   fs.writeFileSync(path.join(temp,`${name}-${width}-${phase}.png`),Buffer.from(result.data,'base64'))
  }
  const mode=async after=>evaluate(`(()=>{document.getElementById('density-before')?.remove();for(const s of document.querySelectorAll('style[data-vite-dev-id]'))if(s.dataset.viteDevId.endsWith('form-legibility.css'))s.sheet.disabled=${!after};if(!${after}){const s=document.createElement('style');s.id='density-before';s.textContent=${JSON.stringify(baseline)};document.head.append(s)}})()`)
  const clickIn=(selector,label)=>evaluate(`(()=>{const b=[...document.querySelector(${JSON.stringify(selector)}).querySelectorAll('button')].find(b=>b.textContent.includes(${JSON.stringify(label)})&&!b.disabled);if(!b)throw Error('Missing scoped action');b.click()})()`)
  const metrics=(name)=>evaluate(`(()=>{const scope=document.querySelector('dialog[open],.dueno-modal')||document.querySelector('#clinical-'+${JSON.stringify(name)})||document.querySelector('.content');return {width:innerWidth,scroll:document.documentElement.scrollWidth,height:scope.getBoundingClientRect().height,fields:[...scope.querySelectorAll('input:not([type=checkbox]):not([type=radio]):not([type=file]),select,textarea')].filter(e=>e.getClientRects().length&&getComputedStyle(e).visibility!=='hidden').map(e=>{const r=e.getBoundingClientRect(),s=getComputedStyle(e),label=scope.querySelector('label[for="'+e.id+'"]');return{id:e.id,tag:e.tagName,type:e.type,font:parseFloat(s.fontSize),labelFont:label?parseFloat(getComputedStyle(label).fontSize):null,height:r.height,left:r.left,right:r.right,required:e.required,min:e.min,max:e.max,step:e.step,maxLength:e.maxLength,disabled:e.disabled,value:e.value}}),dialog:[...document.querySelectorAll('dialog[open],.dueno-modal')].map(e=>{const r=e.getBoundingClientRect();return {height:r.height,left:r.left,right:r.right}})}})()`)
  const results=[]
  const inspect=async(name,width,shots=false)=>{
   await mode(false);await wait(400);const before=await metrics(name);if(shots)await formShot(name,width,'antes')
   await mode(true);await wait(400);const after=await metrics(name);if(shots)await formShot(name,width,'despues')
   assert.ok(after.scroll<=after.width+1,name+' page overflow')
   assert.equal(after.fields.length,before.fields.length)
   after.fields.forEach((f,i)=>{const old=before.fields[i];assert.ok(f.font>=old.font,name+' smaller font '+f.id+' '+f.tag+' '+old.font+' -> '+f.font);if(f.labelFont&&old.labelFont)assert.ok(f.labelFont>=old.labelFont,name+' smaller label '+f.id);assert.deepEqual([f.id,f.type,f.required,f.min,f.max,f.step,f.maxLength,f.disabled,f.value],[old.id,old.type,old.required,old.min,old.max,old.step,old.maxLength,old.disabled,old.value]);assert.ok(f.left>=-1&&f.right<=after.width+1,name+' field outside viewport '+f.id);if(f.tag!=='TEXTAREA')assert.ok(f.height>=41,name+' small target '+f.id)})
   for(const d of after.dialog)assert.ok(d.left>=-1&&d.right<=after.width+1&&d.height<=await evaluate('innerHeight')+1,name+' oversized modal')
   if(name==='evaluacion'&&width>=1280)assert.ok(after.height<before.height,name+' should be more compact')
   results.push({name,width,before:Math.round(before.height),after:Math.round(after.height),fields:after.fields.length,fonts:[...new Set(after.fields.map(f=>f.font))],labelFonts:[...new Set(after.fields.map(f=>f.labelFont).filter(Boolean))]})
  }
  const sections=['evaluacion','diagnostico','tratamiento','servicios','receta','vacuna','desparasitacion','estudio','indicaciones','cierre']
  await login('admin')
  for(const [width,height] of [[1920,1080],[1536,864],[1366,768],[1280,720],[1024,768],[820,1180],[768,1024],[390,844]]){
   await cdp('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false})
   const captures=[1536,390].includes(width)
   await route('/clinica?consulta=00000000-0000-4000-8000-000000000070');await until(()=>evaluate('!!document.querySelector("#clinical-motivo_consulta")'),'evaluation')
   await fill('#clinical-motivo_consulta','Revisión de seguimiento sin guardar');await fill('#clinical-temperatura','38.5');await fill('#clinical-peso','4.2')
   await evaluate('document.querySelector("#clinical-evaluacion").scrollIntoView()');await inspect('evaluacion',width,captures)
   for(const section of sections){assert.equal(await evaluate(`!!document.getElementById('clinical-${section}')`),true);await evaluate(`document.getElementById('clinical-${section}').scrollIntoView()`)}
   await evaluate('document.querySelector("#clinical-indicaciones").scrollIntoView()');await fill('textarea#clinical-indicaciones','Indicaciones legibles.\nSeguimiento y cuidados generales, sin guardar.');await inspect('indicaciones',width,captures)
   await clickIn('#clinical-tratamiento','Registrar');await evaluate('document.querySelector("#clinical-tratamiento").scrollIntoView()');await fill('#clinical-descripcion','Tratamiento de prueba visual sin guardar');await inspect('tratamiento',width,captures);await clickIn('#clinical-tratamiento','Cancelar')
   if(captures){
    for(const kind of ['diagnostico','vacuna','desparasitacion','estudio']){
     await clickIn('#clinical-'+kind,'Registrar');await inspect(kind,width);await clickIn('#clinical-'+kind,'Cancelar')
    }
    await clickIn('#clinical-receta','Registrar receta');await inspect('receta',width);await fill('#rx-0-nombre_medicamento','Medicamento sin guardar');await clickIn('#clinical-receta','Cancelar')
   }
   for(const [page,action,name,selector] of [['/propietarios','Nuevo propietario','propietario','input[name="nombre"]'],['/pacientes','Nuevo paciente','paciente','input[name="nombre"]'],['/inventario','Crear producto','producto','#stock-nombre']]){
    await route(page);await click(action);await until(()=>evaluate('!!document.querySelector("dialog[open],.dueno-modal")'),'open '+name)
    const field=await evaluate(`(()=>{const scope=document.querySelector('dialog[open],.dueno-modal');return [...scope.querySelectorAll('input[type=text],input:not([type])')].find(e=>!e.disabled&&!e.readOnly)?.id||null})()`)
    if(field)await fill('#'+field,'Prueba visual sin guardar')
    await inspect(name,width,captures);await click('Cancelar')
   }
  }
  assert.deepEqual(exceptions,[])
  fs.writeFileSync(path.join(temp,'metrics.json'),JSON.stringify(results,null,2))
  console.log('PASS form density: '+results.length+' checks, 8 sizes, 10 clinical sections, local field entry, unchanged constraints and values, no save. Auth/API mocked.')
  console.log('Desktop evaluation: '+JSON.stringify(results.find(r=>r.name==='evaluacion'&&r.width===1536)))
  console.log('Screenshots and metrics: '+temp)
})().catch(async error=>{if(diagnose)console.error(JSON.stringify(await diagnose()));console.error(error.stack||error);process.exitCode=1;}).finally(()=>{clearTimeout(deadline);ws?.close();for(const child of children)child.kill();});
