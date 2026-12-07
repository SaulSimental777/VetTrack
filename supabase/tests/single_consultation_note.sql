-- PREPARED, NOT EXECUTED. Run only after reviewing/applying the new migration.
-- All fixtures use a new tenant and random UUIDs in this single transaction.
BEGIN;
DO $$
DECLARE tenant uuid:=gen_random_uuid(); actor uuid:=gen_random_uuid(); owner_id uuid:=gen_random_uuid();
 patient_id uuid:=gen_random_uuid(); service_id uuid:=gen_random_uuid(); appointment_id uuid;
 consultation_id uuid; prescription_id uuid; document_id uuid; payload jsonb; original_payload jsonb;
 internal_order jsonb; result jsonb; scenario integer;
BEGIN
 INSERT INTO public.veterinaria(id_veterinaria,nombre,direccion) VALUES(tenant,'Automated note fixture','Test address');
 INSERT INTO auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data)
 VALUES(actor,'authenticated','authenticated',actor||'@example.invalid','{}','{}');
 INSERT INTO public.perfilusuario(id,nombre,rol,id_veterinaria,activo,cedula_profesional)
 VALUES(actor,'Automated clinician','admin',tenant,true,'00000')
 ON CONFLICT(id) DO UPDATE SET rol='admin',id_veterinaria=tenant,activo=true,cedula_profesional='00000';
 INSERT INTO public.dueno(id_dueno,nombre,direccion,id_veterinaria) VALUES(owner_id,'Test owner','Owner test address',tenant);
 INSERT INTO public.mascota(id_mascota,nombre,especie,fecha_nacimiento,id_dueno)
 VALUES(patient_id,'Test patient','Perro','2020-01-01',owner_id);
 INSERT INTO public.servicio(id_servicio,nombre,costo,id_veterinaria) VALUES(service_id,'Test consultation',42,tenant);
 PERFORM set_config('request.jwt.claim.sub',actor::text,true);
 FOR scenario IN 1..2 LOOP
  appointment_id:=gen_random_uuid();consultation_id:=gen_random_uuid();
  INSERT INTO public.cita(id_cita,id_mascota,id_dueno,id_medico,id_servicio,id_veterinaria,fecha,fecha_inicio,fecha_fin,estado)
  VALUES(appointment_id,patient_id,owner_id,actor,service_id,tenant,
   (now()+scenario*interval '1 day') AT TIME ZONE 'America/Tijuana',now()+scenario*interval '1 day',now()+scenario*interval '1 day'+interval '30 minutes','confirmada');
  INSERT INTO public.cita_servicio(id_cita,id_servicio,id_veterinaria,precio_aplicado,duracion_aplicada)
  VALUES(appointment_id,service_id,tenant,42,30);
  INSERT INTO public.consulta(id_consulta,id_cita,id_mascota,id_dueno,id_medico,id_veterinaria,motivo_consulta,anamnesis,exploracion_fisica,observaciones,indicaciones,contexto)
  VALUES(consultation_id,appointment_id,patient_id,owner_id,actor,tenant,'Test reason','Preserved anamnesis','Preserved examination','Test observations','Test instructions',
   jsonb_build_object('clinica',jsonb_build_object('nombre','Automated note fixture'),'paciente',jsonb_build_object('nombre','Test patient'),
   'propietario',jsonb_build_object('nombre','Test owner'),'medico',jsonb_build_object('nombre','Automated clinician')));
  IF scenario=1 THEN
   prescription_id:=gen_random_uuid();
   INSERT INTO public.receta(id_receta,id_consulta,id_medico,id_veterinaria) VALUES(prescription_id,consultation_id,actor,tenant);
   INSERT INTO public.receta_detalle(id_receta,id_veterinaria,nombre_medicamento,presentacion,concentracion,dosis,frecuencia,duracion,via_administracion,cantidad,grupo_prescripcion,entregar)
   VALUES(prescription_id,tenant,'Test medication A','Tablet','Test strength','Test dose','Test frequency','Test duration','Test route',5,'II',true),
    (prescription_id,tenant,'Test medication B','Liquid','Test strength','Test dose','Test frequency','Test duration','Test route',3,'III',false);
  END IF;
  result:=private.cl_finish(consultation_id);
  IF (SELECT count(*) FROM public.documento_clinico WHERE id_consulta=consultation_id)<>1 THEN RAISE EXCEPTION 'Only one document expected'; END IF;
  SELECT id_documento,contenido INTO document_id,payload FROM public.documento_clinico WHERE id_consulta=consultation_id AND tipo='nota_consulta';
  IF document_id IS NULL OR (payload->>'pdf_version')::integer<>(CASE WHEN to_regprocedure('public.vettrack_comercio(text,jsonb)') IS NOT NULL THEN 6 ELSE 4 END) THEN RAISE EXCEPTION 'Missing current-version note'; END IF;
  IF payload#>>'{contexto,paciente,fecha_nacimiento}'<>'2020-01-01' OR payload#>>'{contexto,propietario,direccion}'<>'Owner test address' THEN RAISE EXCEPTION 'Missing frozen identity fields'; END IF;
  IF payload#>>'{consulta,anamnesis}'<>'Preserved anamnesis' OR payload#>>'{consulta,exploracion_fisica}'<>'Preserved examination' THEN RAISE EXCEPTION 'Clinical data lost'; END IF;
  SELECT contenido INTO internal_order FROM public.orden_recepcion WHERE id_consulta=consultation_id;
  IF internal_order IS NULL OR (internal_order->>'subtotal_servicios')::numeric<>42 THEN RAISE EXCEPTION 'Internal reception order missing'; END IF;
  IF internal_order ?| ARRAY['diagnosticos','anamnesis','exploracion_fisica','estudios','receta','indicaciones'] THEN RAISE EXCEPTION 'Reception must not include clinical detail'; END IF;
  IF jsonb_array_length(internal_order->'productos')<>(CASE WHEN scenario=1 THEN 2 ELSE 0 END) THEN RAISE EXCEPTION 'Wrong medication count in order'; END IF;
  IF scenario=1 THEN
   IF jsonb_array_length(payload#>'{receta,detalles}')<>2 THEN RAISE EXCEPTION 'Prescription data lost'; END IF;
   IF EXISTS(SELECT 1 FROM jsonb_array_elements(internal_order->'productos') m WHERE NOT m?'presentacion' OR NOT m?'cantidad' OR m?'dosis' OR m?'indicaciones') THEN RAISE EXCEPTION 'Wrong reception medication projection'; END IF;
   IF (SELECT count(*) FROM public.receta_detalle WHERE id_receta=prescription_id AND entregar)<>1 THEN RAISE EXCEPTION 'Physical delivery flags changed'; END IF;
  END IF;
  original_payload:=payload;
  PERFORM private.cl_finish(consultation_id);
  IF (SELECT contenido FROM public.documento_clinico WHERE id_documento=document_id)<>original_payload THEN RAISE EXCEPTION 'Snapshot changed on retry'; END IF;
  IF (SELECT count(*) FROM public.documento_clinico WHERE id_consulta=consultation_id)<>1 OR (SELECT count(*) FROM public.orden_recepcion WHERE id_consulta=consultation_id)<>1 THEN RAISE EXCEPTION 'Retry created duplicates'; END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM public.movimiento_inventario WHERE id_veterinaria=tenant) THEN RAISE EXCEPTION 'Document generation moved stock'; END IF;
 RAISE NOTICE 'Single consultation note, reception with/without medications, preserved records and idempotence passed';
END $$;
ROLLBACK;
