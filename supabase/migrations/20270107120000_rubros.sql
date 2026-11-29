-- =====================================================================
-- Rubros: el tipo de negocio como plantilla de módulos.
--   - negocios.rubro: 'almacen' (kiosco, almacén, despensa) o 'reparto' (sodería, agua, gas, bebidas con reparto).
--   - Tres partes del mostrador pasan a ser módulos, para esconderlas a los rubros que no las usan: 'balanza' (etiquetas de
--     balanza), 'catalogo_general' (el catálogo de productos de kioscos y almacenes) y 'encargos'. Los negocios que ya existen
--     las conservan (nada cambia para ellos). Estas tres solo se esconden en la pantalla: no hay nada que proteger en la base.
--   - admin_rubro(negocio, rubro) (solo CarMa-Soft, editor SQL): pone el rubro y sus módulos, y lo que el rubro necesita de
--     entrada (el reparto: la forma de pago "Transferencia"). Después se pueden ajustar los módulos con admin_modulos.
-- =====================================================================
alter table public.negocios add column rubro text not null default 'almacen' check (rubro in ('almacen', 'reparto'));

alter table public.negocios drop constraint negocios_modulos_check;
alter table public.negocios add constraint negocios_modulos_check
  check (modulos <@ array['reparto', 'envases', 'balanza', 'catalogo_general', 'encargos']::text[]);

-- Los módulos de cada rubro
create or replace function public.modulos_de_rubro(p_rubro text)
returns text[] language sql immutable set search_path = '' as $$
  select case p_rubro
    when 'almacen' then array['balanza', 'catalogo_general', 'encargos']
    when 'reparto' then array['envases', 'reparto']
  end;
$$;

-- Los negocios que ya existen se quedan con todo lo que tenían
update public.negocios set modulos = (select array_agg(distinct m order by m) from unnest(modulos || public.modulos_de_rubro('almacen')) m);
alter table public.negocios alter column modulos set default array['balanza', 'catalogo_general', 'encargos'];

-- Solo CarMa-Soft (editor SQL): el rubro del negocio, con sus módulos y lo que necesita de entrada
create or replace function public.admin_rubro(p_negocio uuid, p_rubro text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_formas jsonb;
begin
  if public.modulos_de_rubro(p_rubro) is null then raise exception 'Rubro desconocido: %', p_rubro using errcode = '22023'; end if;
  update public.negocios set rubro = p_rubro, modulos = (select array_agg(m order by m) from unnest(public.modulos_de_rubro(p_rubro)) m)
    where id = p_negocio;
  if not found then raise exception 'Negocio no encontrado' using errcode = 'P0002'; end if;
  if p_rubro = 'reparto' then
    -- el reparto cobra por transferencia: que esté entre las formas de pago (si el negocio ya eligió las suyas)
    select valor into v_formas from public.config where negocio_id = p_negocio and clave = 'formas_pago';
    if jsonb_typeof(v_formas) = 'array' and not v_formas ? 'Transferencia' then
      update public.config set valor = v_formas || '["Transferencia"]' where negocio_id = p_negocio and clave = 'formas_pago';
    end if;
  end if;
  return (select jsonb_build_object('rubro', rubro, 'modulos', to_jsonb(modulos)) from public.negocios where id = p_negocio);
end;
$$;

-- datos_inicio: el negocio con su rubro y sus módulos
create or replace function public.datos_inicio()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_yo bigint := public.usuario_actual_id();
begin
  return jsonb_build_object(
    'negocio', (select jsonb_build_object('id', n.id, 'nombre', n.nombre, 'rubro', n.rubro, 'modulos', to_jsonb(n.modulos)) from public.negocios n where n.id = v_neg),
    'cuenta', (select jsonb_build_object('rol', m.rol) from public.miembros m where m.cuenta = auth.uid()),
    'usuarios', coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'nombre', u.nombre, 'rol', u.rol) order by u.rol, u.nombre)
                          from public.usuarios u where u.negocio_id = v_neg and u.activo), '[]'::jsonb),
    'config', coalesce((select jsonb_object_agg(c.clave, c.valor) from public.config c where c.negocio_id = v_neg), '{}'::jsonb),
    'yo', (select jsonb_build_object('id', u.id, 'nombre', u.nombre, 'rol', u.rol) from public.usuarios u where u.id = v_yo)
  );
end;
$$;

revoke all on function public.admin_rubro(uuid, text) from public, anon, authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 53, 'hora', now());
$$;
