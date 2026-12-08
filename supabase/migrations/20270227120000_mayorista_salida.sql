-- =====================================================================
-- Mayorista, etapa 3: salir a repartir lo pedido.
--   - crear_envio: las paradas quedan en el orden en que vienen los pedidos (la app los manda ordenados por localidad y
--     dirección, o como los acomode el que arma la salida). Antes quedaban en cualquier orden.
--   - salida(): cada parada trae localidad, documento y condición frente al IVA del cliente (para el remito) y el N.º de
--     sus pedidos.
-- =====================================================================

create or replace function public.crear_envio(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); v_id bigint; v_rep bigint; v_cli bigint;
  v_items jsonb := '[]'; it jsonb; v_cant numeric; v_ped bigint;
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
  if v_cli is null and coalesce(jsonb_array_length(case when jsonb_typeof(p -> 'pedidos') = 'array' then p -> 'pedidos' end), 0) = 0 then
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

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 73, 'hora', now());
$$;
