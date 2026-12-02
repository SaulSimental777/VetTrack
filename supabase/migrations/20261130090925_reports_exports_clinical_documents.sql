-- Prepared for review. This file is not applied automatically by the application.
BEGIN;
INSERT INTO public.permiso(clave,modulo,accion,descripcion)
VALUES ('reportes.exportar','reportes','exportar','Exportar reportes y listados autorizados a Excel');
INSERT INTO public.rol_permiso(rol,clave) VALUES ('admin','reportes.exportar');

ALTER TABLE public.dueno ADD COLUMN fecha_nacimiento date,
 ADD COLUMN sexo text CHECK (sexo IN ('masculino','femenino','otro','no_especificado'));
-- Historical patient registration dates are unknown: do not fabricate a backfill.
ALTER TABLE public.mascota ADD COLUMN registrado_en timestamptz;
ALTER TABLE public.mascota ALTER COLUMN registrado_en SET DEFAULT now();
ALTER TABLE public.dueno ADD CONSTRAINT dueno_birth_date_check CHECK (fecha_nacimiento <= CURRENT_DATE);

CREATE FUNCTION private.report_rows(p_source text,p_filters jsonb,p_offset integer,p_export boolean)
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
 WHEN 'pagos' THEN 'pagos.ver' WHEN 'inventario' THEN 'inventario.ver'
 WHEN 'uso_inventario' THEN 'inventario.movimientos' WHEN 'caducidades' THEN 'inventario.ver'
 WHEN 'compras' THEN 'compras.ver' WHEN 'proveedores' THEN 'proveedores.ver'
 WHEN 'ordenes' THEN 'orden_recepcion.ver' WHEN 'servicios' THEN 'servicios.ver'
 WHEN 'usuarios' THEN 'usuarios.ver' WHEN 'historial' THEN 'expediente.ver' END;
 IF permission IS NULL OR NOT private.has_permission(permission) THEN RAISE EXCEPTION 'Source access denied' USING ERRCODE='42501'; END IF;
 clinical := p_source IN ('consultas','diagnosticos','medicamentos','vacunas','desparasitaciones','estudios','tratamientos','historial');
 IF clinical AND NOT EXISTS(SELECT 1 FROM public.perfilusuario WHERE id=auth.uid() AND id_veterinaria=tenant AND rol IN ('admin','medico'))
 THEN RAISE EXCEPTION 'Clinical access denied' USING ERRCODE='42501'; END IF;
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
 SELECT p.id_pago AS _id,p.fecha_pago AS fecha,p.monto,m.tipo AS metodo,p.detalle->'propietario'->>'nombre' AS propietario,p.detalle->'paciente'->>'nombre' AS paciente,
 coalesce(p.detalle->'servicios','[]') AS servicios_detalle FROM public.pago p LEFT JOIN public.metododepago m ON m.id_metodopago=p.id_metodopago WHERE p.id_veterinaria=$1 $q$;
 WHEN 'inventario' THEN query_sql := $q$
 SELECT p.id_producto AS _id,p.nombre,p.tipo_producto AS tipo,p.sku,p.stock_actual,p.stock_minimo,p.precio_venta,p.activo,
 CASE WHEN private.has_permission('compras.ver') THEN p.precio_compra END AS precio_compra FROM public.producto p WHERE p.id_veterinaria=$1 $q$;
 WHEN 'uso_inventario' THEN query_sql := $q$
 SELECT v.id_movimiento AS _id,v.fecha,p.nombre AS producto,v.tipo,v.cantidad,v.motivo FROM public.movimiento_inventario v JOIN public.producto p ON p.id_producto=v.id_producto AND p.id_veterinaria=$1 WHERE v.id_veterinaria=$1 AND v.tipo IN ('uso_clinico','salida','venta') $q$;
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
REVOKE ALL ON FUNCTION private.report_rows(text,jsonb,integer,boolean) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION private.report_rows(text,jsonb,integer,boolean) TO authenticated;
CREATE FUNCTION public.vettrack_report_rows(p_source text,p_filters jsonb DEFAULT '{}',p_offset integer DEFAULT 0,p_export boolean DEFAULT false)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $$ SELECT private.report_rows(p_source,p_filters,p_offset,p_export) $$;
REVOKE ALL ON FUNCTION public.vettrack_report_rows(text,jsonb,integer,boolean) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.vettrack_report_rows(text,jsonb,integer,boolean) TO authenticated;

-- Only future documents receive the new format; immutable historical snapshots remain intact.
CREATE FUNCTION private.phase9_document_style() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE email text;
BEGIN
 SELECT correo INTO email FROM public.veterinaria WHERE id_veterinaria=NEW.id_veterinaria;
 NEW.contenido := NEW.contenido || jsonb_build_object('pdf_version',3);
 IF NEW.tipo='orden_recepcion' THEN
  NEW.contenido := jsonb_set(NEW.contenido,'{clinica}',coalesce(NEW.contenido->'clinica','{}')||jsonb_build_object('correo',email));
 ELSE
  NEW.contenido := jsonb_set(NEW.contenido,'{contexto,clinica}',coalesce(NEW.contenido->'contexto'->'clinica','{}')||jsonb_build_object('correo',email));
 END IF;
 RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.phase9_document_style() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER zz_phase9_document_style BEFORE INSERT ON public.documento_clinico FOR EACH ROW EXECUTE FUNCTION private.phase9_document_style();
COMMIT;
