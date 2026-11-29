-- =====================================================================
-- Panel de CarMa-Soft (app/admin.html): ver los negocios, cambiarles el rubro y los módulos, suspenderlos y dar de alta uno
-- nuevo, sin el editor SQL.
--   - Solo lo usan las cuentas de plataforma_admins. Esa lista se carga A MANO desde el editor SQL (nunca desde la app):
--       insert into public.plataforma_admins (cuenta) select id from auth.users where email = 'cuenta@de-carmasoft';
--   - Cada función del panel empieza con requiere_plataforma(): si la cuenta que llama no está en la lista, corta.
--   - Las cuentas de los negocios (dueño y PC) se siguen creando en Supabase → Authentication → Users; el panel las asocia.
-- =====================================================================
create table public.plataforma_admins (
  cuenta uuid primary key references auth.users (id) on delete cascade,
  creado timestamptz not null default now()
);
alter table public.plataforma_admins enable row level security;
revoke all on public.plataforma_admins from anon, authenticated;

create or replace function public.requiere_plataforma()
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not exists (select 1 from public.plataforma_admins where cuenta = auth.uid()) then
    raise exception 'Esta cuenta no es de CarMa-Soft' using errcode = '42501';
  end if;
end;
$$;

-- Los negocios, con su rubro, módulos, cuentas y movimiento
create or replace function public.plataforma_negocios()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.requiere_plataforma();
  return coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'nombre', n.nombre, 'rubro', n.rubro, 'modulos', to_jsonb(n.modulos),
      'activo', n.activo, 'creado', n.creado,
      'dueno', (select u.email from public.miembros m join auth.users u on u.id = m.cuenta where m.negocio_id = n.id and m.rol = 'dueno' limit 1),
      'pc', (select u.email from public.miembros m join auth.users u on u.id = m.cuenta where m.negocio_id = n.id and m.rol = 'local' limit 1),
      'usuarios', (select count(*) from public.usuarios where negocio_id = n.id and activo),
      'ultima_venta', (select max(fecha) from public.ventas where negocio_id = n.id),
      'ventas_30', (select count(*) from public.ventas where negocio_id = n.id and fecha >= now() - interval '30 days' and not anulada))
      order by n.creado)
    from public.negocios n), '[]'::jsonb);
end;
$$;

-- Cambiar el rubro (con sus módulos y lo que necesita de entrada)
create or replace function public.plataforma_rubro(p_negocio uuid, p_rubro text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public.requiere_plataforma();
  return public.admin_rubro(p_negocio, p_rubro);
end;
$$;

-- Dejar los módulos exactamente como se pasan
create or replace function public.plataforma_modulos(p_negocio uuid, p_modulos text[])
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public.requiere_plataforma();
  return jsonb_build_object('modulos', to_jsonb(public.admin_modulos(p_negocio, p_modulos)));
end;
$$;

-- Suspender (nadie del negocio puede entrar; sus datos quedan) o volver a habilitar
create or replace function public.plataforma_activo(p_negocio uuid, p_activo boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public.requiere_plataforma();
  update public.negocios set activo = coalesce(p_activo, activo) where id = p_negocio;
  if not found then raise exception 'Negocio no encontrado' using errcode = 'P0002'; end if;
  return jsonb_build_object('id', p_negocio, 'activo', p_activo);
end;
$$;

-- Alta de un negocio: las dos cuentas ya creadas en Authentication → Users (la del dueño y la de la PC, opcional), el primer
-- usuario (Dueño) con su PIN, y el rubro
create or replace function public.plataforma_alta_negocio(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid;
begin
  perform public.requiere_plataforma();
  if coalesce(btrim(p ->> 'nombre'), '') = '' then raise exception 'Escribí el nombre del negocio' using errcode = '22023'; end if;
  if coalesce(btrim(p ->> 'usuario'), '') = '' then raise exception 'Escribí el nombre del primer usuario (el dueño)' using errcode = '22023'; end if;
  if coalesce(p ->> 'pin', '') !~ '^[0-9]{4,8}$' then raise exception 'El PIN tiene que ser de 4 a 8 números' using errcode = '22023'; end if;
  v_neg := public.admin_alta_negocio(p ->> 'nombre', p ->> 'email_dueno', nullif(btrim(coalesce(p ->> 'email_pc', '')), ''), p ->> 'usuario', p ->> 'pin');
  perform public.admin_rubro(v_neg, coalesce(nullif(p ->> 'rubro', ''), 'almacen'));
  return jsonb_build_object('id', v_neg);
end;
$$;

revoke all on function public.requiere_plataforma(), public.plataforma_negocios(), public.plataforma_rubro(uuid, text),
  public.plataforma_modulos(uuid, text[]), public.plataforma_activo(uuid, boolean), public.plataforma_alta_negocio(jsonb) from public, anon;
grant execute on function public.plataforma_negocios(), public.plataforma_rubro(uuid, text), public.plataforma_modulos(uuid, text[]),
  public.plataforma_activo(uuid, boolean), public.plataforma_alta_negocio(jsonb) to authenticated;
revoke all on function public.requiere_plataforma() from authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 56, 'hora', now());
$$;
