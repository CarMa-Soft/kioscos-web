-- =====================================================================
-- Pruebas: alícuotas de IVA y tope desde el panel de CarMa-Soft. Negocio A (Ana) como responsable inscripto.
-- =====================================================================
\echo == Sin ser de CarMa-Soft, nada
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.falla($$select public.plataforma_fe()$$, 'no es de CarMa-Soft', 'ver');
select pruebas.falla($$select public.plataforma_fe_alicuota('{"pct": 12, "arca_id": 77}')$$, 'no es de CarMa-Soft', 'agregar');
select pruebas.falla($$select public.plataforma_fe_ofrecer('21', false)$$, 'no es de CarMa-Soft', 'dejar de ofrecer');
select pruebas.falla($$select public.plataforma_fe_cambio('21', '27', current_date + 5)$$, 'no es de CarMa-Soft', 'programar');
select pruebas.falla($$select public.plataforma_fe_quitar_cambio(1)$$, 'no es de CarMa-Soft', 'sacar');
select pruebas.falla($$select public.plataforma_fe_tope(1)$$, 'no es de CarMa-Soft', 'el tope');
select pruebas.falla($$select * from public.fe_alicuotas_cambios$$, 'permission denied', 'la tabla no se lee directo');
select pruebas.falla($$select public.fe_alicuota_vigente('21', current_date)$$, 'permission denied', 'ni la interna');
reset role;
set local role anon;
select pruebas.como(null);
select pruebas.falla($$select public.plataforma_fe()$$, 'permission denied', 'sin sesión');
reset role;

\echo == Agregar y dejar de ofrecer
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000a1');
select pruebas.ok(public.plataforma_fe_alicuota('{"pct": "12.50", "arca_id": "77"}') -> 'alicuotas' @> '[{"codigo": "12.5", "nombre": "12,5%", "pct": 12.5, "arca_id": 77, "ofrecer": true}]', 'una nueva');
select pruebas.falla($$select public.plataforma_fe_alicuota('{"pct": 12.5, "arca_id": 78}')$$, 'ya está', 'repetida');
select pruebas.falla($$select public.plataforma_fe_alicuota('{"pct": 13, "arca_id": 77}')$$, 'código de ARCA', 'código de otra');
select pruebas.falla($$select public.plataforma_fe_alicuota('{"pct": 13}')$$, 'código que le dio', 'sin código');
select pruebas.falla($$select public.plataforma_fe_alicuota('{"pct": 120, "arca_id": 78}')$$, 'entre 0 y 100', 'porcentaje imposible');
select pruebas.falla($$select public.plataforma_fe_alicuota('{"pct": 1.234, "arca_id": 78}')$$, 'decimales', 'demasiados decimales');
select pruebas.ok(public.plataforma_fe_ofrecer('12.5', false) -> 'alicuotas' @> '[{"codigo": "12.5", "ofrecer": false}]', 'dejar de ofrecerla');
select pruebas.ok(public.plataforma_fe_ofrecer('12.5', true) -> 'alicuotas' @> '[{"codigo": "12.5", "ofrecer": true}]', 'y volver');
select pruebas.falla($$select public.plataforma_fe_ofrecer('nada', true)$$, 'no existe', 'una que no existe');

\echo == Antes del reemplazo: una factura con 21%
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true, "condicion_iva": "responsable_inscripto", "internos_modo": "informar"}');
select public.fe_guardar_iva_defecto('21');
select set_config('prueba.pk1', gen_random_uuid()::text, false), set_config('prueba.pk2', gen_random_uuid()::text, false), set_config('prueba.pk3', gen_random_uuid()::text, false);
select set_config('prueba.pv1', pruebas.venta_libre(current_setting('prueba.pk1')::uuid, 1210)::text, false), set_config('prueba.pv2', pruebas.venta_libre(current_setting('prueba.pk2')::uuid, 1250)::text, false);
select pruebas.ok(public.fe_pedir(current_setting('prueba.pk1')::uuid, '{}') -> 'detalle' @> '{"neto": 1000, "iva_total": 210}', 'sale con 21%');
reset role;
update public.ventas set fecha = fecha - interval '3 days' where id = current_setting('prueba.pv1')::bigint;

\echo == Programar
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000a1');
select pruebas.falla($$select public.plataforma_fe_cambio('21', '21', current_date + 5)$$, 'otra', 'por ella misma');
select pruebas.falla($$select public.plataforma_fe_cambio('21', 'nada', current_date + 5)$$, 'no existe', 'por una que no existe');
select pruebas.falla($$select public.plataforma_fe_cambio('21', '12.5', current_date - 2)$$, 'de hoy en adelante', 'para atrás');
select pruebas.falla($$select public.plataforma_fe_cambio('21', '12.5', null)$$, 'de hoy en adelante', 'sin fecha');
select pruebas.ok(public.plataforma_fe_cambio('21', '12.5', current_date + 30) -> 'cambios' @> '[{"de": "21", "a": "12.5"}]', 'a futuro');
select pruebas.falla($$select public.plataforma_fe_cambio('21', '27', current_date + 30)$$, 'ya tiene un reemplazo', 'dos el mismo día');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(public.fe_impuestos() ->> 'iva_defecto' = '21' and public.fe_impuestos() -> 'cambios' @> '[{"de": "21", "a": "12.5"}]', 'todavía no cambió; el dueño ve lo que viene');
select pruebas.como('d0000000-0000-4000-8000-0000000000a1');
select pruebas.ok(public.plataforma_fe_quitar_cambio((public.plataforma_fe() -> 'cambios' -> 0 ->> 'id')::bigint) -> 'cambios' = '[]', 'se puede sacar antes de que empiece');

\echo == Ya reemplazada
select public.plataforma_fe_cambio('21', '12.5', (public.plataforma_fe() ->> 'hoy')::date);
select pruebas.falla(format('select public.plataforma_fe_quitar_cambio(%s)', public.plataforma_fe() -> 'cambios' -> 0 ->> 'id'), 'ya empezó', 'no se saca');
select pruebas.ok(public.plataforma_fe() -> 'alicuotas' @> '[{"codigo": "21", "vigente": "12.5"}]', 'se ve en el panel');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(public.fe_impuestos() ->> 'iva_defecto' = '12.5' and public.fe_impuestos() -> 'alicuotas' @> '[{"codigo": "21", "ofrecer": false}, {"codigo": "12.5", "ofrecer": true}]', 'el dueño ve la nueva y no puede elegir la anterior');
select pruebas.falla($$select public.fe_guardar_iva_defecto('21')$$, 'no es válida', 'la reemplazada no se elige');
select pruebas.ok(public.fe_pedir(current_setting('prueba.pk2')::uuid, '{}') -> 'detalle' @> '{"neto": 1111.11, "iva_total": 138.89, "iva": [{"pct": 12.5, "arca_id": 77}]}', 'una venta de hoy sale con la nueva, sin tocar nada');
select pruebas.ok(public.fe_de_venta(current_setting('prueba.pv1')::bigint) -> 'detalle' @> '{"neto": 1000, "iva_total": 210}', 'la factura de antes no cambió');
reset role;
select pruebas.ok(public.fe_calcular(current_setting('prueba.neg_a')::uuid, public.fe_detalle(current_setting('prueba.pv1')::bigint), null) @> '{"iva_total": 210}', 'una venta de antes facturada hoy lleva la de su día');
select pruebas.ok(public.fe_calcular(current_setting('prueba.neg_a')::uuid, public.fe_detalle(current_setting('prueba.pv1')::bigint), (select detalle from public.fe_comprobantes where venta_id = current_setting('prueba.pv1')::bigint)) @> '{"iva_total": 210}', 'y sus notas, la de la factura');

\echo == La vuelta atrás
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000a1');
select public.plataforma_fe_cambio('12.5', '21', (public.plataforma_fe() ->> 'hoy')::date);
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(public.fe_impuestos() ->> 'iva_defecto' = '21' and public.fe_impuestos() -> 'alicuotas' @> '[{"codigo": "21", "ofrecer": true}, {"codigo": "12.5", "ofrecer": false}]', 'queda como estaba');
reset role;

\echo == El tope
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000a1');
select pruebas.falla($$select public.plataforma_fe_tope(0)$$, 'no es válido', 'cero');
select pruebas.falla($$select public.plataforma_fe_tope('NaN')$$, 'no es válido', 'NaN');
select pruebas.falla($$select public.plataforma_fe_tope(null)$$, 'no es válido', 'vacío');
select pruebas.ok((public.plataforma_fe_tope(500) ->> 'tope')::numeric = 500, 'cambia');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select set_config('prueba.pv3', pruebas.venta_libre(current_setting('prueba.pk3')::uuid, 600)::text, false);
select pruebas.ok((public.fe_estado() ->> 'tope')::numeric = 500, 'la app lo ve');
select pruebas.falla(format('select public.fe_pedir(%L, %L)', current_setting('prueba.pk3'), '{}'), '.', 'y la base lo exige');
select pruebas.como('d0000000-0000-4000-8000-0000000000a1');
select public.plataforma_fe_tope(10000000);
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(public.fe_pedir(current_setting('prueba.pk3')::uuid, '{}') ->> 'estado' = 'pendiente', 'al subirlo, sale sin identificar');
reset role;

\echo == Todas las pruebas del panel de factura electrónica dieron bien
