-- Disposable local fixtures only. No production connection, always ROLLBACK.
\ir fixtures/clinical_flow_setup.sql
SELECT set_config('vettrack.clinic.card',(SELECT id_metodopago::text FROM public.metododepago WHERE lower(tipo)='tarjeta'),true);
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;cid uuid;p uuid;key uuid;BEGIN
 data:=public.vettrack_iniciar_consulta(pg_temp.id('payment_appointment'));cid:=(data#>>'{consulta,id_consulta}')::uuid;PERFORM set_config('vettrack.clinic.commerce_consultation',cid::text,true);
 PERFORM public.vettrack_guardar_consulta(cid,'{"motivo_consulta":"EXCLUDED_REASON","anamnesis":"EXCLUDED_ANAMNESIS","exploracion_fisica":"EXCLUDED_EXAM","observaciones":"EXCLUDED_OBSERVATIONS","pronostico":"EXCLUDED_PROGNOSIS","indicaciones":"Cuidados completos registrados para casa.","peso":12,"temperatura":39.5,"frecuencia_cardiaca":120,"frecuencia_respiratoria":30,"trc":"2","proxima_cita":"2030-01-14"}');
 PERFORM public.vettrack_guardar_registro_clinico(cid,'diagnostico','{"tipo":"definitivo","descripcion":"Diagnóstico completo registrado"}');
 PERFORM public.vettrack_guardar_registro_clinico(cid,'tratamiento','{"descripcion":"EXCLUDED_TREATMENT","indicaciones":"EXCLUDED_TREATMENT_DIRECTIONS"}');
 data:=public.vettrack_flujo_clinico('estudio',jsonb_build_object('id_mascota',pg_temp.id('patient'),'id_consulta',cid,'idempotencia',gen_random_uuid(),'tipo','laboratorio','nombre','EXCLUDED_STUDY','estado','solicitado','origen','esta_clinica','indicacion','EXCLUDED_STUDY_REASON','fecha_solicitud','2030-01-07'));PERFORM set_config('vettrack.clinic.commerce_study',data#>>'{registro,id_estudio}',true);
 data:=public.vettrack_flujo_clinico('vacuna',jsonb_build_object('captura_tipo','antecedente','id_mascota',pg_temp.id('patient'),'idempotencia',gen_random_uuid(),'nombre','Vacuna anterior sin fecha'));
 PERFORM pg_temp.assert_true(data#>>'{registro,registro_tipo}'='antecedente' AND data#>>'{registro,id_consulta}' IS NULL AND data#>>'{registro,fecha_aplicacion}' IS NULL,'historical vaccination has optional date and no invented consultation');
 data:=public.vettrack_flujo_clinico('desparasitacion',jsonb_build_object('captura_tipo','antecedente','id_mascota',pg_temp.id('patient'),'idempotencia',gen_random_uuid(),'producto','Desparasitación anterior sin fecha/dosis'));
 PERFORM pg_temp.assert_true(data#>>'{registro,id_consulta}' IS NULL AND data#>>'{registro,fecha}' IS NULL AND data#>>'{registro,dosis}' IS NULL,'historical deworming requires neither date nor dose');
 data:=public.vettrack_flujo_clinico('vacuna',jsonb_build_object('captura_tipo','propietario','id_consulta',cid,'id_mascota',pg_temp.id('patient'),'idempotencia',gen_random_uuid(),'nombre','Vacuna del propietario','fecha_aplicacion','2030-01-07'));
 PERFORM pg_temp.assert_true(data#>>'{registro,registro_tipo}'='aplicacion' AND data#>>'{registro,origen}'='propietario' AND data#>>'{registro,id_movimiento}' IS NULL,'owner supplied vaccine is current without clinic inventory');
 data:=public.vettrack_flujo_clinico('desparasitacion',jsonb_build_object('captura_tipo','propietario','id_consulta',cid,'id_mascota',pg_temp.id('patient'),'idempotencia',gen_random_uuid(),'producto','Producto del propietario','fecha','2030-01-07'));
 PERFORM pg_temp.assert_true(data#>>'{registro,registro_tipo}'='aplicacion' AND data#>>'{registro,id_movimiento}' IS NULL,'owner supplied deworming is current without clinic inventory');
 data:=public.vettrack_flujo_clinico('vacuna',jsonb_build_object('captura_tipo','clinica','id_consulta',cid,'id_mascota',pg_temp.id('patient'),'idempotencia',gen_random_uuid(),'id_producto',pg_temp.id('payment_product'),'cantidad',1,'nombre','Vacuna interna','fecha_aplicacion','2030-01-07'));
 PERFORM pg_temp.assert_true(data#>>'{registro,id_movimiento}' IS NOT NULL,'clinic vaccine consumes stock');
 data:=public.vettrack_flujo_clinico('desparasitacion',jsonb_build_object('captura_tipo','clinica','id_consulta',cid,'id_mascota',pg_temp.id('patient'),'idempotencia',gen_random_uuid(),'id_producto',pg_temp.id('payment_product'),'cantidad',1,'producto','Desparasitación interna','fecha','2030-01-07'));
 PERFORM pg_temp.assert_true(data#>>'{registro,id_movimiento}' IS NOT NULL,'clinic deworming consumes stock');
 PERFORM public.vettrack_inventario('uso_clinico',jsonb_build_object('id_consulta',cid,'id_producto',pg_temp.id('payment_product'),'cantidad',1,'idempotencia',gen_random_uuid(),'motivo','Motivo de uso / aplicación'));
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Croquetas","tipo_producto":"venta_libre","unidad":"bolsa","precio_venta":850,"stock_minimo":1,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.food',p::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','entrada','cantidad',5,'idempotencia',gen_random_uuid(),'motivo','Stock fixture','numero_lote','FOOD','fecha_caducidad',current_date+90));
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Juguete","tipo_producto":"venta_libre","unidad":"pieza","precio_venta":120,"stock_minimo":1,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.toy',p::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','entrada','cantidad',20,'idempotencia',gen_random_uuid(),'motivo','Stock fixture'));
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Gasas vendibles","tipo_producto":"insumo","unidad":"paquete","precio_venta":25,"stock_minimo":1,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.gauze',p::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','entrada','cantidad',20,'idempotencia',gen_random_uuid(),'motivo','Stock fixture'));
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Solo interno","tipo_producto":"insumo","unidad":"unidad","precio_venta":10,"stock_minimo":1,"venta_habilitada":false}');PERFORM set_config('vettrack.clinic.internal',data->>'id_producto',true);
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Medicamento con receta","tipo_producto":"medicamento","unidad":"caja","precio_venta":100,"stock_minimo":1,"grupo_prescripcion":"II","requiere_receta":true,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.controlled',p::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','entrada','cantidad',4,'idempotencia',gen_random_uuid(),'motivo','Stock fixture','numero_lote','CONTROL','fecha_caducidad',current_date+60));
 data:=public.vettrack_guardar_registro_clinico(cid,'receta',jsonb_build_object('detalles',jsonb_build_array(jsonb_build_object('id_producto',p,'nombre_medicamento','Medicamento con receta','dosis','1 tableta','frecuencia','Cada 24 horas','duracion','3 días','via_administracion','Oral','cantidad',1,'grupo_prescripcion','II','entregar',true,'indicaciones','Administrar con alimento'))));PERFORM set_config('vettrack.clinic.commerce_rx',data#>>'{receta,detalles,0,id_detalle}',true);
 data:=public.vettrack_finalizar_consulta(cid);PERFORM set_config('vettrack.clinic.commerce_order',data#>>'{ordenes,0,id_orden}',true);
 data:=public.vettrack_flujo_clinico('estudio',jsonb_build_object('id',pg_temp.id('commerce_study'),'id_mascota',pg_temp.id('patient'),'id_consulta',cid,'tipo','laboratorio','nombre','EXCLUDED_STUDY','estado','finalizado','origen','esta_clinica','fecha','2030-01-08','resultado','EXCLUDED_STUDY_RESULT'));
 PERFORM pg_temp.assert_true((data#>>'{registro,id_estudio}')::uuid=pg_temp.id('commerce_study') AND data#>>'{registro,estado}'='finalizado','study completes same original row after closure');
 PERFORM pg_temp.assert_true(public.vettrack_comercio('catalogo','{}') IS NOT NULL,'commerce catalog exists');
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('payment_product'))=2,'two internal preventives and one generic clinical use consume inventory');
 PERFORM pg_temp.assert_true((SELECT contenido->>'pdf_version' FROM public.documento_clinico WHERE id_consulta=pg_temp.id('commerce_consultation') AND tipo='nota_consulta')='6','future note version six, previous documents unchanged');
END $$;
-- Concurrency fixture boundary: all later writes still belong to this rollback suite.
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;body jsonb;again jsonb;BEGIN
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('controlled'),'cantidad',1)))::text),ARRAY['23514']);
 body:=jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('food'),'cantidad',1),jsonb_build_object('id_producto',pg_temp.id('toy'),'cantidad',2)));
 data:=public.vettrack_comercio('confirmar',body);again:=public.vettrack_comercio('confirmar',body);
 PERFORM pg_temp.assert_true((data->>'monto')::numeric=1090 AND data->>'id_pago'=again->>'id_pago','standalone sale totals and retries are authoritative');
 PERFORM set_config('vettrack.clinic.pos_sale',data->>'id_venta',true);PERFORM set_config('vettrack.clinic.pos_payment',data->>'id_pago',true);
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT id_cita IS NULL FROM public.pago WHERE id_pago=pg_temp.id('pos_payment')),'standalone payment needs no appointment');
 PERFORM pg_temp.assert_true((SELECT id_dueno IS NULL AND id_orden IS NULL AND id_venta=pg_temp.id('pos_sale') FROM public.pago WHERE id_pago=pg_temp.id('pos_payment')),'standalone payment creates no owner/order fiction');
 PERFORM pg_temp.assert_true((SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('food'))=4 AND (SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('toy'))=18,'standalone physical stock exact');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.movimiento_inventario WHERE referencia=pg_temp.id('pos_sale')::text)=2 AND (SELECT count(*) FROM public.pago WHERE id_venta=pg_temp.id('pos_sale'))=1,'sale retry has one payment and one movement per product');
END $$;
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;body jsonb;again jsonb;BEGIN
 body:=jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('internal'),'cantidad',1)));
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',body::text),ARRAY['23514']);
 body:=jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('controlled'),'cantidad',1,'id_orden_receta',pg_temp.id('commerce_order'),'id_receta_detalle',pg_temp.id('commerce_rx'))));
 data:=public.vettrack_comercio('confirmar',body);again:=public.vettrack_comercio('confirmar',body);
 PERFORM pg_temp.assert_true((data->>'monto')::numeric=100 AND data->>'id_pago'=again->>'id_pago','valid internal prescription can be paid once in POS');
 PERFORM set_config('vettrack.clinic.rx_sale',data->>'id_venta',true);
 data:=public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',pg_temp.id('commerce_order')));
 PERFORM pg_temp.assert_true((data->>'total')::numeric=570 AND (data->>'entregas_pendientes')::int=0 AND data#>>'{productos,0,estado_entrega}'='entregada' AND (data#>>'{productos,0,subtotal}')::numeric=0 AND data#>>'{productos,0,cobrado_en_venta}'=pg_temp.id('rx_sale')::text,'prescription paid in POS resolves its original order WITHOUT duplicate charge');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',(body||jsonb_build_object('idempotencia',gen_random_uuid()))::text),ARRAY['23505','23514']);
 data:=public.vettrack_comercio('orden_producto',jsonb_build_object('id_orden',pg_temp.id('commerce_order'),'id_producto',pg_temp.id('food'),'cantidad',1));
 data:=public.vettrack_comercio('orden_producto',jsonb_build_object('id_orden',pg_temp.id('commerce_order'),'id_producto',pg_temp.id('toy'),'cantidad',1));
 data:=public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',pg_temp.id('commerce_order')));
 PERFORM pg_temp.assert_true((data->>'total')::numeric=1540 AND jsonb_array_length(data->'productos_adicionales')=2,'order total includes services, physical clinical use and two additional products');
 PERFORM public.vettrack_comercio('orden_producto',jsonb_build_object('id_orden',pg_temp.id('commerce_order'),'id_producto',pg_temp.id('food'),'cantidad',0));
 data:=public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',pg_temp.id('commerce_order')));
 PERFORM pg_temp.assert_true((data->>'total')::numeric=690,'removing an additional item updates authoritative total');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''orden_producto'',%L)',jsonb_build_object('id_orden',pg_temp.id('commerce_order'),'id_producto',pg_temp.id('food'),'cantidad',999)::text),ARRAY['23514']);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''orden_producto'',%L)',jsonb_build_object('id_orden',pg_temp.id('commerce_order'),'id_producto',pg_temp.id('controlled'),'cantidad',1)::text),ARRAY['23514']);
 PERFORM public.vettrack_comercio('orden_producto',jsonb_build_object('id_orden',pg_temp.id('commerce_order'),'id_producto',pg_temp.id('food'),'cantidad',1));
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.movimiento_inventario WHERE referencia IN (SELECT id_venta::text FROM public.venta_preparada WHERE id_orden=pg_temp.id('commerce_order')))=0,'quoting additional products does not move stock');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.movimiento_inventario WHERE id_receta_detalle=pg_temp.id('commerce_rx'))=1,'one controlled physical delivery');
END $$;
SELECT set_config('vettrack.clinic.cash',(SELECT id_metodopago::text FROM public.metododepago WHERE lower(tipo)='efectivo'),true);
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
DO $$ DECLARE body jsonb;data jsonb;again jsonb;BEGIN
 body:=jsonb_build_object('id_orden',pg_temp.id('commerce_order'),'id_metodopago',pg_temp.id('cash'),'moneda_recibida','MXN','monto_recibido',1539.99);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_operacion_final(''pago_registrar'',%L)',body::text),ARRAY['23514']);
 body:=body||jsonb_build_object('monto_recibido',2000);data:=public.vettrack_operacion_final('pago_registrar',body);again:=public.vettrack_operacion_final('pago_registrar',body);
 PERFORM set_config('vettrack.clinic.order_payment',data->>'id_pago',true);
 PERFORM pg_temp.assert_true((data->>'monto')::numeric=1540 AND (data#>>'{caja,cambio_mxn}')::numeric=460 AND data->>'id_pago'=again->>'id_pago','order MXN payment consumes extras atomically once and gives change');
 data:=public.vettrack_operacion_final('recibo',jsonb_build_object('id_pago',pg_temp.id('order_payment')));
 PERFORM pg_temp.assert_true(jsonb_array_length(data->'productos_adicionales')=2 AND jsonb_array_length(data->'productos_aplicados')=3,'receipt freezes extras, physical use and services');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''orden_producto'',%L)',jsonb_build_object('id_orden',pg_temp.id('commerce_order'),'id_producto',pg_temp.id('food'),'cantidad',0)::text),ARRAY['23514']);
 body:=jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('cash'),'moneda_recibida','USD','monto_recibido',3,'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('gauze'),'cantidad',2)));
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',body::text),ARRAY['23514']);
 PERFORM pg_temp.expect_error('SELECT public.vettrack_operacion_final(''configuracion_guardar'',''{"nombre":"Unauthorized","tipo_cambio_caja":1}'')',ARRAY['42501']);
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('food'))=3 AND (SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('toy'))=17,'underpayment rolls back physical fulfillment; valid retry consumes exactly once');
 PERFORM pg_temp.assert_true((SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('gauze'))=20,'missing USD rate never consumes stock');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.pago WHERE id_orden=pg_temp.id('commerce_order'))=1,'one order payment');
END $$;
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
SELECT public.vettrack_operacion_final('configuracion_guardar','{"nombre":"Commerce fixture","tipo_cambio_caja":20}');
RESET ROLE;
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
DO $$ DECLARE body jsonb;data jsonb;again jsonb;BEGIN
 body:=jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('cash'),'moneda_recibida','USD','monto_recibido',3,'cliente_nombre','Cliente opcional','detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('gauze'),'cantidad',2)));
 data:=public.vettrack_comercio('confirmar',body);again:=public.vettrack_comercio('confirmar',body);PERFORM set_config('vettrack.clinic.usd_payment',data->>'id_pago',true);
 PERFORM pg_temp.assert_true((data->>'monto')::numeric=50 AND (data#>>'{caja,cambio_mxn}')::numeric=10 AND data->>'id_pago'=again->>'id_pago','standalone USD amount, change and idempotence');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',(body||jsonb_build_object('monto_recibido',4))::text),ARRAY['23514']);
END $$;RESET ROLE;
UPDATE public.producto SET precio_venta=999 WHERE id_producto IN (pg_temp.id('food'),pg_temp.id('gauze'));
UPDATE public.veterinaria SET tipo_cambio_caja=30 WHERE id_veterinaria=pg_temp.id('tenant');
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_operacion_final('recibo',jsonb_build_object('id_pago',pg_temp.id('usd_payment')));
 PERFORM pg_temp.assert_true((data->>'monto')::numeric=50 AND (data#>>'{caja,tipo_cambio}')::numeric=20 AND (data#>>'{productos_adicionales,0,precio_unitario}')::numeric=25,'standalone receipt freezes cash rate and product price');
 data:=public.vettrack_operacion_final('orden_pago',jsonb_build_object('id_orden',pg_temp.id('commerce_order')));
 PERFORM pg_temp.assert_true((data->>'total')::numeric=1540,'paid order never recalculates current catalog');
END $$;RESET ROLE;

-- Defaults and individual overrides use the existing effective-permission engine.
SELECT pg_temp.jwt('med_plain');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error('SELECT public.vettrack_comercio(''confirmar'',''{}'')',ARRAY['42501']);
SELECT pg_temp.expect_error('SELECT public.vettrack_inventario(''producto_guardar'',''{}'')',ARRAY['42501']);
RESET ROLE;
INSERT INTO public.usuario_permiso(id_usuario,id_veterinaria,clave,permitido) VALUES
 (pg_temp.id('med_plain'),pg_temp.id('tenant'),'inventario.vender',true),(pg_temp.id('med_plain'),pg_temp.id('tenant'),'pagos.crear',true),(pg_temp.id('med_plain'),pg_temp.id('tenant'),'pagos.ver',true);
SELECT pg_temp.jwt('med_plain');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error('SELECT public.vettrack_comercio(''confirmar'',''{}'')',ARRAY['42501']);
RESET ROLE;
INSERT INTO public.usuario_permiso(id_usuario,id_veterinaria,clave,permitido) VALUES(pg_temp.id('rec'),pg_temp.id('tenant'),'inventario.vender',false);
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error('SELECT public.vettrack_comercio(''confirmar'',''{}'')',ARRAY['42501']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_comercio(''orden_producto'',%L)',jsonb_build_object('id_orden',pg_temp.id('commerce_order'),'id_producto',pg_temp.id('food'),'cantidad',1)::text),ARRAY['42501']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_expediente(%L)',pg_temp.id('patient')),ARRAY['42501']);
RESET ROLE;
DELETE FROM public.usuario_permiso WHERE id_usuario=pg_temp.id('rec') AND clave='inventario.vender';
INSERT INTO public.usuario_permiso(id_usuario,id_veterinaria,clave,permitido) VALUES(pg_temp.id('rec'),pg_temp.id('tenant'),'inventario.crear',true),(pg_temp.id('rec'),pg_temp.id('tenant'),'inventario.editar',true),(pg_temp.id('rec'),pg_temp.id('tenant'),'inventario.movimientos',true);
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Delegated product","tipo_producto":"insumo","unidad":"paquete","precio_venta":5,"stock_minimo":0,"venta_habilitada":true}');
 PERFORM public.vettrack_inventario('producto_guardar',jsonb_build_object('id',data->>'id_producto','nombre','Delegated edit','tipo_producto','insumo','unidad','paquete','precio_venta',5,'stock_minimo',0,'venta_habilitada',false));
 PERFORM pg_temp.expect_error('SELECT public.vettrack_inventario(''mover'',''{}'')',ARRAY['42501']);
 data:=public.vettrack_inventario('movimientos','{}');PERFORM pg_temp.assert_true(EXISTS(SELECT 1 FROM jsonb_array_elements(data) x WHERE x->>'usuario_nombre'='Reception A'),'delegated movement history returns human actor name');
END $$;RESET ROLE;
SELECT pg_temp.jwt('admin_b');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_comercio(''venta'',%L)',jsonb_build_object('id_venta',pg_temp.id('pos_sale'))::text),ARRAY['P0002']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_comercio(''orden_productos'',%L)',jsonb_build_object('id_orden',pg_temp.id('commerce_order'))::text),ARRAY['P0002']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('food'),'cantidad',1)))::text),ARRAY['P0002']);
RESET ROLE;
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_report_rows('productos_vendidos','{}');PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=6,'sold report contains exactly physical sale lines, not unfulfilled prescriptions or clinical consumption');
 data:=public.vettrack_report_rows('pagos','{}');PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=4 AND (SELECT sum((x->>'monto')::numeric) FROM jsonb_array_elements(data->'filas') x)=2780,'finance contains standalone and order payments exactly once');
 data:=public.vettrack_report_rows('movimientos','{}');PERFORM pg_temp.assert_true(EXISTS(SELECT 1 FROM jsonb_array_elements(data->'filas') x WHERE x->>'tipo'='uso_clinico') AND EXISTS(SELECT 1 FROM jsonb_array_elements(data->'filas') x WHERE x->>'tipo'='venta'),'movement report preserves physical types');
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true(NOT has_table_privilege('authenticated','public.venta_preparada','INSERT') AND NOT has_table_privilege('authenticated','public.pago','INSERT') AND NOT has_function_privilege('anon','public.vettrack_comercio(text,jsonb)','EXECUTE') AND NOT has_function_privilege('authenticated','private.sale_fulfill(uuid,public.perfilusuario)','EXECUTE'),'no direct mutation or helper bypass');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.consulta WHERE id_veterinaria=pg_temp.id('tenant'))=1 AND (SELECT count(*) FROM public.dueno WHERE id_veterinaria=pg_temp.id('tenant'))=2 AND (SELECT count(*) FROM public.mascota WHERE id_mascota=pg_temp.id('patient'))=1,'POS creates no fake clinical records');
END $$;
-- Extra commercial stock guards are isolated so report accounting above stays exact.
SAVEPOINT commercial_stock_guards;
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;p uuid;g text;BEGIN
 FOREACH g IN ARRAY ARRAY['I','no_clasificado'] LOOP
  data:=public.vettrack_inventario('producto_guardar',jsonb_build_object('nombre','Blocked medicine '||g,'tipo_producto','medicamento','unidad','unidad','precio_venta',10,'stock_minimo',0,'grupo_prescripcion',g,'venta_habilitada',true));p:=(data->>'id_producto')::uuid;
  PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',p,'cantidad',1)))::text),ARRAY['23514']);
 END LOOP;
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"FEFO sale guard","tipo_producto":"venta_libre","unidad":"pieza","precio_venta":15,"stock_minimo":0,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.fefo_sale',p::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','entrada','cantidad',2,'idempotencia',gen_random_uuid(),'motivo','Later fixture','numero_lote','LATER','fecha_caducidad',current_date+30));
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','entrada','cantidad',2,'idempotencia',gen_random_uuid(),'motivo','Earlier fixture','numero_lote','EARLIER','fecha_caducidad',current_date+5));
 data:=public.vettrack_comercio('confirmar',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',p,'cantidad',1))));
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT cantidad_actual FROM public.lote_inventario WHERE id_producto=pg_temp.id('fefo_sale') AND numero_lote='EARLIER')=1 AND (SELECT cantidad_actual FROM public.lote_inventario WHERE id_producto=pg_temp.id('fefo_sale') AND numero_lote='LATER')=2,'POS consumes earliest valid expiry, not creation order');
END $$;
UPDATE public.lote_inventario SET fecha_caducidad=current_date-1 WHERE id_producto=pg_temp.id('fefo_sale');
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('fefo_sale'),'cantidad',1)))::text),ARRAY['23514']);
RESET ROLE;
ROLLBACK TO SAVEPOINT commercial_stock_guards;
SELECT 'COMMERCE_DOCUMENT:'||to_jsonb(d)::text FROM public.documento_clinico d WHERE id_consulta=pg_temp.id('commerce_consultation') AND tipo='nota_consulta';
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
SELECT 'COMMERCE_RECEIPT:'||public.vettrack_operacion_final('recibo',jsonb_build_object('id_pago',pg_temp.id('usd_payment')))::text;
RESET ROLE;
ROLLBACK;
