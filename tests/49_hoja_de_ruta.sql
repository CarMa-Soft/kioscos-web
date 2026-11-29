-- =====================================================================
-- Pruebas: hoja de ruta (salidas y paradas) del módulo reparto. Negocio C.
-- =====================================================================
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{reparto}');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.hr_rec', public.guardar_recorrido(jsonb_build_object('nombre', 'Ruta prueba', 'dias', jsonb_build_array(1, 2, 3, 4, 5, 6, 7))) ->> 'id', false);
select set_config('prueba.hr1', public.guardar_cliente('{"nombre": "Ruta Uno", "direccion": "Mitre 10"}') ->> 'id', false);
select set_config('prueba.hr2', public.guardar_cliente('{"nombre": "Ruta Dos"}') ->> 'id', false);
select set_config('prueba.hr_agua', public.guardar_producto('{"nombre": "Agua ruta 20 L", "precio": 3000}') ->> 'id', false);
select public.ordenar_recorrido(current_setting('prueba.hr_rec')::bigint, array[current_setting('prueba.hr2'), current_setting('prueba.hr1')]::bigint[]);
select public.guardar_pedido_fijo(current_setting('prueba.hr1')::bigint, jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.hr_agua'), 'cantidad', 2)));
select public.guardar_pedido_fijo(current_setting('prueba.hr2')::bigint, jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.hr_agua'), 'cantidad', 1)));

\echo == Salir con el recorrido
select pruebas.ok(exists (select 1 from jsonb_array_elements(public.salidas() -> 'hoy') r where (r ->> 'id')::bigint = current_setting('prueba.hr_rec')::bigint),
  'el recorrido toca hoy');
select set_config('prueba.sal', public.crear_salida(jsonb_build_object('recorrido_id', current_setting('prueba.hr_rec'))) ->> 'id', false);
select pruebas.ok((select jsonb_agg(x ->> 'cliente') = '["Ruta Dos", "Ruta Uno"]'::jsonb from jsonb_array_elements(public.salida(current_setting('prueba.sal')::bigint) -> 'paradas') x),
  'las paradas en el orden del recorrido');
select pruebas.ok((select (x ->> 'cantidad')::numeric = 3 from jsonb_array_elements(public.salida(current_setting('prueba.sal')::bigint) -> 'carga') x),
  'la carga suma los pedidos fijos: 3 aguas');
select pruebas.ok(public.crear_salida(jsonb_build_object('recorrido_id', current_setting('prueba.hr_rec'))) ->> 'id' = current_setting('prueba.sal'),
  'salir otra vez el mismo día devuelve la misma salida');
select set_config('prueba.par1', (select x ->> 'id' from jsonb_array_elements(public.salida(current_setting('prueba.sal')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Ruta Uno'), false);
select set_config('prueba.par2', (select x ->> 'id' from jsonb_array_elements(public.salida(current_setting('prueba.sal')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Ruta Dos'), false);

\echo == Marcar paradas (la empleada)
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.ok((public.marcar_parada(current_setting('prueba.par1')::bigint, jsonb_build_object('estado', 'entregado',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.hr_agua'), 'cantidad', 3)), 'efectivo', 5000)) ->> 'importe')::numeric = 9000,
  'dejó 3 aguas (al precio de la parada): 9000; pagó 5000 en efectivo');
select pruebas.ok((public.marcar_parada(current_setting('prueba.par2')::bigint, '{"estado": "no_estaba"}') ->> 'estado') = 'no_estaba', 'el otro no estaba');
select pruebas.ok((select (t ->> 'entregadas')::int = 1 and (t ->> 'pendientes')::int = 0 and (t ->> 'efectivo')::numeric = 5000 and (t ->> 'vendido')::numeric = 9000
  from (select public.salida(current_setting('prueba.sal')::bigint) -> 'totales' t) x), 'totales: 1 entrega, 9000 vendido, 5000 en efectivo');
select pruebas.ok((select (x -> 'pedido' -> 0 ->> 'cantidad')::numeric = 1 and (x -> 'items' -> 0 ->> 'cantidad')::numeric = 1
  from jsonb_array_elements(public.salida(current_setting('prueba.sal')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Ruta Dos'), 'el que no estaba conserva lo que se le iba a llevar');
select pruebas.falla(format($$select public.marcar_parada(%s, '{"estado": "volando"}')$$, current_setting('prueba.par1')), 'Estado inválido', 'un estado que no existe');
select pruebas.falla(format($$select public.marcar_parada(%s, '{"estado": "entregado", "efectivo": -1}')$$, current_setting('prueba.par1')), 'negativos', 'efectivo negativo');
select pruebas.falla(format($$select public.marcar_parada(%s, '{"estado": "entregado", "envases": [{"tipo_id": 1, "entregados": 1}]}')$$, current_setting('prueba.par1')),
  'no tiene el módulo', 'envases sin el módulo envases');

\echo == Un cliente fuera del recorrido
reset role;
select set_config('prueba.hr3', (select id::text from public.clientes where negocio_id = current_setting('prueba.neg_c')::uuid and activo
  and id not in (current_setting('prueba.hr1')::bigint, current_setting('prueba.hr2')::bigint) limit 1), false);
set local role authenticated;
select pruebas.ok(jsonb_array_length(public.agregar_parada(current_setting('prueba.sal')::bigint, current_setting('prueba.hr3')::bigint) -> 'paradas') = 3, 'se suma al final');
select pruebas.falla(format($$select public.agregar_parada(%s, %s)$$, current_setting('prueba.sal'), current_setting('prueba.hr3')), 'ya está', 'no se repite');
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{}');

\echo == Todas las pruebas de la hoja de ruta dieron bien
