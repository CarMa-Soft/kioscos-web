-- =====================================================================
-- Módulo "reparto", tercera parte: la RENDICIÓN. Cuando el repartidor vuelve, el dueño rinde la salida:
--   - cada parada entregada se registra como VENTA del cliente (registrar_venta, con la clave de la parada: no se registra dos
--     veces), con lo que dejó al precio de la parada (sin promociones: se cobró lo que dice la hoja), sus envases (el depósito o
--     la venta del envase se cobran como renglón) y sus pagos: lo cobrado en efectivo y por transferencia, y el resto a cuenta (fiado);
--   - si cobró más de lo que dejó, lo de más es un pago a la cuenta del cliente (cobrar_cliente);
--   - todo entra a la caja del turno abierto, y se anota el efectivo que entregó el repartidor (la diferencia queda a la vista).
-- No se puede rendir con paradas pendientes. Solo el dueño.
-- =====================================================================

-- Lo que se cobra por los envases de una parada (depósito o venta de los que deja de más), como renglones de la venta
create or replace function public.cargos_envases_parada(p_cliente_id bigint, p_envases jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare e jsonb; t public.envase_tipos; v_modo text; v_dif integer; r jsonb := '[]';
begin
  for e in select value from jsonb_array_elements(case when jsonb_typeof(p_envases) = 'array' then p_envases else '[]'::jsonb end) loop
    select * into t from public.envase_tipos where id = (e ->> 'tipo_id')::bigint;
    continue when not found;
    v_dif := coalesce((e ->> 'entregados')::int, 0) - coalesce((e ->> 'retirados')::int, 0);
    continue when v_dif <= 0;
    v_modo := coalesce(nullif(e ->> 'modo', ''), (select modo_envase from public.clientes where id = p_cliente_id), t.modo);
    if v_modo = 'deposito' and t.precio_deposito > 0 then
      r := r || jsonb_build_array(jsonb_build_object('nombre', 'Depósito ' || t.nombre || case when v_dif > 1 then ' ×' || v_dif else '' end,
        'importe', round(v_dif * t.precio_deposito, 2), 'envase', true));
    elsif v_modo = 'venta' and t.precio_venta > 0 then
      r := r || jsonb_build_array(jsonb_build_object('nombre', 'Envase ' || t.nombre || case when v_dif > 1 then ' ×' || v_dif else '' end,
        'importe', round(v_dif * t.precio_venta, 2), 'envase', true));
    end if;
  end loop;
  return r;
end;
$$;

-- Rendir una salida. p: { efectivo_contado, notas? }
create or replace function public.rendir_salida(p_id bigint, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin(); s public.salidas; pa public.salida_paradas;
  v_items jsonb; v_cargos jsonb; v_total numeric; v_ef numeric; v_tr numeric; v_fiado numeric; v_pagos jsonb; v_extra numeric;
  v_promos bigint[]; r jsonb; v_ventas integer := 0; v_total_ventas numeric := 0; v_contado numeric; v_esperado numeric := 0;
  v_pendientes integer;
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

  update public.salidas set estado = 'rendida', rendida = now(), rendida_por = v_u, efectivo_contado = v_contado,
      notas = nullif(left(btrim(coalesce(p ->> 'notas', '')), 500), '')
    where id = s.id;
  return jsonb_build_object('salida', public.salida(s.id), 'ventas', v_ventas, 'total_ventas', v_total_ventas,
    'efectivo_esperado', v_esperado, 'efectivo_contado', v_contado, 'diferencia', v_contado - v_esperado);
end;
$$;

-- Anular una salida que no se usó (solo dueño, sin rendir): por ejemplo, si se salió con el recorrido equivocado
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
  update public.salidas set estado = 'anulada' where id = s.id;
  return jsonb_build_object('id', s.id, 'estado', 'anulada');
end;
$$;

revoke all on function public.cargos_envases_parada(bigint, jsonb) from public, anon, authenticated;
revoke all on function public.rendir_salida(bigint, jsonb), public.anular_salida(bigint) from public, anon;
grant execute on function public.rendir_salida(bigint, jsonb), public.anular_salida(bigint) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 52, 'hora', now());
$$;
