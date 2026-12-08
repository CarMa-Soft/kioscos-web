-- =====================================================================
-- Mayorista, etapa 2: levantar el pedido (pedidos_reparto, "+ Pedido" en Reparto).
--   - numero: N.º de pedido por negocio (para la nota de pedido). Lo pone un trigger al insertar, también en los pedidos que
--     arman crear_envio y sumar_pedido_a_salida. Los que ya había se numeran por orden de alta.
--   - clave: la que pone el celular al anotar el pedido; si el pedido se manda dos veces (sin señal, al reintentar), no se
--     anota dos veces: guardar_pedido_reparto devuelve el que ya estaba.
--   - El precio queda fijo al tomar el pedido: cada renglón guarda su precio (el de hoy, con el descuento del cliente). Al
--     cambiar el pedido, lo que ya estaba conserva su precio. La hoja de ruta lleva ese precio (pedido_de_parada); lo que no
--     tiene precio guardado (pedido fijo, pedidos de antes) sale al de hoy, como hasta ahora.
--   - "El primero que salga" (sin recorrido) puede tener fecha: un pedido para un día, sin atarlo a un recorrido.
--   - comprometido(): suma lo pedido que falta entregar (pendiente o en la hoja de ruta, hasta rendir), para que Pedidos a
--     proveedores lo tenga en cuenta.
-- =====================================================================
alter table public.pedidos_reparto add column numero integer, add column clave uuid;
update public.pedidos_reparto p set numero = x.n
  from (select id, row_number() over (partition by negocio_id order by id) n from public.pedidos_reparto) x where x.id = p.id;
alter table public.pedidos_reparto alter column numero set not null,
  add constraint pedidos_reparto_numero unique (negocio_id, numero), add constraint pedidos_reparto_clave unique (negocio_id, clave);
alter table public.pedidos_reparto drop constraint pedidos_reparto_primero;

create or replace function public.pedidos_reparto_numero()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.numero is null then
    perform 1 from public.negocios where id = new.negocio_id for update;   -- uno a la vez por negocio
    new.numero := coalesce((select max(numero) from public.pedidos_reparto where negocio_id = new.negocio_id), 0) + 1;
  end if;
  return new;
end;
$$;
revoke all on function public.pedidos_reparto_numero() from public, anon, authenticated;
create trigger pedidos_reparto_numero before insert on public.pedidos_reparto for each row execute function public.pedidos_reparto_numero();

-- Lo comprometido de un producto: entregas pendientes, encargos y pedidos de reparto sin entregar
create or replace function public.comprometido(p_producto_id bigint)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select sum(cantidad) from public.entregas_pendientes where producto_id = p_producto_id and estado = 'pendiente'), 0)
       + coalesce((select sum(cantidad - entregado) from public.encargos where producto_id = p_producto_id and estado = 'pendiente'), 0)
       + coalesce((select sum((x ->> 'cantidad')::numeric) from public.pedidos_reparto pr, jsonb_array_elements(pr.items) x
           where pr.estado in ('pendiente', 'en_salida') and (x ->> 'producto_id')::bigint = p_producto_id), 0);
$$;

-- Anotar o cambiar un pedido: con su clave (no se anota dos veces), el precio fijo de cada renglón y fecha también sin recorrido
create or replace function public.guardar_pedido_reparto(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); pr public.pedidos_reparto; r public.recorridos;
  v_id bigint := nullif(p ->> 'id', '')::bigint; v_cli bigint := nullif(p ->> 'cliente_id', '')::bigint; v_rec bigint := nullif(p ->> 'recorrido_id', '')::bigint;
  v_fecha date := nullif(p ->> 'fecha', '')::date; it jsonb; v_primero boolean := coalesce((p ->> 'primero')::boolean, false); v_items jsonb := '[]'; v_cant numeric; v_antes bigint; v_sal bigint;
  v_clave uuid := nullif(p ->> 'clave', '')::uuid; v_precio numeric; p_ public.productos;
begin
  perform public.requiere_modulo('reparto');
  perform 1 from public.negocios where id = v_neg for update;
  -- el mismo pedido mandado otra vez (sin señal, al reintentar): se devuelve el que ya estaba
  if v_id is null and v_clave is not null then
    select * into pr from public.pedidos_reparto where negocio_id = v_neg and clave = v_clave;
    if found then return public.pedidos_reparto_json(pr.id) || jsonb_build_object('repetido', true); end if;
  end if;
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
    v_rec := null;   -- puede tener fecha: ese día, con la salida que se arme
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
    if v_rec is not null and not (extract(isodow from v_fecha)::smallint = any (r.dias)) then
      raise exception 'El recorrido "%" no sale ese día', r.nombre using errcode = '22023';
    end if;
  end if;
  for it in select value from jsonb_array_elements(case when jsonb_typeof(p -> 'items') = 'array' then p -> 'items' else '[]'::jsonb end) loop
    v_cant := round(public.num(it, 'cantidad', 'Cantidad'), 3);
    continue when v_cant is null or v_cant = 0;
    if v_cant < 0 then raise exception 'La cantidad no puede ser negativa' using errcode = '22023'; end if;
    select * into p_ from public.productos where id = nullif(it ->> 'producto_id', '')::bigint and negocio_id = v_neg and activo;
    if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
    -- el precio queda fijo: el que ya tenía en el pedido, o el de hoy con el descuento del cliente
    v_precio := coalesce((select (x ->> 'precio')::numeric from jsonb_array_elements(pr.items) x
      where (x ->> 'producto_id')::bigint = p_.id and x ? 'precio' limit 1), public.precio_cliente(p_.precio, v_cli));
    if exists (select 1 from jsonb_array_elements(v_items) x where (x ->> 'producto_id')::bigint = p_.id) then
      v_items := (select jsonb_agg(case when (x ->> 'producto_id')::bigint = p_.id
        then jsonb_set(x, '{cantidad}', to_jsonb((x ->> 'cantidad')::numeric + v_cant)) else x end) from jsonb_array_elements(v_items) x);
    else
      v_items := v_items || jsonb_build_array(jsonb_build_object('producto_id', p_.id, 'cantidad', v_cant, 'precio', v_precio));
    end if;
  end loop;
  if jsonb_array_length(v_items) = 0 then raise exception 'Poné qué lleva el pedido' using errcode = '22023'; end if;

  v_antes := pr.salida_id;
  if v_id is null then
    insert into public.pedidos_reparto (negocio_id, cliente_id, recorrido_id, fecha, items, nota, creado_por, clave)
      values (v_neg, v_cli, v_rec, v_fecha, v_items, nullif(left(btrim(coalesce(p ->> 'nota', '')), 300), ''), v_u, v_clave)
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

-- Los pedidos: con su número, los datos del cliente para la nota de pedido, el precio de cada renglón y el total
create or replace function public.pedidos_reparto_json(p_id bigint default null, p_cliente_id bigint default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  with q as (
    select jsonb_build_object('id', pr.id, 'numero', pr.numero, 'cliente_id', pr.cliente_id, 'cliente', c.nombre, 'direccion', c.direccion,
        'localidad', c.localidad, 'telefono', c.telefono, 'descuento', c.descuento,
        'recorrido_id', pr.recorrido_id, 'recorrido', coalesce(r.nombre, 'el primero que salga'), 'primero', pr.recorrido_id is null, 'fecha', pr.fecha, 'nota', pr.nota, 'estado', pr.estado, 'salida_id', pr.salida_id,
        'parada', case when pr.estado = 'en_salida' then sp.estado end,
        'creado', pr.creado, 'por', public.nombre_usuario(pr.creado_por),
        'items', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'codigo', p.codigo, 'cantidad', (x ->> 'cantidad')::numeric,
            'bulto', p.unidades_bulto, 'precio', coalesce((x ->> 'precio')::numeric, public.precio_cliente(p.precio, pr.cliente_id)))
            order by p.nombre), '[]'::jsonb)
          from jsonb_array_elements(pr.items) x join public.productos p on p.id = (x ->> 'producto_id')::bigint),
        'total', (select coalesce(round(sum((x ->> 'cantidad')::numeric * coalesce((x ->> 'precio')::numeric, public.precio_cliente(p.precio, pr.cliente_id))), 2), 0)
          from jsonb_array_elements(pr.items) x join public.productos p on p.id = (x ->> 'producto_id')::bigint)) o,
      pr.fecha, r.nombre rn, c.nombre cn
    from public.pedidos_reparto pr join public.clientes c on c.id = pr.cliente_id left join public.recorridos r on r.id = pr.recorrido_id
      left join public.salida_paradas sp on sp.salida_id = pr.salida_id and sp.cliente_id = pr.cliente_id
    where pr.negocio_id = public.mi_negocio() and (pr.id = p_id or (p_id is null and pr.estado in ('pendiente', 'en_salida')
      and (p_cliente_id is null or pr.cliente_id = p_cliente_id))))
  select case when p_id is null then coalesce((select jsonb_agg(o order by fecha nulls first, rn, cn) from q), '[]'::jsonb)
    else (select o from q limit 1) end;
$$;

-- Lo que se le lleva al cliente en una salida: lo pedido, al precio del pedido (lo demás, al de hoy con su descuento)
create or replace function public.pedido_de_parada(p_salida_id bigint, p_cliente_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  with lineas as (
    select f.producto_id, f.cantidad, null::numeric as precio from public.pedidos_fijos f
      join public.salidas s on s.id = p_salida_id
      join public.recorrido_clientes rc on rc.recorrido_id = s.recorrido_id and rc.cliente_id = f.cliente_id
      where f.cliente_id = p_cliente_id
    union all
    select (x ->> 'producto_id')::bigint, (x ->> 'cantidad')::numeric, (x ->> 'precio')::numeric
      from public.pedidos_reparto pr, jsonb_array_elements(pr.items) x
      where pr.salida_id = p_salida_id and pr.cliente_id = p_cliente_id and pr.estado = 'en_salida'
  )
  select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', l.cant, 'precio', coalesce(l.precio, public.precio_cliente(p.precio, p_cliente_id))) order by p.nombre), '[]'::jsonb)
    from (select producto_id, sum(cantidad) cant, max(precio) precio from lineas group by producto_id) l
    join public.productos p on p.id = l.producto_id where p.activo;
$$;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 72, 'hora', now());
$$;
