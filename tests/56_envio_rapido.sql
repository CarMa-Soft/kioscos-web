-- =====================================================================
-- Pruebas: envío rápido y pedidos "para el primero que salga" (módulo reparto). Negocio C.
-- =====================================================================
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{reparto}');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.abrir_turno(0) where coalesce(public.estado_caja() -> 'turno', 'null') = 'null'::jsonb;
select set_config('prueba.er_gar', public.guardar_producto('{"nombre": "Garrafa 10 kg envío", "precio": 15000}') ->> 'id', false);
select set_config('prueba.er_c1', public.guardar_cliente('{"nombre": "Envío Uno"}') ->> 'id', false);
select set_config('prueba.er_c2', public.guardar_cliente('{"nombre": "Envío Dos"}') ->> 'id', false);
select set_config('prueba.er_c3', public.guardar_cliente('{"nombre": "Envío Tres"}') ->> 'id', false);
select set_config('prueba.er_rec', public.guardar_recorrido(jsonb_build_object('nombre', 'Envío recorrido', 'dias', jsonb_build_array(1, 2, 3, 4, 5, 6, 7))) ->> 'id', false);

\echo == Pedido "para el primero que salga"
select set_config('prueba.er_p1', public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.er_c2'), 'primero', true,
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.er_gar'), 'cantidad', 1)))) ->> 'id', false);
select pruebas.ok((select p ->> 'recorrido' = 'el primero que salga' and (p ->> 'primero')::boolean from jsonb_array_elements(public.pedidos_reparto()) p
  where p ->> 'id' = current_setting('prueba.er_p1')), 'queda sin recorrido: "el primero que salga"');
select pruebas.falla(format($$select public.guardar_pedido_reparto(jsonb_build_object('cliente_id', %s, 'primero', true, 'fecha', current_date,
  'items', jsonb_build_array(jsonb_build_object('producto_id', %s, 'cantidad', 1))))$$, current_setting('prueba.er_c2'), current_setting('prueba.er_gar')),
  'no se elige fecha', 'con fecha no');
select set_config('prueba.er_p2', public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.er_c3'), 'primero', true,
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.er_gar'), 'cantidad', 2)))) ->> 'id', false);

\echo == Envío rápido
select set_config('prueba.er_env', public.crear_envio(jsonb_build_object('cliente_id', current_setting('prueba.er_c1'), 'nota', 'urgente',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.er_gar'), 'cantidad', 1)),
  'pedidos', jsonb_build_array(current_setting('prueba.er_p1')::bigint))) ->> 'id', false);
select pruebas.ok((select s ->> 'recorrido' is null and jsonb_array_length(s -> 'paradas') = 2 and s -> 'paradas' -> 0 ->> 'cliente' = 'Envío Uno'
  and (s -> 'carga' -> 0 ->> 'cantidad')::numeric = 2 from (select public.salida(current_setting('prueba.er_env')::bigint) s) x),
  'sin recorrido: el cliente del envío primero, el pedido elegido después; la carga suma 2 garrafas');
select pruebas.ok((select p ->> 'estado' = 'pendiente' from jsonb_array_elements(public.pedidos_reparto()) p where p ->> 'id' = current_setting('prueba.er_p2')),
  'el pedido que no se eligió sigue pendiente');
select pruebas.ok((select (s ->> 'envio')::boolean from jsonb_array_elements(public.salidas() -> 'salidas') s where s ->> 'id' = current_setting('prueba.er_env')),
  'la lista lo muestra como envío');
select pruebas.ok(public.crear_envio(jsonb_build_object('cliente_id', current_setting('prueba.er_c3'))) ->> 'id' <> current_setting('prueba.er_env'),
  'puede haber varios envíos el mismo día');
select pruebas.falla($$select public.crear_envio('{}')$$, 'a quién se lo llevás', 'sin cliente ni pedidos');

\echo == Una salida de recorrido toma los "primero que salga" que quedan
select set_config('prueba.er_sal', public.crear_salida(jsonb_build_object('recorrido_id', current_setting('prueba.er_rec'), 'fecha', current_date + 2)) ->> 'id', false);
select pruebas.ok(exists (select 1 from jsonb_array_elements(public.salida(current_setting('prueba.er_sal')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Envío Tres'),
  'el pedido de Envío Tres entra en la salida del recorrido');

\echo == Rendir el envío
select public.marcar_parada((x ->> 'id')::bigint, jsonb_build_object('estado', 'entregado', 'items', x -> 'items', 'efectivo', 15000))
  from jsonb_array_elements(public.salida(current_setting('prueba.er_env')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Envío Uno';
select public.marcar_parada((x ->> 'id')::bigint, '{"estado": "no_estaba"}')
  from jsonb_array_elements(public.salida(current_setting('prueba.er_env')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Envío Dos';
select pruebas.ok((public.rendir_salida(current_setting('prueba.er_env')::bigint, '{"efectivo_contado": 15000}') ->> 'ventas')::int = 1, 'se rinde: una venta');
select pruebas.ok((select p ->> 'estado' = 'pendiente' and (p ->> 'primero')::boolean from jsonb_array_elements(public.pedidos_reparto()) p
  where p ->> 'id' = current_setting('prueba.er_p1')), 'el de Envío Dos (no estaba) vuelve a "el primero que salga"');
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{balanza,catalogo_general,encargos}');

\echo == Todas las pruebas del envío rápido dieron bien
