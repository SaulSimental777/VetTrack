BEGIN;

-- Type and sale eligibility are separate. Existing controlled medicines keep
-- their prescription guards; this does not turn them into over-the-counter goods.
ALTER TABLE public.producto ADD COLUMN venta_habilitada boolean;
UPDATE public.producto SET venta_habilitada=tipo_producto='venta_libre' OR (tipo_producto='medicamento' AND grupo_prescripcion IN ('II','III'));
ALTER TABLE public.producto ALTER COLUMN venta_habilitada SET NOT NULL,ALTER COLUMN venta_habilitada SET DEFAULT false;

ALTER TABLE public.vacunacion ALTER COLUMN fecha_aplicacion DROP NOT NULL;
ALTER TABLE public.desparasitacion ALTER COLUMN fecha DROP NOT NULL,ALTER COLUMN dosis DROP NOT NULL;
ALTER TABLE public.vacunacion DROP CONSTRAINT vacuna_registro_check;
ALTER TABLE public.vacunacion ADD CONSTRAINT vacuna_registro_check CHECK(registro_tipo='legacy' OR
 (origen IS NOT NULL AND evidencia IS NOT NULL AND registrado_por IS NOT NULL AND registrado_en IS NOT NULL AND idempotencia IS NOT NULL AND
 ((registro_tipo='antecedente' AND id_consulta IS NULL AND id_producto IS NULL AND id_movimiento IS NULL) OR
 (registro_tipo='aplicacion' AND fecha_aplicacion IS NOT NULL AND id_consulta IS NOT NULL AND evidencia='verificada' AND
 ((origen='propietario' AND id_producto IS NULL AND id_movimiento IS NULL) OR (origen='esta_clinica' AND ((id_producto IS NULL AND id_movimiento IS NULL) OR (id_producto IS NOT NULL AND id_movimiento IS NOT NULL))))))));
ALTER TABLE public.desparasitacion DROP CONSTRAINT desparasita_registro_check;
ALTER TABLE public.desparasitacion ADD CONSTRAINT desparasita_registro_check CHECK(registro_tipo='legacy' OR
 (origen IS NOT NULL AND evidencia IS NOT NULL AND registrado_por IS NOT NULL AND registrado_en IS NOT NULL AND idempotencia IS NOT NULL AND
 ((registro_tipo='antecedente' AND id_consulta IS NULL AND id_producto IS NULL AND id_movimiento IS NULL) OR
 (registro_tipo='aplicacion' AND fecha IS NOT NULL AND id_consulta IS NOT NULL AND evidencia='verificada' AND
 ((origen='propietario' AND id_producto IS NULL AND id_movimiento IS NULL) OR (origen='esta_clinica' AND ((id_producto IS NULL AND id_movimiento IS NULL) OR (id_producto IS NOT NULL AND id_movimiento IS NOT NULL))))))));

ALTER TABLE public.venta_preparada ADD COLUMN id_orden uuid,
 ADD COLUMN idempotencia uuid,ADD COLUMN solicitud jsonb,ADD COLUMN auditoria jsonb NOT NULL DEFAULT '[]',ADD COLUMN cliente_nombre text CHECK(length(cliente_nombre)<=200),
 ADD CONSTRAINT venta_orden_tenant_fk FOREIGN KEY(id_orden,id_veterinaria) REFERENCES public.orden_recepcion(id_orden,id_veterinaria);
CREATE UNIQUE INDEX venta_orden_uidx ON public.venta_preparada(id_orden) WHERE id_orden IS NOT NULL;
CREATE INDEX venta_orden_tenant_idx ON public.venta_preparada(id_orden,id_veterinaria);
CREATE UNIQUE INDEX venta_operacion_uidx ON public.venta_preparada(id_veterinaria,idempotencia) WHERE idempotencia IS NOT NULL;
ALTER TABLE public.venta_preparada_detalle ADD COLUMN id_orden_receta uuid,
 ADD COLUMN id_receta_detalle uuid,ADD COLUMN id_movimiento uuid,
 ADD CONSTRAINT venta_detalle_receta_orden_tenant_fk FOREIGN KEY(id_orden_receta,id_veterinaria) REFERENCES public.orden_recepcion(id_orden,id_veterinaria),
 ADD CONSTRAINT venta_detalle_movimiento_tenant_fk FOREIGN KEY(id_movimiento,id_veterinaria) REFERENCES public.movimiento_inventario(id_movimiento,id_veterinaria),
 ADD CONSTRAINT venta_detalle_receta_par_check CHECK((id_orden_receta IS NULL)=(id_receta_detalle IS NULL));
-- No hard detail FK: historical prescription detail IDs may be replaced on a
-- valid reopening. Confirmation validates the live detail and frozen document.
CREATE INDEX venta_detalle_receta_orden_idx ON public.venta_preparada_detalle(id_orden_receta,id_veterinaria);
CREATE INDEX venta_detalle_movimiento_idx ON public.venta_preparada_detalle(id_movimiento,id_veterinaria);
CREATE UNIQUE INDEX venta_detalle_receta_uidx ON public.venta_preparada_detalle(id_receta_detalle,id_veterinaria) WHERE id_receta_detalle IS NOT NULL;
ALTER TABLE public.pago ADD COLUMN id_venta uuid,
 ADD CONSTRAINT pago_venta_tenant_fk FOREIGN KEY(id_venta,id_veterinaria) REFERENCES public.venta_preparada(id_venta,id_veterinaria),
 ADD CONSTRAINT pago_venta_destino_check CHECK(id_venta IS NULL OR (id_orden IS NULL AND id_cita IS NULL AND id_dueno IS NULL));
CREATE UNIQUE INDEX pago_venta_uidx ON public.pago(id_venta) WHERE id_venta IS NOT NULL;
CREATE INDEX pago_venta_tenant_idx ON public.pago(id_venta,id_veterinaria);

-- Explicit role defaults only. Individual usuario_permiso allow/deny remains authoritative.
INSERT INTO public.rol_permiso(rol,clave) VALUES
 ('medico','inventario.ver'),('medico','inventario.uso_clinico'),('medico','medicamentos.ver'),
 ('recepcionista','inventario.ver'),('recepcionista','inventario.entregar'),('recepcionista','inventario.vender'),('recepcionista','medicamentos.ver'),
 ('recepcionista','venta_libre.ver'),('recepcionista','venta_libre.preparar'),('recepcionista','orden_recepcion.ver'),('recepcionista','orden_recepcion.procesar'),('recepcionista','pagos.ver'),('recepcionista','pagos.crear') ON CONFLICT DO NOTHING;

CREATE FUNCTION private.sale_actor(p_permission text) RETURNS public.perfilusuario LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;BEGIN
 actor:=private.lock_actor(p_permission);
 IF actor.rol NOT IN ('admin','recepcionista') THEN RAISE EXCEPTION 'Se requiere una cuenta administrativa de clínica' USING ERRCODE='42501';END IF;
 RETURN actor;
END $$;

CREATE FUNCTION private.sale_cash(p_total numeric,p_method uuid,p_data jsonb,p_tenant uuid) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE method text;rate numeric;received numeric;converted numeric;BEGIN
 SELECT tipo INTO method FROM public.metododepago WHERE id_metodopago=p_method;
 IF NOT FOUND THEN RAISE EXCEPTION 'Método no encontrado' USING ERRCODE='P0002';END IF;
 IF coalesce((p_data->>'fecha_pago')::timestamptz,now())>now()+interval '5 minutes' THEN RAISE EXCEPTION 'Fecha de pago futura' USING ERRCODE='22023';END IF;
 IF lower(method)<>'efectivo' THEN
  IF p_data?'moneda_recibida' OR p_data?'monto_recibido' THEN RAISE EXCEPTION 'La calculadora aplica únicamente a efectivo' USING ERRCODE='22023';END IF;RETURN NULL;
 END IF;
 received:=(p_data->>'monto_recibido')::numeric;
 IF p_data->>'moneda_recibida' IS NULL OR p_data->>'moneda_recibida' NOT IN ('MXN','USD') OR received IS NULL OR received<0 OR received>999999999 OR received<>round(received,2) THEN RAISE EXCEPTION 'Importe y moneda recibidos requeridos' USING ERRCODE='22023';END IF;
 IF p_data->>'moneda_recibida'='USD' THEN
  SELECT tipo_cambio_caja INTO rate FROM public.veterinaria WHERE id_veterinaria=p_tenant FOR SHARE;
  IF rate IS NULL THEN RAISE EXCEPTION 'Configura el tipo de cambio de caja antes de recibir USD' USING ERRCODE='23514';END IF;
 ELSE rate:=1;END IF;
 converted:=round(received*rate,2);
 IF converted<p_total THEN RAISE EXCEPTION 'El efectivo recibido no cubre el total' USING ERRCODE='23514';END IF;
 RETURN jsonb_build_object('moneda_recibida',p_data->>'moneda_recibida','monto_recibido',received,'tipo_cambio',rate,'equivalente_mxn',converted,'cambio_mxn',round(converted-p_total,2));
END $$;

CREATE FUNCTION private.sale_rows(p_sale uuid,p_tenant uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object('id_detalle',d.id_detalle,'id_producto',d.id_producto,'nombre',d.nombre,'cantidad',d.cantidad,'precio_unitario',d.precio_unitario,'subtotal',round(d.cantidad*d.precio_unitario,2),'id_orden_receta',d.id_orden_receta,'id_receta_detalle',d.id_receta_detalle,'id_movimiento',d.id_movimiento) ORDER BY d.id_detalle),'[]') FROM public.venta_preparada_detalle d WHERE d.id_venta=p_sale AND d.id_veterinaria=p_tenant;
$$;

CREATE FUNCTION private.sale_product(p_id uuid,p_tenant uuid,p_prescription boolean DEFAULT false) RETURNS public.producto LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE p public.producto;BEGIN
 SELECT * INTO p FROM public.producto WHERE id_producto=p_id AND id_veterinaria=p_tenant AND activo FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Producto no encontrado' USING ERRCODE='P0002';END IF;
 IF NOT p.venta_habilitada THEN RAISE EXCEPTION 'Este producto es solo para uso interno' USING ERRCODE='23514';END IF;
 IF p.tipo_producto='medicamento' THEN
  IF p.grupo_prescripcion NOT IN ('II','III') THEN RAISE EXCEPTION 'Requiere control autorizado; no se permite esta entrega' USING ERRCODE='23514';END IF;
  IF (p.requiere_receta OR p.grupo_prescripcion='II') AND NOT p_prescription THEN RAISE EXCEPTION 'Este medicamento requiere una receta válida registrada en VetTrack.' USING ERRCODE='23514';END IF;
 END IF;
 RETURN p;
END $$;

CREATE OR REPLACE FUNCTION private.clinical_preventive(p_kind text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;tenant uuid;patient uuid;cid uuid;rid uuid;module text;tab text;pk text;existing jsonb;row_data jsonb;movement jsonb;editing boolean;mode text;key uuid;actual_lot text;BEGIN
 module:=CASE p_kind WHEN 'vacuna' THEN 'vacunas' WHEN 'desparasitacion' THEN 'desparasitacion' END;
 IF module IS NULL THEN RAISE EXCEPTION 'Registro preventivo inválido' USING ERRCODE='22023';END IF;
 IF EXISTS(SELECT 1 FROM jsonb_each_text(p_data) v WHERE length(v.value)>20000) THEN RAISE EXCEPTION 'Dato clínico demasiado largo' USING ERRCODE='22023';END IF;
 PERFORM private.op_body(p_data,ARRAY['id','id_mascota','id_consulta','idempotencia','registro_tipo','origen','evidencia','nombre','laboratorio','lote','fecha_aplicacion','proxima_aplicacion','producto','dosis','peso','fecha','proxima_fecha','observaciones','id_producto','cantidad','archivo_adjunto','captura_tipo']);
 IF p_data?'captura_tipo' THEN
  IF p_data->>'captura_tipo'='antecedente' THEN
   IF nullif(p_data->>'id_consulta','') IS NOT NULL OR nullif(p_data->>'id_producto','') IS NOT NULL OR nullif(p_data->>'cantidad','') IS NOT NULL THEN RAISE EXCEPTION 'Antecedente sin consumo ni consulta' USING ERRCODE='22023';END IF;
   p_data:=p_data||jsonb_build_object('registro_tipo','antecedente','origen','propietario','evidencia','referida');
  ELSIF p_data->>'captura_tipo'='propietario' THEN
   IF nullif(p_data->>'id_producto','') IS NOT NULL OR nullif(p_data->>'cantidad','') IS NOT NULL THEN RAISE EXCEPTION 'Producto del propietario sin consumo de inventario' USING ERRCODE='22023';END IF;
   p_data:=p_data||jsonb_build_object('registro_tipo','aplicacion','origen','propietario','evidencia','verificada');
  ELSIF p_data->>'captura_tipo'='clinica' THEN
   IF nullif(p_data->>'id_producto','') IS NULL THEN RAISE EXCEPTION 'Selecciona el producto de inventario' USING ERRCODE='22023';END IF;
   p_data:=p_data||jsonb_build_object('registro_tipo','aplicacion','origen','esta_clinica','evidencia','verificada');
  ELSE RAISE EXCEPTION 'Selecciona qué deseas registrar' USING ERRCODE='22023';END IF;
 END IF;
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
  IF p_data->>'origen' NOT IN ('esta_clinica','propietario') OR p_data->>'evidencia'<>'verificada' THEN RAISE EXCEPTION 'Aplicación actual requiere registro propio verificado' USING ERRCODE='22023';END IF;
 END IF;
 IF p_kind='vacuna' AND (nullif(btrim(p_data->>'nombre'),'') IS NULL OR (mode='aplicacion' AND p_data->>'fecha_aplicacion' IS NULL)) THEN RAISE EXCEPTION 'Vacuna y fecha requeridas' USING ERRCODE='22023';END IF;
 IF p_kind='desparasitacion' AND (nullif(btrim(p_data->>'producto'),'') IS NULL OR (mode='aplicacion' AND p_data->>'fecha' IS NULL)) THEN RAISE EXCEPTION 'Producto, dosis y fecha requeridos' USING ERRCODE='22023';END IF;
 IF mode='aplicacion' AND p_data->>'origen'='propietario' AND (nullif(p_data->>'id_producto','') IS NOT NULL OR nullif(p_data->>'cantidad','') IS NOT NULL) THEN RAISE EXCEPTION 'Producto del propietario sin consumo de inventario' USING ERRCODE='22023';END IF;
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
  NEW.contenido:=NEW.contenido||jsonb_build_object('pdf_version',6);
  NEW.contenido:=jsonb_set(NEW.contenido,'{contexto,paciente}',coalesce(NEW.contenido->'contexto'->'paciente','{}')||jsonb_build_object('fecha_nacimiento',birth));
  NEW.contenido:=jsonb_set(NEW.contenido,'{contexto,propietario}',coalesce(NEW.contenido->'contexto'->'propietario','{}')||jsonb_build_object('direccion',owner_address));
 END IF;
 RETURN NEW;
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
   UNION ALL SELECT v.id_vacuna,'vacuna',coalesce(v.fecha_aplicacion::timestamp AT TIME ZONE 'America/Tijuana',v.registrado_en),v.id_consulta,v.nombre,to_jsonb(v) FROM public.vacunacion v
    WHERE v.id_mascota=p_mascota AND v.id_veterinaria=private.my_veterinaria() AND private.has_permission('vacunas.ver')
   UNION ALL SELECT d.id_desparasitacion,'desparasitacion',coalesce(d.fecha::timestamp AT TIME ZONE 'America/Tijuana',d.registrado_en),d.id_consulta,d.producto,to_jsonb(d) FROM public.desparasitacion d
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

CREATE OR REPLACE FUNCTION private.inv_api(p_operacion text,p_datos jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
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
   SELECT * INTO doc FROM public.documento_clinico WHERE id_consulta=ord.id_consulta AND id_veterinaria=actor.id_veterinaria AND revision=ord.revision AND tipo='nota_consulta' AND contenido->>'pdf_version' IN ('4','5','6');
   license:=doc.contenido#>>'{contexto,medico,cedula_profesional}';
   IF doc.id_documento IS NULL OR license!~'^[0-9]{5,20}$' OR license IS NULL OR nullif(btrim(doc.contenido#>>'{contexto,clinica,direccion}'),'') IS NULL OR nullif(btrim(doc.contenido#>>'{contexto,paciente,especie}'),'') IS NULL OR
    NOT EXISTS(SELECT 1 FROM jsonb_array_elements(doc.contenido#>'{receta,detalles}') d WHERE d->>'id_detalle'=detail.id_detalle::text AND d->>'id_producto'=detail.id_producto::text AND d->>'grupo_prescripcion'=detail.grupo_prescripcion AND d->>'dosis'=detail.dosis AND d->>'frecuencia'=detail.frecuencia AND d->>'duracion'=detail.duracion AND d->>'via_administracion'=detail.via_administracion AND (d->>'cantidad')::numeric=detail.cantidad AND d=to_jsonb(detail)) THEN
    RAISE EXCEPTION 'La entrega requiere evidencia clínica válida y datos profesionales' USING ERRCODE='23514';END IF;
  END IF;
 END IF;
 RETURN private.inv_move(actor,detail.id_producto,'salida',-detail.cantidad,detail.id_detalle,'Entrega física de receta',ord.id_orden::text,ord.id_consulta,detail.id_detalle);
END $$;
-- Preserve the validated delegates and put all new commercial mutations behind
-- effective permissions, administrative role, active clinic and tenant guards.
ALTER FUNCTION private.inv_api(text,jsonb) RENAME TO inv_api_before_commerce;
REVOKE ALL ON FUNCTION private.inv_api_before_commerce(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.inv_api(p_operacion text,p_datos jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;result jsonb;enabled boolean;product public.producto;BEGIN
 IF p_operacion='producto_guardar' THEN
  actor:=private.lock_actor(CASE WHEN p_datos?'id' THEN 'inventario.editar' ELSE 'inventario.crear' END);
  IF p_datos?'venta_habilitada' AND jsonb_typeof(p_datos->'venta_habilitada') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'Condición de venta inválida' USING ERRCODE='22023';END IF;
  result:=private.inv_api_before_commerce(p_operacion,p_datos-'venta_habilitada');
  SELECT * INTO product FROM public.producto WHERE id_producto=(result->>'id_producto')::uuid AND id_veterinaria=actor.id_veterinaria FOR UPDATE;
  enabled:=CASE WHEN p_datos?'venta_habilitada' THEN (p_datos->>'venta_habilitada')::boolean WHEN p_datos?'id' THEN product.venta_habilitada ELSE product.tipo_producto='venta_libre' OR (product.tipo_producto='medicamento' AND product.grupo_prescripcion IN ('II','III')) END;
  UPDATE public.producto SET venta_habilitada=enabled WHERE id_producto=product.id_producto;
  RETURN result||jsonb_build_object('venta_habilitada',enabled);
 ELSIF p_operacion='movimientos' THEN
  actor:=private.lock_actor('inventario.movimientos');PERFORM private.op_body(p_datos,ARRAY['id_producto']);
  RETURN coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY fecha DESC,id_movimiento) FROM (SELECT m.*,p.nombre,u.nombre AS usuario_nombre FROM public.movimiento_inventario m JOIN public.producto p USING(id_producto,id_veterinaria) JOIN public.perfilusuario u ON u.id=m.id_usuario AND u.id_veterinaria=m.id_veterinaria WHERE m.id_veterinaria=actor.id_veterinaria AND (NOT p_datos?'id_producto' OR m.id_producto=(p_datos->>'id_producto')::uuid) ORDER BY m.fecha DESC,m.id_movimiento LIMIT 500) x),'[]');
 ELSIF p_operacion='venta_catalogo' THEN
  actor:=private.lock_actor('venta_libre.ver');PERFORM private.op_body(p_datos,ARRAY[]::text[]);
  RETURN coalesce((SELECT jsonb_agg(to_jsonb(p)-'precio_compra'-'precio' ORDER BY p.nombre) FROM public.producto p WHERE id_veterinaria=actor.id_veterinaria AND activo AND venta_habilitada AND (tipo_producto<>'medicamento' OR (grupo_prescripcion='III' AND NOT requiere_receta))),'[]');
 ELSIF p_operacion IN ('venta_preparar','venta_entregar') THEN
  actor:=private.sale_actor('inventario.vender');
  IF p_operacion='venta_entregar' THEN RAISE EXCEPTION 'Confirma entrega y pago desde Ventas' USING ERRCODE='23514';END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_datos->'detalles') d JOIN public.producto p ON p.id_producto=(d->>'id_producto')::uuid WHERE p.id_veterinaria<>actor.id_veterinaria OR NOT p.venta_habilitada) THEN RAISE EXCEPTION 'Producto no disponible para venta' USING ERRCODE='23514';END IF;
 END IF;
 RETURN private.inv_api_before_commerce(p_operacion,p_datos);
END $$;

ALTER FUNCTION private.delivery_rows(uuid,uuid) RENAME TO delivery_rows_before_commerce;
CREATE FUNCTION private.delivery_rows(p_order uuid,p_tenant uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT coalesce(jsonb_agg(CASE WHEN v.id_venta IS NOT NULL THEN x||jsonb_build_object('entregada',true,'estado_entrega','entregada','subtotal',0,'cobrado_en_venta',v.id_venta) ELSE x END),'[]')
 FROM jsonb_array_elements(private.delivery_rows_before_commerce(p_order,p_tenant)) x
 LEFT JOIN public.venta_preparada_detalle d ON d.id_receta_detalle=(x->>'id_detalle')::uuid AND d.id_orden_receta=p_order AND d.id_veterinaria=p_tenant
 LEFT JOIN public.venta_preparada v ON v.id_venta=d.id_venta AND v.id_veterinaria=p_tenant AND v.estado='entregada' AND EXISTS(SELECT 1 FROM public.pago p WHERE p.id_venta=v.id_venta AND p.id_veterinaria=p_tenant);
$$;

CREATE FUNCTION private.sale_fulfill(p_sale uuid,p_actor public.perfilusuario) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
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

ALTER FUNCTION private.fin_order(uuid,uuid) RENAME TO fin_order_before_commerce;
CREATE FUNCTION private.fin_order(p_id uuid,p_tenant uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE data jsonb;items jsonb;extra numeric;BEGIN
 data:=private.fin_order_before_commerce(p_id,p_tenant);
 IF data->'pago'<>'null'::jsonb OR data->>'estado_cobro'='anulada' THEN RETURN data;END IF;
 SELECT private.sale_rows(id_venta,p_tenant) INTO items FROM public.venta_preparada WHERE id_orden=p_id AND id_veterinaria=p_tenant;
 items:=coalesce(items,'[]');SELECT coalesce(sum((x->>'subtotal')::numeric),0) INTO extra FROM jsonb_array_elements(items) x;
 RETURN data||jsonb_build_object('productos_adicionales',items,'total',(data->>'total')::numeric+extra);
END $$;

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
 cash:=private.sale_cash(total,(p_datos->>'id_metodopago')::uuid,p_datos,actor.id_veterinaria);
 result:=private.fin_api_before_clinical_flow('pago_registrar',p_datos-'moneda_recibida'-'monto_recibido');
 UPDATE public.pago SET detalle=detalle||jsonb_build_object('receipt_version',1,'caja',cash,'metodo_pago',method,'registrado_por',actor.id,'registrado_por_nombre',actor.nombre,'registrado_en',now(),'clinica',(SELECT jsonb_build_object('nombre',nombre,'direccion',direccion,'telefono',telefono) FROM public.veterinaria WHERE id_veterinaria=actor.id_veterinaria)) WHERE id_pago=(result->>'id_pago')::uuid AND id_veterinaria=actor.id_veterinaria;
 RETURN result||jsonb_build_object('caja',cash);
END $$;

ALTER FUNCTION private.fin_api(text,jsonb) RENAME TO fin_api_before_commerce;
CREATE FUNCTION private.fin_api(p_operacion text,p_datos jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;o public.orden_recepcion;s public.venta_preparada;result jsonb;BEGIN
 IF p_operacion='pago_registrar' THEN
  actor:=private.sale_actor('pagos.crear');
  SELECT * INTO o FROM public.orden_recepcion WHERE id_orden=(p_datos->>'id_orden')::uuid AND id_veterinaria=actor.id_veterinaria FOR UPDATE;
  IF o.id_orden IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.pago WHERE id_orden=o.id_orden AND id_veterinaria=actor.id_veterinaria) THEN
   SELECT * INTO s FROM public.venta_preparada WHERE id_orden=o.id_orden AND id_veterinaria=actor.id_veterinaria FOR UPDATE;
   IF FOUND AND EXISTS(SELECT 1 FROM public.venta_preparada_detalle WHERE id_venta=s.id_venta AND id_veterinaria=actor.id_veterinaria) THEN
    IF NOT private.has_permission('inventario.vender') OR NOT private.has_permission('orden_recepcion.ver') OR NOT private.has_permission('orden_recepcion.procesar') OR NOT private.has_permission('pagos.ver') THEN RAISE EXCEPTION 'Permisos de venta y cobro requeridos' USING ERRCODE='42501';END IF;
    PERFORM private.sale_fulfill(s.id_venta,actor);
   END IF;
  END IF;
 ELSIF p_operacion='pagos' THEN
  actor:=private.lock_actor('pagos.ver');PERFORM private.op_body(p_datos,ARRAY[]::text[]);
  result:=private.fin_api_before_commerce(p_operacion,p_datos);
  RETURN result||jsonb_build_object('pagos',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY fecha_pago DESC) FROM (SELECT p.id_pago,p.id_orden,p.id_venta,p.monto,p.fecha_pago AT TIME ZONE 'America/Tijuana' AS fecha_pago,m.tipo AS metodo,p.detalle->'paciente' AS paciente,p.detalle->'propietario' AS propietario,p.detalle->>'cliente_nombre' AS cliente_nombre FROM public.pago p LEFT JOIN public.metododepago m USING(id_metodopago) WHERE p.id_veterinaria=actor.id_veterinaria ORDER BY fecha_pago DESC LIMIT 500) x),'[]'));
 END IF;
 RETURN private.fin_api_before_commerce(p_operacion,p_datos);
END $$;

CREATE FUNCTION private.commerce_api(p_op text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;o public.orden_recepcion;s public.venta_preparada;product_row public.producto;pay public.pago;line jsonb;items jsonb;total numeric;cash jsonb;key uuid;rid uuid;method text;request jsonb:=p_data;BEGIN
 IF p_op='catalogo' THEN
  actor:=private.lock_actor('inventario.ver');PERFORM private.op_body(p_data,ARRAY[]::text[]);
  RETURN coalesce((SELECT jsonb_agg((to_jsonb(p)-'precio_compra'-'precio')||jsonb_build_object('receta_requerida',p.tipo_producto='medicamento' AND (p.requiere_receta OR p.grupo_prescripcion='II')) ORDER BY p.nombre) FROM public.producto p WHERE p.id_veterinaria=actor.id_veterinaria AND p.activo AND p.venta_habilitada AND (p.tipo_producto<>'medicamento' OR p.grupo_prescripcion IN ('II','III'))),'[]');
 ELSIF p_op='configuracion' THEN
  actor:=private.sale_actor('inventario.vender');IF NOT private.has_permission('pagos.ver') THEN RAISE EXCEPTION 'Permiso de pagos requerido' USING ERRCODE='42501';END IF;PERFORM private.op_body(p_data,ARRAY[]::text[]);
  RETURN jsonb_build_object('tipo_cambio_caja',(SELECT tipo_cambio_caja FROM public.veterinaria WHERE id_veterinaria=actor.id_veterinaria),'metodos',(SELECT jsonb_agg(jsonb_build_object('id_metodopago',id_metodopago,'tipo',tipo) ORDER BY tipo) FROM public.metododepago));
 ELSIF p_op='recetas' THEN
  actor:=private.sale_actor('inventario.vender');IF NOT private.has_permission('orden_recepcion.ver') OR NOT private.has_permission('inventario.entregar') THEN RAISE EXCEPTION 'Permiso de orden y entrega requerido' USING ERRCODE='42501';END IF;PERFORM private.op_body(p_data,ARRAY[]::text[]);
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id_orden',o.id_orden,'id_detalle',d->>'id_detalle','id_producto',d->>'id_producto','nombre',d->>'nombre','cantidad',d->'cantidad','paciente',o.contenido->'paciente'->>'nombre','propietario',o.contenido->'propietario'->>'nombre') ORDER BY o.creado_en DESC) FROM public.orden_recepcion o CROSS JOIN LATERAL jsonb_array_elements(private.delivery_rows(o.id_orden,actor.id_veterinaria)) d WHERE o.id_veterinaria=actor.id_veterinaria AND o.estado<>'anulada' AND d->>'estado_entrega'='pendiente' AND d->>'id_producto' IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.pago WHERE id_orden=o.id_orden AND id_veterinaria=actor.id_veterinaria)),'[]');
 ELSIF p_op IN ('orden_productos','orden_producto') THEN
  actor:=private.sale_actor('orden_recepcion.ver');
  PERFORM private.op_body(p_data,CASE WHEN p_op='orden_producto' THEN ARRAY['id_orden','id_producto','cantidad'] ELSE ARRAY['id_orden'] END);
  SELECT * INTO o FROM public.orden_recepcion WHERE id_orden=(p_data->>'id_orden')::uuid AND id_veterinaria=actor.id_veterinaria FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Orden no encontrada' USING ERRCODE='P0002';END IF;
  SELECT * INTO s FROM public.venta_preparada WHERE id_orden=o.id_orden AND id_veterinaria=actor.id_veterinaria FOR UPDATE;
  IF p_op='orden_productos' THEN RETURN coalesce(private.sale_rows(s.id_venta,actor.id_veterinaria),'[]');END IF;
  IF NOT private.has_permission('inventario.vender') OR NOT private.has_permission('orden_recepcion.procesar') OR NOT private.has_permission('pagos.ver') THEN RAISE EXCEPTION 'Permisos de venta y orden requeridos' USING ERRCODE='42501';END IF;
  IF o.estado='anulada' OR EXISTS(SELECT 1 FROM public.pago WHERE id_orden=o.id_orden AND id_veterinaria=actor.id_veterinaria) THEN RAISE EXCEPTION 'El cobro ya está consolidado o la orden fue anulada' USING ERRCODE='23514';END IF;
  IF (p_data->>'cantidad')::numeric IS NULL OR (p_data->>'cantidad')::numeric<0 OR (p_data->>'cantidad')::numeric>999999999 OR (p_data->>'cantidad')::numeric<>round((p_data->>'cantidad')::numeric,3) THEN RAISE EXCEPTION 'Cantidad inválida' USING ERRCODE='22023';END IF;
  IF s.id_venta IS NULL THEN INSERT INTO public.venta_preparada(id_veterinaria,id_orden,creado_por) VALUES(actor.id_veterinaria,o.id_orden,actor.id) RETURNING * INTO s;END IF;
  IF (p_data->>'cantidad')::numeric=0 THEN DELETE FROM public.venta_preparada_detalle WHERE id_venta=s.id_venta AND id_producto=(p_data->>'id_producto')::uuid AND id_veterinaria=actor.id_veterinaria;
  ELSE
   product_row:=private.sale_product((p_data->>'id_producto')::uuid,actor.id_veterinaria,false);
   IF product_row.stock_actual<(p_data->>'cantidad')::numeric THEN RAISE EXCEPTION 'Existencias insuficientes' USING ERRCODE='23514';END IF;
   INSERT INTO public.venta_preparada_detalle(id_venta,id_veterinaria,id_producto,nombre,cantidad,precio_unitario) VALUES(s.id_venta,actor.id_veterinaria,product_row.id_producto,product_row.nombre,(p_data->>'cantidad')::numeric,product_row.precio_venta)
   ON CONFLICT(id_venta,id_producto) DO UPDATE SET cantidad=EXCLUDED.cantidad,precio_unitario=EXCLUDED.precio_unitario,nombre=EXCLUDED.nombre;
  END IF;
  UPDATE public.venta_preparada SET auditoria=auditoria||jsonb_build_array(jsonb_build_object('usuario',actor.id,'fecha',now(),'operacion','producto_adicional','solicitud',p_data)) WHERE id_venta=s.id_venta;
  RETURN private.sale_rows(s.id_venta,actor.id_veterinaria);
 ELSIF p_op IN ('ventas','venta') THEN
  actor:=private.sale_actor('inventario.vender');PERFORM private.op_body(p_data,CASE WHEN p_op='venta' THEN ARRAY['id_venta'] ELSE ARRAY[]::text[] END);
  IF p_op='venta' THEN
   SELECT * INTO s FROM public.venta_preparada WHERE id_venta=(p_data->>'id_venta')::uuid AND id_veterinaria=actor.id_veterinaria;
   IF NOT FOUND THEN RAISE EXCEPTION 'Venta no encontrada' USING ERRCODE='P0002';END IF;
   RETURN to_jsonb(s)||jsonb_build_object('detalles',private.sale_rows(s.id_venta,actor.id_veterinaria),'id_pago',(SELECT id_pago FROM public.pago WHERE id_venta=s.id_venta AND id_veterinaria=actor.id_veterinaria));
  END IF;
  RETURN coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY creado_en DESC) FROM (SELECT s.*,p.id_pago,p.monto FROM public.venta_preparada s LEFT JOIN public.pago p ON p.id_venta=s.id_venta AND p.id_veterinaria=s.id_veterinaria WHERE s.id_veterinaria=actor.id_veterinaria AND s.id_orden IS NULL ORDER BY s.creado_en DESC LIMIT 500) x),'[]');
 ELSIF p_op<>'confirmar' THEN RAISE EXCEPTION 'Operación de venta inválida' USING ERRCODE='22023';END IF;
 actor:=private.sale_actor('inventario.vender');
 IF NOT private.has_permission('inventario.ver') OR NOT private.has_permission('pagos.ver') OR NOT private.has_permission('pagos.crear') THEN RAISE EXCEPTION 'Permisos de inventario y pago requeridos' USING ERRCODE='42501';END IF;
 PERFORM private.op_body(p_data,ARRAY['id_venta','idempotencia','detalles','cliente_nombre','id_metodopago','fecha_pago','moneda_recibida','monto_recibido']);
 key:=(p_data->>'idempotencia')::uuid;IF key IS NULL THEN RAISE EXCEPTION 'Clave de operación requerida' USING ERRCODE='22023';END IF;
 -- A tenant-scoped advisory lock makes retries atomic across distinct actors,
 -- including a request racing the first creation before its unique key exists.
 PERFORM pg_advisory_xact_lock(hashtextextended(actor.id_veterinaria::text||':'||key::text,0));
 SELECT * INTO s FROM public.venta_preparada WHERE id_veterinaria=actor.id_veterinaria AND idempotencia=key FOR UPDATE;
 IF FOUND THEN
  IF s.solicitud IS DISTINCT FROM request THEN RAISE EXCEPTION 'Clave reutilizada con otros datos' USING ERRCODE='23514';END IF;
  SELECT * INTO pay FROM public.pago WHERE id_venta=s.id_venta AND id_veterinaria=actor.id_veterinaria;
  IF FOUND THEN RETURN jsonb_build_object('id_venta',s.id_venta,'id_pago',pay.id_pago,'monto',pay.monto,'caja',pay.detalle->'caja','ya_registrado',true);END IF;
 END IF;
 IF p_data?'id_venta' THEN
  SELECT * INTO s FROM public.venta_preparada WHERE id_venta=(p_data->>'id_venta')::uuid AND id_veterinaria=actor.id_veterinaria AND id_orden IS NULL FOR UPDATE;
  IF NOT FOUND OR s.estado<>'pendiente' OR s.idempotencia IS NOT NULL THEN RAISE EXCEPTION 'Venta preparada no disponible' USING ERRCODE='23514';END IF;
  IF p_data?'detalles' THEN RAISE EXCEPTION 'La venta preparada conserva sus líneas' USING ERRCODE='22023';END IF;
  UPDATE public.venta_preparada SET idempotencia=key,solicitud=request WHERE id_venta=s.id_venta RETURNING * INTO s;
 ELSE
  IF jsonb_typeof(p_data->'detalles') IS DISTINCT FROM 'array' OR jsonb_array_length(p_data->'detalles') NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Agrega de uno a cien productos' USING ERRCODE='22023';END IF;
  IF length(p_data->>'cliente_nombre')>200 THEN RAISE EXCEPTION 'Nombre de cliente demasiado largo' USING ERRCODE='22023';END IF;
  INSERT INTO public.venta_preparada(id_veterinaria,creado_por,idempotencia,solicitud,cliente_nombre) VALUES(actor.id_veterinaria,actor.id,key,request,nullif(btrim(p_data->>'cliente_nombre'),'')) RETURNING * INTO s;
  -- Lock prescription orders first. sale_fulfill follows the same lock order.
  PERFORM 1 FROM public.orden_recepcion WHERE id_veterinaria=actor.id_veterinaria AND id_orden IN (SELECT (x->>'id_orden_receta')::uuid FROM jsonb_array_elements(p_data->'detalles') x WHERE x->>'id_orden_receta' IS NOT NULL) ORDER BY id_orden FOR UPDATE;
  PERFORM 1 FROM public.producto WHERE id_veterinaria=actor.id_veterinaria AND id_producto IN (SELECT (x->>'id_producto')::uuid FROM jsonb_array_elements(p_data->'detalles') x) ORDER BY id_producto FOR UPDATE;
  FOR line IN SELECT x FROM jsonb_array_elements(p_data->'detalles') x LOOP
   PERFORM private.op_body(line,ARRAY['id_producto','cantidad','id_orden_receta','id_receta_detalle']);
   IF (line->>'cantidad')::numeric IS NULL OR (line->>'cantidad')::numeric<=0 OR (line->>'cantidad')::numeric>999999999 OR (line->>'cantidad')::numeric<>round((line->>'cantidad')::numeric,3) THEN RAISE EXCEPTION 'Cantidad inválida' USING ERRCODE='22023';END IF;
   product_row:=private.sale_product((line->>'id_producto')::uuid,actor.id_veterinaria,nullif(line->>'id_receta_detalle','') IS NOT NULL);
   INSERT INTO public.venta_preparada_detalle(id_venta,id_veterinaria,id_producto,nombre,cantidad,precio_unitario,id_orden_receta,id_receta_detalle) VALUES(s.id_venta,actor.id_veterinaria,product_row.id_producto,product_row.nombre,(line->>'cantidad')::numeric,product_row.precio_venta,(line->>'id_orden_receta')::uuid,(line->>'id_receta_detalle')::uuid);
  END LOOP;
 END IF;
 items:=private.sale_rows(s.id_venta,actor.id_veterinaria);SELECT coalesce(sum((x->>'subtotal')::numeric),0) INTO total FROM jsonb_array_elements(items) x;
 cash:=private.sale_cash(total,(p_data->>'id_metodopago')::uuid,p_data,actor.id_veterinaria);
 PERFORM private.sale_fulfill(s.id_venta,actor);items:=private.sale_rows(s.id_venta,actor.id_veterinaria);
 SELECT tipo INTO method FROM public.metododepago WHERE id_metodopago=(p_data->>'id_metodopago')::uuid;
 INSERT INTO public.pago(id_veterinaria,id_venta,monto,id_metodopago,fecha_pago,registrado_por,detalle) VALUES(actor.id_veterinaria,s.id_venta,total,(p_data->>'id_metodopago')::uuid,coalesce((p_data->>'fecha_pago')::timestamptz,now()),actor.id,
 jsonb_build_object('tipo','venta','receipt_version',2,'id_venta',s.id_venta,'cliente_nombre',s.cliente_nombre,'productos_adicionales',items,'metodo_pago',method,'caja',cash,'registrado_por',actor.id,'registrado_por_nombre',actor.nombre,'registrado_en',now(),'clinica',(SELECT jsonb_build_object('nombre',nombre,'direccion',direccion,'telefono',telefono) FROM public.veterinaria WHERE id_veterinaria=actor.id_veterinaria))) RETURNING * INTO pay;
 RETURN jsonb_build_object('id_venta',s.id_venta,'id_pago',pay.id_pago,'monto',total,'caja',cash,'ya_registrado',false);
END $$;

CREATE FUNCTION public.vettrack_comercio(p_operacion text,p_datos jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $$ SELECT private.commerce_api(p_operacion,p_datos); $$;
REVOKE ALL ON FUNCTION private.sale_actor(text),private.sale_cash(numeric,uuid,jsonb,uuid),private.sale_rows(uuid,uuid),private.sale_product(uuid,uuid,boolean),private.sale_fulfill(uuid,public.perfilusuario),private.fin_order_before_commerce(uuid,uuid),private.fin_api_before_commerce(text,jsonb),private.delivery_rows_before_commerce(uuid,uuid),private.delivery_rows(uuid,uuid),private.fin_order(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION private.inv_api(text,jsonb),private.fin_api(text,jsonb),private.commerce_api(text,jsonb),public.vettrack_comercio(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.inv_api(text,jsonb),private.fin_api(text,jsonb),private.commerce_api(text,jsonb),public.vettrack_comercio(text,jsonb) TO authenticated;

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
 WHEN 'pagos' THEN 'pagos.ver' WHEN 'inventario' THEN 'inventario.ver'
 WHEN 'uso_inventario' THEN 'inventario.movimientos' WHEN 'productos_vendidos' THEN 'inventario.movimientos' WHEN 'movimientos' THEN 'inventario.movimientos' WHEN 'caducidades' THEN 'inventario.ver'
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
 SELECT p.id_pago AS _id,p.fecha_pago AS fecha,p.monto,m.tipo AS metodo,CASE WHEN p.id_venta IS NOT NULL THEN coalesce(p.detalle->>'cliente_nombre','Cliente de mostrador') ELSE p.detalle->'propietario'->>'nombre' END AS propietario,CASE WHEN p.id_venta IS NOT NULL THEN 'Venta de mostrador' ELSE p.detalle->'paciente'->>'nombre' END AS paciente,
 coalesce(p.detalle->'servicios','[]') AS servicios_detalle FROM public.pago p LEFT JOIN public.metododepago m ON m.id_metodopago=p.id_metodopago WHERE p.id_veterinaria=$1 $q$;
 WHEN 'inventario' THEN query_sql := $q$
 SELECT p.id_producto AS _id,p.nombre,p.tipo_producto AS tipo,p.sku,p.stock_actual,p.stock_minimo,p.precio_venta,p.activo,
 CASE WHEN private.has_permission('compras.ver') THEN p.precio_compra END AS precio_compra FROM public.producto p WHERE p.id_veterinaria=$1 $q$;
 WHEN 'uso_inventario' THEN query_sql := $q$
 SELECT v.id_movimiento AS _id,v.fecha,coalesce(v.nombre_producto_aplicado,p.nombre) AS producto,v.tipo,v.cantidad,v.motivo,v.id_receta_detalle,v.precio_unitario_aplicado,v.referencia FROM public.movimiento_inventario v JOIN public.producto p ON p.id_producto=v.id_producto AND p.id_veterinaria=$1 WHERE v.id_veterinaria=$1 AND v.tipo IN ('uso_clinico','salida','venta') $q$;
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

COMMIT;
