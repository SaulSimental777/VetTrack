-- Disposable PostgreSQL only. Every fixture and clinical write is rolled back.
\ir fixtures/clinical_flow_setup.sql
SELECT set_config('vettrack.clinic.card',(SELECT id_metodopago::text FROM public.metododepago WHERE lower(tipo)='tarjeta' LIMIT 1),true);
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;cid uuid;aid uuid;cid2 uuid;cid3 uuid;p uuid;study uuid;BEGIN
 data:=public.vettrack_iniciar_consulta(pg_temp.id('payment_appointment'));cid:=(data#>>'{consulta,id_consulta}')::uuid;PERFORM set_config('vettrack.clinic.final_consult',cid::text,true);
 PERFORM public.vettrack_guardar_consulta(cid,'{"peso":18}');
 PERFORM pg_temp.assert_true((SELECT peso_actual=18 FROM public.mascota WHERE id_mascota=pg_temp.id('patient')),'first measured consultation updates current weight');
 data:=public.vettrack_guardar_cita(NULL,jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_dueno',pg_temp.id('owner'),'id_medico',pg_temp.id('med_plain'),'fecha_inicio','2030-01-08T09:00:00-08:00','servicios',jsonb_build_array(pg_temp.id('legacy_service')),'forzar_horario',true));aid:=(data->>'id_cita')::uuid;
 data:=public.vettrack_iniciar_consulta(aid);cid2:=(data#>>'{consulta,id_consulta}')::uuid;PERFORM set_config('vettrack.clinic.final_consult2',cid2::text,true);PERFORM public.vettrack_guardar_consulta(cid2,'{"peso":20}');
 data:=public.vettrack_guardar_cita(NULL,jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_dueno',pg_temp.id('owner'),'id_medico',pg_temp.id('med_plain'),'fecha_inicio','2030-01-09T09:00:00-08:00','servicios',jsonb_build_array(pg_temp.id('legacy_service')),'forzar_horario',true));aid:=(data->>'id_cita')::uuid;
 data:=public.vettrack_iniciar_consulta(aid);cid3:=(data#>>'{consulta,id_consulta}')::uuid;PERFORM set_config('vettrack.clinic.final_consult3',cid3::text,true);PERFORM public.vettrack_guardar_consulta(cid3,'{"peso":19}');
END $$;RESET ROLE;
UPDATE public.consulta SET fecha_inicio=CASE id_consulta WHEN pg_temp.id('final_consult') THEN '2026-12-04T18:00:00Z'::timestamptz WHEN pg_temp.id('final_consult2') THEN '2026-12-05T18:00:00Z'::timestamptz ELSE '2026-12-06T18:00:00Z'::timestamptz END WHERE id_consulta IN (pg_temp.id('final_consult'),pg_temp.id('final_consult2'),pg_temp.id('final_consult3'));
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE cid uuid:=pg_temp.id('final_consult');cid2 uuid:=pg_temp.id('final_consult2');cid3 uuid:=pg_temp.id('final_consult3');data jsonb;p uuid;study uuid;BEGIN

 PERFORM public.vettrack_guardar_consulta(cid,'{"peso":99}');
 PERFORM pg_temp.assert_true((SELECT peso_actual=19 FROM public.mascota WHERE id_mascota=pg_temp.id('patient')),'editing older consultation never replaces newer weight');
 PERFORM public.vettrack_finalizar_consulta(cid3);PERFORM public.vettrack_reabrir_consulta(cid3,'Local weight regression');PERFORM public.vettrack_guardar_consulta(cid3,'{"peso":null}');
 PERFORM pg_temp.assert_true((SELECT peso_actual=20 FROM public.mascota WHERE id_mascota=pg_temp.id('patient')),'latest valid weight ignores null and preserves prior measured visit');
 PERFORM public.vettrack_guardar_consulta(cid3,'{"peso":19}');
 UPDATE public.mascota SET peso_actual=23 WHERE id_mascota=pg_temp.id('patient');
 PERFORM public.vettrack_guardar_consulta(cid3,'{"peso":19}');
 PERFORM pg_temp.assert_true((SELECT peso_actual=19 FROM public.mascota WHERE id_mascota=pg_temp.id('patient')),'saving the same measured weight resynchronizes the current profile');
 data:=public.vettrack_flujo_clinico('estudio',jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_consulta',cid,'idempotencia',gen_random_uuid(),'tipo','laboratorio','nombre','Original study','estado','solicitado','origen','esta_clinica','indicacion','Original indication','fecha_solicitud','2030-01-07'));study:=(data#>>'{registro,id_estudio}')::uuid;PERFORM set_config('vettrack.clinic.final_study',study::text,true);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_plataforma(''archivo_preparar'',%L)',jsonb_build_object('categoria','estudios_resultado','contexto_id',study,'nombre','Before result.xlsx','mime','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','tamano',100)::text),ARRAY['42501']);
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Final product A","tipo_producto":"venta_libre","unidad":"pieza","precio_venta":10,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.final_a',p::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','ajuste','cantidad',10,'motivo','Initial fixture balance','idempotencia',gen_random_uuid()));
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Final product B","tipo_producto":"venta_libre","unidad":"pieza","precio_venta":20,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.final_b',p::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','ajuste','cantidad',10,'motivo','Initial fixture balance','idempotencia',gen_random_uuid()));
 PERFORM public.vettrack_inventario('uso_clinico',jsonb_build_object('id_consulta',cid,'id_producto',pg_temp.id('payment_product'),'cantidad',1,'motivo','Real clinical use','idempotencia',gen_random_uuid()));
 PERFORM public.vettrack_flujo_clinico('vacuna',jsonb_build_object('captura_tipo','clinica','id_consulta',cid,'id_mascota',pg_temp.id('patient'),'idempotencia',gen_random_uuid(),'id_producto',pg_temp.id('payment_product'),'cantidad',1,'nombre','Final clinic vaccine','fecha_aplicacion','2026-12-06'));
 PERFORM public.vettrack_flujo_clinico('desparasitacion',jsonb_build_object('captura_tipo','clinica','id_consulta',cid,'id_mascota',pg_temp.id('patient'),'idempotencia',gen_random_uuid(),'id_producto',pg_temp.id('payment_product'),'cantidad',1,'producto','Final clinic deworming','fecha','2026-12-06'));
 PERFORM public.vettrack_finalizar_consulta(cid);
 data:=public.vettrack_ordenes_recepcion();SELECT (x->>'id_orden')::uuid INTO p FROM jsonb_array_elements(data) x WHERE x->>'id_consulta'=cid::text;PERFORM set_config('vettrack.clinic.final_order',p::text,true);
 PERFORM public.vettrack_comercio('orden_producto',jsonb_build_object('id_orden',p,'id_producto',pg_temp.id('final_a'),'cantidad',2));
 PERFORM public.vettrack_comercio('orden_producto',jsonb_build_object('id_orden',p,'id_producto',pg_temp.id('final_b'),'cantidad',1));
 PERFORM public.vettrack_operacion_final('pago_registrar',jsonb_build_object('id_orden',p,'id_metodopago',pg_temp.id('card')));
 PERFORM public.vettrack_comercio('confirmar',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('final_a'),'cantidad',3))));
 -- Complete the SAME requested study after consultation closure.
 data:=public.vettrack_flujo_clinico('estudio',jsonb_build_object('id',study,'id_mascota',pg_temp.id('patient'),'id_consulta',cid,'tipo','laboratorio','nombre','Original study','estado','finalizado','origen','esta_clinica','fecha','2030-01-08','resultado','Original laboratory result'));
 PERFORM pg_temp.assert_true(data#>>'{registro,id_estudio}'=study::text,'completing study preserves original identity');
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT (contenido#>>'{consulta,peso}')::numeric=19 FROM public.documento_clinico WHERE id_consulta=pg_temp.id('final_consult3') AND revision=1 AND tipo='nota_consulta'),'reopening and edits preserve frozen weight snapshot');
 PERFORM pg_temp.assert_true((SELECT contenido->>'pdf_medication_layout'='table_v1' FROM public.documento_clinico WHERE id_consulta=pg_temp.id('final_consult3') AND revision=1 AND tipo='nota_consulta'),'new snapshots carry the medication table layout without rewriting historical documents');
END $$;
-- The UTC instant belongs to the prior day in Tijuana: reproduce the real boundary.
UPDATE public.pago SET fecha_pago='2026-12-06 23:30:00' WHERE id_veterinaria=pg_temp.id('tenant');
UPDATE public.movimiento_inventario SET fecha='2026-12-07T07:30:00Z' WHERE id_veterinaria=pg_temp.id('tenant');
UPDATE public.producto SET precio_venta=999 WHERE id_producto IN (pg_temp.id('final_a'),pg_temp.id('final_b'));
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;provider uuid;purchase uuid;receipts jsonb;mime text;f jsonb;i integer:=0;BEGIN
 data:=public.vettrack_inventario('proveedor_guardar','{"nombre":"Final fixture provider"}');provider:=(data->>'id_proveedor')::uuid;
 data:=public.vettrack_inventario('compra_crear',jsonb_build_object('id_proveedor',provider,'referencia','Final grouped receipt','detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('final_a'),'cantidad',4,'precio_unitario',10),jsonb_build_object('id_producto',pg_temp.id('final_b'),'cantidad',6,'precio_unitario',20))));purchase:=(data->>'id')::uuid;PERFORM set_config('vettrack.clinic.final_purchase',purchase::text,true);
 data:=public.vettrack_inventario('compras','{}');SELECT jsonb_agg(jsonb_build_object('id_compra_detalle',d->>'id_detalle','cantidad',(d->>'cantidad')::numeric/2,'precio_unitario',(d->>'precio_unitario')::numeric,'numero_lote','FINAL-'||n,'fecha_caducidad','2099-01-01')) INTO receipts FROM jsonb_array_elements(data) h CROSS JOIN LATERAL jsonb_array_elements(h->'detalles') d CROSS JOIN generate_series(1,2) n WHERE h->>'id_compra'=purchase::text;
 PERFORM public.vettrack_inventario('compra_recibir',jsonb_build_object('id',purchase,'recepciones',receipts));
 FOREACH mime IN ARRAY ARRAY['application/pdf','image/png','image/jpeg','application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','text/csv'] LOOP
  i:=i+1;f:=public.vettrack_plataforma('archivo_preparar',jsonb_build_object('categoria','estudios_resultado','contexto_id',pg_temp.id('final_study'),'nombre','Laboratory attachment '||i,'mime',mime,'tamano',100));
  PERFORM set_config('vettrack.clinic.final_file'||i,f->>'id_archivo',true);
 END LOOP;
END $$;RESET ROLE;
UPDATE public.compra SET creado_en='2026-12-07T07:30:00Z',recibido_en='2026-12-07T07:45:00Z' WHERE id_compra=pg_temp.id('final_purchase');
UPDATE public.archivo_clinica SET estado='listo',huella_sha256=repeat('a',64),vinculo_id=contexto_id WHERE categoria='estudios_resultado' AND contexto_id=pg_temp.id('final_study');
INSERT INTO storage.objects(bucket_id,name) SELECT bucket,ruta FROM public.archivo_clinica WHERE contexto_id=pg_temp.id('final_study');
SET LOCAL TIME ZONE 'UTC';
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;other jsonb;BEGIN
 data:=public.vettrack_report_rows('productos_vendidos','{"desde":"2026-12-06","hasta":"2026-12-06","vista":"todas"}');
 PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=3 AND (SELECT sum((x->>'subtotal')::numeric) FROM jsonb_array_elements(data->'filas') x)=70,'paid POS and consultation product lines included once, frozen income 70, clinical use excluded');
 data:=public.vettrack_report_rows('productos_vendidos','{"desde":"2026-12-06","hasta":"2026-12-06","vista":"consulta"}');PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=2,'consultation origin isolates two paid additional products');
 data:=public.vettrack_report_rows('uso_inventario','{"desde":"2026-12-06","hasta":"2026-12-06"}');PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=3 AND (SELECT bool_and(x->>'tipo'='uso_clinico') AND sum((x->>'cantidad')::numeric)=-3 FROM jsonb_array_elements(data->'filas')x),'vaccine, deworming and generic physical consumption survive Tijuana day filter, excluding sales/purchases/adjustments');
 data:=public.vettrack_report_rows('movimientos','{"desde":"2026-12-06","hasta":"2026-12-06"}');PERFORM pg_temp.assert_true(EXISTS(SELECT 1 FROM jsonb_array_elements(data->'filas') x WHERE nullif(x->>'usuario','') IS NOT NULL),'movement report carries readable scoped actor');
 data:=public.vettrack_report_rows('compras','{"desde":"2026-12-06","hasta":"2026-12-06","estado":"recibida"}');PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=1 AND (data#>>'{filas,0,importe}')::numeric=160,'current received purchase appears once, independent of split lots');
 data:=public.vettrack_report_rows('compras','{"desde":"2026-12-07","hasta":"2026-12-07"}');PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=0,'UTC next day does not capture prior Tijuana-day purchase');
 data:=public.vettrack_archivos_estudio(pg_temp.id('final_study'));PERFORM pg_temp.assert_true(jsonb_array_length(data)=6 AND data->0?'cargado_por' AND data->0?'creado_en','multiple original attachment metadata retains actor/date without creating studies');
 PERFORM pg_temp.assert_true((SELECT count(*)=1 FROM public.estudio_clinico WHERE id_estudio=pg_temp.id('final_study')),'study identity remains singular');

END $$;RESET ROLE;
DO $$ BEGIN PERFORM pg_temp.assert_true(public.vettrack_report_rows('pagos','{}')=private.report_rows_before_final_round('pagos','{}',0,false),'Payments SQL retains its prior dispatcher unchanged');END $$;
DO $$ BEGIN
 PERFORM pg_temp.assert_true(jsonb_array_length(private.report_rows_before_final_round('compras','{"desde":"2026-12-06","hasta":"2026-12-06"}',0,false)->'filas')=0,'old purchase source reproduces UTC-day exclusion');
 PERFORM pg_temp.assert_true(jsonb_array_length(private.report_rows_before_final_round('uso_inventario','{"desde":"2026-12-06","hasta":"2026-12-06"}',0,false)->'filas')=0,'old clinical consumption source reproduces UTC-day exclusion');
END $$;
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_archivos_estudio(%L)',pg_temp.id('final_study')),ARRAY['42501']);
SELECT pg_temp.assert_true((SELECT count(*)=0 FROM storage.objects WHERE name LIKE '%/estudios_resultado/%'),'reception cannot read private clinical Storage');
RESET ROLE;
SELECT pg_temp.jwt('admin_b');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_archivos_estudio(%L)',pg_temp.id('final_study')),ARRAY['P0002']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_guardar_consulta(%L,''{"peso":1}'')',pg_temp.id('final_consult3')),ARRAY['P0002','42501']);
SELECT pg_temp.assert_true((SELECT count(*)=0 FROM storage.objects WHERE name LIKE '%/estudios_resultado/%'),'cross-tenant Storage hidden');
RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true(NOT has_function_privilege('anon','public.vettrack_archivos_estudio(uuid)','EXECUTE'),'anon cannot call study listing');
 PERFORM pg_temp.assert_true((SELECT NOT public FROM storage.buckets WHERE id='clinic-files'),'study bucket remains private');
END $$;
ROLLBACK;
