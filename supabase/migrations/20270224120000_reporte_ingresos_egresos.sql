-- Reportes → Ingresos y egresos (solo dueño): la plata que entró y salió en un período, por grupo, por forma de pago y por día.
-- Saldo = ingresos − egresos del período (no es lo que hay en la caja ni en el banco).
-- Sale de los movimientos de caja (ventas, devoluciones, cobros de cuenta corriente, señas, pagos y compras con la caja,
-- movimientos a mano, sobrantes y faltantes del cierre) más lo que se pagó fuera de la caja: pagos a proveedores por
-- transferencia, cheque, etc., y compras sin proveedor pagadas aparte (menos lo devuelto).
-- No entran: las ventas a cuenta corriente (son ingreso cuando se cobran), las compras a cuenta de un proveedor (son egreso
-- cuando se pagan) y el retiro del cierre (es plata que sale de la caja, no un gasto).
-- Los movimientos de caja no se borran: una anulación es otro movimiento al revés, y queda en el día en que se hizo.

create or replace function public.reporte_flujo(p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_tz text; v_d1 timestamptz; v_d2 timestamptz; r jsonb;
begin
  perform public.requiere_admin();
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Rango de fechas inválido' using errcode = '22023'; end if;
  if p_hasta - p_desde > 400 then raise exception 'El período no puede pasar de 400 días' using errcode = '22023'; end if;
  v_tz := public.zona_horaria(v_neg);
  v_d1 := p_desde::timestamp at time zone v_tz;
  v_d2 := (p_hasta + 1)::timestamp at time zone v_tz;

  with m as (
    -- la caja (todas las formas de pago que pasan por la caja del turno)
    select c.fecha, c.tipo, c.concepto, c.forma, c.monto, true as de_caja,
      case
        when c.ajuste then case when c.tipo = 'ingreso' then 'Sobrantes de caja' else 'Faltantes de caja' end
        when c.manual then case when c.tipo = 'ingreso' then 'Ingresos cargados a mano' else 'Gastos y retiros cargados a mano' end
        when c.cc_id is not null then case when c.tipo = 'ingreso' then 'Cobros de cuenta corriente' else 'Otros egresos' end
        when c.cc_prov_id is not null or c.compra_id is not null then
          case when c.tipo = 'ingreso' then 'Devoluciones y anulaciones de proveedores'
               when c.cc_prov_id is not null then 'Pagos a proveedores' else 'Compras pagadas con la caja' end
        when c.venta_id is not null then case when c.tipo = 'ingreso' then 'Ventas' else 'Devoluciones y anulaciones de ventas' end
        when c.concepto like 'Seña encargo%' and c.tipo = 'ingreso' then 'Señas de encargos'
        when c.concepto like 'Devolución seña%' and c.tipo = 'egreso' then 'Señas devueltas'
        else case when c.tipo = 'ingreso' then 'Otros ingresos' else 'Otros egresos' end
      end as grupo
    from public.caja c
    where c.negocio_id = v_neg and c.fecha >= v_d1 and c.fecha < v_d2
    union all
    -- pagos a proveedores fuera de la caja (los anulados no cuentan)
    select p.fecha, 'egreso', 'Pago a ' || pr.nombre || case when p.concepto not in ('', 'Pago') then ' — ' || p.concepto else '' end,
      coalesce(nullif(p.forma, ''), 'Aparte'), -p.monto, false, 'Pagos a proveedores'
    from public.cc_prov p join public.proveedores pr on pr.id = p.proveedor_id and pr.negocio_id = p.negocio_id
    where p.negocio_id = v_neg and p.tipo = 'pago' and not p.de_caja and not p.anulado and p.fecha >= v_d1 and p.fecha < v_d2
    union all
    -- compras sin proveedor pagadas aparte (no con la caja), menos lo devuelto
    select x.fecha, 'egreso', x.concepto, x.forma, x.neto, false, 'Compras pagadas aparte'
    from (select c.fecha, 'Compra' || case when c.comprobante <> '' then ' ' || c.comprobante else '' end as concepto,
            coalesce(nullif(c.forma, ''), 'Aparte') as forma,
            c.total - coalesce((select sum(d.total) from public.devoluciones_compra d where d.compra_id = c.id), 0) as neto
          from public.compras c
          where c.negocio_id = v_neg and c.proveedor_id is null and not c.pagada_caja and not c.anulada
            and c.fecha >= v_d1 and c.fecha < v_d2) x
    where x.neto > 0
  )
  select jsonb_build_object(
    'desde', p_desde, 'hasta', p_hasta,
    'total_ingresos', coalesce((select sum(monto) from m where tipo = 'ingreso'), 0),
    'total_egresos', coalesce((select sum(monto) from m where tipo = 'egreso'), 0),
    'fuera_de_caja', coalesce((select sum(monto) from m where not de_caja), 0),
    'ingresos', coalesce((select jsonb_agg(jsonb_build_object('grupo', grupo, 'total', t, 'cantidad', n) order by t desc)
      from (select grupo, sum(monto) as t, count(*) as n from m where tipo = 'ingreso' group by grupo) g), '[]'::jsonb),
    'egresos', coalesce((select jsonb_agg(jsonb_build_object('grupo', grupo, 'total', t, 'cantidad', n) order by t desc)
      from (select grupo, sum(monto) as t, count(*) as n from m where tipo = 'egreso' group by grupo) g), '[]'::jsonb),
    'por_forma', coalesce((select jsonb_agg(jsonb_build_object('forma', forma, 'ingresos', i, 'egresos', e) order by i + e desc)
      from (select forma, coalesce(sum(monto) filter (where tipo = 'ingreso'), 0) as i, coalesce(sum(monto) filter (where tipo = 'egreso'), 0) as e
            from m group by forma) f), '[]'::jsonb),
    'por_dia', coalesce((select jsonb_agg(jsonb_build_object('dia', d, 'ingresos', i, 'egresos', e) order by d)
      from (select (fecha at time zone v_tz)::date as d, coalesce(sum(monto) filter (where tipo = 'ingreso'), 0) as i,
              coalesce(sum(monto) filter (where tipo = 'egreso'), 0) as e from m group by 1) x), '[]'::jsonb),
    -- el detalle, sin las ventas una por una (esas van por día); hasta 3000
    'movimientos_total', (select count(*) from m where grupo <> 'Ventas'),
    'movimientos', coalesce((select jsonb_agg(jsonb_build_object('fecha', fecha, 'tipo', tipo, 'grupo', grupo, 'concepto', concepto,
        'forma', forma, 'monto', monto, 'de_caja', de_caja) order by fecha)
      from (select * from m where grupo <> 'Ventas' order by fecha limit 3000) x), '[]'::jsonb)
  ) into r;
  return r;
end;
$$;
revoke all on function public.reporte_flujo(date, date) from public, anon, authenticated;
grant execute on function public.reporte_flujo(date, date) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 70, 'hora', now());
$$;
