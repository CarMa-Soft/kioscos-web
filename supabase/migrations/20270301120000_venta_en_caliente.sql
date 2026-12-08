-- =====================================================================
-- Mayorista, etapa 4: venta en caliente. El vehículo sale con mercadería (además de los pedidos, o sin pedidos) y vende en
-- la calle a cualquiera: cobra y entrega en el momento.
--   - salidas.carga: lo que subió al vehículo [{producto_id, cantidad}] (los pedidos de la hoja de ruta más lo extra). Si
--     tiene carga, al salir el stock baja del depósito (movimiento "vehiculo": "Carga al vehículo").
--   - salida_ventas: las ventas en la calle (con cliente o sin), con su clave (las hechas sin señal no se suben dos veces).
--     vender_en_calle / anular_venta_calle.
--   - Al rendir: lo que volvió se cuenta (p.vuelve). La carga vuelve entera al stock ("Descarga del vehículo"), las entregas y
--     las ventas en la calle se registran como ventas (bajan el stock como cualquier venta) y la diferencia entre lo que debía
--     volver y lo que volvió queda como faltante (o sobrante) del vehículo. salidas.vuelve guarda lo contado.
--   - Anular una salida con carga devuelve la carga al stock (si no vendió nada).
-- =====================================================================
alter table public.salidas add column carga jsonb, add column vuelve jsonb;

create table public.salida_ventas (
  id bigint generated always as identity primary key,
  negocio_id uuid not null,
  salida_id bigint not null,
  clave uuid not null,
  cliente_id bigint,
  items jsonb not null,                    -- [{ producto_id, nombre, cantidad, precio, lista, sin_cargo? }]
  efectivo numeric(14, 2) not null default 0 check (efectivo >= 0),
  transferencia numeric(14, 2) not null default 0 check (transferencia >= 0),
  nota text check (length(nota) <= 300),
  creado timestamptz not null default now(),
  creado_por bigint not null,
  anulada boolean not null default false,
  venta_id bigint,                         -- al rendir
  unique (negocio_id, clave),
  foreign key (salida_id, negocio_id) references public.salidas (id, negocio_id) on delete cascade,
  foreign key (cliente_id, negocio_id) references public.clientes (id, negocio_id),
  foreign key (creado_por, negocio_id) references public.usuarios (id, negocio_id)
);
create index salida_ventas_salida on public.salida_ventas (salida_id);
alter table public.salida_ventas enable row level security;
revoke all on public.salida_ventas from anon, authenticated;

alter table public.movimientos_stock
  add column salida_id bigint,
  drop constraint movimientos_stock_tipo,
  add constraint movimientos_stock_tipo check (tipo in ('inicial', 'ajuste', 'venta', 'venta_anulada', 'devolucion', 'entrega',
    'compra', 'compra_anulada', 'devolucion_compra', 'entrada', 'salida', 'entrada_anulada', 'salida_anulada', 'recuento', 'recuento_anulado',
    'vehiculo')),
  add constraint movimientos_stock_salida foreign key (salida_id, negocio_id) references public.salidas (id, negocio_id);

-- Mueve el stock por el vehículo: p_signo -1 sube al vehículo, +1 vuelve. Lo anota en la ficha de stock.
create or replace function public.mover_vehiculo(p_salida_id bigint, p_items jsonb, p_signo integer, p_motivo text)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare s public.salidas; x record;
begin
  select * into s from public.salidas where id = p_salida_id;
  for x in select (i ->> 'producto_id')::bigint pid, sum((i ->> 'cantidad')::numeric) cant
      from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) i group by 1 loop
    continue when x.cant = 0;
    update public.productos set stock = stock + p_signo * x.cant where id = x.pid and negocio_id = s.negocio_id;
    insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, salida_id)
      values (s.negocio_id, x.pid, p_signo * x.cant, left(p_motivo || ' (hoja de ruta ' || s.id || ')', 160), public.requiere_usuario(), 'vehiculo', s.id);
  end loop;
end;
$$;
revoke all on function public.mover_vehiculo(bigint, jsonb, integer, text) from public, anon, authenticated;

-- Lo que vendió el vehículo por producto: entregas (paradas entregadas) y ventas en la calle
create or replace function public.vendido_vehiculo(p_salida_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(pid, cant), '{}'::jsonb) from (
    select (x ->> 'producto_id') pid, sum((x ->> 'cantidad')::numeric) cant from (
      select x from public.salida_paradas pa, jsonb_array_elements(pa.items) x where pa.salida_id = p_salida_id and pa.estado = 'entregado'
      union all
      select x from public.salida_ventas v, jsonb_array_elements(v.items) x where v.salida_id = p_salida_id and not v.anulada) t
    group by 1) q;
$$;
revoke all on function public.vendido_vehiculo(bigint) from public, anon, authenticated;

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
    'vehiculo', case when s.carga is not null then jsonb_build_object(
      'carga', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', (x ->> 'cantidad')::numeric) order by p.nombre), '[]'::jsonb)
        from jsonb_array_elements(s.carga) x join public.productos p on p.id = (x ->> 'producto_id')::bigint),
      'vuelve', s.vuelve,
      'ventas', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'clave', v.clave, 'cliente_id', v.cliente_id, 'cliente', c.nombre,
          'descuento', c.descuento, 'doc_tipo', c.doc_tipo, 'documento', c.documento, 'condicion_iva', c.condicion_iva, 'direccion', c.direccion,
          'localidad', c.localidad, 'items', v.items, 'efectivo', v.efectivo, 'transferencia', v.transferencia, 'importe', public.importe_parada(v.items),
          'nota', v.nota, 'creado', v.creado, 'por', public.nombre_usuario(v.creado_por), 'anulada', v.anulada, 'venta_id', v.venta_id) order by v.creado, v.id), '[]'::jsonb)
        from public.salida_ventas v left join public.clientes c on c.id = v.cliente_id where v.salida_id = s.id)) end,
    'paradas', coalesce((select jsonb_agg(jsonb_build_object('id', pa.id, 'orden', pa.orden, 'estado', pa.estado,
        'cliente_id', c.id, 'cliente', c.nombre, 'direccion', c.direccion, 'localidad', c.localidad,
        'doc_tipo', c.doc_tipo, 'documento', c.documento, 'condicion_iva', c.condicion_iva, 'lat', c.lat, 'lng', c.lng,
        'marcada_lat', pa.marcada_lat, 'marcada_lng', pa.marcada_lng, 'marcada_precision', pa.marcada_precision, 'telefono', c.telefono, 'notas_cliente', c.notas,
        'pedido', pa.pedido, 'items', pa.items, 'envases', pa.envases, 'efectivo', pa.efectivo, 'transferencia', pa.transferencia,
        'importe', public.importe_parada(pa.items), 'nota', pa.nota, 'marcada', pa.marcada, 'venta_id', pa.venta_id,
        'saldo', public.saldo_cliente(c.id), 'descuento', c.descuento,
        'pedidos', (select coalesce(jsonb_agg(jsonb_build_object('id', pr.id, 'numero', pr.numero, 'nota', pr.nota,
            'items', (select coalesce(jsonb_agg(jsonb_build_object('nombre', p.nombre, 'cantidad', (x ->> 'cantidad')::numeric)), '[]'::jsonb)
              from jsonb_array_elements(pr.items) x join public.productos p on p.id = (x ->> 'producto_id')::bigint)) order by pr.numero), '[]'::jsonb)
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
        'efectivo', (select coalesce(sum(efectivo), 0) from public.salida_paradas where salida_id = s.id)
          + (select coalesce(sum(efectivo), 0) from public.salida_ventas where salida_id = s.id and not anulada),
        'con_carga', s.carga is not null,
        'ventas_calle', (select count(*) from public.salida_ventas where salida_id = s.id and not anulada)) order by s.fecha desc, s.id desc)
      from public.salidas s left join public.recorridos r on r.id = s.recorrido_id
      where s.negocio_id = v_neg and s.estado <> 'anulada' and (s.fecha >= current_date - greatest(coalesce(p_dias, 7), 0) or s.estado = 'abierta')), '[]'::jsonb),
    'hoy', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'nombre', r.nombre, 'repartidor_id', r.repartidor_id,
        'salida_id', (select s.id from public.salidas s where s.recorrido_id = r.id and s.fecha = current_date and s.estado <> 'anulada'))
        order by lower(r.nombre))
      from public.recorridos r where r.negocio_id = v_neg and r.activo and v_hoy = any (r.dias)), '[]'::jsonb));
end;
$$;

create or replace function public.vender_en_calle(p_salida_id bigint, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); s public.salidas; pr public.productos;
  v_clave uuid := nullif(p ->> 'clave', '')::uuid; v_cli bigint := nullif(p ->> 'cliente_id', '')::bigint; it jsonb; v_items jsonb := '[]';
  v_cant numeric; v_precio numeric; v_gratis boolean; v_ef numeric; v_tr numeric; v_total numeric; v_tope numeric;
  v_pid bigint; v_cobra numeric; v_unid numeric;
begin
  perform public.requiere_modulo('reparto');
  if v_clave is null then raise exception 'Falta la clave de la venta' using errcode = '22023'; end if;
  select * into s from public.salidas where id = p_salida_id and negocio_id = v_neg for update;
  if not found then raise exception 'Salida no encontrada' using errcode = 'P0002'; end if;
  -- la misma venta mandada otra vez (sin señal, al reintentar): ya está
  if exists (select 1 from public.salida_ventas where negocio_id = v_neg and clave = v_clave) then return public.salida(s.id); end if;
  if s.estado <> 'abierta' then raise exception 'Esa hoja de ruta ya se rindió' using errcode = '22023'; end if;
  if s.carga is null then raise exception 'Esta salida no lleva carga para vender' using errcode = '22023'; end if;
  if v_cli is not null and not exists (select 1 from public.clientes where id = v_cli and negocio_id = v_neg and activo) then
    raise exception 'Cliente no encontrado' using errcode = 'P0002';
  end if;
  for it in select value from jsonb_array_elements(case when jsonb_typeof(p -> 'items') = 'array' then p -> 'items' else '[]'::jsonb end) loop
    v_cant := round(public.num(it, 'cantidad', 'Cantidad'), 3);
    continue when v_cant is null or v_cant = 0;
    if v_cant < 0 then raise exception 'La cantidad no puede ser negativa' using errcode = '22023'; end if;
    select * into pr from public.productos where id = nullif(it ->> 'producto_id', '')::bigint and negocio_id = v_neg;
    if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
    v_gratis := coalesce((it ->> 'sin_cargo')::boolean, false);
    v_precio := case when v_gratis then 0 else coalesce(round(public.num(it, 'precio', 'Precio'), 2), public.precio_cliente(pr.precio, v_cli)) end;
    if v_precio < 0 then raise exception 'El precio de "%" no puede ser negativo', pr.nombre using errcode = '22023'; end if;
    v_items := v_items || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('producto_id', pr.id, 'nombre', pr.nombre, 'cantidad', v_cant,
      'precio', v_precio, 'lista', pr.precio, 'sin_cargo', case when v_gratis then true end)));
  end loop;
  if jsonb_array_length(v_items) = 0 then raise exception 'Poné qué vendiste' using errcode = '22023'; end if;
  -- el tope del empleado, como en el pedido: lo bonificado sobre el precio del cliente, por producto
  if not public.es_admin() then
    v_tope := public.tope_descuento(v_neg);
    for v_pid, v_cobra, v_unid in select (x ->> 'producto_id')::bigint, sum((x ->> 'cantidad')::numeric * (x ->> 'precio')::numeric), sum((x ->> 'cantidad')::numeric)
        from jsonb_array_elements(v_items) x group by 1 loop
      select * into pr from public.productos where id = v_pid;
      if public.precio_cliente(pr.precio, v_cli) > 0 and v_cobra < v_unid * public.precio_cliente(pr.precio, v_cli) * (1 - v_tope / 100) - 0.01 then
        raise exception '%', format('La bonificación de "%s" pasa tu tope de %s%%: la tiene que dar el dueño', pr.nombre, trim_scale(v_tope)) using errcode = '22023';
      end if;
    end loop;
  end if;
  v_ef := coalesce(round(public.num(p, 'efectivo', 'Efectivo'), 2), 0);
  v_tr := coalesce(round(public.num(p, 'transferencia', 'Transferencia'), 2), 0);
  if v_ef < 0 or v_tr < 0 then raise exception 'Los importes no pueden ser negativos' using errcode = '22023'; end if;
  v_total := public.importe_parada(v_items);
  if v_cli is null and abs(v_ef + v_tr - v_total) > 0.004 then
    raise exception 'Sin cliente se cobra justo el total: para dejar algo a cuenta (o cobrar de más), elegí el cliente' using errcode = '22023';
  end if;
  insert into public.salida_ventas (negocio_id, salida_id, clave, cliente_id, items, efectivo, transferencia, nota, creado_por)
    values (v_neg, s.id, v_clave, v_cli, v_items, v_ef, v_tr, nullif(left(btrim(coalesce(p ->> 'nota', '')), 300), ''), v_u);
  return public.salida(s.id);
end;
$$;
revoke all on function public.vender_en_calle(bigint, jsonb) from public, anon;
grant execute on function public.vender_en_calle(bigint, jsonb) to authenticated;

create or replace function public.anular_venta_calle(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v public.salida_ventas;
begin
  perform public.requiere_usuario();
  perform public.requiere_modulo('reparto');
  select * into v from public.salida_ventas where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'Venta no encontrada' using errcode = 'P0002'; end if;
  if v.venta_id is not null or (select estado from public.salidas where id = v.salida_id) <> 'abierta' then
    raise exception 'La hoja de ruta ya se rindió: la venta se anula desde Ventas' using errcode = '22023';
  end if;
  update public.salida_ventas set anulada = true where id = v.id;
  return public.salida(v.salida_id);
end;
$$;
revoke all on function public.anular_venta_calle(bigint) from public, anon;
grant execute on function public.anular_venta_calle(bigint) to authenticated;

create or replace function public.rendir_salida(p_id bigint, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); s public.salidas; pa public.salida_paradas;
  v_items jsonb; v_cargos jsonb; v_total numeric; v_ef numeric; v_tr numeric; v_fiado numeric; v_pagos jsonb; v_extra numeric;
  v_promos bigint[]; r jsonb; v_ventas integer := 0; v_total_ventas numeric := 0; v_contado numeric; v_esperado numeric := 0;
  v_pendientes integer; vc public.salida_ventas; v_vuelve jsonb; v_falta jsonb := '[]'; fx record;
begin
  perform public.requiere_modulo('reparto');
  perform 1 from public.negocios where id = v_neg for update;
  select * into s from public.salidas where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'Salida no encontrada' using errcode = 'P0002'; end if;
  if s.estado <> 'abierta' then raise exception 'Esta salida ya se rindió' using errcode = '22023'; end if;
  select count(*) into v_pendientes from public.salida_paradas where salida_id = s.id and estado = 'pendiente';
  if v_pendientes > 0 then
    raise exception 'Quedan % parada(s) sin marcar: el repartidor tiene que marcarlas (entregado, no estaba o no quiso)', v_pendientes using errcode = '22023';
  end if;
  v_contado := round(public.num(p, 'efectivo_contado', 'Efectivo que entregó'), 2);
  if v_contado is null or v_contado < 0 then raise exception 'Poné el efectivo que entregó el repartidor' using errcode = '22023'; end if;
  perform public.requiere_turno();
  if exists (select 1 from public.salida_paradas where salida_id = s.id and estado = 'entregado' and transferencia > 0)
     and not ('Transferencia' = any (public.formas_pago(v_neg))) then
    raise exception 'Hay cobros por transferencia: agregá la forma de pago "Transferencia" en Ajustes para poder rendir' using errcode = '22023';
  end if;
  -- con carga: lo que volvió en el vehículo (contado). La carga vuelve entera al stock y las ventas la descuentan; lo que no
  -- volvió y no se vendió queda como faltante.
  if s.carga is not null then
    if coalesce(jsonb_typeof(p -> 'vuelve'), '') <> 'array' then
      raise exception 'Contá lo que volvió en el vehículo (las hojas de ruta con carga se rinden de a una)' using errcode = '22023';
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('producto_id', pid, 'cantidad', cant)), '[]'::jsonb) into v_vuelve
      from (select (i ->> 'producto_id')::bigint pid, sum(round(public.num(i, 'cantidad', 'Lo que volvió'), 3)) cant
        from jsonb_array_elements(p -> 'vuelve') i group by 1) q where cant <> 0;
    if exists (select 1 from jsonb_array_elements(v_vuelve) i where (i ->> 'cantidad')::numeric < 0) then
      raise exception 'Lo que volvió no puede ser negativo' using errcode = '22023';
    end if;
    perform public.mover_vehiculo(s.id, s.carga, 1, 'Descarga del vehículo al rendir');
  end if;
  -- se cobró lo que dice la hoja: sin promociones automáticas
  v_promos := coalesce((select array_agg(id) from public.promociones where negocio_id = v_neg), '{}');

  for pa in select * from public.salida_paradas where salida_id = s.id and estado = 'entregado' and venta_id is null order by orden, id loop
    v_items := coalesce((select jsonb_agg(jsonb_build_object('producto_id', (x ->> 'producto_id')::bigint, 'cantidad', (x ->> 'cantidad')::numeric,
        'precio', (x ->> 'precio')::numeric)) from jsonb_array_elements(pa.items) x where (x ->> 'cantidad')::numeric > 0), '[]'::jsonb);
    v_cargos := public.cargos_envases_parada(pa.cliente_id, pa.envases);
    v_total := public.importe_parada(pa.items) + coalesce((select sum((x ->> 'importe')::numeric) from jsonb_array_elements(v_cargos) x), 0);
    v_esperado := v_esperado + pa.efectivo;
    -- lo cobrado va primero a esta entrega (efectivo, después transferencia); lo que falta, a cuenta; lo que sobra, a su cuenta
    v_ef := least(pa.efectivo, v_total);
    v_tr := least(pa.transferencia, v_total - v_ef);
    v_fiado := v_total - v_ef - v_tr;
    v_pagos := '[]';
    if v_ef > 0 then v_pagos := v_pagos || jsonb_build_array(jsonb_build_object('forma', 'Efectivo', 'base', v_ef)); end if;
    if v_tr > 0 then v_pagos := v_pagos || jsonb_build_array(jsonb_build_object('forma', 'Transferencia', 'base', v_tr)); end if;
    if v_fiado > 0 then v_pagos := v_pagos || jsonb_build_array(jsonb_build_object('forma', 'Fiado', 'base', v_fiado)); end if;
    if jsonb_array_length(v_items) + jsonb_array_length(v_cargos) > 0 then
      begin
        r := public.registrar_venta(pa.clave, v_items || v_cargos, v_pagos, p_cliente_id => pa.cliente_id, p_forzar_limite => true,
          p_sin_promos => v_promos, p_envases => case when jsonb_array_length(pa.envases) > 0 then pa.envases end);
      exception when others then
        raise exception '% (cliente: %)', sqlerrm, (select nombre from public.clientes where id = pa.cliente_id) using errcode = sqlstate;
      end;
      update public.salida_paradas set venta_id = (r ->> 'id')::bigint where id = pa.id;
      v_ventas := v_ventas + 1; v_total_ventas := v_total_ventas + (r ->> 'total')::numeric;
    end if;
    -- cobró de más: pago a la cuenta del cliente (deudas anteriores)
    v_extra := (pa.efectivo - v_ef) + (pa.transferencia - v_tr);
    if pa.efectivo - v_ef > 0 then
      perform public.cobrar_cliente(pa.cliente_id, pa.efectivo - v_ef, 'Efectivo', 'Cobro en el reparto');
    end if;
    if pa.transferencia - v_tr > 0 then
      perform public.cobrar_cliente(pa.cliente_id, pa.transferencia - v_tr, 'Transferencia', 'Cobro en el reparto');
    end if;
  end loop;

  -- las ventas en la calle: cada una, una venta (con su cliente o sin)
  for vc in select * from public.salida_ventas where salida_id = s.id and not anulada and venta_id is null order by creado, id loop
    v_items := (select jsonb_agg(jsonb_build_object('producto_id', (x ->> 'producto_id')::bigint, 'cantidad', (x ->> 'cantidad')::numeric,
        'precio', (x ->> 'precio')::numeric)) from jsonb_array_elements(vc.items) x where (x ->> 'cantidad')::numeric > 0);
    v_total := public.importe_parada(vc.items);
    v_esperado := v_esperado + vc.efectivo;
    v_ef := least(vc.efectivo, v_total);
    v_tr := least(vc.transferencia, v_total - v_ef);
    v_fiado := v_total - v_ef - v_tr;
    v_pagos := '[]';
    if v_ef > 0 then v_pagos := v_pagos || jsonb_build_array(jsonb_build_object('forma', 'Efectivo', 'base', v_ef)); end if;
    if v_tr > 0 then v_pagos := v_pagos || jsonb_build_array(jsonb_build_object('forma', 'Transferencia', 'base', v_tr)); end if;
    if v_fiado > 0 then v_pagos := v_pagos || jsonb_build_array(jsonb_build_object('forma', 'Fiado', 'base', v_fiado)); end if;
    begin
      r := public.registrar_venta(vc.clave, v_items, v_pagos, p_cliente_id => vc.cliente_id, p_forzar_limite => true, p_sin_promos => v_promos);
    exception when others then
      raise exception '% (venta en la calle%)', sqlerrm, coalesce(': ' || (select nombre from public.clientes where id = vc.cliente_id), '') using errcode = sqlstate;
    end;
    update public.salida_ventas set venta_id = (r ->> 'id')::bigint where id = vc.id;
    v_ventas := v_ventas + 1; v_total_ventas := v_total_ventas + (r ->> 'total')::numeric;
    if vc.cliente_id is not null and vc.efectivo - v_ef > 0 then
      perform public.cobrar_cliente(vc.cliente_id, vc.efectivo - v_ef, 'Efectivo', 'Cobro en el reparto');
    end if;
    if vc.cliente_id is not null and vc.transferencia - v_tr > 0 then
      perform public.cobrar_cliente(vc.cliente_id, vc.transferencia - v_tr, 'Transferencia', 'Cobro en el reparto');
    end if;
  end loop;
  -- el faltante (o sobrante) del vehículo: lo que subió, menos lo vendido, menos lo que volvió
  if s.carga is not null then
    for fx in select q.pid, sum(q.cant) falta from (
        select (i ->> 'producto_id')::bigint pid, (i ->> 'cantidad')::numeric cant from jsonb_array_elements(s.carga) i
        union all select key::bigint, -value::text::numeric from jsonb_each(public.vendido_vehiculo(s.id))
        union all select (i ->> 'producto_id')::bigint, -(i ->> 'cantidad')::numeric from jsonb_array_elements(v_vuelve) i) q
      group by q.pid having sum(q.cant) <> 0 loop
      perform public.mover_vehiculo(s.id, jsonb_build_array(jsonb_build_object('producto_id', fx.pid, 'cantidad', abs(fx.falta))),
        case when fx.falta > 0 then -1 else 1 end, case when fx.falta > 0 then 'Faltante del vehículo' else 'Sobrante del vehículo' end);
      v_falta := v_falta || jsonb_build_array(jsonb_build_object('producto_id', fx.pid, 'nombre', (select nombre from public.productos where id = fx.pid), 'cantidad', fx.falta));
    end loop;
  end if;

  update public.salidas set estado = 'rendida', rendida = now(), rendida_por = v_u, efectivo_contado = v_contado, vuelve = v_vuelve,
      notas = nullif(left(btrim(coalesce(p ->> 'notas', '')), 500), '')
    where id = s.id;
  return jsonb_build_object('salida', public.salida(s.id), 'ventas', v_ventas, 'total_ventas', v_total_ventas,
    'efectivo_esperado', v_esperado, 'efectivo_contado', v_contado, 'diferencia', v_contado - v_esperado, 'faltantes', v_falta);
end;
$$;

create or replace function public.anular_salida(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); s public.salidas;
begin
  perform public.requiere_modulo('reparto');
  perform public.requiere_admin();
  select * into s from public.salidas where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'Salida no encontrada' using errcode = 'P0002'; end if;
  if s.estado <> 'abierta' then raise exception 'Solo se anula una salida sin rendir' using errcode = '22023'; end if;
  if exists (select 1 from public.salida_paradas where salida_id = s.id and estado = 'entregado') then
    raise exception 'La salida tiene entregas: para no perderlas, rendila' using errcode = '22023';
  end if;
  if exists (select 1 from public.salida_ventas where salida_id = s.id and not anulada) then
    raise exception 'La salida tiene ventas en la calle: para no perderlas, rendila' using errcode = '22023';
  end if;
  update public.salidas set estado = 'anulada' where id = s.id;
  if s.carga is not null then perform public.mover_vehiculo(s.id, s.carga, 1, 'Salida anulada: vuelve la carga'); end if;
  return jsonb_build_object('id', s.id, 'estado', 'anulada');
end;
$$;

create or replace function public.ficha_stock(p_producto_id bigint, p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); r public.productos;
  v_tz text; v_ini timestamptz; v_fin timestamptz; v_final numeric; v_periodo numeric; v_n integer; v_movs jsonb;
begin
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Rango de fechas inválido' using errcode = '22023'; end if;
  if p_hasta - p_desde > 3660 then raise exception 'Elegí un período de hasta 10 años' using errcode = '22023'; end if;
  select * into r from public.productos where id = p_producto_id and negocio_id = v_neg;
  if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
  v_tz := public.zona_horaria(v_neg);
  v_ini := p_desde::timestamp at time zone v_tz;
  v_fin := (p_hasta + 1)::timestamp at time zone v_tz;
  -- el stock al terminar el período: el de ahora menos lo que se movió después
  v_final := r.stock - coalesce((select sum(cantidad) from public.movimientos_stock where producto_id = r.id and fecha >= v_fin), 0);
  select coalesce(sum(cantidad), 0), count(*) into v_periodo, v_n
    from public.movimientos_stock where producto_id = r.id and fecha >= v_ini and fecha < v_fin;
  select coalesce(jsonb_agg(x order by x.fecha, x.id), '[]'::jsonb) into v_movs from (
    -- la devolución lleva también su venta, y la devolución a proveedor su compra (para abrirlas desde la ficha)
    select m.id, m.fecha, m.tipo, m.cantidad, coalesce(m.venta_id, d.venta_id) as venta_id, coalesce(m.compra_id, dc.compra_id) as compra_id,
      m.devolucion_id, m.devolucion_compra_id, m.remito_id, m.recuento_id,
      v_final - v_periodo + sum(m.cantidad) over (order by m.fecha, m.id) as stock,
      u.nombre as usuario,
      case
        when m.venta_id is not null then '#' || v.numero
        when m.devolucion_id is not null then public.etiqueta_devolucion(d.numero)
        when m.compra_id is not null then coalesce(nullif(c.comprobante, ''), nullif('Remito ' || c.remito, 'Remito '))
        when m.devolucion_compra_id is not null then 'DP-' || lpad(dc.numero::text, 4, '0')
        when m.remito_id is not null then public.etiqueta_remito(re.tipo, re.numero)
        when m.recuento_id is not null then public.etiqueta_recuento(rc.numero)
      end as numero,
      case
        when m.venta_id is not null or m.devolucion_id is not null then cl.nombre
        when m.compra_id is not null or m.devolucion_compra_id is not null then pv.nombre
      end as tercero,
      case
        when m.tipo in ('ajuste', 'vehiculo') then m.motivo
        when m.remito_id is not null then re.motivo
        when m.recuento_id is not null then rc.motivo
        when m.devolucion_id is not null then d.motivo
        when m.devolucion_compra_id is not null then dc.motivo
      end as detalle
    from public.movimientos_stock m
    left join public.usuarios u on u.id = m.usuario_id
    left join public.devoluciones d on d.id = m.devolucion_id
    left join public.ventas v on v.id = coalesce(m.venta_id, d.venta_id)
    left join public.clientes cl on cl.id = v.cliente_id
    left join public.devoluciones_compra dc on dc.id = m.devolucion_compra_id
    left join public.compras c on c.id = coalesce(m.compra_id, dc.compra_id)
    left join public.proveedores pv on pv.id = c.proveedor_id
    left join public.remitos re on re.id = m.remito_id
    left join public.recuentos rc on rc.id = m.recuento_id
    where m.producto_id = r.id and m.fecha >= v_ini and m.fecha < v_fin
    order by m.fecha, m.id
    limit 3000
  ) x;
  return jsonb_build_object(
    'producto', jsonb_build_object('id', r.id, 'nombre', r.nombre, 'codigo', r.codigo, 'por_peso', r.por_peso, 'stock', r.stock,
      'stock_min', r.stock_min, 'activo', r.activo),
    'desde', p_desde, 'hasta', p_hasta,
    'inicial', v_final - v_periodo, 'final', v_final,
    'entradas', coalesce((select sum(cantidad) from public.movimientos_stock where producto_id = r.id and fecha >= v_ini and fecha < v_fin and cantidad > 0), 0),
    'salidas', coalesce((select -sum(cantidad) from public.movimientos_stock where producto_id = r.id and fecha >= v_ini and fecha < v_fin and cantidad < 0), 0),
    'cantidad', v_n, 'movimientos', v_movs);
end;
$$;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 75, 'hora', now());
$$;
