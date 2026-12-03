-- =====================================================================
-- Reportes → solapa Mercadería: lo vendido en unidades y kilos, los más vendidos con los días de stock que quedan
-- (con categoría, proveedor habitual, marca y código para filtrar),
-- y los productos sin movimiento (con stock y sin ventas en los últimos N días).
-- Aparte de reporte() para no tocarla (como reporte_promos). Solo el dueño (trae el costo de lo inmovilizado).
-- Mismas cuentas que reporte(): ventas no anuladas del período (+) y devoluciones del período (−), en la fecha de la
-- devolución. Solo los renglones con producto (Varios no es mercadería del stock). Las unidades y los kilos van separados.
-- "Sin movimiento" no sigue el período: mira la última venta de cada producto hasta hoy. No cuentan los productos
-- creados hace menos de N días (todavía no tuvieron tiempo de venderse) ni los "a revisar" (su stock no cuenta).
-- =====================================================================
create or replace function public.reporte_mercaderia(p_desde date, p_hasta date, p_sin_dias integer default 30)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_tz text; v_d1 timestamptz; v_d2 timestamptz; v_dias integer; v_corte timestamptz;
begin
  perform public.requiere_admin();
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Rango de fechas inválido' using errcode = '22023'; end if;
  if p_hasta - p_desde > 400 then raise exception 'El período no puede pasar de 400 días' using errcode = '22023'; end if;
  if p_sin_dias is null or p_sin_dias not between 1 and 400 then raise exception 'Los días sin ventas van de 1 a 400' using errcode = '22023'; end if;
  v_tz := public.zona_horaria(v_neg);
  v_d1 := p_desde::timestamp at time zone v_tz;
  v_d2 := (p_hasta + 1)::timestamp at time zone v_tz;
  v_dias := p_hasta - p_desde + 1;
  v_corte := now() - make_interval(days => p_sin_dias);

  return (
    with
    vs as (select id from public.ventas where negocio_id = v_neg and not anulada and fecha >= v_d1 and fecha < v_d2),
    vis as (select i.venta_id, i.producto_id, i.cantidad, i.por_peso from public.venta_items i join vs on vs.id = i.venta_id
            where i.producto_id is not null),
    dis as (select x.producto_id, x.cantidad, x.por_peso
            from public.devolucion_items x join public.devoluciones dv on dv.id = x.devolucion_id
            join public.ventas vv on vv.id = dv.venta_id
            where dv.negocio_id = v_neg and not vv.anulada and dv.fecha >= v_d1 and dv.fecha < v_d2 and x.producto_id is not null),
    neto as (select producto_id, sum(c) as cantidad
             from (select producto_id, cantidad as c from vis union all select producto_id, -cantidad from dis) y
             group by producto_id having sum(c) > 0),
    -- con stock, activos, no "a revisar", creados antes del corte y sin ventas desde el corte
    quietos as (select p.id, p.nombre, p.por_peso, p.stock, p.costo
                from public.productos p
                where p.negocio_id = v_neg and p.activo and not p.a_revisar and p.stock > 0 and p.creado < v_corte
                  and not exists (select 1 from public.venta_items i join public.ventas v on v.id = i.venta_id
                                  where i.producto_id = p.id and not v.anulada and v.fecha >= v_corte))
    select jsonb_build_object(
      'desde', p_desde, 'hasta', p_hasta, 'dias', v_dias, 'sin_dias', p_sin_dias,
      'tickets', (select count(*) from vs),
      'unidades', coalesce((select sum(c) from (select cantidad as c from vis where not por_peso
                                                union all select -cantidad from dis where not por_peso) y), 0),
      'kilos', coalesce((select sum(c) from (select cantidad as c from vis where por_peso
                                             union all select -cantidad from dis where por_peso) y), 0),
      -- artículos de los tickets (sin restar devoluciones): cada renglón por kilo cuenta como 1
      'articulos', coalesce((select sum(case when por_peso then 1 else cantidad end) from vis), 0),
      'productos_distintos', (select count(distinct producto_id) from vis),
      -- con el stock mínimo, la categoría, el proveedor habitual, la marca y el código, para filtrar en la pantalla (hasta 2000: los filtros necesitan más que los primeros)
      'mas_vendidos', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'por_peso', p.por_peso,
                          'cantidad', n.cantidad, 'por_dia', round(n.cantidad / v_dias, 3), 'stock', p.stock, 'stock_min', p.stock_min, 'activo', p.activo,
                          'dias_stock', case when p.stock <= 0 then 0 else round(p.stock / (n.cantidad / v_dias), 1) end,
                          'categoria_id', p.categoria_id, 'categoria', c.nombre, 'proveedor_id', p.proveedor_id, 'proveedor', pr.nombre,
                          'marca', p.marca, 'codigo', p.codigo)
                        order by p.por_peso, n.cantidad desc, p.nombre)
                        from (select * from neto order by cantidad desc limit 2000) n
                        join public.productos p on p.id = n.producto_id
                        left join public.categorias c on c.id = p.categoria_id
                        left join public.proveedores pr on pr.id = p.proveedor_id), '[]'::jsonb),
      'sin_movimiento', jsonb_build_object(
        'cantidad', (select count(*) from quietos),
        'costo', round(coalesce((select sum(stock * costo) from quietos), 0), 2),
        'productos', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'nombre', q.nombre, 'por_peso', q.por_peso, 'stock', q.stock,
                          'costo', round(q.stock * q.costo, 2), 'ultima_venta', u.fecha) order by q.stock * q.costo desc, q.nombre)
                        from (select * from quietos order by stock * costo desc, nombre limit 300) q
                        left join lateral (select max(v.fecha) as fecha from public.venta_items i join public.ventas v on v.id = i.venta_id
                                           where i.producto_id = q.id and not v.anulada) u on true), '[]'::jsonb))
    ));
end;
$$;

revoke all on function public.reporte_mercaderia(date, date, integer) from public, anon, authenticated;
grant execute on function public.reporte_mercaderia(date, date, integer) to authenticated;
