-- =====================================================================
-- Módulo "reparto": ubicación.
--   - La ubicación exacta de cada cliente (clientes.lat/lng): el repartidor la guarda en la puerta ("Guardar ubicación", con el
--     GPS del celular) o se borra. Con ella, "Cómo llegar" y la ruta en Google Maps van al punto exacto.
--   - Dónde estaba el celular al marcar cada parada (salida_paradas.marcada_lat/lng/precision): solo al marcar (nunca de forma
--     continua) y si el repartidor dio permiso al navegador; se ve en la rendición. Sin permiso, todo funciona igual.
-- =====================================================================
alter table public.clientes add column lat numeric(9, 6) check (lat between -90 and 90), add column lng numeric(9, 6) check (lng between -180 and 180);
alter table public.salida_paradas add column marcada_lat numeric(9, 6), add column marcada_lng numeric(9, 6), add column marcada_precision integer;

-- Guardar (o borrar, con null) la ubicación de un cliente. Cualquiera, con el módulo reparto.
create or replace function public.ubicar_cliente(p_cliente_id bigint, p_lat numeric, p_lng numeric)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_modulo('reparto');
  perform public.requiere_usuario();
  if (p_lat is null) <> (p_lng is null) or abs(p_lat) > 90 or abs(p_lng) > 180 or (p_lat = 0 and p_lng = 0) then
    raise exception 'Ubicación inválida' using errcode = '22023';
  end if;
  update public.clientes set lat = round(p_lat, 6), lng = round(p_lng, 6) where id = p_cliente_id and negocio_id = v_neg;
  if not found then raise exception 'Cliente no encontrado' using errcode = 'P0002'; end if;
  return jsonb_build_object('cliente_id', p_cliente_id, 'lat', round(p_lat, 6), 'lng', round(p_lng, 6));
end;
$$;

-- Marcar una parada: como antes, y además dónde estaba el celular (p.ubicacion: { lat, lng, precision }, opcional)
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
      v_items := v_items || jsonb_build_array(jsonb_build_object('producto_id', pr.id, 'nombre', pr.nombre, 'cantidad', v_cant, 'precio', v_precio));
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

-- La salida: como antes, con la ubicación del cliente y la de cada marca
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
    'paradas', coalesce((select jsonb_agg(jsonb_build_object('id', pa.id, 'orden', pa.orden, 'estado', pa.estado,
        'cliente_id', c.id, 'cliente', c.nombre, 'direccion', c.direccion, 'lat', c.lat, 'lng', c.lng,
        'marcada_lat', pa.marcada_lat, 'marcada_lng', pa.marcada_lng, 'marcada_precision', pa.marcada_precision, 'telefono', c.telefono, 'notas_cliente', c.notas,
        'pedido', pa.pedido, 'items', pa.items, 'envases', pa.envases, 'efectivo', pa.efectivo, 'transferencia', pa.transferencia,
        'importe', public.importe_parada(pa.items), 'nota', pa.nota, 'marcada', pa.marcada, 'venta_id', pa.venta_id,
        'saldo', public.saldo_cliente(c.id),
        'pedidos', (select coalesce(jsonb_agg(jsonb_build_object('id', pr.id, 'nota', pr.nota,
            'items', (select coalesce(jsonb_agg(jsonb_build_object('nombre', p.nombre, 'cantidad', (x ->> 'cantidad')::numeric)), '[]'::jsonb)
              from jsonb_array_elements(pr.items) x join public.productos p on p.id = (x ->> 'producto_id')::bigint))), '[]'::jsonb)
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

-- La ficha del cliente: como antes, con su ubicación
create or replace function public.reparto_cliente(p_cliente_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_modulo('reparto');
  if not exists (select 1 from public.clientes where id = p_cliente_id and negocio_id = v_neg) then
    raise exception 'Cliente no encontrado' using errcode = 'P0002';
  end if;
  return jsonb_build_object('cliente_id', p_cliente_id,
    'lat', (select lat from public.clientes where id = p_cliente_id), 'lng', (select lng from public.clientes where id = p_cliente_id),
    'recorridos', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'nombre', r.nombre, 'dias', to_jsonb(r.dias), 'orden', rc.orden,
        'de', (select count(*) from public.recorrido_clientes x where x.recorrido_id = r.id)) order by lower(r.nombre))
      from public.recorrido_clientes rc join public.recorridos r on r.id = rc.recorrido_id
      where rc.cliente_id = p_cliente_id and r.activo), '[]'::jsonb),
    'pedido', public.pedido_fijo_json(p_cliente_id));
end;
$$;

revoke all on function public.ubicar_cliente(bigint, numeric, numeric) from public, anon;
grant execute on function public.ubicar_cliente(bigint, numeric, numeric) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 55, 'hora', now());
$$;
