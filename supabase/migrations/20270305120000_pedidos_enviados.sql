-- =====================================================================
-- Pedidos a proveedores enviados (recepción de mercadería, etapa 2): el pedido que se mandó queda guardado con lo que tiene que
-- llegar. Una compra o una recepción se puede vincular (o no) a un pedido del mismo proveedor; lo recibido se calcula siempre de
-- las compras vinculadas, así corregir o anular una compra se refleja solo. Lo que falta de un pedido abierto está "en camino":
-- pedidos() no lo vuelve a proponer.
-- =====================================================================
create table public.pedidos_compra (
  id bigint generated always as identity primary key,
  negocio_id uuid not null references public.negocios (id) on delete cascade,
  numero integer not null,
  clave uuid not null,
  proveedor_id bigint not null,
  fecha timestamptz not null default now(),
  usuario_id bigint not null,
  notas text,
  estado text not null default 'abierto' check (estado in ('abierto', 'cerrado', 'anulado')),   -- cerrado: lo que falta no va a venir
  estado_fecha timestamptz,
  estado_por bigint,
  unique (id, negocio_id), unique (negocio_id, numero), unique (negocio_id, clave),
  foreign key (proveedor_id, negocio_id) references public.proveedores (id, negocio_id),
  foreign key (usuario_id, negocio_id) references public.usuarios (id, negocio_id),
  foreign key (estado_por, negocio_id) references public.usuarios (id, negocio_id)
);
create index pedidos_compra_proveedor on public.pedidos_compra (proveedor_id, estado);
create table public.pedido_compra_items (
  id bigint generated always as identity primary key,
  negocio_id uuid not null,
  pedido_id bigint not null,
  producto_id bigint not null,
  nombre text not null,
  cantidad numeric(14, 3) not null check (cantidad > 0),
  costo numeric(14, 2) not null default 0,   -- el de referencia al pedir
  unique (pedido_id, producto_id),
  foreign key (pedido_id, negocio_id) references public.pedidos_compra (id, negocio_id) on delete cascade,
  foreign key (producto_id, negocio_id) references public.productos (id, negocio_id)
);
create index pedido_compra_items_producto on public.pedido_compra_items (producto_id);
alter table public.pedidos_compra enable row level security;
alter table public.pedido_compra_items enable row level security;
revoke all on public.pedidos_compra, public.pedido_compra_items from anon, authenticated;

alter table public.compras add column pedido_id bigint,
  add constraint compras_pedido foreign key (pedido_id, negocio_id) references public.pedidos_compra (id, negocio_id);
create index compras_pedido on public.compras (pedido_id) where pedido_id is not null;

-- Pedido, recibido (bien) y lo que falta, por producto
create or replace function public.renglones_pedido_compra(p_id bigint)
returns table (item_id bigint, producto_id bigint, nombre text, cantidad numeric, costo numeric, recibido numeric, falta numeric)
language sql stable security definer set search_path = '' as $$
  select i.id, i.producto_id, i.nombre, i.cantidad, i.costo, coalesce(r.cant, 0), greatest(i.cantidad - coalesce(r.cant, 0), 0)
  from public.pedido_compra_items i
    left join (select ci.producto_id, sum(ci.cantidad) cant from public.compra_items ci join public.compras c on c.id = ci.compra_id
               where c.pedido_id = p_id and not c.anulada group by 1) r on r.producto_id = i.producto_id
  where i.pedido_id = p_id;
$$;

-- abierto (se espera algo), completo (llegó todo), cerrado o anulado
create or replace function public.estado_pedido_compra(p_id bigint)
returns text language sql stable security definer set search_path = '' as $$
  select case when p.estado <> 'abierto' then p.estado
              when exists (select 1 from public.renglones_pedido_compra(p.id) r where r.falta > 0) then 'abierto' else 'completo' end
  from public.pedidos_compra p where p.id = p_id;
$$;

create or replace function public.en_camino(p_neg uuid)
returns table (producto_id bigint, cantidad numeric) language sql stable security definer set search_path = '' as $$
  select r.producto_id, sum(r.falta) from public.pedidos_compra p cross join lateral public.renglones_pedido_compra(p.id) r
  where p.negocio_id = p_neg and p.estado = 'abierto' and r.falta > 0 group by 1;
$$;

create or replace function public.pedido_compra_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'numero', p.numero, 'fecha', p.fecha, 'usuario', public.nombre_usuario(p.usuario_id), 'notas', p.notas,
    'proveedor_id', p.proveedor_id, 'proveedor', pr.nombre, 'telefono', pr.telefono, 'estado', public.estado_pedido_compra(p.id),
    'estado_fecha', p.estado_fecha, 'estado_por', case when p.estado_por is not null then public.nombre_usuario(p.estado_por) end,
    'items', coalesce((select jsonb_agg(jsonb_build_object('producto_id', r.producto_id, 'nombre', r.nombre, 'cantidad', r.cantidad, 'costo', r.costo,
        'recibido', r.recibido, 'falta', r.falta, 'por_peso', x.por_peso, 'codigo', x.codigo, 'codigo_proveedor', pp.codigo_proveedor) order by r.item_id)
      from public.renglones_pedido_compra(p.id) r join public.productos x on x.id = r.producto_id
        left join public.producto_proveedores pp on pp.producto_id = r.producto_id and pp.proveedor_id = p.proveedor_id), '[]'::jsonb),
    'sin_pedir', coalesce((select jsonb_agg(jsonb_build_object('producto_id', e.producto_id, 'nombre', e.nombre, 'cantidad', e.cant) order by e.nombre)
      from (select ci.producto_id, min(ci.nombre) nombre, sum(ci.cantidad) cant from public.compra_items ci join public.compras c on c.id = ci.compra_id
            where c.pedido_id = p.id and not c.anulada and not exists (select 1 from public.pedido_compra_items i where i.pedido_id = p.id and i.producto_id = ci.producto_id)
            group by 1) e), '[]'::jsonb),
    'compras', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'fecha', c.fecha, 'remito', c.remito, 'comprobante', c.comprobante,
        'usuario', public.nombre_usuario(c.usuario_id)) order by c.id) from public.compras c where c.pedido_id = p.id and not c.anulada), '[]'::jsonb))
  from public.pedidos_compra p join public.proveedores pr on pr.id = p.proveedor_id where p.id = p_id;
$$;

-- Los que se esperan y los terminados de los últimos 60 días
create or replace function public.pedidos_enviados()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_admin();
  return coalesce((select jsonb_agg(public.pedido_compra_json(x.id) order by x.id desc)
    from (select id from public.pedidos_compra where negocio_id = v_neg and (estado = 'abierto' or fecha > now() - interval '60 days') order by id desc limit 200) x), '[]'::jsonb);
end;
$$;

create or replace function public.pedido_enviado(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.requiere_admin();
  if not exists (select 1 from public.pedidos_compra where id = p_id and negocio_id = public.requiere_negocio()) then raise exception 'Pedido no encontrado' using errcode = 'P0002'; end if;
  return public.pedido_compra_json(p_id);
end;
$$;

-- p: {clave, proveedor_id, notas, items: [{producto_id, cantidad}]}
create or replace function public.enviar_pedido(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); r public.proveedores; x public.productos; it record; v_id bigint; v_clave uuid;
begin
  perform 1 from public.negocios where id = v_neg for update;
  begin v_clave := nullif(p ->> 'clave', '')::uuid; exception when others then raise exception 'Clave inválida' using errcode = '22023'; end;
  if v_clave is null then raise exception 'Falta la clave del pedido' using errcode = '22023'; end if;
  select id into v_id from public.pedidos_compra where negocio_id = v_neg and clave = v_clave;
  if found then return public.pedido_compra_json(v_id); end if;
  if nullif(p ->> 'proveedor_id', '') is null then raise exception 'Elegí el proveedor' using errcode = '22023'; end if;
  r := public.requiere_proveedor((p ->> 'proveedor_id')::bigint);
  if jsonb_typeof(p -> 'items') is distinct from 'array' or jsonb_array_length(p -> 'items') = 0 then raise exception 'El pedido no tiene productos' using errcode = '22023'; end if;
  insert into public.pedidos_compra (negocio_id, numero, clave, proveedor_id, usuario_id, notas)
    values (v_neg, coalesce((select max(numero) from public.pedidos_compra where negocio_id = v_neg), 0) + 1, v_clave, r.id, v_u, nullif(left(btrim(coalesce(p ->> 'notas', '')), 300), ''))
    returning id into v_id;
  for it in select nullif(i ->> 'producto_id', '')::bigint pid, round(sum(public.num(i, 'cantidad', 'Cantidad')), 3) cant, min(coalesce(public.num(i, 'cantidad', 'Cantidad'), 0)) menor, min(o) o
            from jsonb_array_elements(p -> 'items') with ordinality e(i, o) group by 1 order by 4 loop
    select * into x from public.productos where id = it.pid and negocio_id = v_neg;
    if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
    if it.menor <= 0 then raise exception 'Revisá la cantidad de %', x.nombre using errcode = '22023'; end if;
    insert into public.pedido_compra_items (negocio_id, pedido_id, producto_id, nombre, cantidad, costo)
      values (v_neg, v_id, x.id, x.nombre, it.cant, coalesce((select ultimo_costo from public.producto_proveedores where producto_id = x.id and proveedor_id = r.id), x.costo, 0));
    delete from public.pedido_items where producto_id = x.id;   -- la cantidad que se había puesto a mano ya se pidió
  end loop;
  return public.pedido_compra_json(v_id);
end;
$$;

-- cerrado: lo que falta no va a venir · anulado: no se mandó (sin nada recibido) · abierto: se vuelve a esperar
create or replace function public.estado_pedido_enviado(p_id bigint, p_estado text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); r public.pedidos_compra;
begin
  if p_estado is null or p_estado not in ('abierto', 'cerrado', 'anulado') then raise exception 'Estado inválido' using errcode = '22023'; end if;
  perform 1 from public.negocios where id = v_neg for update;
  select * into r from public.pedidos_compra where id = p_id and negocio_id = v_neg;
  if not found then raise exception 'Pedido no encontrado' using errcode = 'P0002'; end if;
  if p_estado = 'anulado' and exists (select 1 from public.compras where pedido_id = r.id and not anulada) then
    raise exception 'Ya llegó mercadería de este pedido: cerralo en lugar de anularlo' using errcode = 'P0001';
  end if;
  update public.pedidos_compra set estado = p_estado, estado_fecha = now(), estado_por = v_u where id = r.id and estado <> p_estado;
  return public.pedido_compra_json(r.id);
end;
$$;

-- Controla que el pedido se pueda vincular a una compra de ese proveedor (null = sin pedido)
create or replace function public.pedido_para_vincular(p_id bigint, p_proveedor bigint)
returns bigint language plpgsql stable security definer set search_path = '' as $$
declare r public.pedidos_compra;
begin
  if p_id is null then return null; end if;
  select * into r from public.pedidos_compra where id = p_id and negocio_id = public.requiere_negocio();
  if not found then raise exception 'Pedido no encontrado' using errcode = 'P0002'; end if;
  if r.proveedor_id is distinct from p_proveedor then raise exception 'Ese pedido es de otro proveedor' using errcode = '22023'; end if;
  if r.estado <> 'abierto' then raise exception 'El pedido N.º % está %: no se puede vincular', r.numero, r.estado using errcode = 'P0001'; end if;
  return r.id;
end;
$$;

-- Desde Compras: vincular una compra a un pedido, o sacarle el vínculo (p_pedido_id null)
create or replace function public.vincular_pedido(p_compra_id bigint, p_pedido_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); c public.compras;
begin
  perform public.requiere_admin();
  perform 1 from public.negocios where id = v_neg for update;
  select * into c from public.compras where id = p_compra_id and negocio_id = v_neg for update;
  if not found then raise exception 'Compra no encontrada' using errcode = 'P0002'; end if;
  if c.anulada then raise exception 'La compra está anulada' using errcode = 'P0001'; end if;
  update public.compras set pedido_id = public.pedido_para_vincular(p_pedido_id, c.proveedor_id) where id = c.id;
  return public.compra_json(c.id);
end;
$$;

-- Quien recibe, cuando terminó de contar: lo que falta de ese pedido (sin costos)
create or replace function public.comparar_pedido(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r public.pedidos_compra;
begin
  perform public.requiere_recibir();
  select * into r from public.pedidos_compra where id = p_id and negocio_id = public.requiere_negocio();
  if not found then raise exception 'Pedido no encontrado' using errcode = 'P0002'; end if;
  return jsonb_build_object('id', r.id, 'numero', r.numero, 'items', coalesce((select jsonb_agg(jsonb_build_object('producto_id', x.producto_id, 'nombre', x.nombre, 'falta', x.falta) order by x.item_id)
    from public.renglones_pedido_compra(r.id) x where x.falta > 0), '[]'::jsonb));
end;
$$;

-- Lo que está en camino no se vuelve a pedir
create or replace function public.pedidos()
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_items jsonb;
begin
  perform public.requiere_admin();
  -- lo guardado de productos que ya no hace falta pedir (o dados de baja) se limpia
  delete from public.pedido_items pi using public.productos pr
    where pi.negocio_id = v_neg and pr.id = pi.producto_id and (not pr.activo or pr.stock - public.comprometido(pr.id)
      + coalesce((select ec.cantidad from public.en_camino(v_neg) ec where ec.producto_id = pr.id), 0) > greatest(pr.stock_min, 0));
  with camino as (select * from public.en_camino(v_neg)),
  faltan as (
    select pr.*, coalesce(ca.cantidad, 0) as en_camino, public.comprometido(pr.id) as comprometido, coalesce(pr.proveedor_id, (select pp.proveedor_id from public.producto_proveedores pp
                    where pp.producto_id = pr.id order by pp.ultima_compra desc nulls last limit 1)) as prov
    from public.productos pr left join camino ca on ca.producto_id = pr.id
    where pr.negocio_id = v_neg and pr.activo and not pr.a_revisar   -- los creados en caja: su stock todavía no se contó
      and pr.stock - public.comprometido(pr.id) + coalesce(ca.cantidad, 0) <= greatest(pr.stock_min, 0)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'producto_id', f.id, 'nombre', f.nombre, 'codigo', f.codigo, 'codigo_proveedor', pp.codigo_proveedor, 'por_peso', f.por_peso,
      'stock', f.stock, 'stock_min', f.stock_min, 'sin_stock', f.stock <= 0,
      'propuesta', public.cantidad_propuesta(f.stock - f.comprometido + f.en_camino, f.stock_min, f.por_peso),
      'cantidad', coalesce(pi.cantidad, public.cantidad_propuesta(f.stock - f.comprometido + f.en_camino, f.stock_min, f.por_peso)),
      'pendiente', coalesce(pi.pendiente, false),
      'para_entregar', f.comprometido, 'en_camino', f.en_camino,
      'entregas', (select string_agg(x.t, ', ' order by x.o) from (
                     select trim_scale(e.cantidad)::text || ' a ' || e.a_nombre || ' (venta #' || vv.numero || ')' as t, e.creado as o
                       from public.entregas_pendientes e join public.ventas vv on vv.id = e.venta_id where e.producto_id = f.id and e.estado = 'pendiente'
                     union all
                     select trim_scale(en.cantidad - en.entregado)::text || ' a ' || en.a_nombre || ' (encargo #' || en.numero || ')', en.creado
                       from public.encargos en where en.producto_id = f.id and en.estado = 'pendiente') x),
      'ultimo_costo', pp.ultimo_costo, 'ultima_compra', pp.ultima_compra, 'costo', f.costo, 'proveedor_id', f.prov,
      'proveedor', (select nombre from public.proveedores where id = f.prov))
    order by lower(f.nombre)), '[]'::jsonb) into v_items
  from faltan f
    left join public.producto_proveedores pp on pp.producto_id = f.id and pp.proveedor_id = f.prov
    left join public.pedido_items pi on pi.producto_id = f.id;
  return jsonb_build_object(
    'proveedores', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'telefono', p.telefono,
        'items', (select jsonb_agg(i) from jsonb_array_elements(v_items) i where (i ->> 'proveedor_id')::bigint = p.id and not (i ->> 'pendiente')::boolean))
      order by lower(p.nombre))
      from public.proveedores p where p.negocio_id = v_neg and exists (select 1 from jsonb_array_elements(v_items) i
        where (i ->> 'proveedor_id')::bigint = p.id and not (i ->> 'pendiente')::boolean)), '[]'::jsonb),
    'sin_proveedor', coalesce((select jsonb_agg(i) from jsonb_array_elements(v_items) i where i -> 'proveedor_id' = 'null'::jsonb and not (i ->> 'pendiente')::boolean), '[]'::jsonb),
    'pendientes', coalesce((select jsonb_agg(i) from jsonb_array_elements(v_items) i where (i ->> 'pendiente')::boolean), '[]'::jsonb),
    'negocio', (select nombre from public.negocios where id = v_neg));
end;
$$;

create or replace function public.compra_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'fecha', c.fecha, 'proveedor_id', c.proveedor_id,
    'proveedor', (select p.nombre from public.proveedores p where p.id = c.proveedor_id),
    'comprobante', c.comprobante, 'remito', c.remito, 'factura_pendiente', c.factura_pendiente, 'fecha_factura', c.fecha_factura,
    'vencimiento', c.vencimiento, 'factura_fecha', c.factura_fecha, 'factura_por', case when c.factura_por is not null then public.nombre_usuario(c.factura_por) end,
    'notas', c.notas, 'recepcion', c.recepcion,
    'pedido', (select jsonb_build_object('id', pc.id, 'numero', pc.numero) from public.pedidos_compra pc where pc.id = c.pedido_id), 'total', c.total, 'pagada_caja', c.pagada_caja, 'forma', c.forma,
    'usuario', public.nombre_usuario(c.usuario_id), 'anulada', c.anulada, 'anulada_fecha', c.anulada_fecha,
    'anulada_por', case when c.anulada then public.nombre_usuario(c.anulada_por) end,
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'producto_id', i.producto_id, 'nombre', i.nombre, 'cantidad', i.cantidad,
                         'costo', i.costo, 'costo_remito', i.costo_remito, 'precio_nuevo', i.precio_nuevo, 'costo_anterior', i.costo_anterior,
                         'precio_anterior', i.precio_anterior, 'devuelto', public.devuelto_compra_item(i.id)) order by i.id)
                       from public.compra_items i where i.compra_id = c.id), '[]'::jsonb),
    'devuelto', (select coalesce(sum(d.total), 0) from public.devoluciones_compra d where d.compra_id = c.id),
    'devoluciones', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'etiqueta', 'DP-' || lpad(d.numero::text, 4, '0'), 'fecha', d.fecha,
        'usuario', public.nombre_usuario(d.usuario_id), 'forma', d.forma, 'total', d.total, 'motivo', d.motivo,
        'items', (select jsonb_agg(jsonb_build_object('nombre', x.nombre, 'cantidad', x.cantidad, 'importe', x.importe) order by x.id)
                  from public.devolucion_compra_items x where x.devolucion_id = d.id)) order by d.id)
      from public.devoluciones_compra d where d.compra_id = c.id), '[]'::jsonb))
  from public.compras c where c.id = p_id;
$$;

create or replace function public.recepcion_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'fecha', c.fecha, 'usuario', public.nombre_usuario(c.usuario_id),
    'proveedor', coalesce((select p.nombre from public.proveedores p where p.id = c.proveedor_id), c.recepcion ->> 'proveedor'),
    'remito', c.remito, 'pedido', (select pc.numero from public.pedidos_compra pc where pc.id = c.pedido_id), 'comprobante', c.comprobante, 'notas', c.notas, 'factura_pendiente', c.factura_pendiente, 'anulada', c.anulada,
    'rotos', coalesce(c.recepcion -> 'rotos', '[]'::jsonb), 'no_cargados', coalesce(c.recepcion -> 'no_cargados', '[]'::jsonb),
    'corregida', c.recepcion ? 'corregida',
    'items', coalesce((select jsonb_agg(jsonb_build_object('producto_id', i.producto_id, 'nombre', i.nombre, 'cantidad', i.cantidad) order by i.id)
                       from public.compra_items i where i.compra_id = c.id), '[]'::jsonb))
  from public.compras c where c.id = p_id;
$$;

create or replace function public.recepciones()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_recibir();
  return jsonb_build_object(
    'proveedores', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) order by lower(p.nombre))
                             from public.proveedores p where p.negocio_id = v_neg), '[]'::jsonb),
    -- los pedidos que se esperan: que hay uno, sin decir qué trae (se compara después de contar: comparar_pedido)
    'pedidos', coalesce((select jsonb_agg(jsonb_build_object('id', pc.id, 'numero', pc.numero, 'fecha', pc.fecha, 'proveedor_id', pc.proveedor_id) order by pc.id)
                         from public.pedidos_compra pc where pc.negocio_id = v_neg and public.estado_pedido_compra(pc.id) = 'abierto'), '[]'::jsonb),
    'recepciones', coalesce((select jsonb_agg(public.recepcion_json(x.id) order by x.id desc)
                             from (select id from public.compras where negocio_id = v_neg and recepcion is not null and fecha > now() - interval '30 days'
                                   order by id desc limit 60) x), '[]'::jsonb));
end;
$$;

create or replace function public.recibir_mercaderia(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_recibir(); r public.proveedores; c public.compras; it record; x public.productos;
  v_clave uuid; v_prov bigint := nullif(p ->> 'proveedor_id', '')::bigint; v_nom text := nullif(left(btrim(coalesce(p ->> 'proveedor', '')), 80), '');
  v_rem text := nullif(left(btrim(coalesce(p ->> 'remito', '')), 60), ''); v_costo numeric; v_total numeric := 0; v_rotos jsonb := '[]'; v_no jsonb; v_otra bigint; v_motivo text; v_pedido bigint;
begin
  perform 1 from public.negocios where id = v_neg for update;
  begin v_clave := nullif(p ->> 'clave', '')::uuid; exception when others then raise exception 'Clave inválida' using errcode = '22023'; end;
  if v_clave is null then raise exception 'Falta la clave de la recepción' using errcode = '22023'; end if;
  select id into v_otra from public.compras where negocio_id = v_neg and clave = v_clave;
  if found then return public.recepcion_json(v_otra); end if;
  if v_prov is not null then r := public.requiere_proveedor(v_prov); v_nom := null;
  elsif v_nom is null then raise exception 'Elegí el proveedor' using errcode = '22023'; end if;
  if jsonb_typeof(p -> 'items') is distinct from 'array' then raise exception 'La recepción no tiene productos' using errcode = '22023'; end if;
  v_pedido := public.pedido_para_vincular(nullif(p ->> 'pedido_id', '')::bigint, v_prov);
  if v_rem is not null and not coalesce((p ->> 'forzar')::boolean, false) then
    select k.id into v_otra from public.compras k where k.negocio_id = v_neg and not k.anulada and lower(btrim(k.remito)) = lower(v_rem)
      and (k.proveedor_id = v_prov or (v_prov is null and lower(k.recepcion ->> 'proveedor') = lower(v_nom))) order by k.id desc limit 1;
    if found then
      return jsonb_build_object('repetido', (select jsonb_build_object('fecha', k.fecha, 'usuario', public.nombre_usuario(k.usuario_id)) from public.compras k where k.id = v_otra));
    end if;
  end if;
  -- lo que llegó de algo que todavía no está en el catálogo: queda anotado para que el dueño lo cargue
  select coalesce(jsonb_agg(jsonb_build_object('codigo', left(btrim(coalesce(n ->> 'codigo', '')), 40), 'nombre', left(btrim(coalesce(n ->> 'nombre', '')), 120),
      'cantidad', round(public.num(n, 'cantidad', 'Cantidad'), 3))), '[]'::jsonb) into v_no
    from jsonb_array_elements(case when jsonb_typeof(p -> 'no_cargados') = 'array' then p -> 'no_cargados' else '[]'::jsonb end) n;
  if jsonb_array_length(v_no) > 100 or exists (select 1 from jsonb_array_elements(v_no) n where n ->> 'nombre' = '' or coalesce((n ->> 'cantidad')::numeric, 0) <= 0) then
    raise exception 'Revisá los productos que no están cargados: falta el nombre o la cantidad' using errcode = '22023';
  end if;

  insert into public.compras (negocio_id, proveedor_id, comprobante, remito, factura_pendiente, fecha_factura, vencimiento, notas, total, usuario_id, clave, pedido_id, recepcion)
    values (v_neg, r.id, '', v_rem, true, null, public.hoy_negocio(v_neg) + coalesce(r.plazo, 0), nullif(left(btrim(coalesce(p ->> 'notas', '')), 300), ''), 0, v_u, v_clave, v_pedido, '{}')
    returning * into c;
  v_motivo := 'Recepción de ' || coalesce(r.nombre, v_nom) || coalesce(' (remito ' || v_rem || ')', '');
  -- el mismo producto dos veces se suma: un renglón por producto
  for it in select nullif(i ->> 'producto_id', '')::bigint pid, round(sum(coalesce(public.num(i, 'cantidad', 'Cantidad'), 0)), 3) cant,
                   round(sum(coalesce(public.num(i, 'rotos', 'Rotos'), 0)), 3) rotos,
                   min(least(coalesce(public.num(i, 'cantidad', 'Cantidad'), 0), coalesce(public.num(i, 'rotos', 'Rotos'), 0))) menor, min(o) o
            from jsonb_array_elements(p -> 'items') with ordinality e(i, o) group by 1 order by 5 loop
    select * into x from public.productos where id = it.pid and negocio_id = v_neg for update;
    if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
    if it.menor < 0 then raise exception 'La cantidad de % no puede ser negativa', x.nombre using errcode = '22023'; end if;
    if it.cant = 0 and it.rotos = 0 then raise exception 'Falta contar %', x.nombre using errcode = '22023'; end if;
    if it.rotos > 0 then v_rotos := v_rotos || jsonb_build_object('producto_id', x.id, 'nombre', x.nombre, 'cantidad', it.rotos); end if;
    continue when it.cant = 0;
    -- el costo es estimado (el último de ese proveedor o el del producto) hasta que llegue la factura: el del producto no cambia
    v_costo := coalesce((select ultimo_costo from public.producto_proveedores where producto_id = x.id and proveedor_id = r.id), x.costo, 0);
    insert into public.compra_items (negocio_id, compra_id, producto_id, nombre, cantidad, costo, costo_anterior, precio_anterior)
      values (v_neg, c.id, x.id, x.nombre, it.cant, v_costo, x.costo, x.precio);
    update public.productos set stock = stock + it.cant, proveedor_id = coalesce(proveedor_id, r.id) where id = x.id;
    insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, compra_id)
      values (v_neg, x.id, it.cant, v_motivo, v_u, 'compra', c.id);
    if r.id is not null then
      insert into public.producto_proveedores (negocio_id, producto_id, proveedor_id, ultima_compra) values (v_neg, x.id, r.id, now())
        on conflict (producto_id, proveedor_id) do update set ultima_compra = excluded.ultima_compra;
    end if;
    v_total := v_total + round(it.cant * v_costo, 2);
  end loop;
  if v_rotos = '[]'::jsonb and v_no = '[]'::jsonb and not exists (select 1 from public.compra_items where compra_id = c.id) then
    raise exception 'La recepción no tiene productos' using errcode = '22023';
  end if;
  update public.compras set total = v_total, recepcion = jsonb_strip_nulls(jsonb_build_object('rotos', v_rotos, 'no_cargados', v_no, 'proveedor', v_nom)) where id = c.id;
  if r.id is not null and v_total > 0 then
    insert into public.cc_prov (negocio_id, proveedor_id, tipo, monto, concepto, compra_id, usuario_id)
      values (v_neg, r.id, 'compra', v_total, 'Recepción' || coalesce(' remito ' || v_rem, '') || ' (costo estimado)', c.id, v_u);
  end if;
  return public.recepcion_json(c.id);
end;
$$;

revoke all on function public.renglones_pedido_compra(bigint), public.estado_pedido_compra(bigint), public.en_camino(uuid), public.pedido_compra_json(bigint),
  public.pedidos_enviados(), public.pedido_enviado(bigint), public.enviar_pedido(jsonb), public.estado_pedido_enviado(bigint, text),
  public.pedido_para_vincular(bigint, bigint), public.vincular_pedido(bigint, bigint), public.comparar_pedido(bigint) from public, anon, authenticated;
grant execute on function public.pedidos_enviados(), public.pedido_enviado(bigint), public.enviar_pedido(jsonb), public.estado_pedido_enviado(bigint, text),
  public.vincular_pedido(bigint, bigint), public.comparar_pedido(bigint) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 77, 'hora', now());
$$;
