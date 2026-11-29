-- =====================================================================
-- Módulo "reparto", segunda parte: la hoja de ruta.
--   - Una SALIDA es un recorrido en un día con un repartidor. Al crearla, cada cliente del recorrido es una PARADA, en orden,
--     con su pedido fijo (lo que se carga en el camión: la suma de los pedidos).
--   - En el celular, el repartidor marca cada parada: entregado (lo que dejó, los envases y lo que cobró en efectivo o
--     transferencia; el resto queda a cuenta), no estaba o no quiso. Se puede volver a marcar mientras la salida no se rindió.
--   - Las entregas NO pasan por la caja todavía: la plata entra cuando el repartidor rinde (próxima etapa: cada entrega se
--     registra como venta del cliente, con sus envases).
-- Todo requiere el módulo 'reparto'.
-- =====================================================================
create table public.salidas (
  id bigint generated always as identity primary key,
  negocio_id uuid not null references public.negocios (id) on delete cascade,
  recorrido_id bigint,
  fecha date not null default current_date,
  repartidor_id bigint not null,
  estado text not null default 'abierta' check (estado in ('abierta', 'rendida', 'anulada')),
  creado timestamptz not null default now(),
  creado_por bigint not null,
  rendida timestamptz,
  rendida_por bigint,
  efectivo_contado numeric(14, 2),
  notas text check (length(notas) <= 500),
  unique (id, negocio_id),
  foreign key (recorrido_id, negocio_id) references public.recorridos (id, negocio_id),
  foreign key (repartidor_id, negocio_id) references public.usuarios (id, negocio_id),
  foreign key (creado_por, negocio_id) references public.usuarios (id, negocio_id)
);
create unique index salidas_una_por_dia on public.salidas (recorrido_id, fecha) where estado <> 'anulada' and recorrido_id is not null;

create table public.salida_paradas (
  id bigint generated always as identity primary key,
  negocio_id uuid not null,
  salida_id bigint not null,
  cliente_id bigint not null,
  orden integer not null,
  estado text not null default 'pendiente' check (estado in ('pendiente', 'entregado', 'no_estaba', 'no_quiso')),
  pedido jsonb not null default '[]',      -- lo que se planeó llevar (el pedido fijo al crear la salida): arma la carga
  items jsonb not null default '[]',       -- lo que dejó: [{ producto_id, nombre, cantidad, precio }]
  envases jsonb not null default '[]',     -- [{ tipo_id, entregados, retirados, modo }] (módulo envases)
  efectivo numeric(14, 2) not null default 0 check (efectivo >= 0),
  transferencia numeric(14, 2) not null default 0 check (transferencia >= 0),
  nota text check (length(nota) <= 300),
  marcada timestamptz,
  marcada_por bigint,
  venta_id bigint,                         -- al rendir
  clave uuid not null default gen_random_uuid(),   -- la clave de la venta al rendir (no se registra dos veces)
  unique (salida_id, cliente_id),
  foreign key (salida_id, negocio_id) references public.salidas (id, negocio_id) on delete cascade,
  foreign key (cliente_id, negocio_id) references public.clientes (id, negocio_id),
  foreign key (venta_id, negocio_id) references public.ventas (id, negocio_id)
);
create index salida_paradas_salida on public.salida_paradas (salida_id);

alter table public.salidas enable row level security;
alter table public.salida_paradas enable row level security;
revoke all on public.salidas, public.salida_paradas from anon, authenticated;

-- Importe de lo que dejó en una parada (sin envases)
create or replace function public.importe_parada(p_items jsonb)
returns numeric language sql immutable set search_path = '' as $$
  select coalesce(round(sum((x ->> 'cantidad')::numeric * (x ->> 'precio')::numeric), 2), 0)
    from jsonb_array_elements(case when jsonb_typeof(p_items) = 'array' then p_items else '[]'::jsonb end) x;
$$;

-- Una salida con sus paradas en orden, la carga y los totales
create or replace function public.salida(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); s public.salidas;
begin
  perform public.requiere_modulo('reparto');
  select * into s from public.salidas where id = p_id and negocio_id = v_neg;
  if not found then raise exception 'Salida no encontrada' using errcode = 'P0002'; end if;
  return jsonb_build_object('id', s.id, 'fecha', s.fecha, 'estado', s.estado, 'recorrido_id', s.recorrido_id,
    'recorrido', (select nombre from public.recorridos where id = s.recorrido_id),
    'repartidor_id', s.repartidor_id, 'repartidor', public.nombre_usuario(s.repartidor_id),
    'rendida', s.rendida, 'efectivo_contado', s.efectivo_contado, 'notas', s.notas,
    'paradas', coalesce((select jsonb_agg(jsonb_build_object('id', pa.id, 'orden', pa.orden, 'estado', pa.estado,
        'cliente_id', c.id, 'cliente', c.nombre, 'direccion', c.direccion, 'telefono', c.telefono, 'notas_cliente', c.notas,
        'pedido', pa.pedido, 'items', pa.items, 'envases', pa.envases, 'efectivo', pa.efectivo, 'transferencia', pa.transferencia,
        'importe', public.importe_parada(pa.items), 'nota', pa.nota, 'marcada', pa.marcada, 'venta_id', pa.venta_id,
        'saldo', public.saldo_cliente(c.id)) order by pa.orden, pa.id)
      from public.salida_paradas pa join public.clientes c on c.id = pa.cliente_id where pa.salida_id = s.id), '[]'::jsonb),
    -- la carga: lo planeado, por producto
    'carga', coalesce((select jsonb_agg(jsonb_build_object('producto_id', q.pid, 'nombre', q.nombre, 'cantidad', q.cant) order by q.nombre)
      from (select (x ->> 'producto_id')::bigint pid, max(x ->> 'nombre') nombre, sum((x ->> 'cantidad')::numeric) cant
        from public.salida_paradas pa, jsonb_array_elements(pa.pedido) x where pa.salida_id = s.id group by 1) q), '[]'::jsonb),
    'totales', (select jsonb_build_object('paradas', count(*), 'pendientes', count(*) filter (where estado = 'pendiente'),
        'entregadas', count(*) filter (where estado = 'entregado'), 'efectivo', coalesce(sum(efectivo), 0),
        'transferencia', coalesce(sum(transferencia), 0),
        'vendido', coalesce(sum(public.importe_parada(items)) filter (where estado = 'entregado'), 0))
      from public.salida_paradas where salida_id = s.id));
end;
$$;

-- Las salidas de los últimos días (y las abiertas de antes), y los recorridos que tocan hoy
create or replace function public.salidas(p_dias integer default 7)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_hoy smallint := extract(isodow from current_date)::smallint;
begin
  perform public.requiere_modulo('reparto');
  return jsonb_build_object(
    'salidas', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'fecha', s.fecha, 'estado', s.estado,
        'recorrido', r.nombre, 'repartidor', public.nombre_usuario(s.repartidor_id),
        'paradas', (select count(*) from public.salida_paradas where salida_id = s.id),
        'pendientes', (select count(*) from public.salida_paradas where salida_id = s.id and estado = 'pendiente'),
        'efectivo', (select coalesce(sum(efectivo), 0) from public.salida_paradas where salida_id = s.id)) order by s.fecha desc, s.id desc)
      from public.salidas s left join public.recorridos r on r.id = s.recorrido_id
      where s.negocio_id = v_neg and s.estado <> 'anulada' and (s.fecha >= current_date - greatest(coalesce(p_dias, 7), 0) or s.estado = 'abierta')), '[]'::jsonb),
    'hoy', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'nombre', r.nombre, 'repartidor_id', r.repartidor_id,
        'salida_id', (select s.id from public.salidas s where s.recorrido_id = r.id and s.fecha = current_date and s.estado <> 'anulada'))
        order by lower(r.nombre))
      from public.recorridos r where r.negocio_id = v_neg and r.activo and v_hoy = any (r.dias)), '[]'::jsonb));
end;
$$;

-- Lo que se le lleva a un cliente: su pedido fijo, con nombre y precio de hoy
create or replace function public.pedido_para_parada(p_cliente_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', f.cantidad, 'precio', p.precio) order by p.nombre), '[]'::jsonb)
    from public.pedidos_fijos f join public.productos p on p.id = f.producto_id where f.cliente_id = p_cliente_id and p.activo;
$$;

-- Salir con un recorrido (o devolver la salida de hoy si ya existe). p: { recorrido_id, repartidor_id?, fecha? }
create or replace function public.crear_salida(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); r public.recorridos; v_id bigint;
  v_fecha date := coalesce(nullif(p ->> 'fecha', '')::date, current_date); v_rep bigint;
begin
  perform public.requiere_modulo('reparto');
  perform 1 from public.negocios where id = v_neg for update;
  select * into r from public.recorridos where id = nullif(p ->> 'recorrido_id', '')::bigint and negocio_id = v_neg and activo;
  if not found then raise exception 'Recorrido no encontrado' using errcode = 'P0002'; end if;
  if v_fecha < current_date - 1 or v_fecha > current_date + 7 then raise exception 'Fecha inválida' using errcode = '22023'; end if;
  select id into v_id from public.salidas where recorrido_id = r.id and fecha = v_fecha and estado <> 'anulada';
  if found then return public.salida(v_id); end if;
  v_rep := coalesce(nullif(p ->> 'repartidor_id', '')::bigint, r.repartidor_id, v_u);
  if not exists (select 1 from public.usuarios where id = v_rep and negocio_id = v_neg and activo) then
    raise exception 'Repartidor no encontrado' using errcode = 'P0002';
  end if;
  insert into public.salidas (negocio_id, recorrido_id, fecha, repartidor_id, creado_por) values (v_neg, r.id, v_fecha, v_rep, v_u)
    returning id into v_id;
  insert into public.salida_paradas (negocio_id, salida_id, cliente_id, orden, pedido, items)
    select v_neg, v_id, rc.cliente_id, rc.orden, public.pedido_para_parada(rc.cliente_id), public.pedido_para_parada(rc.cliente_id)
      from public.recorrido_clientes rc join public.clientes c on c.id = rc.cliente_id
      where rc.recorrido_id = r.id and c.activo;
  return public.salida(v_id);
end;
$$;

-- Un cliente que no estaba en el recorrido (al final)
create or replace function public.agregar_parada(p_salida_id bigint, p_cliente_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); s public.salidas;
begin
  perform public.requiere_modulo('reparto');
  perform public.requiere_usuario();
  select * into s from public.salidas where id = p_salida_id and negocio_id = v_neg for update;
  if not found then raise exception 'Salida no encontrada' using errcode = 'P0002'; end if;
  if s.estado <> 'abierta' then raise exception 'La salida ya se rindió' using errcode = '22023'; end if;
  if not exists (select 1 from public.clientes where id = p_cliente_id and negocio_id = v_neg and activo) then
    raise exception 'Cliente no encontrado' using errcode = 'P0002';
  end if;
  if exists (select 1 from public.salida_paradas where salida_id = s.id and cliente_id = p_cliente_id) then
    raise exception 'Ese cliente ya está en la salida' using errcode = '23505';
  end if;
  insert into public.salida_paradas (negocio_id, salida_id, cliente_id, orden, pedido, items)
    values (v_neg, s.id, p_cliente_id, coalesce((select max(orden) from public.salida_paradas where salida_id = s.id), 0) + 1,
      '[]', public.pedido_para_parada(p_cliente_id));
  return public.salida(s.id);
end;
$$;

-- Marcar una parada (el repartidor, también después de recuperar la señal: deja la parada como se manda).
-- p: { estado, items: [{ producto_id, cantidad, precio? }], envases: [{ tipo_id, entregados, retirados, modo? }], efectivo, transferencia, nota }
create or replace function public.marcar_parada(p_id bigint, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); pa public.salida_paradas; s public.salidas;
  v_estado text := coalesce(nullif(p ->> 'estado', ''), 'entregado'); it jsonb; pr public.productos; v_items jsonb := '[]';
  v_env jsonb := '[]'; e jsonb; v_cant numeric; v_precio numeric; v_ef numeric; v_tr numeric;
begin
  perform public.requiere_modulo('reparto');
  select * into pa from public.salida_paradas where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'Parada no encontrada' using errcode = 'P0002'; end if;
  select * into s from public.salidas where id = pa.salida_id;
  if s.estado <> 'abierta' then raise exception 'La salida ya se rindió: no se puede cambiar' using errcode = '22023'; end if;
  if v_estado not in ('pendiente', 'entregado', 'no_estaba', 'no_quiso') then raise exception 'Estado inválido' using errcode = '22023'; end if;
  v_ef := coalesce(round(public.num(p, 'efectivo', 'Efectivo'), 2), 0);
  v_tr := coalesce(round(public.num(p, 'transferencia', 'Transferencia'), 2), 0);
  if v_ef < 0 or v_tr < 0 then raise exception 'Los importes no pueden ser negativos' using errcode = '22023'; end if;
  if v_estado = 'entregado' then
    for it in select value from jsonb_array_elements(case when jsonb_typeof(p -> 'items') = 'array' then p -> 'items' else '[]'::jsonb end) loop
      select * into pr from public.productos where id = nullif(it ->> 'producto_id', '')::bigint and negocio_id = v_neg;
      if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
      v_cant := round(public.num(it, 'cantidad', 'Cantidad'), 3);
      continue when v_cant is null or v_cant = 0;
      if v_cant < 0 then raise exception 'La cantidad de "%" no puede ser negativa', pr.nombre using errcode = '22023'; end if;
      -- el precio: el que se manda, o el que tenía la parada para ese producto, o el de hoy
      v_precio := coalesce(round(public.num(it, 'precio', 'Precio'), 2),
        (select (x ->> 'precio')::numeric from jsonb_array_elements(pa.items) x where (x ->> 'producto_id')::bigint = pr.id limit 1), pr.precio);
      if v_precio < 0 then raise exception 'El precio de "%" no puede ser negativo', pr.nombre using errcode = '22023'; end if;
      v_items := v_items || jsonb_build_array(jsonb_build_object('producto_id', pr.id, 'nombre', pr.nombre, 'cantidad', v_cant, 'precio', v_precio));
    end loop;
    for e in select value from jsonb_array_elements(case when jsonb_typeof(p -> 'envases') = 'array' then p -> 'envases' else '[]'::jsonb end) loop
      perform public.requiere_modulo('envases');
      if not exists (select 1 from public.envase_tipos where id = nullif(e ->> 'tipo_id', '')::bigint and negocio_id = v_neg) then
        raise exception 'Envase no encontrado' using errcode = 'P0002';
      end if;
      continue when coalesce((e ->> 'entregados')::int, 0) = 0 and coalesce((e ->> 'retirados')::int, 0) = 0;
      if coalesce((e ->> 'entregados')::int, 0) < 0 or coalesce((e ->> 'retirados')::int, 0) < 0 then
        raise exception 'Cantidad de envases inválida' using errcode = '22023';
      end if;
      v_env := v_env || jsonb_build_array(jsonb_build_object('tipo_id', (e ->> 'tipo_id')::bigint, 'entregados', coalesce((e ->> 'entregados')::int, 0),
        'retirados', coalesce((e ->> 'retirados')::int, 0), 'modo', nullif(e ->> 'modo', '')));
    end loop;
  else
    v_items := pa.items; v_ef := 0; v_tr := 0;   -- no se entregó: queda lo que se iba a llevar, sin cobro ni envases
  end if;
  update public.salida_paradas set estado = v_estado, items = v_items, envases = case when v_estado = 'entregado' then v_env else '[]' end,
      efectivo = v_ef, transferencia = v_tr, nota = nullif(left(btrim(coalesce(p ->> 'nota', '')), 300), ''),
      marcada = case when v_estado = 'pendiente' then null else now() end, marcada_por = case when v_estado = 'pendiente' then null else v_u end
    where id = pa.id;
  return jsonb_build_object('id', pa.id, 'estado', v_estado, 'importe', public.importe_parada(v_items));
end;
$$;

revoke all on function public.importe_parada(jsonb), public.pedido_para_parada(bigint) from public, anon, authenticated;
revoke all on function public.salida(bigint), public.salidas(integer), public.crear_salida(jsonb), public.agregar_parada(bigint, bigint),
  public.marcar_parada(bigint, jsonb) from public, anon;
grant execute on function public.salida(bigint), public.salidas(integer), public.crear_salida(jsonb), public.agregar_parada(bigint, bigint),
  public.marcar_parada(bigint, jsonb) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 51, 'hora', now());
$$;
