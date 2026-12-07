-- Local isolated rollback fixture; run after the pending migration.
\ir fixtures/clinical_flow_setup.sql

SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;again jsonb;body jsonb;cid uuid;key uuid:=gen_random_uuid();generic uuid;vax uuid;worm uuid;study uuid;kind text;BEGIN
 data:=public.vettrack_iniciar_consulta(pg_temp.id('payment_appointment'));cid:=(data#>>'{consulta,id_consulta}')::uuid;
 PERFORM set_config('vettrack.clinic.correction_consultation',cid::text,true);
 -- PAY already has five units expiring in 90 days. Receive two earlier units.
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',pg_temp.id('payment_product'),'tipo','entrada','cantidad',2,'idempotencia',gen_random_uuid(),'motivo','Earlier FEFO lot','numero_lote','EARLY','fecha_caducidad',(now() AT TIME ZONE 'America/Tijuana')::date+30));
 data:=public.vettrack_inventario('uso_clinico',jsonb_build_object('id_producto',pg_temp.id('payment_product'),'cantidad',1,'id_consulta',cid,'idempotencia',key,'motivo','Prior generic use'));
 generic:=(data->>'id_movimiento')::uuid;
 body:=jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_consulta',cid,'registro_tipo','aplicacion','origen','esta_clinica','evidencia','verificada','id_producto',pg_temp.id('payment_product'),'cantidad',1,'idempotencia',key,'nombre','Current vaccine','fecha_aplicacion','2030-01-07');
 data:=public.vettrack_flujo_clinico('vacuna',body);again:=public.vettrack_flujo_clinico('vacuna',body);vax:=(data#>>'{registro,id_movimiento}')::uuid;
 PERFORM pg_temp.assert_true(data->'registro'=again->'registro' AND again->>'ya_registrado'='true','same vaccine request returns same row and movement');
 PERFORM pg_temp.assert_true(data#>>'{registro,registro_tipo}'='aplicacion','new physical vaccine explicitly typed');
 body:=(body-'nombre'-'fecha_aplicacion')||jsonb_build_object('producto','Current deworming','dosis','1 ml','fecha','2030-01-07');
 data:=public.vettrack_flujo_clinico('desparasitacion',body);again:=public.vettrack_flujo_clinico('desparasitacion',body);worm:=(data#>>'{registro,id_movimiento}')::uuid;
 PERFORM pg_temp.assert_true(data->'registro'=again->'registro' AND again->>'ya_registrado'='true','same deworming request returns same row and movement');
 PERFORM pg_temp.assert_true(generic<>vax AND generic<>worm AND vax<>worm,'same request key across generic use, vaccine and deworming has THREE physical movements');
 body:=(body-'producto'-'dosis'-'fecha')||jsonb_build_object('nombre','Another actual vaccine','fecha_aplicacion','2030-01-07','idempotencia',gen_random_uuid());
 data:=public.vettrack_flujo_clinico('vacuna',body);
 PERFORM pg_temp.assert_true((data#>>'{registro,id_movimiento}')::uuid NOT IN (generic,vax,worm),'distinct application owns its own physical movement');
 FOREACH kind IN ARRAY ARRAY['vacuna','desparasitacion','estudio'] LOOP
  PERFORM pg_temp.expect_error(format('SELECT public.vettrack_guardar_registro_clinico(%L,%L,%L)',cid,kind,'{}'),ARRAY['22023']);
 END LOOP;
 body:=jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_consulta',cid,'tipo','laboratorio','nombre','Requested study','estado','solicitado','origen','esta_clinica','indicacion','Clinical reason','fecha_solicitud','2030-01-07','idempotencia',gen_random_uuid());
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_flujo_clinico(''estudio'',%L)',(body||'{"origen":"externo"}')::text),ARRAY['22023']);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_flujo_clinico(''estudio'',%L)',(body||'{"archivo_adjunto":null}')::text),ARRAY['22023']);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_flujo_clinico(''estudio'',%L)',(body||'{"archivo_url":"https://example.com/result.pdf"}')::text),ARRAY['22023']);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_flujo_clinico(''estudio'',%L)',(body||'{"resultado":"Early result"}')::text),ARRAY['22023']);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_flujo_clinico(''estudio'',%L)',(body||'{"fecha":"2030-01-07"}')::text),ARRAY['22023']);
 data:=public.vettrack_flujo_clinico('estudio',body);study:=(data#>>'{registro,id_estudio}')::uuid;
 PERFORM pg_temp.assert_true(data#>>'{registro,estado}'='solicitado' AND data#>>'{registro,origen}'='esta_clinica' AND data#>>'{registro,fecha}' IS NULL AND data#>>'{registro,resultado}' IS NULL,'requested study contract');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_guardar_registro_clinico(%L,''estudio'',%L)',cid,jsonb_build_object('id',study,'tipo','laboratorio','nombre','Bypass','fecha','2030-01-07')::text),ARRAY['22023']);
 data:=public.vettrack_flujo_clinico('estudio',(body-'idempotencia')||jsonb_build_object('id',study,'estado','finalizado','fecha','2030-01-08','resultado','Complete original'));
 PERFORM pg_temp.assert_true((data#>>'{registro,id_estudio}')::uuid=study AND data#>>'{registro,estado}'='finalizado','complete same requested study');
 body:=jsonb_build_object('id_mascota',pg_temp.id('patient'),'tipo','laboratorio','nombre','External result','estado','finalizado','origen','externo','fecha','2030-01-07','resultado','External available','idempotencia',gen_random_uuid());
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_flujo_clinico(''estudio'',%L)',(body||'{"archivo_url":null}')::text),ARRAY['22023']);
 data:=public.vettrack_flujo_clinico('estudio',body);study:=(data#>>'{registro,id_estudio}')::uuid;
 PERFORM pg_temp.assert_true(data#>>'{registro,id_consulta}' IS NULL AND data#>>'{registro,estado}'='finalizado','external final result needs no invented consultation');
 data:=public.vettrack_flujo_clinico('estudio',(body-'idempotencia')||jsonb_build_object('id',study,'archivo_url','https://example.com/result.pdf'));
 PERFORM pg_temp.assert_true(data#>>'{registro,archivo_url}'='https://example.com/result.pdf','saved final result accepts evidence on edit');
 data:=public.vettrack_finalizar_consulta(cid);PERFORM set_config('vettrack.clinic.correction_order',data#>>'{ordenes,0,id_orden}',true);
 PERFORM pg_temp.billing(pg_temp.id('correction_order'),'lista_para_pago');
 data:=public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',pg_temp.id('correction_order')));
 PERFORM pg_temp.assert_true((data->>'total')::numeric=610 AND jsonb_array_length(data->'productos_aplicados')=4,'four physical movements billed exactly once, including prior generic use');
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('payment_product'))=3,'stock 5+2-4 = 3');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.movimiento_inventario WHERE id_consulta=pg_temp.id('correction_consultation'))=4,'retry never duplicates physical movements');
 PERFORM pg_temp.assert_true((SELECT cantidad_actual FROM public.lote_inventario WHERE id_producto=pg_temp.id('payment_product') AND numero_lote='EARLY')=0,'FEFO exhausts early lot');
 PERFORM pg_temp.assert_true((SELECT cantidad_actual FROM public.lote_inventario WHERE id_producto=pg_temp.id('payment_product') AND numero_lote='PAY')=3,'FEFO leaves three units in later lot');
 PERFORM pg_temp.assert_true(NOT EXISTS(SELECT 1 FROM public.vacunacion v JOIN public.desparasitacion d USING(id_movimiento,id_veterinaria)),'preventive tables never share physical ownership');
 PERFORM pg_temp.assert_true(NOT has_function_privilege('anon','private.order_billing_state(uuid,uuid)','EXECUTE') AND NOT has_function_privilege('authenticated','private.order_billing_state(uuid,uuid)','EXECUTE'),'billing helper remains private');
 -- Even a privileged insert cannot create another legacy row or claim a
 -- movement belonging to another preventive kind / a generic usage.
 PERFORM pg_temp.expect_error(format('INSERT INTO public.vacunacion(id_consulta,id_mascota,id_veterinaria,nombre,fecha_aplicacion,registro_tipo) VALUES(%L,%L,%L,''Forbidden legacy'',''2020-01-01'',''legacy'')',pg_temp.id('correction_consultation'),pg_temp.id('patient'),pg_temp.id('tenant')),ARRAY['22023']);
 PERFORM pg_temp.expect_error(format('INSERT INTO public.desparasitacion(id_consulta,id_mascota,id_veterinaria,producto,dosis,fecha,registro_tipo) VALUES(%L,%L,%L,''Forbidden legacy'',''1 ml'',''2020-01-01'',''legacy'')',pg_temp.id('correction_consultation'),pg_temp.id('patient'),pg_temp.id('tenant')),ARRAY['22023']);
 PERFORM pg_temp.expect_error(format('INSERT INTO public.estudio_clinico(id_consulta,id_mascota,id_veterinaria,tipo,nombre,fecha,estado) VALUES(%L,%L,%L,''laboratorio'',''Forbidden legacy'',''2020-01-01'',''legacy'')',pg_temp.id('correction_consultation'),pg_temp.id('patient'),pg_temp.id('tenant')),ARRAY['22023']);
 PERFORM pg_temp.assert_true(NOT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND (table_name IN ('vacunacion','desparasitacion') AND column_name='registro_tipo' OR table_name='estudio_clinico' AND column_name='estado') AND column_default IS NOT NULL),'new records cannot silently default to legacy');
END $$;
DO $$ DECLARE movement public.movimiento_inventario;BEGIN
 FOR movement IN SELECT * FROM public.movimiento_inventario WHERE id_consulta=pg_temp.id('correction_consultation') AND (referencia IS NULL OR referencia LIKE 'desparasitacion:%') LOOP
  PERFORM pg_temp.expect_error(format('INSERT INTO public.vacunacion(id_vacuna,id_consulta,id_mascota,id_veterinaria,nombre,fecha_aplicacion,registro_tipo,origen,evidencia,registrado_por,registrado_en,idempotencia,id_producto,id_movimiento) VALUES(%L,%L,%L,%L,''Cannot steal movement'',''2030-01-07'',''aplicacion'',''esta_clinica'',''verificada'',%L,now(),gen_random_uuid(),%L,%L)',movement.idempotencia,pg_temp.id('correction_consultation'),pg_temp.id('patient'),pg_temp.id('tenant'),pg_temp.id('admin'),pg_temp.id('payment_product'),movement.id_movimiento),ARRAY['23514']);
 END LOOP;
END $$;

-- All-no-delivery: ready before and after processing; reopening may annul it.
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;cid uuid;ord uuid;detail uuid;BEGIN
 data:=public.vettrack_guardar_cita(NULL,jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_dueno',pg_temp.id('owner'),'id_medico',pg_temp.id('med_plain'),'fecha_inicio','2030-01-07T11:00:00-08:00','servicios',jsonb_build_array(pg_temp.id('legacy_service'))));
 data:=public.vettrack_iniciar_consulta((data->>'id_cita')::uuid);cid:=(data#>>'{consulta,id_consulta}')::uuid;
 data:=public.vettrack_guardar_registro_clinico(cid,'receta','{"detalles":[{"nombre_medicamento":"External only","dosis":"1 ml","frecuencia":"Daily","duracion":"3 days","via_administracion":"Oral","cantidad":1,"grupo_prescripcion":"III","entregar":true}]}');detail:=(data#>>'{receta,detalles,0,id_detalle}')::uuid;
 data:=public.vettrack_finalizar_consulta(cid);ord:=(data#>>'{ordenes,0,id_orden}')::uuid;
 PERFORM pg_temp.billing(ord,'pendiente');
 PERFORM public.vettrack_inventario('receta_no_entregar',jsonb_build_object('id_orden',ord,'id_detalle',detail,'motivo','sin_existencia'));
 PERFORM pg_temp.billing(ord,'lista_para_pago');
 data:=public.vettrack_procesar_orden_recepcion(ord);
 PERFORM pg_temp.assert_true(data->>'estado'='procesada' AND data->>'estado_cobro'='lista_para_pago','processing records review, never payment');
 PERFORM pg_temp.billing(ord,'lista_para_pago');
 PERFORM public.vettrack_reabrir_consulta(cid,'No consumption and no payment; correct clinical data');
 PERFORM pg_temp.billing(ord,'anulada');
 data:=public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',ord));
 PERFORM pg_temp.assert_true(data->'total'='null'::jsonb AND data->'pago'='null'::jsonb,'annulled detail is read-only, no payable total');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_operacion_final(''pago_registrar'',%L)',jsonb_build_object('id_orden',ord,'id_metodopago',pg_temp.id('payment_method'))::text),ARRAY['P0002']);
END $$;RESET ROLE;
-- Exactly five preventive applications, independently of the generic-use test.
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;again jsonb;body jsonb;cid uuid;prod uuid;ord uuid;kind text;i integer;BEGIN
 data:=public.vettrack_guardar_cita(NULL,jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_dueno',pg_temp.id('owner'),'id_medico',pg_temp.id('med_plain'),'fecha_inicio','2030-01-07T12:00:00-08:00','servicios',jsonb_build_array(pg_temp.id('legacy_service'))));
 data:=public.vettrack_iniciar_consulta((data->>'id_cita')::uuid);cid:=(data#>>'{consulta,id_consulta}')::uuid;
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Five preventive applications","tipo_producto":"insumo","unidad":"unidad","precio_venta":40,"stock_minimo":0}');prod:=(data->>'id_producto')::uuid;
 PERFORM set_config('vettrack.clinic.five_product',prod::text,true);PERFORM set_config('vettrack.clinic.five_consultation',cid::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',prod,'tipo','entrada','cantidad',2,'idempotencia',gen_random_uuid(),'motivo','Early stock','numero_lote','FIVE-EARLY','fecha_caducidad',current_date+30));
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',prod,'tipo','entrada','cantidad',3,'idempotencia',gen_random_uuid(),'motivo','Later stock','numero_lote','FIVE-LATE','fecha_caducidad',current_date+90));
 FOR i IN 1..5 LOOP
  kind:=CASE WHEN i%2=1 THEN 'vacuna' ELSE 'desparasitacion' END;
  body:=jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_consulta',cid,'registro_tipo','aplicacion','origen','esta_clinica','evidencia','verificada','id_producto',prod,'cantidad',1,'idempotencia',gen_random_uuid())||CASE WHEN kind='vacuna' THEN jsonb_build_object('nombre','Physical vaccine '||i,'fecha_aplicacion','2030-01-07') ELSE jsonb_build_object('producto','Physical deworming '||i,'dosis','1 ml','fecha','2030-01-07') END;
  data:=public.vettrack_flujo_clinico(kind,body);again:=public.vettrack_flujo_clinico(kind,body);
  PERFORM pg_temp.assert_true(data->'registro'=again->'registro' AND again->>'ya_registrado'='true','five-application retry does not consume again');
 END LOOP;
 data:=public.vettrack_finalizar_consulta(cid);ord:=(data#>>'{ordenes,0,id_orden}')::uuid;
 data:=public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',ord));
 PERFORM pg_temp.assert_true((data->>'total')::numeric=650 AND jsonb_array_length(data->'productos_aplicados')=5,'five preventive movements billed exactly once: 450+5*40=650');
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT count(*)=5 AND count(DISTINCT id_movimiento)=5 FROM public.movimiento_inventario WHERE id_consulta=pg_temp.id('five_consultation')),'exactly five preventive applications have five distinct movements');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.vacunacion WHERE id_consulta=pg_temp.id('five_consultation'))=3 AND (SELECT count(*) FROM public.desparasitacion WHERE id_consulta=pg_temp.id('five_consultation'))=2,'three vaccines and two dewormings preserved');
 PERFORM pg_temp.assert_true((SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('five_product'))=0,'five applications consume five units, stock zero');
 PERFORM pg_temp.assert_true(NOT EXISTS(SELECT 1 FROM public.lote_inventario WHERE id_producto=pg_temp.id('five_product') AND cantidad_actual<>0),'five applications exhaust both FEFO lots');
 PERFORM pg_temp.assert_true((SELECT sum(-ml.cantidad) FROM public.movimiento_lote ml JOIN public.lote_inventario l USING(id_lote,id_veterinaria) JOIN public.movimiento_inventario m USING(id_movimiento,id_veterinaria) WHERE l.id_producto=pg_temp.id('five_product') AND l.numero_lote='FIVE-EARLY' AND m.tipo='uso_clinico' AND m.id_consulta=pg_temp.id('five_consultation'))=2,'two early units consumed exactly once');
END $$;
ROLLBACK;
