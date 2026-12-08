-- =====================================================================
-- Pruebas: mayorista, etapa 3 (salir con los pedidos). crear_envio deja las paradas en el orden en que vienen los pedidos,
-- y la hoja de ruta trae lo del cliente para el remito (localidad, documento) y el N.º de sus pedidos. Negocio C, con el
-- cliente "Mayorista Uno" y la "Gaseosa mayorista" de tests/70.
-- =====================================================================
reset role;
select set_config('prueba.ms_mods', (select modulos::text from public.negocios where id = current_setting('prueba.neg_c')::uuid), false);
select public.admin_modulos(current_setting('prueba.neg_c')::uuid,
  (select array_agg(distinct m) from unnest(current_setting('prueba.ms_mods')::text[] || array['reparto']) m));
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));

\echo == Salir con dos pedidos, en el orden elegido
select set_config('prueba.ms_cli2', public.guardar_cliente('{"nombre": "Almacén Dos", "localidad": "Funes", "doc_tipo": 80, "documento": "20111111112"}') ->> 'id', false);
select set_config('prueba.ms_p1', public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.my_cli'), 'primero', true,
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.my_gas'), 'cantidad', 12)))) ->> 'id', false);
select set_config('prueba.ms_p2', public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.ms_cli2'), 'primero', true,
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.my_gas'), 'cantidad', 6)))) ->> 'id', false);
-- el segundo pedido primero: así sale la vuelta
select set_config('prueba.ms_s', public.crear_envio(jsonb_build_object('pedidos',
  jsonb_build_array(current_setting('prueba.ms_p2')::bigint, current_setting('prueba.ms_p1')::bigint)))::text, false);
select pruebas.ok(current_setting('prueba.ms_s')::jsonb -> 'paradas' -> 0 ->> 'cliente' = 'Almacén Dos'
  and current_setting('prueba.ms_s')::jsonb -> 'paradas' -> 1 ->> 'cliente' = 'Mayorista Uno', 'las paradas, en el orden en que vinieron los pedidos');
select pruebas.ok(current_setting('prueba.ms_s')::jsonb -> 'paradas' -> 0 ->> 'localidad' = 'Funes'
  and current_setting('prueba.ms_s')::jsonb -> 'paradas' -> 0 ->> 'documento' = '20111111112', 'la parada trae la localidad y el CUIT (para el remito)');
select pruebas.ok((current_setting('prueba.ms_s')::jsonb -> 'paradas' -> 0 -> 'pedidos' -> 0 ->> 'numero')::int
  = (select (public.pedidos_reparto_json(current_setting('prueba.ms_p2')::bigint) ->> 'numero')::int), 'y el N.º del pedido');
select pruebas.ok((select sum((x ->> 'cantidad')::numeric) = 18 from jsonb_array_elements(current_setting('prueba.ms_s')::jsonb -> 'carga') x),
  'la carga suma lo de los dos (12 + 6)');

\echo == Se deja el negocio C como estaba
select public.anular_salida((current_setting('prueba.ms_s')::jsonb ->> 'id')::bigint);
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, current_setting('prueba.ms_mods')::text[]);
