-- =====================================================================
-- Pruebas: recorridos de reparto y pedidos fijos (módulo reparto). Negocio C.
-- =====================================================================
\echo == Sin el módulo no se puede
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.falla($$select public.recorridos()$$, 'no tiene el módulo', 'recorridos() sin el módulo');
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{reparto}');

\echo == Recorridos
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.rec', public.guardar_recorrido(jsonb_build_object('nombre', 'Centro', 'dias', jsonb_build_array(5, 2, 2),
  'repartidor_id', current_setting('prueba.cami')::bigint)) ->> 'id', false);
select pruebas.ok(r -> 'dias' = '[2, 5]'::jsonb and r ->> 'repartidor' = 'Cami', 'martes y viernes (sin repetir, en orden), con Cami de repartidora')
  from (select public.recorrido(current_setting('prueba.rec')::bigint) r) x;
select pruebas.falla($$select public.guardar_recorrido('{"nombre": " centro "}')$$, 'Ya hay un recorrido', 'no repite nombres');
select pruebas.falla($$select public.guardar_recorrido('{"nombre": "Norte", "dias": [8]}')$$, 'Días inválidos', 'un día que no existe');
select set_config('prueba.rc1', public.guardar_cliente('{"nombre": "Reparto Uno", "direccion": "San Martín 100"}') ->> 'id', false);
select set_config('prueba.rc2', public.guardar_cliente('{"nombre": "Reparto Dos"}') ->> 'id', false);
select set_config('prueba.rc3', public.guardar_cliente('{"nombre": "Reparto Tres"}') ->> 'id', false);

\echo == Los clientes, en orden
select pruebas.ok((select jsonb_agg(c ->> 'nombre') = '["Reparto Tres", "Reparto Uno", "Reparto Dos"]'::jsonb
  from jsonb_array_elements(public.ordenar_recorrido(current_setting('prueba.rec')::bigint,
    array[current_setting('prueba.rc3'), current_setting('prueba.rc1'), current_setting('prueba.rc2')]::bigint[]) -> 'clientes') c),
  'quedan en el orden en que se visitan');
select pruebas.falla(format($$select public.ordenar_recorrido(%s, array[%s, %s]::bigint[])$$, current_setting('prueba.rec'),
  current_setting('prueba.rc1'), current_setting('prueba.rc1')), 'dos veces', 'un cliente repetido');
select pruebas.ok((select (r -> 'recorridos' -> 0 ->> 'orden')::int = 2 and (r -> 'recorridos' -> 0 ->> 'de')::int = 3
  from (select public.reparto_cliente(current_setting('prueba.rc1')::bigint) r) x), 'la ficha dice: 2.º de 3 en Centro');
select pruebas.ok((select (r ->> 'clientes')::int = 3 from jsonb_array_elements(public.recorridos()) r), 'la lista de recorridos cuenta 3 clientes');

\echo == Pedido fijo
select set_config('prueba.agua', public.guardar_producto('{"nombre": "Agua 20 L reparto", "precio": 2500}') ->> 'id', false);
select pruebas.ok((select jsonb_array_length(r -> 'pedido') = 1 and (r -> 'pedido' -> 0 ->> 'cantidad')::numeric = 3
  from (select public.guardar_pedido_fijo(current_setting('prueba.rc1')::bigint, jsonb_build_array(
    jsonb_build_object('producto_id', current_setting('prueba.agua'), 'cantidad', 2),
    jsonb_build_object('producto_id', current_setting('prueba.agua'), 'cantidad', 1))) r) x), 'el mismo producto dos veces se suma: 3 aguas');
select pruebas.ok((select c -> 'pedido' -> 0 ->> 'nombre' = 'Agua 20 L reparto' from jsonb_array_elements(public.recorrido(current_setting('prueba.rec')::bigint) -> 'clientes') c
  where (c ->> 'id')::bigint = current_setting('prueba.rc1')::bigint), 'el recorrido muestra el pedido fijo');
select pruebas.falla(format($$select public.guardar_pedido_fijo(%s, '[{"producto_id": %s, "cantidad": 0}]')$$, current_setting('prueba.rc1'), current_setting('prueba.agua')),
  'mayor a 0', 'cantidad 0');

\echo == La empleada
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.ok(jsonb_array_length(public.recorridos()) = 1, 've los recorridos');
select pruebas.ok(jsonb_array_length(public.guardar_pedido_fijo(current_setting('prueba.rc2')::bigint, jsonb_build_array(
  jsonb_build_object('producto_id', current_setting('prueba.agua'), 'cantidad', 1))) -> 'pedido') = 1, 'puede anotar el pedido fijo de un cliente');
select pruebas.falla($$select public.guardar_recorrido('{"nombre": "Sur"}')$$, 'dueño', 'no crea recorridos');
select pruebas.falla(format($$select public.ordenar_recorrido(%s, '{}')$$, current_setting('prueba.rec')), 'dueño', 'no cambia el orden');
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{}');

\echo == Todas las pruebas de recorridos dieron bien
