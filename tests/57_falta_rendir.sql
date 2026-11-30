-- =====================================================================
-- Pruebas: lo entregado que todavía no se rindió (módulo reparto). Negocio C.
-- =====================================================================
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{reparto}');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.abrir_turno(0) where coalesce(public.estado_caja() -> 'turno', 'null') = 'null'::jsonb;
select set_config('prueba.fr_prod', public.guardar_producto('{"nombre": "Gaseosa falta rendir", "precio": 1000}') ->> 'id', false);
select set_config('prueba.fr_cli', public.guardar_cliente('{"nombre": "Falta Rendir"}') ->> 'id', false);
select set_config('prueba.fr_ped', public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.fr_cli'), 'primero', true,
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.fr_prod'), 'cantidad', 3)))) ->> 'id', false);
select set_config('prueba.fr_env', public.crear_envio(jsonb_build_object('pedidos', jsonb_build_array(current_setting('prueba.fr_ped')::bigint))) ->> 'id', false);

\echo == Antes de marcar
select pruebas.ok((select p ->> 'estado' = 'en_salida' and p ->> 'parada' = 'pendiente' from jsonb_array_elements(public.pedidos_reparto()) p
  where p ->> 'id' = current_setting('prueba.fr_ped')), 'el pedido dice que su parada está pendiente');
select pruebas.ok(public.reparto_sin_rendir(current_setting('prueba.fr_cli')::bigint) = '[]'::jsonb, 'nada entregado sin rendir');

\echo == Entregado, sin pagar, sin rendir
select public.marcar_parada((x ->> 'id')::bigint, jsonb_build_object('estado', 'entregado', 'items', x -> 'items', 'efectivo', 500))
  from jsonb_array_elements(public.salida(current_setting('prueba.fr_env')::bigint) -> 'paradas') x;
select pruebas.ok((select p ->> 'parada' = 'entregado' from jsonb_array_elements(public.pedidos_reparto()) p
  where p ->> 'id' = current_setting('prueba.fr_ped')), 'el pedido dice "entregado" (falta rendir)');
select pruebas.ok((select (x ->> 'total')::numeric = 3000 and (x ->> 'a_cuenta')::numeric = 2500 and (x ->> 'envio')::boolean
  from jsonb_array_elements(public.reparto_sin_rendir(current_setting('prueba.fr_cli')::bigint)) x), 'la ficha ve $3000 entregados, $2500 a cuenta');
select pruebas.falla(format('select public.cancelar_pedido_reparto(%s)', current_setting('prueba.fr_ped')), 'ya pasó por ese cliente', 'no se cancela un pedido ya marcado');

\echo == Al rendir desaparece
select public.rendir_salida(current_setting('prueba.fr_env')::bigint, '{"efectivo_contado": 500}');
select pruebas.ok(public.reparto_sin_rendir(current_setting('prueba.fr_cli')::bigint) = '[]'::jsonb, 'rendido: ya está en la cuenta, no en "sin rendir"');
select pruebas.ok(not exists (select 1 from jsonb_array_elements(public.pedidos_reparto()) p where p ->> 'id' = current_setting('prueba.fr_ped')),
  'el pedido ya no está para repartir');
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{balanza,catalogo_general,encargos}');

\echo == Todas las pruebas de "falta rendir" dieron bien
