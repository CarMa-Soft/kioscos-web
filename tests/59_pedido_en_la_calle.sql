-- =====================================================================
-- Pruebas: sumarle un pedido a una hoja de ruta en la calle (módulo reparto). Negocio C.
-- =====================================================================
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{reparto}');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.abrir_turno(0) where coalesce(public.estado_caja() -> 'turno', 'null') = 'null'::jsonb;
select set_config('prueba.ec_prod', public.guardar_producto('{"nombre": "Bidón en la calle", "precio": 800}') ->> 'id', false);
select set_config('prueba.ec_c1', public.guardar_cliente('{"nombre": "Calle Uno"}') ->> 'id', false);
select set_config('prueba.ec_c2', public.guardar_cliente('{"nombre": "Calle Dos"}') ->> 'id', false);
select set_config('prueba.ec_env', public.crear_envio(jsonb_build_object('cliente_id', current_setting('prueba.ec_c1'),
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.ec_prod'), 'cantidad', 2)))) ->> 'id', false);
select set_config('prueba.ec_items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.ec_prod')::bigint, 'cantidad', 1))::text, false);

\echo == Un cliente que no estaba en la hoja
select pruebas.ok((select jsonb_array_length(s -> 'paradas') = 2 and s -> 'paradas' -> 1 ->> 'cliente' = 'Calle Dos'
    and (s -> 'paradas' -> 1 -> 'items' -> 0 ->> 'cantidad')::numeric = 1 and jsonb_array_length(s -> 'paradas' -> 1 -> 'pedidos') = 1
  from (select public.sumar_pedido_a_salida(current_setting('prueba.ec_env')::bigint,
    jsonb_build_object('cliente_id', current_setting('prueba.ec_c2'), 'items', current_setting('prueba.ec_items')::jsonb, 'nota', 'tocar timbre')) s) x),
  'se agrega su parada al final, con el pedido');

\echo == Un cliente que ya estaba (todavía sin marcar)
select pruebas.ok((select (pa -> 'items' -> 0 ->> 'cantidad')::numeric = 3
  from (select public.sumar_pedido_a_salida(current_setting('prueba.ec_env')::bigint,
    jsonb_build_object('cliente_id', current_setting('prueba.ec_c1'), 'items', current_setting('prueba.ec_items')::jsonb)) -> 'paradas' -> 0 pa) x),
  'se suma a lo que ya llevaba (2 + 1)');

\echo == Si ya pasó por ese cliente, no
select public.marcar_parada((x ->> 'id')::bigint, jsonb_build_object('estado', 'entregado', 'items', x -> 'items'))
  from jsonb_array_elements(public.salida(current_setting('prueba.ec_env')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Calle Uno';
select pruebas.falla(format($$select public.sumar_pedido_a_salida(%s, jsonb_build_object('cliente_id', %s, 'items', current_setting('prueba.ec_items')::jsonb))$$,
  current_setting('prueba.ec_env'), current_setting('prueba.ec_c1')), 'ya pasó', 'parada ya marcada');

\echo == No estaba: el pedido vuelve a "el primero que salga"
select public.marcar_parada((x ->> 'id')::bigint, '{"estado": "no_estaba"}')
  from jsonb_array_elements(public.salida(current_setting('prueba.ec_env')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Calle Dos';
select public.rendir_salida(current_setting('prueba.ec_env')::bigint, '{"efectivo_contado": 0}');
select pruebas.ok((select p ->> 'estado' = 'pendiente' and (p ->> 'primero')::boolean from jsonb_array_elements(public.pedidos_reparto()) p
  where p ->> 'cliente' = 'Calle Dos'), 'queda pendiente para el primero que salga');
select pruebas.falla(format($$select public.sumar_pedido_a_salida(%s, jsonb_build_object('cliente_id', %s, 'items', current_setting('prueba.ec_items')::jsonb))$$,
  current_setting('prueba.ec_env'), current_setting('prueba.ec_c2')), 'ya se rindió', 'hoja rendida');
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{balanza,catalogo_general,encargos}');

\echo == Todas las pruebas de sumar pedidos en la calle dieron bien
