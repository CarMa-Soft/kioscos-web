-- =====================================================================
-- Pruebas: desde la caja, el empleado le agrega un código leído a un producto que ya está (agregar_codigo_caja).
-- Negocio C: Cami (empleada). agregar_codigo sigue siendo solo del dueño (tests/17).
-- =====================================================================
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select set_config('prueba.cc1', public.alta_desde_caja('{"nombre": "Jugo en caja", "codigo": "7791111000011", "precio": 900}') ->> 'id', false);
select set_config('prueba.cc2', public.alta_desde_caja('{"nombre": "Jugo sin código", "precio": 900}') ->> 'id', false);

\echo == La empleada le agrega el código a un producto que ya está
select pruebas.ok(public.agregar_codigo_caja(current_setting('prueba.cc1')::bigint, ' 7791111000028 ') -> 'codigos' = '["7791111000028"]'::jsonb,
  'queda como otro código del producto');
select pruebas.ok(not (public.agregar_codigo_caja(current_setting('prueba.cc2')::bigint, '7791111000035') ? 'costo'), 'no devuelve el costo');
select pruebas.ok(pruebas.prod(current_setting('prueba.cc2')) ->> 'codigo' = '7791111000035', 'sin código: queda como el principal');

\echo == Las mismas reglas que agregar_codigo
select pruebas.falla(format($$select public.agregar_codigo_caja(%s, '7791111000011')$$, current_setting('prueba.cc2')), 'ya lo tiene "Jugo en caja"',
  'un código de otro producto no');
select pruebas.falla(format($$select public.agregar_codigo_caja(%s, '7791111000028')$$, current_setting('prueba.cc1')), 'ya es de', 'ni dos veces en el mismo');
select pruebas.falla(format($$select public.agregar_codigo_caja(%s, 'con espacio')$$, current_setting('prueba.cc1')), 'sin espacios', 'sin espacios');
select pruebas.falla(format($$select public.agregar_codigo(%s, '7791111000042')$$, current_setting('prueba.cc1')), 'solo lo puede hacer el dueño',
  'agregar_codigo sigue siendo del dueño');

\echo == Otro negocio no toca los productos de C
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.t_ana'));
select pruebas.falla(format($$select public.agregar_codigo_caja(%s, '7791111000059')$$, current_setting('prueba.cc1')), 'Producto no encontrado', 'A no toca productos de C');
reset role;

\echo == Todas las pruebas de código desde la caja dieron bien
