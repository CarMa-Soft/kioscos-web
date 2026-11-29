-- =====================================================================
-- Módulo "reparto": pedidos ocasionales ("traeme 3 bidones el jueves").
--   - Un pedido es de un cliente, para un recorrido, para una fecha (o el próximo reparto de ese recorrido), con sus productos y
--     una nota. Lo anota cualquiera, cuando llama el cliente.
--   - Al salir con el recorrido ese día, el pedido entra solo a la hoja de ruta: se suma a lo que se le lleva al cliente (su
--     pedido fijo, si está en el recorrido) o el cliente aparece como parada nueva al final; y entra en la carga. Si la salida de
--     ese día ya estaba armada, entra en ese momento (mientras la parada no se marcó).
--   - Al rendir: el pedido de una parada entregada queda entregado; si el cliente no estaba o no quiso, vuelve a pendiente (va en
--     el próximo reparto). Si se anula la salida, también vuelve a pendiente.
-- =====================================================================
create table public.pedidos_reparto (
  id bigint generated always as identity primary key,
  negocio_id uuid not null,
  cliente_id bigint not null,
  recorrido_id bigint not null,
  fecha date,                                      -- null: el próximo reparto del recorrido
  items jsonb not null default '[]',               -- [{ producto_id, cantidad }]
  nota text check (length(nota) <= 300),
  estado text not null default 'pendiente' check (estado in ('pendiente', 'en_salida', 'entregado', 'cancelado')),
  salida_id bigint,
  creado timestamptz not null default now(),
  creado_por bigint not null,
  unique (id, negocio_id),
  foreign key (cliente_id, negocio_id) references public.clientes (id, negocio_id),
  foreign key (recorrido_id, negocio_id) references public.recorridos (id, negocio_id),
  foreign key (salida_id, negocio_id) references public.salidas (id, negocio_id),
  foreign key (creado_por, negocio_id) references public.usuarios (id, negocio_id)
);
create index pedidos_reparto_pendientes on public.pedidos_reparto (recorrido_id) where estado in ('pendiente', 'en_salida');
alter table public.pedidos_reparto enable row level security;
revoke all on public.pedidos_reparto from anon, authenticated;

-- Lo que se le lleva a un cliente en una salida: su pedido fijo (si está en el recorrido) más sus pedidos de esa salida,
-- sumados por producto, con nombre y precio de hoy
create or replace function public.pedido_de_parada(p_salida_id bigint, p_cliente_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  with lineas as (
    select f.producto_id, f.cantidad from public.pedidos_fijos f
      join public.salidas s on s.id = p_salida_id
      join public.recorrido_clientes rc on rc.recorrido_id = s.recorrido_id and rc.cliente_id = f.cliente_id
      where f.cliente_id = p_cliente_id
    union all
    select (x ->> 'producto_id')::bigint, (x ->> 'cantidad')::numeric
      from public.pedidos_reparto pr, jsonb_array_elements(pr.items) x
      where pr.salida_id = p_salida_id and pr.cliente_id = p_cliente_id and pr.estado = 'en_salida'
  )
  select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', l.cant, 'precio', p.precio) order by p.nombre), '[]'::jsonb)
    from (select producto_id, sum(cantidad) cant from lineas group by producto_id) l
    join public.productos p on p.id = l.producto_id where p.activo;
$$;

-- Los pedidos pendientes de un recorrido entran a una salida abierta (los del día de la salida, y los "próximo reparto").
-- Cada cliente con pedido tiene su parada (al final si no estaba) y, si todavía no se marcó, se le vuelve a armar lo que lleva.
create or replace function public.pedidos_a_salida(p_salida_id bigint)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare s public.salidas; v_cli bigint;
begin
  select * into s from public.salidas where id = p_salida_id;
  if not found or s.estado <> 'abierta' then return; end if;
  update public.pedidos_reparto set estado = 'en_salida', salida_id = s.id
    where recorrido_id = s.recorrido_id and estado = 'pendiente' and (fecha is null or fecha = s.fecha)
      -- si el repartidor ya pasó por ese cliente, el pedido espera al próximo reparto
      and not exists (select 1 from public.salida_paradas pa where pa.salida_id = s.id and pa.cliente_id = pedidos_reparto.cliente_id and pa.estado <> 'pendiente');
  for v_cli in select distinct cliente_id from public.pedidos_reparto where salida_id = s.id and estado = 'en_salida' loop
    if not exists (select 1 from public.salida_paradas where salida_id = s.id and cliente_id = v_cli) then
      insert into public.salida_paradas (negocio_id, salida_id, cliente_id, orden, pedido, items)
        values (s.negocio_id, s.id, v_cli, coalesce((select max(orden) from public.salida_paradas where salida_id = s.id), 0) + 1, '[]', '[]');
    end if;
    update public.salida_paradas set pedido = public.pedido_de_parada(s.id, v_cli), items = public.pedido_de_parada(s.id, v_cli)
      where salida_id = s.id and cliente_id = v_cli and estado = 'pendiente';
  end loop;
end;
$$;

-- Vuelve a armar lo que se le lleva a un cliente en una salida (si la parada no se marcó). Si quedó sin nada y el cliente no es
-- del recorrido (estaba solo por un pedido), la parada se saca.
create or replace function public.rearmar_parada(p_salida_id bigint, p_cliente_id bigint)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  update public.salida_paradas set pedido = public.pedido_de_parada(p_salida_id, p_cliente_id), items = public.pedido_de_parada(p_salida_id, p_cliente_id)
    where salida_id = p_salida_id and cliente_id = p_cliente_id and estado = 'pendiente';
  delete from public.salida_paradas pa using public.salidas s
    where pa.salida_id = p_salida_id and pa.cliente_id = p_cliente_id and pa.estado = 'pendiente' and pa.pedido = '[]'::jsonb and s.id = pa.salida_id
      and not exists (select 1 from public.recorrido_clientes rc where rc.recorrido_id = s.recorrido_id and rc.cliente_id = p_cliente_id);
end;
$$;

-- Salir con un recorrido: como antes, y además entran los pedidos ocasionales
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
  perform public.pedidos_a_salida(v_id);
  return public.salida(v_id);
end;
$$;

-- Anotar o cambiar un pedido. p: { id?, cliente_id, recorrido_id?, fecha? (null: el próximo reparto), items: [{ producto_id, cantidad }], nota? }
create or replace function public.guardar_pedido_reparto(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); pr public.pedidos_reparto; r public.recorridos;
  v_id bigint := nullif(p ->> 'id', '')::bigint; v_cli bigint := nullif(p ->> 'cliente_id', '')::bigint; v_rec bigint := nullif(p ->> 'recorrido_id', '')::bigint;
  v_fecha date := nullif(p ->> 'fecha', '')::date; it jsonb; v_items jsonb := '[]'; v_cant numeric; v_antes bigint; v_sal bigint;
begin
  perform public.requiere_modulo('reparto');
  perform 1 from public.negocios where id = v_neg for update;
  if v_id is not null then
    select * into pr from public.pedidos_reparto where id = v_id and negocio_id = v_neg;
    if not found then raise exception 'Pedido no encontrado' using errcode = 'P0002'; end if;
    if pr.estado not in ('pendiente', 'en_salida') then raise exception 'El pedido ya se entregó o se canceló' using errcode = '22023'; end if;
    if pr.estado = 'en_salida' and exists (select 1 from public.salida_paradas where salida_id = pr.salida_id and cliente_id = pr.cliente_id and estado <> 'pendiente') then
      raise exception 'El repartidor ya pasó por ese cliente: el pedido no se puede cambiar' using errcode = '22023';
    end if;
    v_cli := pr.cliente_id; v_rec := coalesce(v_rec, pr.recorrido_id);
  end if;
  if not exists (select 1 from public.clientes where id = v_cli and negocio_id = v_neg and activo) then
    raise exception 'Cliente no encontrado' using errcode = 'P0002';
  end if;
  -- el recorrido: el que se elige, o el único en el que está el cliente
  if v_rec is null then
    select min(rc.recorrido_id), count(*) into v_rec, v_antes from public.recorrido_clientes rc join public.recorridos x on x.id = rc.recorrido_id
      where rc.cliente_id = v_cli and x.activo;
    if v_antes <> 1 then raise exception 'Elegí en qué recorrido va el pedido' using errcode = '22023'; end if;
  end if;
  select * into r from public.recorridos where id = v_rec and negocio_id = v_neg and activo;
  if not found then raise exception 'Recorrido no encontrado' using errcode = 'P0002'; end if;
  if v_fecha is not null then
    if v_fecha < current_date then raise exception 'La fecha ya pasó' using errcode = '22023'; end if;
    if not (extract(isodow from v_fecha)::smallint = any (r.dias)) then
      raise exception 'El recorrido "%" no sale ese día', r.nombre using errcode = '22023';
    end if;
  end if;
  for it in select value from jsonb_array_elements(case when jsonb_typeof(p -> 'items') = 'array' then p -> 'items' else '[]'::jsonb end) loop
    v_cant := round(public.num(it, 'cantidad', 'Cantidad'), 3);
    continue when v_cant is null or v_cant = 0;
    if v_cant < 0 then raise exception 'La cantidad no puede ser negativa' using errcode = '22023'; end if;
    if not exists (select 1 from public.productos where id = nullif(it ->> 'producto_id', '')::bigint and negocio_id = v_neg and activo) then
      raise exception 'Producto no encontrado' using errcode = 'P0002';
    end if;
    v_items := v_items || jsonb_build_array(jsonb_build_object('producto_id', (it ->> 'producto_id')::bigint, 'cantidad', v_cant));
  end loop;
  if jsonb_array_length(v_items) = 0 then raise exception 'Poné qué lleva el pedido' using errcode = '22023'; end if;

  v_antes := pr.salida_id;
  if v_id is null then
    insert into public.pedidos_reparto (negocio_id, cliente_id, recorrido_id, fecha, items, nota, creado_por)
      values (v_neg, v_cli, r.id, v_fecha, v_items, nullif(left(btrim(coalesce(p ->> 'nota', '')), 300), ''), v_u)
      returning * into pr;
  else
    update public.pedidos_reparto set recorrido_id = r.id, fecha = v_fecha, items = v_items,
        nota = nullif(left(btrim(coalesce(p ->> 'nota', '')), 300), ''), estado = 'pendiente', salida_id = null
      where id = v_id returning * into pr;
    if v_antes is not null then perform public.rearmar_parada(v_antes, v_cli); end if;   -- sale de donde estaba y vuelve a entrar donde corresponda
  end if;
  -- si ya hay una salida abierta de ese recorrido para esa fecha (o hoy o después, si es "el próximo"), entra ya
  select id into v_sal from public.salidas where recorrido_id = r.id and estado = 'abierta'
    and (fecha = v_fecha or (v_fecha is null and fecha >= current_date)) order by fecha limit 1;
  if found then perform public.pedidos_a_salida(v_sal); end if;
  return public.pedidos_reparto_json(pr.id);
end;
$$;

-- Cancelar un pedido (mientras el repartidor no pasó por ese cliente)
create or replace function public.cancelar_pedido_reparto(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); pr public.pedidos_reparto;
begin
  perform public.requiere_modulo('reparto');
  perform public.requiere_usuario();
  select * into pr from public.pedidos_reparto where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'Pedido no encontrado' using errcode = 'P0002'; end if;
  if pr.estado not in ('pendiente', 'en_salida') then raise exception 'El pedido ya se entregó o se canceló' using errcode = '22023'; end if;
  if pr.estado = 'en_salida' and exists (select 1 from public.salida_paradas where salida_id = pr.salida_id and cliente_id = pr.cliente_id and estado <> 'pendiente') then
    raise exception 'El repartidor ya pasó por ese cliente: el pedido no se puede cancelar' using errcode = '22023';
  end if;
  update public.pedidos_reparto set estado = 'cancelado' where id = pr.id;
  if pr.salida_id is not null then perform public.rearmar_parada(pr.salida_id, pr.cliente_id); end if;
  return jsonb_build_object('id', pr.id, 'estado', 'cancelado');
end;
$$;

-- Un pedido (o los pendientes, de todos o de un cliente): con el cliente, el recorrido y los productos con nombre
create or replace function public.pedidos_reparto_json(p_id bigint default null, p_cliente_id bigint default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  with q as (
    select jsonb_build_object('id', pr.id, 'cliente_id', pr.cliente_id, 'cliente', c.nombre, 'direccion', c.direccion,
        'recorrido_id', pr.recorrido_id, 'recorrido', r.nombre, 'fecha', pr.fecha, 'nota', pr.nota, 'estado', pr.estado, 'salida_id', pr.salida_id,
        'creado', pr.creado, 'por', public.nombre_usuario(pr.creado_por),
        'items', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', (x ->> 'cantidad')::numeric) order by p.nombre), '[]'::jsonb)
          from jsonb_array_elements(pr.items) x join public.productos p on p.id = (x ->> 'producto_id')::bigint)) o,
      pr.fecha, r.nombre rn, c.nombre cn
    from public.pedidos_reparto pr join public.clientes c on c.id = pr.cliente_id join public.recorridos r on r.id = pr.recorrido_id
    where pr.negocio_id = public.mi_negocio() and (pr.id = p_id or (p_id is null and pr.estado in ('pendiente', 'en_salida')
      and (p_cliente_id is null or pr.cliente_id = p_cliente_id))))
  select case when p_id is null then coalesce((select jsonb_agg(o order by fecha nulls first, rn, cn) from q), '[]'::jsonb)
    else (select o from q limit 1) end;
$$;

-- Los pedidos pendientes (todos, o de un cliente)
create or replace function public.pedidos_reparto(p_cliente_id bigint default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.requiere_modulo('reparto');
  return public.pedidos_reparto_json(null, p_cliente_id);
end;
$$;

-- Al rendir o anular una salida, sus pedidos: entregados si la parada se entregó; si no, vuelven a pendiente (van el próximo reparto)
create or replace function public.pedidos_al_cerrar_salida()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.estado in ('rendida', 'anulada') and old.estado = 'abierta' then
    update public.pedidos_reparto pr set
        estado = case when new.estado = 'rendida' and exists (select 1 from public.salida_paradas pa where pa.salida_id = new.id
          and pa.cliente_id = pr.cliente_id and pa.estado = 'entregado') then 'entregado' else 'pendiente' end,
        salida_id = case when new.estado = 'rendida' and exists (select 1 from public.salida_paradas pa where pa.salida_id = new.id
          and pa.cliente_id = pr.cliente_id and pa.estado = 'entregado') then new.id end,
        fecha = case when pr.fecha is not null and pr.fecha <= new.fecha then null else pr.fecha end
      where pr.salida_id = new.id and pr.estado = 'en_salida';
  end if;
  return new;
end;
$$;
create trigger salidas_pedidos after update of estado on public.salidas for each row execute function public.pedidos_al_cerrar_salida();

-- La salida: como antes, y cada parada con sus pedidos ocasionales (para mostrar la nota)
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
        'saldo', public.saldo_cliente(c.id),
        'pedidos', (select coalesce(jsonb_agg(jsonb_build_object('id', pr.id, 'nota', pr.nota,
            'items', (select coalesce(jsonb_agg(jsonb_build_object('nombre', p.nombre, 'cantidad', (x ->> 'cantidad')::numeric)), '[]'::jsonb)
              from jsonb_array_elements(pr.items) x join public.productos p on p.id = (x ->> 'producto_id')::bigint))), '[]'::jsonb)
          from public.pedidos_reparto pr where pr.salida_id = s.id and pr.cliente_id = c.id and pr.estado in ('en_salida', 'entregado')))
        order by pa.orden, pa.id)
      from public.salida_paradas pa join public.clientes c on c.id = pa.cliente_id where pa.salida_id = s.id), '[]'::jsonb),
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

revoke all on function public.pedido_de_parada(bigint, bigint), public.pedidos_a_salida(bigint), public.rearmar_parada(bigint, bigint), public.pedidos_reparto_json(bigint, bigint),
  public.pedidos_al_cerrar_salida() from public, anon, authenticated;
revoke all on function public.guardar_pedido_reparto(jsonb), public.cancelar_pedido_reparto(bigint), public.pedidos_reparto(bigint) from public, anon;
grant execute on function public.guardar_pedido_reparto(jsonb), public.cancelar_pedido_reparto(bigint), public.pedidos_reparto(bigint) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 54, 'hora', now());
$$;
