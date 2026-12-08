-- =====================================================================
-- Bonificaciones al levantar el pedido (Reparto → "+ Pedido"), además del descuento fijo del cliente:
--   - Por renglón: un % de descuento o un precio pactado (la app manda el precio final del renglón).
--   - Unidades sin cargo ("12 + 1"): un renglón aparte del mismo producto con sin_cargo = true y precio 0.
--   - Del pedido entero: pedidos_reparto.bonif (%). La app ya lo aplica en el precio de cada renglón (y manda en "base" el
--     precio antes de esa bonificación); la columna queda para mostrarlo.
--   Cada renglón guarda además "lista" (el precio de lista del producto al tomar el pedido) para que la nota de pedido y el
--   remito muestren lo descontado. Todo lo demás (hoja de ruta, rendición, venta) sigue con el precio final del renglón.
--   - Tope del empleado: lo que bonifica por encima del precio del cliente (por producto, contando lo sin cargo) no puede
--     pasar tope_descuento (el mismo de Vender); más que eso, el dueño. Lo que ya tenía el pedido no se vuelve a controlar:
--     la referencia de un producto que ya estaba es lo que se cobraba por unidad.
--   - pedido_de_parada separa lo sin cargo y lleva "lista"; marcar_parada conserva "lista" y "sin_cargo" de lo que manda la
--     app al entregar.
-- =====================================================================
alter table public.pedidos_reparto add column bonif numeric(5,2) check (bonif > 0 and bonif < 100);

create or replace function public.guardar_pedido_reparto(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); pr public.pedidos_reparto; r public.recorridos;
  v_id bigint := nullif(p ->> 'id', '')::bigint; v_cli bigint := nullif(p ->> 'cliente_id', '')::bigint; v_rec bigint := nullif(p ->> 'recorrido_id', '')::bigint;
  v_fecha date := nullif(p ->> 'fecha', '')::date; it jsonb; v_primero boolean := coalesce((p ->> 'primero')::boolean, false); v_items jsonb := '[]'; v_cant numeric; v_antes bigint; v_sal bigint;
  v_clave uuid := nullif(p ->> 'clave', '')::uuid; v_precio numeric; p_ public.productos;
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
    if v_fecha < current_date then raise exception 'La fecha ya pasó' using errcode = '22023'; end if;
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
      and (fecha = v_fecha or (v_fecha is null and fecha >= current_date)) order by fecha limit 1;
    if found then perform public.pedidos_a_salida(v_sal); end if;
  end if;
  return public.pedidos_reparto_json(pr.id);
end;
$$;

create or replace function public.sumar_pedido_a_salida(p_salida_id bigint, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); s public.salidas; v_cli bigint := nullif(p ->> 'cliente_id', '')::bigint; v_ped bigint;
begin
  perform public.requiere_modulo('reparto');
  perform public.requiere_usuario();
  select * into s from public.salidas where id = p_salida_id and negocio_id = v_neg for update;
  if not found then raise exception 'Salida no encontrada' using errcode = 'P0002'; end if;
  if s.estado <> 'abierta' then raise exception 'Esa hoja de ruta ya se rindió' using errcode = '22023'; end if;
  if exists (select 1 from public.salida_paradas where salida_id = s.id and cliente_id = v_cli and estado <> 'pendiente') then
    raise exception 'El repartidor ya pasó por ese cliente en esta hoja de ruta: anotalo para el próximo reparto' using errcode = '22023';
  end if;
  v_ped := (public.guardar_pedido_reparto(jsonb_build_object('cliente_id', v_cli, 'primero', true, 'items', p -> 'items', 'nota', p ->> 'nota', 'bonif', p -> 'bonif')) ->> 'id')::bigint;
  update public.pedidos_reparto set estado = 'en_salida', salida_id = s.id where id = v_ped;
  if not exists (select 1 from public.salida_paradas where salida_id = s.id and cliente_id = v_cli) then
    insert into public.salida_paradas (negocio_id, salida_id, cliente_id, orden, pedido, items)
      values (v_neg, s.id, v_cli, coalesce((select max(orden) from public.salida_paradas where salida_id = s.id), 0) + 1, '[]', '[]');
  end if;
  perform public.rearmar_parada(s.id, v_cli);
  return public.salida(s.id);
end;
$$;

create or replace function public.pedidos_reparto_json(p_id bigint default null, p_cliente_id bigint default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  with q as (
    select jsonb_build_object('id', pr.id, 'numero', pr.numero, 'cliente_id', pr.cliente_id, 'cliente', c.nombre, 'direccion', c.direccion,
        'localidad', c.localidad, 'telefono', c.telefono, 'descuento', c.descuento, 'bonif', pr.bonif,
        'recorrido_id', pr.recorrido_id, 'recorrido', coalesce(r.nombre, 'el primero que salga'), 'primero', pr.recorrido_id is null, 'fecha', pr.fecha, 'nota', pr.nota, 'estado', pr.estado, 'salida_id', pr.salida_id,
        'parada', case when pr.estado = 'en_salida' then sp.estado end,
        'creado', pr.creado, 'por', public.nombre_usuario(pr.creado_por),
        'items', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'codigo', p.codigo, 'cantidad', (x ->> 'cantidad')::numeric,
            'bulto', p.unidades_bulto, 'precio', coalesce((x ->> 'precio')::numeric, public.precio_cliente(p.precio, pr.cliente_id)),
            'lista', (x ->> 'lista')::numeric, 'base', (x ->> 'base')::numeric, 'sin_cargo', coalesce((x ->> 'sin_cargo')::boolean, false))
            order by p.nombre, coalesce((x ->> 'sin_cargo')::boolean, false)), '[]'::jsonb)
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

create or replace function public.pedido_de_parada(p_salida_id bigint, p_cliente_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  with lineas as (
    select f.producto_id, f.cantidad, null::numeric as precio, null::numeric as lista, false as gratis from public.pedidos_fijos f
      join public.salidas s on s.id = p_salida_id
      join public.recorrido_clientes rc on rc.recorrido_id = s.recorrido_id and rc.cliente_id = f.cliente_id
      where f.cliente_id = p_cliente_id
    union all
    select (x ->> 'producto_id')::bigint, (x ->> 'cantidad')::numeric, (x ->> 'precio')::numeric, (x ->> 'lista')::numeric,
        coalesce((x ->> 'sin_cargo')::boolean, false)
      from public.pedidos_reparto pr, jsonb_array_elements(pr.items) x
      where pr.salida_id = p_salida_id and pr.cliente_id = p_cliente_id and pr.estado = 'en_salida'
  )
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', l.cant,
      'precio', case when l.gratis then 0 else coalesce(l.precio, public.precio_cliente(p.precio, p_cliente_id)) end,
      'lista', coalesce(l.lista, p.precio), 'sin_cargo', case when l.gratis then true end)) order by p.nombre, l.gratis), '[]'::jsonb)
    from (select producto_id, gratis, sum(cantidad) cant, max(precio) precio, max(lista) lista from lineas group by producto_id, gratis) l
    join public.productos p on p.id = l.producto_id where p.activo;
$$;

create or replace function public.marcar_parada(p_id bigint, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); pa public.salida_paradas; s public.salidas;
  v_estado text := coalesce(nullif(p ->> 'estado', ''), 'entregado'); it jsonb; pr public.productos; v_items jsonb := '[]';
  v_env jsonb := '[]'; e jsonb; v_cant numeric; v_precio numeric; v_ef numeric; v_tr numeric;
  v_lat numeric; v_lng numeric; v_prec integer;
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
      if coalesce((it ->> 'sin_cargo')::boolean, false) then v_precio := 0; end if;
      v_items := v_items || jsonb_build_array(jsonb_build_object('producto_id', pr.id, 'nombre', pr.nombre, 'cantidad', v_cant, 'precio', v_precio)
        || jsonb_strip_nulls(jsonb_build_object('lista', round(public.num(it, 'lista', 'Precio de lista'), 2),
          'sin_cargo', case when coalesce((it ->> 'sin_cargo')::boolean, false) then true end)));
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
  -- dónde estaba el celular al marcar (si el repartidor dio permiso): solo como referencia
  begin
    v_lat := round((p -> 'ubicacion' ->> 'lat')::numeric, 6); v_lng := round((p -> 'ubicacion' ->> 'lng')::numeric, 6);
    v_prec := round((p -> 'ubicacion' ->> 'precision')::numeric)::integer;
  exception when others then v_lat := null; v_lng := null; v_prec := null;
  end;
  if v_lat is null or v_lng is null or abs(v_lat) > 90 or abs(v_lng) > 180 or v_estado = 'pendiente' then v_lat := null; v_lng := null; v_prec := null; end if;
  update public.salida_paradas set marcada_lat = v_lat, marcada_lng = v_lng, marcada_precision = v_prec where id = pa.id;
  update public.salida_paradas set estado = v_estado, items = v_items, envases = case when v_estado = 'entregado' then v_env else '[]' end,
      efectivo = v_ef, transferencia = v_tr, nota = nullif(left(btrim(coalesce(p ->> 'nota', '')), 300), ''),
      marcada = case when v_estado = 'pendiente' then null else now() end, marcada_por = case when v_estado = 'pendiente' then null else v_u end
    where id = pa.id;
  return jsonb_build_object('id', pa.id, 'estado', v_estado, 'importe', public.importe_parada(v_items));
end;
$$;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 74, 'hora', now());
$$;
