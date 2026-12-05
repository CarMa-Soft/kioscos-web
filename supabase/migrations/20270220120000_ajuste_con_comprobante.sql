-- =====================================================================
-- Ajustar stock de un producto (ficha del producto o ficha de stock) deja un comprobante AJ, como el recuento: un AJ de un
-- solo renglón, con la misma numeración (AJ-0001, AJ-0002… sea recuento o ajuste), valorizado al costo, que se ve en la lista
-- de ajustes y se anula igual.
-- - recuentos.origen: 'recuento' (Recuento de stock) o 'ajuste' (Ajustar stock de un producto). El ajuste nace confirmado y no
--   toca el recuento abierto, si hay uno.
-- - El movimiento de stock sigue siendo tipo 'ajuste' (con su motivo), ahora con recuento_id: la ficha de stock muestra el AJ.
-- - "Stock inicial" (la primera carga del stock de un producto a revisar, que también pasa por ajustar_stock) sigue sin comprobante.
-- - Los ajustes de antes quedan como estaban, sin número.
-- =====================================================================

alter table public.recuentos
  add column origen text not null default 'recuento' check (origen in ('recuento', 'ajuste'));

create or replace function public.ajustar_stock(p_producto_id bigint, p_nuevo numeric, p_motivo text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); r public.productos; v_delta numeric;
  v_motivo text := left(btrim(coalesce(p_motivo, '')), 120); v_num integer; v_rec bigint;
begin
  if p_nuevo is null then raise exception 'Falta el stock nuevo' using errcode = '22023'; end if;
  if p_nuevo < 0 then raise exception 'El stock contado no puede ser negativo' using errcode = '22023'; end if;
  select * into r from public.productos where id = p_producto_id and negocio_id = v_neg for update;
  if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
  v_delta := round(p_nuevo, 3) - r.stock;
  if v_delta = 0 then return public.producto_json(r, true); end if;
  -- el motivo queda en la ficha de stock y en el comprobante: sin él no se sabe por qué cambió
  if v_motivo = '' then raise exception 'Elegí el motivo del ajuste' using errcode = '22023'; end if;
  if v_motivo = 'Stock inicial' then
    -- la primera carga del stock (producto a revisar): sin comprobante, como al crear el producto
    update public.productos set stock = round(p_nuevo, 3) where id = r.id returning * into r;
    insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id)
      values (v_neg, r.id, v_delta, v_motivo, v_u);
    return public.producto_json(r, true);
  end if;
  -- un AJ de un solo renglón, ya confirmado (la numeración es la de los recuentos)
  perform 1 from public.negocios where id = v_neg for update;
  v_num := coalesce((select max(numero) from public.recuentos where negocio_id = v_neg), 0) + 1;
  insert into public.recuentos (negocio_id, numero, estado, origen, motivo, usuario_id, fecha, confirmado_por)
    values (v_neg, v_num, 'confirmado', 'ajuste', v_motivo, v_u, now(), v_u) returning id into v_rec;
  insert into public.recuento_items (negocio_id, recuento_id, producto_id, nombre, contado, stock_al_contar, usuario_id,
      stock_antes, diferencia, costo, stock_despues)
    values (v_neg, v_rec, r.id, r.nombre, round(p_nuevo, 3), r.stock, v_u, r.stock, v_delta, coalesce(r.costo, 0), round(p_nuevo, 3));
  update public.productos set stock = round(p_nuevo, 3) where id = r.id returning * into r;
  insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, recuento_id)
    values (v_neg, r.id, v_delta, v_motivo, v_u, v_rec);
  return public.producto_json(r, true) || jsonb_build_object('comprobante',
    jsonb_build_object('id', v_rec, 'numero', v_num, 'etiqueta', public.etiqueta_recuento(v_num)));
end;
$$;

-- El comprobante, con su origen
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
    'estado', r.estado, 'origen', r.origen, 'motivo', r.motivo, 'notas', r.notas, 'creado', r.creado, 'usuario', public.nombre_usuario(r.usuario_id),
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

-- La lista: con el origen y, si es un ajuste, el producto
create or replace function public.recuentos()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_admin();
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'numero', r.numero, 'etiqueta', public.etiqueta_recuento(r.numero),
      'fecha', r.fecha, 'estado', r.estado, 'origen', r.origen, 'motivo', r.motivo, 'notas', r.notas, 'usuario', public.nombre_usuario(r.confirmado_por),
      'producto', t.producto, 'contados', t.contados, 'con_diferencia', t.con_diferencia, 'faltante', t.faltante, 'sobrante', t.sobrante, 'neto', t.neto)
      order by r.numero desc)
    from (select * from public.recuentos where negocio_id = v_neg and estado <> 'abierto' order by numero desc limit 300) r
    cross join lateral (
      select min(nombre) as producto, count(*) as contados, count(*) filter (where diferencia <> 0) as con_diferencia,
        coalesce(-sum(round(diferencia * costo, 2)) filter (where diferencia < 0), 0) as faltante,
        coalesce(sum(round(diferencia * costo, 2)) filter (where diferencia > 0), 0) as sobrante,
        coalesce(sum(round(diferencia * costo, 2)), 0) as neto
      from public.recuento_items where recuento_id = r.id) t), '[]'::jsonb);
end;
$$;

-- Anular: igual que antes; el texto del movimiento dice si era un ajuste o un recuento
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
      values (v_neg, i.producto_id, -i.diferencia, 'Anulación del ' || case when r.origen = 'ajuste' then 'ajuste ' else 'recuento ' end || v_etq,
              v_u, 'recuento_anulado', r.id);
  end loop;
  update public.recuentos set estado = 'anulado', anulado_fecha = now(), anulado_por = v_u where id = r.id;
  return public.recuento_json(r.id);
end;
$$;

revoke all on function public.ajustar_stock(bigint, numeric, text), public.recuento_json(bigint), public.recuentos(), public.anular_recuento(bigint)
  from public, anon, authenticated;
grant execute on function public.ajustar_stock(bigint, numeric, text), public.recuentos(), public.anular_recuento(bigint) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 66, 'hora', now());
$$;
