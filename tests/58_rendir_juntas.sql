-- =====================================================================
-- Pruebas: rendir varias hojas de ruta juntas (módulo reparto). Negocio C.
-- =====================================================================
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{reparto}');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.abrir_turno(0) where coalesce(public.estado_caja() -> 'turno', 'null') = 'null'::jsonb;
select set_config('prueba.rj_prod', public.guardar_producto('{"nombre": "Soda rendir juntas", "precio": 1000}') ->> 'id', false);
select set_config('prueba.rj_c1', public.guardar_cliente('{"nombre": "Juntas Uno"}') ->> 'id', false);
select set_config('prueba.rj_c2', public.guardar_cliente('{"nombre": "Juntas Dos"}') ->> 'id', false);
select set_config('prueba.rj_c3', public.guardar_cliente('{"nombre": "Juntas Tres"}') ->> 'id', false);
select set_config('prueba.rj_e1', public.crear_envio(jsonb_build_object('cliente_id', current_setting('prueba.rj_c1'),
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.rj_prod'), 'cantidad', 1)))) ->> 'id', false);
select set_config('prueba.rj_e2', public.crear_envio(jsonb_build_object('cliente_id', current_setting('prueba.rj_c2'),
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.rj_prod'), 'cantidad', 2)))) ->> 'id', false);
select set_config('prueba.rj_e3', public.crear_envio(jsonb_build_object('cliente_id', current_setting('prueba.rj_c3'),
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.rj_prod'), 'cantidad', 1)))) ->> 'id', false);
select public.marcar_parada((x ->> 'id')::bigint, jsonb_build_object('estado', 'entregado', 'items', x -> 'items', 'efectivo', 1000))
  from jsonb_array_elements(public.salida(current_setting('prueba.rj_e1')::bigint) -> 'paradas') x;
select public.marcar_parada((x ->> 'id')::bigint, jsonb_build_object('estado', 'entregado', 'items', x -> 'items', 'efectivo', 500))
  from jsonb_array_elements(public.salida(current_setting('prueba.rj_e2')::bigint) -> 'paradas') x;

\echo == Con una hoja sin marcar no se rinde ninguna
select pruebas.falla(format($$select public.rendir_salidas(jsonb_build_object('grupos', jsonb_build_array(jsonb_build_object('ids', jsonb_build_array(%s, %s), 'efectivo_contado', 1500))))$$,
  current_setting('prueba.rj_e1'), current_setting('prueba.rj_e3')), 'sin marcar', 'la tercera tiene una parada pendiente');
select pruebas.ok((public.salida(current_setting('prueba.rj_e1')::bigint) ->> 'estado') = 'abierta', 'todo o nada: la primera sigue abierta');
select pruebas.falla($$select public.rendir_salidas('{"grupos": []}')$$, 'qué hojas', 'sin hojas');

\echo == Dos hojas juntas: entregó $1200 de $1500
select pruebas.ok((select (r ->> 'hojas')::int = 2 and (r ->> 'ventas')::int = 2 and (r ->> 'diferencia')::numeric = -300
  from (select public.rendir_salidas(jsonb_build_object('grupos', jsonb_build_array(jsonb_build_object('ids',
    jsonb_build_array(current_setting('prueba.rj_e1')::bigint, current_setting('prueba.rj_e2')::bigint), 'efectivo_contado', 1200)))) r) x),
  'dos hojas, dos ventas, faltan $300');
select pruebas.ok((select (a ->> 'estado') = 'rendida' and (a ->> 'efectivo_contado')::numeric = 1000
    and (b ->> 'estado') = 'rendida' and (b ->> 'efectivo_contado')::numeric = 200
  from (select public.salida(current_setting('prueba.rj_e1')::bigint) a, public.salida(current_setting('prueba.rj_e2')::bigint) b) x),
  'la primera recibe lo suyo ($1000), la última el resto ($200)');
reset role;
select pruebas.ok(public.saldo_cliente(current_setting('prueba.rj_c2')::bigint) = 1500, 'Juntas Dos debe $1500 (2000 − 500)');
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{balanza,catalogo_general,encargos}');

\echo == Todas las pruebas de rendir juntas dieron bien
