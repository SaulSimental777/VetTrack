BEGIN;

-- Unit is a physical label, never an opening balance. Historical values are not rewritten.
CREATE FUNCTION private.valid_stock_unit(p_unit text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT coalesce(length(btrim(p_unit)) BETWEEN 1 AND 50 AND p_unit ~ '[A-Za-zÁÉÍÓÚÜÑáéíóúüñµ]',false);
$$;
CREATE FUNCTION private.fractional_stock_unit(p_unit text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT coalesce(translate(lower(btrim(p_unit)),'áéíóúüñ','aeiouun')=ANY(ARRAY['ml','mililitro','mililitros','cc','l','lt','litro','litros','g','gr','gramo','gramos','kg','kilogramo','kilogramos','mg','miligramo','miligramos','mcg','µg','dosis','m','metro','metros','cm','centimetro','centimetros']),false);
$$;
CREATE FUNCTION private.check_sale_quantity(p_product uuid,p_tenant uuid,p_quantity numeric,p_remove boolean DEFAULT false) RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE unit text;BEGIN
 SELECT unidad INTO unit FROM public.producto WHERE id_producto=p_product AND id_veterinaria=p_tenant;
 IF NOT FOUND THEN RAISE EXCEPTION 'Producto no encontrado' USING ERRCODE='P0002';END IF;
 IF p_remove AND p_quantity=0 THEN RETURN;END IF;
 IF p_quantity IS NULL OR p_quantity::text IN ('NaN','Infinity','-Infinity') OR p_quantity<=0 OR p_quantity>999999999 OR p_quantity<>round(p_quantity,3)
 OR NOT private.valid_stock_unit(unit) OR (NOT private.fractional_stock_unit(unit) AND p_quantity<>trunc(p_quantity)) THEN
  RAISE EXCEPTION 'Cantidad no válida para la unidad del producto' USING ERRCODE='22023';END IF;
END $$;

-- A product is tracked when actual lot rows exist. Without them its real balance
-- is usable. Tracked stock uses only active, nonexpired lots, exactly like FEFO.
CREATE FUNCTION private.stock_balance(p public.producto) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 WITH lots AS (
  SELECT count(*) AS n,coalesce(sum(cantidad_actual),0) AS physical,
   coalesce(sum(cantidad_actual) FILTER(WHERE activo AND (fecha_caducidad IS NULL OR fecha_caducidad>=(now() AT TIME ZONE 'America/Tijuana')::date)),0) AS available
  FROM public.lote_inventario WHERE id_producto=p.id_producto AND id_veterinaria=p.id_veterinaria
 ), balance AS (
  SELECT *,CASE WHEN NOT p.activo THEN 0 WHEN n=0 THEN p.stock_actual WHEN physical<>p.stock_actual THEN 0 ELSE available END AS usable FROM lots
 ) SELECT jsonb_build_object('stock_disponible',usable,'stock_fisico',p.stock_actual,'stock_vendible',CASE WHEN p.venta_habilitada AND p.activo AND (p.tipo_producto<>'medicamento' OR p.grupo_prescripcion IN ('II','III')) THEN usable ELSE 0 END,
  'control_lotes',n>0,'stock_no_disponible',p.stock_actual-usable,'venta_fraccionable',private.fractional_stock_unit(p.unidad),'unidad_valida',private.valid_stock_unit(p.unidad),
  'motivo_disponibilidad',CASE WHEN NOT p.activo THEN 'Producto inactivo' WHEN p.stock_actual=0 THEN 'Sin existencias registradas' WHEN n>0 AND physical<>p.stock_actual THEN 'El saldo de lotes requiere revisión' WHEN usable<p.stock_actual THEN 'Hay existencias en lotes caducados o inactivos' ELSE NULL END) FROM balance;
$$;

ALTER FUNCTION private.inv_api(text,jsonb) RENAME TO inv_api_before_stock_reporting;
CREATE FUNCTION private.inv_api(p_operacion text,p_datos jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;result jsonb;line jsonb;BEGIN
 IF p_operacion='producto_guardar' THEN
  actor:=private.lock_actor(CASE WHEN p_datos?'id' THEN 'inventario.editar' ELSE 'inventario.crear' END);
  IF p_datos?'unidad' AND NOT private.valid_stock_unit(p_datos->>'unidad') THEN RAISE EXCEPTION 'La unidad no es la cantidad en stock' USING ERRCODE='22023';END IF;
 ELSIF p_operacion='venta_preparar' THEN
  actor:=private.sale_actor('inventario.vender');
  FOR line IN SELECT * FROM jsonb_array_elements(p_datos->'detalles') LOOP PERFORM private.check_sale_quantity((line->>'id_producto')::uuid,actor.id_veterinaria,(line->>'cantidad')::numeric);END LOOP;
 END IF;
 result:=private.inv_api_before_stock_reporting(p_operacion,p_datos);
 IF p_operacion IN ('productos','medicamentos','venta_catalogo') THEN
  SELECT coalesce(jsonb_agg(x||private.stock_balance(p) ORDER BY p.nombre,p.id_producto),'[]') INTO result FROM jsonb_array_elements(result) x JOIN public.producto p ON p.id_producto=(x->>'id_producto')::uuid AND p.id_veterinaria=private.my_veterinaria();
 END IF;
 RETURN result;
END $$;

-- Shared immutable commercial projection for POS listing and report/export.
-- One header per real sale; clinical history is deliberately absent.
CREATE FUNCTION private.sales_entries(p_tenant uuid) RETURNS SETOF jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT jsonb_build_object('id_venta',s.id_venta,'folio_venta','V-'||s.id_venta::text,'id_orden',s.id_orden,
  'fecha',coalesce(p.fecha_pago,s.entregado_en,s.creado_en),'creado_en',s.creado_en,
  'tipo_venta',CASE WHEN s.id_orden IS NULL THEN 'mostrador' ELSE 'consulta' END,
  'cliente_nombre',coalesce(p.detalle->>'cliente_nombre',s.cliente_nombre,p.detalle#>>'{propietario,nombre}'),
  'estado',CASE WHEN p.id_pago IS NOT NULL THEN 'pagada' WHEN o.estado='anulada' THEN 'anulada' WHEN s.estado='entregada' THEN 'entregada_sin_pago' ELSE 'pendiente' END,
  'monto',tot.amount,'total_venta',tot.amount,'total_pago',p.monto,'id_pago',p.id_pago,'metodo',coalesce(p.detalle->>'metodo_pago',m.tipo),
  'moneda',CASE WHEN p.id_pago IS NOT NULL THEN coalesce(p.detalle#>>'{caja,moneda_recibida}','MXN') END,
  'tipo_cambio',CASE WHEN p.id_pago IS NOT NULL THEN coalesce((p.detalle#>>'{caja,tipo_cambio}')::numeric,1) END,
  'usuario',coalesce(p.detalle->>'registrado_por_nombre',u.nombre),'detalles',items.rows)
 FROM public.venta_preparada s
 LEFT JOIN public.orden_recepcion o ON o.id_orden=s.id_orden AND o.id_veterinaria=s.id_veterinaria
 LEFT JOIN public.pago p ON p.id_veterinaria=s.id_veterinaria AND ((s.id_orden IS NULL AND p.id_venta=s.id_venta) OR (s.id_orden IS NOT NULL AND p.id_orden=s.id_orden))
 LEFT JOIN public.metododepago m ON m.id_metodopago=p.id_metodopago
 LEFT JOIN public.perfilusuario u ON u.id=coalesce(p.registrado_por,s.creado_por) AND u.id_veterinaria=s.id_veterinaria
 CROSS JOIN LATERAL (SELECT CASE WHEN p.id_pago IS NOT NULL AND jsonb_typeof(p.detalle->'productos_adicionales')='array' AND jsonb_array_length(p.detalle->'productos_adicionales')>0 THEN p.detalle->'productos_adicionales' ELSE private.sale_rows(s.id_venta,p_tenant) END AS rows) items
 CROSS JOIN LATERAL (SELECT coalesce(sum(round((line->>'cantidad')::numeric*(line->>'precio_unitario')::numeric,2)),0) AS amount FROM jsonb_array_elements(items.rows) line) tot
 WHERE s.id_veterinaria=p_tenant AND jsonb_array_length(items.rows)>0;
$$;

CREATE FUNCTION private.sales_selected(p_tenant uuid,p_filters jsonb) RETURNS SETOF jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF p_filters IS NULL OR jsonb_typeof(p_filters)<>'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_filters) k WHERE k NOT IN ('desde','hasta','q','estado','vista'))
 OR length(p_filters->>'q')>160 OR (p_filters?'vista' AND p_filters->>'vista' NOT IN ('mostrador','consulta','todas'))
 OR (p_filters?'estado' AND p_filters->>'estado' NOT IN ('pagada','pendiente','anulada','entregada_sin_pago')) THEN RAISE EXCEPTION 'Filtros de ventas no válidos' USING ERRCODE='22023';END IF;
 IF (p_filters?'desde' AND p_filters->>'desde'!~'^\d{4}-\d{2}-\d{2}$') OR (p_filters?'hasta' AND p_filters->>'hasta'!~'^\d{4}-\d{2}-\d{2}$') OR (p_filters->>'desde')::date>(p_filters->>'hasta')::date THEN RAISE EXCEPTION 'Periodo de ventas no válido' USING ERRCODE='22023';END IF;
 RETURN QUERY SELECT data FROM private.sales_entries(p_tenant) data
 WHERE (NOT p_filters?'desde' OR ((data->>'fecha')::timestamptz AT TIME ZONE 'America/Tijuana')::date>=(p_filters->>'desde')::date)
  AND (NOT p_filters?'hasta' OR ((data->>'fecha')::timestamptz AT TIME ZONE 'America/Tijuana')::date<=(p_filters->>'hasta')::date)
  AND (NOT p_filters?'estado' OR data->>'estado'=p_filters->>'estado')
  AND (coalesce(p_filters->>'vista','todas')='todas' OR data->>'tipo_venta'=p_filters->>'vista')
  AND (coalesce(p_filters->>'q','')='' OR position(lower(p_filters->>'q') IN lower(concat_ws(' ',data->>'folio_venta',data->>'cliente_nombre',data->>'usuario',(SELECT string_agg(x->>'nombre',' ') FROM jsonb_array_elements(data->'detalles') x))))>0)
 ORDER BY (data->>'fecha')::timestamptz DESC,data->>'id_venta';
END $$;

ALTER FUNCTION private.commerce_api(text,jsonb) RENAME TO commerce_api_before_stock_reporting;
CREATE FUNCTION private.commerce_api(p_op text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;result jsonb;line jsonb;BEGIN
 IF p_op='ventas' THEN
  actor:=private.sale_actor('inventario.vender');IF NOT private.has_permission('inventario.ver') THEN RAISE EXCEPTION 'Permiso de inventario requerido' USING ERRCODE='42501';END IF;
  SELECT coalesce(jsonb_agg(CASE WHEN private.has_permission('pagos.ver') THEN data ELSE data-ARRAY['id_pago','total_pago','moneda','tipo_cambio','metodo'] END ORDER BY (data->>'fecha')::timestamptz DESC,data->>'id_venta'),'[]') INTO result FROM (SELECT * FROM private.sales_selected(actor.id_veterinaria,p_data) LIMIT 100001) q(data);
  IF jsonb_array_length(result)>100000 THEN RAISE EXCEPTION 'Reduce el periodo de ventas' USING ERRCODE='22023';END IF;RETURN result;
 ELSIF p_op IN ('confirmar','orden_producto') THEN
  actor:=private.sale_actor('inventario.vender');
  IF NOT private.has_permission('inventario.ver') THEN RAISE EXCEPTION 'Permiso de inventario requerido' USING ERRCODE='42501';END IF;
  IF p_op='confirmar' AND EXISTS(SELECT 1 FROM public.venta_preparada s JOIN public.pago p ON p.id_venta=s.id_venta AND p.id_veterinaria=s.id_veterinaria WHERE s.id_veterinaria=actor.id_veterinaria AND s.idempotencia=(p_data->>'idempotencia')::uuid) THEN RETURN private.commerce_api_before_stock_reporting(p_op,p_data);END IF;
  IF p_op='confirmar' AND p_data?'detalles' THEN
   FOR line IN SELECT * FROM jsonb_array_elements(p_data->'detalles') LOOP PERFORM private.check_sale_quantity((line->>'id_producto')::uuid,actor.id_veterinaria,(line->>'cantidad')::numeric);END LOOP;
  ELSIF p_op='orden_producto' THEN PERFORM private.check_sale_quantity((p_data->>'id_producto')::uuid,actor.id_veterinaria,(p_data->>'cantidad')::numeric,true);END IF;
 END IF;
 result:=private.commerce_api_before_stock_reporting(p_op,p_data);
 IF p_op='catalogo' THEN
  SELECT coalesce(jsonb_agg(x||private.stock_balance(p) ORDER BY p.nombre,p.id_producto),'[]') INTO result FROM jsonb_array_elements(result) x JOIN public.producto p ON p.id_producto=(x->>'id_producto')::uuid AND p.id_veterinaria=private.my_veterinaria();
 END IF;
 RETURN result;
END $$;

CREATE OR REPLACE FUNCTION private.sale_fulfill(p_sale uuid,p_actor public.perfilusuario) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE sale public.venta_preparada;d public.venta_preparada_detalle;p public.producto;rd public.receta_detalle;m jsonb;cid uuid;BEGIN
 SELECT * INTO sale FROM public.venta_preparada WHERE id_venta=p_sale AND id_veterinaria=p_actor.id_veterinaria FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Venta no encontrada' USING ERRCODE='P0002';END IF;
 IF sale.estado='entregada' THEN RETURN to_jsonb(sale);END IF;
 -- Prescription order locks always precede product/consultation locks, just as
 -- payment and reopening. Sort IDs to prevent inverse-cart deadlocks.
 PERFORM 1 FROM public.orden_recepcion WHERE id_veterinaria=p_actor.id_veterinaria AND id_orden IN (SELECT id_orden_receta FROM public.venta_preparada_detalle WHERE id_venta=p_sale AND id_veterinaria=p_actor.id_veterinaria) ORDER BY id_orden FOR UPDATE;
 PERFORM 1 FROM public.producto WHERE id_veterinaria=p_actor.id_veterinaria AND id_producto IN (SELECT id_producto FROM public.venta_preparada_detalle WHERE id_venta=p_sale AND id_veterinaria=p_actor.id_veterinaria) ORDER BY id_producto FOR UPDATE;
 IF sale.id_orden IS NOT NULL THEN SELECT id_consulta INTO cid FROM public.orden_recepcion WHERE id_orden=sale.id_orden AND id_veterinaria=p_actor.id_veterinaria AND estado<>'anulada';IF cid IS NULL THEN RAISE EXCEPTION 'Orden anulada' USING ERRCODE='23514';END IF;END IF;
 FOR d IN SELECT * FROM public.venta_preparada_detalle WHERE id_venta=p_sale AND id_veterinaria=p_actor.id_veterinaria ORDER BY id_producto LOOP
  p:=private.sale_product(d.id_producto,p_actor.id_veterinaria,d.id_receta_detalle IS NOT NULL);
  PERFORM private.check_sale_quantity(d.id_producto,p_actor.id_veterinaria,d.cantidad);
  IF d.id_receta_detalle IS NOT NULL THEN
   IF sale.id_orden IS NOT NULL THEN RAISE EXCEPTION 'Resuelve el medicamento recetado desde las entregas de su orden' USING ERRCODE='23514';END IF;
   IF NOT private.has_permission('inventario.entregar') OR NOT private.has_permission('orden_recepcion.ver') OR NOT private.has_permission('orden_recepcion.procesar') THEN RAISE EXCEPTION 'Permisos de entrega y orden requeridos' USING ERRCODE='42501';END IF;
   SELECT r.* INTO rd FROM public.receta_detalle r JOIN public.receta h USING(id_receta,id_veterinaria) JOIN public.orden_recepcion o ON o.id_consulta=h.id_consulta AND o.id_veterinaria=h.id_veterinaria WHERE r.id_detalle=d.id_receta_detalle AND r.id_producto=d.id_producto AND r.id_veterinaria=p_actor.id_veterinaria AND o.id_orden=d.id_orden_receta;
   IF NOT FOUND OR rd.cantidad<>d.cantidad OR EXISTS(SELECT 1 FROM public.movimiento_inventario WHERE id_receta_detalle=d.id_receta_detalle AND id_veterinaria=p_actor.id_veterinaria) THEN RAISE EXCEPTION 'La entrega de la receta no está disponible o cambió su cantidad' USING ERRCODE='23514';END IF;
   m:=private.inv_api('receta_entregar',jsonb_build_object('id_orden',d.id_orden_receta,'id_detalle',d.id_receta_detalle));
   -- This movement was created in this same transaction by the existing full
   -- prescription guard. Its physical identity remains the prescription detail.
   UPDATE public.movimiento_inventario SET tipo='venta',referencia=p_sale::text,motivo='Venta con receta VetTrack' WHERE id_movimiento=(m->>'id_movimiento')::uuid AND id_veterinaria=p_actor.id_veterinaria;
  ELSE
   m:=private.inv_move(p_actor,d.id_producto,'venta',-d.cantidad,d.id_detalle,'Venta de producto',p_sale::text,cid);
  END IF;
  UPDATE public.movimiento_inventario SET precio_unitario_aplicado=d.precio_unitario,nombre_producto_aplicado=d.nombre WHERE id_movimiento=(m->>'id_movimiento')::uuid AND id_veterinaria=p_actor.id_veterinaria;
  UPDATE public.venta_preparada_detalle SET id_movimiento=(m->>'id_movimiento')::uuid WHERE id_detalle=d.id_detalle;
 END LOOP;
 UPDATE public.venta_preparada SET estado='entregada',entregado_en=now() WHERE id_venta=p_sale RETURNING * INTO sale;RETURN to_jsonb(sale);
END $$;

CREATE OR REPLACE FUNCTION private.report_rows(p_source text,p_filters jsonb,p_offset integer,p_export boolean)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
 tenant uuid := private.my_veterinaria();
 permission text;
 query_sql text;
 result jsonb;
 clinical boolean;
BEGIN
 IF tenant IS NULL OR private.is_superadmin(auth.uid()) OR NOT private.has_permission(CASE WHEN p_export THEN 'reportes.exportar' ELSE 'reportes.ver' END)
 THEN RAISE EXCEPTION 'Report access denied' USING ERRCODE='42501'; END IF;
 IF p_offset IS NULL OR p_offset<0 OR p_offset>100000 OR p_export IS NULL OR p_filters IS NULL OR jsonb_typeof(p_filters)<>'object'
 OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_filters) k WHERE k NOT IN ('desde','hasta','q','estado','id_medico','id_mascota','tipo','activo','vista'))
 THEN RAISE EXCEPTION 'Invalid report filters' USING ERRCODE='22023'; END IF;
 permission := CASE p_source
 WHEN 'propietarios' THEN 'propietarios.ver' WHEN 'pacientes' THEN 'pacientes.ver'
 WHEN 'citas' THEN 'citas.ver' WHEN 'consultas' THEN 'consultas.ver'
 WHEN 'diagnosticos' THEN 'diagnosticos.ver' WHEN 'medicamentos' THEN 'recetas.ver'
 WHEN 'vacunas' THEN 'vacunas.ver' WHEN 'desparasitaciones' THEN 'desparasitacion.ver'
 WHEN 'estudios' THEN 'estudios.ver' WHEN 'tratamientos' THEN 'tratamientos.ver'
 WHEN 'ventas' THEN 'inventario.vender' WHEN 'pagos' THEN 'pagos.ver' WHEN 'inventario' THEN 'inventario.ver'
 WHEN 'uso_inventario' THEN 'inventario.movimientos' WHEN 'productos_vendidos' THEN 'inventario.movimientos' WHEN 'movimientos' THEN 'inventario.movimientos' WHEN 'caducidades' THEN 'inventario.ver'
 WHEN 'compras' THEN 'compras.ver' WHEN 'proveedores' THEN 'proveedores.ver'
 WHEN 'ordenes' THEN 'orden_recepcion.ver' WHEN 'servicios' THEN 'servicios.ver'
 WHEN 'usuarios' THEN 'usuarios.ver' WHEN 'historial' THEN 'expediente.ver' END;
 IF permission IS NULL OR NOT private.has_permission(permission) THEN RAISE EXCEPTION 'Source access denied' USING ERRCODE='42501'; END IF;
 clinical := p_source IN ('consultas','diagnosticos','medicamentos','vacunas','desparasitaciones','estudios','tratamientos','historial');
 IF clinical AND NOT EXISTS(SELECT 1 FROM public.perfilusuario WHERE id=auth.uid() AND id_veterinaria=tenant AND rol IN ('admin','medico'))
 THEN RAISE EXCEPTION 'Clinical access denied' USING ERRCODE='42501'; END IF;
 IF p_source='ventas' THEN
  IF NOT private.has_permission('inventario.ver') OR NOT private.has_permission('pagos.ver') OR NOT EXISTS(SELECT 1 FROM public.perfilusuario WHERE id=auth.uid() AND id_veterinaria=tenant AND rol IN ('admin','recepcionista') AND activo) THEN RAISE EXCEPTION 'Sale report access denied' USING ERRCODE='42501';END IF;
  SELECT coalesce(jsonb_agg(data ORDER BY stamp DESC,sale_id,line_number),'[]') INTO result FROM (
   SELECT jsonb_build_object('id_venta',h->'id_venta','folio_venta',h->'folio_venta','fecha',h->'fecha','tipo_venta',h->'tipo_venta','cliente',h->'cliente_nombre','estado',h->'estado','id_pago',h->'id_pago',
    'producto',line->'nombre','cantidad',line->'cantidad','precio_unitario',line->'precio_unitario','subtotal',round((line->>'cantidad')::numeric*(line->>'precio_unitario')::numeric,2),
    'total_venta',h->'total_venta','total_pago',h->'total_pago','moneda',h->'moneda','tipo_cambio',h->'tipo_cambio','metodo',h->'metodo','usuario',h->'usuario') AS data,
    (h->>'fecha')::timestamptz AS stamp,h->>'id_venta' AS sale_id,line_number
   FROM private.sales_selected(tenant,p_filters) h CROSS JOIN LATERAL jsonb_array_elements(h->'detalles') WITH ORDINALITY x(line,line_number)
   ORDER BY stamp DESC,sale_id,line_number LIMIT 501 OFFSET p_offset
  ) rows;
  RETURN jsonb_build_object('filas',(SELECT coalesce(jsonb_agg(value ORDER BY ordinal),'[]') FROM jsonb_array_elements(result) WITH ORDINALITY x(value,ordinal) WHERE ordinal<=500),'hay_mas',jsonb_array_length(result)>500);
 END IF;
 IF p_source='historial' THEN
  RETURN private.cl_record_history((p_filters->>'id_mascota')::uuid,200,p_offset)
    || jsonb_build_object('filas',private.cl_record_history((p_filters->>'id_mascota')::uuid,200,p_offset)->'entradas');
 END IF;
 CASE p_source
 WHEN 'propietarios' THEN query_sql := $q$
 SELECT d.id_dueno AS _id,d.fecha_registro AS fecha,d.nombre,d.telefono,d.correo,d.direccion,d.fecha_nacimiento,d.sexo,
 CASE WHEN private.has_permission('pacientes.ver') THEN (SELECT count(*) FROM public.mascota m WHERE m.id_dueno=d.id_dueno) END AS mascotas,
 CASE WHEN private.has_permission('pacientes.ver') THEN (SELECT string_agg(m.nombre,', ' ORDER BY m.nombre) FROM public.mascota m WHERE m.id_dueno=d.id_dueno) END AS nombres_mascotas
 FROM public.dueno d WHERE d.id_veterinaria=$1 $q$;
 WHEN 'pacientes' THEN query_sql := $q$
 SELECT m.id_mascota AS _id,m.id_mascota,m.registrado_en AS fecha,m.nombre,m.especie,m.raza,m.sexo,m.fecha_nacimiento,
 extract(year FROM age(CURRENT_DATE,m.fecha_nacimiento)) AS edad_anios,m.peso_actual,d.nombre AS propietario,
 CASE WHEN private.has_permission('citas.ver') THEN (SELECT count(*) FROM public.cita a WHERE a.id_mascota=m.id_mascota AND a.id_veterinaria=$1) END AS citas,
 CASE WHEN private.has_permission('consultas.ver') THEN (SELECT count(*) FROM public.consulta c WHERE c.id_mascota=m.id_mascota AND c.id_veterinaria=$1) END AS consultas,
 CASE WHEN private.has_permission('consultas.ver') THEN (SELECT max(c.fecha_inicio) FROM public.consulta c WHERE c.id_mascota=m.id_mascota AND c.id_veterinaria=$1) END AS ultima_consulta,
 CASE WHEN private.has_permission('consultas.ver') AND private.has_permission('citas.ver') THEN
 (SELECT s.nombre FROM public.consulta c JOIN public.cita_servicio cs ON cs.id_cita=c.id_cita AND cs.id_veterinaria=$1 JOIN public.servicio s ON s.id_servicio=cs.id_servicio AND s.id_veterinaria=$1
 WHERE c.id_mascota=m.id_mascota AND c.id_veterinaria=$1 AND cs.estado='realizado' GROUP BY s.id_servicio,s.nombre ORDER BY count(*) DESC,s.nombre LIMIT 1) END AS servicio_mas_frecuente
 FROM public.mascota m JOIN public.dueno d ON d.id_dueno=m.id_dueno WHERE d.id_veterinaria=$1 $q$;
 WHEN 'citas' THEN query_sql := $q$
 SELECT c.id_cita AS _id,c.fecha_fin AT TIME ZONE 'America/Tijuana' AS _hasta,c.fecha_inicio AT TIME ZONE 'America/Tijuana' AS fecha,c.estado,c.id_medico,c.id_mascota,p.nombre AS medico,m.nombre AS paciente,d.nombre AS propietario,c.motivo,
 CASE WHEN private.has_permission('consultas.ver') THEN (SELECT k.id_consulta FROM public.consulta k WHERE k.id_cita=c.id_cita AND k.id_veterinaria=$1) END AS consulta_id,
 to_char(c.fecha_inicio AT TIME ZONE 'America/Tijuana','HH24:00') AS hora,
 (SELECT string_agg(v.nombre,', ') FROM public.cita_servicio s JOIN public.servicio v ON v.id_servicio=s.id_servicio AND v.id_veterinaria=$1 WHERE s.id_cita=c.id_cita AND s.id_veterinaria=$1) AS servicios,
 (SELECT coalesce(jsonb_agg(jsonb_build_object('nombre',v.nombre,'precio_aplicado',s.precio_aplicado,'estado',s.estado)),'[]') FROM public.cita_servicio s JOIN public.servicio v ON v.id_servicio=s.id_servicio AND v.id_veterinaria=$1 WHERE s.id_cita=c.id_cita AND s.id_veterinaria=$1) AS servicios_detalle
 FROM public.cita c LEFT JOIN public.mascota m ON m.id_mascota=c.id_mascota AND EXISTS(SELECT 1 FROM public.dueno owner_scope WHERE owner_scope.id_dueno=m.id_dueno AND owner_scope.id_veterinaria=$1) LEFT JOIN public.dueno d ON d.id_dueno=c.id_dueno AND d.id_veterinaria=$1 LEFT JOIN public.perfilusuario p ON p.id=c.id_medico AND p.id_veterinaria=$1 WHERE c.id_veterinaria=$1 $q$;
 WHEN 'consultas' THEN query_sql := $q$
 SELECT c.id_consulta AS _id,c.fecha_inicio AT TIME ZONE 'America/Tijuana' AS fecha,c.estado,c.id_medico,c.id_mascota,m.nombre AS paciente,d.nombre AS propietario,p.nombre AS medico,c.motivo_consulta AS motivo,
 CASE WHEN private.has_permission('diagnosticos.ver') THEN (SELECT g.descripcion FROM public.diagnostico g WHERE g.id_consulta=c.id_consulta AND g.id_veterinaria=$1 ORDER BY (g.tipo='definitivo') DESC,g.id_diagnostico LIMIT 1) END AS diagnostico_principal
 FROM public.consulta c JOIN public.mascota m ON m.id_mascota=c.id_mascota AND EXISTS(SELECT 1 FROM public.dueno owner_scope WHERE owner_scope.id_dueno=m.id_dueno AND owner_scope.id_veterinaria=$1) JOIN public.dueno d ON d.id_dueno=c.id_dueno AND d.id_veterinaria=$1 LEFT JOIN public.perfilusuario p ON p.id=c.id_medico AND p.id_veterinaria=$1 WHERE c.id_veterinaria=$1 $q$;
 WHEN 'diagnosticos' THEN query_sql := $q$
 SELECT g.id_diagnostico AS _id,g.fecha,g.descripcion AS diagnostico,g.tipo,g.id_mascota,g.id_medico,m.nombre AS paciente,p.nombre AS medico
 FROM public.diagnostico g LEFT JOIN public.mascota m ON m.id_mascota=g.id_mascota AND EXISTS(SELECT 1 FROM public.dueno owner_scope WHERE owner_scope.id_dueno=m.id_dueno AND owner_scope.id_veterinaria=$1) LEFT JOIN public.perfilusuario p ON p.id=g.id_medico AND p.id_veterinaria=$1 WHERE g.id_veterinaria=$1 $q$;
 WHEN 'medicamentos' THEN query_sql := $q$
 SELECT d.id_detalle AS _id,r.creado_en AS fecha,c.id_mascota,c.id_medico,m.nombre AS paciente,p.nombre AS medico,d.nombre_medicamento AS medicamento,d.principio_activo,d.dosis,d.frecuencia,d.duracion,d.indicaciones
 FROM public.receta_detalle d JOIN public.receta r ON r.id_receta=d.id_receta AND r.id_veterinaria=$1 JOIN public.consulta c ON c.id_consulta=r.id_consulta AND c.id_veterinaria=$1 JOIN public.mascota m ON m.id_mascota=c.id_mascota AND EXISTS(SELECT 1 FROM public.dueno owner_scope WHERE owner_scope.id_dueno=m.id_dueno AND owner_scope.id_veterinaria=$1) LEFT JOIN public.perfilusuario p ON p.id=c.id_medico AND p.id_veterinaria=$1 WHERE d.id_veterinaria=$1 $q$;
 WHEN 'vacunas' THEN query_sql := $q$
 SELECT v.id_vacuna AS _id,v.fecha_aplicacion AS fecha,v.nombre AS vacuna,v.proxima_aplicacion,v.id_mascota,m.nombre AS paciente FROM public.vacunacion v JOIN public.mascota m ON m.id_mascota=v.id_mascota AND EXISTS(SELECT 1 FROM public.dueno owner_scope WHERE owner_scope.id_dueno=m.id_dueno AND owner_scope.id_veterinaria=$1) WHERE v.id_veterinaria=$1 $q$;
 WHEN 'desparasitaciones' THEN query_sql := $q$
 SELECT v.id_desparasitacion AS _id,v.fecha,v.producto,v.proxima_fecha,v.id_mascota,m.nombre AS paciente FROM public.desparasitacion v JOIN public.mascota m ON m.id_mascota=v.id_mascota AND EXISTS(SELECT 1 FROM public.dueno owner_scope WHERE owner_scope.id_dueno=m.id_dueno AND owner_scope.id_veterinaria=$1) WHERE v.id_veterinaria=$1 $q$;
 WHEN 'estudios' THEN query_sql := $q$
 SELECT v.id_estudio AS _id,v.fecha,v.tipo,v.nombre,v.resultado,v.id_mascota,m.nombre AS paciente FROM public.estudio_clinico v JOIN public.mascota m ON m.id_mascota=v.id_mascota AND EXISTS(SELECT 1 FROM public.dueno owner_scope WHERE owner_scope.id_dueno=m.id_dueno AND owner_scope.id_veterinaria=$1) WHERE v.id_veterinaria=$1 $q$;
 WHEN 'tratamientos' THEN query_sql := $q$
 SELECT v.id_tratamiento AS _id,v.creado_en AS fecha,v.descripcion,v.indicaciones,v.duracion,c.id_mascota,m.nombre AS paciente FROM public.tratamiento v JOIN public.consulta c ON c.id_consulta=v.id_consulta AND c.id_veterinaria=$1 JOIN public.mascota m ON m.id_mascota=c.id_mascota AND EXISTS(SELECT 1 FROM public.dueno owner_scope WHERE owner_scope.id_dueno=m.id_dueno AND owner_scope.id_veterinaria=$1) WHERE v.id_veterinaria=$1 $q$;
 WHEN 'pagos' THEN query_sql := $q$
 SELECT p.id_pago AS _id,p.fecha_pago AS fecha,p.monto,m.tipo AS metodo,CASE WHEN p.id_venta IS NOT NULL THEN coalesce(p.detalle->>'cliente_nombre','Cliente de mostrador') ELSE p.detalle->'propietario'->>'nombre' END AS propietario,CASE WHEN p.id_venta IS NOT NULL THEN 'Venta de mostrador' ELSE p.detalle->'paciente'->>'nombre' END AS paciente,
 coalesce(p.detalle->'servicios','[]') AS servicios_detalle FROM public.pago p LEFT JOIN public.metododepago m ON m.id_metodopago=p.id_metodopago WHERE p.id_veterinaria=$1 $q$;
 WHEN 'inventario' THEN query_sql := $q$
 SELECT p.id_producto AS _id,p.nombre,p.tipo_producto AS tipo,p.sku,p.stock_actual,p.stock_minimo,p.precio_venta,p.activo,p.unidad,(private.stock_balance(p)->>'stock_disponible')::numeric AS stock_disponible,(private.stock_balance(p)->>'stock_no_disponible')::numeric AS stock_no_disponible,
 CASE WHEN private.has_permission('compras.ver') THEN p.precio_compra END AS precio_compra FROM public.producto p WHERE p.id_veterinaria=$1 $q$;
 WHEN 'uso_inventario' THEN query_sql := $q$
 SELECT v.id_movimiento AS _id,v.fecha,coalesce(v.nombre_producto_aplicado,p.nombre) AS producto,v.tipo,v.cantidad,v.motivo,v.id_receta_detalle,v.precio_unitario_aplicado,v.referencia FROM public.movimiento_inventario v JOIN public.producto p ON p.id_producto=v.id_producto AND p.id_veterinaria=$1 WHERE v.id_veterinaria=$1 AND v.tipo='uso_clinico' $q$;
 WHEN 'productos_vendidos' THEN query_sql := $q$
 SELECT v.id_movimiento AS _id,v.fecha,coalesce(v.nombre_producto_aplicado,p.nombre) AS producto,v.tipo,v.cantidad,v.motivo,v.id_receta_detalle,v.precio_unitario_aplicado,v.referencia FROM public.movimiento_inventario v JOIN public.producto p ON p.id_producto=v.id_producto AND p.id_veterinaria=$1 WHERE v.id_veterinaria=$1 AND (v.tipo='venta' OR (v.tipo='salida' AND v.id_receta_detalle IS NOT NULL)) $q$;
 WHEN 'movimientos' THEN query_sql := $q$
 SELECT v.id_movimiento AS _id,v.fecha,coalesce(v.nombre_producto_aplicado,p.nombre) AS producto,v.tipo,v.cantidad,v.motivo,v.id_receta_detalle,v.precio_unitario_aplicado,v.referencia FROM public.movimiento_inventario v JOIN public.producto p ON p.id_producto=v.id_producto AND p.id_veterinaria=$1 WHERE v.id_veterinaria=$1 $q$;
 WHEN 'caducidades' THEN query_sql := $q$
 SELECT l.id_lote AS _id,p.nombre AS producto,l.numero_lote,l.cantidad_actual,l.fecha_caducidad AS fecha,l.activo,
 CASE WHEN l.fecha_caducidad<CURRENT_DATE THEN 'vencido' WHEN l.fecha_caducidad<=CURRENT_DATE+30 THEN 'proximo' ELSE 'vigente' END AS estado FROM public.lote_inventario l JOIN public.producto p ON p.id_producto=l.id_producto AND p.id_veterinaria=$1 WHERE l.id_veterinaria=$1 $q$;
 WHEN 'compras' THEN query_sql := $q$
 SELECT c.id_compra AS _id,c.creado_en AS fecha,c.estado,v.nombre AS proveedor,c.referencia,
 (SELECT coalesce(sum(d.cantidad*d.precio_unitario),0) FROM public.compra_detalle d WHERE d.id_compra=c.id_compra AND d.id_veterinaria=$1) AS importe,
 (SELECT coalesce(sum(d.cantidad),0) FROM public.compra_detalle d WHERE d.id_compra=c.id_compra AND d.id_veterinaria=$1) AS cantidad,
 (SELECT string_agg(p.nombre,', ') FROM public.compra_detalle d JOIN public.producto p ON p.id_producto=d.id_producto AND p.id_veterinaria=$1 WHERE d.id_compra=c.id_compra AND d.id_veterinaria=$1) AS productos,
 (SELECT coalesce(jsonb_agg(jsonb_build_object('producto',p.nombre,'cantidad',d.cantidad)),'[]') FROM public.compra_detalle d JOIN public.producto p ON p.id_producto=d.id_producto AND p.id_veterinaria=$1 WHERE d.id_compra=c.id_compra AND d.id_veterinaria=$1) AS productos_detalle
 FROM public.compra c JOIN public.proveedor v ON v.id_proveedor=c.id_proveedor AND v.id_veterinaria=$1 WHERE c.id_veterinaria=$1 $q$;
 WHEN 'proveedores' THEN query_sql := $q$
 SELECT v.id_proveedor AS _id,v.creado_en AS fecha,v.nombre,v.telefono,v.correo,v.direccion,v.activo,
 CASE WHEN private.has_permission('compras.ver') THEN (SELECT count(*) FROM public.compra c WHERE c.id_proveedor=v.id_proveedor AND c.id_veterinaria=$1) END AS compras,
 CASE WHEN private.has_permission('compras.ver') THEN (SELECT sum(d.cantidad*d.precio_unitario) FROM public.compra c JOIN public.compra_detalle d ON d.id_compra=c.id_compra AND d.id_veterinaria=$1 WHERE c.id_proveedor=v.id_proveedor AND c.id_veterinaria=$1 AND c.estado='recibida') END AS monto_recibido,
 CASE WHEN private.has_permission('compras.ver') THEN (SELECT string_agg(DISTINCT p.nombre,', ') FROM public.compra c JOIN public.compra_detalle d ON d.id_compra=c.id_compra AND d.id_veterinaria=$1 JOIN public.producto p ON p.id_producto=d.id_producto AND p.id_veterinaria=$1 WHERE c.id_proveedor=v.id_proveedor AND c.id_veterinaria=$1 AND c.estado='recibida') END AS productos_suministrados FROM public.proveedor v WHERE v.id_veterinaria=$1 $q$;
 WHEN 'servicios' THEN query_sql := $q$ SELECT s.id_servicio AS _id,s.nombre,s.descripcion,s.costo AS precio,s.duracion_minutos,s.activo FROM public.servicio s WHERE s.id_veterinaria=$1 $q$;
 WHEN 'ordenes' THEN query_sql := $q$ SELECT o.id_orden AS _id,o.creado_en AS fecha,o.estado,o.contenido->'paciente'->>'nombre' AS paciente,o.contenido->'propietario'->>'nombre' AS propietario FROM public.orden_recepcion o WHERE o.id_veterinaria=$1 $q$;
 WHEN 'usuarios' THEN query_sql := $q$ SELECT p.id AS _id,p.nombre,u.email AS correo,p.telefono,p.rol,p.activo FROM public.perfilusuario p LEFT JOIN auth.users u ON u.id=p.id WHERE p.id_veterinaria=$1 $q$;
 END CASE;
 -- Only predefined SQL text is interpolated; all caller values remain parameters.
 EXECUTE 'SELECT coalesce(jsonb_agg(j ORDER BY j->>''_id''),''[]''::jsonb) FROM (
 SELECT to_jsonb(r) AS j FROM ('||query_sql||') r
 WHERE (NOT $2 ? ''desde'' OR CASE WHEN $4=''citas'' AND $2->>''vista''=''hoy'' THEN (to_jsonb(r)->>''_hasta'')::timestamp > ($2->>''desde'')::timestamp ELSE (to_jsonb(r)->>''fecha'')::date >= ($2->>''desde'')::date END)
 AND (NOT $2 ? ''hasta'' OR (to_jsonb(r)->>''fecha'')::date <= ($2->>''hasta'')::date)
 AND (NOT $2 ? ''q'' OR
 (SELECT string_agg(value,'' '') FROM jsonb_each_text(to_jsonb(r)) WHERE key=ANY(CASE $4
 WHEN ''propietarios'' THEN ARRAY[''nombre'',''telefono'']
 WHEN ''pacientes'' THEN ARRAY[''nombre'',''especie'',''raza'',''sexo'',''propietario'']
 WHEN ''citas'' THEN ARRAY[''paciente'',''propietario'',''medico'',''motivo'']
 WHEN ''consultas'' THEN ARRAY[''paciente'',''propietario'',''medico'']
 WHEN ''servicios'' THEN ARRAY[''nombre'',''descripcion'']
 WHEN ''usuarios'' THEN ARRAY[''nombre'',''correo'',''rol'']
 ELSE ARRAY[''nombre'',''producto'',''paciente'',''propietario'',''medico'',''proveedor''] END))
 ILIKE ''%''||replace(replace(replace($2->>''q'',''\'',''\\''),''%'',''\%''),''_'',''\_'')||''%''
 OR ($4=''propietarios'' AND private.has_permission(''pacientes.ver'') AND EXISTS(SELECT 1 FROM public.mascota m WHERE m.id_dueno=(to_jsonb(r)->>''_id'')::uuid AND lower(m.nombre) LIKE replace(replace(replace(lower($2->>''q''),''\'',''\\''),''%'',''\%''),''_'',''\_'')||''%'')))
 AND ($2->>''vista'' IS DISTINCT FROM ''pendientes'' OR to_jsonb(r)->>''estado'' IN (''programada'',''confirmada'',''en_espera'',''en_consulta''))
 AND (NOT $2 ? ''estado'' OR to_jsonb(r)->>''estado''=$2->>''estado'')
 AND (NOT $2 ? ''id_medico'' OR to_jsonb(r)->>''id_medico''=$2->>''id_medico'')
 AND (NOT $2 ? ''id_mascota'' OR to_jsonb(r)->>''id_mascota''=$2->>''id_mascota'')
 AND (NOT $2 ? ''tipo'' OR to_jsonb(r)->>''tipo''=$2->>''tipo'')
 AND (NOT $2 ? ''activo'' OR to_jsonb(r)->>''activo''=$2->>''activo'')
 ORDER BY to_jsonb(r)->>''_id'' LIMIT 501 OFFSET $3) page'
 INTO result USING tenant,p_filters,p_offset,p_source;
 RETURN jsonb_build_object('filas',(SELECT coalesce(jsonb_agg(v-'_id'-'_hasta' ORDER BY n),'[]') FROM jsonb_array_elements(result) WITH ORDINALITY x(v,n) WHERE n<=500),'hay_mas',jsonb_array_length(result)>500);
END;
$$;

REVOKE ALL ON FUNCTION private.valid_stock_unit(text),private.fractional_stock_unit(text),private.check_sale_quantity(uuid,uuid,numeric,boolean),private.stock_balance(public.producto),private.sales_entries(uuid),private.sales_selected(uuid,jsonb),private.inv_api_before_stock_reporting(text,jsonb),private.commerce_api_before_stock_reporting(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION private.inv_api(text,jsonb),private.commerce_api(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.inv_api(text,jsonb),private.commerce_api(text,jsonb) TO authenticated;
COMMIT;
