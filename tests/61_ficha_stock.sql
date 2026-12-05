-- =====================================================================
-- Pruebas: ficha de stock (ficha_stock) y el tipo y el comprobante de cada movimiento. Usa un negocio nuevo (F).
-- =====================================================================

\echo == Negocio F, solo para estas pruebas
insert into auth.users (id, aud, role, email, created_at, updated_at) values
  ('5f000000-0000-4000-8000-0000000000f1', 'authenticated', 'authenticated', 'local.ficha@prueba.test', now(), now()),
  ('5f000000-0000-4000-8000-0000000000f2', 'authenticated', 'authenticated', 'dueno.ficha@prueba.test', now(), now());
select set_config('prueba.neg_fs', public.admin_alta_negocio('Prueba Ficha', 'dueno.ficha@prueba.test', 'local.ficha@prueba.test', 'Fabio', '7777')::text, false);
select set_config('prueba.fabio', (select id from public.usuarios where nombre = 'Fabio' and negocio_id = current_setting('prueba.neg_fs')::uuid)::text, false);
select set_config('prueba.hoy_f', ((now() at time zone 'America/Argentina/Buenos_Aires')::date)::text, false);
set local role authenticated;

select pruebas.como('5f000000-0000-4000-8000-0000000000f1');
select set_config('prueba.t_fabio', public.iniciar_usuario(current_setting('prueba.fabio')::bigint, '7777') ->> 'token', false);
select pruebas.como('5f000000-0000-4000-8000-0000000000f1', current_setting('prueba.t_fabio'));
select set_config('prueba.fu', public.guardar_usuario(null, 'Flor', 'empleado', true, '8888') ->> 'id', false);
select set_config('prueba.f_prov', public.guardar_proveedor('{"nombre": "Molino F"}') ->> 'id', false);
select set_config('prueba.f_cli', public.guardar_cliente('{"nombre": "Fede"}') ->> 'id', false);
select public.abrir_turno(0);

\echo == Los movimientos de un producto, con su tipo
-- stock inicial 10 → compra 5 → venta 3 a Fede → devuelve 1 → salida de 2 → venta de 2, anulada → ajuste a 20
select set_config('prueba.f_arroz', public.guardar_producto('{"nombre": "Arroz F", "costo": 500, "precio": 900, "stock": 10}') ->> 'id', false);
select public.registrar_compra(jsonb_build_object('proveedor_id', current_setting('prueba.f_prov'), 'comprobante', 'A 0001-00000001',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.f_arroz'), 'cantidad', 5, 'costo', '500'))));
select set_config('prueba.f_v1', public.registrar_venta(gen_random_uuid(), format('[{"producto_id": %s, "cantidad": 3}]', current_setting('prueba.f_arroz'))::jsonb,
  '[{"forma": "Efectivo", "base": 2700}]', p_cliente_id => current_setting('prueba.f_cli')::bigint)::text, false);
select public.devolver_venta((current_setting('prueba.f_v1')::jsonb ->> 'id')::bigint,
  format('[{"id": %s, "cantidad": 1}]', current_setting('prueba.f_v1')::jsonb -> 'items' -> 0 ->> 'id')::jsonb, 'Efectivo');
select public.registrar_remito(jsonb_build_object('tipo', 'egreso', 'motivo', 'Vencido',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.f_arroz'), 'cantidad', 2))));
select set_config('prueba.f_v2', public.registrar_venta(gen_random_uuid(), format('[{"producto_id": %s, "cantidad": 2}]', current_setting('prueba.f_arroz'))::jsonb,
  '[{"forma": "Efectivo", "base": 1800}]') ->> 'id', false);
select public.anular_venta(current_setting('prueba.f_v2')::bigint);
select pruebas.falla(format($$select public.ajustar_stock(%s, 20)$$, current_setting('prueba.f_arroz')), 'motivo', 'el ajuste pide el motivo');
select pruebas.falla(format($$select public.ajustar_stock(%s, 20, '  ')$$, current_setting('prueba.f_arroz')), 'motivo', 'un motivo en blanco tampoco');
select public.ajustar_stock(current_setting('prueba.f_arroz')::bigint, 20, 'Conteo');
select pruebas.ok((public.ajustar_stock(current_setting('prueba.f_arroz')::bigint, 20) ->> 'stock')::numeric = 20, 'sin cambio no hace falta motivo');

\echo == La ficha de hoy
select set_config('prueba.ff', public.ficha_stock(current_setting('prueba.f_arroz')::bigint, current_setting('prueba.hoy_f')::date,
  current_setting('prueba.hoy_f')::date)::text, false);
select pruebas.ok((current_setting('prueba.ff')::jsonb ->> 'inicial')::numeric = 0, 'antes de cargarlo no había stock');
select pruebas.ok((current_setting('prueba.ff')::jsonb ->> 'final')::numeric = 20, 'termina con el stock de ahora');
select pruebas.ok((current_setting('prueba.ff')::jsonb ->> 'entradas')::numeric = 27 and (current_setting('prueba.ff')::jsonb ->> 'salidas')::numeric = 7,
  'entradas: 10 + 5 + 1 + 2 + 9; salidas: 3 + 2 + 2');
select pruebas.ok((current_setting('prueba.ff')::jsonb ->> 'cantidad')::int = 8, 'ocho movimientos');
select pruebas.ok((select jsonb_agg(x -> 'tipo' order by k) from jsonb_array_elements(current_setting('prueba.ff')::jsonb -> 'movimientos') with ordinality t(x, k))
  = '["inicial", "compra", "venta", "devolucion", "salida", "venta", "venta_anulada", "ajuste"]', 'cada movimiento con su tipo, en orden');
select pruebas.ok((select array_agg((x ->> 'stock')::numeric order by k) from jsonb_array_elements(current_setting('prueba.ff')::jsonb -> 'movimientos') with ordinality t(x, k))
  = array[10, 15, 12, 13, 11, 9, 11, 20]::numeric[], 'el stock después de cada movimiento');
select pruebas.ok(current_setting('prueba.ff')::jsonb -> 'movimientos' -> 1 @> '{"numero": "A 0001-00000001", "tercero": "Molino F", "cantidad": 5}',
  'la compra: comprobante del proveedor y su nombre');
select pruebas.ok(current_setting('prueba.ff')::jsonb -> 'movimientos' -> 2 @> format('{"numero": "#%s", "tercero": "Fede", "venta_id": %s}',
  current_setting('prueba.f_v1')::jsonb ->> 'numero', current_setting('prueba.f_v1')::jsonb ->> 'id')::jsonb, 'la venta: número y cliente');
select pruebas.ok(current_setting('prueba.ff')::jsonb -> 'movimientos' -> 3 @> '{"numero": "DV-0001", "tercero": "Fede"}', 'la devolución: su número y el cliente de la venta');
select pruebas.ok(current_setting('prueba.ff')::jsonb -> 'movimientos' -> 4 @> '{"numero": "RE-0001", "detalle": "Vencido"}', 'la salida: su número y el motivo');
select pruebas.ok(current_setting('prueba.ff')::jsonb -> 'movimientos' -> 7 @> '{"detalle": "Conteo", "usuario": "Fabio"}', 'el ajuste: motivo y quién');
select pruebas.ok(not (current_setting('prueba.ff')::jsonb -> 'producto' ? 'costo'), 'la ficha no trae el costo');

\echo == Otro período
select set_config('prueba.ff0', public.ficha_stock(current_setting('prueba.f_arroz')::bigint, current_setting('prueba.hoy_f')::date - 30,
  current_setting('prueba.hoy_f')::date - 1)::text, false);
select pruebas.ok((current_setting('prueba.ff0')::jsonb ->> 'cantidad')::int = 0 and (current_setting('prueba.ff0')::jsonb ->> 'inicial')::numeric = 0
  and (current_setting('prueba.ff0')::jsonb ->> 'final')::numeric = 0, 'hasta ayer: nada (lo de hoy no cuenta para ese período)');
select pruebas.falla(format($$select public.ficha_stock(%s, '2026-02-10', '2026-02-01')$$, current_setting('prueba.f_arroz')), 'Rango de fechas inválido', 'rango al revés');

\echo == El stock no se cambia desde la ficha del producto
select pruebas.falla(format($$select public.guardar_producto('{"id": %s, "nombre": "Arroz F", "precio": 900, "stock": 25}')$$, current_setting('prueba.f_arroz')),
  'Ajustar stock', 'guardar la ficha con otro stock no se puede');
select pruebas.ok((public.guardar_producto(jsonb_build_object('id', current_setting('prueba.f_arroz'), 'nombre', 'Arroz F largo fino', 'precio', 950, 'stock', 20)) ->> 'stock')::numeric = 20,
  'con el mismo stock se guarda');
select pruebas.ok((public.guardar_producto(jsonb_build_object('id', current_setting('prueba.f_arroz'), 'nombre', 'Arroz F largo fino', 'precio', 950)) ->> 'stock')::numeric = 20,
  'y sin el stock también (la ficha ya no lo manda)');
select pruebas.ok((public.ficha_stock(current_setting('prueba.f_arroz')::bigint, current_setting('prueba.hoy_f')::date, current_setting('prueba.hoy_f')::date)
  ->> 'cantidad')::int = 8, 'guardar la ficha no suma movimientos');

\echo == Lo ve el empleado
select pruebas.como('5f000000-0000-4000-8000-0000000000f1');
select set_config('prueba.t_flor', public.iniciar_usuario(current_setting('prueba.fu')::bigint, '8888') ->> 'token', false);
select pruebas.como('5f000000-0000-4000-8000-0000000000f1', current_setting('prueba.t_flor'));
select pruebas.ok((public.ficha_stock(current_setting('prueba.f_arroz')::bigint, current_setting('prueba.hoy_f')::date, current_setting('prueba.hoy_f')::date)
  ->> 'final')::numeric = 20, 'el empleado ve la ficha');
select pruebas.falla(format($$select public.ajustar_stock(%s, 5, 'Conteo')$$, current_setting('prueba.f_arroz')), 'dueño', 'pero no ajusta el stock');

\echo == Cada negocio ve lo suyo
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.t_ana'));
select pruebas.falla(format($$select public.ficha_stock(%s, current_date, current_date)$$, current_setting('prueba.f_arroz')),
  'Producto no encontrado', 'A no ve la ficha de un producto de F');
reset role;

\echo == Todas las pruebas de la ficha de stock dieron bien
