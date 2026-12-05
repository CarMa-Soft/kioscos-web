-- =====================================================================
-- Pruebas: un producto "a revisar" sigue a revisar mientras se guarde sin costo; sale cuando se guarda con costo.
-- Negocio C (Carla, dueña).
-- =====================================================================
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.sc', public.alta_desde_caja('{"nombre": "Prueba sin costo", "precio": 500}')::text, false);

\echo == Guardado sin costo: sigue a revisar
select public.guardar_producto(jsonb_build_object('id', current_setting('prueba.sc')::jsonb ->> 'id', 'nombre', 'Prueba sin costo',
  'precio', 500, 'costo', 0, 'stock_min', 0));
select pruebas.ok((pruebas.prod(current_setting('prueba.sc')::jsonb ->> 'id') ->> 'a_revisar')::boolean, 'con costo 0 sigue a revisar');

\echo == Guardado con costo: sale de a revisar
select public.guardar_producto(jsonb_build_object('id', current_setting('prueba.sc')::jsonb ->> 'id', 'nombre', 'Prueba sin costo',
  'precio', 500, 'costo', 300, 'stock_min', 0));
select pruebas.ok(not (pruebas.prod(current_setting('prueba.sc')::jsonb ->> 'id') ->> 'a_revisar')::boolean, 'con costo deja de estar a revisar');

\echo == Un producto ya revisado no vuelve a revisar aunque se le borre el costo
select public.guardar_producto(jsonb_build_object('id', current_setting('prueba.sc')::jsonb ->> 'id', 'nombre', 'Prueba sin costo',
  'precio', 500, 'costo', 0, 'stock_min', 0));
select pruebas.ok(not (pruebas.prod(current_setting('prueba.sc')::jsonb ->> 'id') ->> 'a_revisar')::boolean, 'no vuelve a revisar');
reset role;

\echo == Todas las pruebas de a revisar sin costo dieron bien
