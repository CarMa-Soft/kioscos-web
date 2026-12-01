-- =====================================================================
-- Pruebas: cambiar o sacar renglones en las facturas de tickets y tickets no facturables. Negocio A (Ana, dueña; Eva, empleada), negocio B (Beto).
-- =====================================================================
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true, "condicion_iva": "responsable_inscripto", "internos_modo": "informar"}');
select set_config('prueba.e1', pg_temp.vender('ek1', 0, 'ab1', 'ab2')::text, false), set_config('prueba.e2', pg_temp.vender('ek2', 0, 'ab1', 'ab3')::text, false), set_config('prueba.e3', pg_temp.vender('ek3', 0, 'ab1')::text, false),
  set_config('prueba.e4', pg_temp.vender('ek4', 0, 'ab1')::text, false);
create function pg_temp.renglon(p_venta text, p_n int) returns text language sql as $$ select public.venta(pg_temp.cual(p_venta)) -> 'items' -> p_n ->> 'id' $$;
create function pg_temp.armar(p_ventas jsonb, p_importe numeric, p_cambios jsonb) returns jsonb language sql as $$ select public.fe_armar(jsonb_build_object('ventas', p_ventas, 'importe', p_importe, 'cambios', p_cambios)) $$;
grant execute on function pg_temp.renglon(text, int), pg_temp.armar(jsonb, numeric, jsonb) to authenticated;

\echo == Lo que no se acepta
select pruebas.falla(format('select pg_temp.armar(pg_temp.lista(%L), 2315, %L)', 'e1', jsonb_build_object(pg_temp.renglon('e1', 0), '{"precio": 0}'::jsonb)), 'precio', 'precio cero');
select pruebas.falla(format('select pg_temp.armar(pg_temp.lista(%L), 2315, %L)', 'e1', jsonb_build_object(pg_temp.renglon('e1', 0), '{"precio": "NaN"}'::jsonb)), 'precio', 'precio NaN');
select pruebas.falla(format('select pg_temp.armar(pg_temp.lista(%L), 2315, %L)', 'e1', jsonb_build_object(pg_temp.renglon('e1', 0), '{"cantidad": -1}'::jsonb)), 'cantidad', 'cantidad negativa');
select pruebas.falla(format('select pg_temp.armar(pg_temp.lista(%L), 2315, %L)', 'e1', jsonb_build_object(pg_temp.renglon('e1', 0), '{"nombre": "  "}'::jsonb)), 'nombre', 'sin nombre');
select pruebas.falla(format('select pg_temp.armar(pg_temp.lista(%L), 2315, %L)', 'e1', jsonb_build_object(pg_temp.renglon('e2', 0), '{"sacar": true}'::jsonb)), 'cambió', 'un renglón de otro ticket');
select pruebas.falla(format('select pg_temp.armar(pg_temp.lista(%L), 1210, %L)', 'e3', jsonb_build_object(pg_temp.renglon('e3', 0), '{"sacar": true}'::jsonb)), 'No queda nada', 'sacar todo');
select pruebas.falla($$select pg_temp.armar(pg_temp.lista('e1'), 2315, '[]')$$, 'no son válidos', 'cambios mal');

\echo == Cambiar
select set_config('prueba.ej', pg_temp.armar(pg_temp.lista('e1', 'e2'), 4025, jsonb_build_object(
  pg_temp.renglon('e1', 0), '{"nombre": "Bebida", "precio": "605"}'::jsonb, pg_temp.renglon('e1', 1), '{"cantidad": 2}'::jsonb, pg_temp.renglon('e2', 0), '{"nombre": "AB gaseosa"}'::jsonb, pg_temp.renglon('e2', 1), '{"sacar": true}'::jsonb))::text, false);
select set_config('prueba.ee', current_setting('prueba.ej')::jsonb ->> 'id', false);
select pruebas.ok(current_setting('prueba.ej')::jsonb @> '{"importe": 4025, "letra": "B"}' and current_setting('prueba.ej')::jsonb -> 'detalle' -> 'items' @> '[{"nombre": "Bebida", "cantidad": 1, "importe": 605}, {"cantidad": 2, "importe": 2210, "iva": "10.5"}, {"nombre": "AB gaseosa", "importe": 1210}]'
  and jsonb_array_length(current_setting('prueba.ej')::jsonb -> 'detalle' -> 'items') = 3, 'nombre, precio y cantidad cambian, el sacado no va y el IVA es el del producto');
reset role;
select pruebas.ok((select pruebas.cierra(detalle) and detalle @> '{"exento": 0}' from public.fe_comprobantes where id = pg_temp.cual('ee')), 'los impuestos cierran');
set local role authenticated;
select set_config('prueba.ec', public.fe_comprobante(pg_temp.cual('ee'))::text, false);
select pruebas.ok(current_setting('prueba.ec')::jsonb -> 'cambios' @> '{"tickets": 4025, "usuario": "Ana"}' and jsonb_array_length(current_setting('prueba.ec')::jsonb -> 'cambios' -> 'renglones') = 3
  and current_setting('prueba.ec')::jsonb -> 'cambios' -> 'renglones' @> '[{"antes": {"nombre": "AB gaseosa", "importe": 1210}, "despues": {"nombre": "Bebida", "importe": 605}}, {"antes": {"nombre": "AB diario"}, "despues": null}]', 'queda qué decía el ticket y qué se facturó (lo que no cambió, no)');
select pruebas.ok((public.venta(pg_temp.cual('e1')) ->> 'total')::numeric = 2315, 'la venta no cambió');
select pruebas.ok(not public.fe_tickets('{}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('e2'))), 'el renglón sacado no queda pendiente');
select pruebas.ok(public.fe_listar('{"texto": "nada"}') is not null and public.fe_de_ventas(array[pg_temp.cual('e1')]) -> current_setting('prueba.e1') @> '[{"editada": true}]', 'marcada como editada');
reset role;
select pruebas.ok(pruebas.emitir(pg_temp.cual('ee')) = 4025, 'se emite por lo facturado');

\echo == El empleado
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select pruebas.falla(format('select pg_temp.armar(pg_temp.lista(%L), 1210, %L)', 'e3', jsonb_build_object(pg_temp.renglon('e3', 0), '{"precio": 5}'::jsonb)), '.', 'no cambia renglones');
select pruebas.falla($$select public.fe_descartar(pg_temp.lista('e3'), '')$$, '.', 'ni descarta');
select pruebas.falla($$select public.fe_recuperar(pg_temp.lista('e3'))$$, '.', 'ni recupera');
select pruebas.falla($$select public.fe_tickets('{"ver": "descartados"}')$$, '.', 'ni ve los descartados');
select pruebas.ok(public.fe_comprobante(pg_temp.cual('ee')) ->> 'cambios' is null and public.fe_de_ventas(array[pg_temp.cual('e1')]) -> current_setting('prueba.e1') -> 0 ->> 'editada' is null, 'ni ve los cambios');

\echo == Rechazada con cambios: se corrige el cliente y los cambios siguen
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select set_config('prueba.e5', pg_temp.armar(pg_temp.lista('e3'), 1210, jsonb_build_object(pg_temp.renglon('e3', 0), '{"precio": 1000}'::jsonb)) ->> 'id', false);
reset role;
update public.fe_comprobantes set estado = 'rechazado' where id = pg_temp.cual('e5');
set local role authenticated;
select pruebas.ok(public.fe_para_armar(null, pg_temp.cual('e5')) @> '{"importe": 1210, "importe_factura": 1000}' and public.fe_para_armar(null, pg_temp.cual('e5')) -> 'cambios' <> 'null', 'el dueño los ve para corregirlos');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select pruebas.ok(public.fe_para_armar(null, pg_temp.cual('e5')) ->> 'cambios' is null, 'el empleado no');
select set_config('prueba.e6', public.fe_armar(jsonb_build_object('reemplaza', pg_temp.cual('e5'), 'importe', 1210, 'receptor', '{"doc_tipo": 96, "doc_nro": "12345678"}'::jsonb)) ->> 'id', false);
select pruebas.ok(public.fe_comprobante(pg_temp.cual('e6')) @> '{"importe": 1000, "doc_nro": "12345678"}', 'corrige el cliente y queda el precio del dueño');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(public.fe_comprobante(pg_temp.cual('e6')) -> 'cambios' ->> 'usuario' = 'Ana', 'y sigue a nombre de quien los hizo');
reset role;
update public.fe_comprobantes set estado = 'rechazado' where id = pg_temp.cual('e6');
set local role authenticated;
select set_config('prueba.e7', public.fe_armar(jsonb_build_object('reemplaza', pg_temp.cual('e6'), 'importe', 1210, 'cambios', '{}'::jsonb)) ->> 'id', false);
select pruebas.ok(public.fe_comprobante(pg_temp.cual('e7')) @> '{"importe": 1210}' and public.fe_comprobante(pg_temp.cual('e7')) ->> 'cambios' is null, 'y el dueño los puede sacar');
select public.fe_soltar(pg_temp.cual('e7')) ->> 'estado';

\echo == Tickets no facturables
select pruebas.ok(public.fe_descartar(pg_temp.lista('e3', 'e4'), ' Consumo propio ') = 2, 'se descartan');
select pruebas.ok(not public.fe_tickets('{}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('e3'))) and public.fe_tickets('{"ver": "descartados"}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('e3'), 'descarte', '{"motivo": "Consumo propio", "usuario": "Ana"}'::jsonb)), 'dejan de estar pendientes y quedan anotados');
select pruebas.ok((public.fe_tickets('{}') ->> 'descartados')::int = 2, 'se sabe cuántos hay');
select pruebas.falla($$select pg_temp.armar(pg_temp.lista('e3'), 1210, '{}')$$, 'no facturable', 'no se facturan');
select pruebas.falla($$select public.fe_pedir(current_setting('prueba.ek3')::uuid, '{}')$$, 'no facturable', 'ni solos');
select pruebas.falla($$select public.fe_descartar(pg_temp.lista('e3'), '')$$, 'no facturable', 'ni se descartan dos veces');
select pruebas.falla($$select public.fe_descartar(pg_temp.lista('e1'), '')$$, 'ya tiene factura', 'ni uno ya facturado');
select pruebas.ok(public.fe_recuperar(pg_temp.lista('e3')) = 1, 'se recuperan');
select pruebas.ok(public.fe_tickets('{}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('e3'))), 'y vuelven a estar pendientes');

\echo == Otro negocio
reset role;
update public.negocios set modulos = array_append(modulos, 'factura_electronica') where id = current_setting('prueba.neg_b')::uuid;
set local role authenticated;
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select pruebas.ok(public.fe_recuperar(pg_temp.lista('e4')) = 0 and public.fe_tickets('{"ver": "descartados"}') @> '{"cantidad": 0}', 'B no ve ni recupera los de A');
select pruebas.falla($$select public.fe_descartar(pg_temp.lista('e3'), '')$$, 'no existe', 'ni los descarta');
select pruebas.falla($$select * from public.fe_descartes$$, 'permission denied', 'la tabla no se lee directo');
reset role;

\echo == Todas las pruebas de editar y descartar tickets dieron bien
