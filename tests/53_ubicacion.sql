-- =====================================================================
-- Pruebas: ubicación de los clientes y de cada parada marcada (módulo reparto). Negocio C.
-- =====================================================================
select set_config('prueba.hoy_ar', ((now() at time zone 'America/Argentina/Buenos_Aires')::date)::text, false);   -- el día del negocio (hoy_negocio), no el del servidor
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{reparto}');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select set_config('prueba.ub_cli', (select (x ->> 'id') from jsonb_array_elements(public.recorridos()) r,
  jsonb_array_elements(public.recorrido((r ->> 'id')::bigint) -> 'clientes') x limit 1), false);

\echo == La ubicación del cliente
select pruebas.ok((public.ubicar_cliente(current_setting('prueba.ub_cli')::bigint, -31.4201234567, -64.1888) ->> 'lat')::numeric = -31.420123,
  'la empleada guarda la ubicación (con 6 decimales)');
select pruebas.ok((public.reparto_cliente(current_setting('prueba.ub_cli')::bigint) ->> 'lng')::numeric = -64.1888, 'la ficha la muestra');
select pruebas.falla(format($$select public.ubicar_cliente(%s, 95, 10)$$, current_setting('prueba.ub_cli')), 'inválida', 'una latitud imposible');
select pruebas.falla(format($$select public.ubicar_cliente(%s, -31, null)$$, current_setting('prueba.ub_cli')), 'inválida', 'solo una coordenada');
select pruebas.falla(format($$select public.ubicar_cliente(%s, 0, 0)$$, current_setting('prueba.ub_cli')), 'inválida', 'el 0,0 (GPS sin dato)');

\echo == Dónde se marcó la parada
select set_config('prueba.ub_rec', (select r ->> 'id' from jsonb_array_elements(public.recorridos()) r
  where exists (select 1 from jsonb_array_elements(public.recorrido((r ->> 'id')::bigint) -> 'clientes') x where x ->> 'id' = current_setting('prueba.ub_cli')) limit 1), false);
select set_config('prueba.ub_sal', public.crear_salida(jsonb_build_object('recorrido_id', current_setting('prueba.ub_rec'), 'fecha', current_setting('prueba.hoy_ar')::date + 1)) ->> 'id', false);
select set_config('prueba.ub_par', (select x ->> 'id' from jsonb_array_elements(public.salida(current_setting('prueba.ub_sal')::bigint) -> 'paradas') x
  where x ->> 'cliente_id' = current_setting('prueba.ub_cli')), false);
select public.marcar_parada(current_setting('prueba.ub_par')::bigint, '{"estado": "no_estaba", "ubicacion": {"lat": -31.42, "lng": -64.19, "precision": 12.6}}');
select pruebas.ok((select (x ->> 'marcada_lat')::numeric = -31.42 and (x ->> 'marcada_precision')::int = 13 and (x ->> 'lat')::numeric = -31.420123
  from jsonb_array_elements(public.salida(current_setting('prueba.ub_sal')::bigint) -> 'paradas') x where x ->> 'id' = current_setting('prueba.ub_par')),
  'la parada guarda dónde se marcó, y la salida trae la ubicación del cliente');
select public.marcar_parada(current_setting('prueba.ub_par')::bigint, '{"estado": "no_quiso"}');
select pruebas.ok((select x ->> 'marcada_lat' is null from jsonb_array_elements(public.salida(current_setting('prueba.ub_sal')::bigint) -> 'paradas') x
  where x ->> 'id' = current_setting('prueba.ub_par')), 'sin permiso de ubicación se marca igual (y no queda una vieja)');
select pruebas.ok((public.ubicar_cliente(current_setting('prueba.ub_cli')::bigint, null, null) ->> 'lat') is null, 'la ubicación del cliente se puede borrar');
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{balanza,catalogo_general,encargos}');

\echo == Todas las pruebas de ubicación dieron bien
