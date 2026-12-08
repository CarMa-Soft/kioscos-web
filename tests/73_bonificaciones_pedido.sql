-- =====================================================================
-- Pruebas: bonificaciones al levantar el pedido (por renglón, sin cargo y del pedido), el tope del empleado y que la hoja de
-- ruta y la entrega conserven lo sin cargo y el precio de lista. Negocio C, cliente "Mayorista Uno" (15%) y "Gaseosa
-- mayorista" (1.000) de tests/70.
-- =====================================================================
reset role;
select set_config('prueba.bo_mods', (select modulos::text from public.negocios where id = current_setting('prueba.neg_c')::uuid), false);
select public.admin_modulos(current_setting('prueba.neg_c')::uuid,
  (select array_agg(distinct m) from unnest(current_setting('prueba.bo_mods')::text[] || array['reparto']) m));
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.guardar_producto(jsonb_build_object('id', current_setting('prueba.my_gas'), 'nombre', 'Gaseosa mayorista', 'precio', 1000));

\echo == El dueño bonifica: 10% en el renglón, 12 + 1 sin cargo y 5% del pedido
-- 850 (precio del cliente) − 10% = 765; − 5% del pedido = 726,75
select set_config('prueba.bo_p', public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.my_cli'), 'primero', true, 'bonif', 5,
  'items', jsonb_build_array(
    jsonb_build_object('producto_id', current_setting('prueba.my_gas'), 'cantidad', 12, 'precio', 726.75, 'base', 765),
    jsonb_build_object('producto_id', current_setting('prueba.my_gas'), 'cantidad', 1, 'sin_cargo', true))))::text, false);
select pruebas.ok((current_setting('prueba.bo_p')::jsonb ->> 'total')::numeric = 8721 and (current_setting('prueba.bo_p')::jsonb ->> 'bonif')::numeric = 5,
  'el total: 12 × 726,75 = 8.721 (el sin cargo no suma) y la bonificación del pedido');
select pruebas.ok((select count(*) = 2 and bool_or((x ->> 'sin_cargo')::boolean and (x ->> 'precio')::numeric = 0)
    and bool_and((x ->> 'lista')::numeric = 1000) from jsonb_array_elements(current_setting('prueba.bo_p')::jsonb -> 'items') x),
  'dos renglones: el sin cargo a 0, y los dos con el precio de lista');

\echo == El empleado
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla(format($$select public.guardar_pedido_reparto('{"cliente_id": %s, "primero": true, "items": [{"producto_id": %s, "cantidad": 10, "precio": 425}]}')$$,
  current_setting('prueba.my_cli'), current_setting('prueba.my_gas')), 'tu tope', 'no puede bonificar 50% sobre el precio del cliente');
select pruebas.falla(format($$select public.guardar_pedido_reparto('{"cliente_id": %s, "primero": true, "items": [{"producto_id": %s, "cantidad": 2}, {"producto_id": %s, "cantidad": 2, "sin_cargo": true}]}')$$,
  current_setting('prueba.my_cli'), current_setting('prueba.my_gas'), current_setting('prueba.my_gas')), 'tu tope', 'ni 2 + 2 sin cargo');
select pruebas.ok((public.guardar_pedido_reparto(jsonb_build_object('id', current_setting('prueba.bo_p')::jsonb ->> 'id', 'primero', true, 'bonif', 5,
  'items', current_setting('prueba.bo_p')::jsonb -> 'items', 'nota', 'cambió la nota')) ->> 'total')::numeric = 8721,
  'cambia un pedido que bonificó el dueño sin tocar la bonificación: se puede');

\echo == En la hoja de ruta y la entrega
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.bo_s', public.crear_envio(jsonb_build_object('pedidos', jsonb_build_array((current_setting('prueba.bo_p')::jsonb ->> 'id')::bigint)))::text, false);
select set_config('prueba.bo_pa', (select pa::text from jsonb_array_elements(current_setting('prueba.bo_s')::jsonb -> 'paradas') pa where pa ->> 'cliente' = 'Mayorista Uno'), false);
select pruebas.ok((select count(*) = 2 and bool_or((x ->> 'sin_cargo')::boolean and (x ->> 'precio')::numeric = 0 and (x ->> 'cantidad')::numeric = 1)
    and bool_or(not coalesce((x ->> 'sin_cargo')::boolean, false) and (x ->> 'precio')::numeric = 726.75 and (x ->> 'lista')::numeric = 1000)
  from jsonb_array_elements(current_setting('prueba.bo_pa')::jsonb -> 'items') x), 'la parada lleva el sin cargo aparte, a 0, y el precio de lista');
select public.marcar_parada((current_setting('prueba.bo_pa')::jsonb ->> 'id')::bigint, jsonb_build_object('estado', 'entregado', 'efectivo', 0,
  'items', current_setting('prueba.bo_pa')::jsonb -> 'items'));
select pruebas.ok((select bool_or((x ->> 'sin_cargo')::boolean) and bool_and((x ->> 'lista')::numeric = 1000)
  from jsonb_array_elements((select pa -> 'items' from jsonb_array_elements(public.salida((current_setting('prueba.bo_s')::jsonb ->> 'id')::bigint) -> 'paradas') pa
    where pa ->> 'cliente' = 'Mayorista Uno')) x), 'al entregar se conserva lo sin cargo y el precio de lista (para el remito)');

\echo == Se deja el negocio C como estaba
select public.marcar_parada((current_setting('prueba.bo_pa')::jsonb ->> 'id')::bigint, '{"estado": "pendiente"}');
select public.anular_salida((current_setting('prueba.bo_s')::jsonb ->> 'id')::bigint);
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, current_setting('prueba.bo_mods')::text[]);
