-- =====================================================================
-- Pruebas: notas de crédito de las facturas de tickets y el reporte. Negocio A (Ana, dueña; Eva, empleada), negocio B (Beto).
-- =====================================================================
update public.fe_comprobantes set estado = 'cancelado', numero = null where negocio_id = current_setting('prueba.neg_a')::uuid and estado in ('pendiente', 'enviando', 'rechazado');
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select set_config('prueba.hoy', (now() at time zone 'America/Argentina/Buenos_Aires')::date::text, false);
create function pg_temp.grupo(p text) returns numeric language sql as $$ select coalesce((public.fe_reporte(current_setting('prueba.hoy')::date, current_setting('prueba.hoy')::date) -> 'grupos' -> p ->> 'importe')::numeric, 0) $$;
create function pg_temp.suma() returns boolean language sql as $$ select (r ->> 'vendido')::numeric = (select sum((x.value ->> 'importe')::numeric) from jsonb_each(r -> 'grupos') x)
  from (select public.fe_reporte(current_setting('prueba.hoy')::date, current_setting('prueba.hoy')::date) as r) y $$;
select set_config('prueba.g_pend', pg_temp.grupo('pendiente')::text, false), set_config('prueba.g_fact', pg_temp.grupo('facturado')::text, false);
select set_config('prueba.n1', pg_temp.vender('nk1', 0, 'ab1', 'ab2')::text, false), set_config('prueba.n2', pg_temp.vender('nk2', 0, 'ab1', 'ab2')::text, false);
select pruebas.ok(pg_temp.grupo('pendiente') = current_setting('prueba.g_pend')::numeric + 4630 and pg_temp.suma(), 'reporte: lo nuevo está pendiente');
select set_config('prueba.nf', public.fe_armar(jsonb_build_object('ventas', pg_temp.lista('n1', 'n2'), 'importe', 4630)) ->> 'id', false);
select pruebas.ok(pg_temp.grupo('sin_salir') >= 4630 and pg_temp.suma(), 'reporte: pedida y sin salir');
reset role;
select pruebas.emitir(pg_temp.cual('nf'));
set local role authenticated;
select pruebas.ok(pg_temp.grupo('facturado') = current_setting('prueba.g_fact')::numeric + 4630 and pg_temp.suma(), 'reporte: facturado');
select set_config('prueba.por', public.fe_resumen() ->> 'por_acreditar', false);

\echo == Cambia un ticket ya facturado
select pruebas.devolver(pg_temp.cual('n1'), 0, 1);
select pruebas.ok((public.fe_resumen() ->> 'por_acreditar')::int = current_setting('prueba.por')::int + 1 and public.fe_de_venta(pg_temp.cual('n1')) @> '{"cambiado": true}' and public.fe_de_venta(pg_temp.cual('n2')) @> '{"cambiado": false}', 'se avisa');
select pruebas.ok(public.fe_listar('{"cambiadas": true}') -> 'comprobantes' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('nf'))) and (public.fe_listar('{"cambiadas": true}') ->> 'cantidad')::int = (public.fe_resumen() ->> 'por_acreditar')::int, 'y se encuentra');
select set_config('prueba.np', public.fe_para_acreditar(pg_temp.cual('nf'))::text, false);
select pruebas.ok((current_setting('prueba.np')::jsonb ->> 'queda')::numeric = 4630 and jsonb_array_length(current_setting('prueba.np')::jsonb -> 'cambiados') = 1 and current_setting('prueba.np')::jsonb -> 'renglones' @> jsonb_build_array(
  jsonb_build_object('id', pg_temp.renglon('n1', 0)::bigint, 'queda', 1210, 'propuesto', 1), jsonb_build_object('id', pg_temp.renglon('n1', 1)::bigint, 'propuesto', 0)), 'propone lo devuelto');

\echo == Armar la nota
create function pg_temp.nota(p_queda numeric, p_renglones jsonb) returns jsonb language sql as $$ select public.fe_acreditar_armada(jsonb_build_object('factura', pg_temp.cual('nf'), 'queda', p_queda, 'renglones', p_renglones)) $$;
select pruebas.falla(format('select pg_temp.nota(1, %L)', jsonb_build_object(pg_temp.renglon('n1', 0), '{"cantidad": 1, "importe": 1}'::jsonb)), 'cambió', 'si lo que quedaba era otro');
select pruebas.falla($$select pg_temp.nota(4630, '{}')$$, 'Elegí', 'sin renglones');
select pruebas.falla(format('select pg_temp.nota(4630, %L)', jsonb_build_object(pg_temp.renglon('n1', 0), '{"cantidad": 1, "importe": 1210.01}'::jsonb)), 'hasta', 'más de lo facturado');
select pruebas.falla(format('select pg_temp.nota(4630, %L)', jsonb_build_object(pg_temp.renglon('n1', 0), '{"cantidad": 1, "importe": "NaN"}'::jsonb)), 'hasta', 'NaN');
select pruebas.falla(format('select pg_temp.nota(4630, %L)', jsonb_build_object(pg_temp.renglon('n1', 0), '{"cantidad": 0, "importe": 10}'::jsonb)), 'cantidad', 'cantidad cero');
select pruebas.falla(format('select pg_temp.nota(4630, %L)', jsonb_build_object(pg_temp.renglon('e1', 0), '{"cantidad": 1, "importe": 10}'::jsonb)), 'no es de esa', 'un renglón de otra');
select set_config('prueba.nn', pg_temp.nota(4630, jsonb_build_object(pg_temp.renglon('n1', 0), '{"cantidad": 1, "importe": 1210}'::jsonb))::text, false);
select pruebas.ok(current_setting('prueba.nn')::jsonb @> jsonb_build_object('tipo', 8, 'letra', 'B', 'estado', 'pendiente', 'importe', 1210, 'armada', true) and jsonb_array_length(current_setting('prueba.nn')::jsonb -> 'tickets') = 2
  and current_setting('prueba.nn')::jsonb -> 'detalle' @> '{"neto": 1000, "iva_total": 210}', 'con el IVA de la factura y asociada');
reset role;
select pruebas.ok((select pruebas.cierra(detalle) from public.fe_comprobantes where id = (current_setting('prueba.nn')::jsonb ->> 'id')::bigint), 'los impuestos cierran');
set local role authenticated;
select pruebas.ok((public.fe_resumen() ->> 'por_acreditar')::int = current_setting('prueba.por')::int, 'deja de avisar');
select pruebas.ok(public.fe_para_acreditar(pg_temp.cual('nf')) @> '{"queda": 3420}' and public.fe_para_acreditar(pg_temp.cual('nf')) -> 'renglones' @> jsonb_build_array(jsonb_build_object('id', pg_temp.renglon('n1', 0)::bigint, 'queda', 0, 'propuesto', 0)), 'ya no queda nada de ese renglón');
select pruebas.ok(public.fe_cancelar_nota((current_setting('prueba.nn')::jsonb ->> 'id')::bigint) ->> 'estado' = 'cancelado', 'una que no salió se cancela');
select pruebas.ok((public.fe_resumen() ->> 'por_acreditar')::int = current_setting('prueba.por')::int + 1 and public.fe_para_acreditar(pg_temp.cual('nf')) @> '{"queda": 4630}', 'y vuelve a faltar');
select set_config('prueba.nn', pg_temp.nota(4630, jsonb_build_object(pg_temp.renglon('n1', 0), '{"cantidad": 1, "importe": 1210}'::jsonb)) ->> 'id', false);
reset role;
select pruebas.ok(pruebas.emitir(pg_temp.cual('nn')) = 1210, 'se emite');
set local role authenticated;
select pruebas.falla($$select public.fe_cancelar_nota(pg_temp.cual('nn'))$$, 'ya salió', 'la que salió no se cancela');
select pruebas.ok(public.fe_revisar_notas() is not null and jsonb_array_length(public.fe_comprobante(pg_temp.cual('nf')) -> 'relacionados') = 1, 'no sale otra sola (la cancelada no se ve)');

\echo == Anular otro ticket: no hace falta nota
select public.anular_venta(pg_temp.cual('n2'), null) ->> 'id';
select pruebas.ok((public.fe_resumen() ->> 'por_acreditar')::int = current_setting('prueba.por')::int + 1 and public.fe_para_acreditar(pg_temp.cual('nf')) -> 'renglones' @> jsonb_build_array(jsonb_build_object('id', pg_temp.renglon('n2', 1)::bigint, 'propuesto', 1)), 'avisa y propone todo el ticket');
select public.fe_sin_nota(pg_temp.cual('nf'));
select pruebas.ok((public.fe_resumen() ->> 'por_acreditar')::int = current_setting('prueba.por')::int and public.fe_comprobante(pg_temp.cual('nf')) ->> 'cambiados' is null, 'si el dueño dice que no hace falta, no avisa más');

\echo == Por el total: los tickets vuelven a pendientes
select pruebas.falla($$select public.fe_liberar(pg_temp.cual('nf'))$$, 'por el total', 'antes no');
select set_config('prueba.nt', pg_temp.nota(3420, jsonb_build_object(pg_temp.renglon('n1', 1), '{"cantidad": 1, "importe": 1105}'::jsonb, pg_temp.renglon('n2', 0), '{"cantidad": 1, "importe": 1210}'::jsonb, pg_temp.renglon('n2', 1), '{"cantidad": 1, "importe": 1105}'::jsonb)) ->> 'id', false);
select pruebas.falla($$select public.fe_liberar(pg_temp.cual('nf'))$$, 'por el total', 'hasta que la nota sale');
reset role;
select pruebas.ok(pruebas.emitir(pg_temp.cual('nt')) = 3420, 'sale por lo que quedaba');
set local role authenticated;
select pruebas.ok((public.fe_comprobante(pg_temp.cual('nf')) ->> 'queda')::numeric = 0, 'no queda nada');
select pruebas.falla(format('select pg_temp.nota(0, %L)', jsonb_build_object(pg_temp.renglon('n1', 1), '{"cantidad": 1, "importe": 1}'::jsonb)), 'hasta', 'ni se acredita de más');
select pruebas.ok(not public.fe_tickets('{}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('n1'))), 'sin pedirlo, no vuelven');
select public.fe_liberar(pg_temp.cual('nf'));
select pruebas.ok(public.fe_tickets('{}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('n1'), 'importe', 1105)) and not public.fe_tickets('{}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('n2'))), 'vuelve el que queda (el anulado no)');
select pruebas.ok(public.fe_pedir(current_setting('prueba.nk1')::uuid, '{}') @> '{"importe": 1105, "estado": "pendiente", "armada": false}', 'y se factura de nuevo');
select pruebas.ok(jsonb_array_length(public.fe_de_ventas(array[pg_temp.cual('n1')]) -> current_setting('prueba.n1')) = 4 and public.fe_de_venta(pg_temp.cual('n1')) @> '{"armada": false}', 'la lista muestra toda la historia; la venta, su factura de ahora');
select pruebas.ok(pg_temp.suma() and (public.fe_reporte(current_setting('prueba.hoy')::date, current_setting('prueba.hoy')::date) -> 'emitido' ->> 'acreditado')::numeric >= 4630, 'reporte: las notas, en lo emitido');
select pruebas.ok((public.fe_reporte(current_setting('prueba.hoy')::date, current_setting('prueba.hoy')::date) -> 'emitido' ->> 'editadas')::int >= 1, 'y las editadas');
select pruebas.falla($$select public.fe_reporte('2020-01-01', '2026-01-01')$$, '400', 'período demasiado largo');
select pruebas.falla($$select public.fe_reporte(null, null)$$, 'período', 'sin período');

\echo == Permisos y otro negocio
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select pruebas.falla($$select public.fe_para_acreditar(pg_temp.cual('nf'))$$, '.', 'el empleado no arma notas');
select pruebas.falla(format('select pg_temp.nota(0, %L)', '{"1": {"cantidad": 1, "importe": 1}}'), '.', 'ni las pide');
select pruebas.falla($$select public.fe_sin_nota(pg_temp.cual('nf'))$$, '.', 'ni dice que no hacen falta');
select pruebas.falla($$select public.fe_liberar(pg_temp.cual('nf'))$$, '.', 'ni libera tickets');
select pruebas.falla($$select public.fe_reporte('2026-01-01', '2026-01-02')$$, '.', 'ni ve el reporte');
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select pruebas.falla($$select public.fe_para_acreditar(pg_temp.cual('nf'))$$, 'no existe', 'B no ve las de A');
select pruebas.falla($$select public.fe_sin_nota(pg_temp.cual('nf'))$$, 'no existe', 'ni las toca');
select pruebas.falla($$select public.fe_liberar(pg_temp.cual('nf'))$$, 'no existe', 'ni las libera');
select pruebas.falla($$select public.fe_cancelar_nota(pg_temp.cual('nn'))$$, '.', 'ni cancela notas');
select pruebas.ok(public.fe_reporte('2026-01-01', '2026-01-02') ->> 'vendido' is not null, 'su reporte es el suyo');
select pruebas.falla($$select public.fe_armada_mia(public.mi_negocio(), 1)$$, 'permission denied', 'las internas no se llaman');
reset role;

\echo == Todas las pruebas de las notas de tickets dieron bien
