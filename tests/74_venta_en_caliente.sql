-- =====================================================================
-- Pruebas: venta en caliente. Salir con carga (el stock baja al salir), vender en la calle (con y sin cliente, sin repetir
-- con la misma clave, el tope del empleado), anular una venta, rendir con lo que volvió (faltante) y anular una salida con
-- carga (la carga vuelve). Negocio C, cliente "Mayorista Uno" (15%) de tests/70.
-- =====================================================================
reset role;
select set_config('prueba.vc_mods', (select modulos::text from public.negocios where id = current_setting('prueba.neg_c')::uuid), false);
select public.admin_modulos(current_setting('prueba.neg_c')::uuid,
  (select array_agg(distinct m) from unnest(current_setting('prueba.vc_mods')::text[] || array['reparto']) m));
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.abrir_turno(0) where coalesce(public.estado_caja() -> 'turno', 'null') = 'null'::jsonb;
select set_config('prueba.vc_gas', public.guardar_producto('{"nombre": "Gaseosa caliente", "precio": "1000", "stock": "100"}') ->> 'id', false);

\echo == Sale con carga
select set_config('prueba.vc_s', public.crear_envio(jsonb_build_object('carga', jsonb_build_array(
  jsonb_build_object('producto_id', current_setting('prueba.vc_gas'), 'cantidad', 30)))) ->> 'id', false);
select pruebas.ok((public.salida(current_setting('prueba.vc_s')::bigint) -> 'vehiculo' -> 'carga' -> 0 ->> 'cantidad')::numeric = 30, 'la hoja de ruta lleva la carga');
reset role;
select pruebas.ok((select stock = 70 from public.productos where id = current_setting('prueba.vc_gas')::bigint), 'el stock bajó al salir (100 − 30)');
select pruebas.ok((select count(*) = 1 from public.movimientos_stock where salida_id = current_setting('prueba.vc_s')::bigint and tipo = 'vehiculo' and cantidad = -30),
  'y quedó en la ficha de stock como carga al vehículo');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));

\echo == Vende en la calle
select set_config('prueba.vc_k1', gen_random_uuid()::text, false);
select public.vender_en_calle(current_setting('prueba.vc_s')::bigint, jsonb_build_object('clave', current_setting('prueba.vc_k1'), 'efectivo', 5000,
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.vc_gas'), 'cantidad', 5))));
select pruebas.falla(format($$select public.vender_en_calle(%s, '{"clave": "%s", "efectivo": 100, "items": [{"producto_id": %s, "cantidad": 1}]}')$$,
  current_setting('prueba.vc_s'), gen_random_uuid(), current_setting('prueba.vc_gas')), 'Sin cliente se cobra justo', 'sin cliente no queda nada a cuenta');
select public.vender_en_calle(current_setting('prueba.vc_s')::bigint, jsonb_build_object('clave', gen_random_uuid(), 'cliente_id', current_setting('prueba.my_cli'),
  'efectivo', 0, 'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.vc_gas'), 'cantidad', 10))));
select pruebas.ok((select count(*) = 2 from jsonb_array_elements(public.vender_en_calle(current_setting('prueba.vc_s')::bigint, jsonb_build_object('clave', current_setting('prueba.vc_k1'),
  'efectivo', 5000, 'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.vc_gas'), 'cantidad', 5)))) -> 'vehiculo' -> 'ventas')),
  'la misma venta mandada otra vez (misma clave) no se repite');
select pruebas.ok((select (v ->> 'importe')::numeric = 8500 from jsonb_array_elements(public.salida(current_setting('prueba.vc_s')::bigint) -> 'vehiculo' -> 'ventas') v
  where v ->> 'cliente' = 'Mayorista Uno'), 'al cliente, con su descuento (10 × 850)');
select set_config('prueba.vc_v3', (select v ->> 'id' from jsonb_array_elements(public.vender_en_calle(current_setting('prueba.vc_s')::bigint, jsonb_build_object('clave', gen_random_uuid(),
  'efectivo', 1000, 'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.vc_gas'), 'cantidad', 1)))) -> 'vehiculo' -> 'ventas') v
  where (v ->> 'efectivo')::numeric = 1000), false);
select pruebas.ok((select bool_or((v ->> 'anulada')::boolean) from jsonb_array_elements(public.anular_venta_calle(current_setting('prueba.vc_v3')::bigint) -> 'vehiculo' -> 'ventas') v),
  'una venta equivocada se anula');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla(format($$select public.vender_en_calle(%s, '{"clave": "%s", "efectivo": 500, "items": [{"producto_id": %s, "cantidad": 1, "precio": 500}]}')$$,
  current_setting('prueba.vc_s'), gen_random_uuid(), current_setting('prueba.vc_gas')), 'tu tope', 'el empleado no vende a mitad de precio');

\echo == Rendir con lo que volvió
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.falla(format($$select public.rendir_salida(%s, '{"efectivo_contado": 5000}')$$, current_setting('prueba.vc_s')), 'Contá lo que volvió', 'hay que contar lo que volvió');
-- subieron 30, se vendieron 15: debían volver 15 y volvieron 13
select set_config('prueba.vc_r', public.rendir_salida(current_setting('prueba.vc_s')::bigint, jsonb_build_object('efectivo_contado', 5000,
  'vuelve', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.vc_gas'), 'cantidad', 13))))::text, false);
select pruebas.ok((current_setting('prueba.vc_r')::jsonb ->> 'ventas')::int = 2 and (current_setting('prueba.vc_r')::jsonb ->> 'efectivo_esperado')::numeric = 5000,
  'las dos ventas en la calle pasan a ser ventas, y se espera el efectivo que cobró');
select pruebas.ok((current_setting('prueba.vc_r')::jsonb -> 'faltantes' -> 0 ->> 'cantidad')::numeric = 2, 'faltan 2');
reset role;
select pruebas.ok((select stock = 83 from public.productos where id = current_setting('prueba.vc_gas')::bigint), 'el stock: 100 − 15 vendidas − 2 que faltan = 83');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));

\echo == Anular una salida con carga
select set_config('prueba.vc_s2', public.crear_envio(jsonb_build_object('carga', jsonb_build_array(
  jsonb_build_object('producto_id', current_setting('prueba.vc_gas'), 'cantidad', 10)))) ->> 'id', false);
select public.anular_salida(current_setting('prueba.vc_s2')::bigint);
reset role;
select pruebas.ok((select stock = 83 from public.productos where id = current_setting('prueba.vc_gas')::bigint), 'al anular, la carga vuelve al stock');
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, current_setting('prueba.vc_mods')::text[]);
