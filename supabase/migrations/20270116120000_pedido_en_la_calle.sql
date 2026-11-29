-- =====================================================================
-- Módulo "reparto": sumarle un pedido a una hoja de ruta que ya está en la calle.
--   sumar_pedido_a_salida(salida, { cliente_id, items, nota }): el pedido entra ya en esa hoja (si el cliente no estaba, se
--   agrega su parada al final). Si el repartidor ya pasó por ese cliente, no se puede. Queda como "para el primero que salga":
--   si no se entrega, vuelve a esperar a la próxima salida. El celular del repartidor lo ve al refrescar la hoja (y avisa).
-- =====================================================================
create or replace function public.sumar_pedido_a_salida(p_salida_id bigint, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); s public.salidas; v_cli bigint := nullif(p ->> 'cliente_id', '')::bigint; v_ped bigint;
begin
  perform public.requiere_modulo('reparto');
  perform public.requiere_usuario();
  select * into s from public.salidas where id = p_salida_id and negocio_id = v_neg for update;
  if not found then raise exception 'Salida no encontrada' using errcode = 'P0002'; end if;
  if s.estado <> 'abierta' then raise exception 'Esa hoja de ruta ya se rindió' using errcode = '22023'; end if;
  if exists (select 1 from public.salida_paradas where salida_id = s.id and cliente_id = v_cli and estado <> 'pendiente') then
    raise exception 'El repartidor ya pasó por ese cliente en esta hoja de ruta: anotalo para el próximo reparto' using errcode = '22023';
  end if;
  v_ped := (public.guardar_pedido_reparto(jsonb_build_object('cliente_id', v_cli, 'primero', true, 'items', p -> 'items', 'nota', p ->> 'nota')) ->> 'id')::bigint;
  update public.pedidos_reparto set estado = 'en_salida', salida_id = s.id where id = v_ped;
  if not exists (select 1 from public.salida_paradas where salida_id = s.id and cliente_id = v_cli) then
    insert into public.salida_paradas (negocio_id, salida_id, cliente_id, orden, pedido, items)
      values (v_neg, s.id, v_cli, coalesce((select max(orden) from public.salida_paradas where salida_id = s.id), 0) + 1, '[]', '[]');
  end if;
  perform public.rearmar_parada(s.id, v_cli);
  return public.salida(s.id);
end;
$$;
revoke all on function public.sumar_pedido_a_salida(bigint, jsonb) from public, anon;
grant execute on function public.sumar_pedido_a_salida(bigint, jsonb) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 62, 'hora', now());
$$;
