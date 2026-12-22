-- =====================================================================
-- Recepción de mercadería (depósito): quien recibe cuenta lo que llegó y el stock entra al confirmar. Queda como una compra con
-- factura pendiente; el dueño ve las diferencias, puede corregir lo contado y después carga la factura.
-- La puede hacer un empleado si el dueño lo permite (config recibe_empleado; en el rubro mayorista viene permitido). No ve costos.
-- =====================================================================
alter table public.compras
  add column recepcion jsonb,   -- null = compra cargada a mano. {rotos, no_cargados, proveedor (escrito a mano), corregida: {fecha, usuario, contado}}
  add column clave uuid;        -- la del celular: mandarla dos veces no recibe dos veces
create unique index compras_clave on public.compras (negocio_id, clave) where clave is not null;

create or replace function public.puede_recibir()
returns boolean language sql stable security definer set search_path = '' as $$
  select public.es_admin() or coalesce(
    (select c.valor = 'true'::jsonb from public.config c where c.negocio_id = public.requiere_negocio() and c.clave = 'recibe_empleado'),
    (select n.rubro = 'mayorista' from public.negocios n where n.id = public.requiere_negocio()), false);
$$;

create or replace function public.requiere_recibir()
returns bigint language plpgsql stable security definer set search_path = '' as $$
declare v_u bigint := public.requiere_usuario();
begin
  if not public.puede_recibir() then raise exception 'No tenés permiso para recibir mercadería: pedíselo al dueño' using errcode = '42501'; end if;
  return v_u;
end;
$$;

-- Lo que ve quien recibe: sin costos, totales ni saldos
create or replace function public.recepcion_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'fecha', c.fecha, 'usuario', public.nombre_usuario(c.usuario_id),
    'proveedor', coalesce((select p.nombre from public.proveedores p where p.id = c.proveedor_id), c.recepcion ->> 'proveedor'),
    'remito', c.remito, 'comprobante', c.comprobante, 'notas', c.notas, 'factura_pendiente', c.factura_pendiente, 'anulada', c.anulada,
    'rotos', coalesce(c.recepcion -> 'rotos', '[]'::jsonb), 'no_cargados', coalesce(c.recepcion -> 'no_cargados', '[]'::jsonb),
    'corregida', c.recepcion ? 'corregida',
    'items', coalesce((select jsonb_agg(jsonb_build_object('producto_id', i.producto_id, 'nombre', i.nombre, 'cantidad', i.cantidad) order by i.id)
                       from public.compra_items i where i.compra_id = c.id), '[]'::jsonb))
  from public.compras c where c.id = p_id;
$$;

-- La pantalla: los proveedores (solo el nombre) y lo recibido en los últimos 30 días
create or replace function public.recepciones()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_recibir();
  return jsonb_build_object(
    'proveedores', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) order by lower(p.nombre))
                             from public.proveedores p where p.negocio_id = v_neg and p.activo), '[]'::jsonb),
    'recepciones', coalesce((select jsonb_agg(public.recepcion_json(x.id) order by x.id desc)
                             from (select id from public.compras where negocio_id = v_neg and recepcion is not null and fecha > now() - interval '30 days'
                                   order by id desc limit 60) x), '[]'::jsonb));
end;
$$;

-- p: {clave, proveedor_id | proveedor (escrito), remito, notas, forzar, items: [{producto_id, cantidad, rotos}], no_cargados: [{codigo, nombre, cantidad}]}
-- cantidad = lo que entra bien; rotos = lo que vino roto o vencido y no entra al stock.
-- Si ese remito del proveedor ya se recibió, devuelve {repetido} sin anotar nada (con forzar, sí).
create or replace function public.recibir_mercaderia(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_recibir(); r public.proveedores; c public.compras; it record; x public.productos;
  v_clave uuid; v_prov bigint := nullif(p ->> 'proveedor_id', '')::bigint; v_nom text := nullif(left(btrim(coalesce(p ->> 'proveedor', '')), 80), '');
  v_rem text := nullif(left(btrim(coalesce(p ->> 'remito', '')), 60), ''); v_costo numeric; v_total numeric := 0; v_rotos jsonb := '[]'; v_no jsonb; v_otra bigint; v_motivo text;
begin
  perform 1 from public.negocios where id = v_neg for update;
  begin v_clave := nullif(p ->> 'clave', '')::uuid; exception when others then raise exception 'Clave inválida' using errcode = '22023'; end;
  if v_clave is null then raise exception 'Falta la clave de la recepción' using errcode = '22023'; end if;
  select id into v_otra from public.compras where negocio_id = v_neg and clave = v_clave;
  if found then return public.recepcion_json(v_otra); end if;
  if v_prov is not null then r := public.requiere_proveedor(v_prov); v_nom := null;
  elsif v_nom is null then raise exception 'Elegí el proveedor' using errcode = '22023'; end if;
  if jsonb_typeof(p -> 'items') is distinct from 'array' then raise exception 'La recepción no tiene productos' using errcode = '22023'; end if;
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

  insert into public.compras (negocio_id, proveedor_id, comprobante, remito, factura_pendiente, fecha_factura, vencimiento, notas, total, usuario_id, clave, recepcion)
    values (v_neg, r.id, '', v_rem, true, null, public.hoy_negocio(v_neg) + coalesce(r.plazo, 0), nullif(left(btrim(coalesce(p ->> 'notas', '')), 300), ''), 0, v_u, v_clave, '{}')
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

-- El dueño corrige lo contado, mientras falte la factura. p: {id, proveedor_id?, items: [{producto_id, cantidad}], resueltos?}
-- items = cómo queda la recepción entera (lo que no viene, se saca). resueltos: true = lo "no cargado" ya se agregó.
create or replace function public.corregir_recepcion(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); c public.compras; r public.proveedores; it record; x public.productos;
  v_costo numeric; v_total numeric; v_dif numeric; v_contado jsonb;
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into c from public.compras where id = nullif(p ->> 'id', '')::bigint and negocio_id = v_neg for update;
  if not found or c.recepcion is null then raise exception 'Recepción no encontrada' using errcode = 'P0002'; end if;
  if c.anulada then raise exception 'La recepción está anulada' using errcode = 'P0001'; end if;
  if not c.factura_pendiente then raise exception 'Ya tiene la factura cargada: la diferencia se arregla con una devolución o un ajuste de stock' using errcode = 'P0001'; end if;
  if exists (select 1 from public.devoluciones_compra where compra_id = c.id) then raise exception 'Ya tiene devoluciones: no se puede corregir' using errcode = 'P0001'; end if;
  if jsonb_typeof(p -> 'items') is distinct from 'array' then raise exception 'La recepción no tiene productos' using errcode = '22023'; end if;
  if exists (select 1 from jsonb_array_elements(p -> 'items') i where coalesce(public.num(i, 'cantidad', 'Cantidad'), -1) < 0) then
    raise exception 'Revisá las cantidades' using errcode = '22023';
  end if;
  if c.proveedor_id is null and nullif(p ->> 'proveedor_id', '') is not null then
    r := public.requiere_proveedor((p ->> 'proveedor_id')::bigint);
    c.recepcion := c.recepcion - 'proveedor';
    update public.compras set proveedor_id = r.id, vencimiento = (fecha at time zone public.zona_horaria(v_neg))::date + coalesce(r.plazo, 0) where id = c.id;
    c.proveedor_id := r.id;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('producto_id', producto_id, 'nombre', nombre, 'cantidad', cantidad) order by id), '[]'::jsonb) into v_contado
    from public.compra_items where compra_id = c.id;
  for it in
    select coalesce(n.pid, a.producto_id) pid, coalesce(n.cant, 0) cant, coalesce(a.cantidad, 0) antes, a.id item_id
      from (select nullif(i ->> 'producto_id', '')::bigint pid, round(sum(public.num(i, 'cantidad', 'Cantidad')), 3) cant from jsonb_array_elements(p -> 'items') i group by 1) n
      full join (select * from public.compra_items where compra_id = c.id) a on a.producto_id = n.pid
      order by a.id nulls last, n.pid loop
    select * into x from public.productos where id = it.pid and negocio_id = v_neg for update;
    if not found then raise exception 'Producto no encontrado' using errcode = 'P0002'; end if;
    if it.item_id is null and it.cant > 0 then
      v_costo := coalesce((select ultimo_costo from public.producto_proveedores where producto_id = x.id and proveedor_id = c.proveedor_id), x.costo, 0);
      insert into public.compra_items (negocio_id, compra_id, producto_id, nombre, cantidad, costo, costo_anterior, precio_anterior)
        values (v_neg, c.id, x.id, x.nombre, it.cant, v_costo, x.costo, x.precio);
    elsif it.cant = 0 then delete from public.compra_items where id = it.item_id;
    elsif it.cant <> it.antes then update public.compra_items set cantidad = it.cant where id = it.item_id;
    end if;
    if it.cant > 0 and c.proveedor_id is not null then
      insert into public.producto_proveedores (negocio_id, producto_id, proveedor_id, ultima_compra) values (v_neg, x.id, c.proveedor_id, c.fecha)
        on conflict (producto_id, proveedor_id) do nothing;
      update public.productos set proveedor_id = c.proveedor_id where id = x.id and proveedor_id is null;
    end if;
    continue when it.cant = it.antes;
    update public.productos set stock = stock + it.cant - it.antes where id = x.id;
    insert into public.movimientos_stock (negocio_id, producto_id, cantidad, motivo, usuario_id, tipo, compra_id)
      values (v_neg, x.id, it.cant - it.antes, 'Corrección de la recepción' || coalesce(' (remito ' || c.remito || ')', ''), v_u, 'compra', c.id);
  end loop;
  select coalesce(sum(round(cantidad * costo, 2)), 0) into v_total from public.compra_items where compra_id = c.id;
  if coalesce((p ->> 'resueltos')::boolean, false) then c.recepcion := c.recepcion || '{"no_cargados": []}'; end if;
  update public.compras set total = v_total, recepcion = c.recepcion || jsonb_build_object('corregida', jsonb_build_object('fecha', now(),
      'usuario', public.nombre_usuario(v_u), 'contado', coalesce(c.recepcion #> '{corregida,contado}', v_contado))) where id = c.id;   -- "contado": lo del primero que contó
  if c.proveedor_id is not null then
    v_dif := v_total - (select coalesce(sum(monto), 0) from public.cc_prov where compra_id = c.id and tipo in ('compra', 'ajuste'));
    if v_dif <> 0 then
      insert into public.cc_prov (negocio_id, proveedor_id, tipo, monto, concepto, compra_id, usuario_id)
        values (v_neg, c.proveedor_id, case when exists (select 1 from public.cc_prov where compra_id = c.id) then 'ajuste' else 'compra' end, v_dif,
                'Corrección de la recepción' || coalesce(' remito ' || c.remito, ''), c.id, v_u);
      if v_dif < 0 then perform public.recortar_aplicaciones(c.id); end if;
    end if;
  end if;
  return public.compra_json(c.id);
end;
$$;

-- Compras: la recepción viaja con la compra
create or replace function public.compra_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'fecha', c.fecha, 'proveedor_id', c.proveedor_id,
    'proveedor', (select p.nombre from public.proveedores p where p.id = c.proveedor_id),
    'comprobante', c.comprobante, 'remito', c.remito, 'factura_pendiente', c.factura_pendiente, 'fecha_factura', c.fecha_factura,
    'vencimiento', c.vencimiento, 'factura_fecha', c.factura_fecha, 'factura_por', case when c.factura_por is not null then public.nombre_usuario(c.factura_por) end,
    'notas', c.notas, 'recepcion', c.recepcion, 'total', c.total, 'pagada_caja', c.pagada_caja, 'forma', c.forma,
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
      'devuelto', (select coalesce(sum(d.total), 0) from public.devoluciones_compra d where d.compra_id = c.id),
      'items', (select count(*) from public.compra_items i where i.compra_id = c.id))
      order by coalesce(c.fecha_factura, (c.fecha at time zone v_tz)::date) desc, c.id desc)
    from public.compras c where c.negocio_id = v_neg
      and (c.id >= coalesce((select id from public.compras where negocio_id = v_neg order by id desc offset 299 limit 1), 0)
           or (c.factura_pendiente and not c.anulada))), '[]'::jsonb);
end;
$$;

create or replace function public.cargar_factura_compra(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); c public.compras; x jsonb; i public.compra_items;
  v_costo numeric; v_precio numeric; v_total numeric; v_dif numeric; v_ff date; v_venc date; v_plazo integer; v_nro text := left(btrim(coalesce(p ->> 'comprobante', '')), 60);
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
  v_total := round(coalesce(public.num(p, 'total', 'Total'), (select coalesce(sum(round(cantidad * costo, 2)), 0) from public.compra_items where compra_id = c.id)), 2);
  if v_total < 0 then raise exception 'El total no puede ser negativo' using errcode = '22023'; end if;
  v_plazo := (select plazo from public.proveedores where id = c.proveedor_id);
  begin
    v_ff := coalesce(nullif(p ->> 'fecha_factura', '')::date, public.hoy_negocio(v_neg));
    v_venc := coalesce(nullif(p ->> 'vencimiento', '')::date, v_ff + coalesce(v_plazo, 0));
  exception when invalid_datetime_format or datetime_field_overflow then
    raise exception 'Revisá las fechas' using errcode = '22023';
  end;
  update public.compras set comprobante = v_nro, fecha_factura = v_ff, vencimiento = v_venc, total = v_total, factura_pendiente = false,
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
  return public.compra_json(c.id) || jsonb_build_object('diferencia', v_dif);
end;
$$;

revoke all on function public.puede_recibir(), public.requiere_recibir(), public.recepcion_json(bigint), public.recepciones(), public.recibir_mercaderia(jsonb),
  public.corregir_recepcion(jsonb) from public, anon, authenticated;
grant execute on function public.recepciones(), public.recibir_mercaderia(jsonb), public.corregir_recepcion(jsonb) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 76, 'hora', now());
$$;
