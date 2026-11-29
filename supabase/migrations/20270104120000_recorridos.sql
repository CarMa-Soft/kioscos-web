-- =====================================================================
-- Módulo "reparto", primera parte: recorridos y pedidos fijos (sodería, agua, gas, bebidas).
--   - Un recorrido (por zona o por día: "Centro martes y viernes") tiene sus días de visita, un repartidor (opcional) y sus
--     clientes EN ORDEN (el orden en que se visitan).
--   - El pedido fijo de un cliente ("lo de siempre": 2 Agua 20 L) es lo que se le lleva en cada visita. Lo usa la hoja de ruta
--     (próxima etapa) para armar la carga y las entregas del día.
-- Todo requiere el módulo 'reparto' (negocios.modulos, lo activa CarMa-Soft). Crear y ordenar recorridos: solo el dueño.
-- =====================================================================
create table public.recorridos (
  id bigint generated always as identity primary key,
  negocio_id uuid not null references public.negocios (id) on delete cascade,
  nombre text not null check (length(btrim(nombre)) between 1 and 60),
  dias smallint[] not null default '{}' check (dias <@ array[1, 2, 3, 4, 5, 6, 7]::smallint[]),   -- 1 lunes … 7 domingo
  repartidor_id bigint,
  activo boolean not null default true,
  creado timestamptz not null default now(),
  unique (id, negocio_id),
  foreign key (repartidor_id, negocio_id) references public.usuarios (id, negocio_id)
);
create unique index recorridos_nombre_unico on public.recorridos (negocio_id, lower(btrim(nombre))) where activo;

create table public.recorrido_clientes (
  recorrido_id bigint not null,
  cliente_id bigint not null,
  negocio_id uuid not null,
  orden integer not null,
  primary key (recorrido_id, cliente_id),
  foreign key (recorrido_id, negocio_id) references public.recorridos (id, negocio_id) on delete cascade,
  foreign key (cliente_id, negocio_id) references public.clientes (id, negocio_id)
);
create index recorrido_clientes_cliente on public.recorrido_clientes (cliente_id);

create table public.pedidos_fijos (
  negocio_id uuid not null,
  cliente_id bigint not null,
  producto_id bigint not null,
  cantidad numeric(12, 3) not null check (cantidad > 0),
  primary key (cliente_id, producto_id),
  foreign key (cliente_id, negocio_id) references public.clientes (id, negocio_id),
  foreign key (producto_id, negocio_id) references public.productos (id, negocio_id)
);

alter table public.recorridos enable row level security;
alter table public.recorrido_clientes enable row level security;
alter table public.pedidos_fijos enable row level security;
revoke all on public.recorridos, public.recorrido_clientes, public.pedidos_fijos from anon, authenticated;

-- El pedido fijo de un cliente: [{ producto_id, nombre, cantidad, precio }]
create or replace function public.pedido_fijo_json(p_cliente_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', f.cantidad, 'precio', p.precio,
      'activo', p.activo) order by p.nombre), '[]'::jsonb)
    from public.pedidos_fijos f join public.productos p on p.id = f.producto_id where f.cliente_id = p_cliente_id;
$$;

-- Los recorridos, con cuántos clientes tienen
create or replace function public.recorridos()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_modulo('reparto');
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'nombre', r.nombre, 'dias', to_jsonb(r.dias),
      'repartidor_id', r.repartidor_id, 'repartidor', public.nombre_usuario(r.repartidor_id),
      'clientes', (select count(*) from public.recorrido_clientes rc where rc.recorrido_id = r.id)) order by lower(r.nombre))
    from public.recorridos r where r.negocio_id = v_neg and r.activo), '[]'::jsonb);
end;
$$;

-- Un recorrido con sus clientes en orden (dirección, teléfono y pedido fijo de cada uno)
create or replace function public.recorrido(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); r public.recorridos;
begin
  perform public.requiere_modulo('reparto');
  select * into r from public.recorridos where id = p_id and negocio_id = v_neg;
  if not found then raise exception 'Recorrido no encontrado' using errcode = 'P0002'; end if;
  return jsonb_build_object('id', r.id, 'nombre', r.nombre, 'dias', to_jsonb(r.dias), 'repartidor_id', r.repartidor_id,
    'repartidor', public.nombre_usuario(r.repartidor_id), 'activo', r.activo,
    'clientes', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'nombre', c.nombre, 'direccion', c.direccion,
        'telefono', c.telefono, 'notas', c.notas, 'activo', c.activo, 'orden', rc.orden, 'pedido', public.pedido_fijo_json(c.id))
        order by rc.orden, c.nombre)
      from public.recorrido_clientes rc join public.clientes c on c.id = rc.cliente_id where rc.recorrido_id = r.id), '[]'::jsonb));
end;
$$;

-- Alta o cambio de un recorrido (solo dueño). p: { id?, nombre, dias: [1..7], repartidor_id?, activo? }
create or replace function public.guardar_recorrido(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_id bigint := nullif(p ->> 'id', '')::bigint; r public.recorridos;
  v_nombre text := btrim(coalesce(p ->> 'nombre', '')); v_rep bigint := nullif(p ->> 'repartidor_id', '')::bigint; v_dias smallint[];
begin
  perform public.requiere_modulo('reparto');
  perform public.requiere_admin();
  if v_nombre = '' then raise exception 'Escribí el nombre del recorrido' using errcode = '22023'; end if;
  begin
    v_dias := coalesce((select array_agg(distinct d::smallint order by d::smallint) from jsonb_array_elements_text(
      case when jsonb_typeof(p -> 'dias') = 'array' then p -> 'dias' else '[]'::jsonb end) d), '{}');
  exception when others then raise exception 'Días inválidos' using errcode = '22023';
  end;
  if not (v_dias <@ array[1, 2, 3, 4, 5, 6, 7]::smallint[]) then raise exception 'Días inválidos' using errcode = '22023'; end if;
  if v_rep is not null and not exists (select 1 from public.usuarios where id = v_rep and negocio_id = v_neg and activo) then
    raise exception 'Repartidor no encontrado' using errcode = 'P0002';
  end if;
  begin
    if v_id is null then
      insert into public.recorridos (negocio_id, nombre, dias, repartidor_id) values (v_neg, left(v_nombre, 60), v_dias, v_rep) returning * into r;
    else
      update public.recorridos set nombre = left(v_nombre, 60), dias = v_dias, repartidor_id = v_rep,
          activo = coalesce((p ->> 'activo')::boolean, activo)
        where id = v_id and negocio_id = v_neg returning * into r;
      if not found then raise exception 'Recorrido no encontrado' using errcode = 'P0002'; end if;
    end if;
  exception when unique_violation then
    raise exception 'Ya hay un recorrido con ese nombre' using errcode = '23505';
  end;
  return public.recorrido(r.id);
end;
$$;

-- Los clientes del recorrido, en el orden en que se visitan (solo dueño): reemplaza la lista entera
create or replace function public.ordenar_recorrido(p_id bigint, p_clientes bigint[])
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_n integer;
begin
  perform public.requiere_modulo('reparto');
  perform public.requiere_admin();
  if not exists (select 1 from public.recorridos where id = p_id and negocio_id = v_neg) then
    raise exception 'Recorrido no encontrado' using errcode = 'P0002';
  end if;
  p_clientes := coalesce(p_clientes, '{}');
  if cardinality(p_clientes) <> (select count(distinct x) from unnest(p_clientes) x) then
    raise exception 'Un cliente está dos veces en el recorrido' using errcode = '22023';
  end if;
  select count(*) into v_n from public.clientes where negocio_id = v_neg and id = any (p_clientes);
  if v_n <> cardinality(p_clientes) then raise exception 'Cliente no encontrado' using errcode = 'P0002'; end if;
  delete from public.recorrido_clientes where recorrido_id = p_id;
  insert into public.recorrido_clientes (recorrido_id, cliente_id, negocio_id, orden)
    select p_id, x, v_neg, k from unnest(p_clientes) with ordinality as u(x, k);
  return public.recorrido(p_id);
end;
$$;

-- El pedido fijo de un cliente (reemplaza el que tenía). p_items: [{ producto_id, cantidad }]; vacío: sin pedido fijo.
create or replace function public.guardar_pedido_fijo(p_cliente_id bigint, p_items jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); it jsonb; v_cant numeric; v_pid bigint;
begin
  perform public.requiere_modulo('reparto');
  perform public.requiere_usuario();
  if not exists (select 1 from public.clientes where id = p_cliente_id and negocio_id = v_neg) then
    raise exception 'Cliente no encontrado' using errcode = 'P0002';
  end if;
  delete from public.pedidos_fijos where cliente_id = p_cliente_id;
  for it in select value from jsonb_array_elements(case when jsonb_typeof(p_items) = 'array' then p_items else '[]'::jsonb end) loop
    v_pid := nullif(it ->> 'producto_id', '')::bigint;
    v_cant := round(public.num(it, 'cantidad', 'Cantidad'), 3);
    if v_cant is null or v_cant <= 0 then raise exception 'La cantidad tiene que ser mayor a 0' using errcode = '22023'; end if;
    if not exists (select 1 from public.productos where id = v_pid and negocio_id = v_neg) then
      raise exception 'Producto no encontrado' using errcode = 'P0002';
    end if;
    insert into public.pedidos_fijos (negocio_id, cliente_id, producto_id, cantidad) values (v_neg, p_cliente_id, v_pid, v_cant)
      on conflict (cliente_id, producto_id) do update set cantidad = public.pedidos_fijos.cantidad + excluded.cantidad;
  end loop;
  return public.reparto_cliente(p_cliente_id);
end;
$$;

-- Para la ficha del cliente: en qué recorridos está (y en qué lugar) y su pedido fijo
create or replace function public.reparto_cliente(p_cliente_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_modulo('reparto');
  if not exists (select 1 from public.clientes where id = p_cliente_id and negocio_id = v_neg) then
    raise exception 'Cliente no encontrado' using errcode = 'P0002';
  end if;
  return jsonb_build_object('cliente_id', p_cliente_id,
    'recorridos', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'nombre', r.nombre, 'dias', to_jsonb(r.dias), 'orden', rc.orden,
        'de', (select count(*) from public.recorrido_clientes x where x.recorrido_id = r.id)) order by lower(r.nombre))
      from public.recorrido_clientes rc join public.recorridos r on r.id = rc.recorrido_id
      where rc.cliente_id = p_cliente_id and r.activo), '[]'::jsonb),
    'pedido', public.pedido_fijo_json(p_cliente_id));
end;
$$;

revoke all on function public.pedido_fijo_json(bigint) from public, anon, authenticated;
revoke all on function public.recorridos(), public.recorrido(bigint), public.guardar_recorrido(jsonb), public.ordenar_recorrido(bigint, bigint[]),
  public.guardar_pedido_fijo(bigint, jsonb), public.reparto_cliente(bigint) from public, anon;
grant execute on function public.recorridos(), public.recorrido(bigint), public.guardar_recorrido(jsonb), public.ordenar_recorrido(bigint, bigint[]),
  public.guardar_pedido_fijo(bigint, jsonb), public.reparto_cliente(bigint) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Comercia', 'base', 50, 'hora', now());
$$;
