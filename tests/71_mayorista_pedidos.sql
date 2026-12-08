-- =====================================================================
-- Pruebas: mayorista, etapa 2 (levantar el pedido). Número de pedido, clave (no se anota dos veces), precio fijo con el
-- descuento del cliente, fecha sin recorrido, lo comprometido y el precio del pedido en la hoja de ruta. Negocio C, con el
-- cliente "Mayorista Uno" (15%) y la "Gaseosa mayorista" (1.000, bulto de 12) de tests/70.
-- =====================================================================
reset role;
select set_config('prueba.mp_mods', (select modulos::text from public.negocios where id = current_setting('prueba.neg_c')::uuid), false);
select public.admin_modulos(current_setting('prueba.neg_c')::uuid,
  (select array_agg(distinct m) from unnest(current_setting('prueba.mp_mods')::text[] || array['reparto']) m));
select set_config('prueba.mp_comp', public.comprometido(current_setting('prueba.my_gas')::bigint)::text, false);   -- comprometido() es interna
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.mp_hoy', ((now() at time zone 'America/Argentina/Buenos_Aires')::date)::text, false);

\echo == Anotar el pedido
select set_config('prueba.mp_clave', gen_random_uuid()::text, false);
select set_config('prueba.mp_p', public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.my_cli'), 'primero', true,
  'fecha', current_setting('prueba.mp_hoy'), 'clave', current_setting('prueba.mp_clave'), 'nota', 'Entrar por el portón',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.my_gas'), 'cantidad', 24))))::text, false);
select pruebas.ok((current_setting('prueba.mp_p')::jsonb ->> 'numero')::int > 0
  and (current_setting('prueba.mp_p')::jsonb ->> 'numero')::int = (select max(numero) from public.pedidos_reparto where negocio_id = current_setting('prueba.neg_c')::uuid),
  'tiene número: el último del negocio');
select pruebas.ok((current_setting('prueba.mp_p')::jsonb -> 'items' -> 0 ->> 'precio')::numeric = 850
  and (current_setting('prueba.mp_p')::jsonb ->> 'total')::numeric = 20400 and (current_setting('prueba.mp_p')::jsonb -> 'items' -> 0 ->> 'bulto')::int = 12,
  'el precio con el 15% del cliente (24 × 850 = 20.400) y el bulto del producto');
select pruebas.ok(current_setting('prueba.mp_p')::jsonb ->> 'fecha' = current_setting('prueba.mp_hoy') and (current_setting('prueba.mp_p')::jsonb ->> 'primero')::boolean,
  'sin recorrido y con fecha');
select pruebas.ok((public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.my_cli'), 'primero', true,
  'clave', current_setting('prueba.mp_clave'), 'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.my_gas'), 'cantidad', 24))))
  ->> 'id') = current_setting('prueba.mp_p')::jsonb ->> 'id', 'mandado otra vez con la misma clave: no se anota dos veces');
select pruebas.falla(format($$select public.guardar_pedido_reparto('{"cliente_id": %s, "primero": true, "fecha": "2020-01-01", "items": [{"producto_id": %s, "cantidad": 1}]}')$$,
  current_setting('prueba.my_cli'), current_setting('prueba.my_gas')), 'La fecha ya pasó', 'una fecha pasada no');
reset role;
select pruebas.ok(public.comprometido(current_setting('prueba.my_gas')::bigint) = current_setting('prueba.mp_comp')::numeric + 24,
  'lo pedido queda comprometido (Pedidos a proveedores lo tiene en cuenta)');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));

\echo == El precio queda fijo
select public.guardar_producto(jsonb_build_object('id', current_setting('prueba.my_gas'), 'nombre', 'Gaseosa mayorista', 'precio', 1200));
select set_config('prueba.mp_yerba', public.guardar_producto('{"nombre": "Yerba mayorista", "precio": "2000", "stock": "50"}') ->> 'id', false);
select set_config('prueba.mp_p2', public.guardar_pedido_reparto(jsonb_build_object('id', current_setting('prueba.mp_p')::jsonb ->> 'id', 'primero', true,
  'fecha', current_setting('prueba.mp_hoy'), 'items', jsonb_build_array(
    jsonb_build_object('producto_id', current_setting('prueba.my_gas'), 'cantidad', 12),
    jsonb_build_object('producto_id', current_setting('prueba.my_gas'), 'cantidad', 2),
    jsonb_build_object('producto_id', current_setting('prueba.mp_yerba'), 'cantidad', 3))))::text, false);
select pruebas.ok((select (x ->> 'precio')::numeric = 850 and (x ->> 'cantidad')::numeric = 14 from jsonb_array_elements(current_setting('prueba.mp_p2')::jsonb -> 'items') x
  where (x ->> 'producto_id')::bigint = current_setting('prueba.my_gas')::bigint), 'al cambiarlo, lo que ya estaba sigue a 850 (y el mismo producto dos veces se suma)');
select pruebas.ok((select (x ->> 'precio')::numeric = 1700 from jsonb_array_elements(current_setting('prueba.mp_p2')::jsonb -> 'items') x
  where (x ->> 'producto_id')::bigint = current_setting('prueba.mp_yerba')::bigint), 'lo nuevo, al precio de hoy con el descuento');

\echo == En la hoja de ruta, al precio del pedido
select set_config('prueba.mp_env', public.crear_envio(jsonb_build_object('pedidos', jsonb_build_array((current_setting('prueba.mp_p')::jsonb ->> 'id')::bigint))) ->> 'id', false);
select pruebas.ok((select (x ->> 'precio')::numeric = 850 and (x ->> 'cantidad')::numeric = 14
  from jsonb_array_elements(public.salida(current_setting('prueba.mp_env')::bigint) -> 'paradas') pa, jsonb_array_elements(pa -> 'pedido') x
  where pa ->> 'cliente' = 'Mayorista Uno' and (x ->> 'producto_id')::bigint = current_setting('prueba.my_gas')::bigint),
  'la parada lleva la gaseosa a 850 aunque hoy valga 1.200');
select public.guardar_producto(jsonb_build_object('id', current_setting('prueba.my_gas'), 'nombre', 'Gaseosa mayorista', 'precio', 1000));

\echo == Se deja el negocio C como estaba
reset role;
select pruebas.ok((select count(distinct numero) = count(*) from public.pedidos_reparto where negocio_id = current_setting('prueba.neg_c')::uuid),
  'los pedidos del negocio (también los de envíos) tienen número, sin repetir');
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, current_setting('prueba.mp_mods')::text[]);
