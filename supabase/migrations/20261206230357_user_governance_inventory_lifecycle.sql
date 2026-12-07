BEGIN;

-- Existing roles remain unchanged. The protected account is metadata, not a new role.
ALTER TABLE public.veterinaria ADD COLUMN id_admin_principal uuid,
 ADD CONSTRAINT veterinaria_principal_tenant_fk FOREIGN KEY(id_admin_principal,id_veterinaria)
 REFERENCES public.perfilusuario(id,id_veterinaria) DEFERRABLE INITIALLY DEFERRED;
CREATE INDEX veterinaria_principal_tenant_idx ON public.veterinaria(id_admin_principal,id_veterinaria);

CREATE FUNCTION private.user_effective_permissions(p_id uuid) RETURNS SETOF text LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT c.clave FROM public.perfilusuario p CROSS JOIN public.permiso c
 LEFT JOIN public.rol_permiso r ON r.rol=p.rol AND r.clave=c.clave
 LEFT JOIN public.usuario_permiso u ON u.id_usuario=p.id AND u.id_veterinaria=p.id_veterinaria AND u.clave=c.clave
 WHERE p.id=p_id AND p.activo AND p.id_veterinaria IS NOT NULL AND p.rol IN ('admin','medico','recepcionista')
 AND NOT private.is_superadmin(p.id) AND (c.clave<>'usuarios.permisos' OR p.rol='admin')
 AND coalesce(u.permitido,r.clave IS NOT NULL) ORDER BY c.clave;
$$;
CREATE OR REPLACE FUNCTION private.my_permissions() RETURNS SETOF text LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT key FROM private.user_effective_permissions(auth.uid()) key WHERE private.my_veterinaria() IS NOT NULL;
$$;
CREATE FUNCTION private.admin_capable(p_id uuid,p_tenant uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS(SELECT 1 FROM public.perfilusuario p JOIN auth.users u ON u.id=p.id WHERE p.id=p_id AND p.id_veterinaria=p_tenant AND p.rol='admin' AND p.activo AND NOT private.is_superadmin(p.id)
 AND coalesce((to_jsonb(u)->>'banned_until')::timestamptz,'-infinity'::timestamptz)<=now() AND to_jsonb(u)->>'deleted_at' IS NULL)
 AND NOT EXISTS(SELECT 1 FROM unnest(ARRAY['usuarios.ver','usuarios.crear','usuarios.editar','usuarios.desactivar','usuarios.permisos']) key WHERE key NOT IN (SELECT * FROM private.user_effective_permissions(p_id)));
$$;
CREATE FUNCTION private.user_actor(p_permission text) RETURNS public.perfilusuario LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE tenant uuid;BEGIN
 SELECT id_veterinaria INTO tenant FROM public.perfilusuario WHERE id=auth.uid();
 PERFORM 1 FROM public.veterinaria WHERE id_veterinaria=tenant FOR UPDATE;
 RETURN private.lock_actor(p_permission);
END $$;
CREATE FUNCTION private.ensure_admin_governance(p_tenant uuid) RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE previous uuid;candidate uuid;BEGIN
 SELECT id_admin_principal INTO previous FROM public.veterinaria WHERE id_veterinaria=p_tenant FOR UPDATE;
 IF NOT FOUND THEN RETURN;END IF;
 IF previous IS NOT NULL AND private.admin_capable(previous,p_tenant) THEN RETURN;END IF;
 SELECT p.id INTO candidate FROM public.perfilusuario p JOIN auth.users u ON u.id=p.id
 WHERE p.id_veterinaria=p_tenant AND private.admin_capable(p.id,p_tenant)
 ORDER BY coalesce(p.creado_en AT TIME ZONE 'UTC',u.created_at),u.created_at,p.id LIMIT 1;
 IF candidate IS NULL THEN
  IF previous IS NOT NULL OR EXISTS(SELECT 1 FROM public.perfilusuario p WHERE p.id_veterinaria=p_tenant AND p.rol='admin' AND NOT private.is_superadmin(p.id)) THEN
   RAISE EXCEPTION 'La clínica debe conservar al menos un administrador capaz de gestionar usuarios y permisos.' USING ERRCODE='23514';END IF;
  RETURN;
 END IF;
 UPDATE public.veterinaria SET id_admin_principal=candidate WHERE id_veterinaria=p_tenant;
 IF current_setting('role',true)='authenticated' AND auth.uid() IS NOT NULL THEN
  INSERT INTO public.auditoria_plataforma(id_veterinaria,id_usuario,accion,detalle) VALUES(p_tenant,auth.uid(),'administrador_principal',jsonb_build_object('anterior',previous,'actual',candidate,'motivo','Conservar la capacidad administrativa de la clínica'));
 END IF;
END $$;
-- Initialize once from actual active administrators, never user-supplied metadata.
DO $$ DECLARE tenant uuid;BEGIN
 FOR tenant IN SELECT id_veterinaria FROM public.veterinaria ORDER BY id_veterinaria LOOP PERFORM private.ensure_admin_governance(tenant);END LOOP;
END $$;

CREATE OR REPLACE FUNCTION private.authorize_target(p_id uuid,p_permiso text) RETURNS public.perfilusuario LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;target public.perfilusuario;principal uuid;BEGIN
 IF p_permiso IS NULL OR p_permiso NOT IN ('usuarios.ver','usuarios.editar','usuarios.desactivar','usuarios.permisos') THEN RAISE EXCEPTION 'Operación de usuario inválida' USING ERRCODE='22023';END IF;
 actor:=private.user_actor(p_permiso);
 IF p_permiso='usuarios.permisos' AND actor.rol<>'admin' THEN RAISE EXCEPTION 'Solo administradores personalizan permisos' USING ERRCODE='42501';END IF;
 SELECT * INTO target FROM public.perfilusuario WHERE id=p_id AND id_veterinaria=actor.id_veterinaria AND NOT private.is_superadmin(id) FOR UPDATE;
 IF target.id IS NULL THEN RAISE EXCEPTION 'Usuario no encontrado' USING ERRCODE='P0002';END IF;
 IF p_permiso<>'usuarios.ver' THEN
  SELECT id_admin_principal INTO principal FROM public.veterinaria WHERE id_veterinaria=actor.id_veterinaria;
  IF target.id=principal AND actor.id<>principal THEN RAISE EXCEPTION 'Solo el administrador principal puede administrar esta cuenta.' USING ERRCODE='42501';END IF;
  IF target.rol='admin' AND actor.rol<>'admin' THEN RAISE EXCEPTION 'Solo administradores administran administradores' USING ERRCODE='42501';END IF;
 END IF;
 RETURN target;
END $$;
CREATE OR REPLACE FUNCTION private.set_overrides(p_target public.perfilusuario,p_overrides jsonb,p_restaurar boolean) RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE requested record;BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.perfilusuario WHERE id=auth.uid() AND rol='admin' AND activo) OR NOT private.has_permission('usuarios.permisos') THEN RAISE EXCEPTION 'Solo administradores personalizan permisos' USING ERRCODE='42501';END IF;
 IF p_overrides IS NULL OR jsonb_typeof(p_overrides)<>'object' OR p_restaurar IS NULL THEN RAISE EXCEPTION 'Overrides debe ser un objeto' USING ERRCODE='22023';END IF;
 FOR requested IN SELECT key,value FROM jsonb_each(p_overrides) LOOP
  IF NOT EXISTS(SELECT 1 FROM public.permiso WHERE clave=requested.key) OR jsonb_typeof(requested.value) NOT IN ('boolean','null') OR (p_target.rol<>'admin' AND requested.key='usuarios.permisos' AND requested.value='true'::jsonb) THEN RAISE EXCEPTION 'Permiso u override inválido' USING ERRCODE='22023';END IF;
 END LOOP;
 IF p_restaurar THEN DELETE FROM public.usuario_permiso WHERE id_usuario=p_target.id;END IF;
 FOR requested IN SELECT key,value FROM jsonb_each(p_overrides) LOOP
  IF requested.value='null'::jsonb THEN DELETE FROM public.usuario_permiso WHERE id_usuario=p_target.id AND clave=requested.key;
  ELSE INSERT INTO public.usuario_permiso(id_usuario,id_veterinaria,clave,permitido) VALUES(p_target.id,p_target.id_veterinaria,requested.key,requested.value='true'::jsonb) ON CONFLICT(id_usuario,clave) DO UPDATE SET permitido=EXCLUDED.permitido;END IF;
 END LOOP;
 PERFORM private.ensure_admin_governance(p_target.id_veterinaria);
END $$;
CREATE FUNCTION private.permissions_payload(p_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT jsonb_build_object('rol',p.rol,'permisos_rol',coalesce((SELECT jsonb_agg(clave ORDER BY clave) FROM public.rol_permiso WHERE rol=p.rol),'[]'),
 'overrides',coalesce((SELECT jsonb_object_agg(clave,permitido) FROM public.usuario_permiso WHERE id_usuario=p.id AND id_veterinaria=p.id_veterinaria),'{}'),
 'permisos_efectivos',coalesce((SELECT jsonb_agg(key ORDER BY key) FROM private.user_effective_permissions(p.id) key),'[]')) FROM public.perfilusuario p WHERE p.id=p_id;
$$;
CREATE OR REPLACE FUNCTION private.user_permissions(p_id uuid) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE target public.perfilusuario;BEGIN target:=private.authorize_target(p_id,'usuarios.permisos');RETURN private.permissions_payload(target.id);END $$;
CREATE OR REPLACE FUNCTION private.update_user_permissions(p_id uuid,p_overrides jsonb,p_restaurar boolean) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE target public.perfilusuario;BEGIN
 target:=private.authorize_target(p_id,'usuarios.permisos');PERFORM private.set_overrides(target,p_overrides,p_restaurar);
 -- A valid self-change may remove the caller's management grant. Do not authorize
 -- the completed mutation a second time; return its frozen, already scoped DTO.
 RETURN private.permissions_payload(target.id);
END $$;
CREATE FUNCTION private.user_governance_context() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE tenant uuid:=private.my_veterinaria();BEGIN
 IF tenant IS NULL OR NOT private.has_permission('usuarios.ver') OR NOT EXISTS(SELECT 1 FROM public.perfilusuario WHERE id=auth.uid() AND rol='admin') THEN RAISE EXCEPTION 'Administrador de clínica requerido' USING ERRCODE='42501';END IF;
 RETURN jsonb_build_object('administrador_principal_id',(SELECT id_admin_principal FROM public.veterinaria WHERE id_veterinaria=tenant),'administradores_funcionales',(SELECT count(*) FROM public.perfilusuario p WHERE p.id_veterinaria=tenant AND private.admin_capable(p.id,tenant)));
END $$;
CREATE FUNCTION public.vettrack_gobierno_usuarios() RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $$ SELECT private.user_governance_context(); $$;

CREATE FUNCTION private.guard_profile_governance() RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE tenant uuid;principal uuid;BEGIN
 IF TG_OP='UPDATE' AND NEW.rol IS NOT DISTINCT FROM OLD.rol AND NEW.activo IS NOT DISTINCT FROM OLD.activo AND NEW.id_veterinaria IS NOT DISTINCT FROM OLD.id_veterinaria THEN RETURN NEW;END IF;
 tenant:=OLD.id_veterinaria;SELECT id_admin_principal INTO principal FROM public.veterinaria WHERE id_veterinaria=tenant FOR UPDATE;
 IF current_setting('role',true)='authenticated' AND NOT private.is_superadmin(auth.uid()) AND OLD.id=principal AND auth.uid() IS DISTINCT FROM principal THEN RAISE EXCEPTION 'Solo el administrador principal puede administrar esta cuenta.' USING ERRCODE='42501';END IF;
 IF TG_OP='DELETE' THEN RETURN OLD;END IF;RETURN NEW;
END $$;
CREATE FUNCTION private.refresh_profile_governance() RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF TG_OP='UPDATE' AND NEW.rol IS NOT DISTINCT FROM OLD.rol AND NEW.activo IS NOT DISTINCT FROM OLD.activo AND NEW.id_veterinaria IS NOT DISTINCT FROM OLD.id_veterinaria THEN RETURN NEW;END IF;
 IF TG_OP='DELETE' THEN PERFORM private.ensure_admin_governance(OLD.id_veterinaria);RETURN OLD;END IF;
 PERFORM private.ensure_admin_governance(NEW.id_veterinaria);RETURN NEW;
END $$;
CREATE TRIGGER profile_governance_guard BEFORE UPDATE OR DELETE ON public.perfilusuario FOR EACH ROW EXECUTE FUNCTION private.guard_profile_governance();
CREATE TRIGGER profile_governance_refresh AFTER INSERT OR UPDATE OR DELETE ON public.perfilusuario FOR EACH ROW EXECUTE FUNCTION private.refresh_profile_governance();

-- Product lifecycle uses the existing immutable audit, not a second ledger.
CREATE UNIQUE INDEX auditoria_producto_operacion_uidx ON public.auditoria_plataforma(id_veterinaria,(detalle->>'idempotencia')) WHERE accion IN ('producto_retirar','producto_reactivar','producto_eliminar');
CREATE FUNCTION private.product_has_history(p_id uuid) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE ref record;found boolean;BEGIN
 IF EXISTS(SELECT 1 FROM public.producto WHERE id_producto=p_id AND stock_actual<>0) THEN RETURN true;END IF;
 FOR ref IN SELECT n.nspname AS schema_name,t.relname AS table_name,a.attname AS column_name FROM pg_constraint c
 JOIN pg_class t ON t.oid=c.conrelid JOIN pg_namespace n ON n.oid=t.relnamespace
 CROSS JOIN LATERAL unnest(c.conkey,c.confkey) keys(local_key,foreign_key)
 JOIN pg_attribute a ON a.attrelid=c.conrelid AND a.attnum=keys.local_key
 JOIN pg_attribute target ON target.attrelid=c.confrelid AND target.attnum=keys.foreign_key
 WHERE c.contype='f' AND c.confrelid='public.producto'::regclass AND target.attname='id_producto' LOOP
  EXECUTE format('SELECT EXISTS(SELECT 1 FROM %I.%I WHERE %I=$1)',ref.schema_name,ref.table_name,ref.column_name) INTO found USING p_id;
  IF found THEN RETURN true;END IF;
 END LOOP;
 RETURN EXISTS(SELECT 1 FROM public.documento_clinico WHERE jsonb_path_exists(contenido,'$.** ? (@ == $product)',jsonb_build_object('product',p_id::text)))
 OR EXISTS(SELECT 1 FROM public.orden_recepcion WHERE jsonb_path_exists(contenido,'$.** ? (@ == $product)',jsonb_build_object('product',p_id::text)))
 OR EXISTS(SELECT 1 FROM public.pago WHERE jsonb_path_exists(detalle,'$.** ? (@ == $product)',jsonb_build_object('product',p_id::text)));
END $$;
CREATE FUNCTION private.product_lifecycle(p_op text,p_data jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;p public.producto;previous public.auditoria_plataforma;key uuid;reason text;result jsonb;tenant uuid;BEGIN
 SELECT id_veterinaria INTO tenant FROM public.perfilusuario WHERE id=auth.uid();PERFORM 1 FROM public.veterinaria WHERE id_veterinaria=tenant FOR UPDATE;
 actor:=private.lock_actor(CASE WHEN p_op='producto_eliminar' THEN 'inventario.administrar' ELSE 'inventario.editar' END);
 PERFORM private.op_body(p_data,ARRAY['id','motivo','idempotencia']);key:=(p_data->>'idempotencia')::uuid;reason:=btrim(p_data->>'motivo');
 IF p_op NOT IN ('producto_retirar','producto_reactivar','producto_eliminar') OR key IS NULL OR p_data->>'id' IS NULL OR reason IS NULL OR length(reason) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Indica el producto y el motivo' USING ERRCODE='22023';END IF;
 SELECT * INTO previous FROM public.auditoria_plataforma WHERE id_veterinaria=actor.id_veterinaria AND accion IN ('producto_retirar','producto_reactivar','producto_eliminar') AND detalle->>'idempotencia'=key::text;
 IF FOUND THEN
  IF previous.accion<>p_op OR previous.detalle->'solicitud' IS DISTINCT FROM p_data THEN RAISE EXCEPTION 'Clave reutilizada con otros datos' USING ERRCODE='23514';END IF;
  RETURN previous.detalle->'resultado'||jsonb_build_object('ya_registrado',true);
 END IF;
 SELECT * INTO p FROM public.producto WHERE id_producto=(p_data->>'id')::uuid AND id_veterinaria=actor.id_veterinaria FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Producto no encontrado' USING ERRCODE='P0002';END IF;
 IF p_op='producto_eliminar' THEN
  IF p.activo THEN RAISE EXCEPTION 'Retira el producto antes de eliminarlo definitivamente' USING ERRCODE='23514';END IF;
  IF private.product_has_history(p.id_producto) THEN RAISE EXCEPTION 'El producto tiene existencias o historial. Utiliza Retirar producto.' USING ERRCODE='23514';END IF;
  DELETE FROM public.producto WHERE id_producto=p.id_producto AND id_veterinaria=actor.id_veterinaria;
 ELSE
  IF p.activo=(p_op='producto_reactivar') THEN RAISE EXCEPTION 'El producto ya tiene ese estado' USING ERRCODE='23514';END IF;
  UPDATE public.producto SET activo=(p_op='producto_reactivar') WHERE id_producto=p.id_producto;
 END IF;
 result:=jsonb_build_object('id_producto',p.id_producto,'activo',p_op='producto_reactivar','stock_actual',p.stock_actual,'eliminado',p_op='producto_eliminar','ya_registrado',false);
 INSERT INTO public.auditoria_plataforma(id_veterinaria,id_usuario,accion,detalle) VALUES(actor.id_veterinaria,actor.id,p_op,jsonb_build_object('id_producto',p.id_producto,'nombre',p.nombre,'motivo',reason,'stock_fisico',p.stock_actual,'idempotencia',key,'solicitud',p_data,'resultado',result));
 RETURN result;
END $$;

ALTER FUNCTION private.inv_api(text,jsonb) RENAME TO inv_api_before_product_lifecycle;
CREATE FUNCTION private.inv_api(p_operacion text,p_datos jsonb) RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor public.perfilusuario;p public.producto;result jsonb;BEGIN
 IF p_operacion IN ('producto_retirar','producto_reactivar','producto_eliminar') THEN RETURN private.product_lifecycle(p_operacion,p_datos);END IF;
 IF p_operacion='producto_guardar' AND p_datos?'id' AND p_datos?'activo' THEN
  actor:=private.lock_actor('inventario.editar');SELECT * INTO p FROM public.producto WHERE id_producto=(p_datos->>'id')::uuid AND id_veterinaria=actor.id_veterinaria FOR UPDATE;
  IF p.id_producto IS NULL THEN RAISE EXCEPTION 'Producto no encontrado' USING ERRCODE='P0002';END IF;
  IF p.activo IS DISTINCT FROM (p_datos->>'activo')::boolean THEN RAISE EXCEPTION 'Usa Retirar producto o Reactivar producto e indica el motivo' USING ERRCODE='23514';END IF;
 END IF;
 result:=private.inv_api_before_product_lifecycle(p_operacion,p_datos);
 IF p_operacion IN ('productos','medicamentos') THEN
  SELECT coalesce(jsonb_agg(x||jsonb_build_object('retiro',(SELECT jsonb_build_object('motivo',a.detalle->>'motivo','fecha',a.creado_en,'usuario',u.nombre) FROM public.auditoria_plataforma a LEFT JOIN public.perfilusuario u ON u.id=a.id_usuario AND u.id_veterinaria=a.id_veterinaria WHERE a.id_veterinaria=private.my_veterinaria() AND a.accion='producto_retirar' AND a.detalle->>'id_producto'=x->>'id_producto' ORDER BY a.creado_en DESC,a.id_auditoria DESC LIMIT 1)) ORDER BY x->>'nombre'),'[]') INTO result FROM jsonb_array_elements(result) x;
 END IF;
 RETURN result;
END $$;

CREATE OR REPLACE FUNCTION private.create_user(p_id uuid, p_nombre text, p_telefono text, p_rol text, p_especialidades uuid[], p_overrides jsonb)
RETURNS public.perfilusuario LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE actor public.perfilusuario; target public.perfilusuario;
BEGIN
    actor := private.user_actor('usuarios.crear');
    PERFORM private.validate_profile(p_nombre, p_telefono, p_rol);
    IF p_rol = 'admin' AND actor.rol <> 'admin' THEN
        RAISE EXCEPTION 'Solo administradores crean administradores' USING ERRCODE = '42501';
    END IF;
    IF p_overrides IS NULL OR jsonb_typeof(p_overrides) <> 'object' THEN
        RAISE EXCEPTION 'Overrides debe ser un objeto' USING ERRCODE = '22023';
    END IF;
    IF p_overrides <> '{}'::jsonb AND (actor.rol <> 'admin' OR NOT private.has_permission('usuarios.permisos')) THEN
        RAISE EXCEPTION 'No puede asignar permisos personalizados a este usuario' USING ERRCODE = '42501';
    END IF;
    IF EXISTS (SELECT 1 FROM public.perfilusuario AS p WHERE p.id = p_id) OR NOT EXISTS (
        SELECT 1 FROM auth.users AS u WHERE u.id = p_id AND NOT private.is_superadmin(u.id)
          AND u.created_at >= statement_timestamp() - interval '15 minutes'
          AND u.raw_app_meta_data ->> 'vettrack_tenant_id' = actor.id_veterinaria::text
          AND u.raw_app_meta_data ->> 'vettrack_created_by' = actor.id::text
    ) THEN
        RAISE EXCEPTION 'Auth user no autorizado para vincular a esta clínica' USING ERRCODE = '42501';
    END IF;
    INSERT INTO public.perfilusuario (id, nombre, telefono, rol, id_veterinaria, activo)
    VALUES (p_id, btrim(p_nombre), nullif(btrim(p_telefono), ''), p_rol, actor.id_veterinaria, true)
    RETURNING * INTO target;
    PERFORM private.set_specialties(target, p_especialidades);
    IF p_overrides <> '{}'::jsonb THEN PERFORM private.set_overrides(target, p_overrides, false); END IF;
    RETURN target;
END;
$$;
CREATE OR REPLACE FUNCTION private.edit_user(p_id uuid, p_nombre text, p_telefono text, p_rol text, p_especialidades uuid[])
RETURNS public.perfilusuario LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE target public.perfilusuario; actor public.perfilusuario;
BEGIN
    target := private.authorize_target(p_id, 'usuarios.editar');
    SELECT p.* INTO actor FROM public.perfilusuario AS p WHERE p.id = auth.uid();
    PERFORM private.validate_profile(p_nombre, p_telefono, p_rol);
    IF p_rol = 'admin' AND actor.rol <> 'admin' THEN
        RAISE EXCEPTION 'Solo administradores asignan el rol admin' USING ERRCODE = '42501';
    END IF;
    IF target.rol = 'admin' AND p_rol <> 'admin' THEN
        IF target.id = actor.id OR (target.activo AND NOT EXISTS (SELECT 1 FROM public.perfilusuario AS p
            WHERE p.id_veterinaria = target.id_veterinaria AND p.rol = 'admin' AND p.activo
              AND p.id <> target.id AND NOT private.is_superadmin(p.id))) THEN
            RAISE EXCEPTION 'No puede degradarse a sí mismo ni eliminar al último administrador activo' USING ERRCODE = '23514';
        END IF;
    END IF;
    UPDATE public.perfilusuario SET nombre = btrim(p_nombre), telefono = nullif(btrim(p_telefono), ''), rol = p_rol
    WHERE id = target.id RETURNING * INTO target;

    PERFORM private.set_specialties(target, p_especialidades);
    RETURN target;
END;
$$;

CREATE FUNCTION private.recheck_permission_governance() RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
BEGIN IF TG_OP='DELETE' THEN PERFORM private.ensure_admin_governance(OLD.id_veterinaria);RETURN OLD;END IF;PERFORM private.ensure_admin_governance(NEW.id_veterinaria);RETURN NEW;END $$;
CREATE CONSTRAINT TRIGGER user_permissions_governance AFTER INSERT OR UPDATE OR DELETE ON public.usuario_permiso DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION private.recheck_permission_governance();
REVOKE ALL ON FUNCTION private.user_effective_permissions(uuid),private.admin_capable(uuid,uuid),private.user_actor(text),private.ensure_admin_governance(uuid),private.permissions_payload(uuid),private.guard_profile_governance(),private.refresh_profile_governance(),private.recheck_permission_governance(),private.product_has_history(uuid),private.product_lifecycle(text,jsonb),private.inv_api_before_product_lifecycle(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION private.user_governance_context(),public.vettrack_gobierno_usuarios(),private.inv_api(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.user_governance_context(),public.vettrack_gobierno_usuarios(),private.inv_api(text,jsonb) TO authenticated;
COMMIT;
