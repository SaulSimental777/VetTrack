-- Local disposable fixtures; every business/audit write is rolled back.
\ir fixtures/clinical_flow_setup.sql
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_gobierno_usuarios();PERFORM pg_temp.assert_true(data->>'administrador_principal_id'=pg_temp.id('admin')::text,'first functional administrator is protected');
 data:=public.vettrack_permisos_usuario(pg_temp.id('admin'),'{"inventario.vender":false}');
 PERFORM pg_temp.assert_true(NOT public.has_permission('inventario.vender'),'administrator effective individual deny is honored');
 PERFORM pg_temp.expect_error('SELECT public.vettrack_comercio(''confirmar'',''{}'')',ARRAY['42501']);
 PERFORM public.vettrack_permisos_usuario(pg_temp.id('admin'),'{"inventario.vender":null}');
 PERFORM pg_temp.assert_true(public.has_permission('inventario.vender'),'null restores administrator role default');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_permisos_usuario(%L,''{"usuarios.permisos":false}'')',pg_temp.id('admin')),ARRAY['23514']);
END $$;RESET ROLE;
-- A second administrator is created through the real scoped user RPC.
SELECT set_config('vettrack.clinic.secondary_admin',gen_random_uuid()::text,true);
INSERT INTO auth.users(id,created_at,raw_app_meta_data) VALUES(pg_temp.id('secondary_admin'),now(),jsonb_build_object('vettrack_tenant_id',pg_temp.id('tenant'),'vettrack_created_by',pg_temp.id('admin')));
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
SELECT public.vettrack_crear_usuario(pg_temp.id('secondary_admin'),'Secondary administrator',NULL,'admin');
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_permisos_usuario(pg_temp.id('secondary_admin'),'{"inventario.vender":false}');PERFORM pg_temp.assert_true(data#>>'{overrides,inventario.vender}'='false','principal customizes secondary administrator');
 PERFORM public.vettrack_permisos_usuario(pg_temp.id('secondary_admin'),'{"inventario.vender":null}');
 PERFORM public.vettrack_permisos_usuario(pg_temp.id('rec'),'{"inventario.editar":true}');
 PERFORM public.vettrack_permisos_usuario(pg_temp.id('med_plain'),'{"inventario.movimientos":true}');
END $$;RESET ROLE;
-- A banned Auth account cannot serve as the sole fallback administrator.
ALTER TABLE auth.users ADD COLUMN IF NOT EXISTS banned_until timestamptz;
UPDATE auth.users SET banned_until=now()+interval '1 day' WHERE id=pg_temp.id('secondary_admin');
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_permisos_usuario(%L,''{"usuarios.permisos":false}'')',pg_temp.id('admin')),ARRAY['23514']);
RESET ROLE;
UPDATE auth.users SET banned_until=NULL WHERE id=pg_temp.id('secondary_admin');
SELECT pg_temp.jwt('secondary_admin');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_permisos_usuario(%L,''{"inventario.vender":false}'')',pg_temp.id('admin')),ARRAY['42501']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_editar_usuario(%L,''Blocked'',NULL,''medico'')',pg_temp.id('admin')),ARRAY['42501']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_autorizar_usuario(%L,''usuarios.editar'')',pg_temp.id('admin')),ARRAY['42501']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_estado_usuario(%L,false,''forged'')',pg_temp.id('admin')),ARRAY['42501']);
RESET ROLE;
-- Even an accidentally granted management key cannot bypass role boundaries.
INSERT INTO public.usuario_permiso(id_usuario,id_veterinaria,clave,permitido) VALUES
 (pg_temp.id('rec'),pg_temp.id('tenant'),'usuarios.permisos',true),(pg_temp.id('med_plain'),pg_temp.id('tenant'),'usuarios.permisos',true);
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(NOT public.has_permission('usuarios.permisos'),'reception cannot gain permission administration through an isolated key');
SELECT pg_temp.expect_error(format('SELECT public.vettrack_permisos_usuario(%L,''{}'')',pg_temp.id('rec')),ARRAY['42501']);
RESET ROLE;
SELECT pg_temp.jwt('med_plain');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_permisos_usuario(%L,''{}'')',pg_temp.id('med_plain')),ARRAY['42501']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_permisos_usuario(%L,''{}'')',pg_temp.id('rec')),ARRAY['42501']);
RESET ROLE;
SELECT pg_temp.jwt('admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_permisos_usuario(pg_temp.id('admin'),'{"usuarios.permisos":false}');PERFORM pg_temp.assert_true(data#>>'{overrides,usuarios.permisos}'='false','self-critical change succeeds only while another full administrator remains');
END $$;RESET ROLE;
SELECT pg_temp.jwt('secondary_admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;key text;BEGIN
 data:=public.vettrack_gobierno_usuarios();PERFORM pg_temp.assert_true(data->>'administrador_principal_id'=pg_temp.id('secondary_admin')::text AND (data->>'administradores_funcionales')::integer=1,'principal protection transfers to the administrator retaining complete management');
 FOREACH key IN ARRAY ARRAY['usuarios.ver','usuarios.crear','usuarios.editar','usuarios.desactivar','usuarios.permisos'] LOOP
  PERFORM pg_temp.expect_error(format('SELECT public.vettrack_permisos_usuario(%L,%L)',pg_temp.id('secondary_admin'),jsonb_build_object(key,false)::text),ARRAY['23514']);
 END LOOP;
 PERFORM public.vettrack_editar_usuario(pg_temp.id('admin'),'Edited secondary administrator',NULL,'admin');
 data:=public.vettrack_ver_permisos_usuario(pg_temp.id('admin'));PERFORM pg_temp.assert_true(data#>>'{overrides,usuarios.permisos}'='false','editing an administrator never clears explicit overrides');
 PERFORM public.vettrack_permisos_usuario(pg_temp.id('admin'),'{"usuarios.permisos":null}');
 data:=public.vettrack_gobierno_usuarios();PERFORM pg_temp.assert_true(data->>'administrador_principal_id'=pg_temp.id('secondary_admin')::text,'restoring a previous administrator does not steal principal ownership');
END $$;RESET ROLE;
-- Both administrators can sell with defaults, without legacy sale permissions.
UPDATE public.usuario_permiso SET permitido=false WHERE clave='inventario.editar' AND id_usuario=pg_temp.id('rec');
SELECT pg_temp.jwt('secondary_admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;p uuid;request jsonb;BEGIN
 PERFORM pg_temp.assert_true(NOT has_table_privilege('authenticated','public.producto','SELECT'),'no direct product SELECT is opened to repair POS');
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Lifecycle sale","tipo_producto":"venta_libre","unidad":"caja","precio_venta":10,"stock_minimo":0,"venta_habilitada":true}');p:=(data->>'id_producto')::uuid;PERFORM set_config('vettrack.clinic.lifecycle_product',p::text,true);
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','ajuste','cantidad',20,'motivo','Initial stock','idempotencia',gen_random_uuid()));
 request:=jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',(SELECT id_metodopago FROM public.metododepago WHERE lower(tipo)='tarjeta' LIMIT 1),'detalles',jsonb_build_array(jsonb_build_object('id_producto',p,'cantidad',2)));
 data:=public.vettrack_comercio('confirmar',request);PERFORM pg_temp.assert_true((data->>'monto')::numeric=20,'default administrator sells and pays through guarded RPC');
END $$;RESET ROLE;
SELECT pg_temp.jwt('rec');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;BEGIN
 data:=public.vettrack_comercio('confirmar',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',(SELECT id_metodopago FROM public.metododepago WHERE lower(tipo)='tarjeta' LIMIT 1),'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('lifecycle_product'),'cantidad',1))));PERFORM pg_temp.assert_true((data->>'monto')::numeric=10,'default receptionist sells and pays');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_inventario(''producto_retirar'',%L)',jsonb_build_object('id',pg_temp.id('lifecycle_product'),'motivo','Not authorized','idempotencia',gen_random_uuid())::text),ARRAY['42501']);
END $$;RESET ROLE;
SELECT set_config('vettrack.clinic.retire_key',gen_random_uuid()::text,true);
SELECT pg_temp.jwt('secondary_admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE request jsonb;data jsonb;again jsonb;cid uuid;BEGIN
 request:=jsonb_build_object('id',pg_temp.id('lifecycle_product'),'motivo','No longer stocked','idempotencia',pg_temp.id('retire_key'));
 data:=public.vettrack_inventario('producto_retirar',request);again:=public.vettrack_inventario('producto_retirar',request);
 PERFORM pg_temp.assert_true((data->>'stock_actual')::numeric=17 AND NOT (data->>'activo')::boolean AND (again->>'ya_registrado')::boolean,'retirement with remaining stock is idempotent and never consumes inventory');
 data:=public.vettrack_comercio('catalogo','{}');PERFORM pg_temp.assert_true(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(data) x WHERE x->>'id_producto'=pg_temp.id('lifecycle_product')::text),'retired product absent from POS catalog');
 data:=public.vettrack_inventario('productos','{}');
 PERFORM pg_temp.assert_true(EXISTS(SELECT 1 FROM jsonb_array_elements(data) x WHERE x->>'id_producto'=pg_temp.id('lifecycle_product')::text AND (x->>'stock_disponible')::numeric=0 AND (x->>'stock_fisico')::numeric=17 AND x#>>'{retiro,motivo}'='No longer stocked'),'retired DTO retains physical stock and audit while available stock is zero');
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_comercio(''confirmar'',%L)',jsonb_build_object('idempotencia',gen_random_uuid(),'id_metodopago',(SELECT id_metodopago FROM public.metododepago WHERE lower(tipo)='tarjeta' LIMIT 1),'detalles',jsonb_build_array(jsonb_build_object('id_producto',pg_temp.id('lifecycle_product'),'cantidad',1)))::text),ARRAY['P0002']);
 data:=public.vettrack_iniciar_consulta(pg_temp.id('payment_appointment'));cid:=(data#>>'{consulta,id_consulta}')::uuid;
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_inventario(''uso_clinico'',%L)',jsonb_build_object('id_consulta',cid,'id_producto',pg_temp.id('lifecycle_product'),'cantidad',1,'motivo','Not allowed','idempotencia',gen_random_uuid())::text),ARRAY['P0002']);
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_inventario(''producto_eliminar'',%L)',jsonb_build_object('id',pg_temp.id('lifecycle_product'),'motivo','Must preserve history','idempotencia',gen_random_uuid())::text),ARRAY['23514']);
 data:=public.vettrack_report_rows('ventas','{"q":"Lifecycle sale"}');PERFORM pg_temp.assert_true(jsonb_array_length(data->'filas')=2,'retiring a product preserves prior sales in reports');
END $$;RESET ROLE;
DO $$ BEGIN
 PERFORM pg_temp.assert_true((SELECT stock_actual FROM public.producto WHERE id_producto=pg_temp.id('lifecycle_product'))=17 AND (SELECT count(*) FROM public.movimiento_inventario WHERE id_producto=pg_temp.id('lifecycle_product'))=3,'no false retirement movement or stock reset');
 PERFORM pg_temp.assert_true((SELECT count(*) FROM public.auditoria_plataforma WHERE id_veterinaria=pg_temp.id('tenant') AND accion='producto_retirar' AND detalle->>'idempotencia'=pg_temp.id('retire_key')::text)=1,'one retirement audit with actor, time, reason and tenant');
END $$;
SELECT pg_temp.jwt('secondary_admin');SET LOCAL ROLE authenticated;
DO $$ DECLARE data jsonb;p uuid;request jsonb;unit text;BEGIN
 PERFORM public.vettrack_inventario('producto_reactivar',jsonb_build_object('id',pg_temp.id('lifecycle_product'),'motivo','Available again','idempotencia',gen_random_uuid()));
 FOREACH unit IN ARRAY ARRAY['pieza','caja','costal','ml','kg','blister personalizado'] LOOP
  data:=public.vettrack_inventario('producto_guardar',jsonb_build_object('nombre','Unit test '||unit,'tipo_producto','venta_libre','unidad',unit,'precio_venta',10,'stock_minimo',0));p:=(data->>'id_producto')::uuid;
  PERFORM public.vettrack_inventario('producto_retirar',jsonb_build_object('id',p,'motivo','Created in error','idempotencia',gen_random_uuid()));
  request:=jsonb_build_object('id',p,'motivo','Never used','idempotencia',gen_random_uuid());data:=public.vettrack_inventario('producto_eliminar',request);
  PERFORM pg_temp.assert_true((data->>'eliminado')::boolean AND (public.vettrack_inventario('producto_eliminar',request)->>'ya_registrado')::boolean,'unused zero-stock product can be deleted safely and retried');
 END LOOP;
END $$;RESET ROLE;
-- Zero stock alone is insufficient: even a legacy SET NULL FK must block deletion.
DO $$ DECLARE p uuid:=gen_random_uuid();BEGIN
 PERFORM set_config('vettrack.clinic.legacy_link_product',p::text,true);
 INSERT INTO public.producto(id_producto,id_veterinaria,nombre,tipo_producto,unidad,stock_actual,activo) VALUES(p,pg_temp.id('tenant'),'Legacy linked zero stock','medicamento','unidad',0,false);
 INSERT INTO public.receta(id_producto,id_veterinaria,indicaciones) VALUES(p,pg_temp.id('tenant'),'Preserve legacy link');
END $$;
SELECT pg_temp.jwt('secondary_admin');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_inventario(''producto_eliminar'',%L)',jsonb_build_object('id',pg_temp.id('legacy_link_product'),'motivo','Zero stock is not enough','idempotencia',gen_random_uuid())::text),ARRAY['23514']);
-- Previously stocked products remain protected after the physical balance reaches zero.
DO $$ DECLARE data jsonb;p uuid;BEGIN
 data:=public.vettrack_inventario('producto_guardar','{"nombre":"Used zero stock","tipo_producto":"venta_libre","unidad":"pieza"}');p:=(data->>'id_producto')::uuid;
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','ajuste','cantidad',1,'motivo','Initial stock','idempotencia',gen_random_uuid()));
 PERFORM public.vettrack_inventario('mover',jsonb_build_object('id_producto',p,'tipo','ajuste','cantidad',-1,'motivo','Real correction fixture','idempotencia',gen_random_uuid()));
 PERFORM public.vettrack_inventario('producto_retirar',jsonb_build_object('id',p,'motivo','No longer stocked','idempotencia',gen_random_uuid()));
 PERFORM pg_temp.expect_error(format('SELECT public.vettrack_inventario(''producto_eliminar'',%L)',jsonb_build_object('id',p,'motivo','Must retain movements','idempotencia',gen_random_uuid())::text),ARRAY['23514']);
END $$;
RESET ROLE;
SELECT pg_temp.jwt('admin_b');SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(format('SELECT public.vettrack_permisos_usuario(%L,''{}'')',pg_temp.id('secondary_admin')),ARRAY['P0002']);
SELECT pg_temp.expect_error(format('SELECT public.vettrack_inventario(''producto_retirar'',%L)',jsonb_build_object('id',pg_temp.id('lifecycle_product'),'motivo','Wrong tenant','idempotencia',gen_random_uuid())::text),ARRAY['P0002']);
RESET ROLE;
ROLLBACK;
