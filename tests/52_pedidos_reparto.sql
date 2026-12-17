-- =====================================================================
-- Pruebas: pedidos ocasionales del reparto. Negocio C.
-- =====================================================================
select set_config('prueba.hoy_ar', ((now() at time zone 'America/Argentina/Buenos_Aires')::date)::text, false);   -- el día del negocio (hoy_negocio), no el del servidor
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{reparto}');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.abrir_turno(0) where coalesce(public.estado_caja() -> 'turno', 'null') = 'null'::jsonb;
select set_config('prueba.pr_rec', public.guardar_recorrido(jsonb_build_object('nombre', 'Pedidos prueba', 'dias', jsonb_build_array(1, 2, 3, 4, 5, 6, 7))) ->> 'id', false);
select set_config('prueba.pr_rec2', public.guardar_recorrido(jsonb_build_object('nombre', 'Pedidos lunes', 'dias', jsonb_build_array(1))) ->> 'id', false);
select set_config('prueba.pr_fijo', public.guardar_cliente('{"nombre": "Pedido Fijo"}') ->> 'id', false);
select set_config('prueba.pr_nuevo', public.guardar_cliente('{"nombre": "Pedido Suelto"}') ->> 'id', false);
select set_config('prueba.pr_agua', public.guardar_producto('{"nombre": "Agua pedido", "precio": 1000}') ->> 'id', false);
select set_config('prueba.pr_soda', public.guardar_producto('{"nombre": "Soda pedido", "precio": 500}') ->> 'id', false);
select public.ordenar_recorrido(current_setting('prueba.pr_rec')::bigint, array[current_setting('prueba.pr_fijo')]::bigint[]);
select public.guardar_pedido_fijo(current_setting('prueba.pr_fijo')::bigint, jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.pr_agua'), 'cantidad', 2)));

\echo == Anotar pedidos
select set_config('prueba.pr1', public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.pr_fijo'),
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.pr_soda'), 'cantidad', 3)), 'nota', 'dejar en portería')) ->> 'id', false);
select pruebas.ok((public.pedidos_reparto(current_setting('prueba.pr_fijo')::bigint) -> 0 ->> 'recorrido') = 'Pedidos prueba', 'sin decir el recorrido, va en el único del cliente');
select pruebas.falla(format($$select public.guardar_pedido_reparto(jsonb_build_object('cliente_id', %s, 'items', jsonb_build_array(jsonb_build_object('producto_id', %s, 'cantidad', 1))))$$,
  current_setting('prueba.pr_nuevo'), current_setting('prueba.pr_agua')), 'Elegí en qué recorrido', 'un cliente sin recorrido: hay que elegirlo');
select set_config('prueba.pr2', public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.pr_nuevo'), 'recorrido_id', current_setting('prueba.pr_rec'),
  'fecha', current_setting('prueba.hoy_ar')::date, 'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.pr_agua'), 'cantidad', 4)))) ->> 'id', false);
select pruebas.falla(format($$select public.guardar_pedido_reparto(jsonb_build_object('cliente_id', %s, 'recorrido_id', %s, 'fecha', current_setting('prueba.hoy_ar')::date - 1,
  'items', jsonb_build_array(jsonb_build_object('producto_id', %s, 'cantidad', 1))))$$, current_setting('prueba.pr_nuevo'), current_setting('prueba.pr_rec'), current_setting('prueba.pr_agua')),
  'ya pasó', 'una fecha pasada');
select pruebas.falla(format($$select public.guardar_pedido_reparto(jsonb_build_object('cliente_id', %s, 'recorrido_id', %s, 'fecha', current_setting('prueba.hoy_ar')::date + (8 - extract(isodow from current_setting('prueba.hoy_ar')::date)::int) %% 7 + 1,
  'items', jsonb_build_array(jsonb_build_object('producto_id', %s, 'cantidad', 1))))$$, current_setting('prueba.pr_nuevo'), current_setting('prueba.pr_rec2'), current_setting('prueba.pr_agua')),
  'no sale ese día', 'un día que el recorrido no sale');
select pruebas.falla(format($$select public.guardar_pedido_reparto(jsonb_build_object('cliente_id', %s, 'items', '[]'))$$, current_setting('prueba.pr_fijo')), 'qué lleva', 'sin productos');

\echo == Al salir entran a la hoja de ruta
select set_config('prueba.pr_sal', public.crear_salida(jsonb_build_object('recorrido_id', current_setting('prueba.pr_rec'))) ->> 'id', false);
select pruebas.ok((select (select jsonb_object_agg(i ->> 'nombre', (i ->> 'cantidad')::numeric) from jsonb_array_elements(x -> 'items') i) = '{"Agua pedido": 2, "Soda pedido": 3}'
  and x -> 'pedidos' -> 0 ->> 'nota' = 'dejar en portería'
  from jsonb_array_elements(public.salida(current_setting('prueba.pr_sal')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Pedido Fijo'),
  'el cliente del recorrido lleva lo de siempre más el pedido, con la nota');
select pruebas.ok((select (x ->> 'orden')::int = 2 and (x -> 'items' -> 0 ->> 'cantidad')::numeric = 4
  from jsonb_array_elements(public.salida(current_setting('prueba.pr_sal')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Pedido Suelto'),
  'el cliente que no es del recorrido aparece al final, con su pedido');
select pruebas.ok((select (c ->> 'cantidad')::numeric = 6 from jsonb_array_elements(public.salida(current_setting('prueba.pr_sal')::bigint) -> 'carga') c
  where c ->> 'nombre' = 'Agua pedido'), 'la carga suma todo: 6 aguas');

\echo == Un pedido nuevo con la salida ya armada, y cancelar
select set_config('prueba.pr3', public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.pr_fijo'),
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.pr_agua'), 'cantidad', 1)))) ->> 'id', false);
select pruebas.ok((select (i ->> 'cantidad')::numeric = 3 from jsonb_array_elements(public.salida(current_setting('prueba.pr_sal')::bigint) -> 'paradas') x,
  jsonb_array_elements(x -> 'items') i where x ->> 'cliente' = 'Pedido Fijo' and i ->> 'nombre' = 'Agua pedido'), 'entra en el momento: 3 aguas');
select public.cancelar_pedido_reparto(current_setting('prueba.pr2')::bigint);
select pruebas.ok(not exists (select 1 from jsonb_array_elements(public.salida(current_setting('prueba.pr_sal')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Pedido Suelto'),
  'cancelado: la parada que era solo por el pedido se saca');

\echo == Al rendir
select public.marcar_parada((select (x ->> 'id')::bigint from jsonb_array_elements(public.salida(current_setting('prueba.pr_sal')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Pedido Fijo'),
  '{"estado": "no_estaba"}');
select pruebas.falla(format($$select public.cancelar_pedido_reparto(%s)$$, current_setting('prueba.pr1')), 'ya pasó por ese cliente', 'ya marcado: no se cancela');
select public.rendir_salida(current_setting('prueba.pr_sal')::bigint, '{"efectivo_contado": 0}');
select pruebas.ok((select jsonb_agg(p ->> 'estado') = '["pendiente", "pendiente"]' from jsonb_array_elements(public.pedidos_reparto(current_setting('prueba.pr_fijo')::bigint)) p),
  'no estaba: sus dos pedidos vuelven a pendiente (van el próximo reparto)');
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{balanza,catalogo_general,encargos}');

\echo == Todas las pruebas de pedidos del reparto dieron bien
