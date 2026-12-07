-- Clinical flow integration: run as postgres after the incremental clinical-flow migration.
-- Inserts only isolated random-UUID fixtures in new tenants; never updates existing rows.
-- No Auth API calls. Every fixture and successful write is discarded by ROLLBACK.
-- Production historical migration results must be verified separately before/after.
BEGIN;
SET LOCAL statement_timeout = '90s';
SET LOCAL lock_timeout = '5s';
CREATE FUNCTION pg_temp.assert_true(p_result boolean,p_message text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF p_result IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAILED: %',p_message; END IF; END; $$;
CREATE FUNCTION pg_temp.expect_error(p_sql text,p_states text[]) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    BEGIN EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF SQLSTATE=ANY(p_states) THEN RETURN; END IF;
        RAISE EXCEPTION 'Expected %, got %: %',p_states,SQLSTATE,SQLERRM;
    END;
    RAISE EXCEPTION 'Expected error %, statement succeeded: %',p_states,p_sql;
END; $$;
CREATE FUNCTION pg_temp.id(p_name text) RETURNS uuid LANGUAGE sql STABLE AS $$
    SELECT current_setting('vettrack.clinic.'||p_name)::uuid;
$$;
CREATE FUNCTION pg_temp.jwt(p_name text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    PERFORM set_config('request.jwt.claim.sub','',true);
    PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.id(p_name),'role','authenticated')::text,true);
END; $$;
CREATE FUNCTION pg_temp.billing(p_order uuid,p_expected text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE list_state text;detail_state text;BEGIN
 SELECT x->>'estado_cobro' INTO list_state FROM jsonb_array_elements(public.vettrack_ordenes_recepcion()) x WHERE x->>'id_orden'=p_order::text;
 detail_state:=public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',p_order))->>'estado_cobro';
 PERFORM pg_temp.assert_true(list_state=p_expected AND detail_state=p_expected,'list/detail billing agreement: '||p_expected);
END $$;
CREATE FUNCTION pg_temp.booking(p_start text DEFAULT '2030-01-07T09:00:00-08:00',p_medico text DEFAULT 'med_plain')
RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_dueno',pg_temp.id('owner'),
        'id_medico',pg_temp.id(p_medico),'fecha_inicio',p_start,'motivo','Se lastimó una pata.',
        'servicios',jsonb_build_array(pg_temp.id('xray'),pg_temp.id('dressing')),'forzar_horario',false);
$$;
-- Transaction-only fixture seed; the shared Phase 3 suite is appended below.
DO $$ DECLARE key text; user_key text; BEGIN
    FOREACH key IN ARRAY ARRAY['tenant','tenant_b','admin','admin_b','rec','med','med_plain','med_inactive','med_b','inactive',
        'equine','surgery','specialty_b','owner','owner_b','other_owner','patient','patient_b','legacy_service','service_b','legacy_cita'] LOOP
        PERFORM set_config('vettrack.clinic.'||key,gen_random_uuid()::text,true);
    END LOOP;
    INSERT INTO public.veterinaria(id_veterinaria,nombre) VALUES
        (pg_temp.id('tenant'),'Phase 3 transaction fixture A'),(pg_temp.id('tenant_b'),'Phase 3 transaction fixture B');
    FOREACH user_key IN ARRAY ARRAY['admin','admin_b','rec','med','med_plain','med_inactive','med_b','inactive'] LOOP
        -- INSERT only: collisions fail instead of updating an existing Auth user.
        INSERT INTO auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at)
        VALUES(pg_temp.id(user_key),'authenticated','authenticated',pg_temp.id(user_key)::text||'@example.invalid',
            '{}'::jsonb,'{}'::jsonb,now());
    END LOOP;
    INSERT INTO public.perfilusuario(id,nombre,rol,activo,id_veterinaria) VALUES
        (pg_temp.id('admin'),'Administrator A','admin',true,pg_temp.id('tenant')),
        (pg_temp.id('admin_b'),'Administrator B','admin',true,pg_temp.id('tenant_b')),
        (pg_temp.id('rec'),'Reception A','recepcionista',true,pg_temp.id('tenant')),
        (pg_temp.id('med'),'Doctor Equine A','medico',true,pg_temp.id('tenant')),
        (pg_temp.id('med_plain'),'Doctor Without Specialty A','medico',true,pg_temp.id('tenant')),
        (pg_temp.id('med_inactive'),'Inactive Doctor A','medico',false,pg_temp.id('tenant')),
        (pg_temp.id('med_b'),'Doctor B','medico',true,pg_temp.id('tenant_b')),
        (pg_temp.id('inactive'),'Inactive Reception A','recepcionista',false,pg_temp.id('tenant'));
    INSERT INTO public.especialidad(id_especialidad,nombre,id_veterinaria) VALUES
        (pg_temp.id('equine'),'Equinos',pg_temp.id('tenant')),
        (pg_temp.id('surgery'),'Cirugía',pg_temp.id('tenant')),
        (pg_temp.id('specialty_b'),'Dermatología B',pg_temp.id('tenant_b'));
    INSERT INTO public.medico_especialidad(id_usuario,id_especialidad,id_veterinaria) VALUES
        (pg_temp.id('med'),pg_temp.id('equine'),pg_temp.id('tenant')),
        (pg_temp.id('med'),pg_temp.id('surgery'),pg_temp.id('tenant'));
    INSERT INTO public.dueno(id_dueno,nombre,id_veterinaria) VALUES
        (pg_temp.id('owner'),'Owner A',pg_temp.id('tenant')),
        (pg_temp.id('owner_b'),'Owner B',pg_temp.id('tenant_b')),
        (pg_temp.id('other_owner'),'Other Owner A',pg_temp.id('tenant'));
    INSERT INTO public.mascota(id_mascota,nombre,id_dueno) VALUES
        (pg_temp.id('patient'),'Tornado',pg_temp.id('owner')),
        (pg_temp.id('patient_b'),'Patient B',pg_temp.id('owner_b'));
    INSERT INTO public.servicio(id_servicio,nombre,descripcion,costo,id_veterinaria) VALUES
        (pg_temp.id('legacy_service'),'Legacy-shaped consultation','Snapshot fixture',450,pg_temp.id('tenant')),
        (pg_temp.id('service_b'),'Foreign service',NULL,900,pg_temp.id('tenant_b'));
    -- This is a post-migration test fixture, not a claim about production history.
    -- Production migration preservation is checked separately using before/after data.
    INSERT INTO public.cita(id_cita,fecha,fecha_inicio,fecha_fin,estado,estado_legacy,id_mascota,id_dueno,id_servicio,id_veterinaria) VALUES
        (pg_temp.id('legacy_cita'),'2025-01-06 10:00:00','2025-01-06T10:00:00-08:00','2025-01-06T10:30:00-08:00',
            'confirmada','Confirmada',pg_temp.id('patient'),pg_temp.id('owner'),pg_temp.id('legacy_service'),pg_temp.id('tenant'));
    INSERT INTO public.cita_servicio(id_cita,id_servicio,id_veterinaria,precio_aplicado,duracion_aplicada) VALUES
        (pg_temp.id('legacy_cita'),pg_temp.id('legacy_service'),pg_temp.id('tenant'),450,30);
    RAISE NOTICE 'Isolated random-UUID fixtures created inside rollback-only transaction';
END; $$;

UPDATE auth.users SET raw_app_meta_data='{"super_admin":true}' WHERE id=pg_temp.id('med_inactive');
-- More than one history page must not hide an older event selected by its date.
INSERT INTO public.historialmedico(id_historial,id_mascota,fecha_registro,observaciones)
SELECT gen_random_uuid(),pg_temp.id('patient'),'2025-01-01'::timestamp+make_interval(mins=>n),'Evento reciente' FROM generate_series(1,205) n;
INSERT INTO public.historialmedico(id_historial,id_mascota,fecha_registro,observaciones)
VALUES(gen_random_uuid(),pg_temp.id('patient'),'2020-01-02','Evento antiguo preservado');
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;prod uuid;appointment uuid;BEGIN
 data:=public.vettrack_operacion_final('reporte',jsonb_build_object('tipo','historial','id_mascota',pg_temp.id('patient'),'desde','2020-01-02','hasta','2020-01-02'));
 PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=1 AND data->'filas'->0->>'descripcion'='Evento antiguo preservado','history date filter precedes pagination');
 PERFORM public.vettrack_operacion_final('configuracion_guardar','{"nombre":"Clínica Final A","direccion":"Domicilio profesional","correo":"clinica@example.com","telefono":"6641234567","horario":"Lunes a viernes","descripcion":"Prueba"}');
 PERFORM pg_temp.assert_true(public.vettrack_operacion_final('configuracion')->>'nombre'='Clínica Final A','settings persisted');
 PERFORM pg_temp.expect_error('SELECT public.vettrack_operacion_final(''configuracion_guardar'',''{"nombre":"Forged","id_veterinaria":"00000000-0000-0000-0000-000000000001"}'')',ARRAY['22023']);
 PERFORM public.vettrack_usuario_cedula(pg_temp.id('med_plain'),'12345678');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_usuario_cedula(%L,''12345678'')',pg_temp.id('med_inactive')),ARRAY['P0002']);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_usuario_cedula(%L,''12345678'')',pg_temp.id('med_b')),ARRAY['P0002']);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_usuario_cedula(%L,''BAD'')',pg_temp.id('med_plain')),ARRAY['22023']);
 PERFORM pg_temp.assert_true(public.vettrack_operacion_final('horarios_medicos') IS NOT NULL,'schedule selector authorized');
 UPDATE public.mascota SET especie='Perro' WHERE id_mascota=pg_temp.id('patient');
 PERFORM public.vettrack_guardar_horarios(pg_temp.id('med_plain'),'[{"dia_semana":1,"hora_inicio":"09:00","hora_fin":"17:00"}]');
 data:=public.vettrack_guardar_cita(NULL,jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_dueno',pg_temp.id('owner'),'id_medico',pg_temp.id('med_plain'),'fecha_inicio','2030-01-07T09:00:00-08:00','servicios',jsonb_build_array(pg_temp.id('legacy_service'))));
 PERFORM set_config('vettrack.clinic.payment_appointment',data->>'id_cita',true);
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Medicina para entregar","tipo_producto":"medicamento","unidad":"frasco","precio_venta":40,"stock_minimo":1,"grupo_prescripcion":"III"}');prod:=(data->>'id_producto')::uuid;
 PERFORM set_config('vettrack.clinic.payment_product',prod::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',prod,'tipo','entrada','cantidad',5,'idempotencia',gen_random_uuid(),'motivo','Stock','numero_lote','PAY','fecha_caducidad',(now() AT TIME ZONE 'America/Tijuana')::date+90));
 data:=public.vettrack_operacion_final('metodos_pago');PERFORM set_config('vettrack.clinic.payment_method',data->0->>'id_metodopago',true);
END $$;
RESET ROLE;

SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;body jsonb;cid uuid;key uuid:=gen_random_uuid();study uuid;vax uuid;rx jsonb;BEGIN
 data:=public.vettrack_iniciar_consulta(pg_temp.id('payment_appointment'));cid:=(data#>>'{consulta,id_consulta}')::uuid;PERFORM set_config('vettrack.clinic.payment_consultation',cid::text,true);
 data:=public.vettrack_flujo_clinico('vacuna',jsonb_build_object('id_mascota',pg_temp.id('patient'),'registro_tipo','antecedente','origen','cartilla','evidencia','verificada','nombre','Antecedente sin consulta','fecha_aplicacion','2020-01-02','idempotencia',key));
 vax:=(data#>>'{registro,id_vacuna}')::uuid;PERFORM set_config('vettrack.clinic.antecedent',vax::text,true);
 PERFORM pg_temp.assert_true(data#>>'{registro,id_consulta}' IS NULL AND data#>>'{registro,id_movimiento}' IS NULL,'antecedent has no fictitious consultation, movement or bill');
 data:=public.vettrack_flujo_clinico('vacuna',jsonb_build_object('id_mascota',pg_temp.id('patient'),'registro_tipo','antecedente','origen','cartilla','evidencia','verificada','nombre','Antecedente sin consulta','fecha_aplicacion','2020-01-02','idempotencia',key));
 PERFORM pg_temp.assert_true(data->>'ya_registrado'='true' AND (data#>>'{registro,id_vacuna}')::uuid=vax,'preventive retry keeps one clinical row');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_flujo_clinico(''vacuna'',%L)',jsonb_build_object('id_mascota',pg_temp.id('patient_b'),'registro_tipo','antecedente','origen','propietario','evidencia','referida','nombre','Foreign','fecha_aplicacion','2020-01-02','idempotencia',gen_random_uuid())::text),ARRAY['P0002']);
 body:=jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_consulta',cid,'registro_tipo','aplicacion','origen','esta_clinica','evidencia','verificada','nombre','Aplicada con FEFO','fecha_aplicacion','2030-01-07','id_producto',pg_temp.id('payment_product'),'cantidad',1,'idempotencia',gen_random_uuid());
 data:=public.vettrack_flujo_clinico('vacuna',body);PERFORM set_config('vettrack.clinic.application',data#>>'{registro,id_vacuna}',true);
 PERFORM pg_temp.assert_true(data#>>'{registro,id_movimiento}' IS NOT NULL,'application has actual movement');
 data:=public.vettrack_flujo_clinico('vacuna',body);PERFORM pg_temp.assert_true(data->>'ya_registrado'='true','application retry does not duplicate clinical or stock event');
 body:=jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_consulta',cid,'registro_tipo','aplicacion','origen','esta_clinica','evidencia','verificada','producto','Preventivo aplicado','dosis','1 tableta','fecha','2030-01-07','id_producto',pg_temp.id('payment_product'),'cantidad',1,'idempotencia',gen_random_uuid());
 PERFORM public.vettrack_flujo_clinico('desparasitacion',body);
 body:=body||jsonb_build_object('idempotencia',gen_random_uuid(),'cantidad',999);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_flujo_clinico(''desparasitacion'',%L)',body::text),ARRAY['23514']);
 data:=public.vettrack_flujo_clinico('estudio',jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_consulta',cid,'tipo','radiografia','nombre','Solicitud original','indicacion','Valorar lesión','fecha_solicitud','2030-01-07','estado','solicitado','origen','esta_clinica','idempotencia',gen_random_uuid()));
 study:=(data#>>'{registro,id_estudio}')::uuid;PERFORM set_config('vettrack.clinic.study',study::text,true);
 PERFORM pg_temp.assert_true(data#>>'{registro,fecha}' IS NULL AND data#>>'{registro,resultado}' IS NULL,'requested study needs neither result nor performed date');
 PERFORM public.vettrack_guardar_registro_clinico(cid,'diagnostico','{"tipo":"presuntivo","descripcion":"Primero íntegro"}');
 PERFORM public.vettrack_guardar_registro_clinico(cid,'diagnostico','{"tipo":"definitivo","descripcion":"Segundo íntegro"}');
 PERFORM public.vettrack_guardar_registro_clinico(cid,'tratamiento','{"descripcion":"Tratamiento íntegro","indicaciones":"Cuidado completo","duracion":"5 días"}');
 rx:=jsonb_build_object('nombre_medicamento','Medicina para entregar','id_producto',pg_temp.id('payment_product'),'dosis','1 tableta','frecuencia','Cada 12 horas','duracion','5 días','via_administracion','Oral','cantidad',1,'grupo_prescripcion','III','entregar',true,'indicaciones','Con alimento');
 data:=public.vettrack_guardar_registro_clinico(cid,'receta',jsonb_build_object('indicaciones','Histórico conservar','detalles',jsonb_build_array(rx)));
 data:=public.vettrack_guardar_registro_clinico(cid,'receta',jsonb_build_object('detalles',jsonb_build_array(rx,rx||jsonb_build_object('nombre_medicamento','Externo no vinculado','id_producto',NULL))));
 PERFORM pg_temp.assert_true(data#>>'{receta,indicaciones}'='Histórico conservar','omitted recipe header never erases historical instructions');
 PERFORM set_config('vettrack.clinic.payment_detail',(SELECT d->>'id_detalle' FROM jsonb_array_elements(data#>'{receta,detalles}') d WHERE d->>'id_producto' IS NOT NULL),true);PERFORM set_config('vettrack.clinic.decline_detail',(SELECT d->>'id_detalle' FROM jsonb_array_elements(data#>'{receta,detalles}') d WHERE d->>'id_producto' IS NULL),true);
 data:=public.vettrack_finalizar_consulta(cid);PERFORM set_config('vettrack.clinic.payment_order',data#>>'{ordenes,0,id_orden}',true);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_reabrir_consulta(%L,''Cambio'')',cid),ARRAY['23514']);
 data:=public.vettrack_flujo_clinico('estudio',jsonb_build_object('id',study,'id_mascota',pg_temp.id('patient'),'id_consulta',cid,'tipo','radiografia','nombre','Solicitud original','estado','finalizado','origen','esta_clinica','fecha','2030-01-09','resultado','Resultado íntegro recibido después del cierre'));
 PERFORM pg_temp.assert_true((data#>>'{registro,id_estudio}')::uuid=study AND data#>>'{registro,fecha_solicitud}'='2030-01-07' AND data#>>'{registro,solicitado_por}'=pg_temp.id('admin')::text AND jsonb_array_length(data#>'{registro,auditoria}')=1,'complete SAME study after closure, preserving request actor and audit');
 data:=public.vettrack_flujo_clinico('estudio',jsonb_build_object('id_mascota',pg_temp.id('patient'),'tipo','laboratorio','nombre','Resultado externo','estado','finalizado','origen','externo','fecha','2020-01-02','resultado','Original externo','idempotencia',gen_random_uuid()));
 PERFORM pg_temp.assert_true(data#>>'{registro,id_consulta}' IS NULL,'external result without fictitious consultation');
END $$;RESET ROLE;
SELECT pg_temp.jwt('med_plain');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 PERFORM pg_temp.expect_error('SELECT public.vettrack_operacion_final(''pago_registrar'',''{}'')',ARRAY['42501']);
 data:=public.vettrack_flujo_clinico('estudio',jsonb_build_object('id',pg_temp.id('study'),'id_mascota',pg_temp.id('patient'),'id_consulta',pg_temp.id('payment_consultation'),'tipo','radiografia','nombre','Solicitud original','estado','finalizado','origen','esta_clinica','fecha','2030-01-09','resultado','Resultado revisado por el médico asignado'));
 PERFORM pg_temp.assert_true(data#>>'{registro,id_consulta}'=pg_temp.id('payment_consultation')::text AND data#>>'{registro,solicitado_por}'=pg_temp.id('admin')::text AND data#>>'{registro,auditoria,-1,usuario}'=pg_temp.id('med_plain')::text,'assigned physician can review original result after closure, preserving request and auditing editor');
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('payment_product'))=3,'two actual applications only; insufficient stock rolls back');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.movimiento_inventario WHERE id_consulta=pg_temp.id('payment_consultation'))=2,'application idempotence and atomic failed transaction');
 PERFORM pg_temp.assert_true(NOT EXISTS(SELECT 1 FROM public.movimiento_inventario WHERE id_consulta=pg_temp.id('payment_consultation') AND (precio_unitario_aplicado<>40 OR nombre_producto_aplicado IS NULL)),'physical use freezes price and name');
 PERFORM pg_temp.assert_true((SELECT contenido->>'pdf_version' FROM public.documento_clinico WHERE id_consulta=pg_temp.id('payment_consultation'))=CASE WHEN to_regprocedure('public.vettrack_comercio(text,jsonb)') IS NOT NULL THEN '6' ELSE '5' END,'one immutable current-version note');
END $$;
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;body jsonb;first_resolution jsonb;i integer;BEGIN
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_expediente(%L)',pg_temp.id('patient')),ARRAY['42501']);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_flujo_clinico(''vacuna'',%L)',jsonb_build_object('id_mascota',pg_temp.id('patient'),'registro_tipo','antecedente','origen','propietario','evidencia','referida','nombre','Denied','fecha_aplicacion','2020-01-02','idempotencia',gen_random_uuid())::text),ARRAY['42501']);
 data:=public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',pg_temp.id('payment_order')));
 PERFORM pg_temp.assert_true((data->>'total')::numeric=530 AND (data->>'entregas_pendientes')::int=2 AND jsonb_array_length(data->'productos_aplicados')=2,'physical consumption is billed, requested linked and external lines pending');
 body:=jsonb_build_object('id_orden',pg_temp.id('payment_order'),'id_detalle',pg_temp.id('decline_detail'),'motivo','otro');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_inventario(''receta_no_entregar'',%L)',body::text),ARRAY['22023']);
 PERFORM pg_temp.billing(pg_temp.id('payment_order'),'pendiente');
 body:=body||jsonb_build_object('detalle','Compra externa');
 FOR i IN 1..2 LOOP
  data:=public.vettrack_inventario('receta_no_entregar',body);
  PERFORM pg_temp.assert_true(data->>'estado_entrega'='no_entregada' AND NOT (data ?| ARRAY['prescripcion_snapshot','dosis','frecuencia','duracion','indicaciones']) AND (SELECT count(*) FROM jsonb_object_keys(data))=8,'reception receives ONLY administrative resolution, creation and retry');
  IF i=1 THEN first_resolution:=data;ELSE PERFORM pg_temp.assert_true(data=first_resolution,'creation and retry return exactly the same administrative DTO');END IF;
 END LOOP;
 PERFORM pg_temp.billing(pg_temp.id('payment_order'),'pendiente');
 PERFORM public.vettrack_inventario('receta_entregar',jsonb_build_object('id_orden',pg_temp.id('payment_order'),'id_detalle',pg_temp.id('payment_detail')));
 PERFORM public.vettrack_inventario('receta_entregar',jsonb_build_object('id_orden',pg_temp.id('payment_order'),'id_detalle',pg_temp.id('payment_detail')));
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_inventario(''receta_no_entregar'',%L)',jsonb_build_object('id_orden',pg_temp.id('payment_order'),'id_detalle',pg_temp.id('payment_detail'),'motivo','sin_existencia')::text),ARRAY['23514']);
 data:=public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',pg_temp.id('payment_order')));
 PERFORM pg_temp.assert_true((data->>'total')::numeric=570 AND (data->>'entregas_pendientes')::int=0,'declined line excluded; delivered and consumed items billed exactly once');
 PERFORM pg_temp.billing(pg_temp.id('payment_order'),'lista_para_pago');
 PERFORM public.vettrack_procesar_orden_recepcion(pg_temp.id('payment_order'));
 PERFORM pg_temp.billing(pg_temp.id('payment_order'),'lista_para_pago');
 PERFORM pg_temp.assert_true(public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',pg_temp.id('payment_order')))->'pago'='null'::jsonb,'processed is not paid');
END $$;RESET ROLE;
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
SELECT public.vettrack_operacion_final('configuracion_guardar','{"nombre":"Clínica final","tipo_cambio_caja":20}');
RESET ROLE;
SELECT set_config('vettrack.clinic.cash_method',(SELECT id_metodopago::text FROM public.metododepago WHERE lower(tipo)='efectivo'),true);
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;again jsonb;body jsonb;BEGIN
 body:=jsonb_build_object('id_orden',pg_temp.id('payment_order'),'id_metodopago',pg_temp.id('cash_method'),'moneda_recibida','USD','monto_recibido',20);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_operacion_final(''pago_registrar'',%L)',body::text),ARRAY['23514']);
 body:=body||jsonb_build_object('monto_recibido',30);data:=public.vettrack_operacion_final('pago_registrar',body);PERFORM set_config('vettrack.clinic.payment_id',data->>'id_pago',true);
 again:=public.vettrack_operacion_final('pago_registrar',body);
 PERFORM pg_temp.billing(pg_temp.id('payment_order'),'pagada');
 PERFORM pg_temp.assert_true((data->>'monto')::numeric=570 AND data#>>'{caja,cambio_mxn}'='30.00' AND again->>'id_pago'=data->>'id_pago','USD payment authoritative total, MXN change and idempotent retry');
 data:=public.vettrack_operacion_final('recibo',jsonb_build_object('id_pago',pg_temp.id('payment_id')));
 PERFORM pg_temp.assert_true(data->>'receipt_version'='1' AND data#>>'{caja,tipo_cambio}'='20.0000' AND data->>'metodo_pago'='Efectivo','receipt uses frozen method/cash snapshot');
END $$;RESET ROLE;
UPDATE public.veterinaria SET tipo_cambio_caja=99 WHERE id_veterinaria=pg_temp.id('tenant');UPDATE public.producto SET precio_venta=999 WHERE id_producto=pg_temp.id('payment_product');
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',pg_temp.id('payment_order')));
 PERFORM pg_temp.assert_true((data->>'total')::numeric=570 AND data#>>'{pago,caja,tipo_cambio}'='20.0000','historical payment unchanged by price and rate changes');
END $$;RESET ROLE;
SELECT pg_temp.jwt('admin_b');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_operacion_final(''recibo'',%L)',jsonb_build_object('id_pago',pg_temp.id('payment_id'))::text),ARRAY['P0002']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_inventario(''receta_no_entregar'',%L)',jsonb_build_object('id_orden',pg_temp.id('payment_order'),'id_detalle',pg_temp.id('payment_detail'),'motivo','sin_existencia')::text),ARRAY['42501']);
RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT prescripcion_snapshot ?& ARRAY['dosis','frecuencia','duracion','indicaciones'] FROM public.resolucion_entrega WHERE id_orden=pg_temp.id('payment_order')),'full internal prescription snapshot is preserved');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.resolucion_entrega WHERE id_orden=pg_temp.id('payment_order'))=1,'one audited no-delivery event');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.movimiento_inventario WHERE id_consulta=pg_temp.id('payment_consultation'))=3,'decline creates no movement and retry does not redeliver');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.pago WHERE id_orden=pg_temp.id('payment_order'))=1,'one payment');
 PERFORM pg_temp.assert_true(NOT has_table_privilege('authenticated','public.resolucion_entrega','INSERT') AND NOT has_function_privilege('anon','public.vettrack_flujo_clinico(text,jsonb)','EXECUTE') AND NOT has_function_privilege('authenticated','private.inv_api_before_clinical_flow(text,jsonb)','EXECUTE'),'no direct writes or old dispatcher bypass');
END $$;

SELECT 'FLOW_DOCUMENT:'||to_jsonb(d)::text FROM public.documento_clinico d WHERE id_consulta=pg_temp.id('payment_consultation');
-- Private evidence on an antecedent: parent/tenant binding and deletion guards.
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE file jsonb;BEGIN
 file:=public.vettrack_plataforma('archivo_preparar',jsonb_build_object('categoria','vacunas','contexto_id',pg_temp.id('antecedent'),'nombre','cartilla.pdf','mime','application/pdf','tamano',200));PERFORM set_config('vettrack.clinic.evidence_file',file->>'id_archivo',true);
 PERFORM pg_temp.assert_true(public.vettrack_plataforma('archivo',jsonb_build_object('id',file->>'id_archivo'))->>'estado'='pendiente','uploader resolves only its authorized pending evidence');
END $$;RESET ROLE;
UPDATE public.archivo_clinica SET estado='listo' WHERE id_archivo=pg_temp.id('evidence_file');
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE body jsonb;BEGIN
 SELECT solicitud||jsonb_build_object('id',id_vacuna,'archivo_adjunto',pg_temp.id('evidence_file')) INTO body FROM public.vacunacion WHERE id_vacuna=pg_temp.id('antecedent');
 PERFORM public.vettrack_flujo_clinico('vacuna',body);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_plataforma(''archivo_borrar'',%L)',jsonb_build_object('id',pg_temp.id('evidence_file'))::text),ARRAY['23514']);
 body:=body||jsonb_build_object('archivo_adjunto',NULL);PERFORM public.vettrack_flujo_clinico('vacuna',body);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_plataforma(''archivo_borrar'',%L)',jsonb_build_object('id',pg_temp.id('evidence_file'))::text),ARRAY['23514']);
END $$;RESET ROLE;
SELECT pg_temp.jwt('admin_b');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_plataforma(''archivo'',%L)',jsonb_build_object('id',pg_temp.id('evidence_file'))::text),ARRAY['P0002']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_plataforma(''archivo_preparar'',%L)',jsonb_build_object('categoria','vacunas','contexto_id',pg_temp.id('antecedent'),'nombre','foreign.pdf','mime','application/pdf','tamano',200)::text),ARRAY['42501']);
RESET ROLE;
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_plataforma(''archivo'',%L)',jsonb_build_object('id',pg_temp.id('evidence_file'))::text),ARRAY['P0002']);
RESET ROLE;
-- A second real local consultation exercises MXN and zero pending deliveries.
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;cid uuid;ord uuid;BEGIN
 data:=public.vettrack_guardar_cita(NULL,jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_dueno',pg_temp.id('owner'),'id_medico',pg_temp.id('med_plain'),'fecha_inicio','2030-01-07T10:00:00-08:00','servicios',jsonb_build_array(pg_temp.id('legacy_service'))));
 data:=public.vettrack_iniciar_consulta((data->>'id_cita')::uuid);cid:=(data#>>'{consulta,id_consulta}')::uuid;
 data:=public.vettrack_finalizar_consulta(cid);ord:=(data#>>'{ordenes,0,id_orden}')::uuid;
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_operacion_final(''pago_registrar'',%L)',jsonb_build_object('id_orden',ord,'id_metodopago',pg_temp.id('cash_method'),'moneda_recibida','MXN','monto_recibido',449.99)::text),ARRAY['23514']);
 data:=public.vettrack_operacion_final('pago_registrar',jsonb_build_object('id_orden',ord,'id_metodopago',pg_temp.id('cash_method'),'moneda_recibida','MXN','monto_recibido',500));
 PERFORM pg_temp.assert_true(data#>>'{caja,cambio_mxn}'='50.00' AND data#>>'{caja,tipo_cambio}'='1','MXN exact change ignores USD clinic rate');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_reabrir_consulta(%L,''Paid no physical consumption'')',cid),ARRAY['23514']);
END $$;RESET ROLE;
SELECT pg_temp.jwt('inactive');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_flujo_clinico(''estudio'',%L)',jsonb_build_object('id_mascota',pg_temp.id('patient'),'tipo','otro','nombre','Denied','estado','finalizado','origen','externo','fecha','2020-01-01','resultado','Denied','idempotencia',gen_random_uuid())::text),ARRAY['42501']);
RESET ROLE;
SELECT pg_temp.jwt('med_inactive');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error('SELECT public.vettrack_operacion_final(''recibo'',''{}'')',ARRAY['42501']);
RESET ROLE;
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
SELECT 'FLOW_RECEIPT:'||public.vettrack_operacion_final('recibo',jsonb_build_object('id_pago',pg_temp.id('payment_id')))::text;
RESET ROLE;
ROLLBACK;
