-- =====================================================================
-- Módulo "reparto": rendir varias hojas de ruta juntas (por repartidor).
--   rendir_salidas({ grupos: [{ ids: [..], efectivo_contado }], notas }): todo o nada, en una sola transacción.
--   Cada grupo es lo de un repartidor: se cuenta su efectivo una vez. Se reparte entre sus hojas en orden: a cada una lo que
--   tenía que entregar (mientras alcance) y la última se queda con lo que sobra; así cada hoja guarda su diferencia.
-- =====================================================================
create or replace function public.rendir_salidas(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); g jsonb; v_ids bigint[]; v_contado numeric; v_resto numeric; v_esp numeric; v_c numeric;
  r jsonb; k integer; v_ventas integer := 0; v_total numeric := 0; v_esperado numeric := 0; v_contado_tot numeric := 0; v_hojas integer := 0;
begin
  perform public.requiere_admin();
  perform public.requiere_modulo('reparto');
  if jsonb_typeof(p -> 'grupos') <> 'array' or jsonb_array_length(p -> 'grupos') = 0 then
    raise exception 'Elegí qué hojas de ruta rendir' using errcode = '22023';
  end if;
  for g in select * from jsonb_array_elements(p -> 'grupos') loop
    select array_agg(x::bigint order by o) into v_ids from jsonb_array_elements_text(g -> 'ids') with ordinality t(x, o);
    if v_ids is null then raise exception 'Elegí qué hojas de ruta rendir' using errcode = '22023'; end if;
    if (select count(distinct x) from unnest(v_ids) x) <> cardinality(v_ids) then raise exception 'Hoja de ruta repetida' using errcode = '22023'; end if;
    v_contado := round(public.num(g, 'efectivo_contado', 'Efectivo que entregó'), 2);
    if v_contado is null or v_contado < 0 then raise exception 'Poné el efectivo que entregó el repartidor' using errcode = '22023'; end if;
    v_resto := v_contado;
    for k in 1 .. cardinality(v_ids) loop
      if not exists (select 1 from public.salidas where id = v_ids[k] and negocio_id = v_neg) then
        raise exception 'Salida no encontrada' using errcode = 'P0002';
      end if;
      select coalesce(sum(efectivo), 0) into v_esp from public.salida_paradas where salida_id = v_ids[k] and estado = 'entregado' and venta_id is null;
      v_c := case when k = cardinality(v_ids) then v_resto else least(v_esp, v_resto) end;
      v_resto := v_resto - v_c;
      r := public.rendir_salida(v_ids[k], jsonb_build_object('efectivo_contado', v_c, 'notas', p ->> 'notas'));
      v_ventas := v_ventas + (r ->> 'ventas')::int; v_total := v_total + (r ->> 'total_ventas')::numeric;
      v_esperado := v_esperado + (r ->> 'efectivo_esperado')::numeric; v_hojas := v_hojas + 1;
    end loop;
    v_contado_tot := v_contado_tot + v_contado;
  end loop;
  return jsonb_build_object('hojas', v_hojas, 'ventas', v_ventas, 'total_ventas', v_total, 'efectivo_esperado', v_esperado,
    'efectivo_contado', v_contado_tot, 'diferencia', v_contado_tot - v_esperado);
end;
$$;
revoke all on function public.rendir_salidas(jsonb) from public, anon;
grant execute on function public.rendir_salidas(jsonb) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 61, 'hora', now());
$$;
