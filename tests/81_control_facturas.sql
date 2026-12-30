-- =====================================================================
-- Pruebas: control de facturas al vender, sin factura electrónica. Negocio C: Carla (dueña) y Cami (empleada).
-- =====================================================================
create function pruebas.vender_cf(p_clave uuid) returns bigint language sql as $$
  select (public.registrar_venta(p_clave, format('[{"producto_id": %s, "cantidad": 1}]', current_setting('prueba.cf_prod'))::jsonb, '[{"forma": "Efectivo", "base": 500}]') ->> 'id')::bigint $$;
create function pruebas.cf(p text) returns jsonb language sql as $$ select public.control_facturas(jsonb_build_object('venta_id', current_setting('prueba.' || p))) -> 'ventas' -> 0 $$;
create function pruebas.cf_n(p text) returns int language sql as $$ select coalesce((public.control_facturas('{}') -> 'grupos' -> p ->> 'cantidad')::int, 0) $$;
select set_config('prueba.cf_k' || n, gen_random_uuid()::text, false) from generate_series(1, 4) n;
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.cf_prod', public.guardar_producto('{"nombre": "Producto a facturar", "precio": 500, "costo": 100, "stock": 50}') ->> 'id', false);

\echo == Apagado: nada cambia
select set_config('prueba.cf_v1', pruebas.vender_cf(current_setting('prueba.cf_k1')::uuid)::text, false);
select pruebas.falla($$select public.control_facturas('{}')$$, 'no está activado', 'sin activarlo no hay lista');
select pruebas.falla($$select public.facturacion_ventas(jsonb_build_object('ventas', jsonb_build_array(current_setting('prueba.cf_v1')::bigint), 'estado', 'pendiente'))$$, 'no está activado', 'ni se marca');
reset role;
select pruebas.ok(not exists (select 1 from public.fe_descartes where venta_id = current_setting('prueba.cf_v1')::bigint), 'apagado, la venta no guarda nada');
set local role authenticated;

\echo == Activarlo
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla('select public.activar_control_facturas(true)', 'dueño|permiso', 'el empleado no lo activa');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.ok(public.activar_control_facturas(true) @> '{"activo": true}', 'se activa');
select pruebas.ok(public.datos_inicio() -> 'config' -> 'control_facturas' @> '{"activo": true}', 'activado');
reset role;
-- todo corre en una sola transacción (now() no avanza): la venta de antes se corre a ayer
update public.ventas set fecha = fecha - interval '1 day' where id = current_setting('prueba.cf_v1')::bigint;
set local role authenticated;
select pruebas.ok(pruebas.cf('cf_v1') is null, 'las ventas de antes no aparecen');

\echo == Lo que elige quien vende
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.ok(public.facturacion_ventas(jsonb_build_object('clave', current_setting('prueba.cf_k2'), 'estado', 'pendiente')) ->> 'estado' = 'sin_venta', 'antes de subir la venta, espera');
select set_config('prueba.cf_antes', pruebas.cf_n('pendiente')::text, false);
select set_config('prueba.cf_v2', pruebas.vender_cf(current_setting('prueba.cf_k2')::uuid)::text, false);
select set_config('prueba.cf_v3', pruebas.vender_cf(current_setting('prueba.cf_k3')::uuid)::text, false);
select set_config('prueba.cf_v4', pruebas.vender_cf(current_setting('prueba.cf_k4')::uuid)::text, false);
select pruebas.ok(pruebas.cf('cf_v2') @> '{"estado": "no", "importe": 500, "usuario": "Cami"}', 'nace como no se factura');
select public.facturacion_ventas(jsonb_build_object('clave', current_setting('prueba.cf_k2'), 'estado', 'pendiente'));
select public.facturacion_ventas(jsonb_build_object('clave', current_setting('prueba.cf_k3'), 'estado', 'emitida', 'numero', ' B 0002-00000015 '));
select pruebas.ok(pruebas.cf('cf_v2') ->> 'estado' = 'pendiente' and pruebas.cf('cf_v3') @> '{"estado": "emitida", "factura": "B 0002-00000015"}', 'la empleada marca pendiente y emitida');
select pruebas.ok(pruebas.cf_n('pendiente') = current_setting('prueba.cf_antes')::int + 1, 'una pendiente más');
select pruebas.ok(not public.control_facturas('{}') -> 'grupos' -> 'pendiente' ? 'importe', 'la empleada no ve los totales');
select pruebas.ok(jsonb_array_length(public.control_facturas('{"texto": "00000015"}') -> 'ventas') = 1 and jsonb_array_length(public.control_facturas('{"estado": "emitida"}') -> 'ventas') = 1, 'se busca por número y por estado');
select pruebas.ok(public.control_facturas('{"desde": "2020-01-01", "hasta": "2020-01-02"}') -> 'ventas' @> jsonb_build_array(jsonb_build_object('id', current_setting('prueba.cf_v2')::bigint))
  and not public.control_facturas('{"desde": "2020-01-01", "hasta": "2020-01-02"}') -> 'ventas' @> jsonb_build_array(jsonb_build_object('id', current_setting('prueba.cf_v3')::bigint)), 'las pendientes salen siempre; las demás, según las fechas');

\echo == Cambiarlo después
select public.facturacion_ventas(jsonb_build_object('ventas', jsonb_build_array(current_setting('prueba.cf_v2')::bigint, current_setting('prueba.cf_v4')::bigint), 'estado', 'emitida', 'numero', 'C 1'));
select pruebas.ok(pruebas.cf('cf_v2') @> '{"estado": "emitida", "factura": "C 1"}' and pruebas.cf('cf_v4') @> '{"estado": "emitida", "factura": "C 1"}', 'varias con la misma factura');
select public.facturacion_ventas(jsonb_build_object('ventas', jsonb_build_array(current_setting('prueba.cf_v2')::bigint), 'estado', 'no', 'numero', 'C 1'));
select pruebas.ok(pruebas.cf('cf_v2') @> '{"estado": "no", "factura": null}', 'vuelve a no se factura, sin número');
select pruebas.falla($$select public.facturacion_ventas(jsonb_build_object('ventas', jsonb_build_array(current_setting('prueba.cf_v2')::bigint), 'estado', 'arca'))$$, 'Elegí cómo', 'un estado que no existe');
select pruebas.falla($$select public.facturacion_ventas('{"ventas": [], "estado": "no"}')$$, 'Elegí las ventas', 'sin ventas');
select pruebas.falla($$select public.facturacion_ventas(jsonb_build_object('ventas', jsonb_build_array(current_setting('prueba.cf_v2')::bigint), 'estado', 'emitida', 'numero', repeat('9', 41)))$$, 'demasiado largo', 'número larguísimo');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.ok((public.control_facturas('{}') -> 'grupos' -> 'emitida' ->> 'importe')::numeric = 1000, 'la dueña ve los totales');
select public.anular_venta(current_setting('prueba.cf_v4')::bigint, null);
select pruebas.ok(pruebas.cf_n('emitida') = 1 and pruebas.cf('cf_v4') ->> 'estado' = 'emitida', 'la anulada sale de la lista, pero en su detalle se sabe');
select pruebas.falla($$select public.facturacion_ventas(jsonb_build_object('ventas', jsonb_build_array(current_setting('prueba.cf_v4')::bigint), 'estado', 'no'))$$, 'está anulada', 'una anulada no se cambia');

\echo == Permisos y apagarlo
select pruebas.falla($$select public.control_facturas_desde(public.mi_negocio())$$, 'permission denied', 'la interna no se llama');
select pruebas.ok(public.activar_control_facturas(false) @> '{"activo": false}' and public.activar_control_facturas(true) ->> 'desde' is not null, 'al volver a activarlo conserva la fecha');
select pruebas.ok(pruebas.cf('cf_v3') ->> 'estado' = 'emitida', 'y lo marcado');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.tok_a'));
select public.activar_control_facturas(true);
select pruebas.falla($$select public.facturacion_ventas(jsonb_build_object('ventas', jsonb_build_array(current_setting('prueba.cf_v2')::bigint), 'estado', 'no'))$$, 'no existe', 'otro negocio no toca las de C');
select pruebas.ok(pruebas.cf('cf_v2') is null, 'ni las ve');
select public.activar_control_facturas(false);
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.activar_control_facturas(false);
reset role;
-- que las pruebas que siguen empiecen como un negocio que nunca lo activó
delete from public.config where clave = 'control_facturas';

\echo == Todas las pruebas del control de facturas dieron bien
