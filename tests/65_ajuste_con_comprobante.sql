-- =====================================================================
-- Pruebas: Ajustar stock de un producto deja un comprobante AJ de un renglón (misma numeración que los recuentos).
-- Negocio R (de tests/64): Rita es la dueña; ya tiene AJ-0001 (anulado) y AJ-0002. Yerba R: stock 8, costo 9999.
-- =====================================================================
set local role authenticated;
select pruebas.como('64000000-0000-4000-8000-000000000641', current_setting('prueba.t_rita'));

\echo == El ajuste deja su AJ
select set_config('prueba.aj3', public.ajustar_stock(current_setting('prueba.rc_yerba')::bigint, 6, 'Conteo: faltaban dos')::text, false);
select pruebas.ok((current_setting('prueba.aj3')::jsonb ->> 'stock')::numeric = 6 and pruebas.stock(current_setting('prueba.rc_yerba')) = 6, 'el stock queda en 6');
select pruebas.ok(current_setting('prueba.aj3')::jsonb -> 'comprobante' @> '{"etiqueta": "AJ-0003", "numero": 3}', 'sigue la numeración de los recuentos');
select set_config('prueba.aj3r', public.recuento((current_setting('prueba.aj3')::jsonb -> 'comprobante' ->> 'id')::bigint)::text, false);
select pruebas.ok(current_setting('prueba.aj3r')::jsonb @> '{"origen": "ajuste", "estado": "confirmado", "motivo": "Conteo: faltaban dos", "contados": 1, "con_diferencia": 1, "confirmado_por": "Rita"}',
  'un ajuste confirmado, con el motivo y quién lo hizo');
select pruebas.ok(current_setting('prueba.aj3r')::jsonb -> 'items' -> 0 @> '{"nombre": "Yerba R", "stock_al_contar": 8, "contado": 6, "diferencia": -2, "stock_antes": 8, "stock_despues": 6, "costo": 9999, "valor": -19998}',
  'su renglón: antes, contado, diferencia y valor al costo');
select pruebas.ok((current_setting('prueba.aj3r')::jsonb ->> 'faltante')::numeric = 19998, 'el faltante al costo');
select pruebas.ok(public.recuentos() -> 0 @> '{"etiqueta": "AJ-0003", "origen": "ajuste", "producto": "Yerba R"}', 'en la lista, con el producto');

\echo == En la ficha de stock: sigue siendo un Ajuste, con su número
select pruebas.ok(public.ficha_stock(current_setting('prueba.rc_yerba')::bigint, current_setting('prueba.hoy_rc')::date, current_setting('prueba.hoy_rc')::date)
  -> 'movimientos' -> -1 @> '{"tipo": "ajuste", "numero": "AJ-0003", "detalle": "Conteo: faltaban dos", "cantidad": -2, "stock": 6}', 'tipo ajuste, AJ-0003 y el motivo');

\echo == Sin cambio, "Stock inicial" y negativos: sin comprobante
select pruebas.ok(not (public.ajustar_stock(current_setting('prueba.rc_yerba')::bigint, 6) ? 'comprobante'), 'el mismo stock no deja comprobante');
select set_config('prueba.aj_nuevo', public.guardar_producto('{"nombre": "Galletitas R", "costo": 300, "precio": 500, "stock": 0}') ->> 'id', false);
select pruebas.ok(not (public.ajustar_stock(current_setting('prueba.aj_nuevo')::bigint, 12, 'Stock inicial') ? 'comprobante')
  and pruebas.stock(current_setting('prueba.aj_nuevo')) = 12, '"Stock inicial" carga el stock sin comprobante');
select pruebas.ok(jsonb_array_length(public.recuentos()) = 3, 'siguen siendo tres comprobantes');
select pruebas.falla(format($$select public.ajustar_stock(%s, -1, 'Conteo')$$, current_setting('prueba.rc_yerba')), 'negativo', 'el contado no puede ser negativo');

\echo == No toca el recuento abierto
select public.contar_recuento(current_setting('prueba.rc_azucar')::bigint, 4);
select pruebas.ok(public.ajustar_stock(current_setting('prueba.rc_fideos')::bigint, 9, 'Error de carga') -> 'comprobante' ->> 'etiqueta' = 'AJ-0004', 'el ajuste es AJ-0004');
select pruebas.ok(public.recuento_abierto() @> '{"estado": "abierto", "contados": 1}', 'el recuento abierto sigue igual, con lo suyo');
select pruebas.ok(public.confirmar_recuento(jsonb_build_object('id', public.recuento_abierto() -> 'id')) ->> 'etiqueta' = 'AJ-0005', 'y al confirmarlo es AJ-0005');

\echo == Anular el ajuste
select pruebas.ok(public.anular_recuento((current_setting('prueba.aj3')::jsonb -> 'comprobante' ->> 'id')::bigint) ->> 'estado' = 'anulado', 'el ajuste se anula');
select pruebas.ok(pruebas.stock(current_setting('prueba.rc_yerba')) = 8, 'y el stock vuelve a 8');
select pruebas.ok(public.ficha_stock(current_setting('prueba.rc_yerba')::bigint, current_setting('prueba.hoy_rc')::date, current_setting('prueba.hoy_rc')::date)
  -> 'movimientos' -> -1 @> '{"tipo": "recuento_anulado", "numero": "AJ-0003", "cantidad": 2}', 'con su movimiento al revés');

\echo == El empleado no ajusta, y otro negocio no ve el ajuste
select pruebas.como('64000000-0000-4000-8000-000000000641', current_setting('prueba.t_raul'));
select pruebas.falla(format($$select public.ajustar_stock(%s, 1, 'Conteo')$$, current_setting('prueba.rc_yerba')), 'dueño', 'el empleado no ajusta');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.t_ana'));
select pruebas.falla(format($$select public.recuento(%s)$$, current_setting('prueba.aj3')::jsonb -> 'comprobante' ->> 'id'), 'No se encontró', 'A no ve el AJ de R');
reset role;

\echo == Todas las pruebas del ajuste con comprobante dieron bien
