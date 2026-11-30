-- =====================================================================
-- Módulo "reparto": envío rápido y pedidos "para el primero que salga".
--   - Envío rápido: una salida sin recorrido (recorrido_id null), para llevar algo ya (una garrafa). Se arma con un cliente y lo
--     que lleva; se pueden sumar los pedidos pendientes que se elijan (los del cliente y los "para el primero que salga") y más
--     clientes en el camino. Se marca y se rinde como cualquier salida. Puede haber varios por día.
--   - Pedido "para el primero que salga" (pedidos_reparto.recorrido_id null, sin fecha): entra solo en la próxima salida de
--     cualquier recorrido que se arme, o en un envío rápido si se lo elige. Si no se entregó, vuelve a pendiente.
-- Todo lo que lleva un envío son pedidos (también lo cargado al armarlo): así la parada se arma igual que en las salidas.
-- =====================================================================
alter table public.pedidos_reparto alter column recorrido_id drop not null;
alter table public.pedidos_reparto add constraint pedidos_reparto_primero check (recorrido_id is not null or fecha is null);

create or replace function public.pedidos_a_salida(p_salida_id bigint)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare s public.salidas; v_cli bigint;
begin
  select * into s from public.salidas where id = p_salida_id;
  if not found or s.estado <> 'abierta' then return; end if;
  update public.pedidos_reparto set estado = 'en_salida', salida_id = s.id
    -- los de este recorrido, y los "para el primero que salga" (sin recorrido). Un envío rápido no toma solos: se eligen.
    where s.recorrido_id is not null and (recorrido_id = s.recorrido_id or recorrido_id is null) and estado = 'pendiente' and (fecha is null or fecha = s.fecha)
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

create or replace function public.guardar_pedido_reparto(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); pr public.pedidos_reparto; r public.recorridos;
  v_id bigint := nullif(p ->> 'id', '')::bigint; v_cli bigint := nullif(p ->> 'cliente_id', '')::bigint; v_rec bigint := nullif(p ->> 'recorrido_id', '')::bigint;
  v_fecha date := nullif(p ->> 'fecha', '')::date; it jsonb; v_primero boolean := coalesce((p ->> 'primero')::boolean, false); v_items jsonb := '[]'; v_cant numeric; v_antes bigint; v_sal bigint;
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
    v_cli := pr.cliente_id; if not v_primero then v_rec := coalesce(v_rec, pr.recorrido_id); end if;
  end if;
  if not exists (select 1 from public.clientes where id = v_cli and negocio_id = v_neg and activo) then
    raise exception 'Cliente no encontrado' using errcode = 'P0002';
  end if;
  -- el recorrido: el que se elige, o el único en el que está el cliente; o ninguno: "el primero que salga" (sin fecha)
  if v_primero then
    if v_fecha is not null then raise exception 'Para el primero que salga no se elige fecha' using errcode = '22023'; end if;
    v_rec := null;
  elsif v_rec is null then
    select min(rc.recorrido_id), count(*) into v_rec, v_antes from public.recorrido_clientes rc join public.recorridos x on x.id = rc.recorrido_id
      where rc.cliente_id = v_cli and x.activo;
    if v_antes <> 1 then raise exception 'Elegí en qué recorrido va el pedido (o "el primero que salga")' using errcode = '22023'; end if;
  end if;
  if v_rec is not null then
    select * into r from public.recorridos where id = v_rec and negocio_id = v_neg and activo;
    if not found then raise exception 'Recorrido no encontrado' using errcode = 'P0002'; end if;
  end if;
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
      values (v_neg, v_cli, v_rec, v_fecha, v_items, nullif(left(btrim(coalesce(p ->> 'nota', '')), 300), ''), v_u)
      returning * into pr;
  else
    update public.pedidos_reparto set recorrido_id = v_rec, fecha = v_fecha, items = v_items,
        nota = nullif(left(btrim(coalesce(p ->> 'nota', '')), 300), ''), estado = 'pendiente', salida_id = null
      where id = v_id returning * into pr;
    if v_antes is not null then perform public.rearmar_parada(v_antes, v_cli); end if;   -- sale de donde estaba y vuelve a entrar donde corresponda
  end if;
  -- si ya hay una salida abierta de ese recorrido para esa fecha (o hoy o después, si es "el próximo"), entra ya.
  -- "El primero que salga" espera a la próxima salida que se arme (o a un envío rápido que lo lleve).
  if v_rec is not null then
    select id into v_sal from public.salidas where recorrido_id = v_rec and estado = 'abierta'
      and (fecha = v_fecha or (v_fecha is null and fecha >= current_date)) order by fecha limit 1;
    if found then perform public.pedidos_a_salida(v_sal); end if;
  end if;
  return public.pedidos_reparto_json(pr.id);
end;
$$;

create or replace function public.pedidos_reparto_json(p_id bigint default null, p_cliente_id bigint default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  with q as (
    select jsonb_build_object('id', pr.id, 'cliente_id', pr.cliente_id, 'cliente', c.nombre, 'direccion', c.direccion,
        'recorrido_id', pr.recorrido_id, 'recorrido', coalesce(r.nombre, 'el primero que salga'), 'primero', pr.recorrido_id is null, 'fecha', pr.fecha, 'nota', pr.nota, 'estado', pr.estado, 'salida_id', pr.salida_id,
        'creado', pr.creado, 'por', public.nombre_usuario(pr.creado_por),
        'items', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', (x ->> 'cantidad')::numeric) order by p.nombre), '[]'::jsonb)
          from jsonb_array_elements(pr.items) x join public.productos p on p.id = (x ->> 'producto_id')::bigint)) o,
      pr.fecha, r.nombre rn, c.nombre cn
    from public.pedidos_reparto pr join public.clientes c on c.id = pr.cliente_id left join public.recorridos r on r.id = pr.recorrido_id
    where pr.negocio_id = public.mi_negocio() and (pr.id = p_id or (p_id is null and pr.estado in ('pendiente', 'en_salida')
      and (p_cliente_id is null or pr.cliente_id = p_cliente_id))))
  select case when p_id is null then coalesce((select jsonb_agg(o order by fecha nulls first, rn, cn) from q), '[]'::jsonb)
    else (select o from q limit 1) end;
$$;

create or replace function public.salidas(p_dias integer default 7)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_hoy smallint := extract(isodow from current_date)::smallint;
begin
  perform public.requiere_modulo('reparto');
  return jsonb_build_object(
    'salidas', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'fecha', s.fecha, 'estado', s.estado,
        'recorrido', r.nombre, 'envio', s.recorrido_id is null, 'creado', s.creado, 'repartidor', public.nombre_usuario(s.repartidor_id),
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

-- Armar un envío rápido. p: { repartidor_id?, cliente_id?, items?: [{ producto_id, cantidad }], nota?, pedidos?: [ids pendientes] }
-- Con cliente e items se anota como un pedido de ese envío. Los pedidos elegidos (pendientes) se suman al envío.
create or replace function public.crear_envio(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); v_id bigint; v_rep bigint; v_cli bigint;
  v_items jsonb := '[]'; it jsonb; v_cant numeric; v_ped bigint;
begin
  perform public.requiere_modulo('reparto');
  perform 1 from public.negocios where id = v_neg for update;
  v_rep := coalesce(nullif(p ->> 'repartidor_id', '')::bigint, v_u);
  if not exists (select 1 from public.usuarios where id = v_rep and negocio_id = v_neg and activo) then
    raise exception 'Repartidor no encontrado' using errcode = 'P0002';
  end if;
  v_cli := nullif(p ->> 'cliente_id', '')::bigint;
  if v_cli is not null and not exists (select 1 from public.clientes where id = v_cli and negocio_id = v_neg and activo) then
    raise exception 'Cliente no encontrado' using errcode = 'P0002';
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
  if jsonb_array_length(v_items) > 0 and v_cli is null then raise exception 'Elegí a quién se lo llevás' using errcode = '22023'; end if;
  if v_cli is null and coalesce(jsonb_array_length(case when jsonb_typeof(p -> 'pedidos') = 'array' then p -> 'pedidos' end), 0) = 0 then
    raise exception 'Elegí a quién se lo llevás o qué pedidos lleva el envío' using errcode = '22023';
  end if;

  insert into public.salidas (negocio_id, recorrido_id, fecha, repartidor_id, creado_por) values (v_neg, null, current_date, v_rep, v_u)
    returning id into v_id;
  if jsonb_array_length(v_items) > 0 then
    insert into public.pedidos_reparto (negocio_id, cliente_id, recorrido_id, fecha, items, nota, estado, salida_id, creado_por)
      values (v_neg, v_cli, null, null, v_items, nullif(left(btrim(coalesce(p ->> 'nota', '')), 300), ''), 'en_salida', v_id, v_u);
  end if;
  -- los pendientes que se eligieron
  update public.pedidos_reparto set estado = 'en_salida', salida_id = v_id
    where negocio_id = v_neg and estado = 'pendiente'
      and id in (select value::bigint from jsonb_array_elements_text(case when jsonb_typeof(p -> 'pedidos') = 'array' then p -> 'pedidos' else '[]'::jsonb end));
  -- una parada por cliente: el del envío primero, después los de los pedidos
  if v_cli is not null then
    insert into public.salida_paradas (negocio_id, salida_id, cliente_id, orden, pedido, items) values (v_neg, v_id, v_cli, 1, '[]', '[]');
  end if;
  for v_ped in select distinct cliente_id from public.pedidos_reparto where salida_id = v_id and estado = 'en_salida' and cliente_id is distinct from v_cli loop
    insert into public.salida_paradas (negocio_id, salida_id, cliente_id, orden, pedido, items)
      values (v_neg, v_id, v_ped, coalesce((select max(orden) from public.salida_paradas where salida_id = v_id), 0) + 1, '[]', '[]');
  end loop;
  update public.salida_paradas set pedido = public.pedido_de_parada(v_id, cliente_id), items = public.pedido_de_parada(v_id, cliente_id)
    where salida_id = v_id;
  return public.salida(v_id);
end;
$$;

revoke all on function public.crear_envio(jsonb) from public, anon;
grant execute on function public.crear_envio(jsonb) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 58, 'hora', now());
$$;
