// Disposable PostgreSQL 17 only: no .env, Docker, Auth API or remote project.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const net = require('node:net');
const { spawn, spawnSync } = require('node:child_process');

const root = path.resolve(__dirname, '../..');
const bin = process.env.PG_BIN || 'C:/Program Files/PostgreSQL/17/bin';
const executable = name => path.join(bin, name + (process.platform === 'win32' ? '.exe' : ''));
const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'vettrack-platform-'));
const data = path.join(temporary, 'data');
const phase2 = path.join(root, 'supabase/migrations/20261107005545_users_roles_permissions.sql');
const phase4 = path.join(root, 'supabase/migrations/20261107044154_clinical_consultations_records.sql');
const phase3 = path.join(root, 'supabase/migrations/20261107025139_clinic_operations_appointments.sql');
let server;
let port;
let log;

function command(name, args, expectedFailure = false) {
  const result = spawnSync(executable(name), args, { encoding: 'utf8', windowsHide: true });
  if (result.error || (expectedFailure ? result.status === 0 : result.status !== 0)) {
    throw new Error(`${name} failed: ${result.error?.message || result.stderr || result.stdout}`);
  }
  return result;
}
function sql(database, args, expectedFailure = false) {
  return command('psql', ['-X', '--no-password', '-h', '127.0.0.1', '-p', String(port), '-U', 'postgres',
    '-d', database, '-v', 'ON_ERROR_STOP=1', ...args], expectedFailure);
}
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
function commerceEvidence(result) {
 const evidence=fs.mkdtempSync(path.join(os.tmpdir(),'vettrack-commerce-evidence-'));
 for(const [tag,file] of [['COMMERCE_DOCUMENT','sql-note.json'],['COMMERCE_RECEIPT','sql-receipt.json']]) {
  const match=result.stdout.match(new RegExp(tag+':(\\{[^\\r\\n]+\\})'));if(!match)throw Error('Missing '+tag);
  fs.writeFileSync(path.join(evidence,file),match[1]);
 }
 console.log('Commerce SQL evidence: '+evidence);
}
async function freePort() {
  const listener = net.createServer();
  await new Promise((resolve, reject) => listener.once('error', reject).listen(0, '127.0.0.1', resolve));
  const selected = listener.address().port;
  await new Promise(resolve => listener.close(resolve));
  return selected;
}
async function waitForDatabase() {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    const result = spawnSync(executable('pg_isready'), ['-h', '127.0.0.1', '-p', String(port), '-U', 'postgres'], { windowsHide: true });
    if (result.status === 0) return;
    if (server.exitCode !== null) throw new Error(fs.readFileSync(path.join(temporary, 'postgres.log'), 'utf8'));
    await delay(100);
  }
  throw new Error('Temporary PostgreSQL did not become ready');
}

async function main() {
 try {
  port=await freePort();
  command('initdb',['-D',data,'-A','trust','-U','postgres','--no-locale','--encoding=UTF8']);
  log=fs.openSync(path.join(temporary,'postgres.log'),'a');
  server=spawn(executable('postgres'),['-D',data,'-h','127.0.0.1','-p',String(port),'-c','max_connections=12','-c','shared_buffers=16MB'],{windowsHide:true,stdio:['ignore',log,log]});
  await waitForDatabase();
  const database='vettrack_phase2_clinic_phase4';
  sql('postgres',['-c','CREATE DATABASE '+database]);
  for(const file of ['fixtures/users_roles_base.sql',phase2,'fixtures/clinic_operations_base.sql',phase3,
   path.join(root,'supabase/migrations/20261107043338_appointment_flow_corrections.sql'),'fixtures/clinical_base.sql',phase4,'fixtures/inventory_legacy.sql',path.join(root,'supabase/migrations/20261107052705_inventory_suppliers_purchases.sql'),path.join(root,'supabase/migrations/20261107061648_inventory_lots_expiry_receipts.sql'),'fixtures/final_operations_base.sql',path.join(root,'supabase/migrations/20261107182416_final_operations_payments_reports.sql'),'fixtures/platform_storage_base.sql',path.join(root,'supabase/migrations/20261108191709_platform_support_branding_files.sql'),path.join(root,'supabase/migrations/20261108203459_platform_audit_policy_initplan.sql'),path.join(root,'supabase/migrations/20261108203854_platform_audit_auth_uid_initplan.sql')]) {
   const target=path.isAbsolute(file)?file:path.join(__dirname,file);
   sql(database,['-f',target]);
  }


  const rollbackSuite = suite => { const result=sql(database,['-f',path.join(__dirname,suite)]);if(!result.stdout.includes('ROLLBACK'))throw Error('Suite must rollback: '+suite);console.log('PASS '+suite);return result; };
  const governanceConcurrency=async()=>{
   const file=path.join(temporary,'governance-concurrency.sql');
   const prefix=fs.readFileSync(path.join(__dirname,'user_governance_inventory_lifecycle.sql'),'utf8').replaceAll('\r\n','\n').split('-- Both administrators can sell')[0].replace('\\ir fixtures/clinical_flow_setup.sql',()=>fs.readFileSync(path.join(__dirname,'fixtures/clinical_flow_setup.sql'),'utf8'));
   fs.writeFileSync(file,prefix+`SELECT pg_temp.jwt('secondary_admin');SET LOCAL ROLE authenticated;
    DO $$ DECLARE data jsonb;p uuid;BEGIN data:=public.vettrack_inventario('producto_guardar','{"nombre":"Race lifecycle","tipo_producto":"venta_libre","unidad":"pieza","precio_venta":10,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.race_product',p::text,true);PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','ajuste','cantidad',20,'motivo','Local race initial stock','idempotencia',gen_random_uuid()));END $$;
    RESET ROLE;SELECT 'GOV_RACE:'||json_build_object('admin',pg_temp.id('admin'),'principal',pg_temp.id('secondary_admin'),'tenant',pg_temp.id('tenant'),'product',pg_temp.id('race_product'),'method',pg_temp.id('payment_method'))::text;COMMIT;`);
   const f=JSON.parse(sql(database,['-f',file]).stdout.match(/GOV_RACE:(\{[^\r\n]+\})/)[1]);
   const run=(actor,query)=>new Promise((resolve,reject)=>{
    const statement="BEGIN;SET LOCAL lock_timeout='5s';SET LOCAL ROLE authenticated;SELECT set_config('request.jwt.claims','"+JSON.stringify({sub:actor,role:'authenticated'})+"',true);"+query+";SELECT pg_sleep(0.1);COMMIT;";
    const child=spawn(executable('psql'),['-X','--no-password','-h','127.0.0.1','-p',String(port),'-U','postgres','-d',database,'-v','ON_ERROR_STOP=1','-c',statement],{windowsHide:true,stdio:['ignore','pipe','pipe']});let err='';child.stderr.on('data',c=>err+=c);child.once('error',reject);child.once('close',code=>resolve({code,err}));
   });
   const call=(op,data)=>"SELECT public.vettrack_inventario('"+op+"','"+JSON.stringify(data)+"')";
   const key=require('node:crypto').randomUUID(),retirement={id:f.product,motivo:'Concurrent retirement',idempotencia:key};
   const retries=await Promise.all([run(f.admin,call('producto_retirar',retirement)),run(f.principal,call('producto_retirar',retirement))]);
   if(retries.some(r=>r.code!==0))throw Error('Concurrent retirement retry failed '+JSON.stringify(retries));
   sql(database,['-c',"DO $$ BEGIN IF (SELECT count(*) FROM public.auditoria_plataforma WHERE detalle->>'idempotencia'='"+key+"')<>1 OR (SELECT stock_actual FROM public.producto WHERE id_producto='"+f.product+"')<>20 THEN RAISE EXCEPTION 'Retirement duplicated or changed stock';END IF;END $$;"]);
   if((await run(f.principal,call('producto_reactivar',{id:f.product,motivo:'Race reactivation',idempotencia:require('node:crypto').randomUUID()}))).code!==0)throw Error('Race reactivation failed');
   const sale="SELECT public.vettrack_comercio('confirmar','"+JSON.stringify({idempotencia:require('node:crypto').randomUUID(),id_metodopago:f.method,moneda_recibida:'MXN',monto_recibido:10,detalles:[{id_producto:f.product,cantidad:1}]})+"')";
   const race=await Promise.all([run(f.admin,sale),run(f.principal,call('producto_retirar',{...retirement,idempotencia:require('node:crypto').randomUUID()}))]);
   if(race[1].code!==0||(race[0].code!==0&&!race[0].err.includes('Producto no encontrado')))throw Error('Sale/retirement race failed '+JSON.stringify(race));
   sql(database,['-c',"DO $$ BEGIN IF (SELECT activo FROM public.producto WHERE id_producto='"+f.product+"') OR (SELECT stock_actual FROM public.producto WHERE id_producto='"+f.product+"')<>20-(SELECT count(*) FROM public.pago WHERE id_veterinaria='"+f.tenant+"') THEN RAISE EXCEPTION 'Sale/retirement race changed stock incorrectly';END IF;END $$;"]);
   const deny=actor=>"SELECT public.vettrack_permisos_usuario('"+actor+"','{\"usuarios.permisos\":false}')";
   const admins=await Promise.all([run(f.admin,deny(f.admin)),run(f.principal,deny(f.principal))]);
   if(admins.filter(r=>r.code===0).length!==1||!admins.some(r=>r.err.includes('conservar al menos un administrador')))throw Error('Last-functional-admin race failed '+JSON.stringify(admins));
   sql(database,['-c',"DO $$ BEGIN IF (SELECT count(*) FROM public.perfilusuario p WHERE p.id_veterinaria='"+f.tenant+"' AND private.admin_capable(p.id,p.id_veterinaria))<>1 THEN RAISE EXCEPTION 'Lost last functional administrator';END IF;END $$;"]);
   console.log('PASS concurrent retirement retries, retirement vs sale, two admin self-critical denies: single audit, consistent stock/payment, one functional administrator, no deadlock');
  };
  const finalRoundConcurrency=async()=>{
   const file=path.join(temporary,'final-weight-concurrency.sql'),source=fs.readFileSync(path.join(__dirname,'final_round.sql'),'utf8').replace('\\ir fixtures/clinical_flow_setup.sql',()=>fs.readFileSync(path.join(__dirname,'fixtures/clinical_flow_setup.sql'),'utf8')).replace(/ROLLBACK;\s*$/,'');
   fs.writeFileSync(file,source+"SELECT 'WEIGHT_RACE:'||json_build_object('actor',pg_temp.id('admin'),'patient',pg_temp.id('patient'),'old',pg_temp.id('final_consult2'),'new',pg_temp.id('final_consult3'))::text;COMMIT;");
   const f=JSON.parse(sql(database,['-f',file]).stdout.match(/WEIGHT_RACE:(\{[^\r\n]+\})/)[1]);
   const update=(id,weight)=>new Promise((resolve,reject)=>{
    const q="BEGIN;SET LOCAL lock_timeout='5s';SET LOCAL ROLE authenticated;SELECT set_config('request.jwt.claims','"+JSON.stringify({sub:f.actor,role:'authenticated'})+"',true);SELECT public.vettrack_guardar_consulta('"+id+"','{\"peso\":"+weight+"}');SELECT pg_sleep(0.1);COMMIT;";
    const child=spawn(executable('psql'),['-X','--no-password','-h','127.0.0.1','-p',String(port),'-U','postgres','-d',database,'-v','ON_ERROR_STOP=1','-c',q],{windowsHide:true,stdio:['ignore','pipe','pipe']});let err='';child.stderr.on('data',c=>err+=c);child.once('error',reject);child.once('close',code=>resolve({code,err}));
   });
   const race=await Promise.all([update(f.old,88),update(f.new,21)]);if(race.some(r=>r.code!==0))throw Error('Weight concurrency failed '+JSON.stringify(race));
   sql(database,['-c',"DO $$ BEGIN IF (SELECT peso_actual FROM public.mascota WHERE id_mascota='"+f.patient+"')<>21 OR (SELECT peso FROM public.consulta WHERE id_consulta='"+f.old+"')<>88 OR (SELECT (contenido#>>'{consulta,peso}')::numeric FROM public.documento_clinico WHERE id_consulta='"+f.new+"' AND revision=1 AND tipo='nota_consulta')<>19 THEN RAISE EXCEPTION 'Concurrent weight updates lost temporal order or modified a snapshot';END IF;END $$;"]);
   console.log('PASS concurrent old/new consultation weight saves: latest visit wins, both historical weights and frozen snapshot preserved');
  };
  if(process.argv.includes('--final-round-quick')) {
   for(const file of ['20261130090925_reports_exports_clinical_documents.sql','20261201090000_single_consultation_note.sql','20261204032726_clinical_flow_prevention_billing.sql','20261206050125_clinical_experience_point_of_sale.sql','20261206192208_inventory_sales_reporting_corrections.sql','20261206230357_user_governance_inventory_lifecycle.sql','20261207043010_final_clinical_reports_study_attachments.sql'])sql(database,['-f',path.join(root,'supabase/migrations',file)]);
   rollbackSuite('final_round.sql');await finalRoundConcurrency();return;
  }
  if(process.argv.includes('--governance-quick')) {
   for(const file of ['20261130090925_reports_exports_clinical_documents.sql','20261201090000_single_consultation_note.sql','20261204032726_clinical_flow_prevention_billing.sql','20261206050125_clinical_experience_point_of_sale.sql','20261206192208_inventory_sales_reporting_corrections.sql','20261206230357_user_governance_inventory_lifecycle.sql'])sql(database,['-f',path.join(root,'supabase/migrations',file)]);
   rollbackSuite('user_governance_inventory_lifecycle.sql');await governanceConcurrency();return;
  }
  if(process.argv.includes('--stock-quick')) {
   for(const file of ['20261130090925_reports_exports_clinical_documents.sql','20261201090000_single_consultation_note.sql','20261204032726_clinical_flow_prevention_billing.sql','20261206050125_clinical_experience_point_of_sale.sql','20261206192208_inventory_sales_reporting_corrections.sql'])sql(database,['-f',path.join(root,'supabase/migrations',file)]);
   rollbackSuite('stock_sales_reporting.sql');return;
  }
  if(process.argv.includes('--commerce-quick')) {
   for(const file of ['20261130090925_reports_exports_clinical_documents.sql','20261201090000_single_consultation_note.sql','20261204032726_clinical_flow_prevention_billing.sql','20261206050125_clinical_experience_point_of_sale.sql'])sql(database,['-f',path.join(root,'supabase/migrations',file)]);
   commerceEvidence(rollbackSuite('clinical_commerce.sql'));
   return;
  }
  for(const suite of ['clinical.sql','final_operations.sql','platform_support_branding.sql'])rollbackSuite(suite);
  for(const name of ['20261130090925_reports_exports_clinical_documents.sql','20261201090000_single_consultation_note.sql'])sql(database,['-f',path.join(root,'supabase/migrations',name)]);
  for(const suite of ['phase9_reports.sql','single_consultation_note.sql'])rollbackSuite(suite);
  // Persist only synthetic old-version notes in this disposable database to
  // compare their exact bytes before and after the incremental migration.
  const historical=path.join(temporary,'old-notes.sql');fs.writeFileSync(historical,fs.readFileSync(path.join(__dirname,'single_consultation_note.sql'),'utf8').replace(/ROLLBACK;\s*$/,'COMMIT;'));
  sql(database,['-f',historical]);

  const v4File=path.join(temporary,'v4-controlled-fixture.sql');
  const v4Prefix=fs.readFileSync(path.join(__dirname,'inventory.sql'),'utf8').replaceAll('\r\n','\n').split("SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;")[0];
  fs.writeFileSync(v4File,v4Prefix+"RESET ROLE;SELECT 'V4_FIXTURE:'||json_build_object('actor',pg_temp.id('rec'),'order',pg_temp.id('order'),'detail',pg_temp.id('detail'),'product',pg_temp.id('product'))::text;COMMIT;");
  const v4=JSON.parse(sql(database,['-f',v4File]).stdout.match(/V4_FIXTURE:(\{[^\r\n]+\})/)[1]);
  const fingerprint=()=>sql(database,['-At','-c',"SELECT md5(coalesce(string_agg(id_documento::text||contenido::text,',' ORDER BY id_documento),'')) FROM public.documento_clinico"]).stdout.trim();
  // Capture real pre-migration legacy records in this disposable cluster.
  const legacyFile=path.join(temporary,'legacy-before-flow.sql');
  const legacyPrefix=fs.readFileSync(path.join(__dirname,'fixtures/clinical_flow_setup.sql'),'utf8');
  fs.writeFileSync(legacyFile,legacyPrefix+`SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
  DO $$ DECLARE data jsonb;cid uuid;BEGIN
   data:=public.vettrack_iniciar_consulta(pg_temp.id('payment_appointment'));cid:=(data#>>'{consulta,id_consulta}')::uuid;
   PERFORM set_config('vettrack.clinic.pre_consultation',cid::text,true);
   PERFORM public.vettrack_guardar_registro_clinico(cid,'vacuna','{"nombre":"Before migration vaccine","fecha_aplicacion":"2020-01-01"}');
   PERFORM public.vettrack_guardar_registro_clinico(cid,'desparasitacion','{"producto":"Before migration deworming","dosis":"1 ml","fecha":"2020-01-01"}');
   PERFORM public.vettrack_guardar_registro_clinico(cid,'estudio','{"tipo":"laboratorio","nombre":"Before migration study","fecha":"2020-01-01","resultado":"Original"}');
  END $$;RESET ROLE;
  SELECT 'LEGACY_FIXTURE:'||json_build_object('actor',pg_temp.id('admin'),'patient',pg_temp.id('patient'),'consultation',pg_temp.id('pre_consultation'),
   'vaccine',(SELECT to_jsonb(v) FROM public.vacunacion v WHERE id_consulta=pg_temp.id('pre_consultation')),
   'deworming',(SELECT to_jsonb(d) FROM public.desparasitacion d WHERE id_consulta=pg_temp.id('pre_consultation')),
   'study',(SELECT to_jsonb(e) FROM public.estudio_clinico e WHERE id_consulta=pg_temp.id('pre_consultation')))::text;COMMIT;`);
  const legacy=JSON.parse(sql(database,['-f',legacyFile]).stdout.match(/LEGACY_FIXTURE:(\{[^\r\n]+\})/)[1]);
  const before=fingerprint();sql(database,['-f',path.join(root,'supabase/migrations/20261204032726_clinical_flow_prevention_billing.sql')]);if(before!==fingerprint())throw Error('Historical snapshots changed');console.log('PASS byte-preserved historical v4 snapshots');

  // Old values remain byte-equivalent JSON subsets, with no invented provenance.
  for(const [key,table,marker] of [['vaccine','vacunacion','registro_tipo'],['deworming','desparasitacion','registro_tipo'],['study','estudio_clinico','estado']]) {
   const row=JSON.parse(sql(database,['-At','-c',"SELECT to_jsonb(t) FROM public."+table+" t WHERE id_consulta='"+legacy.consultation+"'"]).stdout.trim());
   for(const [field,value] of Object.entries(legacy[key]))if(JSON.stringify(row[field])!==JSON.stringify(value))throw Error('Legacy value changed: '+key+'.'+field);
   if(row[marker]!=='legacy'||row.origen!==null||row.registrado_por!==null||row.registrado_en!==null||row.idempotencia!==null)throw Error('Invented legacy provenance');
  }
  const legacyCheck=path.join(temporary,'legacy-after-flow.sql');
  fs.writeFileSync(legacyCheck,`BEGIN;SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claims','`+JSON.stringify({sub:legacy.actor,role:'authenticated'})+`',true);
  DO $$ DECLARE data jsonb;BEGIN
   data:=public.vettrack_consulta('`+legacy.consultation+`');
   IF data#>>'{vacunas,0,registro_tipo}' IS DISTINCT FROM 'legacy' OR data#>>'{desparasitaciones,0,registro_tipo}' IS DISTINCT FROM 'legacy' OR data#>>'{estudios,0,estado}' IS DISTINCT FROM 'legacy' THEN RAISE EXCEPTION 'Legacy no longer readable';END IF;
  END $$;
  SELECT public.vettrack_guardar_registro_clinico('`+legacy.consultation+`','vacuna','`+JSON.stringify({id:legacy.vaccine.id_vacuna,nombre:legacy.vaccine.nombre,fecha_aplicacion:legacy.vaccine.fecha_aplicacion,observaciones:'Historical edit'})+`');
  SELECT public.vettrack_guardar_registro_clinico('`+legacy.consultation+`','desparasitacion','`+JSON.stringify({id:legacy.deworming.id_desparasitacion,producto:legacy.deworming.producto,dosis:legacy.deworming.dosis,fecha:legacy.deworming.fecha})+`');
  SELECT public.vettrack_guardar_registro_clinico('`+legacy.consultation+`','estudio','`+JSON.stringify({id:legacy.study.id_estudio,tipo:legacy.study.tipo,nombre:legacy.study.nombre,fecha:legacy.study.fecha,resultado:legacy.study.resultado})+`');
  ROLLBACK;`);
  if(!sql(database,['-f',legacyCheck]).stdout.includes('ROLLBACK'))throw Error('Legacy test did not rollback');
  console.log('PASS pre-migration legacy values/provenance preserved; readable and editable after migration');

  const v4Call="BEGIN;SET LOCAL ROLE authenticated;SELECT set_config('request.jwt.claims','"+JSON.stringify({sub:v4.actor,role:'authenticated'})+"',true);SELECT public.vettrack_inventario('receta_entregar','"+JSON.stringify({id_orden:v4.order,id_detalle:v4.detail})+"');COMMIT;";
  for(const group of ['I','no_clasificado']){sql(database,['-c',"UPDATE public.producto SET grupo_prescripcion='"+group+"' WHERE id_producto='"+v4.product+"'"]);if(!sql(database,['-c',v4Call],true).stderr.includes('Requiere control autorizado'))throw Error(group+' was not rejected');}
  sql(database,['-c',"UPDATE public.producto SET grupo_prescripcion='II' WHERE id_producto='"+v4.product+"';UPDATE public.receta_detalle SET dosis=dosis||' (fixture de deriva)' WHERE id_detalle='"+v4.detail+"'"]);
  if(!sql(database,['-c',v4Call],true).stderr.includes('evidencia clínica válida'))throw Error('Prescription drift was not rejected');
  sql(database,['-c',"UPDATE public.receta_detalle SET dosis=left(dosis,length(dosis)-length(' (fixture de deriva)')) WHERE id_detalle='"+v4.detail+"'"]);

  sql(database,['-c',"UPDATE public.receta_detalle SET indicaciones='Fixture instruction drift' WHERE id_detalle='"+v4.detail+"'"]);
  if(!sql(database,['-c',v4Call],true).stderr.includes('evidencia clínica válida'))throw Error('Changed instructions were not rejected');
  sql(database,['-c',"UPDATE public.receta_detalle SET indicaciones=NULL WHERE id_detalle='"+v4.detail+"'"]);
  sql(database,['-c',v4Call]);sql(database,['-c',v4Call]);
  sql(database,['-c',"DO $$ BEGIN IF (SELECT count(*) FROM public.movimiento_inventario WHERE id_receta_detalle='"+v4.detail+"')<>1 OR EXISTS(SELECT 1 FROM public.documento_clinico d JOIN public.orden_recepcion o USING(id_consulta,id_veterinaria) WHERE o.id_orden='"+v4.order+"' AND d.tipo='receta_simple') THEN RAISE EXCEPTION 'Historical v4 delivery duplicated or forged prescription';END IF;END $$;"]);
  if(before!==fingerprint())throw Error('Historical notes changed while delivering');
  console.log('PASS historical v4 controlled delivery and idempotence; rejects Group I and prescription drift without fake documents');
  const evidence=fs.mkdtempSync(path.join(os.tmpdir(),'vettrack-flow-evidence-'));
  for(const suite of ['users_roles_permissions.sql','tenant_isolation.sql','clinic_operations_remote.sql','inventory_lots.sql','inventory.sql','phase9_reports.sql','clinical_flow.sql','clinical_flow_corrections.sql']){
    const result=rollbackSuite(suite);
    if(suite==='clinical_flow.sql'){
      const match=result.stdout.match(/FLOW_DOCUMENT:(\{[^\r\n]+\})/);if(!match)throw Error('No real local SQL snapshot evidence');fs.writeFileSync(path.join(evidence,'sql-note.json'),match[1]);
      const receipt=result.stdout.match(/FLOW_RECEIPT:(\{[^\r\n]+\})/);if(!receipt)throw Error('No SQL receipt evidence');fs.writeFileSync(path.join(evidence,'sql-receipt.json'),receipt[1]);
    }
  }
  // Two independent JWT connections resolve the same request. Exactly one
  // physical delivery or non-delivery may succeed; payment retries serialize.
  const prefix=fs.readFileSync(path.join(__dirname,'clinical_flow.sql'),'utf8').replaceAll('\r\n','\n').split("SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;")[0];
  const fixtureFile=path.join(temporary,'racing-fixture.sql');
  fs.writeFileSync(fixtureFile,prefix+"RESET ROLE;SELECT 'FLOW_RACE:'||json_build_object('rec',pg_temp.id('rec'),'admin',pg_temp.id('admin'),'consultation',pg_temp.id('payment_consultation'),'order',pg_temp.id('payment_order'),'detail',pg_temp.id('payment_detail'),'external',pg_temp.id('decline_detail'),'method',(SELECT id_metodopago FROM public.metododepago WHERE tipo='Tarjeta'))::text;COMMIT;");
  const fixture=JSON.parse(sql(database,['-f',fixtureFile]).stdout.match(/FLOW_RACE:(\{[^\r\n]+\})/)[1]);
  const concurrent=(actor,query)=>new Promise((resolve,reject)=>{
    const statement="BEGIN;SET LOCAL ROLE authenticated;SELECT set_config('request.jwt.claims','"+JSON.stringify({sub:actor,role:'authenticated'})+"',true);"+query+";SELECT pg_sleep(0.15);COMMIT;";
    const child=spawn(executable('psql'),['-X','--no-password','-h','127.0.0.1','-p',String(port),'-U','postgres','-d',database,'-v','ON_ERROR_STOP=1','-c',statement],{windowsHide:true,stdio:['ignore','pipe','pipe']});let out='',err='';child.stdout.on('data',c=>out+=c);child.stderr.on('data',c=>err+=c);child.once('error',reject);child.once('close',code=>resolve({code,out,err}));
  });
  const delivery="SELECT public.vettrack_inventario('receta_entregar','"+JSON.stringify({id_orden:fixture.order,id_detalle:fixture.detail})+"')";
  const decline="SELECT public.vettrack_inventario('receta_no_entregar','"+JSON.stringify({id_orden:fixture.order,id_detalle:fixture.detail,motivo:'propietario_no_desea'})+"')";
  const race=await Promise.all([concurrent(fixture.rec,delivery),concurrent(fixture.admin,decline)]);
  if(race.filter(r=>r.code===0).length!==1||!race.some(r=>r.err.includes('Entrega resuelta o pago consolidado')))throw Error('Delivery/decline race failed '+JSON.stringify(race));
  sql(database,['-c',"DO $$ BEGIN IF ((SELECT count(*) FROM public.resolucion_entrega WHERE id_orden='"+fixture.order+"' AND id_detalle='"+fixture.detail+"')+(SELECT count(*) FROM public.movimiento_inventario WHERE referencia='"+fixture.order+"' AND id_receta_detalle='"+fixture.detail+"'))<>1 THEN RAISE EXCEPTION 'Racing resolution not unique';END IF;END $$;"]);
  const pending=JSON.stringify({id_orden:fixture.order,id_detalle:fixture.external,motivo:'sin_existencia'});
  const payment="SELECT public.vettrack_operacion_final('pago_registrar','"+JSON.stringify({id_orden:fixture.order,id_metodopago:fixture.method})+"')";
  const resolving=await Promise.all([concurrent(fixture.rec,"SELECT public.vettrack_inventario('receta_no_entregar','"+pending+"')"),concurrent(fixture.admin,payment)]);
  if(resolving[0].code!==0||resolving[1].code!==0&&!resolving[1].err.includes('Confirma las entregas'))throw Error('Resolution/payment race failed '+JSON.stringify(resolving));
  const payments=await Promise.all([concurrent(fixture.rec,payment),concurrent(fixture.admin,payment)]);if(payments.some(p=>p.code!==0))throw Error('Concurrent payment retry failed '+JSON.stringify(payments));
  sql(database,['-c',"DO $$ BEGIN IF (SELECT count(*) FROM public.pago WHERE id_orden='"+fixture.order+"')<>1 THEN RAISE EXCEPTION 'Duplicate concurrent payment';END IF;END $$;"]);

  // Preventive request retries and accidental cross-kind key reuse use separate
  // JWT connections. The database, rather than UI UUID selection, owns identity.
  const physicalFixtureFile=path.join(temporary,'physical-racing-fixture.sql');
  fs.writeFileSync(physicalFixtureFile,fs.readFileSync(path.join(__dirname,'fixtures/clinical_flow_setup.sql'),'utf8')+"SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;SELECT set_config('vettrack.clinic.race_consultation',public.vettrack_iniciar_consulta(pg_temp.id('payment_appointment'))#>>'{consulta,id_consulta}',true);RESET ROLE;SELECT 'PHYSICAL_RACE:'||json_build_object('actor',pg_temp.id('admin'),'physician',pg_temp.id('med_plain'),'consultation',pg_temp.id('race_consultation'),'patient',pg_temp.id('patient'),'product',pg_temp.id('payment_product'))::text;COMMIT;");
  const physical=JSON.parse(sql(database,['-f',physicalFixtureFile]).stdout.match(/PHYSICAL_RACE:(\{[^\r\n]+\})/)[1]);
  const sharedKey=require('node:crypto').randomUUID(),crossKey=require('node:crypto').randomUUID();
  const operation=(kind,key)=>"SELECT public.vettrack_flujo_clinico('"+kind+"','"+JSON.stringify({id_mascota:physical.patient,id_consulta:physical.consultation,registro_tipo:'aplicacion',origen:'esta_clinica',evidencia:'verificada',id_producto:physical.product,cantidad:1,idempotencia:key,...(kind==='vacuna'?{nombre:'Concurrent vaccine',fecha_aplicacion:'2030-01-07'}:{producto:'Concurrent deworming',dosis:'1 ml',fecha:'2030-01-07'})})+"')";
  const generic="SELECT public.vettrack_inventario('uso_clinico','"+JSON.stringify({id_producto:physical.product,cantidad:1,id_consulta:physical.consultation,idempotencia:sharedKey,motivo:'Prior physical generic use'})+"')";
  if((await concurrent(physical.actor,generic)).code!==0)throw Error('Prior generic physical use failed');
  for(const kind of ['vacuna','desparasitacion']){
   const result=await Promise.all([concurrent(physical.actor,operation(kind,sharedKey)),concurrent(physical.physician,operation(kind,sharedKey))]);
   if(result.some(r=>r.code!==0))throw Error('Concurrent preventive retry failed '+JSON.stringify(result));
  }
  const cross=await Promise.all([concurrent(physical.actor,operation('vacuna',crossKey)),concurrent(physical.physician,operation('desparasitacion',crossKey))]);
  if(cross.some(r=>r.code!==0))throw Error('Concurrent cross-kind reuse failed '+JSON.stringify(cross));
  sql(database,['-c',"DO $$ BEGIN IF (SELECT count(*) FROM public.movimiento_inventario WHERE id_consulta='"+physical.consultation+"')<>5 OR (SELECT stock_actual FROM public.producto WHERE id_producto='"+physical.product+"')<>0 OR EXISTS(SELECT 1 FROM public.vacunacion v JOIN public.desparasitacion d USING(id_movimiento,id_veterinaria) WHERE v.id_consulta='"+physical.consultation+"') THEN RAISE EXCEPTION 'Concurrent physical use duplicated or shared movement';END IF;END $$;"]);
  console.log('PASS concurrent vaccine/deworming retries, cross-kind shared key and prior generic key: five uses, five movements, stock zero');

  // A different synthetic order isolates reopening against FK-taking delivery.
  const reopenFixture=JSON.parse(sql(database,['-f',fixtureFile]).stdout.match(/FLOW_RACE:(\{[^\r\n]+\})/)[1]);
  const reopening=await Promise.all([
    concurrent(reopenFixture.admin,"SELECT public.vettrack_reabrir_consulta('"+reopenFixture.consultation+"','Concurrent reopening fixture')"),
    concurrent(reopenFixture.rec,"SELECT public.vettrack_inventario('receta_entregar','"+JSON.stringify({id_orden:reopenFixture.order,id_detalle:reopenFixture.detail})+"')")]);
  if(reopening[1].code!==0||reopening[0].code===0||!reopening[0].err.includes('consumo o entrega física'))throw Error('Reopening/delivery race failed '+JSON.stringify(reopening));
  console.log('PASS concurrent reopening vs physical delivery: no deadlock, no contradictory reopening');
  console.log('PASS concurrent delivery vs decline, resolution vs payment, duplicate payment retries');
  if(process.argv.includes('--commerce')||process.argv.includes('--stock')||(process.argv.includes('--governance')||process.argv.includes('--final-round'))) {
   const frozenBeforeCommerce=fingerprint();
   sql(database,['-f',path.join(root,'supabase/migrations/20261206050125_clinical_experience_point_of_sale.sql')]);
   if(frozenBeforeCommerce!==fingerprint())throw Error('Commerce migration changed historical snapshots');
   console.log('PASS incremental commerce migration; v4/v5 snapshots unchanged');
   if(process.argv.includes('--stock')||(process.argv.includes('--governance')||process.argv.includes('--final-round'))) {
    sql(database,['-f',path.join(root,'supabase/migrations/20261206192208_inventory_sales_reporting_corrections.sql')]);
    if(frozenBeforeCommerce!==fingerprint())throw Error('Stock/report correction changed historical documents');
    rollbackSuite('stock_sales_reporting.sql');
   }
   if((process.argv.includes('--governance')||process.argv.includes('--final-round'))) {sql(database,['-f',path.join(root,'supabase/migrations/20261206230357_user_governance_inventory_lifecycle.sql')]);rollbackSuite('user_governance_inventory_lifecycle.sql');}
   if(process.argv.includes('--final-round')){const beforeFinal=fingerprint();sql(database,['-f',path.join(root,'supabase/migrations/20261207043010_final_clinical_reports_study_attachments.sql')]);if(beforeFinal!==fingerprint())throw Error('Final round changed frozen documents');rollbackSuite('final_round.sql');}
   // Run compatible historical contracts again against the final installed schema.
   for(const suite of ['users_roles_permissions.sql','tenant_isolation.sql','clinic_operations_remote.sql','inventory_lots.sql','inventory.sql','phase9_reports.sql','single_consultation_note.sql','clinical_flow.sql','clinical_flow_corrections.sql'])rollbackSuite(suite);
   commerceEvidence(rollbackSuite('clinical_commerce.sql'));
   const commerceFile=path.join(temporary,'commerce-concurrency.sql');
   const commercePrefix=fs.readFileSync(path.join(__dirname,'clinical_commerce.sql'),'utf8').replaceAll('\r\n','\n').split('-- Concurrency fixture boundary:')[0].replace('\\ir fixtures/clinical_flow_setup.sql',()=>fs.readFileSync(path.join(__dirname,'fixtures/clinical_flow_setup.sql'),'utf8'));
   fs.writeFileSync(commerceFile,commercePrefix+"RESET ROLE;SELECT 'COMMERCE_RACE:'||json_build_object('rec',pg_temp.id('rec'),'admin',pg_temp.id('admin'),'tenant',pg_temp.id('tenant'),'food',pg_temp.id('food'),'order',pg_temp.id('commerce_order'),'rx',pg_temp.id('commerce_rx'),'controlled',pg_temp.id('controlled'),'card',pg_temp.id('card'))::text;COMMIT;");
   const newFixture=()=>JSON.parse(sql(database,['-f',commerceFile]).stdout.match(/COMMERCE_RACE:(\{[^\r\n]+\})/)[1]);
   const confirmSale=(f,key,quantity=1,rx=false)=>"SELECT public.vettrack_comercio('confirmar','"+JSON.stringify({idempotencia:key,id_metodopago:f.card,detalles:[{id_producto:rx?f.controlled:f.food,cantidad:quantity,...(rx?{id_orden_receta:f.order,id_receta_detalle:f.rx}:{})}]})+"')";
   const duplicate=newFixture(),requestKey=require('node:crypto').randomUUID();
   const duplicates=await Promise.all([concurrent(duplicate.rec,confirmSale(duplicate,requestKey)),concurrent(duplicate.admin,confirmSale(duplicate,requestKey))]);
   if(duplicates.some(x=>x.code!==0))throw Error('Concurrent sale retry failed '+JSON.stringify(duplicates));
   sql(database,['-c',"DO $$ BEGIN IF (SELECT count(*) FROM public.pago WHERE id_veterinaria='"+duplicate.tenant+"')<>1 OR (SELECT stock_actual FROM public.producto WHERE id_producto='"+duplicate.food+"')<>4 THEN RAISE EXCEPTION 'Concurrent sale duplicated payment or stock';END IF;END $$;"]);
   const scarce=newFixture();
   const competing=await Promise.all([concurrent(scarce.rec,confirmSale(scarce,require('node:crypto').randomUUID(),4)),concurrent(scarce.admin,confirmSale(scarce,require('node:crypto').randomUUID(),4))]);
   if(competing.filter(x=>x.code===0).length!==1||!competing.some(x=>x.err.includes('Existencias insuficientes')))throw Error('Overselling race failed '+JSON.stringify(competing));
   sql(database,['-c',"DO $$ BEGIN IF (SELECT stock_actual FROM public.producto WHERE id_producto='"+scarce.food+"')<>1 OR (SELECT count(*) FROM public.pago WHERE id_veterinaria='"+scarce.tenant+"')<>1 THEN RAISE EXCEPTION 'Sale raced stock below zero';END IF;END $$;"]);
   const prescription=newFixture();
   const payOrder="SELECT public.vettrack_operacion_final('pago_registrar','"+JSON.stringify({id_orden:prescription.order,id_metodopago:prescription.card})+"')";
   const prescriptionRace=await Promise.all([concurrent(prescription.rec,confirmSale(prescription,require('node:crypto').randomUUID(),1,true)),concurrent(prescription.admin,payOrder)]);
   if(prescriptionRace[0].code!==0||prescriptionRace[1].code!==0&&!prescriptionRace[1].err.includes('Confirma las entregas'))throw Error('Prescription POS/order race failed '+JSON.stringify(prescriptionRace));
   if((await concurrent(prescription.admin,payOrder)).code!==0)throw Error('Original prescription order cannot be paid after POS');
   sql(database,['-c',"DO $$ BEGIN IF (SELECT sum(monto) FROM public.pago WHERE id_veterinaria='"+prescription.tenant+"')<>670 OR (SELECT count(*) FROM public.movimiento_inventario WHERE id_receta_detalle='"+prescription.rx+"')<>1 THEN RAISE EXCEPTION 'Prescription race double-billed or duplicated movement';END IF;END $$;"]);
   console.log('PASS concurrent POS retries, last-stock competition, prescription sale vs original order payment: no overselling or duplicate charge');
   if((process.argv.includes('--governance')||process.argv.includes('--final-round')))await governanceConcurrency();
   if(process.argv.includes('--final-round'))await finalRoundConcurrency();
  }
  console.log('Local SQL evidence: '+evidence);
 } finally {
  if(server&&server.exitCode===null)command('pg_ctl',['-D',data,'-m','fast','-w','stop']);
  if(log!==undefined)fs.closeSync(log);
  const resolved=fs.realpathSync(temporary), base=fs.realpathSync(os.tmpdir())+path.sep;
  if(!resolved.startsWith(base)||!path.basename(resolved).startsWith('vettrack-platform-'))throw Error('Unexpected temporary directory');
  fs.rmSync(resolved,{recursive:true,force:true});
 }
}
main().catch(error=>{console.error(error.message);process.exitCode=1;});
