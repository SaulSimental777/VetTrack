BEGIN;

-- Add a layout marker only when producing new clinical snapshots. Historical v6
-- documents keep their original block renderer; closing rules are untouched.
ALTER FUNCTION private.cl_raw(uuid) RENAME TO cl_raw_before_final_round;
CREATE FUNCTION private.cl_raw(p_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT private.cl_raw_before_final_round(p_id)||jsonb_build_object('pdf_medication_layout','table_v1');
$$;
REVOKE ALL ON FUNCTION private.cl_raw_before_final_round(uuid),private.cl_raw(uuid) FROM PUBLIC,anon,authenticated,service_role;

-- Only the four explicitly corrected report sources change. Other sources,
-- including Payments, retain their existing SQL and authorization contracts.
ALTER FUNCTION private.report_rows(text,jsonb,integer,boolean) RENAME TO report_rows_before_final_round;
CREATE FUNCTION private.report_rows(p_source text,p_filters jsonb,p_offset integer,p_export boolean)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE tenant uuid:=private.my_veterinaria();query_sql text;result jsonb;permission text;
BEGIN
 IF p_source IS NULL OR p_source NOT IN ('uso_inventario','movimientos','productos_vendidos','compras') THEN
  RETURN private.report_rows_before_final_round(p_source,p_filters,p_offset,p_export);
 END IF;
 permission:=CASE WHEN p_source='compras' THEN 'compras.ver' ELSE 'inventario.movimientos' END;
 IF tenant IS NULL OR private.is_superadmin(auth.uid()) OR NOT private.has_permission(CASE WHEN p_export THEN 'reportes.exportar' ELSE 'reportes.ver' END) OR NOT private.has_permission(permission) THEN RAISE EXCEPTION 'Report access denied' USING ERRCODE='42501';END IF;
 IF p_offset IS NULL OR p_offset<0 OR p_offset>100000 OR p_export IS NULL OR p_filters IS NULL OR jsonb_typeof(p_filters)<>'object'
 OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_filters) k WHERE k NOT IN ('desde','hasta','q','estado','id_medico','id_mascota','tipo','activo','vista')) THEN RAISE EXCEPTION 'Invalid report filters' USING ERRCODE='22023';END IF;
 IF p_source='productos_vendidos' THEN
  SELECT coalesce(jsonb_agg(data ORDER BY stamp DESC,sale_id,line_number),'[]') INTO result FROM (
   SELECT jsonb_build_object('id_venta',h->'id_venta','id_pago',h->'id_pago','id_producto',line->'id_producto','fecha',h->'fecha','estado',h->'estado','tipo_venta',h->'tipo_venta','producto',line->'nombre','cantidad',line->'cantidad','precio_unitario',line->'precio_unitario','subtotal',round((line->>'cantidad')::numeric*(line->>'precio_unitario')::numeric,2),'metodo',h->'metodo') AS data,
   (h->>'fecha')::timestamptz stamp,h->>'id_venta' sale_id,line_number
   FROM private.sales_selected(tenant,p_filters) h CROSS JOIN LATERAL jsonb_array_elements(h->'detalles') WITH ORDINALITY x(line,line_number)
   WHERE h->>'estado'='pagada' AND h->>'id_pago' IS NOT NULL
   ORDER BY stamp DESC,sale_id,line_number LIMIT 501 OFFSET p_offset
  ) rows;
 ELSE
  IF p_source='compras' THEN query_sql:=$q$
   SELECT c.id_compra AS _id,c.creado_en AS fecha,c.estado,v.nombre AS proveedor,c.referencia,
    (SELECT coalesce(sum(d.cantidad*d.precio_unitario),0) FROM public.compra_detalle d WHERE d.id_compra=c.id_compra AND d.id_veterinaria=$1) AS importe,
    (SELECT coalesce(sum(d.cantidad),0) FROM public.compra_detalle d WHERE d.id_compra=c.id_compra AND d.id_veterinaria=$1) AS cantidad,
    (SELECT string_agg(p.nombre,', ') FROM public.compra_detalle d JOIN public.producto p ON p.id_producto=d.id_producto AND p.id_veterinaria=$1 WHERE d.id_compra=c.id_compra AND d.id_veterinaria=$1) AS productos,
    (SELECT coalesce(jsonb_agg(jsonb_build_object('producto',p.nombre,'cantidad',d.cantidad)),'[]') FROM public.compra_detalle d JOIN public.producto p ON p.id_producto=d.id_producto AND p.id_veterinaria=$1 WHERE d.id_compra=c.id_compra AND d.id_veterinaria=$1) AS productos_detalle
   FROM public.compra c JOIN public.proveedor v ON v.id_proveedor=c.id_proveedor AND v.id_veterinaria=$1 WHERE c.id_veterinaria=$1 $q$;
  ELSE query_sql:=$q$
   SELECT v.id_movimiento AS _id,v.fecha,coalesce(v.nombre_producto_aplicado,p.nombre) AS producto,v.tipo,v.cantidad,v.motivo,v.id_receta_detalle,v.precio_unitario_aplicado,v.referencia,u.nombre AS usuario
   FROM public.movimiento_inventario v JOIN public.producto p ON p.id_producto=v.id_producto AND p.id_veterinaria=$1
   LEFT JOIN public.perfilusuario u ON u.id=v.id_usuario AND u.id_veterinaria=v.id_veterinaria
   WHERE v.id_veterinaria=$1 AND ($4='movimientos' OR v.tipo='uso_clinico') $q$;
  END IF;
  -- Indexable Tijuana day bounds, rather than truncating a UTC timestamp to date.
  EXECUTE 'SELECT coalesce(jsonb_agg(to_jsonb(r)-''_id'' ORDER BY r.fecha DESC,r._id),''[]'') FROM (
   SELECT * FROM ('||query_sql||') source
   WHERE (NOT $2?''desde'' OR fecha>=((($2->>''desde'')::date)::timestamp AT TIME ZONE ''America/Tijuana''))
   AND (NOT $2?''hasta'' OR fecha<(((($2->>''hasta'')::date+1))::timestamp AT TIME ZONE ''America/Tijuana''))
   AND (NOT $2?''q'' OR concat_ws('' '',to_jsonb(source)->>''producto'',to_jsonb(source)->>''proveedor'',to_jsonb(source)->>''referencia'') ILIKE ''%''||replace(replace(replace($2->>''q'',''\'',''\\''),''%'',''\%''),''_'',''\_'')||''%'')
   AND (NOT $2?''estado'' OR to_jsonb(source)->>''estado''=$2->>''estado'')
   AND (NOT $2?''tipo'' OR to_jsonb(source)->>''tipo''=$2->>''tipo'')
   AND (NOT $2?''id_medico'' OR to_jsonb(source)->>''id_medico''=$2->>''id_medico'')
   AND (NOT $2?''id_mascota'' OR to_jsonb(source)->>''id_mascota''=$2->>''id_mascota'')
   AND (NOT $2?''activo'' OR to_jsonb(source)->>''activo''=$2->>''activo'')
   ORDER BY fecha DESC,_id LIMIT 501 OFFSET $3) r'
  INTO result USING tenant,p_filters,p_offset,p_source;
 END IF;
 RETURN jsonb_build_object('filas',(SELECT coalesce(jsonb_agg(v ORDER BY n),'[]') FROM jsonb_array_elements(result) WITH ORDINALITY x(v,n) WHERE n<=500),'hay_mas',jsonb_array_length(result)>500);
END $$;

-- Patient profile weight follows the most recent valid consultation, never the
-- most recently edited older consultation. Existing rows/snapshots are not backfilled.
CREATE INDEX consulta_paciente_peso_reciente_idx ON public.consulta(id_mascota,id_veterinaria,fecha_inicio DESC,id_consulta DESC) WHERE peso>0;
CREATE FUNCTION private.sync_patient_weight() RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE latest numeric;BEGIN
 PERFORM 1 FROM public.mascota m JOIN public.dueno d ON d.id_dueno=m.id_dueno WHERE m.id_mascota=NEW.id_mascota AND d.id_veterinaria=NEW.id_veterinaria FOR UPDATE OF m;
 IF NOT FOUND THEN RETURN NEW;END IF;
 SELECT peso INTO latest FROM public.consulta WHERE id_mascota=NEW.id_mascota AND id_veterinaria=NEW.id_veterinaria AND peso>0 AND peso<100000 ORDER BY fecha_inicio DESC,id_consulta DESC LIMIT 1;
 IF latest IS NOT NULL THEN UPDATE public.mascota SET peso_actual=latest WHERE id_mascota=NEW.id_mascota AND peso_actual IS DISTINCT FROM latest;END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER consultation_patient_weight AFTER UPDATE OF peso,estado,fecha_inicio ON public.consulta FOR EACH ROW EXECUTE FUNCTION private.sync_patient_weight();

-- Multiple study attachments already fit archivo_clinica.contexto_id. Preserve
-- single-file legacy links; no second attachment table or clinical row is created.
ALTER TABLE public.archivo_clinica DROP CONSTRAINT archivo_clinica_mime_check;
ALTER TABLE public.archivo_clinica ADD CONSTRAINT archivo_clinica_mime_check CHECK(
 mime IN ('application/pdf','image/png','image/jpeg') OR (categoria='estudios_resultado' AND mime IN ('application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','text/csv')));
UPDATE storage.buckets SET allowed_mime_types=ARRAY['application/pdf','image/png','image/jpeg','application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','text/csv'] WHERE id='clinic-files';

CREATE FUNCTION private.study_files(p_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE tenant uuid:=private.my_veterinaria();study public.estudio_clinico;result jsonb;BEGIN
 IF tenant IS NULL OR NOT private.cl_can('estudios.ver') THEN RAISE EXCEPTION 'Clinical access denied' USING ERRCODE='42501';END IF;
 SELECT * INTO study FROM public.estudio_clinico WHERE id_estudio=p_id AND id_veterinaria=tenant;
 IF NOT FOUND THEN RAISE EXCEPTION 'Estudio no encontrado' USING ERRCODE='P0002';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id_archivo',f.id_archivo,'nombre',f.nombre,'mime',f.mime,'tamano',f.tamano,'estado',f.estado,'creado_en',f.creado_en,'cargado_por',p.nombre) ORDER BY f.creado_en,f.id_archivo),'[]') INTO result
 FROM public.archivo_clinica f LEFT JOIN public.perfilusuario p ON p.id=f.creado_por AND p.id_veterinaria=f.id_veterinaria
 WHERE f.id_veterinaria=tenant AND f.estado='listo' AND private.can_file(f.id_archivo) AND ((f.categoria='estudios_resultado' AND f.contexto_id=study.id_estudio) OR f.id_archivo=study.archivo_adjunto);
 RETURN result;
END $$;
CREATE FUNCTION public.vettrack_archivos_estudio(p_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT private.study_files(p_id); $$;

ALTER FUNCTION private.platform_api(text,jsonb) RENAME TO platform_api_before_final_round;
CREATE FUNCTION private.platform_api(p_operacion text,p_datos jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;f public.archivo_clinica;id uuid;parent uuid;extension text;BEGIN
 IF p_operacion<>'archivo_preparar' OR p_datos->>'categoria' IS DISTINCT FROM 'estudios_resultado' OR p_datos->>'mime' NOT IN ('application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','text/csv') THEN RETURN private.platform_api_before_final_round(p_operacion,p_datos);END IF;
 PERFORM private.op_body(p_datos,ARRAY['categoria','contexto_id','nombre','mime','tamano']);
 actor:=private.support_actor();parent:=(p_datos->>'contexto_id')::uuid;
 IF NOT private.clinical_file_access('estudios_resultado',parent,true) THEN RAISE EXCEPTION 'Registro clínico no disponible' USING ERRCODE='42501';END IF;
 extension:=CASE p_datos->>'mime' WHEN 'application/vnd.ms-excel' THEN '.xls' WHEN 'text/csv' THEN '.csv' ELSE '.xlsx' END;id:=gen_random_uuid();
 INSERT INTO public.archivo_clinica(id_archivo,id_veterinaria,categoria,contexto_id,bucket,ruta,nombre,mime,tamano,creado_por)
 VALUES(id,actor.id_veterinaria,'estudios_resultado',parent,'clinic-files',actor.id_veterinaria::text||'/estudios_resultado/'||id::text||extension,btrim(p_datos->>'nombre'),p_datos->>'mime',(p_datos->>'tamano')::integer,actor.id) RETURNING * INTO f;
 RETURN to_jsonb(f);
END $$;

REVOKE ALL ON FUNCTION private.report_rows_before_final_round(text,jsonb,integer,boolean),private.sync_patient_weight(),private.platform_api_before_final_round(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION private.study_files(uuid),public.vettrack_archivos_estudio(uuid),private.report_rows(text,jsonb,integer,boolean),private.platform_api(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.study_files(uuid),public.vettrack_archivos_estudio(uuid),private.report_rows(text,jsonb,integer,boolean),private.platform_api(text,jsonb) TO authenticated;
COMMIT;
