BEGIN;

-- Existing rows remain explicitly legacy: no invented origin, evidence or price.
ALTER TABLE public.veterinaria ADD COLUMN tipo_cambio_caja numeric(12,4)
 CHECK(tipo_cambio_caja>0 AND tipo_cambio_caja<=10000);
ALTER TABLE public.movimiento_inventario ADD COLUMN nombre_producto_aplicado text;
ALTER TABLE public.movimiento_inventario ADD CONSTRAINT movimiento_id_tenant_key UNIQUE(id_movimiento,id_veterinaria);

ALTER TABLE public.vacunacion ALTER COLUMN id_consulta DROP NOT NULL,
 ADD COLUMN registro_tipo text NOT NULL DEFAULT 'legacy' CHECK(registro_tipo IN ('legacy','antecedente','aplicacion')),
 ADD COLUMN origen text CHECK(origen IN ('esta_clinica','externo','cartilla','propietario')),
 ADD COLUMN evidencia text CHECK(evidencia IN ('verificada','referida')),
 ADD COLUMN registrado_por uuid REFERENCES auth.users(id),ADD COLUMN registrado_en timestamptz,
 ADD COLUMN idempotencia uuid,ADD COLUMN solicitud jsonb,ADD COLUMN auditoria jsonb NOT NULL DEFAULT '[]',ADD COLUMN id_producto uuid,ADD COLUMN id_movimiento uuid,ADD COLUMN archivo_adjunto uuid,
 ADD CONSTRAINT vacuna_producto_tenant_fk FOREIGN KEY(id_producto,id_veterinaria) REFERENCES public.producto(id_producto,id_veterinaria),
 ADD CONSTRAINT vacuna_movimiento_tenant_fk FOREIGN KEY(id_movimiento,id_veterinaria) REFERENCES public.movimiento_inventario(id_movimiento,id_veterinaria),
 ADD CONSTRAINT vacuna_archivo_tenant_fk FOREIGN KEY(archivo_adjunto,id_veterinaria) REFERENCES public.archivo_clinica(id_archivo,id_veterinaria),
 ADD CONSTRAINT vacuna_registro_check CHECK(registro_tipo='legacy' OR (origen IS NOT NULL AND evidencia IS NOT NULL AND registrado_por IS NOT NULL AND registrado_en IS NOT NULL AND idempotencia IS NOT NULL AND
  ((registro_tipo='antecedente' AND id_consulta IS NULL AND id_producto IS NULL AND id_movimiento IS NULL) OR (registro_tipo='aplicacion' AND id_consulta IS NOT NULL AND origen='esta_clinica' AND ((id_producto IS NULL AND id_movimiento IS NULL) OR (id_producto IS NOT NULL AND id_movimiento IS NOT NULL))))));
ALTER TABLE public.desparasitacion ALTER COLUMN id_consulta DROP NOT NULL,
 ADD COLUMN registro_tipo text NOT NULL DEFAULT 'legacy' CHECK(registro_tipo IN ('legacy','antecedente','aplicacion')),
 ADD COLUMN origen text CHECK(origen IN ('esta_clinica','externo','cartilla','propietario')),
 ADD COLUMN evidencia text CHECK(evidencia IN ('verificada','referida')),
 ADD COLUMN registrado_por uuid REFERENCES auth.users(id),ADD COLUMN registrado_en timestamptz,
 ADD COLUMN idempotencia uuid,ADD COLUMN solicitud jsonb,ADD COLUMN auditoria jsonb NOT NULL DEFAULT '[]',ADD COLUMN id_producto uuid,ADD COLUMN id_movimiento uuid,ADD COLUMN archivo_adjunto uuid,
 ADD CONSTRAINT desparasita_producto_tenant_fk FOREIGN KEY(id_producto,id_veterinaria) REFERENCES public.producto(id_producto,id_veterinaria),
 ADD CONSTRAINT desparasita_movimiento_tenant_fk FOREIGN KEY(id_movimiento,id_veterinaria) REFERENCES public.movimiento_inventario(id_movimiento,id_veterinaria),
 ADD CONSTRAINT desparasita_archivo_tenant_fk FOREIGN KEY(archivo_adjunto,id_veterinaria) REFERENCES public.archivo_clinica(id_archivo,id_veterinaria),
 ADD CONSTRAINT desparasita_registro_check CHECK(registro_tipo='legacy' OR (origen IS NOT NULL AND evidencia IS NOT NULL AND registrado_por IS NOT NULL AND registrado_en IS NOT NULL AND idempotencia IS NOT NULL AND
  ((registro_tipo='antecedente' AND id_consulta IS NULL AND id_producto IS NULL AND id_movimiento IS NULL) OR (registro_tipo='aplicacion' AND id_consulta IS NOT NULL AND origen='esta_clinica' AND ((id_producto IS NULL AND id_movimiento IS NULL) OR (id_producto IS NOT NULL AND id_movimiento IS NOT NULL))))));
CREATE UNIQUE INDEX vacuna_operacion_uidx ON public.vacunacion(id_veterinaria,idempotencia);
CREATE UNIQUE INDEX desparasita_operacion_uidx ON public.desparasitacion(id_veterinaria,idempotencia);
CREATE UNIQUE INDEX vacuna_movimiento_uidx ON public.vacunacion(id_movimiento,id_veterinaria);
CREATE UNIQUE INDEX desparasita_movimiento_uidx ON public.desparasitacion(id_movimiento,id_veterinaria);
CREATE INDEX vacuna_producto_idx ON public.vacunacion(id_producto,id_veterinaria);
CREATE INDEX desparasita_producto_idx ON public.desparasitacion(id_producto,id_veterinaria);
CREATE INDEX vacuna_archivo_idx ON public.vacunacion(archivo_adjunto,id_veterinaria);
CREATE INDEX desparasita_archivo_idx ON public.desparasitacion(archivo_adjunto,id_veterinaria);
CREATE INDEX vacuna_actor_idx ON public.vacunacion(registrado_por);
CREATE INDEX desparasita_actor_idx ON public.desparasitacion(registrado_por);

ALTER TABLE public.estudio_clinico ALTER COLUMN id_consulta DROP NOT NULL,ALTER COLUMN fecha DROP NOT NULL,
 ADD COLUMN estado text NOT NULL DEFAULT 'legacy' CHECK(estado IN ('legacy','solicitado','finalizado')),
 ADD COLUMN origen text CHECK(origen IN ('esta_clinica','externo')),
 ADD COLUMN indicacion text,ADD COLUMN fecha_solicitud date,
 ADD COLUMN solicitado_por uuid REFERENCES auth.users(id),ADD COLUMN solicitado_en timestamptz,
 ADD COLUMN registrado_por uuid REFERENCES auth.users(id),ADD COLUMN registrado_en timestamptz,
 ADD COLUMN completado_por uuid REFERENCES auth.users(id),ADD COLUMN completado_en timestamptz,
 ADD COLUMN auditoria jsonb NOT NULL DEFAULT '[]',ADD COLUMN idempotencia uuid,ADD COLUMN solicitud jsonb,
 ADD CONSTRAINT estudio_ciclo_check CHECK(estado='legacy' OR (origen IS NOT NULL AND registrado_por IS NOT NULL AND registrado_en IS NOT NULL AND idempotencia IS NOT NULL AND
  ((estado='solicitado' AND origen='esta_clinica' AND nullif(btrim(indicacion),'') IS NOT NULL AND id_consulta IS NOT NULL AND fecha_solicitud IS NOT NULL AND solicitado_por IS NOT NULL AND solicitado_en IS NOT NULL AND fecha IS NULL AND resultado IS NULL AND archivo_adjunto IS NULL AND archivo_url IS NULL AND completado_en IS NULL) OR
   (estado='finalizado' AND fecha IS NOT NULL AND nullif(btrim(resultado),'') IS NOT NULL AND completado_por IS NOT NULL AND completado_en IS NOT NULL))));
CREATE UNIQUE INDEX estudio_operacion_uidx ON public.estudio_clinico(id_veterinaria,idempotencia);
CREATE INDEX estudio_registrado_por_idx ON public.estudio_clinico(registrado_por);
CREATE INDEX estudio_solicitado_por_idx ON public.estudio_clinico(solicitado_por);
CREATE INDEX estudio_completado_por_idx ON public.estudio_clinico(completado_por);

CREATE TABLE public.resolucion_entrega(
 id_resolucion uuid PRIMARY KEY DEFAULT gen_random_uuid(),id_veterinaria uuid NOT NULL,
 id_orden uuid NOT NULL,id_detalle uuid NOT NULL,motivo text NOT NULL CHECK(motivo IN ('propietario_no_desea','sin_existencia','otro')),
 detalle text CHECK(length(detalle)<=2000),prescripcion_snapshot jsonb NOT NULL,registrado_por uuid NOT NULL,registrado_en timestamptz NOT NULL DEFAULT now(),
 UNIQUE(id_orden,id_detalle),CHECK(motivo<>'otro' OR nullif(btrim(detalle),'') IS NOT NULL),
 FOREIGN KEY(id_orden,id_veterinaria) REFERENCES public.orden_recepcion(id_orden,id_veterinaria),
 FOREIGN KEY(registrado_por,id_veterinaria) REFERENCES public.perfilusuario(id,id_veterinaria));
CREATE INDEX resolucion_entrega_detalle_idx ON public.resolucion_entrega(id_detalle,id_veterinaria);
CREATE INDEX resolucion_entrega_orden_idx ON public.resolucion_entrega(id_orden,id_veterinaria);
CREATE INDEX resolucion_entrega_actor_idx ON public.resolucion_entrega(registrado_por,id_veterinaria);
CREATE INDEX resolucion_entrega_tenant_idx ON public.resolucion_entrega(id_veterinaria);
ALTER TABLE public.resolucion_entrega ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.resolucion_entrega FROM PUBLIC,anon,authenticated;
GRANT ALL ON public.resolucion_entrega TO service_role;
CREATE POLICY resolution_read ON public.resolucion_entrega FOR SELECT TO authenticated
 USING(id_veterinaria=(SELECT private.my_veterinaria()) AND (SELECT private.has_permission('orden_recepcion.ver')));

ALTER TABLE public.archivo_clinica DROP CONSTRAINT archivo_clinica_categoria_check;
ALTER TABLE public.archivo_clinica ADD CONSTRAINT archivo_clinica_categoria_check
 CHECK(categoria IN ('logo','compras','estudios','soporte','vacunas','desparasitacion','estudios_resultado'));

-- Defaults classify only rows present during this migration, never future inserts.
ALTER TABLE public.vacunacion ALTER COLUMN registro_tipo DROP DEFAULT;
ALTER TABLE public.desparasitacion ALTER COLUMN registro_tipo DROP DEFAULT;
ALTER TABLE public.estudio_clinico ALTER COLUMN estado DROP DEFAULT;

CREATE FUNCTION private.clinical_record_scope() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE tenant uuid;movement public.movimiento_inventario;record_id uuid;record_kind text;BEGIN
 IF (TG_OP='INSERT' AND coalesce(to_jsonb(NEW)->>'registro_tipo',to_jsonb(NEW)->>'estado')='legacy')
 OR (TG_OP='UPDATE' AND coalesce(to_jsonb(NEW)->>'registro_tipo',to_jsonb(NEW)->>'estado')='legacy' AND coalesce(to_jsonb(OLD)->>'registro_tipo',to_jsonb(OLD)->>'estado') IS DISTINCT FROM 'legacy') THEN
  RAISE EXCEPTION 'Las altas clínicas requieren el nuevo flujo' USING ERRCODE='22023';END IF;
 SELECT d.id_veterinaria INTO tenant FROM public.mascota m JOIN public.dueno d USING(id_dueno) WHERE m.id_mascota=NEW.id_mascota;
 IF tenant IS DISTINCT FROM NEW.id_veterinaria THEN RAISE EXCEPTION 'Paciente fuera de la clínica' USING ERRCODE='23514';END IF;
 IF NEW.id_consulta IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.consulta c WHERE c.id_consulta=NEW.id_consulta AND c.id_mascota=NEW.id_mascota AND c.id_veterinaria=tenant) THEN RAISE EXCEPTION 'Consulta fuera del paciente o clínica' USING ERRCODE='23514';END IF;
 IF TG_TABLE_NAME<>'estudio_clinico' THEN
  IF TG_OP='UPDATE' AND OLD.id_movimiento IS NOT NULL AND (to_jsonb(NEW)-ARRAY['archivo_adjunto','auditoria']) IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['archivo_adjunto','auditoria']) THEN RAISE EXCEPTION 'La aplicación física es inmutable' USING ERRCODE='23514';END IF;
  IF NEW.id_movimiento IS NOT NULL THEN
   SELECT * INTO movement FROM public.movimiento_inventario WHERE id_movimiento=NEW.id_movimiento AND id_veterinaria=tenant;
   record_id:=CASE TG_TABLE_NAME WHEN 'vacunacion' THEN (to_jsonb(NEW)->>'id_vacuna')::uuid ELSE (to_jsonb(NEW)->>'id_desparasitacion')::uuid END;
   record_kind:=CASE TG_TABLE_NAME WHEN 'vacunacion' THEN 'vacuna' ELSE 'desparasitacion' END;
   IF movement.id_consulta IS DISTINCT FROM NEW.id_consulta OR movement.id_producto IS DISTINCT FROM NEW.id_producto OR movement.tipo<>'uso_clinico'
    OR movement.idempotencia IS DISTINCT FROM record_id OR movement.referencia IS DISTINCT FROM record_kind||':'||record_id::text THEN RAISE EXCEPTION 'Movimiento no corresponde a la aplicación' USING ERRCODE='23514';END IF;
  END IF;
 END IF;
 IF TG_OP='UPDATE' THEN
  NEW.auditoria:=OLD.auditoria||jsonb_build_array(jsonb_build_object('usuario',auth.uid(),'fecha',now(),'antes',to_jsonb(OLD)-'auditoria','despues',to_jsonb(NEW)-'auditoria'));
 END IF;RETURN NEW;
END $$;
CREATE TRIGGER clinical_scope BEFORE INSERT OR UPDATE ON public.vacunacion FOR EACH ROW EXECUTE FUNCTION private.clinical_record_scope();
CREATE TRIGGER clinical_scope BEFORE INSERT OR UPDATE ON public.desparasitacion FOR EACH ROW EXECUTE FUNCTION private.clinical_record_scope();
CREATE TRIGGER clinical_scope BEFORE INSERT OR UPDATE ON public.estudio_clinico FOR EACH ROW EXECUTE FUNCTION private.clinical_record_scope();

CREATE FUNCTION private.clinical_patient(p_id uuid,p_permission text) RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;patient uuid;BEGIN
 actor:=private.lock_actor(p_permission);
 IF NOT private.cl_can(p_permission) THEN RAISE EXCEPTION 'Acceso clínico requerido' USING ERRCODE='42501';END IF;
 SELECT m.id_mascota INTO patient FROM public.mascota m JOIN public.dueno d USING(id_dueno)
 WHERE m.id_mascota=p_id AND d.id_veterinaria=actor.id_veterinaria FOR UPDATE OF m;
 IF patient IS NULL THEN RAISE EXCEPTION 'Paciente no encontrado' USING ERRCODE='P0002';END IF;
 RETURN actor.id_veterinaria;
END $$;

CREATE FUNCTION private.clinical_preventive(p_kind text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;tenant uuid;patient uuid;cid uuid;rid uuid;module text;tab text;pk text;existing jsonb;row_data jsonb;movement jsonb;editing boolean;mode text;key uuid;actual_lot text;BEGIN
 module:=CASE p_kind WHEN 'vacuna' THEN 'vacunas' WHEN 'desparasitacion' THEN 'desparasitacion' END;
 IF module IS NULL THEN RAISE EXCEPTION 'Registro preventivo inválido' USING ERRCODE='22023';END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each_text(p_data) v WHERE length(v.value)>20000) THEN RAISE EXCEPTION 'Dato clínico demasiado largo' USING ERRCODE='22023';END IF;
 PERFORM private.op_body(p_data,ARRAY['id','id_mascota','id_consulta','idempotencia','registro_tipo','origen','evidencia','nombre','laboratorio','lote','fecha_aplicacion','proxima_aplicacion','producto','dosis','peso','fecha','proxima_fecha','observaciones','id_producto','cantidad','archivo_adjunto']);
 tab:=CASE p_kind WHEN 'vacuna' THEN 'vacunacion' ELSE 'desparasitacion' END;pk:=CASE p_kind WHEN 'vacuna' THEN 'id_vacuna' ELSE 'id_desparasitacion' END;
 editing:=nullif(p_data->>'id','') IS NOT NULL;
 patient:=(p_data->>'id_mascota')::uuid;cid:=(p_data->>'id_consulta')::uuid;mode:=p_data->>'registro_tipo';key:=(p_data->>'idempotencia')::uuid;
 tenant:=private.clinical_patient(patient,module||CASE WHEN editing THEN '.editar' ELSE '.crear' END);
 IF editing THEN
  EXECUTE format('SELECT to_jsonb(t) FROM public.%I t WHERE %I=$1 AND id_veterinaria=$2 FOR UPDATE',tab,pk) INTO existing USING (p_data->>'id')::uuid,tenant;
  IF existing IS NULL OR existing->>'id_mascota' IS DISTINCT FROM patient::text OR existing->>'id_consulta' IS DISTINCT FROM cid::text OR existing->>'registro_tipo' IS DISTINCT FROM mode THEN RAISE EXCEPTION 'Registro no encontrado o vínculo cambiado' USING ERRCODE='P0002';END IF;
  rid:=(p_data->>'id')::uuid;key:=(existing->>'idempotencia')::uuid;
 ELSE
  IF key IS NULL THEN RAISE EXCEPTION 'Clave de operación requerida' USING ERRCODE='22023';END IF;
  EXECUTE format('SELECT to_jsonb(t) FROM public.%I t WHERE idempotencia=$1 AND id_veterinaria=$2',tab) INTO existing USING key,tenant;
  IF existing IS NOT NULL THEN
   IF existing->'solicitud' IS DISTINCT FROM p_data THEN RAISE EXCEPTION 'Clave de operación reutilizada con otros datos' USING ERRCODE='23514';END IF;
   RETURN jsonb_build_object('registro',existing,'consulta',CASE WHEN cid IS NOT NULL THEN private.cl_view(cid) END,'ya_registrado',true);
  END IF;rid:=gen_random_uuid();
 END IF;
 IF mode NOT IN ('antecedente','aplicacion') OR mode IS NULL OR p_data->>'origen' NOT IN ('esta_clinica','externo','cartilla','propietario') OR p_data->>'origen' IS NULL OR p_data->>'evidencia' NOT IN ('verificada','referida') OR p_data->>'evidencia' IS NULL THEN RAISE EXCEPTION 'Origen y evidencia requeridos' USING ERRCODE='22023';END IF;
 IF mode='antecedente' THEN
  IF cid IS NOT NULL OR nullif(p_data->>'id_producto','') IS NOT NULL OR nullif(p_data->>'cantidad','') IS NOT NULL THEN RAISE EXCEPTION 'Antecedente sin consumo ni consulta' USING ERRCODE='22023';END IF;
 ELSE
  IF editing AND existing->>'id_movimiento' IS NOT NULL THEN PERFORM private.cl_authorize(cid,module||'.editar',true);ELSE PERFORM private.cl_open(cid,module||CASE WHEN editing THEN '.editar' ELSE '.crear' END);END IF;
  IF p_data->>'origen'<>'esta_clinica' OR p_data->>'evidencia'<>'verificada' THEN RAISE EXCEPTION 'Aplicación actual requiere registro propio verificado' USING ERRCODE='22023';END IF;
 END IF;
 IF p_kind='vacuna' AND (nullif(btrim(p_data->>'nombre'),'') IS NULL OR p_data->>'fecha_aplicacion' IS NULL) THEN RAISE EXCEPTION 'Vacuna y fecha requeridas' USING ERRCODE='22023';END IF;
 IF p_kind='desparasitacion' AND (nullif(btrim(p_data->>'producto'),'') IS NULL OR nullif(btrim(p_data->>'dosis'),'') IS NULL OR p_data->>'fecha' IS NULL) THEN RAISE EXCEPTION 'Producto, dosis y fecha requeridos' USING ERRCODE='22023';END IF;
 IF editing AND existing->>'id_movimiento' IS NOT NULL THEN
  -- Physical application has already happened. Only its optional evidence can change.
  IF (p_data-'archivo_adjunto'-'id'-'idempotencia') IS DISTINCT FROM (existing->'solicitud'-'archivo_adjunto'-'id'-'idempotencia') THEN RAISE EXCEPTION 'La aplicación física es inmutable' USING ERRCODE='23514';END IF;
  EXECUTE format('UPDATE public.%I SET archivo_adjunto=$1 WHERE %I=$2 RETURNING to_jsonb(%I)',tab,pk,tab) INTO row_data USING (p_data->>'archivo_adjunto')::uuid,rid;
 ELSE
  IF editing AND nullif(p_data->>'id_producto','') IS NOT NULL THEN RAISE EXCEPTION 'Registra una aplicación nueva para realizar otro consumo' USING ERRCODE='23514';END IF;
  IF nullif(p_data->>'id_producto','') IS NOT NULL THEN
   IF (p_data->>'cantidad')::numeric<=0 OR p_data->>'cantidad' IS NULL THEN RAISE EXCEPTION 'Cantidad positiva requerida' USING ERRCODE='22023';END IF;
   -- Clinical request identity is separate from physical identity. The trigger
   -- also enforces kind + clinical-row ownership across both preventive tables.
   actor:=private.lock_actor('inventario.uso_clinico');
   PERFORM private.cl_open(cid,'inventario.uso_clinico');
   movement:=private.inv_move(actor,(p_data->>'id_producto')::uuid,'uso_clinico',-(p_data->>'cantidad')::numeric,rid,CASE p_kind WHEN 'vacuna' THEN 'Vacunación aplicada' ELSE 'Desparasitación aplicada' END,p_kind||':'||rid::text,cid);
  END IF;
  IF movement IS NOT NULL THEN SELECT string_agg(DISTINCT l.numero_lote,', ' ORDER BY l.numero_lote) INTO actual_lot FROM public.movimiento_lote ml JOIN public.lote_inventario l USING(id_lote,id_veterinaria) WHERE ml.id_movimiento=(movement->>'id_movimiento')::uuid AND ml.id_veterinaria=tenant;END IF;
  IF p_kind='vacuna' THEN
   INSERT INTO public.vacunacion(id_vacuna,id_consulta,id_mascota,id_veterinaria,nombre,laboratorio,lote,fecha_aplicacion,proxima_aplicacion,observaciones,registro_tipo,origen,evidencia,registrado_por,registrado_en,idempotencia,solicitud,id_producto,id_movimiento,archivo_adjunto)
   VALUES(rid,cid,patient,tenant,btrim(p_data->>'nombre'),p_data->>'laboratorio',coalesce(actual_lot,p_data->>'lote'),(p_data->>'fecha_aplicacion')::date,(p_data->>'proxima_aplicacion')::date,p_data->>'observaciones',mode,p_data->>'origen',p_data->>'evidencia',auth.uid(),now(),key,p_data,(p_data->>'id_producto')::uuid,(movement->>'id_movimiento')::uuid,(p_data->>'archivo_adjunto')::uuid)
   ON CONFLICT(id_vacuna) DO UPDATE SET nombre=EXCLUDED.nombre,laboratorio=EXCLUDED.laboratorio,lote=EXCLUDED.lote,fecha_aplicacion=EXCLUDED.fecha_aplicacion,proxima_aplicacion=EXCLUDED.proxima_aplicacion,observaciones=EXCLUDED.observaciones,origen=EXCLUDED.origen,evidencia=EXCLUDED.evidencia,archivo_adjunto=EXCLUDED.archivo_adjunto RETURNING to_jsonb(vacunacion) INTO row_data;
  ELSE
   INSERT INTO public.desparasitacion(id_desparasitacion,id_consulta,id_mascota,id_veterinaria,producto,dosis,peso,fecha,proxima_fecha,observaciones,registro_tipo,origen,evidencia,registrado_por,registrado_en,idempotencia,solicitud,id_producto,id_movimiento,archivo_adjunto)
   VALUES(rid,cid,patient,tenant,btrim(p_data->>'producto'),p_data->>'dosis',(p_data->>'peso')::numeric,(p_data->>'fecha')::date,(p_data->>'proxima_fecha')::date,p_data->>'observaciones',mode,p_data->>'origen',p_data->>'evidencia',auth.uid(),now(),key,p_data,(p_data->>'id_producto')::uuid,(movement->>'id_movimiento')::uuid,(p_data->>'archivo_adjunto')::uuid)
   ON CONFLICT(id_desparasitacion) DO UPDATE SET producto=EXCLUDED.producto,dosis=EXCLUDED.dosis,peso=EXCLUDED.peso,fecha=EXCLUDED.fecha,proxima_fecha=EXCLUDED.proxima_fecha,observaciones=EXCLUDED.observaciones,origen=EXCLUDED.origen,evidencia=EXCLUDED.evidencia,archivo_adjunto=EXCLUDED.archivo_adjunto RETURNING to_jsonb(desparasitacion) INTO row_data;
  END IF;
 END IF;
 RETURN jsonb_build_object('registro',row_data,'consulta',CASE WHEN cid IS NOT NULL THEN private.cl_view(cid) END,'ya_registrado',false);
END $$;

CREATE FUNCTION private.clinical_study(p_data jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE tenant uuid;patient uuid;cid uuid;row_data public.estudio_clinico;editing boolean;key uuid;BEGIN
 PERFORM private.op_body(p_data,ARRAY['id','id_mascota','id_consulta','idempotencia','tipo','nombre','indicacion','fecha_solicitud','estado','origen','fecha','resultado','observaciones','archivo_adjunto','archivo_url']);
 editing:=nullif(p_data->>'id','') IS NOT NULL;patient:=(p_data->>'id_mascota')::uuid;cid:=(p_data->>'id_consulta')::uuid;key:=(p_data->>'idempotencia')::uuid;
 tenant:=private.clinical_patient(patient,'estudios'||CASE WHEN editing THEN '.editar' ELSE '.crear' END);
 IF NOT editing AND (p_data?'archivo_adjunto' OR p_data?'archivo_url') THEN RAISE EXCEPTION 'Guarda el estudio antes de adjuntar un archivo' USING ERRCODE='22023';END IF;
 IF editing THEN
  SELECT * INTO row_data FROM public.estudio_clinico WHERE id_estudio=(p_data->>'id')::uuid AND id_veterinaria=tenant FOR UPDATE;
  IF NOT FOUND OR row_data.id_mascota<>patient OR row_data.id_consulta IS DISTINCT FROM cid THEN RAISE EXCEPTION 'Estudio no encontrado o vínculo cambiado' USING ERRCODE='P0002';END IF;
  IF row_data.estado='finalizado' AND p_data->>'estado'<>'finalizado' THEN RAISE EXCEPTION 'El estudio finalizado no vuelve a solicitado' USING ERRCODE='23514';END IF;
 ELSE
  IF key IS NULL THEN RAISE EXCEPTION 'Clave de operación requerida' USING ERRCODE='22023';END IF;
  SELECT * INTO row_data FROM public.estudio_clinico WHERE idempotencia=key AND id_veterinaria=tenant;
  IF FOUND THEN
   IF row_data.solicitud IS DISTINCT FROM p_data THEN RAISE EXCEPTION 'Clave reutilizada con otros datos' USING ERRCODE='23514';END IF;
   RETURN jsonb_build_object('registro',to_jsonb(row_data),'consulta',CASE WHEN cid IS NOT NULL THEN private.cl_view(cid) END,'ya_registrado',true);
  END IF;
 END IF;
 IF cid IS NOT NULL THEN
  IF editing THEN PERFORM private.cl_authorize(cid,'estudios.editar',true);ELSE PERFORM private.cl_open(cid,'estudios.crear');END IF;
 ELSIF p_data->>'origen' IS DISTINCT FROM 'externo' OR p_data->>'estado' IS DISTINCT FROM 'finalizado' THEN RAISE EXCEPTION 'Solicitud propia requiere consulta; externo requiere resultado' USING ERRCODE='22023';END IF;
 IF p_data->>'estado' NOT IN ('solicitado','finalizado') OR p_data->>'estado' IS NULL OR p_data->>'origen' NOT IN ('esta_clinica','externo') OR p_data->>'origen' IS NULL OR nullif(btrim(p_data->>'nombre'),'') IS NULL THEN RAISE EXCEPTION 'Estado, origen y nombre requeridos' USING ERRCODE='22023';END IF;
 IF p_data->>'estado'='solicitado' AND (p_data->>'origen' IS DISTINCT FROM 'esta_clinica' OR cid IS NULL OR p_data->>'archivo_url' IS NOT NULL OR nullif(btrim(p_data->>'indicacion'),'') IS NULL OR p_data->>'fecha_solicitud' IS NULL OR p_data->>'fecha' IS NOT NULL OR p_data->>'resultado' IS NOT NULL OR p_data->>'archivo_adjunto' IS NOT NULL) THEN RAISE EXCEPTION 'Solicitud requiere indicación y fecha, sin resultado todavía' USING ERRCODE='22023';END IF;
 IF p_data->>'estado'='finalizado' AND (p_data->>'fecha' IS NULL OR nullif(btrim(p_data->>'resultado'),'') IS NULL) THEN RAISE EXCEPTION 'Fecha de realización y resultado requeridos' USING ERRCODE='22023';END IF;
 IF editing THEN
  IF (row_data.fecha_solicitud IS NOT NULL AND p_data?'fecha_solicitud' AND row_data.fecha_solicitud IS DISTINCT FROM (p_data->>'fecha_solicitud')::date) OR (row_data.origen IS NOT NULL AND row_data.origen IS DISTINCT FROM p_data->>'origen') THEN RAISE EXCEPTION 'La solicitud original se conserva' USING ERRCODE='23514';END IF;
  UPDATE public.estudio_clinico SET tipo=p_data->>'tipo',nombre=btrim(p_data->>'nombre'),estado=p_data->>'estado',
   origen=coalesce(origen,p_data->>'origen'),indicacion=coalesce(indicacion,p_data->>'indicacion'),fecha_solicitud=coalesce(fecha_solicitud,(p_data->>'fecha_solicitud')::date),
   fecha=(p_data->>'fecha')::date,resultado=p_data->>'resultado',observaciones=p_data->>'observaciones',
   archivo_adjunto=CASE WHEN p_data?'archivo_adjunto' THEN (p_data->>'archivo_adjunto')::uuid ELSE archivo_adjunto END,
   archivo_url=CASE WHEN p_data?'archivo_url' THEN p_data->>'archivo_url' ELSE archivo_url END,
   completado_por=CASE WHEN p_data->>'estado'='finalizado' THEN coalesce(completado_por,auth.uid()) ELSE completado_por END,
   completado_en=CASE WHEN p_data->>'estado'='finalizado' THEN coalesce(completado_en,now()) ELSE completado_en END,
   registrado_por=coalesce(registrado_por,auth.uid()),registrado_en=coalesce(registrado_en,now()),idempotencia=coalesce(idempotencia,gen_random_uuid())
   WHERE id_estudio=row_data.id_estudio RETURNING * INTO row_data;
 ELSE
  INSERT INTO public.estudio_clinico(id_consulta,id_mascota,id_veterinaria,tipo,nombre,indicacion,fecha_solicitud,estado,origen,fecha,resultado,observaciones,registrado_por,registrado_en,idempotencia,solicitud,solicitado_por,solicitado_en,completado_por,completado_en)
  VALUES(cid,patient,tenant,p_data->>'tipo',btrim(p_data->>'nombre'),p_data->>'indicacion',(p_data->>'fecha_solicitud')::date,p_data->>'estado',p_data->>'origen',(p_data->>'fecha')::date,p_data->>'resultado',p_data->>'observaciones',auth.uid(),now(),key,p_data,
   CASE WHEN p_data->>'origen'='esta_clinica' AND p_data->>'fecha_solicitud' IS NOT NULL THEN auth.uid() END,CASE WHEN p_data->>'origen'='esta_clinica' AND p_data->>'fecha_solicitud' IS NOT NULL THEN now() END,
   CASE WHEN p_data->>'estado'='finalizado' THEN auth.uid() END,CASE WHEN p_data->>'estado'='finalizado' THEN now() END) RETURNING * INTO row_data;
 END IF;
 RETURN jsonb_build_object('registro',to_jsonb(row_data),'consulta',CASE WHEN cid IS NOT NULL THEN private.cl_view(cid) END,'ya_registrado',false);
END $$;

CREATE FUNCTION private.delivery_rows(p_order uuid,p_tenant uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object('id_detalle',d.id_detalle,'nombre',d.nombre_medicamento,'cantidad',d.cantidad,'id_producto',d.id_producto,'stock_actual',p.stock_actual,'grupo_prescripcion',d.grupo_prescripcion,
  'entregada',m.id_movimiento IS NOT NULL,'estado_entrega',CASE WHEN m.id_movimiento IS NOT NULL THEN 'entregada' WHEN x.id_resolucion IS NOT NULL THEN 'no_entregada' ELSE 'pendiente' END,
  'motivo_no_entrega',x.motivo,'detalle_no_entrega',x.detalle,'precio_unitario',m.precio_unitario_aplicado,'subtotal',CASE WHEN m.id_movimiento IS NOT NULL THEN round(-m.cantidad*m.precio_unitario_aplicado,2) END) ORDER BY d.id_detalle),'[]')
 FROM public.orden_recepcion o JOIN public.consulta c ON c.id_consulta=o.id_consulta AND c.id_veterinaria=p_tenant
 JOIN public.receta r ON r.id_consulta=c.id_consulta AND r.id_veterinaria=p_tenant
 JOIN public.receta_detalle d ON d.id_receta=r.id_receta AND d.id_veterinaria=p_tenant AND d.entregar
 LEFT JOIN public.producto p ON p.id_producto=d.id_producto AND p.id_veterinaria=p_tenant
 LEFT JOIN public.movimiento_inventario m ON m.id_receta_detalle=d.id_detalle AND m.id_veterinaria=p_tenant AND m.referencia=o.id_orden::text
 LEFT JOIN public.resolucion_entrega x ON x.id_orden=o.id_orden AND x.id_detalle=d.id_detalle AND x.id_veterinaria=p_tenant
 WHERE o.id_orden=p_order AND o.id_veterinaria=p_tenant AND o.estado<>'anulada' AND c.estado='finalizada' AND c.revision=o.revision;
$$;

-- The name change leaves public endpoints intact; the old dispatcher is no longer
-- callable by clients, so its old document guard cannot be used as a bypass.
ALTER FUNCTION private.inv_api(text,jsonb) RENAME TO inv_api_before_clinical_flow;
REVOKE ALL ON FUNCTION private.inv_api_before_clinical_flow(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.inv_api(p_operacion text,p_datos jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;ord public.orden_recepcion;detail public.receta_detalle;product public.producto;existing public.resolucion_entrega;movement public.movimiento_inventario;doc public.documento_clinico;license text;BEGIN
 IF p_operacion NOT IN ('entregas_receta','receta_entregar','receta_no_entregar') THEN RETURN private.inv_api_before_clinical_flow(p_operacion,p_datos);END IF;
 actor:=private.lock_actor(CASE WHEN p_operacion='entregas_receta' THEN 'orden_recepcion.ver' ELSE 'inventario.entregar' END);
 PERFORM private.op_body(p_datos,CASE p_operacion WHEN 'entregas_receta' THEN ARRAY['id_orden'] WHEN 'receta_entregar' THEN ARRAY['id_orden','id_detalle'] ELSE ARRAY['id_orden','id_detalle','motivo','detalle'] END);
 SELECT * INTO ord FROM public.orden_recepcion WHERE id_orden=(p_datos->>'id_orden')::uuid AND id_veterinaria=actor.id_veterinaria FOR UPDATE;
 IF NOT FOUND OR ord.estado='anulada' THEN RAISE EXCEPTION 'Orden no disponible' USING ERRCODE=CASE WHEN p_operacion='entregas_receta' THEN 'P0002' ELSE '42501' END;END IF;
 IF p_operacion='entregas_receta' THEN RETURN private.delivery_rows(ord.id_orden,actor.id_veterinaria);END IF;
 IF NOT private.has_permission('orden_recepcion.procesar') THEN RAISE EXCEPTION 'Permiso de procesamiento requerido' USING ERRCODE='42501';END IF;
 SELECT d.* INTO detail FROM public.receta_detalle d JOIN public.receta r USING(id_receta,id_veterinaria) JOIN public.consulta c USING(id_consulta,id_veterinaria)
 WHERE d.id_detalle=(p_datos->>'id_detalle')::uuid AND d.id_veterinaria=actor.id_veterinaria AND r.id_consulta=ord.id_consulta AND c.estado='finalizada' AND c.revision=ord.revision AND d.entregar;
 IF NOT FOUND THEN RAISE EXCEPTION 'Línea no pertenece a esta orden' USING ERRCODE='P0002';END IF;
 SELECT * INTO existing FROM public.resolucion_entrega WHERE id_orden=ord.id_orden AND id_detalle=detail.id_detalle AND id_veterinaria=actor.id_veterinaria;
 SELECT * INTO movement FROM public.movimiento_inventario WHERE id_receta_detalle=detail.id_detalle AND id_veterinaria=actor.id_veterinaria AND referencia=ord.id_orden::text;
 IF p_operacion='receta_no_entregar' AND existing.id_resolucion IS NOT NULL THEN
  IF existing.motivo IS DISTINCT FROM p_datos->>'motivo' OR existing.detalle IS DISTINCT FROM nullif(btrim(p_datos->>'detalle'),'') THEN RAISE EXCEPTION 'La resolución ya conserva otro motivo' USING ERRCODE='23514';END IF;RETURN jsonb_build_object('id_resolucion',existing.id_resolucion,'id_orden',existing.id_orden,'id_detalle',existing.id_detalle,'motivo',existing.motivo,'detalle',existing.detalle,'registrado_por',existing.registrado_por,'registrado_en',existing.registrado_en,'estado_entrega','no_entregada');
 END IF;
 IF p_operacion='receta_entregar' AND movement.id_movimiento IS NOT NULL THEN RETURN to_jsonb(movement);END IF;
 IF existing.id_resolucion IS NOT NULL OR movement.id_movimiento IS NOT NULL OR EXISTS(SELECT 1 FROM public.pago WHERE id_orden=ord.id_orden AND id_veterinaria=actor.id_veterinaria) THEN RAISE EXCEPTION 'Entrega resuelta o pago consolidado' USING ERRCODE='23514';END IF;
 IF p_operacion='receta_no_entregar' THEN
  IF p_datos->>'motivo' NOT IN ('propietario_no_desea','sin_existencia','otro') OR p_datos->>'motivo' IS NULL OR length(p_datos->>'detalle')>2000 OR (p_datos->>'motivo'='otro' AND nullif(btrim(p_datos->>'detalle'),'') IS NULL) THEN RAISE EXCEPTION 'Motivo de no entrega requerido' USING ERRCODE='22023';END IF;
  INSERT INTO public.resolucion_entrega(id_veterinaria,id_orden,id_detalle,motivo,detalle,prescripcion_snapshot,registrado_por)
  VALUES(actor.id_veterinaria,ord.id_orden,detail.id_detalle,p_datos->>'motivo',nullif(btrim(p_datos->>'detalle'),''),to_jsonb(detail),actor.id) RETURNING * INTO existing;
  RETURN jsonb_build_object('id_resolucion',existing.id_resolucion,'id_orden',existing.id_orden,'id_detalle',existing.id_detalle,'motivo',existing.motivo,'detalle',existing.detalle,'registrado_por',existing.registrado_por,'registrado_en',existing.registrado_en,'estado_entrega','no_entregada');
 END IF;
 SELECT * INTO product FROM public.producto WHERE id_producto=detail.id_producto AND id_veterinaria=actor.id_veterinaria AND activo FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Producto no vinculado o inactivo' USING ERRCODE='P0002';END IF;
 IF detail.grupo_prescripcion NOT IN ('II','III') OR product.grupo_prescripcion NOT IN ('II','III') THEN RAISE EXCEPTION 'Requiere control autorizado; no se permite esta entrega' USING ERRCODE='23514';END IF;
 IF detail.grupo_prescripcion='II' OR product.grupo_prescripcion='II' OR product.requiere_receta THEN
  -- Historical valid simple prescription remains accepted. The new evidence is
  -- an immutable v4/v5 clinical note, with exact prescribed line and professional data.
  IF NOT EXISTS(SELECT 1 FROM public.documento_clinico WHERE id_consulta=ord.id_consulta AND id_veterinaria=actor.id_veterinaria AND revision=ord.revision AND tipo='receta_simple') THEN
   SELECT * INTO doc FROM public.documento_clinico WHERE id_consulta=ord.id_consulta AND id_veterinaria=actor.id_veterinaria AND revision=ord.revision AND tipo='nota_consulta' AND contenido->>'pdf_version' IN ('4','5');
   license:=doc.contenido#>>'{contexto,medico,cedula_profesional}';
   IF doc.id_documento IS NULL OR license!~'^[0-9]{5,20}$' OR license IS NULL OR nullif(btrim(doc.contenido#>>'{contexto,clinica,direccion}'),'') IS NULL OR nullif(btrim(doc.contenido#>>'{contexto,paciente,especie}'),'') IS NULL OR
    NOT EXISTS(SELECT 1 FROM jsonb_array_elements(doc.contenido#>'{receta,detalles}') d WHERE d->>'id_detalle'=detail.id_detalle::text AND d->>'id_producto'=detail.id_producto::text AND d->>'grupo_prescripcion'=detail.grupo_prescripcion AND d->>'dosis'=detail.dosis AND d->>'frecuencia'=detail.frecuencia AND d->>'duracion'=detail.duracion AND d->>'via_administracion'=detail.via_administracion AND (d->>'cantidad')::numeric=detail.cantidad AND d=to_jsonb(detail)) THEN
    RAISE EXCEPTION 'La entrega requiere evidencia clínica válida y datos profesionales' USING ERRCODE='23514';END IF;
  END IF;
 END IF;
 RETURN private.inv_move(actor,detail.id_producto,'salida',-detail.cantidad,detail.id_detalle,'Entrega física de receta',ord.id_orden::text,ord.id_consulta,detail.id_detalle);
END $$;

CREATE OR REPLACE FUNCTION private.inv_move(p_actor perfilusuario, p_producto uuid, p_tipo text, p_cantidad numeric, p_key uuid, p_motivo text, p_referencia text DEFAULT NULL::text, p_consulta uuid DEFAULT NULL::uuid, p_detalle uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE result jsonb;existed boolean;BEGIN
 SELECT EXISTS(SELECT 1 FROM public.movimiento_inventario WHERE id_veterinaria=p_actor.id_veterinaria AND idempotencia=p_key) INTO existed;
 result:=private.inv_move_lotes(p_actor,p_producto,p_tipo,p_cantidad,p_key,p_motivo,p_referencia,p_consulta,p_detalle,NULL,NULL,NULL);
 IF NOT existed AND ((p_detalle IS NOT NULL AND p_tipo='salida') OR p_tipo='uso_clinico') THEN
  UPDATE public.movimiento_inventario m SET precio_unitario_aplicado=p.precio_venta,nombre_producto_aplicado=p.nombre FROM public.producto p
   WHERE m.id_movimiento=(result->>'id_movimiento')::uuid AND p.id_producto=p_producto AND p.id_veterinaria=p_actor.id_veterinaria AND m.precio_unitario_aplicado IS NULL;
 END IF;SELECT to_jsonb(m) INTO result FROM public.movimiento_inventario m WHERE m.id_movimiento=(result->>'id_movimiento')::uuid;RETURN result;
END $function$
;
CREATE OR REPLACE FUNCTION private.cl_record(p_consulta uuid, p_tipo text, p_datos jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE product public.producto; c public.consulta; rid uuid; r public.receta; detail jsonb; module text; idkey text; tab text; key text; value text; columns_sql text; values_sql text; update_sql text; allowed text[]; actor_perm text; BEGIN
 module:=CASE p_tipo WHEN 'diagnostico' THEN 'diagnosticos' WHEN 'tratamiento' THEN 'tratamientos' WHEN 'receta' THEN 'recetas'
  WHEN 'vacuna' THEN 'vacunas' WHEN 'desparasitacion' THEN 'desparasitacion' WHEN 'estudio' THEN 'estudios' ELSE NULL END;
 IF module IS NULL THEN RAISE EXCEPTION 'Tipo clínico inválido' USING ERRCODE='22023'; END IF;
 IF p_tipo IN ('vacuna','desparasitacion','estudio') AND nullif(p_datos->>'id','') IS NULL THEN RAISE EXCEPTION 'Las altas clínicas requieren el nuevo flujo' USING ERRCODE='22023';END IF;
 actor_perm:=module||CASE WHEN p_datos?'id' OR (p_tipo='receta' AND EXISTS(SELECT 1 FROM public.receta WHERE id_consulta=p_consulta)) THEN '.editar' ELSE '.crear' END;
 c:=private.cl_open(p_consulta,actor_perm);
 IF p_tipo='receta' THEN
  PERFORM private.op_body(p_datos,ARRAY['indicaciones','detalles']);
  IF jsonb_typeof(p_datos->'detalles') IS DISTINCT FROM 'array' OR jsonb_array_length(p_datos->'detalles') NOT BETWEEN 1 AND 50 OR length(p_datos->>'indicaciones')>20000 THEN
   RAISE EXCEPTION 'Receta requiere de uno a cincuenta medicamentos' USING ERRCODE='22023'; END IF;
  INSERT INTO public.receta(id_consulta,id_medico,id_veterinaria,indicaciones) VALUES(c.id_consulta,c.id_medico,c.id_veterinaria,p_datos->>'indicaciones')
   ON CONFLICT(id_consulta) DO UPDATE SET indicaciones=CASE WHEN p_datos ? 'indicaciones' THEN EXCLUDED.indicaciones ELSE public.receta.indicaciones END RETURNING * INTO r;
  DELETE FROM public.receta_detalle WHERE id_receta=r.id_receta;
  FOR detail IN SELECT x FROM jsonb_array_elements(p_datos->'detalles') x LOOP
   PERFORM private.op_body(detail,ARRAY['nombre_medicamento','principio_activo','concentracion','presentacion','dosis','frecuencia','duracion','via_administracion','cantidad','indicaciones','grupo_prescripcion','tiempo_retiro','entregar','id_producto']);
   FOREACH key IN ARRAY ARRAY['nombre_medicamento','dosis','frecuencia','duracion','via_administracion'] LOOP
    IF nullif(btrim(detail->>key),'') IS NULL OR length(detail->>key)>2000 THEN RAISE EXCEPTION 'Campo requerido de medicamento: %',key USING ERRCODE='22023'; END IF;
   END LOOP;
   FOR key,value IN SELECT * FROM jsonb_each_text(detail) LOOP IF length(value)>5000 THEN RAISE EXCEPTION 'Dato de receta demasiado largo' USING ERRCODE='22023'; END IF; END LOOP;
   product:=NULL;
   IF nullif(detail->>'id_producto','') IS NOT NULL THEN
    SELECT * INTO product FROM public.producto WHERE id_producto=(detail->>'id_producto')::uuid AND id_veterinaria=c.id_veterinaria AND activo AND tipo_producto='medicamento';
    IF NOT FOUND THEN RAISE EXCEPTION 'Medicamento no encontrado' USING ERRCODE='P0002'; END IF;
    detail:=detail||jsonb_build_object('nombre_medicamento',product.nombre,'principio_activo',product.principio_activo,'concentracion',product.concentracion,'presentacion',product.presentacion,'grupo_prescripcion',product.grupo_prescripcion,'tiempo_retiro',coalesce(detail->>'tiempo_retiro',product.tiempo_retiro_default));
   END IF;
   INSERT INTO public.receta_detalle(id_receta,id_veterinaria,nombre_medicamento,principio_activo,concentracion,presentacion,dosis,frecuencia,duracion,via_administracion,cantidad,indicaciones,grupo_prescripcion,tiempo_retiro,entregar,id_producto)
   VALUES(r.id_receta,c.id_veterinaria,btrim(detail->>'nombre_medicamento'),detail->>'principio_activo',detail->>'concentracion',detail->>'presentacion',detail->>'dosis',detail->>'frecuencia',detail->>'duracion',detail->>'via_administracion',
    (detail->>'cantidad')::numeric,detail->>'indicaciones',coalesce(detail->>'grupo_prescripcion','no_clasificado'),detail->>'tiempo_retiro',coalesce((detail->>'entregar')::boolean,false),product.id_producto);
  END LOOP;
 ELSE
  tab:=CASE p_tipo WHEN 'diagnostico' THEN 'diagnostico' WHEN 'tratamiento' THEN 'tratamiento' WHEN 'vacuna' THEN 'vacunacion' WHEN 'desparasitacion' THEN 'desparasitacion' ELSE 'estudio_clinico' END;
  idkey:=CASE p_tipo WHEN 'diagnostico' THEN 'id_diagnostico' WHEN 'tratamiento' THEN 'id_tratamiento' WHEN 'vacuna' THEN 'id_vacuna' WHEN 'desparasitacion' THEN 'id_desparasitacion' ELSE 'id_estudio' END;
  allowed:=CASE p_tipo WHEN 'diagnostico' THEN ARRAY['tipo','descripcion'] WHEN 'tratamiento' THEN ARRAY['descripcion','indicaciones','duracion','observaciones']
   WHEN 'vacuna' THEN ARRAY['nombre','laboratorio','lote','fecha_aplicacion','proxima_aplicacion','observaciones']
   WHEN 'desparasitacion' THEN ARRAY['producto','dosis','peso','fecha','proxima_fecha','observaciones'] ELSE ARRAY['tipo','nombre','resultado','observaciones','fecha','archivo_url','archivo_adjunto'] END;
  PERFORM private.op_body(p_datos,allowed||ARRAY['id']);
  FOREACH key IN ARRAY CASE p_tipo WHEN 'diagnostico' THEN ARRAY['descripcion','tipo'] WHEN 'tratamiento' THEN ARRAY['descripcion']
   WHEN 'vacuna' THEN ARRAY['nombre','fecha_aplicacion'] WHEN 'desparasitacion' THEN ARRAY['producto','dosis','fecha'] ELSE ARRAY['nombre','tipo','fecha'] END LOOP
   IF nullif(btrim(p_datos->>key),'') IS NULL THEN RAISE EXCEPTION 'Campo clínico requerido: %',key USING ERRCODE='22023'; END IF;
  END LOOP;
  IF p_datos?'id' THEN
   rid:=(p_datos->>'id')::uuid;
   EXECUTE format('SELECT %I FROM public.%I WHERE %I=$1 AND id_consulta=$2 AND id_veterinaria=$3',idkey,tab,idkey) INTO rid USING rid,c.id_consulta,c.id_veterinaria;
   IF rid IS NULL THEN RAISE EXCEPTION 'Registro clínico no encontrado' USING ERRCODE='P0002'; END IF;
   IF p_tipo IN ('vacuna','desparasitacion','estudio') THEN
    EXECUTE format('SELECT %I FROM public.%I WHERE %I=$1 AND %I=''legacy''',idkey,tab,idkey,CASE WHEN p_tipo='estudio' THEN 'estado' ELSE 'registro_tipo' END) INTO rid USING rid;
    IF rid IS NULL THEN RAISE EXCEPTION 'Edita este registro desde el nuevo flujo clínico' USING ERRCODE='22023';END IF;
   END IF;
  ELSE rid:=gen_random_uuid(); END IF;
  columns_sql:=format('%I,id_consulta,id_veterinaria',idkey);
  values_sql:='$2,$3,$4';update_sql:='';
  IF p_tipo='diagnostico' THEN columns_sql:=columns_sql||',id_mascota,id_dueno,id_medico';values_sql:=values_sql||',$5,$6,$7'; END IF;
  IF p_tipo IN ('vacuna','desparasitacion','estudio') THEN columns_sql:=columns_sql||',id_mascota';values_sql:=values_sql||',$5'; END IF;
  FOREACH key IN ARRAY allowed LOOP
   IF p_datos?key THEN
    value:=p_datos->>key;
    IF length(value)>20000 THEN RAISE EXCEPTION 'Dato clínico demasiado largo' USING ERRCODE='22023'; END IF;
    columns_sql:=columns_sql||format(',%I',key);
    values_sql:=values_sql||format(',($1->>%L)',key)||CASE WHEN key IN ('fecha','fecha_aplicacion','proxima_fecha','proxima_aplicacion') THEN '::date' WHEN key='peso' THEN '::numeric' WHEN key='archivo_adjunto' THEN '::uuid' ELSE '' END;
    update_sql:=update_sql||CASE WHEN update_sql='' THEN '' ELSE ',' END||format('%I=($1->>%L)',key,key)||CASE WHEN key IN ('fecha','fecha_aplicacion','proxima_fecha','proxima_aplicacion') THEN '::date' WHEN key='peso' THEN '::numeric' WHEN key='archivo_adjunto' THEN '::uuid' ELSE '' END;
   END IF;
  END LOOP;
  IF update_sql='' THEN RAISE EXCEPTION 'Registro sin datos' USING ERRCODE='22023'; END IF;
  -- Table and column identifiers come exclusively from the fixed whitelist above.
  IF p_tipo IN ('vacuna','desparasitacion','estudio') THEN
   EXECUTE format('UPDATE public.%I SET %s WHERE %I=$2 AND id_consulta=$3 AND id_veterinaria=$4',tab,update_sql,idkey) USING p_datos,rid,c.id_consulta,c.id_veterinaria;
  ELSE
  EXECUTE format('INSERT INTO public.%I(%s) VALUES(%s) ON CONFLICT(%I) DO UPDATE SET %s',tab,columns_sql,values_sql,idkey,update_sql)
   USING p_datos,rid,c.id_consulta,c.id_veterinaria,c.id_mascota,c.id_dueno,c.id_medico;
  END IF;
 END IF;
 UPDATE public.consulta SET actualizado_en=now() WHERE id_consulta=c.id_consulta;
 RETURN private.cl_view(c.id_consulta);
END $function$
;
CREATE OR REPLACE FUNCTION private.phase9_document_style()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE email text; birth date; owner_address text;
BEGIN
 SELECT correo INTO email FROM public.veterinaria WHERE id_veterinaria=NEW.id_veterinaria;
 NEW.contenido:=NEW.contenido||jsonb_build_object('pdf_version',3);
 IF NEW.tipo='orden_recepcion' THEN
  NEW.contenido:=jsonb_set(NEW.contenido,'{clinica}',coalesce(NEW.contenido->'clinica','{}')||jsonb_build_object('correo',email));
 ELSE
  NEW.contenido:=jsonb_set(NEW.contenido,'{contexto,clinica}',coalesce(NEW.contenido->'contexto'->'clinica','{}')||jsonb_build_object('correo',email));
 END IF;
 IF NEW.tipo='nota_consulta' THEN
  SELECT m.fecha_nacimiento,d.direccion INTO birth,owner_address
  FROM public.consulta c
  JOIN public.mascota m ON m.id_mascota=c.id_mascota
  JOIN public.dueno d ON d.id_dueno=c.id_dueno AND d.id_veterinaria=c.id_veterinaria
  WHERE c.id_consulta=NEW.id_consulta AND c.id_veterinaria=NEW.id_veterinaria;
  NEW.contenido:=NEW.contenido||jsonb_build_object('pdf_version',5);
  NEW.contenido:=jsonb_set(NEW.contenido,'{contexto,paciente}',coalesce(NEW.contenido->'contexto'->'paciente','{}')||jsonb_build_object('fecha_nacimiento',birth));
  NEW.contenido:=jsonb_set(NEW.contenido,'{contexto,propietario}',coalesce(NEW.contenido->'contexto'->'propietario','{}')||jsonb_build_object('direccion',owner_address));
 END IF;
 RETURN NEW;
END $function$
;
CREATE OR REPLACE FUNCTION private.cl_finish(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c public.consulta; data jsonb; administrative jsonb; rx_count integer; blocked boolean; license text; clinic jsonb; patient jsonb;
BEGIN
 c:=private.cl_authorize(p_id,'consultas.finalizar',true);
 IF c.estado='finalizada' THEN RETURN private.cl_view(c.id_consulta); END IF;
 IF nullif(btrim(c.motivo_consulta),'') IS NULL THEN RAISE EXCEPTION 'Motivo clínico requerido' USING ERRCODE='22023'; END IF;
 SELECT count(*),coalesce(bool_or(d.grupo_prescripcion IN ('I','no_clasificado')),false) INTO rx_count,blocked
 FROM public.receta_detalle d JOIN public.receta r USING(id_receta) WHERE r.id_consulta=c.id_consulta;
 SELECT cedula_profesional INTO license FROM public.perfilusuario WHERE id=c.id_medico;
 SELECT jsonb_build_object('nombre',nombre,'direccion',direccion,'telefono',telefono) INTO clinic FROM public.veterinaria WHERE id_veterinaria=c.id_veterinaria;
 SELECT c.contexto->'paciente'||jsonb_build_object('especie',especie,'raza',raza) INTO patient FROM public.mascota WHERE id_mascota=c.id_mascota;
 -- Preserve existing clinical closing validations and inventory/delivery rules.
 IF rx_count>0 AND NOT blocked AND license IS NULL THEN RAISE EXCEPTION 'Cédula profesional requerida para emitir receta' USING ERRCODE='22023'; END IF;
 IF rx_count>0 AND NOT blocked AND (nullif(btrim(clinic->>'direccion'),'') IS NULL OR nullif(btrim(patient->>'especie'),'') IS NULL) THEN
  RAISE EXCEPTION 'Receta requiere domicilio profesional y especie del paciente' USING ERRCODE='22023'; END IF;
 UPDATE public.consulta SET estado='finalizada',fecha_fin=now(),actualizado_en=now(),
  contexto=jsonb_set(jsonb_set(jsonb_set(contexto,'{medico,cedula_profesional}',coalesce(to_jsonb(license),'null')),'{clinica}',clinic),'{paciente}',patient)
 WHERE id_consulta=c.id_consulta;
 UPDATE public.cita SET estado='completada' WHERE id_cita=c.id_cita;
 UPDATE public.cita_servicio SET estado='realizado' WHERE id_cita=c.id_cita AND estado='pendiente';
 data:=private.cl_raw(c.id_consulta);
 -- All prescribed medications reach reception as information. Only entregar=true
 -- requests physical delivery; existing inventory rules remain unchanged.
 administrative:=jsonb_build_object(
  'flow_version',2,'productos_aplicados',coalesce((SELECT jsonb_agg(jsonb_build_object('id_movimiento',m.id_movimiento,'nombre',m.nombre_producto_aplicado,'cantidad',-m.cantidad,'precio_unitario',m.precio_unitario_aplicado,'subtotal',round(-m.cantidad*m.precio_unitario_aplicado,2))) FROM public.movimiento_inventario m WHERE m.id_consulta=c.id_consulta AND m.id_veterinaria=c.id_veterinaria AND m.tipo='uso_clinico'),'[]'),
  'consulta',jsonb_build_object('id_consulta',c.id_consulta,'revision',c.revision,'fecha_fin',now()),
  'clinica',clinic,'paciente',jsonb_build_object('nombre',patient->>'nombre','especie',patient->>'especie'),
  'propietario',jsonb_build_object('nombre',c.contexto->'propietario'->>'nombre'),
  'medico',jsonb_build_object('nombre',c.contexto->'medico'->>'nombre'),
  'servicios',coalesce((SELECT jsonb_agg(s) FROM jsonb_array_elements(data->'servicios') s WHERE coalesce(s->>'estado','realizado') NOT IN ('cancelado','cancelada')),'[]'),
  'subtotal_servicios',coalesce((SELECT sum((s->>'precio_aplicado')::numeric) FROM jsonb_array_elements(data->'servicios') s WHERE coalesce(s->>'estado','realizado') NOT IN ('cancelado','cancelada')),0),
  'productos',coalesce((SELECT jsonb_agg(jsonb_build_object(
    'nombre',d.nombre_medicamento,'presentacion',d.presentacion,'concentracion',d.concentracion,
    'cantidad',d.cantidad,'id_detalle',d.id_detalle,'id_producto',d.id_producto,'entregar',d.entregar) ORDER BY d.id_detalle)
   FROM public.receta_detalle d JOIN public.receta r USING(id_receta)
   WHERE r.id_consulta=c.id_consulta AND d.id_veterinaria=c.id_veterinaria),'[]'),
  'proxima_cita',c.proxima_cita,
  'observaciones_administrativas',c.observaciones_administrativas);
 INSERT INTO public.orden_recepcion(id_consulta,id_veterinaria,revision,contenido)
 VALUES(c.id_consulta,c.id_veterinaria,c.revision,administrative)
 ON CONFLICT(id_consulta,revision) DO NOTHING;
 -- One immutable printable document per revision. Structured clinical records,
 -- attachments, prescriptions, treatments and the internal order remain intact.
 INSERT INTO public.documento_clinico(id_consulta,id_veterinaria,revision,tipo,contenido)
 VALUES(c.id_consulta,c.id_veterinaria,c.revision,'nota_consulta',data)
 ON CONFLICT(id_consulta,revision,tipo) DO NOTHING;
 RETURN private.cl_view(c.id_consulta);
END $function$
;
CREATE OR REPLACE FUNCTION private.cl_reopen(p_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c public.consulta; BEGIN
 -- Order first, then consultation: delivery inserts also acquire a consultation
 -- FK key-share lock. This order avoids reopening/delivery deadlocks.
 PERFORM private.lock_actor('consultas.reabrir');
 c:=private.cl_authorize(p_id,'consultas.reabrir',false);
 -- If closing is still uncommitted, reject the still-open revision rather than
 -- waiting on its consultation and then acquiring its newly inserted order.
 IF c.estado<>'finalizada' THEN RAISE EXCEPTION 'Reapertura requiere consulta finalizada y motivo' USING ERRCODE='22023';END IF;
 PERFORM 1 FROM public.orden_recepcion WHERE id_consulta=p_id AND id_veterinaria=private.my_veterinaria() ORDER BY id_orden FOR UPDATE;
 c:=private.cl_authorize(p_id,'consultas.reabrir',true);
 IF c.estado<>'finalizada' OR nullif(btrim(p_motivo),'') IS NULL OR length(p_motivo)>2000 THEN RAISE EXCEPTION 'Reapertura requiere consulta finalizada y motivo' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM public.pago WHERE id_orden IN (SELECT id_orden FROM public.orden_recepcion WHERE id_consulta=c.id_consulta) AND id_veterinaria=c.id_veterinaria) THEN
  RAISE EXCEPTION 'La consulta tiene un pago; no se puede reabrir' USING ERRCODE='23514'; END IF;
 -- Public clinical usage (including preventive applications) and prescription
 -- delivery block reopening. This is not a guard for every privileged ledger
 -- insertion. A no-delivery resolution alone consumes nothing and may reopen.
 IF EXISTS(SELECT 1 FROM public.movimiento_inventario WHERE id_consulta=c.id_consulta AND id_veterinaria=c.id_veterinaria AND (id_receta_detalle IS NOT NULL OR tipo='uso_clinico')) THEN
  RAISE EXCEPTION 'La consulta registra consumo o entrega física; no se puede reabrir' USING ERRCODE='23514'; END IF;
 UPDATE public.orden_recepcion SET estado='anulada' WHERE id_consulta=c.id_consulta AND estado IN ('pendiente','procesada');
 UPDATE public.consulta SET estado='en_curso',fecha_fin=NULL,revision=revision+1,actualizado_en=now(),
  auditoria=auditoria||jsonb_build_array(jsonb_build_object('accion','reabrir','usuario',auth.uid(),'fecha',now(),'motivo',p_motivo)) WHERE id_consulta=c.id_consulta;
 UPDATE public.cita SET estado='en_consulta' WHERE id_cita=c.id_cita;
 RETURN private.cl_view(c.id_consulta);
END $function$
;
CREATE OR REPLACE FUNCTION private.cl_record_history(p_mascota uuid, p_limite integer, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE patient jsonb; entries jsonb; BEGIN
 IF NOT private.cl_can('expediente.ver') THEN RAISE EXCEPTION 'Acceso al expediente requerido' USING ERRCODE='42501'; END IF;
 IF p_limite NOT BETWEEN 1 AND 200 OR p_offset NOT BETWEEN 0 AND 100000 THEN RAISE EXCEPTION 'Paginación inválida' USING ERRCODE='22023'; END IF;
 SELECT to_jsonb(m) INTO patient FROM public.mascota m WHERE id_mascota=p_mascota AND private.owner_in_my_tenant(m.id_dueno);
 IF patient IS NULL THEN RAISE EXCEPTION 'Paciente no encontrado' USING ERRCODE='P0002'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.fecha DESC,e.id DESC),'[]') INTO entries FROM (
  SELECT * FROM (
   SELECT c.id_consulta id,'consulta'::text tipo,c.fecha_inicio fecha,c.id_consulta,c.motivo_consulta descripcion,to_jsonb(c)-'contexto' datos FROM public.consulta c
    WHERE c.id_mascota=p_mascota AND c.id_veterinaria=private.my_veterinaria() AND private.has_permission('consultas.ver')
   UNION ALL SELECT d.id_diagnostico,'diagnostico',d.fecha AT TIME ZONE 'America/Tijuana',d.id_consulta,d.descripcion,to_jsonb(d) FROM public.diagnostico d
    WHERE d.id_mascota=p_mascota AND d.id_veterinaria=private.my_veterinaria() AND private.has_permission('diagnosticos.ver')
   UNION ALL SELECT t.id_tratamiento,'tratamiento',t.creado_en,t.id_consulta,t.descripcion,to_jsonb(t) FROM public.tratamiento t JOIN public.consulta c USING(id_consulta)
    WHERE c.id_mascota=p_mascota AND t.id_veterinaria=private.my_veterinaria() AND private.has_permission('tratamientos.ver')
   UNION ALL SELECT r.id_receta,'receta',r.creado_en,r.id_consulta,coalesce(r.indicaciones,'Receta'),to_jsonb(r)||jsonb_build_object('detalles',coalesce((SELECT jsonb_agg(to_jsonb(d)) FROM public.receta_detalle d WHERE d.id_receta=r.id_receta),'[]'))
    FROM public.receta r LEFT JOIN public.consulta c ON c.id_consulta=r.id_consulta LEFT JOIN public.diagnostico d ON d.id_diagnostico=r.id_diagnostico
    WHERE coalesce(c.id_mascota,d.id_mascota)=p_mascota AND r.id_veterinaria=private.my_veterinaria() AND private.has_permission('recetas.ver')
   UNION ALL SELECT v.id_vacuna,'vacuna',v.fecha_aplicacion::timestamp AT TIME ZONE 'America/Tijuana',v.id_consulta,v.nombre,to_jsonb(v) FROM public.vacunacion v
    WHERE v.id_mascota=p_mascota AND v.id_veterinaria=private.my_veterinaria() AND private.has_permission('vacunas.ver')
   UNION ALL SELECT d.id_desparasitacion,'desparasitacion',d.fecha::timestamp AT TIME ZONE 'America/Tijuana',d.id_consulta,d.producto,to_jsonb(d) FROM public.desparasitacion d
    WHERE d.id_mascota=p_mascota AND d.id_veterinaria=private.my_veterinaria() AND private.has_permission('desparasitacion.ver')
   UNION ALL SELECT s.id_estudio,'estudio',coalesce(s.fecha,s.fecha_solicitud)::timestamp AT TIME ZONE 'America/Tijuana',s.id_consulta,s.nombre,to_jsonb(s)||jsonb_build_object('solicitante_nombre',(SELECT nombre FROM public.perfilusuario WHERE id=s.solicitado_por AND id_veterinaria=s.id_veterinaria),'completado_nombre',(SELECT nombre FROM public.perfilusuario WHERE id=s.completado_por AND id_veterinaria=s.id_veterinaria)) FROM public.estudio_clinico s
    WHERE s.id_mascota=p_mascota AND s.id_veterinaria=private.my_veterinaria() AND private.has_permission('estudios.ver')
   UNION ALL SELECT cs.id_servicio,'servicio',cs.creado_en,c.id_consulta,s.nombre,to_jsonb(cs)||jsonb_build_object('nombre',s.nombre) FROM public.cita_servicio cs
    JOIN public.cita a USING(id_cita) JOIN public.consulta c ON c.id_cita=a.id_cita JOIN public.servicio s ON s.id_servicio=cs.id_servicio
    WHERE a.id_mascota=p_mascota AND cs.id_veterinaria=private.my_veterinaria() AND private.has_permission('consultas.ver')
   UNION ALL SELECT m.id_movimiento,'aplicacion',m.fecha,m.id_consulta,coalesce(m.nombre_producto_aplicado,'Producto utilizado (registro histórico)'),to_jsonb(m)||jsonb_build_object('lotes',coalesce((SELECT jsonb_agg(jsonb_build_object('numero_lote',l.numero_lote,'cantidad',ml.cantidad)) FROM public.movimiento_lote ml JOIN public.lote_inventario l USING(id_lote,id_veterinaria) WHERE ml.id_movimiento=m.id_movimiento AND ml.id_veterinaria=m.id_veterinaria),'[]')) FROM public.movimiento_inventario m JOIN public.consulta c USING(id_consulta,id_veterinaria) WHERE c.id_mascota=p_mascota AND m.id_veterinaria=private.my_veterinaria() AND m.tipo='uso_clinico' AND private.has_permission('inventario.uso_clinico')
   UNION ALL SELECT h.id_historial,'historial_legacy',h.fecha_registro AT TIME ZONE 'America/Tijuana',NULL,h.observaciones,to_jsonb(h)
    FROM public.historialmedico h WHERE h.id_mascota=p_mascota AND private.has_permission('consultas.ver')
  ) all_entries ORDER BY fecha DESC,id DESC LIMIT p_limite OFFSET p_offset
 ) e;
 RETURN jsonb_build_object('paciente',patient,'entradas',entries,'offset',p_offset,'limite',p_limite,'hay_mas',jsonb_array_length(entries)=p_limite);
END $function$
;
-- One billing rule. Physical processing records administrative review only.
CREATE FUNCTION private.order_billing_state(p_order uuid,p_tenant uuid) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT CASE WHEN o.estado='anulada' THEN 'anulada'
 WHEN EXISTS(SELECT 1 FROM public.pago p WHERE p.id_orden=o.id_orden AND p.id_veterinaria=p_tenant) THEN 'pagada'
 WHEN EXISTS(SELECT 1 FROM jsonb_array_elements(private.delivery_rows(o.id_orden,p_tenant)) x WHERE x->>'estado_entrega'='pendiente') THEN 'pendiente'
 ELSE 'lista_para_pago' END FROM public.orden_recepcion o WHERE o.id_orden=p_order AND o.id_veterinaria=p_tenant;
$$;
REVOKE ALL ON FUNCTION private.order_billing_state(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.cl_orders()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE tenant uuid:=private.op_tenant('orden_recepcion.ver'); BEGIN
 RETURN coalesce((SELECT jsonb_agg(to_jsonb(o)||jsonb_build_object('estado_cobro',private.order_billing_state(o.id_orden,tenant),'id_documento',
  (SELECT d.id_documento FROM public.documento_clinico d WHERE d.id_consulta=o.id_consulta AND d.revision=o.revision AND d.tipo='orden_recepcion')) ORDER BY creado_en DESC)
  FROM public.orden_recepcion o WHERE id_veterinaria=tenant),'[]');
END $function$
;
CREATE OR REPLACE FUNCTION private.cl_process_order(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE actor public.perfilusuario; o public.orden_recepcion; BEGIN
 actor:=private.lock_actor('orden_recepcion.procesar');
 SELECT * INTO o FROM public.orden_recepcion WHERE id_orden=p_id AND id_veterinaria=actor.id_veterinaria FOR UPDATE;
 IF o.id_orden IS NULL THEN RAISE EXCEPTION 'Orden no encontrada' USING ERRCODE='P0002'; END IF;
 IF o.estado='anulada' THEN RAISE EXCEPTION 'Orden anulada' USING ERRCODE='23514'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(private.delivery_rows(o.id_orden,actor.id_veterinaria)) x WHERE x->>'estado_entrega'='pendiente') THEN RAISE EXCEPTION 'Resuelve las entregas antes de preparar el cobro' USING ERRCODE='23514';END IF;
 IF o.estado='pendiente' THEN UPDATE public.orden_recepcion SET estado='procesada',procesado_por=actor.id,procesado_en=now() WHERE id_orden=o.id_orden RETURNING * INTO o; END IF;
 RETURN to_jsonb(o)||jsonb_build_object('estado_cobro',private.order_billing_state(o.id_orden,actor.id_veterinaria));
END $function$
;

CREATE OR REPLACE FUNCTION private.fin_order(p_id uuid,p_tenant uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE o public.orden_recepcion;c public.consulta;paid public.pago;services jsonb;products jsonb;applied jsonb;total numeric;pending integer;billing_state text;BEGIN
 SELECT * INTO o FROM public.orden_recepcion WHERE id_orden=p_id AND id_veterinaria=p_tenant;
 IF NOT FOUND THEN RAISE EXCEPTION 'Orden no encontrada' USING ERRCODE='P0002';END IF;
 billing_state:=private.order_billing_state(p_id,p_tenant);
 IF billing_state='anulada' THEN RETURN jsonb_build_object('id_orden',o.id_orden,'id_consulta',o.id_consulta,'estado',o.estado,'estado_cobro',billing_state,'propietario',o.contenido->'propietario','paciente',o.contenido->'paciente','medico',o.contenido->'medico','fecha',o.creado_en,'servicios','[]'::jsonb,'productos','[]'::jsonb,'productos_aplicados','[]'::jsonb,'total',NULL,'entregas_pendientes',0,'pago',NULL);END IF;
 SELECT * INTO paid FROM public.pago WHERE id_orden=p_id AND id_veterinaria=p_tenant;
 IF FOUND THEN RETURN jsonb_build_object('id_orden',o.id_orden,'id_consulta',o.id_consulta,'propietario',o.contenido->'propietario','paciente',o.contenido->'paciente','medico',o.contenido->'medico','fecha',o.creado_en,'servicios',coalesce(o.contenido->'servicios','[]'),'productos','[]'::jsonb,'productos_aplicados','[]'::jsonb)||coalesce(paid.detalle,'{}')||jsonb_build_object('estado_cobro',billing_state,'total',paid.monto,'entregas_pendientes',0,'pago',jsonb_build_object('id_pago',paid.id_pago,'monto',paid.monto,'fecha_pago',paid.fecha_pago AT TIME ZONE 'America/Tijuana','metodo',coalesce(paid.detalle->>'metodo_pago',(SELECT tipo FROM public.metododepago WHERE id_metodopago=paid.id_metodopago)),'caja',paid.detalle->'caja'));END IF;
 SELECT * INTO c FROM public.consulta WHERE id_consulta=o.id_consulta AND id_veterinaria=p_tenant AND estado='finalizada' AND revision=o.revision;
 IF NOT FOUND THEN RAISE EXCEPTION 'La consulta no está finalizada' USING ERRCODE='23514';END IF;
 SELECT coalesce(jsonb_agg(s),'[]') INTO services FROM jsonb_array_elements(coalesce(o.contenido->'servicios','[]')) s WHERE coalesce(s->>'estado','realizado') NOT IN ('cancelado','cancelada');products:=private.delivery_rows(o.id_orden,p_tenant);
 SELECT count(*) INTO pending FROM jsonb_array_elements(products) x WHERE x->>'estado_entrega'='pendiente';
 IF EXISTS(SELECT 1 FROM public.movimiento_inventario WHERE id_consulta=c.id_consulta AND id_veterinaria=p_tenant AND ((id_receta_detalle IS NOT NULL AND referencia=o.id_orden::text) OR tipo='uso_clinico') AND precio_unitario_aplicado IS NULL) THEN RAISE EXCEPTION 'Entrega histórica sin precio guardado; requiere revisión' USING ERRCODE='23514';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id_movimiento',m.id_movimiento,'nombre',m.nombre_producto_aplicado,'cantidad',-m.cantidad,'precio_unitario',m.precio_unitario_aplicado,'subtotal',round(-m.cantidad*m.precio_unitario_aplicado,2)) ORDER BY m.fecha,m.id_movimiento),'[]') INTO applied FROM public.movimiento_inventario m WHERE m.id_consulta=c.id_consulta AND m.id_veterinaria=p_tenant AND m.tipo='uso_clinico';
 SELECT coalesce(sum((s->>'precio_aplicado')::numeric),0) INTO total FROM jsonb_array_elements(services) s WHERE coalesce(s->>'estado','realizado') NOT IN ('cancelado','cancelada');
 SELECT total+coalesce(sum((x->>'subtotal')::numeric),0) INTO total FROM jsonb_array_elements(products||applied) x;
 RETURN jsonb_build_object('id_orden',o.id_orden,'id_cita',c.id_cita,'id_consulta',c.id_consulta,'estado',o.estado,'estado_cobro',billing_state,'propietario',o.contenido->'propietario','paciente',o.contenido->'paciente','medico',o.contenido->'medico','fecha',o.creado_en,'servicios',services,'productos',products,'productos_aplicados',applied,'total',round(total,2),'entregas_pendientes',pending,'tipo_cambio_caja',(SELECT tipo_cambio_caja FROM public.veterinaria WHERE id_veterinaria=p_tenant),'pago',NULL);
END $$;
ALTER FUNCTION private.fin_api(text,jsonb) RENAME TO fin_api_before_clinical_flow;
REVOKE ALL ON FUNCTION private.fin_api_before_clinical_flow(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION private.fin_api(p_operacion text,p_datos jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;ord public.orden_recepcion;paid public.pago;method text;data jsonb;result jsonb;cash jsonb;rate numeric;received numeric;converted numeric;total numeric;BEGIN
 IF p_operacion IN ('configuracion','configuracion_guardar') THEN
  actor:=private.lock_actor(CASE WHEN p_operacion='configuracion' THEN 'configuracion.ver' ELSE 'configuracion.editar' END);
  IF p_operacion='configuracion_guardar' AND p_datos?'tipo_cambio_caja' THEN
   rate:=(p_datos->>'tipo_cambio_caja')::numeric;
   IF rate IS NOT NULL AND (rate<=0 OR rate>10000 OR rate<>round(rate,4)) THEN RAISE EXCEPTION 'Tipo de cambio de caja inválido' USING ERRCODE='22023';END IF;
   UPDATE public.veterinaria SET tipo_cambio_caja=rate WHERE id_veterinaria=actor.id_veterinaria;
  END IF;
  result:=private.fin_api_before_clinical_flow(p_operacion,p_datos-'tipo_cambio_caja');
  RETURN result||jsonb_build_object('tipo_cambio_caja',(SELECT tipo_cambio_caja FROM public.veterinaria WHERE id_veterinaria=actor.id_veterinaria));
 ELSIF p_operacion='recibo' THEN
  actor:=private.lock_actor('pagos.ver');PERFORM private.op_body(p_datos,ARRAY['id_pago']);
  SELECT * INTO paid FROM public.pago WHERE id_pago=(p_datos->>'id_pago')::uuid AND id_veterinaria=actor.id_veterinaria;
  IF NOT FOUND THEN RAISE EXCEPTION 'Pago no encontrado' USING ERRCODE='P0002';END IF;
  RETURN coalesce(paid.detalle,'{}')||jsonb_build_object('id_pago',paid.id_pago,'monto',paid.monto,'fecha_pago',paid.fecha_pago AT TIME ZONE 'America/Tijuana','metodo_pago',coalesce(paid.detalle->>'metodo_pago',(SELECT tipo FROM public.metododepago WHERE id_metodopago=paid.id_metodopago)));
 ELSIF p_operacion<>'pago_registrar' THEN RETURN private.fin_api_before_clinical_flow(p_operacion,p_datos);END IF;
 actor:=private.lock_actor('pagos.crear');PERFORM private.op_body(p_datos,ARRAY['id_orden','id_metodopago','fecha_pago','moneda_recibida','monto_recibido']);
 IF NOT private.has_permission('orden_recepcion.procesar') THEN RAISE EXCEPTION 'Permiso de procesamiento requerido' USING ERRCODE='42501';END IF;
 SELECT * INTO ord FROM public.orden_recepcion WHERE id_orden=(p_datos->>'id_orden')::uuid AND id_veterinaria=actor.id_veterinaria FOR UPDATE;
 IF NOT FOUND OR ord.estado='anulada' THEN RAISE EXCEPTION 'Orden no encontrada' USING ERRCODE='P0002';END IF;
 SELECT * INTO paid FROM public.pago WHERE id_orden=ord.id_orden AND id_veterinaria=actor.id_veterinaria;
 IF FOUND THEN RETURN jsonb_build_object('id_pago',paid.id_pago,'monto',paid.monto,'ya_registrado',true,'caja',paid.detalle->'caja');END IF;
 SELECT tipo INTO method FROM public.metododepago WHERE id_metodopago=(p_datos->>'id_metodopago')::uuid;
 IF NOT FOUND THEN RAISE EXCEPTION 'Método no encontrado' USING ERRCODE='P0002';END IF;
 data:=private.fin_order(ord.id_orden,actor.id_veterinaria);total:=(data->>'total')::numeric;
 IF lower(method)='efectivo' THEN
  received:=(p_datos->>'monto_recibido')::numeric;
  IF p_datos->>'moneda_recibida' IS NULL OR p_datos->>'moneda_recibida' NOT IN ('MXN','USD') OR received IS NULL OR received<0 OR received>999999999 OR received<>round(received,2) THEN RAISE EXCEPTION 'Importe y moneda recibidos requeridos' USING ERRCODE='22023';END IF;
  IF p_datos->>'moneda_recibida'='USD' THEN
   SELECT tipo_cambio_caja INTO rate FROM public.veterinaria WHERE id_veterinaria=actor.id_veterinaria FOR SHARE;
   IF rate IS NULL THEN RAISE EXCEPTION 'Configura el tipo de cambio de caja antes de recibir USD' USING ERRCODE='23514';END IF;
  ELSE rate:=1;END IF;
  converted:=round(received*rate,2);
  IF converted<total THEN RAISE EXCEPTION 'El efectivo recibido no cubre el total' USING ERRCODE='23514';END IF;
  cash:=jsonb_build_object('moneda_recibida',p_datos->>'moneda_recibida','monto_recibido',received,'tipo_cambio',rate,'equivalente_mxn',converted,'cambio_mxn',round(converted-total,2));
 ELSE
  IF p_datos?'monto_recibido' OR p_datos?'moneda_recibida' THEN RAISE EXCEPTION 'La calculadora aplica únicamente a efectivo' USING ERRCODE='22023';END IF;
 END IF;
 result:=private.fin_api_before_clinical_flow('pago_registrar',p_datos-'moneda_recibida'-'monto_recibido');
 UPDATE public.pago SET detalle=detalle||jsonb_build_object('receipt_version',1,'caja',cash,'metodo_pago',method,'registrado_por',actor.id,'registrado_por_nombre',actor.nombre,'registrado_en',now(),'clinica',(SELECT jsonb_build_object('nombre',nombre,'direccion',direccion,'telefono',telefono) FROM public.veterinaria WHERE id_veterinaria=actor.id_veterinaria)) WHERE id_pago=(result->>'id_pago')::uuid AND id_veterinaria=actor.id_veterinaria;
 RETURN result||jsonb_build_object('caja',cash);
END $$;

CREATE FUNCTION private.clinical_file_access(p_cat text,p_parent uuid,p_write boolean) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE tenant uuid:=private.my_veterinaria();module text;ok boolean;BEGIN
 module:=CASE p_cat WHEN 'vacunas' THEN 'vacunas' WHEN 'desparasitacion' THEN 'desparasitacion' WHEN 'estudios_resultado' THEN 'estudios' END;
 IF module IS NULL OR tenant IS NULL OR NOT private.cl_can(module||CASE WHEN p_write THEN '.editar' ELSE '.ver' END) THEN RETURN false;END IF;
 IF p_cat='vacunas' THEN SELECT EXISTS(SELECT 1 FROM public.vacunacion WHERE id_vacuna=p_parent AND id_veterinaria=tenant) INTO ok;
 ELSIF p_cat='desparasitacion' THEN SELECT EXISTS(SELECT 1 FROM public.desparasitacion WHERE id_desparasitacion=p_parent AND id_veterinaria=tenant) INTO ok;
 ELSE SELECT EXISTS(SELECT 1 FROM public.estudio_clinico WHERE id_estudio=p_parent AND id_veterinaria=tenant AND estado<>'solicitado') INTO ok;END IF;
 RETURN ok;
END $$;
CREATE OR REPLACE FUNCTION private.can_file(p_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE f public.archivo_clinica;p public.perfilusuario;BEGIN
 SELECT * INTO f FROM public.archivo_clinica WHERE id_archivo=p_id AND estado='listo';IF NOT FOUND THEN RETURN false;END IF;
 IF private.is_superadmin(auth.uid()) THEN RETURN f.categoria='logo' OR (f.categoria='soporte' AND private.can_ticket(f.contexto_id));END IF;
 SELECT * INTO p FROM public.perfilusuario WHERE id=auth.uid() AND activo AND id_veterinaria=f.id_veterinaria AND rol IN ('admin','recepcionista','medico');
 IF NOT FOUND THEN RETURN false;END IF;
 IF f.categoria='soporte' THEN RETURN (f.contexto_id IS NULL AND f.creado_por=p.id) OR private.can_ticket(f.contexto_id);END IF;
 IF private.my_veterinaria() IS DISTINCT FROM f.id_veterinaria THEN RETURN false;END IF;
 IF f.categoria='logo' THEN RETURN true;END IF;
 IF f.categoria IN ('vacunas','desparasitacion','estudios_resultado') THEN RETURN private.clinical_file_access(f.categoria,f.contexto_id,false);END IF;
 IF f.categoria='compras' THEN RETURN private.has_permission('compras.ver') AND EXISTS(SELECT 1 FROM public.compra WHERE id_compra=f.contexto_id AND id_veterinaria=f.id_veterinaria);END IF;
 RETURN p.rol IN ('admin','medico') AND private.has_permission('estudios.ver') AND EXISTS(SELECT 1 FROM public.consulta WHERE id_consulta=f.contexto_id AND id_veterinaria=f.id_veterinaria);
END $function$
;
CREATE OR REPLACE FUNCTION private.link_file()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE fid uuid;tenant uuid;cat text;parent uuid;f public.archivo_clinica;BEGIN
 tenant:=NEW.id_veterinaria;
 IF TG_TABLE_NAME='veterinaria' THEN fid:=NEW.logo_archivo;cat:='logo';parent:=NEW.id_veterinaria;
 ELSIF TG_TABLE_NAME='compra' THEN fid:=NEW.documento_archivo;cat:='compras';parent:=NEW.id_compra;
 ELSIF TG_TABLE_NAME='vacunacion' THEN fid:=NEW.archivo_adjunto;cat:='vacunas';parent:=NEW.id_vacuna;
 ELSIF TG_TABLE_NAME='desparasitacion' THEN fid:=NEW.archivo_adjunto;cat:='desparasitacion';parent:=NEW.id_desparasitacion;
 ELSIF TG_TABLE_NAME='estudio_clinico' THEN fid:=NEW.archivo_adjunto;SELECT categoria INTO cat FROM public.archivo_clinica WHERE id_archivo=fid AND id_veterinaria=tenant;IF cat NOT IN ('estudios','estudios_resultado') THEN RAISE EXCEPTION 'Categoría de estudio inválida' USING ERRCODE='23514';END IF;parent:=CASE WHEN cat='estudios' THEN NEW.id_consulta ELSE NEW.id_estudio END;
 ELSE fid:=NEW.adjunto;cat:='soporte';parent:=NEW.id_ticket;END IF;
 IF fid IS NULL THEN RETURN NEW;END IF;
 SELECT * INTO f FROM public.archivo_clinica WHERE id_archivo=fid AND id_veterinaria=tenant AND categoria=cat AND estado='listo' FOR UPDATE;
 IF NOT FOUND OR (f.contexto_id IS NOT NULL AND f.contexto_id<>parent) OR (f.vinculo_id IS NOT NULL AND f.vinculo_id<>parent) THEN RAISE EXCEPTION 'Archivo no válido para este registro' USING ERRCODE='23514';END IF;
 UPDATE public.archivo_clinica SET contexto_id=parent,vinculo_id=parent WHERE id_archivo=fid;
 RETURN NEW;
END $function$
;
CREATE TRIGGER preventive_file BEFORE INSERT OR UPDATE OF archivo_adjunto ON public.vacunacion FOR EACH ROW EXECUTE FUNCTION private.link_file();
CREATE TRIGGER preventive_file BEFORE INSERT OR UPDATE OF archivo_adjunto ON public.desparasitacion FOR EACH ROW EXECUTE FUNCTION private.link_file();
CREATE OR REPLACE FUNCTION private.platform_api(p_operacion text, p_datos jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
DECLARE sa boolean:=private.is_superadmin(auth.uid());p public.perfilusuario;v public.veterinaria;t public.ticket_soporte;f public.archivo_clinica;
 target public.perfilusuario;tenant uuid;rid uuid;result jsonb;rows_data jsonb;new_id uuid;lim integer:=25;off integer:=0;q text;has_patients boolean;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sesión requerida' USING ERRCODE='42501';END IF;
 IF p_operacion IN ('global_dashboard','tenants','tenant','tenant_guardar','tenant_estado','admin_objetivo','admin_estado') THEN
  IF NOT sa THEN RAISE EXCEPTION 'Superadmin requerido' USING ERRCODE='42501';END IF;
  IF p_operacion='global_dashboard' THEN
   PERFORM private.op_body(p_datos,ARRAY[]::text[]);
   RETURN jsonb_build_object('activos',(SELECT count(*) FROM public.veterinaria WHERE estado='activo'),'suspendidos',(SELECT count(*) FROM public.veterinaria WHERE estado='suspendido'),
    'usuarios',(SELECT count(*) FROM public.perfilusuario WHERE id_veterinaria IS NOT NULL AND NOT private.is_superadmin(id)),
    'administradores',(SELECT count(*) FROM public.perfilusuario WHERE rol='admin' AND id_veterinaria IS NOT NULL AND NOT private.is_superadmin(id)),
    'recientes',(SELECT count(*) FROM public.veterinaria WHERE creado_en>=now()-interval '30 days'),
    'tickets_abiertos',(SELECT count(*) FROM public.ticket_soporte WHERE estado='abierto'),
    'tickets_en_atencion',(SELECT count(*) FROM public.ticket_soporte WHERE estado IN ('en_revision','en_proceso')));
  ELSIF p_operacion='tenants' THEN
   PERFORM private.op_body(p_datos,ARRAY['q','estado','offset']);off:=coalesce((p_datos->>'offset')::integer,0);
   IF off NOT BETWEEN 0 AND 100000 OR length(p_datos->>'q')>150 THEN RAISE EXCEPTION 'Filtro inválido' USING ERRCODE='22023';END IF;
   SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY nombre,id_veterinaria),'[]') INTO rows_data FROM (
    SELECT v.id_veterinaria,v.nombre,v.estado,v.creado_en,v.telefono,v.correo,v.logo_archivo,
     (SELECT count(*) FROM public.perfilusuario WHERE id_veterinaria=v.id_veterinaria AND NOT private.is_superadmin(id)) usuarios,
     (SELECT count(*) FROM public.perfilusuario WHERE id_veterinaria=v.id_veterinaria AND rol='admin' AND NOT private.is_superadmin(id)) administradores
    FROM public.veterinaria v WHERE (nullif(p_datos->>'q','') IS NULL OR v.nombre ILIKE '%'||(p_datos->>'q')||'%')
     AND (nullif(p_datos->>'estado','') IS NULL OR v.estado=p_datos->>'estado') ORDER BY v.nombre,v.id_veterinaria LIMIT 25 OFFSET off
   ) x;RETURN jsonb_build_object('filas',rows_data,'offset',off,'hay_mas',jsonb_array_length(rows_data)=25);
  END IF;
  IF p_operacion IN ('admin_objetivo','admin_estado') THEN
   PERFORM private.op_body(p_datos,CASE WHEN p_operacion='admin_estado' THEN ARRAY['id_veterinaria','id','activo'] ELSE ARRAY['id_veterinaria','id'] END);
  ELSE PERFORM private.op_body(p_datos,CASE p_operacion WHEN 'tenant' THEN ARRAY['id'] WHEN 'tenant_estado' THEN ARRAY['id','estado','motivo'] ELSE ARRAY['id','nombre','direccion','telefono','correo'] END);END IF;
  tenant:=coalesce(p_datos->>'id_veterinaria',p_datos->>'id')::uuid;
  SELECT * INTO v FROM public.veterinaria WHERE id_veterinaria=tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Veterinaria no encontrada' USING ERRCODE='P0002';END IF;
  IF p_operacion IN ('admin_objetivo','admin_estado') THEN
   SELECT * INTO target FROM public.perfilusuario WHERE id=(p_datos->>'id')::uuid AND id_veterinaria=tenant AND rol='admin' AND NOT private.is_superadmin(id) FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Administrador no encontrado' USING ERRCODE='P0002';END IF;
   IF p_operacion='admin_estado' THEN
    IF jsonb_typeof(p_datos->'activo') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'Estado requerido' USING ERRCODE='22023';END IF;
    IF NOT (p_datos->>'activo')::boolean AND target.activo AND (SELECT count(*) FROM public.perfilusuario WHERE id_veterinaria=tenant AND rol='admin' AND activo AND NOT private.is_superadmin(id))<=1 THEN
     RAISE EXCEPTION 'Debe conservarse un administrador activo' USING ERRCODE='23514';END IF;
    UPDATE public.perfilusuario SET activo=(p_datos->>'activo')::boolean WHERE id=target.id RETURNING * INTO target;
    INSERT INTO public.auditoria_plataforma(id_veterinaria,id_usuario,accion,detalle) VALUES(tenant,auth.uid(),'admin_estado',jsonb_build_object('id',target.id,'activo',target.activo));
   END IF;RETURN jsonb_build_object('id',target.id,'id_veterinaria',tenant,'activo',target.activo,'nombre',target.nombre);
  ELSIF p_operacion='tenant_estado' THEN
   IF p_datos->>'estado' NOT IN ('activo','suspendido') OR p_datos->>'estado' IS NULL OR (p_datos->>'estado'='suspendido' AND nullif(btrim(p_datos->>'motivo'),'') IS NULL) OR length(p_datos->>'motivo')>2000 THEN
    RAISE EXCEPTION 'Estado y motivo de suspensión requeridos' USING ERRCODE='22023';END IF;
   UPDATE public.veterinaria SET estado=p_datos->>'estado',actualizado_en=now() WHERE id_veterinaria=tenant;
   INSERT INTO public.auditoria_plataforma(id_veterinaria,id_usuario,accion,detalle) VALUES(tenant,auth.uid(),'tenant_estado',jsonb_build_object('anterior',v.estado,'estado',p_datos->>'estado','motivo',p_datos->>'motivo'));
   RETURN jsonb_build_object('estado',p_datos->>'estado');
  ELSIF p_operacion='tenant_guardar' THEN
   IF nullif(btrim(p_datos->>'nombre'),'') IS NULL OR length(p_datos->>'nombre')>150 OR length(p_datos->>'telefono')>20 OR length(p_datos->>'direccion')>2000 OR length(p_datos->>'correo')>100
   OR (nullif(p_datos->>'correo','') IS NOT NULL AND p_datos->>'correo'!~'^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$') THEN RAISE EXCEPTION 'Datos de veterinaria inválidos' USING ERRCODE='22023';END IF;
   UPDATE public.veterinaria SET nombre=btrim(p_datos->>'nombre'),direccion=nullif(btrim(p_datos->>'direccion'),''),telefono=nullif(btrim(p_datos->>'telefono'),''),correo=nullif(btrim(p_datos->>'correo'),''),actualizado_en=now() WHERE id_veterinaria=tenant;
   INSERT INTO public.auditoria_plataforma(id_veterinaria,id_usuario,accion) VALUES(tenant,auth.uid(),'tenant_editar');RETURN jsonb_build_object('guardado',true);
  ELSE
   RETURN jsonb_build_object('veterinaria',to_jsonb(v),'usuarios',(SELECT count(*) FROM public.perfilusuario WHERE id_veterinaria=tenant AND NOT private.is_superadmin(id)),
    'por_rol',(SELECT coalesce(jsonb_object_agg(rol,n),'{}') FROM (SELECT rol,count(*) n FROM public.perfilusuario WHERE id_veterinaria=tenant AND NOT private.is_superadmin(id) GROUP BY rol) x),
    'pacientes',(SELECT count(*) FROM public.mascota m JOIN public.dueno d USING(id_dueno) WHERE d.id_veterinaria=tenant),
    'ultima_actividad',(SELECT max(u.last_sign_in_at) FROM auth.users u JOIN public.perfilusuario p ON p.id=u.id WHERE p.id_veterinaria=tenant AND NOT private.is_superadmin(p.id)),
    'administradores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nombre',p.nombre,'telefono',p.telefono,'activo',p.activo,'correo',u.email,'ultimo_acceso',u.last_sign_in_at) ORDER BY p.nombre,p.id),'[]') FROM public.perfilusuario p JOIN auth.users u ON u.id=p.id WHERE p.id_veterinaria=tenant AND p.rol='admin' AND NOT private.is_superadmin(p.id)));
  END IF;
 END IF;

 IF p_operacion IN ('tickets','ticket','ticket_crear','ticket_responder','ticket_estado') THEN
  IF NOT sa THEN p:=private.support_actor();END IF;
  IF p_operacion='tickets' THEN
   PERFORM private.op_body(p_datos,ARRAY['id_veterinaria','estado','prioridad','offset']);off:=coalesce((p_datos->>'offset')::integer,0);
   IF off NOT BETWEEN 0 AND 100000 OR (NOT sa AND nullif(p_datos->>'id_veterinaria','') IS NOT NULL AND (p_datos->>'id_veterinaria')::uuid<>p.id_veterinaria) THEN RAISE EXCEPTION 'Filtro no permitido' USING ERRCODE='42501';END IF;
   SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY actualizado_en DESC,id_ticket),'[]') INTO rows_data FROM (
    SELECT t.*,v.nombre veterinaria,p.nombre usuario FROM public.ticket_soporte t JOIN public.veterinaria v USING(id_veterinaria) JOIN public.perfilusuario p ON p.id=t.id_usuario
    WHERE private.can_ticket(t.id_ticket) AND (nullif(p_datos->>'id_veterinaria','') IS NULL OR t.id_veterinaria=(p_datos->>'id_veterinaria')::uuid)
     AND (nullif(p_datos->>'estado','') IS NULL OR t.estado=p_datos->>'estado') AND (nullif(p_datos->>'prioridad','') IS NULL OR t.prioridad=p_datos->>'prioridad')
    ORDER BY t.actualizado_en DESC,t.id_ticket LIMIT 25 OFFSET off
   ) x;RETURN jsonb_build_object('filas',rows_data,'offset',off,'hay_mas',jsonb_array_length(rows_data)=25);
  ELSIF p_operacion='ticket_crear' THEN
   IF sa THEN RAISE EXCEPTION 'Cuenta de clínica requerida' USING ERRCODE='42501';END IF;
   PERFORM private.op_body(p_datos,ARRAY['asunto','categoria','descripcion','prioridad','modulo','adjunto']);
   INSERT INTO public.ticket_soporte(id_veterinaria,id_usuario,rol,asunto,categoria,descripcion,prioridad,modulo,adjunto)
    VALUES(p.id_veterinaria,p.id,p.rol,btrim(p_datos->>'asunto'),p_datos->>'categoria',btrim(p_datos->>'descripcion'),coalesce(p_datos->>'prioridad','normal'),p_datos->>'modulo',(p_datos->>'adjunto')::uuid) RETURNING * INTO t;
   RETURN to_jsonb(t);
  END IF;
  PERFORM private.op_body(p_datos,CASE p_operacion WHEN 'ticket' THEN ARRAY['id'] WHEN 'ticket_estado' THEN ARRAY['id','estado'] ELSE ARRAY['id','mensaje','adjunto'] END);
  SELECT * INTO t FROM public.ticket_soporte WHERE id_ticket=(p_datos->>'id')::uuid AND private.can_ticket(id_ticket) FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Ticket no encontrado' USING ERRCODE='P0002';END IF;
  IF p_operacion='ticket_estado' THEN
   IF NOT sa THEN RAISE EXCEPTION 'Superadmin requerido' USING ERRCODE='42501';END IF;
   IF p_datos->>'estado' NOT IN ('abierto','en_revision','en_proceso','resuelto','cerrado') OR p_datos->>'estado' IS NULL THEN RAISE EXCEPTION 'Estado inválido' USING ERRCODE='22023';END IF;
   UPDATE public.ticket_soporte SET estado=p_datos->>'estado',actualizado_en=now(),cerrado_en=CASE WHEN p_datos->>'estado'='cerrado' THEN now() ELSE NULL END WHERE id_ticket=t.id_ticket;
   INSERT INTO public.ticket_respuesta(id_ticket,id_veterinaria,id_usuario,es_superadmin,mensaje) VALUES(t.id_ticket,t.id_veterinaria,auth.uid(),true,'Estado actualizado: '||(p_datos->>'estado'));
  ELSIF p_operacion='ticket_responder' THEN
   IF t.estado='cerrado' THEN RAISE EXCEPTION 'El ticket está cerrado' USING ERRCODE='23514';END IF;
   INSERT INTO public.ticket_respuesta(id_ticket,id_veterinaria,id_usuario,es_superadmin,mensaje,adjunto) VALUES(t.id_ticket,t.id_veterinaria,auth.uid(),sa,btrim(p_datos->>'mensaje'),(p_datos->>'adjunto')::uuid);
   UPDATE public.ticket_soporte SET actualizado_en=now() WHERE id_ticket=t.id_ticket;
  END IF;
  RETURN jsonb_build_object('ticket',(SELECT to_jsonb(x)||jsonb_build_object('veterinaria',v.nombre,'usuario',p.nombre) FROM public.ticket_soporte x JOIN public.veterinaria v USING(id_veterinaria) JOIN public.perfilusuario p ON p.id=x.id_usuario WHERE x.id_ticket=t.id_ticket),
   'respuestas',(SELECT coalesce(jsonb_agg(to_jsonb(r)-'id_veterinaria' ORDER BY r.creado_en,r.id_respuesta),'[]') FROM public.ticket_respuesta r WHERE r.id_ticket=t.id_ticket));
 END IF;


 IF p_operacion IN ('propietarios_resumen','propietario','citas_explorar') THEN
  tenant:=private.my_veterinaria();
  IF tenant IS NULL OR NOT private.has_permission(CASE WHEN p_operacion='citas_explorar' THEN 'citas.ver' ELSE 'propietarios.ver' END) THEN RAISE EXCEPTION 'Permiso requerido' USING ERRCODE='42501';END IF;
  off:=coalesce((p_datos->>'offset')::integer,0);q:=coalesce(p_datos->>'q','');
  IF off NOT BETWEEN 0 AND 100000 OR length(q)>150 THEN RAISE EXCEPTION 'Filtro inválido' USING ERRCODE='22023';END IF;
  IF p_operacion='citas_explorar' THEN
   PERFORM private.op_body(p_datos,ARRAY['vista','fecha','medico','estado','q','offset']);
   IF p_datos->>'vista' NOT IN ('hoy','pendientes','todas') OR p_datos->>'vista' IS NULL THEN RAISE EXCEPTION 'Vista inválida' USING ERRCODE='22023';END IF;
   SELECT coalesce(jsonb_agg(private.op_appointment_json(x.id_cita) ORDER BY x.fecha_inicio,x.id_cita),'[]') INTO rows_data FROM (
    SELECT c.id_cita,c.fecha_inicio FROM public.cita c JOIN public.mascota m USING(id_mascota) JOIN public.dueno d ON d.id_dueno=c.id_dueno LEFT JOIN public.perfilusuario pr ON pr.id=c.id_medico
    WHERE c.id_veterinaria=tenant AND (p_datos->>'vista'<>'pendientes' OR c.estado IN ('programada','confirmada','en_espera','en_consulta'))
     AND (p_datos->>'vista'<>'hoy' OR (c.fecha_inicio AT TIME ZONE 'America/Tijuana')::date=coalesce((p_datos->>'fecha')::date,(now() AT TIME ZONE 'America/Tijuana')::date))
     AND (p_datos->>'vista'='hoy' OR nullif(p_datos->>'fecha','') IS NULL OR (c.fecha_inicio AT TIME ZONE 'America/Tijuana')::date=(p_datos->>'fecha')::date)
     AND (nullif(p_datos->>'medico','') IS NULL OR c.id_medico=(p_datos->>'medico')::uuid)
     AND (nullif(p_datos->>'estado','') IS NULL OR c.estado=p_datos->>'estado')
     AND (q='' OR m.nombre ILIKE '%'||q||'%' OR d.nombre ILIKE '%'||q||'%' OR pr.nombre ILIKE '%'||q||'%')
    ORDER BY c.fecha_inicio,c.id_cita LIMIT 50 OFFSET off
   ) x;RETURN jsonb_build_object('filas',rows_data,'offset',off,'hay_mas',jsonb_array_length(rows_data)=50);
  END IF;
  has_patients:=private.has_permission('pacientes.ver');
  IF p_operacion='propietarios_resumen' THEN
   PERFORM private.op_body(p_datos,ARRAY['q','offset']);
   SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY nombre,id_dueno),'[]') INTO rows_data FROM (
    SELECT d.id_dueno,d.nombre,d.telefono,d.correo,d.direccion,
     CASE WHEN has_patients THEN (SELECT count(*) FROM public.mascota m WHERE m.id_dueno=d.id_dueno) ELSE NULL END total_pacientes,
     CASE WHEN has_patients THEN (SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY nombre,id_mascota),'[]') FROM (SELECT m.id_mascota,m.nombre FROM public.mascota m WHERE m.id_dueno=d.id_dueno ORDER BY m.nombre,m.id_mascota LIMIT 2) a) ELSE '[]'::jsonb END pacientes
    FROM public.dueno d WHERE d.id_veterinaria=tenant AND (q='' OR d.nombre ILIKE '%'||q||'%' OR d.telefono ILIKE '%'||q||'%' OR
     (has_patients AND EXISTS(SELECT 1 FROM public.mascota m WHERE m.id_dueno=d.id_dueno AND lower(m.nombre) LIKE lower(q)||'%')))
    ORDER BY d.nombre,d.id_dueno LIMIT 25 OFFSET off
   ) x;RETURN jsonb_build_object('filas',rows_data,'offset',off,'hay_mas',jsonb_array_length(rows_data)=25);
  END IF;
  PERFORM private.op_body(p_datos,ARRAY['id','offset']);rid:=(p_datos->>'id')::uuid;
  IF NOT EXISTS(SELECT 1 FROM public.dueno WHERE id_dueno=rid AND id_veterinaria=tenant) THEN RAISE EXCEPTION 'Propietario no encontrado' USING ERRCODE='P0002';END IF;
  SELECT CASE WHEN has_patients THEN coalesce(jsonb_agg(to_jsonb(x) ORDER BY nombre,id_mascota),'[]') ELSE '[]'::jsonb END INTO rows_data FROM (
   SELECT id_mascota,nombre,especie,raza,sexo FROM public.mascota WHERE id_dueno=rid ORDER BY nombre,id_mascota LIMIT 100 OFFSET off
  ) x;
  RETURN jsonb_build_object('propietario',(SELECT jsonb_build_object('id_dueno',id_dueno,'nombre',nombre,'telefono',telefono,'correo',correo,'direccion',direccion) FROM public.dueno WHERE id_dueno=rid AND id_veterinaria=tenant),
   'pacientes',rows_data,'total_pacientes',CASE WHEN has_patients THEN (SELECT count(*) FROM public.mascota WHERE id_dueno=rid) ELSE NULL END,'offset',off,'hay_mas',has_patients AND jsonb_array_length(rows_data)=100);
 END IF;
 IF p_operacion IN ('sesion_plataforma','logo','logo_guardar','archivo_preparar','archivo','archivo_borrar') THEN
  IF NOT sa THEN p:=private.support_actor();tenant:=p.id_veterinaria;END IF;
  IF p_operacion='sesion_plataforma' THEN
   PERFORM private.op_body(p_datos,ARRAY[]::text[]);RETURN jsonb_build_object('nombre_veterinaria',CASE WHEN sa THEN NULL ELSE (SELECT nombre FROM public.veterinaria WHERE id_veterinaria=tenant) END,'superadmin',sa,'estado',CASE WHEN sa THEN NULL ELSE (SELECT estado FROM public.veterinaria WHERE id_veterinaria=tenant) END,
    'logo_archivo',CASE WHEN sa THEN NULL ELSE (SELECT logo_archivo FROM public.veterinaria WHERE id_veterinaria=tenant) END);
  ELSIF p_operacion IN ('logo','logo_guardar') THEN
   IF sa THEN RAISE EXCEPTION 'Cuenta de clínica requerida' USING ERRCODE='42501';END IF;
   PERFORM private.op_body(p_datos,CASE WHEN p_operacion='logo' THEN ARRAY[]::text[] ELSE ARRAY['id_archivo'] END);
   IF private.my_veterinaria() IS NULL THEN RAISE EXCEPTION 'Veterinaria suspendida' USING ERRCODE='42501';END IF;
   IF p_operacion='logo_guardar' THEN
    p:=private.lock_actor('configuracion.editar');UPDATE public.veterinaria SET logo_archivo=(p_datos->>'id_archivo')::uuid,actualizado_en=now() WHERE id_veterinaria=tenant;
   END IF;RETURN jsonb_build_object('id_archivo',(SELECT logo_archivo FROM public.veterinaria WHERE id_veterinaria=tenant));
  ELSIF p_operacion='archivo_preparar' THEN
   PERFORM private.op_body(p_datos,ARRAY['categoria','contexto_id','nombre','mime','tamano']);
   IF p_datos->>'categoria'='soporte' THEN
    rid:=(p_datos->>'contexto_id')::uuid;
    IF rid IS NOT NULL THEN SELECT * INTO t FROM public.ticket_soporte WHERE id_ticket=rid AND private.can_ticket(id_ticket) AND estado<>'cerrado';IF NOT FOUND THEN RAISE EXCEPTION 'Ticket no encontrado' USING ERRCODE='P0002';END IF;tenant:=t.id_veterinaria;
    ELSIF sa THEN RAISE EXCEPTION 'Selecciona un ticket' USING ERRCODE='22023';END IF;
   ELSE
    IF sa OR private.my_veterinaria() IS NULL THEN RAISE EXCEPTION 'Operación de clínica requerida' USING ERRCODE='42501';END IF;
    IF p_datos->>'categoria'='logo' THEN p:=private.lock_actor('configuracion.editar');rid:=tenant;
    ELSIF p_datos->>'categoria'='compras' THEN
     p:=private.lock_actor('compras.recibir');rid:=(p_datos->>'contexto_id')::uuid;
     IF NOT EXISTS(SELECT 1 FROM public.compra WHERE id_compra=rid AND id_veterinaria=tenant AND estado='pendiente') THEN RAISE EXCEPTION 'Compra pendiente no encontrada' USING ERRCODE='P0002';END IF;
    ELSIF p_datos->>'categoria' IN ('vacunas','desparasitacion','estudios_resultado') THEN
     rid:=(p_datos->>'contexto_id')::uuid;IF NOT private.clinical_file_access(p_datos->>'categoria',rid,true) THEN RAISE EXCEPTION 'Registro clínico no disponible' USING ERRCODE='42501';END IF;
    ELSIF p_datos->>'categoria'='estudios' THEN
     rid:=(p_datos->>'contexto_id')::uuid;PERFORM private.cl_open(rid,CASE WHEN private.has_permission('estudios.crear') THEN 'estudios.crear' ELSE 'estudios.editar' END);
    ELSE RAISE EXCEPTION 'Categoría inválida' USING ERRCODE='22023';END IF;
   END IF;
   new_id:=gen_random_uuid();
   INSERT INTO public.archivo_clinica(id_archivo,id_veterinaria,categoria,contexto_id,bucket,ruta,nombre,mime,tamano,creado_por)
    VALUES(new_id,tenant,p_datos->>'categoria',rid,CASE WHEN p_datos->>'categoria'='logo' THEN 'clinic-assets' ELSE 'clinic-files' END,
     tenant::text||'/'||(p_datos->>'categoria')||'/'||new_id::text||CASE p_datos->>'mime' WHEN 'application/pdf' THEN '.pdf' WHEN 'image/png' THEN '.png' ELSE '.jpg' END,
     btrim(p_datos->>'nombre'),p_datos->>'mime',(p_datos->>'tamano')::integer,auth.uid()) RETURNING * INTO f;
   RETURN to_jsonb(f);
  END IF;
  PERFORM private.op_body(p_datos,ARRAY['id']);
  -- Serialize attachment binding against physical deletion before checking references.
  IF p_operacion='archivo_borrar' THEN
   SELECT * INTO f FROM public.archivo_clinica WHERE id_archivo=(p_datos->>'id')::uuid AND creado_por=auth.uid() FOR UPDATE;
  ELSE SELECT * INTO f FROM public.archivo_clinica WHERE id_archivo=(p_datos->>'id')::uuid;END IF;
  IF f.id_archivo IS NULL THEN RAISE EXCEPTION 'Archivo no encontrado' USING ERRCODE='P0002';END IF;
  IF f.categoria IN ('vacunas','desparasitacion','estudios_resultado') AND NOT private.clinical_file_access(f.categoria,f.contexto_id,f.estado='pendiente') THEN RAISE EXCEPTION 'Archivo no encontrado' USING ERRCODE='P0002';END IF;
  IF p_operacion='archivo' THEN
   IF NOT private.can_file(f.id_archivo) AND NOT (f.creado_por=auth.uid() AND f.estado='pendiente' AND ((f.categoria='soporte' AND (f.contexto_id IS NULL OR private.can_ticket(f.contexto_id))) OR (NOT sa AND private.my_veterinaria()=f.id_veterinaria AND private.has_permission(CASE f.categoria WHEN 'logo' THEN 'configuracion.editar' WHEN 'compras' THEN 'compras.recibir' WHEN 'vacunas' THEN 'vacunas.editar' WHEN 'desparasitacion' THEN 'desparasitacion.editar' WHEN 'estudios_resultado' THEN 'estudios.editar' ELSE CASE WHEN private.has_permission('estudios.crear') THEN 'estudios.crear' ELSE 'estudios.editar' END END)))) THEN
    RAISE EXCEPTION 'Archivo no encontrado' USING ERRCODE='P0002';END IF;
  ELSE
   IF f.creado_por<>auth.uid() OR (NOT private.can_file(f.id_archivo) AND f.estado NOT IN ('pendiente','eliminando')) OR (NOT sa AND tenant IS DISTINCT FROM f.id_veterinaria) OR (sa AND f.categoria<>'soporte') THEN RAISE EXCEPTION 'Archivo no encontrado' USING ERRCODE='P0002';END IF;
   IF EXISTS(SELECT 1 FROM public.veterinaria WHERE logo_archivo=f.id_archivo) OR EXISTS(SELECT 1 FROM public.compra WHERE documento_archivo=f.id_archivo) OR EXISTS(SELECT 1 FROM public.estudio_clinico WHERE archivo_adjunto=f.id_archivo)
    OR (f.categoria IN ('estudios','estudios_resultado','vacunas','desparasitacion') AND f.vinculo_id IS NOT NULL) OR EXISTS(SELECT 1 FROM public.vacunacion WHERE archivo_adjunto=f.id_archivo) OR EXISTS(SELECT 1 FROM public.desparasitacion WHERE archivo_adjunto=f.id_archivo)
    OR EXISTS(SELECT 1 FROM public.ticket_soporte WHERE adjunto=f.id_archivo) OR EXISTS(SELECT 1 FROM public.ticket_respuesta WHERE adjunto=f.id_archivo)
    OR EXISTS(SELECT 1 FROM public.documento_clinico WHERE contenido::text LIKE '%'||f.id_archivo::text||'%') THEN RAISE EXCEPTION 'El archivo conserva referencias históricas' USING ERRCODE='23514';END IF;
   UPDATE public.archivo_clinica SET estado='eliminando' WHERE id_archivo=f.id_archivo;
  END IF;RETURN to_jsonb(f);
 END IF;

 RAISE EXCEPTION 'Operación inválida' USING ERRCODE='22023';
END $function$
;

CREATE FUNCTION public.vettrack_flujo_clinico(p_tipo text,p_datos jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF p_tipo IN ('vacuna','desparasitacion') THEN RETURN private.clinical_preventive(p_tipo,p_datos);
 ELSIF p_tipo='estudio' THEN RETURN private.clinical_study(p_datos);END IF;
 RAISE EXCEPTION 'Registro clínico inválido' USING ERRCODE='22023';
END $$;
REVOKE ALL ON FUNCTION public.vettrack_flujo_clinico(text,jsonb) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.vettrack_flujo_clinico(text,jsonb) TO authenticated;
REVOKE ALL ON FUNCTION private.clinical_record_scope(),private.clinical_patient(uuid,text),private.clinical_preventive(text,jsonb),private.clinical_study(jsonb),private.delivery_rows(uuid,uuid),private.clinical_file_access(text,uuid,boolean),private.inv_api(text,jsonb),private.fin_api(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
-- Existing public invoker RPCs call these guarded dispatchers.
GRANT EXECUTE ON FUNCTION private.inv_api(text,jsonb),private.fin_api(text,jsonb) TO authenticated;
COMMIT;
