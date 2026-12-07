-- Disposable local regression. No production data or remote connections.
\ir fixtures/clinical_flow_setup.sql
SELECT set_config('vettrack.clinic.card',(SELECT id_metodopago::text FROM public.metododepago WHERE lower(tipo)='tarjeta' LIMIT 1),true);
SELECT set_config('vettrack.clinic.cash',(SELECT id_metodopago::text FROM public.metododepago WHERE lower(tipo)='efectivo' LIMIT 1),true);
UPDATE public.veterinaria SET tipo_cambio_caja=20 WHERE id_veterinaria=pg_temp.id('tenant');
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;p uuid;body jsonb;first jsonb;again jsonb;q numeric;BEGIN
 PERFORM pg_temp.expect_error('SELECT public.vettrack_inventario(''producto_guardar'',''{"nombre":"Wrong unit","tipo_producto":"venta_libre","unidad":"50","precio_venta":10,"stock_minimo":0}'')',ARRAY['22023']);
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Costal sin lote","tipo_producto":"venta_libre","unidad":"costal","precio_venta":10,"stock_minimo":2,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.untracked_sale',p::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','ajuste','cantidad',50,'motivo','Opening count','idempotencia',gen_random_uuid()));
 data:=public.vettrack_comercio('catalogo','{}');PERFORM pg_temp.assert_true(EXISTS(SELECT 1 FROM jsonb_array_elements(data) x WHERE x->>'id_producto'=p::text AND (x->>'stock_actual')::numeric=50 AND (x->>'stock_disponible')::numeric=50 AND NOT (x->>'control_lotes')::boolean),'untracked physical balance is fully available without lot creation');
 data:=public.vettrack_inventario('productos','{}');PERFORM pg_temp.assert_true(EXISTS(SELECT 1 FROM jsonb_array_elements(data) x WHERE x->>'id_producto'=p::text AND (x->>'stock_disponible')::numeric=50 AND x->>'unidad'='costal'),'inventory and commerce use identical availability DTO');
 FOREACH q IN ARRAY ARRAY[0,-1,1.5,5.005,'NaN'::numeric]::numeric[] LOOP
  PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',p,'cantidad',q)))::text),ARRAY['22023']);
 END LOOP;
 body:=jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'cliente_nombre','Cliente stock','detalles',jsonb_build_array(jsonb_build_object('id_producto',p,'cantidad',5)));
 first:=public.vettrack_comercio('confirmar',body);again:=public.vettrack_comercio('confirmar',body);PERFORM set_config('vettrack.clinic.untracked_sale_id',first->>'id_venta',true);
 PERFORM pg_temp.assert_true(first->>'id_pago'=again->>'id_pago' AND (first->>'monto')::numeric=50,'untracked sale is paid exactly once');
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Gramos fraccionables","tipo_producto":"venta_libre","unidad":"g","precio_venta":2,"stock_minimo":0,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.fractional_sale',p::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','ajuste','cantidad',10,'motivo','Opening grams','idempotencia',gen_random_uuid()));
 data:=public.vettrack_comercio('confirmar',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('cash'),'moneda_recibida','USD','monto_recibido',1,'detalles',jsonb_build_array(jsonb_build_object('id_producto',p,'cantidad',1.5))));PERFORM pg_temp.assert_true((data->>'monto')::numeric=3,'measured stock units accept fractional sales');
END $$;RESET ROLE;
UPDATE public.veterinaria SET tipo_cambio_caja=99 WHERE id_veterinaria=pg_temp.id('tenant');
UPDATE public.producto SET precio_venta=99 WHERE id_producto=pg_temp.id('fractional_sale');
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('untracked_sale'))=45,'50 minus sale 5 equals physical 45');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.lote_inventario WHERE id_producto=pg_temp.id('untracked_sale'))=0,'no artificial lot created for untracked commercial stock');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.movimiento_inventario WHERE id_producto=pg_temp.id('untracked_sale') AND tipo='venta' AND cantidad=-5 AND stock_anterior=50 AND stock_nuevo=45)=1,'one sale movement with accurate previous/new stock');
END $$;
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE rows jsonb;BEGIN
 rows:=public.vettrack_report_rows('ventas','{}');PERFORM pg_temp.assert_true(jsonb_array_length(rows->'filas')=2,'standalone sales visible in reports');
 PERFORM pg_temp.assert_true((SELECT sum((x->>'subtotal')::numeric) FROM jsonb_array_elements(rows->'filas') x WHERE x->>'estado'='pagada')=53,'sales income is the paid line amount');
 rows:=public.vettrack_report_rows('ventas','{"q":"Cliente stock","vista":"mostrador"}');PERFORM pg_temp.assert_true(jsonb_array_length(rows->'filas')=1,'sales search/filter matches POS listing');
 rows:=public.vettrack_comercio('ventas','{"q":"Cliente stock","vista":"mostrador"}');PERFORM pg_temp.assert_true(jsonb_array_length(rows)=1 AND rows#>>'{0,id_venta}'=pg_temp.id('untracked_sale_id')::text,'POS listing uses same sale IDs and filters');
 rows:=public.vettrack_report_rows('ventas','{"q":"Gramos fraccionables"}');PERFORM pg_temp.assert_true((rows#>>'{filas,0,precio_unitario}')::numeric=2 AND (rows#>>'{filas,0,subtotal}')::numeric=3 AND rows#>>'{filas,0,moneda}'='USD' AND (rows#>>'{filas,0,tipo_cambio}')::numeric=20,'sale reports retain frozen line price and exchange after catalog/config changes');
END $$;RESET ROLE;
-- Tracked availability, FEFO and blocked stock stay distinct from physical total.
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;p uuid;BEGIN
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Tracked retail","tipo_producto":"venta_libre","unidad":"pieza","precio_venta":15,"stock_minimo":1,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.tracked_sale',p::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','entrada','cantidad',3,'numero_lote','LATER','fecha_caducidad',current_date+30,'motivo','Later receipt','idempotencia',gen_random_uuid()));
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','entrada','cantidad',2,'numero_lote','EARLY','fecha_caducidad',current_date+5,'motivo','Earlier receipt','idempotencia',gen_random_uuid()));
 PERFORM public.vettrack_comercio('confirmar',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',p,'cantidad',1))));
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT cantidad_actual FROM public.lote_inventario WHERE id_producto=pg_temp.id('tracked_sale') AND numero_lote='EARLY')=1 AND (SELECT cantidad_actual FROM public.lote_inventario WHERE id_producto=pg_temp.id('tracked_sale') AND numero_lote='LATER')=3,'FEFO chooses expiry rather than entry creation order');
END $$;
UPDATE public.lote_inventario SET fecha_caducidad=current_date-1 WHERE id_producto=pg_temp.id('tracked_sale') AND numero_lote='EARLY';
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_comercio('catalogo','{}');PERFORM pg_temp.assert_true(EXISTS(SELECT 1 FROM jsonb_array_elements(data) x WHERE x->>'id_producto'=pg_temp.id('tracked_sale')::text AND (x->>'stock_actual')::numeric=4 AND (x->>'stock_disponible')::numeric=3 AND (x->>'stock_no_disponible')::numeric=1),'tracked DTO labels physical and available balances separately');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('tracked_sale'),'cantidad',4)))::text),ARRAY['23514']);
END $$;RESET ROLE;
UPDATE public.lote_inventario SET activo=false WHERE id_producto=pg_temp.id('tracked_sale') AND numero_lote='LATER';
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_comercio('catalogo','{}');PERFORM pg_temp.assert_true(EXISTS(SELECT 1 FROM jsonb_array_elements(data) x WHERE x->>'id_producto'=pg_temp.id('tracked_sale')::text AND (x->>'stock_disponible')::numeric=0),'inactive and expired lots contribute no availability');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',pg_temp.id('card'),'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('tracked_sale'),'cantidad',1)))::text),ARRAY['23514']);
END $$;RESET ROLE;
-- Associated products are sales; clinical use stays fractional and separate.
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;cid uuid;oid uuid;BEGIN
 data:=public.vettrack_iniciar_consulta(pg_temp.id('payment_appointment'));cid:=(data#>>'{consulta,id_consulta}')::uuid;
 PERFORM public.vettrack_guardar_consulta(cid,'{"motivo_consulta":"Stock regression"}');
 PERFORM public.vettrack_inventario('uso_clinico',jsonb_build_object('id_consulta',cid,'id_producto',pg_temp.id('payment_product'),'cantidad',1.5,'motivo','Clinical fraction preserved','idempotencia',gen_random_uuid()));
 data:=public.vettrack_finalizar_consulta(cid);oid:=(data#>>'{ordenes,0,id_orden}')::uuid;PERFORM set_config('vettrack.clinic.stock_order',oid::text,true);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''orden_producto'',%L)',jsonb_build_object('id_orden',oid,'id_producto',pg_temp.id('untracked_sale'),'cantidad',1.5)::text),ARRAY['22023']);
 PERFORM public.vettrack_comercio('orden_producto',jsonb_build_object('id_orden',oid,'id_producto',pg_temp.id('untracked_sale'),'cantidad',2));
END $$;RESET ROLE;
UPDATE public.producto SET precio_venta=77 WHERE id_producto=pg_temp.id('untracked_sale');
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;again jsonb;BEGIN
 data:=public.vettrack_operacion_final('pago_registrar',jsonb_build_object('id_orden',pg_temp.id('stock_order'),'id_metodopago',pg_temp.id('card')));
 again:=public.vettrack_operacion_final('pago_registrar',jsonb_build_object('id_orden',pg_temp.id('stock_order'),'id_metodopago',pg_temp.id('card')));
 PERFORM pg_temp.assert_true(data->>'id_pago'=again->>'id_pago','order retry never consumes additional products twice');
END $$;RESET ROLE;
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_report_rows('ventas','{"vista":"consulta"}');PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=1 AND (data#>>'{filas,0,cantidad}')::numeric=2 AND (data#>>'{filas,0,precio_unitario}')::numeric=10 AND (data#>>'{filas,0,subtotal}')::numeric=20 AND data#>>'{filas,0,estado}'='pagada','associated report includes only frozen additional products, not services or clinical use');
 data:=public.vettrack_report_rows('uso_inventario','{}');PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=1 AND data#>>'{filas,0,tipo}'='uso_clinico' AND (data#>>'{filas,0,cantidad}')::numeric=-1.5,'clinical usage source excludes all sales and preserves fractional use');
 data:=public.vettrack_report_rows('productos_vendidos','{}');PERFORM pg_temp.assert_true(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(data->'filas') x WHERE x->>'tipo'='uso_clinico'),'sold product report excludes clinical use');
 PERFORM pg_temp.expect_error('SELECT public.vettrack_comercio(''ventas'',''{"id_veterinaria":"00000000-0000-4000-8000-000000000001"}'')',ARRAY['22023']);
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('untracked_sale'))=43,'associated sale moves exactly two more units');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.movimiento_inventario WHERE id_producto=pg_temp.id('untracked_sale') AND tipo='venta')=2,'two sales create exactly two product movements');
END $$;
SELECT pg_temp.jwt('admin_b');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_comercio('ventas','{}');PERFORM pg_temp.assert_true(jsonb_array_length(data)=0,'other tenant cannot list sales');
 data:=public.vettrack_report_rows('ventas','{}');PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=0,'other tenant cannot export sale lines');
END $$;RESET ROLE;
INSERT INTO public.usuario_permiso(id_usuario,id_veterinaria,clave,permitido) VALUES
 (pg_temp.id('rec'),pg_temp.id('tenant'),'reportes.ver',true),(pg_temp.id('rec'),pg_temp.id('tenant'),'reportes.exportar',false);
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error('SELECT public.vettrack_report_rows(''ventas'',''{}'',0,true)',ARRAY['42501']);
RESET ROLE;
UPDATE public.usuario_permiso SET permitido=false WHERE id_usuario=pg_temp.id('rec') AND clave='reportes.ver';
INSERT INTO public.usuario_permiso(id_usuario,id_veterinaria,clave,permitido) VALUES(pg_temp.id('rec'),pg_temp.id('tenant'),'inventario.vender',false);
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error('SELECT public.vettrack_comercio(''ventas'',''{}'')',ARRAY['42501']);
RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true(NOT has_function_privilege('authenticated','private.stock_balance(public.producto)','EXECUTE') AND NOT has_function_privilege('authenticated','private.sales_entries(uuid)','EXECUTE') AND NOT has_function_privilege('anon','public.vettrack_comercio(text,jsonb)','EXECUTE'),'shared helpers and RPC remain guarded');
END $$;
ROLLBACK;
