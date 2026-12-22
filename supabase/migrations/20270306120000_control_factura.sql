-- =====================================================================
-- Control contra la factura (recepción de mercadería, etapa 3). Al cargar la factura se guarda lo que facturan de cada producto si
-- no es lo que entró (compra_items.facturado) y lo que facturan y no llegó (compras.factura_extra). La deuda es el total de la
-- factura. Lo que hay que reclamarle al proveedor queda anotado (reclamos_compra) y no toca la cuenta hasta que llega la nota de
-- crédito: ahí baja lo que se le debe por esa compra.
-- =====================================================================
alter table public.compra_items add column facturado numeric(14, 3) check (facturado >= 0);   -- null: lo mismo que entró
alter table public.compras add column factura_extra jsonb;   -- [{nombre, cantidad, costo}]

create table public.reclamos_compra (
  id bigint generated always as identity primary key,
  negocio_id uuid not null references public.negocios (id) on delete cascade,
  compra_id bigint not null,
  monto numeric(14, 2) not null check (monto > 0),
  motivo text,
  fecha timestamptz not null default now(),
  usuario_id bigint not null,
  estado text not null default 'pendiente' check (estado in ('pendiente', 'acreditado', 'descartado')),
  acreditado numeric(14, 2),
  nota_credito text,
  resuelto_fecha timestamptz,
  resuelto_por bigint,
  foreign key (compra_id, negocio_id) references public.compras (id, negocio_id),
  foreign key (usuario_id, negocio_id) references public.usuarios (id, negocio_id),
  foreign key (resuelto_por, negocio_id) references public.usuarios (id, negocio_id)
);
create unique index reclamos_compra_pendiente on public.reclamos_compra (compra_id) where estado = 'pendiente';   -- uno por vez
create index reclamos_compra_compra on public.reclamos_compra (compra_id);
alter table public.reclamos_compra enable row level security;
revoke all on public.reclamos_compra from anon, authenticated;

-- Anota lo que hay que reclamar de una compra, o cambia el que está pendiente
create or replace function public.guardar_reclamo(p_compra_id bigint, p_monto numeric, p_motivo text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); c public.compras; v_monto numeric := round(p_monto, 2);
  v_motivo text := nullif(left(btrim(coalesce(p_motivo, '')), 300), '');
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into c from public.compras where id = p_compra_id and negocio_id = v_neg for update;
  if not found then raise exception 'Compra no encontrada' using errcode = 'P0002'; end if;
  if c.anulada then raise exception 'La compra está anulada' using errcode = 'P0001'; end if;
  if c.factura_pendiente then raise exception 'Primero cargá la factura' using errcode = 'P0001'; end if;
  if c.proveedor_id is null then raise exception 'La compra no tiene proveedor: no hay a quién reclamarle' using errcode = 'P0001'; end if;
  if v_monto is null or v_monto <= 0 then raise exception 'Poné el importe del reclamo' using errcode = '22023'; end if;
  if v_monto > c.total then raise exception 'El reclamo no puede ser mayor que la factura' using errcode = '22023'; end if;
  update public.reclamos_compra set monto = v_monto, motivo = v_motivo where compra_id = c.id and estado = 'pendiente';
  if not found then
    insert into public.reclamos_compra (negocio_id, compra_id, monto, motivo, usuario_id) values (v_neg, c.id, v_monto, v_motivo, v_u);
  end if;
  return public.compra_json(c.id);
end;
$$;

-- Llegó la nota de crédito (p_acreditado: por cuánto) o el proveedor no lo reconoce (0)
create or replace function public.resolver_reclamo(p_id bigint, p_acreditado numeric, p_nota text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); q public.reclamos_compra; c public.compras;
  v_monto numeric := round(p_acreditado, 2); v_nota text := nullif(left(btrim(coalesce(p_nota, '')), 60), ''); v_deuda numeric;
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into q from public.reclamos_compra where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'Reclamo no encontrado' using errcode = 'P0002'; end if;
  select * into c from public.compras where id = q.compra_id for update;
  if c.anulada then raise exception 'La compra está anulada' using errcode = 'P0001'; end if;
  if q.estado <> 'pendiente' then raise exception 'Ese reclamo ya está resuelto' using errcode = 'P0001'; end if;
  if v_monto is null or v_monto < 0 then raise exception 'Revisá el importe de la nota de crédito' using errcode = '22023'; end if;
  if v_monto > 0 then
    select coalesce(sum(monto), 0) into v_deuda from public.cc_prov where compra_id = c.id and tipo in ('compra', 'ajuste');
    if v_monto > v_deuda then raise exception 'La nota de crédito no puede ser mayor que la factura' using errcode = '22023'; end if;
    insert into public.cc_prov (negocio_id, proveedor_id, tipo, monto, concepto, compra_id, usuario_id)
      values (v_neg, c.proveedor_id, 'ajuste', -v_monto, 'Nota de crédito' || coalesce(' ' || v_nota, '') || coalesce(' · factura ' || nullif(c.comprobante, ''), ''), c.id, v_u);
    perform public.recortar_aplicaciones(c.id);   -- si ya estaba pagada, lo que sobra queda a favor
  end if;
  update public.reclamos_compra set estado = case when v_monto > 0 then 'acreditado' else 'descartado' end, acreditado = v_monto, nota_credito = v_nota,
      resuelto_fecha = now(), resuelto_por = v_u where id = q.id;
  return public.compra_json(c.id);
end;
$$;

-- Se resolvió por error: vuelve a estar pendiente y, si se había acreditado, la deuda vuelve
create or replace function public.reabrir_reclamo(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); q public.reclamos_compra; c public.compras;
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into q from public.reclamos_compra where id = p_id and negocio_id = v_neg for update;
  if not found then raise exception 'Reclamo no encontrado' using errcode = 'P0002'; end if;
  select * into c from public.compras where id = q.compra_id for update;
  if c.anulada then raise exception 'La compra está anulada' using errcode = 'P0001'; end if;
  if q.estado = 'pendiente' then raise exception 'Ese reclamo ya está pendiente' using errcode = 'P0001'; end if;
  if exists (select 1 from public.reclamos_compra where compra_id = c.id and estado = 'pendiente') then raise exception 'La compra ya tiene otro reclamo pendiente' using errcode = 'P0001'; end if;
  if q.acreditado > 0 then
    insert into public.cc_prov (negocio_id, proveedor_id, tipo, monto, concepto, compra_id, usuario_id)
      values (v_neg, c.proveedor_id, 'ajuste', q.acreditado, 'Se deshizo la nota de crédito' || coalesce(' ' || q.nota_credito, ''), c.id, v_u);
  end if;
  update public.reclamos_compra set estado = 'pendiente', acreditado = null, nota_credito = null, resuelto_fecha = null, resuelto_por = null where id = q.id;
  return public.compra_json(c.id);
end;
$$;

create or replace function public.cargar_factura_compra(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); c public.compras; x jsonb; i public.compra_items;
  v_costo numeric; v_precio numeric; v_total numeric; v_dif numeric; v_ff date; v_venc date; v_plazo integer; v_fact numeric; v_extra jsonb := '[]'; v_nom text; v_nro text := left(btrim(coalesce(p ->> 'comprobante', '')), 60);
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into c from public.compras where id = nullif(p ->> 'id', '')::bigint and negocio_id = v_neg for update;
  if not found then raise exception 'Compra no encontrada' using errcode = 'P0002'; end if;
  if c.anulada then raise exception 'La compra está anulada' using errcode = 'P0001'; end if;
  if not c.factura_pendiente then raise exception 'Esta compra ya tiene la factura cargada' using errcode = 'P0001'; end if;
  if v_nro = '' then raise exception 'Poné el número de la factura' using errcode = '22023'; end if;
  for x in select value from jsonb_array_elements(coalesce(p -> 'items', '[]')) loop
    select * into i from public.compra_items where id = nullif(x ->> 'id', '')::bigint and compra_id = c.id;
    if not found then raise exception 'Hay un producto que no es de esta compra' using errcode = 'P0002'; end if;
    -- lo que dice la factura, si no es lo mismo que entró (el stock no cambia)
    v_fact := round(public.num(x, 'facturado', 'Cantidad facturada de ' || i.nombre), 3);
    if v_fact < 0 then raise exception 'La cantidad facturada de % no puede ser negativa', i.nombre using errcode = '22023'; end if;
    update public.compra_items set facturado = nullif(v_fact, i.cantidad) where id = i.id;
    v_costo := round(public.num(x, 'costo', 'Costo de ' || i.nombre), 2);
    if v_costo is not null and v_costo < 0 then raise exception 'El costo de % no puede ser negativo', i.nombre using errcode = '22023'; end if;
    if v_costo is not null and (v_costo <> i.costo or c.recepcion is not null) then   -- recibida en el depósito: el costo era estimado y no se tocó el del producto
      update public.compra_items set costo = v_costo, costo_remito = case when v_costo <> i.costo then coalesce(costo_remito, i.costo) else costo_remito end where id = i.id;
      if v_costo > 0 and not exists (select 1 from public.compra_items ci join public.compras k on k.id = ci.compra_id
                                     where ci.producto_id = i.producto_id and k.id > c.id and not k.anulada) then
        update public.productos set costo = v_costo where id = i.producto_id;
      end if;
      if c.proveedor_id is not null and v_costo > 0 and not exists (select 1 from public.compra_items ci join public.compras k on k.id = ci.compra_id
                                     where ci.producto_id = i.producto_id and k.proveedor_id = c.proveedor_id and k.id > c.id and not k.anulada) then
        update public.producto_proveedores set ultimo_costo = v_costo where producto_id = i.producto_id and proveedor_id = c.proveedor_id;
      end if;
    end if;
    v_precio := round(public.num(x, 'precio_nuevo', 'Precio de ' || i.nombre), 2);
    if v_precio is not null then
      if v_precio <= 0 then raise exception 'Revisá el precio de %', i.nombre using errcode = '22023'; end if;
      update public.compra_items set precio_nuevo = v_precio where id = i.id;
      update public.productos set precio = v_precio where id = i.producto_id;
    end if;
  end loop;
  -- lo que facturan y no llegó: no es un renglón de la compra (no entró), pero está en el total
  for x in select value from jsonb_array_elements(case when jsonb_typeof(p -> 'extras') = 'array' then p -> 'extras' else '[]'::jsonb end) loop
    v_nom := left(btrim(coalesce(x ->> 'nombre', '')), 120);
    v_fact := round(public.num(x, 'cantidad', 'Cantidad'), 3); v_costo := round(public.num(x, 'costo', 'Costo'), 2);
    if v_nom = '' then raise exception 'Poné qué es lo que facturan y no llegó' using errcode = '22023'; end if;
    if v_fact is null or v_fact <= 0 then raise exception 'Revisá la cantidad de %', v_nom using errcode = '22023'; end if;
    if v_costo is null or v_costo < 0 then raise exception 'Revisá el costo de %', v_nom using errcode = '22023'; end if;
    v_extra := v_extra || jsonb_build_object('nombre', v_nom, 'cantidad', v_fact, 'costo', v_costo);
  end loop;
  v_total := round(coalesce(public.num(p, 'total', 'Total'), (select coalesce(sum(round(coalesce(facturado, cantidad) * costo, 2)), 0) from public.compra_items where compra_id = c.id)
    + (select coalesce(sum(round((e ->> 'cantidad')::numeric * (e ->> 'costo')::numeric, 2)), 0) from jsonb_array_elements(v_extra) e)), 2);
  if v_total < 0 then raise exception 'El total no puede ser negativo' using errcode = '22023'; end if;
  v_plazo := (select plazo from public.proveedores where id = c.proveedor_id);
  begin
    v_ff := coalesce(nullif(p ->> 'fecha_factura', '')::date, public.hoy_negocio(v_neg));
    v_venc := coalesce(nullif(p ->> 'vencimiento', '')::date, v_ff + coalesce(v_plazo, 0));
  exception when invalid_datetime_format or datetime_field_overflow then
    raise exception 'Revisá las fechas' using errcode = '22023';
  end;
  update public.compras set comprobante = v_nro, fecha_factura = v_ff, vencimiento = v_venc, total = v_total, factura_pendiente = false, factura_extra = nullif(v_extra, '[]'::jsonb),
      factura_fecha = now(), factura_por = v_u, notas = case when p ? 'notas' then nullif(left(btrim(coalesce(p ->> 'notas', '')), 300), '') else notas end
    where id = c.id;
  -- la caja no se toca; con proveedor, la diferencia queda en su cuenta (más deuda, o a favor)
  v_dif := v_total - c.total;
  if c.proveedor_id is not null and abs(v_dif) > 0.004 and exists (select 1 from public.cc_prov where compra_id = c.id) then
    insert into public.cc_prov (negocio_id, proveedor_id, tipo, monto, concepto, compra_id, usuario_id)
      values (v_neg, c.proveedor_id, 'ajuste', v_dif, 'Factura ' || v_nro || ': el total cambió', c.id, v_u);
    if v_dif < 0 then perform public.recortar_aplicaciones(c.id); end if;
  elsif c.proveedor_id is not null and c.recepcion is not null and v_total > 0 and not exists (select 1 from public.cc_prov where compra_id = c.id) then
    -- recibida sin costos (productos nuevos): recién ahora hay deuda
    insert into public.cc_prov (negocio_id, proveedor_id, tipo, monto, concepto, compra_id, usuario_id)
      values (v_neg, c.proveedor_id, 'compra', v_total, 'Compra ' || v_nro, c.id, v_u);
  end if;
  if jsonb_typeof(p -> 'reclamo') = 'object' then
    perform public.guardar_reclamo(c.id, public.num(p -> 'reclamo', 'monto', 'Importe del reclamo'), p #>> '{reclamo,motivo}');
  end if;
  return public.compra_json(c.id) || jsonb_build_object('diferencia', v_dif);
end;
$$;

create or replace function public.compra_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'fecha', c.fecha, 'proveedor_id', c.proveedor_id,
    'proveedor', (select p.nombre from public.proveedores p where p.id = c.proveedor_id),
    'comprobante', c.comprobante, 'remito', c.remito, 'factura_pendiente', c.factura_pendiente, 'fecha_factura', c.fecha_factura,
    'vencimiento', c.vencimiento, 'factura_fecha', c.factura_fecha, 'factura_por', case when c.factura_por is not null then public.nombre_usuario(c.factura_por) end,
    'notas', c.notas, 'recepcion', c.recepcion, 'factura_extra', coalesce(c.factura_extra, '[]'::jsonb),
    'reclamos', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'estado', q.estado, 'monto', q.monto, 'motivo', q.motivo, 'fecha', q.fecha, 'usuario', public.nombre_usuario(q.usuario_id),
        'acreditado', q.acreditado, 'nota_credito', q.nota_credito, 'resuelto_fecha', q.resuelto_fecha,
        'resuelto_por', case when q.resuelto_por is not null then public.nombre_usuario(q.resuelto_por) end) order by q.id)
      from public.reclamos_compra q where q.compra_id = c.id), '[]'::jsonb),
    'pedido', (select jsonb_build_object('id', pc.id, 'numero', pc.numero) from public.pedidos_compra pc where pc.id = c.pedido_id), 'total', c.total, 'pagada_caja', c.pagada_caja, 'forma', c.forma,
    'usuario', public.nombre_usuario(c.usuario_id), 'anulada', c.anulada, 'anulada_fecha', c.anulada_fecha,
    'anulada_por', case when c.anulada then public.nombre_usuario(c.anulada_por) end,
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'producto_id', i.producto_id, 'nombre', i.nombre, 'cantidad', i.cantidad, 'facturado', i.facturado,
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

create or replace function public.compras()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_tz text;
begin
  perform public.requiere_admin();
  v_tz := public.zona_horaria(v_neg);
  return coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'fecha', c.fecha, 'proveedor_id', c.proveedor_id,
      'proveedor', (select p.nombre from public.proveedores p where p.id = c.proveedor_id),
      'comprobante', c.comprobante, 'remito', c.remito, 'factura_pendiente', c.factura_pendiente, 'fecha_factura', c.fecha_factura,
      'vencimiento', c.vencimiento, 'total', c.total, 'pagada_caja', c.pagada_caja, 'forma', c.forma, 'anulada', c.anulada, 'recepcion', c.recepcion,
      'reclamo', (select q.monto from public.reclamos_compra q where q.compra_id = c.id and q.estado = 'pendiente'),
      'devuelto', (select coalesce(sum(d.total), 0) from public.devoluciones_compra d where d.compra_id = c.id),
      'items', (select count(*) from public.compra_items i where i.compra_id = c.id))
      order by coalesce(c.fecha_factura, (c.fecha at time zone v_tz)::date) desc, c.id desc)
    from public.compras c where c.negocio_id = v_neg
      and (c.id >= coalesce((select id from public.compras where negocio_id = v_neg order by id desc offset 299 limit 1), 0)
           or (c.factura_pendiente and not c.anulada)
           or (not c.anulada and exists (select 1 from public.reclamos_compra q where q.compra_id = c.id and q.estado = 'pendiente')))), '[]'::jsonb);
end;
$$;

revoke all on function public.guardar_reclamo(bigint, numeric, text), public.resolver_reclamo(bigint, numeric, text), public.reabrir_reclamo(bigint) from public, anon, authenticated;
grant execute on function public.guardar_reclamo(bigint, numeric, text), public.resolver_reclamo(bigint, numeric, text), public.reabrir_reclamo(bigint) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 78, 'hora', now());
$$;
