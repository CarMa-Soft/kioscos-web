-- =====================================================================
-- Reparto y mayorista: el día es el del negocio, no el del servidor.
--
-- Estas funciones usaban current_date, que es la fecha en UTC. Entre las 21 y las 24 hs de Argentina en UTC ya es
-- el día siguiente, y entonces: guardar_pedido_reparto rechazaba un pedido para hoy ("La fecha ya pasó"), crear_salida
-- y crear_envio armaban la hoja de ruta con la fecha de mañana, y salidas() miraba otro día para "toca hoy".
-- Ahora usan public.hoy_negocio(v_neg) (config zona_horaria, Argentina de fábrica), como el resto de la app.
-- Son las últimas versiones de cada función (salidas y crear_envio de venta_en_caliente, crear_salida de
-- pedidos_reparto, guardar_pedido_reparto de bonificaciones_pedido), con ese único cambio.
-- =====================================================================

create or replace function public.salidas(p_dias integer default 7)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_dia date := public.hoy_negocio(v_neg);
  v_hoy smallint := extract(isodow from v_dia)::smallint;
begin
  perform public.requiere_modulo('reparto');
  return jsonb_build_object(
    'salidas', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'fecha', s.fecha, 'estado', s.estado,
        'recorrido', r.nombre, 'envio', s.recorrido_id is null, 'creado', s.creado, 'repartidor', public.nombre_usuario(s.repartidor_id),
        'paradas', (select count(*) from public.salida_paradas where salida_id = s.id),
        'pendientes', (select count(*) from public.salida_paradas where salida_id = s.id and estado = 'pendiente'),
        'efectivo', (select coalesce(sum(efectivo), 0) from public.salida_paradas where salida_id = s.id)
          + (select coalesce(sum(efectivo), 0) from public.salida_ventas where salida_id = s.id and not anulada),
        'con_carga', s.carga is not null,
        'ventas_calle', (select count(*) from public.salida_ventas where salida_id = s.id and not anulada)) order by s.fecha desc, s.id desc)
      from public.salidas s left join public.recorridos r on r.id = s.recorrido_id
      where s.negocio_id = v_neg and s.estado <> 'anulada' and (s.fecha >= v_dia - greatest(coalesce(p_dias, 7), 0) or s.estado = 'abierta')), '[]'::jsonb),
    'hoy', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'nombre', r.nombre, 'repartidor_id', r.repartidor_id,
        'salida_id', (select s.id from public.salidas s where s.recorrido_id = r.id and s.fecha = v_dia and s.estado <> 'anulada'))
        order by lower(r.nombre))
      from public.recorridos r where r.negocio_id = v_neg and r.activo and v_hoy = any (r.dias)), '[]'::jsonb));
end;
$$;

create or replace function public.crear_salida(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); r public.recorridos; v_id bigint;
  v_hoy date := public.hoy_negocio(v_neg); v_fecha date := coalesce(nullif(p ->> 'fecha', '')::date, v_hoy); v_rep bigint;
begin
  perform public.requiere_modulo('reparto');
  perform 1 from public.negocios where id = v_neg for update;
  select * into r from public.recorridos where id = nullif(p ->> 'recorrido_id', '')::bigint and negocio_id = v_neg and activo;
  if not found then raise exception 'Recorrido no encontrado' using errcode = 'P0002'; end if;
  if v_fecha < v_hoy - 1 or v_fecha > v_hoy + 7 then raise exception 'Fecha inválida' using errcode = '22023'; end if;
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

create or replace function public.guardar_pedido_reparto(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); pr public.pedidos_reparto; r public.recorridos;
  v_id bigint := nullif(p ->> 'id', '')::bigint; v_cli bigint := nullif(p ->> 'cliente_id', '')::bigint; v_rec bigint := nullif(p ->> 'recorrido_id', '')::bigint;
  v_fecha date := nullif(p ->> 'fecha', '')::date; it jsonb; v_primero boolean := coalesce((p ->> 'primero')::boolean, false); v_items jsonb := '[]'; v_cant numeric; v_antes bigint; v_sal bigint;
  v_clave uuid := nullif(p ->> 'clave', '')::uuid; v_precio numeric; p_ public.productos; v_hoy date := public.hoy_negocio(v_neg);
  v_gratis boolean; v_lista numeric; v_base numeric; v_bonif numeric; v_tope numeric; v_ref numeric; v_cobra numeric; v_unid numeric; v_pid bigint;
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
    if v_fecha < v_hoy then raise exception 'La fecha ya pasó' using errcode = '22023'; end if;
    if v_rec is not null and not (extract(isodow from v_fecha)::smallint = any (r.dias)) then
      raise exception 'El recorrido "%" no sale ese día', r.nombre using errcode = '22023';
    end if;
  end if;
  v_bonif := nullif(round(coalesce(public.num(p, 'bonif', 'Bonificación del pedido'), 0), 2), 0);
  if v_bonif < 0 or v_bonif >= 100 then raise exception 'La bonificación del pedido va de 0 a 99,99 %%' using errcode = '22023'; end if;
  for it in select value from jsonb_array_elements(case when jsonb_typeof(p -> 'items') = 'array' then p -> 'items' else '[]'::jsonb end) loop
    v_cant := round(public.num(it, 'cantidad', 'Cantidad'), 3);
    continue when v_cant is null or v_cant = 0;
    if v_cant < 0 then raise exception 'La cantidad no puede ser negativa' using errcode = '22023'; end if;
    select * into p_ from public.productos where id = nullif(it ->> 'producto_id', '')::bigint and negocio_id = v_neg and activo;
    if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
    v_gratis := coalesce((it ->> 'sin_cargo')::boolean, false);
    -- el precio de lista: el que tenía en el pedido, o el de hoy
    v_lista := coalesce((select (x ->> 'lista')::numeric from jsonb_array_elements(pr.items) x
      where (x ->> 'producto_id')::bigint = p_.id and x ? 'lista' limit 1), p_.precio);
    if v_gratis then
      v_precio := 0; v_base := null;
    else
      -- el precio: el que manda la app (con la bonificación), o queda fijo: el que ya tenía en el pedido, o el de hoy con el
      -- descuento del cliente
      v_precio := coalesce(round(public.num(it, 'precio', 'Precio'), 2), (select (x ->> 'precio')::numeric from jsonb_array_elements(pr.items) x
        where (x ->> 'producto_id')::bigint = p_.id and x ? 'precio' and not coalesce((x ->> 'sin_cargo')::boolean, false) limit 1),
        public.precio_cliente(p_.precio, v_cli));
      if v_precio < 0 then raise exception 'El precio de "%" no puede ser negativo', p_.nombre using errcode = '22023'; end if;
      v_base := case when v_bonif is not null then round(coalesce(public.num(it, 'base', 'Precio'), v_precio), 2) end;
    end if;
    if exists (select 1 from jsonb_array_elements(v_items) x where (x ->> 'producto_id')::bigint = p_.id and coalesce((x ->> 'sin_cargo')::boolean, false) = v_gratis) then
      v_items := (select jsonb_agg(case when (x ->> 'producto_id')::bigint = p_.id and coalesce((x ->> 'sin_cargo')::boolean, false) = v_gratis
        then jsonb_set(x, '{cantidad}', to_jsonb((x ->> 'cantidad')::numeric + v_cant)) else x end) from jsonb_array_elements(v_items) x);
    else
      v_items := v_items || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('producto_id', p_.id, 'cantidad', v_cant, 'precio', v_precio,
        'lista', v_lista, 'base', v_base, 'sin_cargo', case when v_gratis then true end)));
    end if;
  end loop;
  -- el tope del empleado: por producto, lo cobrado contra lo que valía sin bonificar (el precio del cliente, o lo que ya se
  -- cobraba por unidad si el producto ya estaba en el pedido)
  if not public.es_admin() then
    v_tope := public.tope_descuento(v_neg);
    for v_pid, v_cobra, v_unid in select (x ->> 'producto_id')::bigint, sum((x ->> 'cantidad')::numeric * (x ->> 'precio')::numeric), sum((x ->> 'cantidad')::numeric)
        from jsonb_array_elements(v_items) x group by 1 loop
      select sum((x ->> 'cantidad')::numeric * (x ->> 'precio')::numeric) / nullif(sum((x ->> 'cantidad')::numeric), 0) into v_ref
        from jsonb_array_elements(coalesce(pr.items, '[]'::jsonb)) x where (x ->> 'producto_id')::bigint = v_pid and x ? 'precio';
      select * into p_ from public.productos where id = v_pid;
      v_ref := coalesce(v_ref, public.precio_cliente(p_.precio, v_cli));
      if v_ref > 0 and v_cobra < v_unid * v_ref * (1 - v_tope / 100) - 0.01 then
        raise exception '%', format('La bonificación de "%s" es del %s%% y tu tope es %s%%: la tiene que dar el dueño', p_.nombre,
          trim_scale(round((1 - v_cobra / (v_unid * v_ref)) * 100, 1)), trim_scale(v_tope)) using errcode = '22023';
      end if;
    end loop;
  end if;
  if jsonb_array_length(v_items) = 0 then raise exception 'Poné qué lleva el pedido' using errcode = '22023'; end if;

  v_antes := pr.salida_id;
  if v_id is null then
    insert into public.pedidos_reparto (negocio_id, cliente_id, recorrido_id, fecha, items, nota, creado_por, clave, bonif)
      values (v_neg, v_cli, v_rec, v_fecha, v_items, nullif(left(btrim(coalesce(p ->> 'nota', '')), 300), ''), v_u, v_clave, v_bonif)
      returning * into pr;
  else
    update public.pedidos_reparto set recorrido_id = v_rec, fecha = v_fecha, items = v_items, bonif = v_bonif,
        nota = nullif(left(btrim(coalesce(p ->> 'nota', '')), 300), ''), estado = 'pendiente', salida_id = null
      where id = v_id returning * into pr;
    if v_antes is not null then perform public.rearmar_parada(v_antes, v_cli); end if;   -- sale de donde estaba y vuelve a entrar donde corresponda
  end if;
  -- si ya hay una salida abierta de ese recorrido para esa fecha (o hoy o después, si es "el próximo"), entra ya.
  -- "El primero que salga" espera a la próxima salida que se arme (o a un envío rápido que lo lleve).
  if v_rec is not null then
    select id into v_sal from public.salidas where recorrido_id = v_rec and estado = 'abierta'
      and (fecha = v_fecha or (v_fecha is null and fecha >= v_hoy)) order by fecha limit 1;
    if found then perform public.pedidos_a_salida(v_sal); end if;
  end if;
  return public.pedidos_reparto_json(pr.id);
end;
$$;

create or replace function public.crear_envio(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); v_id bigint; v_rep bigint; v_cli bigint;
  v_items jsonb := '[]'; it jsonb; v_cant numeric; v_ped bigint; v_carga jsonb := '[]';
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
  -- la carga para vender en la calle (venta en caliente)
  for it in select value from jsonb_array_elements(case when jsonb_typeof(p -> 'carga') = 'array' then p -> 'carga' else '[]'::jsonb end) loop
    v_cant := round(public.num(it, 'cantidad', 'Cantidad'), 3);
    continue when v_cant is null or v_cant = 0;
    if v_cant < 0 then raise exception 'La cantidad no puede ser negativa' using errcode = '22023'; end if;
    if not exists (select 1 from public.productos where id = nullif(it ->> 'producto_id', '')::bigint and negocio_id = v_neg and activo) then
      raise exception 'Producto no encontrado' using errcode = 'P0002';
    end if;
    v_carga := v_carga || jsonb_build_array(jsonb_build_object('producto_id', (it ->> 'producto_id')::bigint, 'cantidad', v_cant));
  end loop;
  if v_cli is null and jsonb_array_length(v_carga) = 0
     and coalesce(jsonb_array_length(case when jsonb_typeof(p -> 'pedidos') = 'array' then p -> 'pedidos' end), 0) = 0 then
    raise exception 'Elegí a quién se lo llevás o qué pedidos lleva el envío' using errcode = '22023';
  end if;

  insert into public.salidas (negocio_id, recorrido_id, fecha, repartidor_id, creado_por) values (v_neg, null, public.hoy_negocio(v_neg), v_rep, v_u)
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
  -- en el orden en que vinieron los pedidos (cada cliente, donde aparece su primer pedido)
  for v_ped in select pr.cliente_id from public.pedidos_reparto pr
      left join jsonb_array_elements_text(case when jsonb_typeof(p -> 'pedidos') = 'array' then p -> 'pedidos' else '[]'::jsonb end) with ordinality o(id, n)
        on o.id::bigint = pr.id
      where pr.salida_id = v_id and pr.estado = 'en_salida' and pr.cliente_id is distinct from v_cli
      group by pr.cliente_id order by min(o.n), pr.cliente_id loop
    insert into public.salida_paradas (negocio_id, salida_id, cliente_id, orden, pedido, items)
      values (v_neg, v_id, v_ped, coalesce((select max(orden) from public.salida_paradas where salida_id = v_id), 0) + 1, '[]', '[]');
  end loop;
  update public.salida_paradas set pedido = public.pedido_de_parada(v_id, cliente_id), items = public.pedido_de_parada(v_id, cliente_id)
    where salida_id = v_id;
  -- con carga: sube al vehículo lo de los pedidos más lo extra, y baja del stock del depósito
  if jsonb_array_length(v_carga) > 0 then
    update public.salidas set carga = (select jsonb_agg(jsonb_build_object('producto_id', pid, 'cantidad', cant) order by pid)
        from (select (x ->> 'producto_id')::bigint pid, sum((x ->> 'cantidad')::numeric) cant from (
          select x from public.salida_paradas pa, jsonb_array_elements(pa.pedido) x where pa.salida_id = v_id
          union all select x from jsonb_array_elements(v_carga) x) t group by 1) q)
      where id = v_id;
    perform public.mover_vehiculo(v_id, (select carga from public.salidas where id = v_id), -1, 'Carga al vehículo');
  end if;
  return public.salida(v_id);
end;
$$;

-- La columna ya no propone la fecha UTC: cada función pone la fecha del negocio
alter table public.salidas alter column fecha drop default;

revoke all on function public.salidas(integer), public.crear_salida(jsonb), public.guardar_pedido_reparto(jsonb), public.crear_envio(jsonb)
  from public, anon;
grant execute on function public.salidas(integer), public.crear_salida(jsonb), public.guardar_pedido_reparto(jsonb), public.crear_envio(jsonb)
  to authenticated;
