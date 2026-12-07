-- Prepared for review only. Future closures only; no historical rows are updated.
BEGIN;

CREATE OR REPLACE FUNCTION private.phase9_document_style() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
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
  JOIN public.mascota m ON m.id_mascota=c.id_mascota AND m.id_dueno=c.id_dueno
  JOIN public.dueno d ON d.id_dueno=m.id_dueno AND d.id_veterinaria=c.id_veterinaria
  WHERE c.id_consulta=NEW.id_consulta AND c.id_veterinaria=NEW.id_veterinaria;
  NEW.contenido:=NEW.contenido||jsonb_build_object('pdf_version',4);
  NEW.contenido:=jsonb_set(NEW.contenido,'{contexto,paciente}',coalesce(NEW.contenido->'contexto'->'paciente','{}')||jsonb_build_object('fecha_nacimiento',birth));
  NEW.contenido:=jsonb_set(NEW.contenido,'{contexto,propietario}',coalesce(NEW.contenido->'contexto'->'propietario','{}')||jsonb_build_object('direccion',owner_address));
 END IF;
 RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION private.cl_finish(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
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
  'consulta',jsonb_build_object('id_consulta',c.id_consulta,'revision',c.revision,'fecha_fin',now()),
  'clinica',clinic,'paciente',jsonb_build_object('nombre',patient->>'nombre','especie',patient->>'especie'),
  'propietario',jsonb_build_object('nombre',c.contexto->'propietario'->>'nombre'),
  'medico',jsonb_build_object('nombre',c.contexto->'medico'->>'nombre'),
  'servicios',data->'servicios',
  'subtotal_servicios',coalesce((SELECT sum((s->>'precio_aplicado')::numeric) FROM jsonb_array_elements(data->'servicios') s),0),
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
END $$;

-- CREATE OR REPLACE preserves the existing function owners and ACLs.
-- No table, RLS, permission, historical snapshot or clinical data migration.
COMMIT;
