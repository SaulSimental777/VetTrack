-- PREPARED, NOT EXECUTED. Requires the Phase 9 migration reviewed and applied.
-- Run in a dedicated privileged session with ON_ERROR_STOP. No persistent data.
BEGIN;
DO $$
DECLARE a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); ua uuid:=gen_random_uuid(); ub uuid:=gen_random_uuid(); rec uuid:=gen_random_uuid();
BEGIN
 PERFORM set_config('vettrack.test.report_a',a::text,true);
 PERFORM set_config('vettrack.test.report_b',b::text,true);
 PERFORM set_config('vettrack.test.report_ua',ua::text,true);
 PERFORM set_config('vettrack.test.report_ub',ub::text,true);
 PERFORM set_config('vettrack.test.report_rec',rec::text,true);
 INSERT INTO public.veterinaria(id_veterinaria,nombre) VALUES(a,'Phase9 A'),(b,'Phase9 B');
 INSERT INTO auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data)
 VALUES(ua,'authenticated','authenticated',ua||'@example.invalid','{}','{}'),(ub,'authenticated','authenticated',ub||'@example.invalid','{}','{}'),(rec,'authenticated','authenticated',rec||'@example.invalid','{}','{}');
 INSERT INTO public.perfilusuario(id,nombre,rol,id_veterinaria,activo)
 VALUES(ua,'Phase9 admin A','admin',a,true),(ub,'Phase9 admin B','admin',b,true)
 ON CONFLICT(id) DO UPDATE SET rol=excluded.rol,id_veterinaria=excluded.id_veterinaria,activo=true;
 INSERT INTO public.perfilusuario(id,nombre,rol,id_veterinaria,activo) VALUES(rec,'Phase9 reception A','recepcionista',a,true);
 INSERT INTO public.dueno(nombre,id_veterinaria,fecha_nacimiento,sexo) VALUES('Phase9 owner A',a,'1990-01-01','otro'),('Phase9 owner B',b,'1980-01-01','femenino');
 INSERT INTO public.mascota(nombre,id_dueno)
 SELECT 'Phase9 patient '||CASE WHEN id_veterinaria=a THEN 'A' ELSE 'B' END,id_dueno FROM public.dueno WHERE id_veterinaria IN(a,b);
END;
$$;
SET LOCAL ROLE authenticated;
DO $$
DECLARE actor text; tenant text; result jsonb;
BEGIN
 FOREACH actor IN ARRAY ARRAY[current_setting('vettrack.test.report_ua'),current_setting('vettrack.test.report_ub')] LOOP
  PERFORM set_config('request.jwt.claim.sub',actor,true);
  tenant:=CASE WHEN actor=current_setting('vettrack.test.report_ua') THEN 'A' ELSE 'B' END;
  result:=public.vettrack_report_rows('propietarios','{}',0,false);
  IF jsonb_array_length(result->'filas')<>1 OR result->'filas'->0->>'nombre'<>'Phase9 owner '||tenant THEN RAISE EXCEPTION 'Owner tenant isolation failed'; END IF;
  result:=public.vettrack_report_rows('pacientes','{}',0,true);
  IF jsonb_array_length(result->'filas')<>1 OR result->'filas'->0->>'nombre'<>'Phase9 patient '||tenant THEN RAISE EXCEPTION 'Patient export tenant isolation failed'; END IF;
  result:=public.vettrack_report_rows('pacientes',jsonb_build_object('q','DOES_NOT_EXIST'),0,true);
  IF jsonb_array_length(result->'filas')<>0 THEN RAISE EXCEPTION 'Search filter failed'; END IF;
  BEGIN
   PERFORM public.vettrack_report_rows('pacientes',jsonb_build_object('id_veterinaria',current_setting('vettrack.test.report_b')),0,true);
   RAISE EXCEPTION 'Caller tenant accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 END LOOP;
 RAISE NOTICE 'Phase 9 admin A/B report isolation and export checks passed';
END;
$$;
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',current_setting('vettrack.test.report_rec'),true);
DO $$
BEGIN
 BEGIN
  PERFORM public.vettrack_report_rows('propietarios','{}',0,true);
  RAISE EXCEPTION 'Reception export unexpectedly allowed by default';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF has_function_privilege('anon','public.vettrack_report_rows(text,jsonb,integer,boolean)','EXECUTE') THEN RAISE EXCEPTION 'Anonymous report access'; END IF;
 RAISE NOTICE 'Phase 9 least privilege checks passed';
END;
$$;
RESET ROLE;
ROLLBACK;
