-- =====================================================================
-- Módulos por negocio: la misma app se entrega según el tipo de negocio. Lo de siempre (mostrador: vender, caja, stock,
-- clientes, compras…) lo tienen todos; los módulos suman secciones y funciones solo a los negocios que los contrataron.
--   reparto  recorridos, pedidos fijos y rendición de los repartidores (sodería, agua, gas, bebidas)
--   envases  envases retornables: comodato, depósito o venta (bidones, sifones, garrafas, cajones)
-- Los activa SOLO CarMa-Soft desde el editor SQL de Supabase: select public.admin_modulos('<id del negocio>', '{reparto,envases}');
-- El dueño los ve en Ajustes, pero no los puede cambiar.
-- =====================================================================
alter table public.negocios add column modulos text[] not null default '{}'
  check (modulos <@ array['reparto', 'envases']::text[]);

-- ¿El negocio de esta cuenta tiene el módulo? Para las funciones de los módulos (y sus reglas).
create or replace function public.tiene_modulo(p_modulo text)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select p_modulo = any (n.modulos) from public.negocios n where n.id = public.mi_negocio()), false);
$$;

-- Corta si el negocio no tiene el módulo (al principio de cada función de un módulo)
create or replace function public.requiere_modulo(p_modulo text)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.requiere_negocio();
  if not public.tiene_modulo(p_modulo) then
    raise exception 'El negocio no tiene el módulo "%"', p_modulo using errcode = '42501';
  end if;
end;
$$;

-- Solo para CarMa-Soft (editor SQL): deja los módulos del negocio exactamente como se pasan
create or replace function public.admin_modulos(p_negocio uuid, p_modulos text[])
returns text[] language plpgsql security definer set search_path = '' as $$
declare v text[];
begin
  update public.negocios set modulos = (select coalesce(array_agg(distinct m order by m), '{}') from unnest(p_modulos) m)
    where id = p_negocio returning modulos into v;
  if not found then raise exception 'Negocio no encontrado' using errcode = 'P0002'; end if;
  return v;
end;
$$;

-- datos_inicio: el negocio viene con sus módulos (el menú muestra las secciones de cada uno)
create or replace function public.datos_inicio()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_yo bigint := public.usuario_actual_id();
begin
  return jsonb_build_object(
    'negocio', (select jsonb_build_object('id', n.id, 'nombre', n.nombre, 'modulos', to_jsonb(n.modulos)) from public.negocios n where n.id = v_neg),
    'cuenta', (select jsonb_build_object('rol', m.rol) from public.miembros m where m.cuenta = auth.uid()),
    'usuarios', coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'nombre', u.nombre, 'rol', u.rol) order by u.rol, u.nombre)
                          from public.usuarios u where u.negocio_id = v_neg and u.activo), '[]'::jsonb),
    'config', coalesce((select jsonb_object_agg(c.clave, c.valor) from public.config c where c.negocio_id = v_neg), '{}'::jsonb),
    'yo', (select jsonb_build_object('id', u.id, 'nombre', u.nombre, 'rol', u.rol) from public.usuarios u where u.id = v_yo)
  );
end;
$$;

revoke all on function public.tiene_modulo(text), public.requiere_modulo(text), public.admin_modulos(uuid, text[])
  from public, anon, authenticated;
grant execute on function public.tiene_modulo(text) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Comercia', 'base', 47, 'hora', now());
$$;
