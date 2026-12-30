-- =====================================================================
-- Pruebas: control de facturas al vender junto con la factura electrónica. Negocio A (Ana, dueña; Eva, empleada).
-- =====================================================================
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select public.activar_control_facturas(true);
create function pg_temp.marcar(p text, p_estado text) returns jsonb language sql as $$ select public.facturacion_ventas(jsonb_build_object('ventas', pg_temp.lista(p), 'estado', p_estado, 'numero', 'B 9')) $$;
create function pg_temp.pendiente(p text) returns boolean language sql as $$ select public.fe_tickets('{}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual(p))) $$;
create function pg_temp.como_esta(p text) returns jsonb language sql as $$ select public.control_facturas(jsonb_build_object('venta_id', pg_temp.cual(p))) -> 'ventas' -> 0 $$;
grant execute on function pg_temp.marcar(text, text), pg_temp.pendiente(text), pg_temp.como_esta(text) to authenticated;
select set_config('prueba.z1', pg_temp.vender('zk1', 0, 'ab1')::text, false), set_config('prueba.z2', pg_temp.vender('zk2', 0, 'ab1')::text, false);
select set_config('prueba.g_no', pg_temp.grupo('no_facturable')::text, false), set_config('prueba.g_ap', pg_temp.grupo('aparte')::text, false);

\echo == No se factura, pendiente y emitida aparte
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select pruebas.ok(not pg_temp.pendiente('z1'), 'no se factura: no está en los pendientes de facturar');
select pruebas.falla($$select public.fe_pedir(current_setting('prueba.zk1')::uuid, '{}')$$, 'no facturable', 'ni se pide a ARCA');
select pg_temp.marcar('z1', 'pendiente');
select pruebas.ok(pg_temp.pendiente('z1') and pg_temp.como_esta('z1') @> '{"estado": "pendiente", "arca": null}', 'pendiente: aparece para facturar');
select pg_temp.marcar('z2', 'emitida');
select pruebas.ok(not pg_temp.pendiente('z2'), 'emitida por fuera: tampoco está pendiente');
select pruebas.falla($$select public.fe_pedir(current_setting('prueba.zk2')::uuid, '{}')$$, 'no facturable', 'ni se emite otra vez');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(not public.fe_tickets('{"ver": "descartados"}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('z2'))), 'la emitida aparte no figura como no facturable');
select pruebas.ok(public.fe_recuperar(pg_temp.lista('z2')) = 0, 'ni se vuelve a pendiente desde ahí');
select pruebas.ok(pg_temp.grupo('aparte') = current_setting('prueba.g_ap')::numeric + 1210 and pg_temp.grupo('no_facturable') = current_setting('prueba.g_no')::numeric - 2420 and pg_temp.suma(), 'el reporte las separa y sigue cerrando');

\echo == La factura de ARCA manda
select set_config('prueba.zf', public.fe_pedir(current_setting('prueba.zk1')::uuid, '{"doc_tipo": 99}') ->> 'id', false);
select pruebas.ok(pg_temp.como_esta('z1') @> '{"estado": "pendiente", "arca": "pendiente"}', 'pedida y sin salir sigue pendiente');
select pruebas.falla($$select pg_temp.marcar('z1', 'no')$$, 'factura de ARCA', 'con factura pedida no se cambia');
reset role;
select pruebas.emitir(pg_temp.cual('zf'));
set local role authenticated;
select pruebas.ok(pg_temp.como_esta('z1') @> '{"estado": "emitida", "arca": "autorizado"}' and pg_temp.como_esta('z1') ->> 'factura' ~ '^\d{5}-\d{8}$', 'al salir queda emitida, con su número');
select public.activar_control_facturas(false);
reset role;

\echo == Todas las pruebas del control de facturas con ARCA dieron bien
