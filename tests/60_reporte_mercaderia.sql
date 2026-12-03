-- =====================================================================
-- Pruebas: Reportes → Mercadería (reporte_mercaderia). Usa un negocio nuevo (M) para controlar los números exactos.
-- =====================================================================

\echo == Negocio M, solo para estas pruebas
insert into auth.users (id, aud, role, email, created_at, updated_at) values
  ('e0000000-0000-4000-8000-0000000000e1', 'authenticated', 'authenticated', 'local.m@prueba.test', now(), now()),
  ('e0000000-0000-4000-8000-0000000000e2', 'authenticated', 'authenticated', 'dueno.m@prueba.test', now(), now());
select set_config('prueba.neg_m', public.admin_alta_negocio('Prueba M', 'dueno.m@prueba.test', 'local.m@prueba.test', 'Marta', '5555')::text, false);
select set_config('prueba.marta', (select id from public.usuarios where nombre = 'Marta' and negocio_id = current_setting('prueba.neg_m')::uuid)::text, false);
select set_config('prueba.hoy_m', ((now() at time zone 'America/Argentina/Buenos_Aires')::date)::text, false);
set local role authenticated;

select pruebas.como('e0000000-0000-4000-8000-0000000000e1');
select set_config('prueba.t_marta', public.iniciar_usuario(current_setting('prueba.marta')::bigint, '5555') ->> 'token', false);
select pruebas.como('e0000000-0000-4000-8000-0000000000e1', current_setting('prueba.t_marta'));
select set_config('prueba.mu', public.guardar_usuario(null, 'Mili', 'empleado', true, '6666') ->> 'id', false);
select set_config('prueba.m_cat', public.guardar_categoria(null, 'Almacén M') ->> 'id', false);
select set_config('prueba.m_prov', public.guardar_proveedor('{"nombre": "Distribuidora M"}') ->> 'id', false);
select set_config('prueba.m_yerba', public.guardar_producto(jsonb_build_object('nombre', 'Yerba M', 'costo', 600, 'precio', 1000, 'stock', 20, 'stock_min', 5,
  'categoria_id', current_setting('prueba.m_cat'), 'marca', 'Marca M', 'codigo', '7790000000017')) ->> 'id', false);
select set_config('prueba.m_queso', public.guardar_producto('{"nombre": "Queso M", "costo": 5000, "precio": 8000, "stock": 5, "por_peso": true}') ->> 'id', false);
select set_config('prueba.m_fosforos', public.guardar_producto('{"nombre": "Fósforos M", "costo": 100, "precio": 200, "stock": 4}') ->> 'id', false);
select set_config('prueba.m_velas', public.guardar_producto('{"nombre": "Velas M", "costo": 300, "precio": 500, "stock": 0}') ->> 'id', false);
select set_config('prueba.m_pilas', public.guardar_producto('{"nombre": "Pilas M", "costo": 1000, "precio": 2000, "stock": 6}') ->> 'id', false);
select set_config('prueba.m_nuevo', public.guardar_producto('{"nombre": "Nuevo M", "costo": 100, "precio": 200, "stock": 9}') ->> 'id', false);
select public.abrir_turno(0);
-- venta 1: 3 yerbas; venta 2: 1 yerba + 0,5 kg de queso + una fotocopia (Varios); venta 3: 2 yerbas, anulada;
-- venta 4: 1 pila (después se la pasa a hace 40 días); devolución: 1 yerba de la venta 1
select set_config('prueba.m1', public.registrar_venta(gen_random_uuid(), format('[{"producto_id": %s, "cantidad": 3}]', current_setting('prueba.m_yerba'))::jsonb,
  '[{"forma": "Efectivo", "base": 3000}]')::text, false);
select set_config('prueba.m2', public.registrar_venta(gen_random_uuid(),
  format('[{"producto_id": %s, "cantidad": 1}, {"producto_id": %s, "cantidad": 0.5}, {"nombre": "Fotocopia", "importe": 100}]',
    current_setting('prueba.m_yerba'), current_setting('prueba.m_queso'))::jsonb, '[{"forma": "Efectivo", "base": 5100}]')::text, false);
select set_config('prueba.m3', public.registrar_venta(gen_random_uuid(), format('[{"producto_id": %s, "cantidad": 2}]', current_setting('prueba.m_yerba'))::jsonb,
  '[{"forma": "Efectivo", "base": 2000}]')::text, false);
select public.anular_venta((current_setting('prueba.m3')::jsonb ->> 'id')::bigint);
select set_config('prueba.m4', public.registrar_venta(gen_random_uuid(), format('[{"producto_id": %s, "cantidad": 1}]', current_setting('prueba.m_pilas'))::jsonb,
  '[{"forma": "Efectivo", "base": 2000}]')::text, false);
select public.devolver_venta((current_setting('prueba.m1')::jsonb ->> 'id')::bigint,
  format('[{"id": %s, "cantidad": 1}]', current_setting('prueba.m1')::jsonb -> 'items' -> 0 ->> 'id')::jsonb, 'Efectivo');
reset role;
-- como dueño de la base: la venta de pilas fue hace 40 días, y todos menos "Nuevo M" se crearon hace 90
-- (con 60 días también tienen que entrar: se pide "cargados hace más de 60")
update public.ventas set fecha = now() - interval '40 days' where id = (current_setting('prueba.m4')::jsonb ->> 'id')::bigint;
update public.productos set creado = now() - interval '90 days'
  where negocio_id = current_setting('prueba.neg_m')::uuid and id <> current_setting('prueba.m_nuevo')::bigint;
-- el proveedor habitual de la yerba (como lo deja una compra)
update public.productos set proveedor_id = current_setting('prueba.m_prov')::bigint where id = current_setting('prueba.m_yerba')::bigint;

\echo == Lo vendido hoy
set local role authenticated;
select pruebas.como('e0000000-0000-4000-8000-0000000000e1', current_setting('prueba.t_marta'));
select set_config('prueba.rm', public.reporte_mercaderia(current_setting('prueba.hoy_m')::date, current_setting('prueba.hoy_m')::date)::text, false);
select pruebas.ok((current_setting('prueba.rm')::jsonb ->> 'tickets')::int = 2, 'cuenta las ventas del período, sin la anulada ni la de hace 40 días');
select pruebas.ok((current_setting('prueba.rm')::jsonb ->> 'unidades')::numeric = 3, 'unidades: 3 + 1 yerbas menos la devuelta (sin la anulada ni Varios)');
select pruebas.ok((current_setting('prueba.rm')::jsonb ->> 'kilos')::numeric = 0.5, 'los kilos van aparte');
select pruebas.ok((current_setting('prueba.rm')::jsonb ->> 'articulos')::numeric = 5, 'artículos de los tickets: 3 + 1 + el queso como 1');
select pruebas.ok((current_setting('prueba.rm')::jsonb ->> 'productos_distintos')::int = 2, 'productos distintos: yerba y queso');
select pruebas.ok(current_setting('prueba.rm')::jsonb -> 'mas_vendidos' @> format('[{"id": %s, "cantidad": 3, "por_dia": 3, "stock": 17, "stock_min": 5, "dias_stock": 5.7}]',
  current_setting('prueba.m_yerba'))::jsonb, 'más vendidos: la yerba con lo que sale por día y los días de stock (17 / 3)');
select pruebas.ok(current_setting('prueba.rm')::jsonb -> 'mas_vendidos' @> format('[{"id": %s, "categoria_id": %s, "categoria": "Almacén M",
    "proveedor_id": %s, "proveedor": "Distribuidora M", "marca": "Marca M", "codigo": "7790000000017"}]',
  current_setting('prueba.m_yerba'), current_setting('prueba.m_cat'), current_setting('prueba.m_prov'))::jsonb,
  'con la categoría, el proveedor habitual, la marca y el código (para filtrar)');
select pruebas.ok((select x -> 'categoria' = 'null'::jsonb and x -> 'proveedor' = 'null'::jsonb
    from jsonb_array_elements(current_setting('prueba.rm')::jsonb -> 'mas_vendidos') x where (x ->> 'id') = current_setting('prueba.m_queso')),
  'sin categoría ni proveedor: null');
select pruebas.ok((current_setting('prueba.rm')::jsonb -> 'mas_vendidos' -> 1 ->> 'id') = current_setting('prueba.m_queso'),
  'los productos por kilo van después de los por unidad');
select pruebas.ok(jsonb_array_length(current_setting('prueba.rm')::jsonb -> 'mas_vendidos') = 2, 'sin Varios ni productos sin ventas');

\echo == Sin movimiento (30 días)
select set_config('prueba.sm', (current_setting('prueba.rm')::jsonb -> 'sin_movimiento')::text, false);
select pruebas.ok((current_setting('prueba.sm')::jsonb ->> 'cantidad')::int = 2, 'pilas (última venta hace 40 días) y fósforos (nunca)');
select pruebas.ok((current_setting('prueba.sm')::jsonb ->> 'costo')::numeric = 5400, 'lo inmovilizado al costo: 5 pilas × 1000 + 4 fósforos × 100');
select pruebas.ok((current_setting('prueba.sm')::jsonb -> 'productos' -> 0 ->> 'id') = current_setting('prueba.m_pilas')
  and (current_setting('prueba.sm')::jsonb -> 'productos' -> 0 ->> 'ultima_venta') is not null
  and jsonb_typeof(current_setting('prueba.sm')::jsonb -> 'productos' -> 1 -> 'ultima_venta') = 'null', 'ordenados por lo inmovilizado, con la última venta');
select pruebas.ok(not (current_setting('prueba.sm')::jsonb -> 'productos' @> format('[{"id": %s}]', current_setting('prueba.m_nuevo'))::jsonb)
  and not (current_setting('prueba.sm')::jsonb -> 'productos' @> format('[{"id": %s}]', current_setting('prueba.m_velas'))::jsonb),
  'no entran los creados hace poco ni los que no tienen stock');
select pruebas.ok((public.reporte_mercaderia(current_setting('prueba.hoy_m')::date, current_setting('prueba.hoy_m')::date, 60) -> 'sin_movimiento' ->> 'cantidad')::int = 1,
  'con 60 días, las pilas ya no (se vendieron hace 40)');
select pruebas.falla($$select public.reporte_mercaderia(current_date, current_date, 0)$$, 'de 1 a 400', 'días sin ventas fuera de rango');
select pruebas.falla($$select public.reporte_mercaderia('2026-01-10', '2026-01-01')$$, 'Rango de fechas inválido', 'rango al revés');

\echo == Solo el dueño
select pruebas.como('e0000000-0000-4000-8000-0000000000e1');
select set_config('prueba.t_mili', public.iniciar_usuario(current_setting('prueba.mu')::bigint, '6666') ->> 'token', false);
select pruebas.como('e0000000-0000-4000-8000-0000000000e1', current_setting('prueba.t_mili'));
select pruebas.falla($$select public.reporte_mercaderia(current_date, current_date)$$, 'dueño', 'el empleado no ve el reporte');

\echo == Cada negocio ve lo suyo
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.t_ana'));
select pruebas.ok(not (public.reporte_mercaderia(current_setting('prueba.hoy_m')::date, current_setting('prueba.hoy_m')::date) -> 'mas_vendidos'
    @> format('[{"id": %s}]', current_setting('prueba.m_yerba'))::jsonb)
  and not (public.reporte_mercaderia(current_setting('prueba.hoy_m')::date, current_setting('prueba.hoy_m')::date) -> 'sin_movimiento' -> 'productos'
    @> format('[{"id": %s}]', current_setting('prueba.m_pilas'))::jsonb), 'A no ve los productos de M');
reset role;

\echo == Todas las pruebas del reporte de mercadería dieron bien
