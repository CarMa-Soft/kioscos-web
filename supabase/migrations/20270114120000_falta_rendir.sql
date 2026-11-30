-- =====================================================================
-- Módulo "reparto": que se vea lo entregado que todavía no se rindió.
--   Lo que marca el repartidor pasa a la cuenta del cliente y a la caja recién al rendir la hoja de ruta. Hasta entonces:
--   - el pedido dice en qué quedó su parada ('parada': entregado, no_estaba, no_quiso o pendiente), así la pantalla muestra
--     "entregado · falta rendir" y no ofrece cambiarlo ni cancelarlo (la base ya no lo dejaba);
--   - la ficha del cliente muestra lo entregado sin rendir (reparto_sin_rendir).
-- =====================================================================
create or replace function public.pedidos_reparto_json(p_id bigint default null, p_cliente_id bigint default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  with q as (
    select jsonb_build_object('id', pr.id, 'cliente_id', pr.cliente_id, 'cliente', c.nombre, 'direccion', c.direccion,
        'recorrido_id', pr.recorrido_id, 'recorrido', coalesce(r.nombre, 'el primero que salga'), 'primero', pr.recorrido_id is null, 'fecha', pr.fecha, 'nota', pr.nota, 'estado', pr.estado, 'salida_id', pr.salida_id,
        'parada', case when pr.estado = 'en_salida' then sp.estado end,
        'creado', pr.creado, 'por', public.nombre_usuario(pr.creado_por),
        'items', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'cantidad', (x ->> 'cantidad')::numeric) order by p.nombre), '[]'::jsonb)
          from jsonb_array_elements(pr.items) x join public.productos p on p.id = (x ->> 'producto_id')::bigint)) o,
      pr.fecha, r.nombre rn, c.nombre cn
    from public.pedidos_reparto pr join public.clientes c on c.id = pr.cliente_id left join public.recorridos r on r.id = pr.recorrido_id
      left join public.salida_paradas sp on sp.salida_id = pr.salida_id and sp.cliente_id = pr.cliente_id
    where pr.negocio_id = public.mi_negocio() and (pr.id = p_id or (p_id is null and pr.estado in ('pendiente', 'en_salida')
      and (p_cliente_id is null or pr.cliente_id = p_cliente_id))))
  select case when p_id is null then coalesce((select jsonb_agg(o order by fecha nulls first, rn, cn) from q), '[]'::jsonb)
    else (select o from q limit 1) end;
$$;

-- Lo entregado a un cliente en hojas de ruta abiertas (todavía no está en su cuenta ni en la caja)
create or replace function public.reparto_sin_rendir(p_cliente_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_modulo('reparto');
  return coalesce((select jsonb_agg(jsonb_build_object('salida_id', s.id, 'fecha', s.fecha, 'envio', s.recorrido_id is null,
      'recorrido', r.nombre, 'items', sp.items, 'total', t.total, 'efectivo', sp.efectivo, 'transferencia', sp.transferencia,
      'a_cuenta', greatest(t.total - sp.efectivo - sp.transferencia, 0)) order by s.fecha, s.id)
    from public.salida_paradas sp join public.salidas s on s.id = sp.salida_id left join public.recorridos r on r.id = s.recorrido_id
      cross join lateral (select coalesce(sum((x ->> 'cantidad')::numeric * coalesce((x ->> 'precio')::numeric, 0)), 0) total
        from jsonb_array_elements(sp.items) x) t
    where sp.negocio_id = v_neg and sp.cliente_id = p_cliente_id and sp.estado = 'entregado' and s.estado = 'abierta'), '[]'::jsonb);
end;
$$;
revoke all on function public.reparto_sin_rendir(bigint) from public, anon;
grant execute on function public.reparto_sin_rendir(bigint) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 60, 'hora', now());
$$;
