-- =====================================================================
-- Recuento de stock (Productos → 📋 Recuento de stock, solo el dueño): contar muchos productos y ajustar todas las
-- diferencias juntas, con un comprobante numerado por negocio (AJ-0001) valorizado al costo.
-- - Hay un solo recuento abierto por negocio: se va guardando producto por producto (se puede seguir otro día o desde otra
--   PC o el celular) y recién al confirmarlo mueve el stock.
-- - Cada producto guarda el stock que había cuando se contó por primera vez (stock_al_contar). Al confirmar se aplica la
--   diferencia (contado − stock al contar) sobre el stock de ese momento: lo que se vendió mientras se contaba queda bien.
--   Para volver a contar un producto desde cero se lo quita del recuento y se lo cuenta de nuevo.
-- - Los contados sin diferencia quedan en el comprobante (se contaron y estaban bien) sin movimiento de stock.
-- - El costo es el del producto al confirmar y queda guardado en el renglón: el comprobante no cambia después.
-- - Se anula con el movimiento al revés. Movimientos de stock con tipo 'recuento' / 'recuento_anulado' y recuento_id.
-- =====================================================================

create table public.recuentos (
  id bigint generated always as identity primary key,
  negocio_id uuid not null references public.negocios (id) on delete cascade,
  numero integer,
  estado text not null default 'abierto' check (estado in ('abierto', 'confirmado', 'anulado')),
  motivo text not null default 'Recuento',
  notas text,
  creado timestamptz not null default now(),
  usuario_id bigint not null,
  fecha timestamptz,
  confirmado_por bigint,
  anulado_fecha timestamptz,
  anulado_por bigint,
  check ((estado = 'abierto') = (numero is null)),
  unique (id, negocio_id),
  unique (negocio_id, numero),
  foreign key (usuario_id, negocio_id) references public.usuarios (id, negocio_id),
  foreign key (confirmado_por, negocio_id) references public.usuarios (id, negocio_id),
  foreign key (anulado_por, negocio_id) references public.usuarios (id, negocio_id)
);
-- uno abierto por negocio
create unique index recuentos_abierto on public.recuentos (negocio_id) where estado = 'abierto';

create table public.recuento_items (
  id bigint generated always as identity primary key,
  negocio_id uuid not null,
  recuento_id bigint not null,
  producto_id bigint,
  nombre text not null,
  contado numeric(14, 3) not null check (contado >= 0),
  stock_al_contar numeric(14, 3) not null,
  contado_fecha timestamptz not null default now(),
  usuario_id bigint not null,
  -- al confirmar
  stock_antes numeric(14, 3),
  diferencia numeric(14, 3),
  costo numeric(14, 2),
  stock_despues numeric(14, 3),
  unique (recuento_id, producto_id),
  foreign key (recuento_id, negocio_id) references public.recuentos (id, negocio_id) on delete cascade,
  foreign key (producto_id, negocio_id) references public.productos (id, negocio_id) on delete set null (producto_id),
  foreign key (usuario_id, negocio_id) references public.usuarios (id, negocio_id)
);
create index recuento_items_recuento on public.recuento_items (recuento_id);

alter table public.recuentos enable row level security;
alter table public.recuento_items enable row level security;
revoke all on public.recuentos, public.recuento_items from anon, authenticated;

-- Los movimientos de stock del recuento
alter table public.movimientos_stock
  add column recuento_id bigint,
  drop constraint movimientos_stock_tipo,
  add constraint movimientos_stock_tipo check (tipo in ('inicial', 'ajuste', 'venta', 'venta_anulada', 'devolucion', 'entrega',
    'compra', 'compra_anulada', 'devolucion_compra', 'entrada', 'salida', 'entrada_anulada', 'salida_anulada', 'recuento', 'recuento_anulado')),
  add constraint movimientos_stock_recuento foreign key (recuento_id, negocio_id) references public.recuentos (id, negocio_id);

create or replace function public.etiqueta_recuento(p_numero integer)
returns text language sql immutable set search_path = '' as $$
  select 'AJ-' || lpad(p_numero::text, 4, '0');
$$;

-- El recuento con sus renglones. Mientras está abierto, la diferencia es contado − stock al contar y el costo es el de ahora;
-- confirmado, lo guardado. valor = diferencia × costo (negativo = faltante).
create or replace function public.recuento_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  with it as (
    select i.id, i.producto_id, i.nombre, p.codigo, coalesce(p.por_peso, false) as por_peso, i.contado, i.stock_al_contar,
      i.contado_fecha, public.nombre_usuario(i.usuario_id) as usuario,
      coalesce(i.diferencia, round(i.contado - i.stock_al_contar, 3)) as diferencia,
      coalesce(i.costo, p.costo, 0) as costo, i.stock_antes, i.stock_despues, p.stock as stock_ahora
    from public.recuento_items i left join public.productos p on p.id = i.producto_id
    where i.recuento_id = p_id),
  v as (select it.*, round(it.diferencia * it.costo, 2) as valor from it)
  select jsonb_build_object('id', r.id, 'numero', r.numero,
    'etiqueta', case when r.numero is not null then public.etiqueta_recuento(r.numero) end,
    'estado', r.estado, 'motivo', r.motivo, 'notas', r.notas, 'creado', r.creado, 'usuario', public.nombre_usuario(r.usuario_id),
    'fecha', r.fecha, 'confirmado_por', public.nombre_usuario(r.confirmado_por),
    'anulado_fecha', r.anulado_fecha, 'anulado_por', public.nombre_usuario(r.anulado_por),
    'items', coalesce((select jsonb_agg(to_jsonb(v) order by v.id) from v), '[]'::jsonb),
    'contados', (select count(*) from v),
    'con_diferencia', (select count(*) from v where diferencia <> 0),
    'faltante', (select coalesce(-sum(valor) filter (where valor < 0), 0) from v),
    'sobrante', (select coalesce(sum(valor) filter (where valor > 0), 0) from v),
    'neto', (select coalesce(sum(valor), 0) from v))
  from public.recuentos r where r.id = p_id;
$$;

-- El id del recuento abierto del negocio; con p_crear, lo empieza si no hay
create or replace function public.recuento_abierto_id(p_neg uuid, p_u bigint, p_crear boolean)
returns bigint language plpgsql volatile security definer set search_path = '' as $$
declare v_id bigint;
begin
  select id into v_id from public.recuentos where negocio_id = p_neg and estado = 'abierto';
  if v_id is null and p_crear then
    insert into public.recuentos (negocio_id, usuario_id) values (p_neg, p_u) on conflict do nothing returning id into v_id;
    if v_id is null then select id into v_id from public.recuentos where negocio_id = p_neg and estado = 'abierto'; end if;
  end if;
  return v_id;
end;
$$;

-- El recuento abierto (o null)
create or replace function public.recuento_abierto()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_id bigint;
begin
  perform public.requiere_admin();
  select id into v_id from public.recuentos where negocio_id = v_neg and estado = 'abierto';
  return case when v_id is null then 'null'::jsonb else public.recuento_json(v_id) end;
end;
$$;

-- Empieza el recuento (si no hay uno abierto) y cambia su motivo o sus notas si vienen. p: { motivo?, notas? }
create or replace function public.empezar_recuento(p jsonb default '{}'::jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); v_id bigint;
  v_motivo text := coalesce(nullif(left(btrim(coalesce(p ->> 'motivo', '')), 120), ''), 'Recuento');
  v_notas text := nullif(left(btrim(coalesce(p ->> 'notas', '')), 300), '');
begin
  v_id := public.recuento_abierto_id(v_neg, v_u, true);
  update public.recuentos set
    motivo = case when p ? 'motivo' then v_motivo else motivo end,
    notas = case when p ? 'notas' then v_notas else notas end
  where id = v_id and (p ? 'motivo' or p ? 'notas');
  return public.recuento_json(v_id);
end;
$$;

-- Anota lo contado de un producto en el recuento abierto (lo empieza si no hay). p_contado null = sacarlo del recuento.
-- La primera vez guarda el stock de ese momento; las siguientes solo cambian lo contado.
create or replace function public.contar_recuento(p_producto_id bigint, p_contado numeric)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); v_id bigint; pr public.productos; it public.recuento_items;
begin
  if p_contado is not null and p_contado < 0 then raise exception 'Lo contado no puede ser negativo' using errcode = '22023'; end if;
  select * into pr from public.productos where id = p_producto_id and negocio_id = v_neg;
  if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
  if p_contado is null then
    v_id := public.recuento_abierto_id(v_neg, v_u, false);
    delete from public.recuento_items where recuento_id = v_id and producto_id = pr.id;
    return jsonb_build_object('producto_id', pr.id, 'quitado', true, 'recuento_id', v_id);
  end if;
  v_id := public.recuento_abierto_id(v_neg, v_u, true);
  if (select count(*) from public.recuento_items where recuento_id = v_id) >= 3000
     and not exists (select 1 from public.recuento_items where recuento_id = v_id and producto_id = pr.id) then
    raise exception 'Un recuento puede tener hasta 3000 productos: confirmá este y empezá otro' using errcode = '22023';
  end if;
  insert into public.recuento_items (negocio_id, recuento_id, producto_id, nombre, contado, stock_al_contar, usuario_id)
    values (v_neg, v_id, pr.id, pr.nombre, round(p_contado, 3), pr.stock, v_u)
    on conflict (recuento_id, producto_id) do update set contado = excluded.contado, contado_fecha = now(), usuario_id = excluded.usuario_id
    returning * into it;
  return jsonb_build_object('producto_id', it.producto_id, 'contado', it.contado, 'stock_al_contar', it.stock_al_contar, 'recuento_id', v_id);
end;
$$;

-- Descarta el recuento abierto (no movió nada)
create or replace function public.descartar_recuento()
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_admin();
  delete from public.recuentos where negocio_id = v_neg and estado = 'abierto';
  return jsonb_build_object('ok', true);
end;
$$;

-- Confirma el recuento abierto: numera (AJ-0001), aplica las diferencias y guarda stock antes, diferencia, costo y stock después.
-- p: { id (el recuento que se ve en pantalla), motivo?, notas? }
create or replace function public.confirmar_recuento(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); r public.recuentos; v_num integer; v_etq text;
  i record; pr public.productos; v_delta numeric; v_motivo text;
begin
  perform 1 from public.negocios where id = v_neg for update;   -- numeración sin saltos ni repetidos
  select * into r from public.recuentos where negocio_id = v_neg and estado = 'abierto' for update;
  if not found then raise exception 'No hay un recuento empezado' using errcode = 'P0002'; end if;
  if nullif(p ->> 'id', '')::bigint is distinct from r.id then
    raise exception 'El recuento cambió (¿lo confirmaron desde otra PC?): volvé a abrirlo' using errcode = 'P0001';
  end if;
  delete from public.recuento_items where recuento_id = r.id and producto_id is null;   -- productos borrados mientras tanto
  if not exists (select 1 from public.recuento_items where recuento_id = r.id) then
    raise exception 'No contaste ningún producto' using errcode = '22023';
  end if;
  v_motivo := coalesce(nullif(left(btrim(coalesce(p ->> 'motivo', r.motivo)), 120), ''), 'Recuento');
  v_num := coalesce((select max(numero) from public.recuentos where negocio_id = v_neg), 0) + 1;
  v_etq := public.etiqueta_recuento(v_num);
  -- por producto, siempre en el mismo orden (para no trabarse con otra operación)
  for i in select * from public.recuento_items where recuento_id = r.id order by producto_id loop
    select * into pr from public.productos where id = i.producto_id and negocio_id = v_neg for update;
    v_delta := round(i.contado - i.stock_al_contar, 3);
    update public.recuento_items set nombre = pr.nombre, stock_antes = pr.stock, diferencia = v_delta, costo = coalesce(pr.costo, 0),
      stock_despues = pr.stock + v_delta where id = i.id;
    if v_delta <> 0 then
      update public.productos set stock = stock + v_delta where id = pr.id;
      insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, recuento_id)
        values (v_neg, pr.id, v_delta, left('Recuento ' || v_etq || ' — ' || v_motivo, 160), v_u, 'recuento', r.id);
    end if;
  end loop;
  update public.recuentos set estado = 'confirmado', numero = v_num, fecha = now(), confirmado_por = v_u, motivo = v_motivo,
    notas = case when p ? 'notas' then nullif(left(btrim(coalesce(p ->> 'notas', '')), 300), '') else notas end
  where id = r.id;
  return public.recuento_json(r.id) || jsonb_build_object('stock_negativo',
    (select coalesce(jsonb_agg(x.nombre order by x.id), '[]'::jsonb) from public.recuento_items x where x.recuento_id = r.id and x.stock_despues < 0));
end;
$$;

-- Anular: el movimiento al revés de cada diferencia. Los productos borrados se saltean.
create or replace function public.anular_recuento(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); r public.recuentos; i record; v_etq text;
begin
  select * into r from public.recuentos where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'No se encontró el recuento' using errcode = 'P0002'; end if;
  if r.estado = 'abierto' then raise exception 'Ese recuento todavía no se confirmó' using errcode = 'P0001'; end if;
  if r.estado = 'anulado' then raise exception 'Ya estaba anulado' using errcode = 'P0001'; end if;
  v_etq := public.etiqueta_recuento(r.numero);
  for i in select producto_id, diferencia from public.recuento_items
           where recuento_id = r.id and producto_id is not null and diferencia <> 0 order by producto_id loop
    update public.productos set stock = stock - i.diferencia where id = i.producto_id and negocio_id = v_neg;
    insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, recuento_id)
      values (v_neg, i.producto_id, -i.diferencia, 'Anulación del recuento ' || v_etq, v_u, 'recuento_anulado', r.id);
  end loop;
  update public.recuentos set estado = 'anulado', anulado_fecha = now(), anulado_por = v_u where id = r.id;
  return public.recuento_json(r.id);
end;
$$;

-- Los confirmados y anulados (los últimos 300), con sus totales
create or replace function public.recuentos()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_admin();
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'numero', r.numero, 'etiqueta', public.etiqueta_recuento(r.numero),
      'fecha', r.fecha, 'estado', r.estado, 'motivo', r.motivo, 'notas', r.notas, 'usuario', public.nombre_usuario(r.confirmado_por),
      'contados', t.contados, 'con_diferencia', t.con_diferencia, 'faltante', t.faltante, 'sobrante', t.sobrante, 'neto', t.neto) order by r.numero desc)
    from (select * from public.recuentos where negocio_id = v_neg and estado <> 'abierto' order by numero desc limit 300) r
    cross join lateral (
      select count(*) as contados, count(*) filter (where diferencia <> 0) as con_diferencia,
        coalesce(-sum(round(diferencia * costo, 2)) filter (where diferencia < 0), 0) as faltante,
        coalesce(sum(round(diferencia * costo, 2)) filter (where diferencia > 0), 0) as sobrante,
        coalesce(sum(round(diferencia * costo, 2)), 0) as neto
      from public.recuento_items where recuento_id = r.id) t), '[]'::jsonb);
end;
$$;

create or replace function public.recuento(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_admin();
  if not exists (select 1 from public.recuentos where id = p_id and negocio_id = v_neg) then
    raise exception 'No se encontró el recuento' using errcode = 'P0002';
  end if;
  return public.recuento_json(p_id);
end;
$$;

revoke all on function public.etiqueta_recuento(integer), public.recuento_json(bigint), public.recuento_abierto_id(uuid, bigint, boolean),
  public.recuento_abierto(), public.empezar_recuento(jsonb), public.contar_recuento(bigint, numeric), public.descartar_recuento(),
  public.confirmar_recuento(jsonb), public.anular_recuento(bigint), public.recuentos(), public.recuento(bigint)
  from public, anon, authenticated;
grant execute on function public.recuento_abierto(), public.empezar_recuento(jsonb), public.contar_recuento(bigint, numeric),
  public.descartar_recuento(), public.confirmar_recuento(jsonb), public.anular_recuento(bigint), public.recuentos(), public.recuento(bigint)
  to authenticated;

-- ---- La ficha de stock: el recuento con su número (AJ-0001) y su motivo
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
        when m.tipo = 'ajuste' then m.motivo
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
revoke all on function public.ficha_stock(bigint, date, date) from public, anon;
grant execute on function public.ficha_stock(bigint, date, date) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 65, 'hora', now());
$$;
