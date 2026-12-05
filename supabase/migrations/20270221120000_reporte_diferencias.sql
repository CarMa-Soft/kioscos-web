-- =====================================================================
-- Reportes → ⚖️ Diferencias de stock (solo el dueño): cuánta mercadería se perdió o sobró en un período, en pesos al costo.
-- Junta, sin los anulados:
-- - los AJ (recuentos y ajustes de un producto): cada diferencia, al costo guardado en el comprobante;
-- - las entradas (RI, suman) y salidas (RE, restan) de mercadería, al costo guardado en el renglón;
-- - lo devuelto por clientes que no volvió al stock (roto, vencido), como en reporte() (sin las ventas anuladas).
-- valor: + sobra o entra, − falta o sale. merma = lo que se perdió en total (−suma). costo_vendido: el costo de lo vendido en el
-- período (como en reporte()), para decir qué parte de lo vendido se perdió.
-- Los días son los del negocio (zona_horaria). Hasta 400 días, como reporte().
-- =====================================================================

create or replace function public.reporte_diferencias(p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_tz text; v_d1 timestamptz; v_d2 timestamptz; r jsonb;
begin
  perform public.requiere_admin();
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Rango de fechas inválido' using errcode = '22023'; end if;
  if p_hasta - p_desde > 400 then raise exception 'El período no puede pasar de 400 días' using errcode = '22023'; end if;
  v_tz := public.zona_horaria(v_neg);
  v_d1 := p_desde::timestamp at time zone v_tz;
  v_d2 := (p_hasta + 1)::timestamp at time zone v_tz;

  with
  -- cada renglón que cambió el stock sin compra ni venta: tipo, comprobante, motivo, quién, producto, cantidad y valor (con signo)
  ev as (
    select rc.origen as tipo, 'aj:' || rc.id as clave, rc.id as comprobante_id, public.etiqueta_recuento(rc.numero) as etiqueta, rc.fecha,
      rc.motivo, rc.confirmado_por as usuario_id, i.producto_id, i.nombre, p.categoria_id, i.diferencia as cantidad,
      round(i.diferencia * i.costo, 2) as valor
    from public.recuentos rc join public.recuento_items i on i.recuento_id = rc.id
    left join public.productos p on p.id = i.producto_id
    where rc.negocio_id = v_neg and rc.estado = 'confirmado' and rc.fecha >= v_d1 and rc.fecha < v_d2 and i.diferencia <> 0
    union all
    select case when re.tipo = 'ingreso' then 'entrada' else 'salida' end, 're:' || re.id, re.id, public.etiqueta_remito(re.tipo, re.numero), re.fecha,
      re.motivo, re.usuario_id, i.producto_id, i.nombre, p.categoria_id,
      case when re.tipo = 'ingreso' then i.cantidad else -i.cantidad end,
      case when re.tipo = 'ingreso' then 1 else -1 end * round(i.cantidad * i.costo, 2)
    from public.remitos re join public.remito_items i on i.remito_id = re.id
    left join public.productos p on p.id = i.producto_id
    where re.negocio_id = v_neg and not re.anulado and re.fecha >= v_d1 and re.fecha < v_d2
    union all
    select 'devolucion', 'dv:' || d.id, d.venta_id, public.etiqueta_devolucion(d.numero), d.fecha,
      coalesce(nullif(btrim(d.motivo), ''), 'Devolución que no volvió al stock'), d.usuario_id, i.producto_id, i.nombre, i.categoria_id,
      -i.cantidad, -round(i.cantidad * i.costo, 2)
    from public.devoluciones d join public.ventas v on v.id = d.venta_id
    join public.devolucion_items i on i.devolucion_id = d.id
    where d.negocio_id = v_neg and not v.anulada and d.fecha >= v_d1 and d.fecha < v_d2 and not i.vuelve_stock),
  -- el costo de lo vendido en el período, como en reporte(): lo vendido menos lo que volvió al stock
  vs as (select id from public.ventas where negocio_id = v_neg and not anulada and fecha >= v_d1 and fecha < v_d2),
  cv as (select coalesce((select sum(i.cantidad * i.costo) from public.venta_items i join vs on vs.id = i.venta_id), 0)
           - coalesce((select sum(i.cantidad * i.costo) from public.devolucion_items i join public.devoluciones d on d.id = i.devolucion_id
                       join public.ventas v on v.id = d.venta_id
                       where d.negocio_id = v_neg and not v.anulada and d.fecha >= v_d1 and d.fecha < v_d2 and i.vuelve_stock), 0) as costo)
  select jsonb_build_object(
    'desde', p_desde, 'hasta', p_hasta,
    'faltante', coalesce((select -sum(valor) from ev where tipo in ('recuento', 'ajuste') and valor < 0), 0),
    'sobrante', coalesce((select sum(valor) from ev where tipo in ('recuento', 'ajuste') and valor > 0), 0),
    'ajustes', (select count(distinct clave) from ev where tipo in ('recuento', 'ajuste')),
    'salidas', coalesce((select -sum(valor) from ev where tipo = 'salida'), 0),
    'n_salidas', (select count(distinct clave) from ev where tipo = 'salida'),
    'entradas', coalesce((select sum(valor) from ev where tipo = 'entrada'), 0),
    'n_entradas', (select count(distinct clave) from ev where tipo = 'entrada'),
    'devoluciones', coalesce((select -sum(valor) from ev where tipo = 'devolucion'), 0),
    'n_devoluciones', (select count(distinct clave) from ev where tipo = 'devolucion'),
    'merma', coalesce((select -sum(valor) from ev), 0),
    'costo_vendido', round((select costo from cv), 2),
    -- por motivo (con el tipo: "Vencido" de una salida no es lo mismo que el motivo de un ajuste)
    'por_motivo', (select coalesce(jsonb_agg(jsonb_build_object('tipo', tipo, 'motivo', motivo, 'valor', v, 'veces', n) order by v, motivo), '[]'::jsonb)
                   from (select tipo, motivo, sum(valor) as v, count(distinct clave) as n from ev group by tipo, motivo) x),
    -- los productos con más diferencia (primero los que más se perdieron), y cuántas veces se corrigieron
    'por_producto', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', producto_id, 'nombre', nombre, 'cantidad', c, 'valor', v,
                       'faltante', f, 'sobrante', s, 'veces', n) order by v, nombre), '[]'::jsonb)
                     from (select producto_id, max(nombre) as nombre, sum(cantidad) as c, sum(valor) as v,
                             coalesce(-sum(valor) filter (where valor < 0), 0) as f, coalesce(sum(valor) filter (where valor > 0), 0) as s,
                             count(distinct clave) as n
                           from ev group by producto_id, case when producto_id is null then nombre end
                           order by sum(valor), max(nombre) limit 200) x),
    'por_categoria', (select coalesce(jsonb_agg(jsonb_build_object('categoria', coalesce(c.nombre, 'Sin categoría'), 'valor', x.v) order by x.v), '[]'::jsonb)
                      from (select categoria_id, sum(valor) as v from ev group by categoria_id) x
                      left join public.categorias c on c.id = x.categoria_id),
    'por_usuario', (select coalesce(jsonb_agg(jsonb_build_object('nombre', public.nombre_usuario(usuario_id), 'valor', v, 'veces', n) order by v), '[]'::jsonb)
                    from (select usuario_id, sum(valor) as v, count(distinct clave) as n from ev group by usuario_id) x),
    -- los comprobantes del período (los últimos 300): AJ, RE, RI y devoluciones con pérdida
    'comprobantes', (select coalesce(jsonb_agg(jsonb_build_object('tipo', tipo, 'id', comprobante_id, 'etiqueta', etiqueta, 'fecha', fecha,
                       'motivo', motivo, 'usuario', public.nombre_usuario(usuario_id), 'productos', n, 'valor', v) order by fecha desc, etiqueta desc), '[]'::jsonb)
                     from (select clave, tipo, comprobante_id, etiqueta, fecha, motivo, usuario_id, count(*) as n, sum(valor) as v
                           from ev group by clave, tipo, comprobante_id, etiqueta, fecha, motivo, usuario_id
                           order by fecha desc limit 300) x)
  ) into r;
  return r;
end;
$$;
revoke all on function public.reporte_diferencias(date, date) from public, anon, authenticated;
grant execute on function public.reporte_diferencias(date, date) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 67, 'hora', now());
$$;
