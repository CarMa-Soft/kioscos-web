-- =====================================================================
-- Ficha de stock: los movimientos de cada producto con su comprobante (Productos → tocar el stock).
-- - movimientos_stock suma el tipo y el comprobante de donde sale cada movimiento (venta, devolución, compra, entrada o
--   salida…). Solo comprobantes internos: la factura electrónica no entra (no siempre se hace).
-- - Las ventas ahora también anotan su movimiento (antes bajaban el stock sin dejarlo anotado). Las de antes se agregan acá.
-- - ficha_stock(producto, desde, hasta): el stock al empezar, cada movimiento con el stock después y el stock al terminar.
--   El stock final siempre es el de ahora menos lo que se movió después del período: la ficha cierra con el stock real.
-- - ajustar_stock pide el motivo (queda en la ficha).
-- =====================================================================

alter table public.movimientos_stock
  add column tipo text not null default 'ajuste',
  add column venta_id bigint,
  add column compra_id bigint,
  add column devolucion_id bigint,
  add column devolucion_compra_id bigint,
  add column remito_id bigint,
  add constraint movimientos_stock_tipo check (tipo in ('inicial', 'ajuste', 'venta', 'venta_anulada', 'devolucion', 'entrega',
    'compra', 'compra_anulada', 'devolucion_compra', 'entrada', 'salida', 'entrada_anulada', 'salida_anulada')),
  add constraint movimientos_stock_venta foreign key (venta_id, negocio_id) references public.ventas (id, negocio_id),
  add constraint movimientos_stock_compra foreign key (compra_id, negocio_id) references public.compras (id, negocio_id),
  add constraint movimientos_stock_devolucion foreign key (devolucion_id, negocio_id) references public.devoluciones (id, negocio_id),
  add constraint movimientos_stock_devolucion_compra foreign key (devolucion_compra_id, negocio_id) references public.devoluciones_compra (id, negocio_id),
  add constraint movimientos_stock_remito foreign key (remito_id, negocio_id) references public.remitos (id, negocio_id);
create index movimientos_stock_producto_fecha on public.movimientos_stock (producto_id, fecha);

-- "Stock inicial" lo anotan varias funciones (la ficha del producto, importar, el catálogo general): el tipo sale del texto
create or replace function public.movimientos_stock_tipo()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.tipo = 'ajuste' and new.motivo = 'Stock inicial' then new.tipo := 'inicial'; end if;
  return new;
end;
$$;
revoke all on function public.movimientos_stock_tipo() from public, anon, authenticated;
create trigger movimientos_stock_tipo before insert on public.movimientos_stock
  for each row execute function public.movimientos_stock_tipo();

-- ---- Lo que ya estaba: el tipo y el comprobante. Cada función anota el movimiento en la misma transacción que su
-- comprobante, así que la hora es la misma (now()): con eso se encuentra el comprobante, sin depender del texto.
update public.movimientos_stock set tipo = 'inicial' where motivo = 'Stock inicial';
update public.movimientos_stock m set tipo = 'venta_anulada', venta_id = v.id
  from public.ventas v where v.negocio_id = m.negocio_id and v.anulada and v.anulada_fecha = m.fecha and m.motivo = 'Anulación venta #' || v.numero;
update public.movimientos_stock m set tipo = 'entrega', venta_id = e.venta_id
  from public.entregas_pendientes e where e.negocio_id = m.negocio_id and e.producto_id = m.producto_id and e.entregada = m.fecha
    and m.motivo like 'Entrega pendiente de la venta #%';
update public.movimientos_stock m set tipo = 'devolucion', devolucion_id = d.id
  from public.devoluciones d where d.negocio_id = m.negocio_id and d.fecha = m.fecha and m.motivo like 'Devolución ' || public.etiqueta_devolucion(d.numero) || '%';
update public.movimientos_stock m set tipo = 'compra', compra_id = c.id
  from public.compras c where c.negocio_id = m.negocio_id and c.fecha = m.fecha and m.motivo like 'Compra%'
    and exists (select 1 from public.compra_items i where i.compra_id = c.id and i.producto_id = m.producto_id);
update public.movimientos_stock m set tipo = 'compra_anulada', compra_id = c.id
  from public.compras c where c.negocio_id = m.negocio_id and c.anulada and c.anulada_fecha = m.fecha and m.motivo = 'Anulación de compra'
    and exists (select 1 from public.compra_items i where i.compra_id = c.id and i.producto_id = m.producto_id);
update public.movimientos_stock m set tipo = 'devolucion_compra', devolucion_compra_id = d.id
  from public.devoluciones_compra d where d.negocio_id = m.negocio_id and d.fecha = m.fecha and m.motivo like 'Devolución DP-%';
update public.movimientos_stock m set tipo = case when r.tipo = 'ingreso' then 'entrada' else 'salida' end, remito_id = r.id
  from public.remitos r where r.negocio_id = m.negocio_id and r.fecha = m.fecha
    and m.motivo like (case when r.tipo = 'ingreso' then 'Entrada ' else 'Salida ' end) || public.etiqueta_remito(r.tipo, r.numero) || '%';
update public.movimientos_stock m set tipo = case when r.tipo = 'ingreso' then 'entrada_anulada' else 'salida_anulada' end, remito_id = r.id
  from public.remitos r where r.negocio_id = m.negocio_id and r.anulado and r.anulado_fecha = m.fecha
    and m.motivo = 'Anulación de la ' || case when r.tipo = 'ingreso' then 'entrada ' else 'salida ' end || public.etiqueta_remito(r.tipo, r.numero);
-- Las ventas de antes: lo que salió del stock en cada renglón (lo vendido menos lo que quedó para entregar después)
insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, fecha, tipo, venta_id)
select i.negocio_id, i.producto_id, -(i.cantidad - coalesce(e.cantidad, 0)), 'Venta #' || v.numero, v.usuario_id, v.fecha, 'venta', v.id
from public.venta_items i
join public.ventas v on v.id = i.venta_id
left join lateral (select sum(x.cantidad) as cantidad from public.entregas_pendientes x where x.venta_item_id = i.id) e on true
where i.producto_id is not null and i.cantidad - coalesce(e.cantidad, 0) <> 0;

-- registrar_venta: igual que antes, con el tipo y el comprobante del movimiento
create or replace function public.registrar_venta(p_clave uuid, p_items jsonb, p_pagos jsonb, p_paga_con numeric default null,
  p_cliente_id bigint default null, p_forzar_limite boolean default false, p_descuento numeric default 0, p_autorizacion uuid default null,
  p_entrega jsonb default null, p_encargos jsonb default null, p_sin_promos bigint[] default null, p_promos numeric default null,
  p_sin_conexion jsonb default null, p_envases jsonb default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); t public.turnos; v public.ventas; c public.clientes;
  it jsonb; p public.productos; pg jsonb; v_formas text[]; v_cant numeric; v_precio numeric; v_importe numeric; v_etiqueta numeric;
  v_sub numeric := 0; v_desc_ren numeric := 0; v_desc numeric; v_base numeric; v_bases numeric := 0; v_b numeric; v_pct numeric;
  v_rec numeric; v_recargo numeric := 0; v_fiado numeric := 0; v_pid bigint; v_saldo numeric; v_forma text;
  v_manual numeric; v_alista numeric; v_pct_desc numeric; v_tope numeric; v_aut bigint;
  v_item bigint; v_pend numeric; v_ent_nombre text; v_ent_tel text;
  v_enc public.encargos; v_enc_ids bigint[] := '{}'; v_sena_disp numeric := 0; v_sena numeric := 0;
  v_enc_cant jsonb := '{}'; v_ec numeric; v_resto_sena numeric; v_us numeric; v_stock numeric;
  v_ids bigint[] := '{}'; v_lineas jsonb := '[]'; v_fp text[]; pp jsonb; v_pd numeric; v_promos numeric := 0;
  v_env numeric := 0; v_env_items numeric := 0;
  v_off boolean := coalesce(jsonb_typeof(p_sin_conexion) = 'object', false); v_fecha timestamptz := now(); v_lista numeric; v_ou bigint; v_pk int; v_pnombre text;
begin
  if p_clave is null then raise exception 'Falta la clave de la venta' using errcode = '22023'; end if;
  perform 1 from public.negocios where id = v_neg for update;     -- una venta a la vez por negocio
  select * into v from public.ventas where negocio_id = v_neg and clave = p_clave;
  if found then return public.venta_json(v.id) || jsonb_build_object('repetida', true); end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'La venta no tiene productos' using errcode = '22023';
  end if;
  if jsonb_array_length(p_items) > 300 then raise exception 'La venta tiene demasiados renglones' using errcode = '22023'; end if;
  if jsonb_typeof(p_pagos) is distinct from 'array' or jsonb_array_length(p_pagos) = 0 then
    raise exception 'Falta la forma de pago' using errcode = '22023';
  end if;
  if p_cliente_id is not null then
    c := public.requiere_cliente(p_cliente_id);
    if not c.activo then raise exception '"%" está dado de baja', c.nombre using errcode = 'P0001'; end if;
  end if;
  t := public.requiere_turno();
  -- venta hecha sin conexión que se sube después: con la fecha y hora en que se hizo y a nombre de quien la hizo. Los precios
  -- y las promociones son los que tenía la PC en ese momento (lo que se cobró). Sin fiado, encargos ni entregas para después.
  if v_off then
    begin v_fecha := (p_sin_conexion ->> 'fecha')::timestamptz; exception when others then v_fecha := null; end;
    if v_fecha is null or v_fecha > now() + interval '10 minutes' or v_fecha < now() - interval '7 days' then
      raise exception 'La fecha de la venta sin conexión no es válida' using errcode = '22023';
    end if;
    v_fecha := least(v_fecha, now());
    v_ou := nullif(p_sin_conexion ->> 'usuario_id', '')::bigint;
    if v_ou is not null and exists (select 1 from public.usuarios where id = v_ou and negocio_id = v_neg) then v_u := v_ou; end if;
    if jsonb_typeof(p_encargos) = 'array' and jsonb_array_length(p_encargos) > 0 or jsonb_typeof(p_entrega) = 'object' then
      raise exception 'Una venta sin conexión no puede tener encargos ni entregas para después' using errcode = '22023';
    end if;
  end if;
  -- formas de pago de la venta (sin la seña): para las promociones que valen solo con ciertas formas
  v_fp := array(select distinct x.value ->> 'forma' from jsonb_array_elements(p_pagos) x(value)
    where coalesce(x.value ->> 'forma', '') <> 'Seña'
      and coalesce(public.num(x.value, 'base', 'Monto del pago'), public.num(x.value, 'monto', 'Monto del pago')) >= 0.005);
  -- encargos que se entregan con esta venta: su seña (que ya entró a la caja) se puede usar como pago "Seña"
  if p_encargos is not null and jsonb_typeof(p_encargos) <> 'null' then
    if jsonb_typeof(p_encargos) <> 'array' then raise exception 'Encargos inválidos' using errcode = '22023'; end if;
    -- cada elemento: el id (todo lo pendiente) o { id, cantidad } (una parte: lo que llegó)
    select coalesce(jsonb_object_agg(q.k, q.cant_enc), '{}') into v_enc_cant from (
      select coalesce(x ->> 'id', x #>> '{}') as k, sum(round(coalesce(public.num(case when jsonb_typeof(x) = 'object' then x end, 'cantidad', 'Cantidad'), -1), 3)) as cant_enc
      from jsonb_array_elements(p_encargos) x group by 1) q;
    v_enc_ids := array(select k::bigint from jsonb_object_keys(v_enc_cant) k);
    for v_enc in select * from public.encargos where negocio_id = v_neg and id = any (v_enc_ids) order by id for update loop
      if v_enc.estado <> 'pendiente' then raise exception 'El encargo #% ya no está pendiente', v_enc.numero using errcode = 'P0001'; end if;
      v_ec := (v_enc_cant ->> v_enc.id::text)::numeric;
      if v_ec < 0 then v_ec := v_enc.cantidad - v_enc.entregado; v_enc_cant := v_enc_cant || jsonb_build_object(v_enc.id::text, v_ec); end if;
      if v_ec <= 0 or v_ec > v_enc.cantidad - v_enc.entregado then
        raise exception 'Del encargo #% quedan % por entregar', v_enc.numero, trim_scale(v_enc.cantidad - v_enc.entregado) using errcode = '22023';
      end if;
      v_sena_disp := v_sena_disp + v_enc.sena - v_enc.sena_usada;
    end loop;
    -- solo se entrega lo que llegó: lo encargado de cada producto no puede pasar su stock
    for v_enc in select * from public.encargos where negocio_id = v_neg and id = any (v_enc_ids) loop
      select stock into v_stock from public.productos where id = v_enc.producto_id;
      if (select sum((v_enc_cant ->> e2.id::text)::numeric) from public.encargos e2 where e2.id = any (v_enc_ids) and e2.producto_id = v_enc.producto_id) > v_stock then
        raise exception 'De "%" hay % en stock: entregá del encargo solo lo que llegó', v_enc.nombre, trim_scale(greatest(v_stock, 0)) using errcode = 'P0001';
      end if;
    end loop;
    if (select count(*) from public.encargos where negocio_id = v_neg and id = any (v_enc_ids)) <> cardinality(v_enc_ids) then
      raise exception 'Encargo no encontrado' using errcode = 'P0002';
    end if;
  end if;
  -- a nombre de quién queda lo que se entrega después: el cliente o el nombre que se escribió al cobrar
  v_ent_nombre := coalesce(nullif(left(btrim(coalesce(p_entrega ->> 'nombre', '')), 80), ''), c.nombre);
  v_ent_tel := nullif(left(btrim(coalesce(p_entrega ->> 'telefono', '')), 40), '');

  insert into public.ventas (negocio_id, numero, clave, usuario_id, turno_id, subtotal, total, cliente_id, fecha, sin_conexion)
    values (v_neg, coalesce((select max(numero) from public.ventas where negocio_id = v_neg), 0) + 1, p_clave, v_u, t.id, 0, 0, c.id, v_fecha, v_off)
    returning * into v;

  for it in select value from jsonb_array_elements(p_items) loop
    v_pid := nullif(it ->> 'producto_id', '')::bigint;
    if v_pid is not null then
      select * into p from public.productos where id = v_pid and negocio_id = v_neg for update;
      if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
      if not p.activo and not v_off then raise exception '"%" está dado de baja', p.nombre using errcode = 'P0001'; end if;
      v_cant := round(public.num(it, 'cantidad', 'Cantidad'), 3);
      if v_cant is null or v_cant <= 0 then raise exception 'Hay una cantidad en 0' using errcode = '22023'; end if;
      if not p.por_peso and v_cant <> trunc(v_cant) then
        raise exception 'La cantidad de "%" tiene que ser entera', p.nombre using errcode = '22023';
      end if;
      v_precio := coalesce(round(public.num(it, 'precio', 'Precio'), 2), p.precio);
      if v_precio < 0 then raise exception 'El precio de "%" no puede ser negativo', p.nombre using errcode = '22023'; end if;
      -- el precio de lista: el de ahora, o el que tenía la PC cuando se vendió sin conexión
      v_lista := p.precio;
      if v_off then v_lista := coalesce(round(public.num(it, 'lista', 'Precio de lista'), 2), p.precio); end if;
      if v_lista < 0 then raise exception 'El precio de lista de "%" no puede ser negativo', p.nombre using errcode = '22023'; end if;
      v_importe := round(v_cant * v_precio, 2);
      -- etiqueta de balanza con importe: vale ese importe si coincide con kilos × precio (redondeo de medio gramo)
      v_etiqueta := round(public.num(it, 'importe', 'Importe'), 2);
      if v_etiqueta is not null then
        if not p.por_peso then raise exception 'Solo un producto por peso puede llevar el importe de la etiqueta' using errcode = '22023'; end if;
        if abs(v_etiqueta - v_cant * v_precio) > v_precio * 0.0005 + 0.01 then
          raise exception 'El importe de la etiqueta de "%" no coincide con el peso y el precio', p.nombre using errcode = '22023';
        end if;
        v_importe := v_etiqueta;
      end if;
      if v_lista > v_precio then v_desc_ren := v_desc_ren + round((v_lista - v_precio) * v_cant, 2); end if;
      insert into public.venta_items (negocio_id, venta_id, producto_id, nombre, cantidad, precio, importe, costo, por_peso, categoria_id, precio_lista)
        values (v_neg, v.id, p.id, p.nombre, v_cant, v_precio, v_importe, p.costo, p.por_peso, p.categoria_id, v_lista)
        returning id into v_item;
      v_ids := v_ids || v_item;
      if not p.por_peso and v_etiqueta is null and v_precio = v_lista then
        v_lineas := v_lineas || jsonb_build_object('k', cardinality(v_ids), 'producto_id', p.id, 'cantidad', v_cant, 'precio', v_precio);
      end if;
      -- lo que no hay en stock y se entrega después: se cobra igual, pero del stock sale solo lo que se lleva ahora
      v_pend := round(coalesce(public.num(it, 'pendiente', 'Pendiente de entrega'), 0), 3);
      if v_pend < 0 or v_pend > v_cant then raise exception 'Lo pendiente de entrega de "%" no puede pasar lo vendido', p.nombre using errcode = '22023'; end if;
      if v_pend > 0 and v_off then raise exception 'Una venta sin conexión no puede tener entregas para después' using errcode = '22023'; end if;
      if v_pend > 0 then
        if v_ent_nombre is null then raise exception 'Falta a nombre de quién queda lo que se entrega después' using errcode = '22023'; end if;
        insert into public.entregas_pendientes (negocio_id, venta_id, venta_item_id, producto_id, nombre, cantidad, cliente_id, a_nombre, telefono, usuario_id)
          values (v_neg, v.id, v_item, p.id, p.nombre, v_pend, c.id, v_ent_nombre, v_ent_tel, v_u);
      end if;
      update public.productos set stock = stock - (v_cant - v_pend) where id = p.id;
      -- la salida queda en la ficha de stock, con la fecha de la venta (la de la PC, si se vendió sin conexión)
      if v_cant - v_pend <> 0 then
        insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, fecha, tipo, venta_id)
          values (v_neg, p.id, -(v_cant - v_pend), 'Venta #' || v.numero, v.usuario_id, v.fecha, 'venta', v.id);
      end if;
    else
      v_importe := round(public.num(it, 'importe', 'Importe'), 2);
      if v_importe is null or v_importe <= 0 then raise exception 'El importe de "Varios" tiene que ser mayor a 0' using errcode = '22023'; end if;
      insert into public.venta_items (negocio_id, venta_id, producto_id, nombre, cantidad, precio, importe)
        values (v_neg, v.id, null, coalesce(nullif(left(btrim(it ->> 'nombre'), 120), ''), 'Varios'), 1, v_importe, v_importe)
        returning id into v_item;
      v_ids := v_ids || v_item;
    end if;
    v_sub := v_sub + v_importe;
  end loop;

  -- promociones: el descuento queda en cada renglón (y su importe, rebajado)
  if v_off then
    -- sin conexión: las que calculó la PC con las promociones de ese día ([{ k, promocion_id, descuento }])
    for pp in select value from jsonb_array_elements(case when jsonb_typeof(p_sin_conexion -> 'promos') = 'array' then p_sin_conexion -> 'promos' else '[]'::jsonb end) loop
      v_pd := round(public.num(pp, 'descuento', 'Descuento de la promoción'), 2);
      continue when v_pd is null or v_pd <= 0;
      v_pk := nullif(pp ->> 'k', '')::int;
      if v_pk is null or v_pk < 1 or v_pk > cardinality(v_ids) then raise exception 'Promoción en un renglón que no existe' using errcode = '22023'; end if;
      select nombre into v_pnombre from public.promociones where id = nullif(pp ->> 'promocion_id', '')::bigint and negocio_id = v_neg;
      if not found then raise exception 'Promoción no encontrada' using errcode = 'P0002'; end if;
      update public.venta_items set promo = v_pd, importe = importe - v_pd, promocion_id = (pp ->> 'promocion_id')::bigint, promo_nombre = v_pnombre
        where id = v_ids[v_pk] and producto_id is not null and promo = 0 and importe >= v_pd;
      if not found then raise exception 'La promoción de un renglón no es válida' using errcode = '22023'; end if;
      v_promos := v_promos + v_pd;
    end loop;
  elsif jsonb_array_length(v_lineas) > 0 then
    for pp in select value from jsonb_array_elements(public.promos_venta(v_neg, v_lineas, v_fp, p_sin_promos)) loop
      v_pd := (pp ->> 'descuento')::numeric;
      continue when v_pd <= 0;
      update public.venta_items set promo = v_pd, importe = importe - v_pd, promocion_id = (pp ->> 'promocion_id')::bigint, promo_nombre = pp ->> 'nombre'
        where id = v_ids[(pp ->> 'k')::int];
      v_promos := v_promos + v_pd;
    end loop;
  end if;
  if not v_off and p_promos is not null and abs(p_promos - v_promos) > 0.005 then
    raise exception 'Las promociones cambiaron: ahora descuentan %. Revisá el total y cobrá de nuevo', v_promos using errcode = 'P0001', hint = 'promos';
  end if;
  v_sub := v_sub - v_promos;

  v_desc := least(round(coalesce(p_descuento, 0), 2), v_sub);
  if v_desc < 0 then raise exception 'El descuento no puede ser negativo' using errcode = '22023'; end if;
  v_base := v_sub - v_desc;
  v_manual := v_desc + v_desc_ren; v_alista := v_sub + v_desc_ren;
  if v_manual > 0.004 and v_alista > 0 and not public.es_admin() then
    v_pct_desc := round(v_manual / v_alista * 100, 1);
    v_tope := public.tope_descuento(v_neg);
    if v_pct_desc > v_tope then
      if p_autorizacion is not null then v_aut := public.usar_autorizacion(p_autorizacion); end if;
      if v_aut is null then
        raise exception '%', format('El descuento es del %s%% y tu tope es %s%%: necesita la autorización del dueño', trim_scale(v_pct_desc), trim_scale(v_tope))
          using errcode = 'P0001', hint = 'autorizacion';
      end if;
    end if;
  end if;

  v_formas := public.formas_pago(v_neg);
  for pg in select value from jsonb_array_elements(p_pagos) loop
    v_b := round(coalesce(public.num(pg, 'base', 'Monto del pago'), public.num(pg, 'monto', 'Monto del pago')), 2);
    if v_b is null or v_b <= 0 then continue; end if;
    v_forma := coalesce(pg ->> 'forma', '');
    if v_off and v_forma in ('Fiado', 'Seña') then raise exception 'Una venta sin conexión no puede ser fiada' using errcode = '22023'; end if;
    if v_forma not in ('Fiado', 'Seña') and not (v_forma = any (v_formas)) then raise exception 'Forma de pago inválida' using errcode = '22023'; end if;
    if v_forma = 'Fiado' and c.id is null then raise exception 'Para fiar hay que elegir el cliente' using errcode = '22023'; end if;
    v_pct := case when v_forma = 'Seña' then 0 else public.pct_recargo(v_neg, v_forma) end;
    v_rec := case when v_pct > 0 then round(v_b * v_pct / 100, 0) else 0 end;
    insert into public.venta_pagos (negocio_id, venta_id, forma, monto, recargo, pct_recargo) values (v_neg, v.id, v_forma, v_b + v_rec, v_rec, v_pct);
    if v_forma = 'Fiado' then
      v_fiado := v_fiado + v_b + v_rec;
      insert into public.cc (negocio_id, cliente_id, tipo, monto, concepto, venta_id, usuario_id, turno_id)
        values (v_neg, c.id, 'cargo', v_b + v_rec, 'Compra #' || v.numero, v.id, v_u, t.id);
    elsif v_forma = 'Seña' then
      v_sena := v_sena + v_b;   -- ya entró a la caja cuando se dejó la seña
    else
      insert into public.caja (negocio_id, turno_id, usuario_id, tipo, concepto, monto, forma, venta_id, fecha)
        values (v_neg, t.id, v_u, 'ingreso', 'Venta #' || v.numero, v_b + v_rec, v_forma, v.id, v_fecha);
    end if;
    v_bases := v_bases + v_b; v_recargo := v_recargo + v_rec;
  end loop;
  if abs(v_bases - v_base) > 0.005 then
    raise exception 'Los pagos (%) no suman el total (%)', v_bases, v_base using errcode = '22023';
  end if;
  if v_sena > v_sena_disp + 0.005 then
    raise exception 'La seña que se usa (%) pasa la de los encargos (%)', v_sena, v_sena_disp using errcode = '22023';
  end if;
  -- lo entregado de cada encargo, y la seña usada repartida del encargo más viejo al más nuevo
  v_resto_sena := v_sena;
  for v_enc in select * from public.encargos where negocio_id = v_neg and id = any (v_enc_ids) order by id loop
    v_ec := (v_enc_cant ->> v_enc.id::text)::numeric;
    v_us := least(v_resto_sena, v_enc.sena - v_enc.sena_usada);
    v_resto_sena := v_resto_sena - v_us;
    insert into public.encargo_entregas (negocio_id, encargo_id, venta_id, cantidad, sena) values (v_neg, v_enc.id, v.id, v_ec, v_us);
    update public.encargos set entregado = entregado + v_ec, sena_usada = sena_usada + v_us, venta_id = v.id,
        estado = case when entregado + v_ec >= cantidad then 'entregado' else 'pendiente' end,
        cerrado = case when entregado + v_ec >= cantidad then now() end, cerrado_por = case when entregado + v_ec >= cantidad then v_u end
      where id = v_enc.id;
  end loop;
  if v_fiado > 0 and c.limite > 0 and not coalesce(p_forzar_limite, false) then
    v_saldo := public.saldo_cliente(c.id);
    if v_saldo > c.limite then
      raise exception '% pasaría su límite de fiado (%): quedaría debiendo %', c.nombre, c.limite, v_saldo using errcode = 'P0001', hint = 'limite';
    end if;
  end if;

  -- envases (módulo envases): lo que dejó y retiró en esta venta, del cliente de la venta (o sin cliente: solo canje o venta del
  -- envase). El depósito o la venta del envase se cobran con la venta: vienen como renglones "Varios" marcados envase: true, y
  -- tienen que sumar lo mismo que calcula la base. La devolución de un depósito sale de la caja (efectivo).
  if jsonb_typeof(p_envases) = 'array' and jsonb_array_length(p_envases) > 0 then
    perform public.requiere_modulo('envases');
    for pp in select value from jsonb_array_elements(p_envases) loop
      v_env := v_env + greatest(coalesce((public.envases_mover(pp || jsonb_build_object('cliente_id', c.id), v.id, v_fecha, t.id) ->> 'importe')::numeric, 0), 0);
    end loop;
  end if;
  select coalesce(sum(round(public.num(x, 'importe', 'Importe'), 2)), 0) into v_env_items
    from jsonb_array_elements(p_items) x where coalesce((x ->> 'envase')::boolean, false) and coalesce(x ->> 'producto_id', '') = '';
  if abs(v_env - v_env_items) > 0.005 then
    raise exception 'Lo que se cobra por envases (%) no coincide con lo que corresponde (%)', v_env_items, v_env using errcode = '22023';
  end if;

  update public.ventas set subtotal = v_sub, descuento = v_desc, descuento_renglones = v_desc_ren, descuento_promos = v_promos, recargo = v_recargo,
      total = v_base + v_recargo, autorizo_id = v_aut, paga_con = case when p_paga_con > 0 then round(p_paga_con, 2) end
    where id = v.id;
  return public.venta_json(v.id);
end;
$$;

-- anular_venta: igual que antes, con el tipo y el comprobante del movimiento
create or replace function public.anular_venta(p_id bigint, p_motivo text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); v public.ventas; t public.turnos; i record; pg record;
  v_devuelto numeric; v_resto numeric; v_factor numeric; v_monto numeric; v_acum numeric := 0; v_n integer; v_k integer := 0; v_queda numeric;
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into v from public.ventas where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'Venta no encontrada' using errcode = 'P0002'; end if;
  if v.anulada then raise exception 'La venta ya estaba anulada' using errcode = 'P0001'; end if;
  v_devuelto := public.devuelto_venta(v.id);
  v_resto := v.total - v_devuelto;
  v_factor := case when v.total > 0 then v_resto / v.total else 0 end;
  if v_resto > 0 and exists (select 1 from public.venta_pagos where venta_id = v.id and forma not in ('Fiado', 'Seña')) then t := public.requiere_turno(); end if;
  for i in select * from public.venta_items where venta_id = v.id and producto_id is not null loop
    v_queda := i.cantidad - public.devuelto_item(i.id) - public.descontar_pendiente(i.id, i.cantidad);   -- lo no entregado no vuelve
    if v_queda > 0 then
      update public.productos set stock = stock + v_queda where id = i.producto_id;
      insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, venta_id)
        values (v_neg, i.producto_id, v_queda, 'Anulación venta #' || v.numero, v_u, 'venta_anulada', v.id);
    end if;
  end loop;
  -- la plata que quedaba, repartida entre los pagos en proporción a cada uno (el último, justo lo que falta)
  select count(*) into v_n from public.venta_pagos where venta_id = v.id;
  for pg in select * from public.venta_pagos where venta_id = v.id order by id loop
    v_k := v_k + 1;
    v_monto := case when v_k = v_n then v_resto - v_acum else round(pg.monto * v_factor, 2) end;
    v_acum := v_acum + v_monto;
    if v_monto <= 0 then continue; end if;
    if pg.forma = 'Fiado' then
      insert into public.cc (negocio_id, cliente_id, tipo, monto, concepto, venta_id, usuario_id)
        values (v_neg, v.cliente_id, 'ajuste', -v_monto, 'Anulación compra #' || v.numero, v.id, v_u);
    elsif pg.forma = 'Seña' then
      null;   -- la seña sigue en la caja: vuelve al encargo, que queda pendiente otra vez
    else
      insert into public.caja (negocio_id, turno_id, usuario_id, tipo, concepto, monto, forma, venta_id)
        values (v_neg, t.id, v_u, 'egreso', 'Anulación venta #' || v.numero, v_monto, pg.forma, v.id);
    end if;
  end loop;
  update public.ventas set anulada = true, anulada_fecha = now(), anulada_por = v_u,
      motivo_anulacion = nullif(left(btrim(coalesce(p_motivo, '')), 200), '')
    where id = v.id;
  return public.venta_json(v.id);
end;
$$;

-- devolver_venta: igual que antes, con el tipo y el comprobante del movimiento
create or replace function public.devolver_venta(p_venta_id bigint, p_items jsonb, p_forma text, p_motivo text default null, p_autorizacion uuid default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); v public.ventas; t public.turnos;
  v_aut bigint; v_factor numeric; v_dev bigint; v_num integer; x jsonb; vi public.venta_items; v_cant numeric; v_queda numeric;
  v_imp numeric; v_total numeric := 0; v_n integer := 0; v_vuelve boolean; v_etq text; v_previo numeric; v_stock numeric;
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into v from public.ventas where id = p_venta_id and negocio_id = v_neg for update;
  if not found then raise exception 'Venta no encontrada' using errcode = 'P0002'; end if;
  if v.anulada then raise exception 'La venta está anulada' using errcode = 'P0001'; end if;
  if not public.es_admin() then
    if p_autorizacion is not null then v_aut := public.usar_autorizacion(p_autorizacion); end if;
    if v_aut is null then
      raise exception 'Devolver productos necesita la autorización del dueño' using errcode = 'P0001', hint = 'autorizacion';
    end if;
  end if;
  if coalesce(p_forma, '') = 'Fiado' then
    if v.cliente_id is null then raise exception 'La venta no tiene cliente: no se puede dejar en su cuenta' using errcode = '22023'; end if;
    select * into t from public.turnos where negocio_id = v_neg and cierre is null;   -- no hace falta, pero si hay queda anotado
  else
    if not (coalesce(p_forma, '') = any (public.formas_pago(v_neg))) then raise exception 'Elegí cómo se le devuelve la plata' using errcode = '22023'; end if;
    t := public.requiere_turno();
  end if;
  if jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Elegí qué productos devuelve' using errcode = '22023'; end if;

  v_factor := case when v.subtotal > 0 then v.total / v.subtotal else 1 end;
  v_previo := public.devuelto_venta(v.id);
  v_num := coalesce((select max(numero) from public.devoluciones where negocio_id = v_neg), 0) + 1;
  v_etq := 'Devolución ' || public.etiqueta_devolucion(v_num) || ' (venta #' || v.numero || ')';
  insert into public.devoluciones (negocio_id, numero, venta_id, usuario_id, autorizo_id, turno_id, forma, motivo)
    values (v_neg, v_num, v.id, v_u, v_aut, t.id, p_forma, nullif(left(btrim(coalesce(p_motivo, '')), 200), ''))
    returning id into v_dev;

  for x in select value from jsonb_array_elements(p_items) loop
    select * into vi from public.venta_items where id = nullif(x ->> 'id', '')::bigint and venta_id = v.id;
    if not found then raise exception 'Hay un producto que no es de esta venta' using errcode = 'P0002'; end if;
    v_cant := round(public.num(x, 'cantidad', 'Cantidad de ' || vi.nombre), 3);
    if v_cant is null or v_cant <= 0 then continue; end if;
    if not vi.por_peso and v_cant <> trunc(v_cant) then raise exception 'La cantidad de "%" tiene que ser entera', vi.nombre using errcode = '22023'; end if;
    v_queda := vi.cantidad - public.devuelto_item(vi.id);
    if v_cant > v_queda + 0.0005 then
      if v_queda > 0 then raise exception 'De % se pueden devolver hasta %', vi.nombre, trim_scale(v_queda) using errcode = '22023';
      else raise exception '% ya se devolvió completo', vi.nombre using errcode = '22023'; end if;
    end if;
    v_imp := round(vi.importe / vi.cantidad * v_cant * v_factor, 2);
    v_vuelve := coalesce((x ->> 'vuelve_stock')::boolean, true);
    insert into public.devolucion_items (negocio_id, devolucion_id, venta_item_id, producto_id, nombre, cantidad, importe, costo, vuelve_stock, por_peso, categoria_id)
      values (v_neg, v_dev, vi.id, vi.producto_id, vi.nombre, v_cant, v_imp, vi.costo, v_vuelve, vi.por_peso, vi.categoria_id);
    -- primero se descuenta de lo que todavía no se le entregó (eso nunca salió del stock)
    v_stock := v_cant - public.descontar_pendiente(vi.id, v_cant);
    if v_vuelve and vi.producto_id is not null and v_stock > 0 then
      update public.productos set stock = stock + v_stock where id = vi.producto_id;
      insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, devolucion_id)
        values (v_neg, vi.producto_id, v_stock, v_etq, v_u, 'devolucion', v_dev);
    end if;
    v_total := v_total + v_imp; v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Elegí qué productos devuelve' using errcode = '22023'; end if;
  -- si vuelve todo lo que quedaba, se reintegra justo lo que falta
  if not exists (select 1 from public.venta_items i where i.venta_id = v.id and i.cantidad - public.devuelto_item(i.id) > 0.0005) then
    v_total := v.total - v_previo;
  end if;
  update public.devoluciones set total = v_total where id = v_dev;
  if v_total > 0 then
    if p_forma = 'Fiado' then
      insert into public.cc (negocio_id, cliente_id, tipo, monto, concepto, venta_id, usuario_id, turno_id)
        values (v_neg, v.cliente_id, 'ajuste', -v_total, v_etq, v.id, v_u, t.id);
    else
      insert into public.caja (negocio_id, turno_id, usuario_id, tipo, concepto, monto, forma, venta_id)
        values (v_neg, t.id, v_u, 'egreso', v_etq, v_total, p_forma, v.id);
    end if;
  end if;
  return public.venta_json(v.id) || jsonb_build_object('devolucion', jsonb_build_object('numero', v_num, 'etiqueta', public.etiqueta_devolucion(v_num), 'total', v_total));
end;
$$;

-- entregar_pendiente: igual que antes, con el tipo y el comprobante del movimiento
create or replace function public.entregar_pendiente(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); e public.entregas_pendientes; pr public.productos; v_num integer;
begin
  select * into e from public.entregas_pendientes where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'No se encontró la entrega' using errcode = 'P0002'; end if;
  if e.estado <> 'pendiente' then raise exception 'Esa entrega ya no está pendiente' using errcode = 'P0001'; end if;
  select * into pr from public.productos where id = e.producto_id for update;
  if pr.stock < e.cantidad then
    raise exception 'Hay % de "%" en stock y hay que entregar %: cargá primero la compra', trim_scale(pr.stock), e.nombre, trim_scale(e.cantidad) using errcode = 'P0001';
  end if;
  select numero into v_num from public.ventas where id = e.venta_id;
  update public.productos set stock = stock - e.cantidad where id = pr.id;
  insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, venta_id)
    values (v_neg, pr.id, -e.cantidad, left('Entrega pendiente de la venta #' || v_num || ' a ' || e.a_nombre, 160), v_u, 'entrega', e.venta_id);
  update public.entregas_pendientes set estado = 'entregada', entregada = now(), entrego_id = v_u where id = e.id;
  return jsonb_build_object('id', e.id, 'nombre', e.nombre, 'cantidad', e.cantidad, 'a_nombre', e.a_nombre, 'venta', v_num);
end;
$$;

-- registrar_compra: igual que antes, con el tipo y el comprobante del movimiento
create or replace function public.registrar_compra(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); r public.proveedores; t public.turnos;
  c public.compras; it jsonb; x public.productos; v_cant numeric; v_costo numeric; v_precio numeric; v_suma numeric := 0; v_total numeric;
  v_forma text := ''; v_concepto text; v_pago bigint; v_prov bigint := nullif(p ->> 'proveedor_id', '')::bigint;
  v_pend boolean := coalesce((p ->> 'factura_pendiente')::boolean, false); v_ff date; v_venc date; v_nro text;
begin
  perform 1 from public.negocios where id = v_neg for update;
  if v_prov is not null then r := public.requiere_proveedor(v_prov); end if;
  if jsonb_typeof(p -> 'items') is distinct from 'array' or jsonb_array_length(p -> 'items') = 0 then
    raise exception 'La compra no tiene productos' using errcode = '22023';
  end if;
  if coalesce((p ->> 'pagar_caja')::boolean, false) then
    v_forma := coalesce(nullif(p ->> 'forma', ''), 'Efectivo');
    if not (v_forma = any (public.formas_pago(v_neg))) then raise exception 'Forma de pago inválida' using errcode = '22023'; end if;
    t := public.requiere_turno();
  end if;
  begin
    v_ff := case when v_pend then null else coalesce(nullif(p ->> 'fecha_factura', '')::date, public.hoy_negocio(v_neg)) end;
    v_venc := coalesce(nullif(p ->> 'vencimiento', '')::date, coalesce(v_ff, public.hoy_negocio(v_neg)) + coalesce(r.plazo, 0));
  exception when invalid_datetime_format or datetime_field_overflow then
    raise exception 'Revisá las fechas' using errcode = '22023';
  end;
  v_nro := left(btrim(coalesce(p ->> 'comprobante', '')), 60);
  insert into public.compras (negocio_id, proveedor_id, comprobante, remito, factura_pendiente, fecha_factura, vencimiento, notas, total, pagada_caja, forma, usuario_id, turno_id)
    values (v_neg, r.id, case when v_pend then '' else v_nro end, case when v_pend then nullif(v_nro, '') end, v_pend, v_ff, v_venc,
            nullif(left(btrim(coalesce(p ->> 'notas', '')), 300), ''), 0, t.id is not null, v_forma, v_u, t.id)
    returning * into c;
  v_concepto := 'Compra' || coalesce(' a ' || r.nombre, '') || case when v_nro <> '' then ' (' || case when v_pend then 'remito ' else '' end || v_nro || ')' else '' end;

  for it in select value from jsonb_array_elements(p -> 'items') loop
    select * into x from public.productos where id = nullif(it ->> 'producto_id', '')::bigint and negocio_id = v_neg for update;
    if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
    v_cant := round(public.num(it, 'cantidad', 'Cantidad de ' || x.nombre), 3);
    if v_cant is null or v_cant <= 0 then raise exception 'Cantidad en 0 en %', x.nombre using errcode = '22023'; end if;
    v_costo := round(coalesce(public.num(it, 'costo', 'Costo de ' || x.nombre), 0), 2);
    if v_costo < 0 then raise exception 'El costo de % no puede ser negativo', x.nombre using errcode = '22023'; end if;
    v_precio := round(public.num(it, 'precio_nuevo', 'Precio de ' || x.nombre), 2);
    if v_precio < 0 then raise exception 'El precio de % no puede ser negativo', x.nombre using errcode = '22023'; end if;
    insert into public.compra_items (negocio_id, compra_id, producto_id, nombre, cantidad, costo, precio_nuevo, costo_anterior, precio_anterior)
      values (v_neg, c.id, x.id, x.nombre, v_cant, v_costo, v_precio, x.costo, x.precio);
    update public.productos set stock = stock + v_cant, costo = case when v_costo > 0 then v_costo else costo end,
        precio = coalesce(v_precio, precio), proveedor_id = coalesce(proveedor_id, r.id)
      where id = x.id;
    insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, compra_id)
      values (v_neg, x.id, v_cant, v_concepto, v_u, 'compra', c.id);
    if r.id is not null then
      insert into public.producto_proveedores (negocio_id, producto_id, proveedor_id, ultimo_costo, ultima_compra)
        values (v_neg, x.id, r.id, nullif(v_costo, 0), now())
        on conflict (producto_id, proveedor_id) do update set ultimo_costo = coalesce(excluded.ultimo_costo, public.producto_proveedores.ultimo_costo),
          ultima_compra = excluded.ultima_compra;
    end if;
    v_suma := v_suma + round(v_cant * v_costo, 2);
  end loop;
  v_total := round(coalesce(public.num(p, 'total', 'Total'), v_suma), 2);
  if v_total < 0 then raise exception 'El total no puede ser negativo' using errcode = '22023'; end if;
  update public.compras set total = v_total where id = c.id;

  if t.id is not null and v_total > 0 then
    insert into public.caja (negocio_id, turno_id, usuario_id, tipo, concepto, monto, forma, compra_id)
      values (v_neg, t.id, v_u, 'egreso', v_concepto, v_total, v_forma, c.id);
  end if;
  if r.id is not null and v_total > 0 then
    insert into public.cc_prov (negocio_id, proveedor_id, tipo, monto, concepto, compra_id, usuario_id)
      values (v_neg, r.id, 'compra', v_total, 'Compra' || case when v_nro <> '' then ' ' || case when v_pend then 'remito ' else '' end || v_nro else '' end, c.id, v_u);
    if t.id is not null then
      insert into public.cc_prov (negocio_id, proveedor_id, tipo, monto, concepto, forma, de_caja, compra_id, turno_id, usuario_id)
        values (v_neg, r.id, 'pago', -v_total, 'Pagada con la caja', v_forma, true, c.id, t.id, v_u) returning id into v_pago;
      perform public.aplicar(v_neg, r.id, v_pago, c.id, null, v_total, v_u);
    end if;
  end if;
  return public.compra_json(c.id);
end;
$$;

-- anular_compra: igual que antes, con el tipo y el comprobante del movimiento
create or replace function public.anular_compra(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); c public.compras; t public.turnos; i record; v_neto numeric;
  v_plata_dev numeric; v_vuelve numeric := 0; v_queda numeric;
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into c from public.compras where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'Compra no encontrada' using errcode = 'P0002'; end if;
  if c.anulada then raise exception 'La compra ya estaba anulada' using errcode = 'P0001'; end if;
  select coalesce(sum(total), 0) into v_plata_dev from public.devoluciones_compra where compra_id = c.id and forma not in ('Cuenta', 'Sin reintegro');
  if c.pagada_caja then v_vuelve := c.total - v_plata_dev; end if;
  if v_vuelve > 0.004 then t := public.requiere_turno(); end if;
  for i in select * from public.compra_items where compra_id = c.id loop
    v_queda := i.cantidad - public.devuelto_compra_item(i.id);
    if v_queda > 0 then
      update public.productos set stock = stock - v_queda where id = i.producto_id;
      insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, compra_id)
        values (v_neg, i.producto_id, -v_queda, 'Anulación de compra', v_u, 'compra_anulada', c.id);
    end if;
  end loop;
  if t.id is not null then
    insert into public.caja (negocio_id, turno_id, usuario_id, tipo, concepto, monto, forma, compra_id)
      values (v_neg, t.id, v_u, 'ingreso', 'Anulación de compra', v_vuelve, coalesce(nullif(c.forma, ''), 'Efectivo'), c.id);
  end if;
  if c.proveedor_id is not null then
    select coalesce(sum(monto), 0) into v_neto from public.cc_prov where compra_id = c.id;
    if v_neto <> 0 then
      insert into public.cc_prov (negocio_id, proveedor_id, tipo, monto, concepto, compra_id, usuario_id)
        values (v_neg, c.proveedor_id, 'anulacion', -v_neto, 'Anulación de compra' || case when c.comprobante <> '' then ' ' || c.comprobante else '' end, c.id, v_u);
    end if;
  end if;
  delete from public.aplicaciones_prov where compra_id = c.id or credito_id in (select id from public.cc_prov where compra_id = c.id);
  update public.compras set anulada = true, anulada_fecha = now(), anulada_por = v_u where id = c.id;
  return public.compra_json(c.id);
end;
$$;

-- devolver_compra: igual que antes, con el tipo y el comprobante del movimiento
create or replace function public.devolver_compra(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); c public.compras; r public.proveedores; t public.turnos;
  x jsonb; i public.compra_items; v_cant numeric; v_queda numeric; v_suma numeric := 0; v_n integer := 0; v_total numeric;
  v_forma text := coalesce(p ->> 'forma', ''); v_plata boolean; v_dev bigint; v_num integer; v_etq text; v_mov bigint; v_pend numeric;
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into c from public.compras where id = nullif(p ->> 'compra_id', '')::bigint and negocio_id = v_neg for update;
  if not found then raise exception 'Compra no encontrada' using errcode = 'P0002'; end if;
  if c.anulada then raise exception 'La compra está anulada' using errcode = 'P0001'; end if;
  if c.proveedor_id is not null then r := public.requiere_proveedor(c.proveedor_id); end if;
  if v_forma = 'Cuenta' then
    if r.id is null then raise exception 'La compra no tiene proveedor: no hay cuenta a la que acreditarlo' using errcode = '22023'; end if;
  elsif v_forma = 'Sin reintegro' then
    if r.id is not null then raise exception 'Con proveedor, la devolución va a su cuenta o devuelve la plata' using errcode = '22023'; end if;
  elsif not (v_forma = any (public.formas_pago(v_neg))) then
    raise exception 'Elegí qué pasa con la plata' using errcode = '22023';
  end if;
  if jsonb_typeof(p -> 'items') is distinct from 'array' then raise exception 'Elegí qué productos devolvés' using errcode = '22023'; end if;
  v_num := coalesce((select max(numero) from public.devoluciones_compra where negocio_id = v_neg), 0) + 1;
  v_etq := 'Devolución DP-' || lpad(v_num::text, 4, '0') || coalesce(' a ' || r.nombre, '');
  insert into public.devoluciones_compra (negocio_id, numero, compra_id, usuario_id, forma, total, motivo)
    values (v_neg, v_num, c.id, v_u, v_forma, 0, nullif(left(btrim(coalesce(p ->> 'motivo', '')), 200), '')) returning id into v_dev;
  for x in select value from jsonb_array_elements(p -> 'items') loop
    select * into i from public.compra_items where id = nullif(x ->> 'id', '')::bigint and compra_id = c.id;
    if not found then raise exception 'Hay un producto que no es de esta compra' using errcode = 'P0002'; end if;
    v_cant := round(public.num(x, 'cantidad', 'Cantidad de ' || i.nombre), 3);
    if v_cant is null or v_cant <= 0 then continue; end if;
    v_queda := i.cantidad - public.devuelto_compra_item(i.id);
    if v_cant > v_queda + 0.0005 then
      if v_queda > 0 then raise exception 'De % se pueden devolver hasta %', i.nombre, trim_scale(v_queda) using errcode = '22023';
      else raise exception '% ya se devolvió completo', i.nombre using errcode = '22023'; end if;
    end if;
    insert into public.devolucion_compra_items (negocio_id, devolucion_id, compra_item_id, producto_id, nombre, cantidad, costo, importe)
      values (v_neg, v_dev, i.id, i.producto_id, i.nombre, v_cant, i.costo, round(i.costo * v_cant, 2));
    update public.productos set stock = stock - v_cant where id = i.producto_id;
    insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, devolucion_compra_id)
      values (v_neg, i.producto_id, -v_cant, v_etq, v_u, 'devolucion_compra', v_dev);
    v_suma := v_suma + round(i.costo * v_cant, 2); v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Elegí qué productos devolvés' using errcode = '22023'; end if;
  v_total := round(coalesce(public.num(p, 'total', 'Total'), v_suma), 2);
  if v_total < 0 then raise exception 'El total no puede ser negativo' using errcode = '22023'; end if;
  v_plata := v_forma not in ('Cuenta', 'Sin reintegro') and v_total > 0;
  if v_plata then t := public.requiere_turno(); else select * into t from public.turnos where negocio_id = v_neg and cierre is null; end if;
  update public.devoluciones_compra set total = v_total, turno_id = t.id where id = v_dev;
  -- en la cuenta: la devolución baja lo que se le debe; si devolvió la plata, el reintegro la compensa y la plata entra a la caja
  if r.id is not null and v_total > 0 then
    insert into public.cc_prov (negocio_id, proveedor_id, tipo, monto, concepto, compra_id, usuario_id)
      values (v_neg, r.id, 'devolucion', -v_total, v_etq, c.id, v_u) returning id into v_mov;
    if v_plata then
      insert into public.cc_prov (negocio_id, proveedor_id, tipo, monto, concepto, forma, de_caja, compra_id, turno_id, usuario_id, par_id)
        values (v_neg, r.id, 'reintegro', v_total, v_etq || ': devolvió la plata', v_forma, true, c.id, t.id, v_u, v_mov);
    else
      -- a cuenta: se aplica sola a esta factura; si ya estaba pagada, queda a cuenta, sin aplicar
      select d.pendiente into v_pend from public.deudas_proveedor(r.id) d where d.compra_id = c.id;
      if coalesce(v_pend, 0) > 0.004 then perform public.aplicar(v_neg, r.id, v_mov, c.id, null, least(v_total, v_pend), v_u); end if;
    end if;
  end if;
  if v_plata then
    insert into public.caja (negocio_id, turno_id, usuario_id, tipo, concepto, monto, forma, compra_id)
      values (v_neg, t.id, v_u, 'ingreso', v_etq, v_total, v_forma, c.id);
  end if;
  return public.compra_json(c.id) || jsonb_build_object('devolucion', jsonb_build_object('etiqueta', 'DP-' || lpad(v_num::text, 4, '0'), 'total', v_total,
    'stock_negativo', (select coalesce(jsonb_agg(x.nombre), '[]'::jsonb) from public.productos x
                       where x.id in (select producto_id from public.devolucion_compra_items where devolucion_id = v_dev) and x.stock < 0)));
end;
$$;

-- registrar_remito: igual que antes, con el tipo y el comprobante del movimiento
create or replace function public.registrar_remito(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin();
  v_tipo text := coalesce(p ->> 'tipo', ''); v_motivo text := left(btrim(coalesce(p ->> 'motivo', '')), 120);
  v_id bigint; v_num integer; v_etq text; x record; pr public.productos; v_delta numeric; v_n integer := 0;
begin
  if v_tipo not in ('ingreso', 'egreso') then raise exception 'Tiene que ser una entrada o una salida' using errcode = '22023'; end if;
  if v_motivo = '' then raise exception 'Elegí el motivo' using errcode = '22023'; end if;
  if jsonb_typeof(p -> 'items') is distinct from 'array' or jsonb_array_length(p -> 'items') = 0 then
    raise exception 'No cargaste ningún producto' using errcode = '22023';
  end if;
  if jsonb_array_length(p -> 'items') > 500 then raise exception 'Demasiados productos' using errcode = '22023'; end if;
  perform 1 from public.negocios where id = v_neg for update;   -- numeración sin saltos ni repetidos
  v_num := coalesce((select max(numero) from public.remitos where negocio_id = v_neg and tipo = v_tipo), 0) + 1;
  v_etq := public.etiqueta_remito(v_tipo, v_num);
  insert into public.remitos (negocio_id, tipo, numero, motivo, notas, usuario_id)
    values (v_neg, v_tipo, v_num, v_motivo, nullif(left(btrim(coalesce(p ->> 'notas', '')), 300), ''), v_u) returning id into v_id;
  -- se suman los repetidos y se recorren por id (siempre en el mismo orden, para no trabarse con otra operación)
  for x in
    select nullif(e ->> 'producto_id', '')::bigint as producto_id, sum(round(public.num(e, 'cantidad', 'Cantidad'), 3)) as cantidad
    from jsonb_array_elements(p -> 'items') e group by 1 order by 1
  loop
    select * into pr from public.productos where id = x.producto_id and negocio_id = v_neg for update;
    if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
    if x.cantidad is null or x.cantidad <= 0 then raise exception 'Cantidad en 0 en %', pr.nombre using errcode = '22023'; end if;
    v_delta := case when v_tipo = 'ingreso' then x.cantidad else -x.cantidad end;
    insert into public.remito_items (negocio_id, remito_id, producto_id, nombre, cantidad, costo, stock_antes, stock_despues)
      values (v_neg, v_id, pr.id, pr.nombre, x.cantidad, coalesce(pr.costo, 0), pr.stock, pr.stock + v_delta);
    update public.productos set stock = stock + v_delta where id = pr.id;
    insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, remito_id)
      values (v_neg, pr.id, v_delta, left((case when v_tipo = 'ingreso' then 'Entrada ' else 'Salida ' end) || v_etq || ' — ' || v_motivo, 160), v_u,
              case when v_tipo = 'ingreso' then 'entrada' else 'salida' end, v_id);
    v_n := v_n + 1;
  end loop;
  return public.remito_json(v_id) || jsonb_build_object('stock_negativo',
    (select coalesce(jsonb_agg(i.nombre order by i.id), '[]'::jsonb) from public.remito_items i where i.remito_id = v_id and i.stock_despues < 0));
end;
$$;

-- anular_remito: igual que antes, con el tipo y el comprobante del movimiento
create or replace function public.anular_remito(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); r public.remitos; i record; v_etq text;
begin
  select * into r from public.remitos where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'No se encontró la entrada o salida' using errcode = 'P0002'; end if;
  if r.anulado then raise exception 'Ya estaba anulada' using errcode = 'P0001'; end if;
  v_etq := public.etiqueta_remito(r.tipo, r.numero);
  for i in select producto_id, sum(cantidad) as cantidad from public.remito_items
           where remito_id = r.id and producto_id is not null group by producto_id order by producto_id loop
    update public.productos set stock = stock + case when r.tipo = 'ingreso' then -i.cantidad else i.cantidad end
      where id = i.producto_id and negocio_id = v_neg;
    insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, remito_id)
      values (v_neg, i.producto_id, case when r.tipo = 'ingreso' then -i.cantidad else i.cantidad end,
              'Anulación de la ' || case when r.tipo = 'ingreso' then 'entrada ' else 'salida ' end || v_etq, v_u,
              case when r.tipo = 'ingreso' then 'entrada_anulada' else 'salida_anulada' end, r.id);
  end loop;
  update public.remitos set anulado = true, anulado_fecha = now(), anulado_por = v_u where id = r.id;
  return public.remito_json(r.id);
end;
$$;

-- ajustar_stock: igual que antes, con el tipo y el comprobante del movimiento
create or replace function public.ajustar_stock(p_producto_id bigint, p_nuevo numeric, p_motivo text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); r public.productos; v_delta numeric;
begin
  if p_nuevo is null then raise exception 'Falta el stock nuevo' using errcode = '22023'; end if;
  select * into r from public.productos where id = p_producto_id and negocio_id = v_neg for update;
  if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
  v_delta := round(p_nuevo, 3) - r.stock;
  if v_delta <> 0 then
    -- el motivo queda en la ficha de stock: sin él no se sabe por qué cambió
    if coalesce(btrim(p_motivo), '') = '' then raise exception 'Elegí el motivo del ajuste' using errcode = '22023'; end if;
    update public.productos set stock = round(p_nuevo, 3) where id = r.id returning * into r;
    insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id)
      values (v_neg, r.id, v_delta, left(btrim(p_motivo), 120), v_u);
  end if;
  return public.producto_json(r, true);
end;
$$;

-- ---- La ficha de stock de un producto. La ven todos los usuarios (no trae costos).
-- Los días son los de la hora del negocio. Cada movimiento trae el comprobante (número y a quién) y el stock después.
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
      m.devolucion_id, m.devolucion_compra_id, m.remito_id,
      v_final - v_periodo + sum(m.cantidad) over (order by m.fecha, m.id) as stock,
      u.nombre as usuario,
      case
        when m.venta_id is not null then '#' || v.numero
        when m.devolucion_id is not null then public.etiqueta_devolucion(d.numero)
        when m.compra_id is not null then coalesce(nullif(c.comprobante, ''), nullif('Remito ' || c.remito, 'Remito '))
        when m.devolucion_compra_id is not null then 'DP-' || lpad(dc.numero::text, 4, '0')
        when m.remito_id is not null then public.etiqueta_remito(re.tipo, re.numero)
      end as numero,
      case
        when m.venta_id is not null or m.devolucion_id is not null then cl.nombre
        when m.compra_id is not null or m.devolucion_compra_id is not null then pv.nombre
      end as tercero,
      case
        when m.tipo = 'ajuste' then m.motivo
        when m.remito_id is not null then re.motivo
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
