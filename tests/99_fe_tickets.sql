-- =====================================================================
-- Pruebas: tickets pendientes de facturar y facturas de varios tickets. Negocio A (Ana, dueña; Eva, empleada) como responsable inscripto, negocio B (Beto).
-- =====================================================================
update public.fe_comprobantes set estado = 'cancelado', numero = null where negocio_id = current_setting('prueba.neg_a')::uuid and estado in ('pendiente', 'enviando', 'rechazado');
select pruebas.ok((select pendientes_desde is not null from public.fe_config where negocio_id = current_setting('prueba.neg_a')::uuid), 'al activar la factura empiezan los pendientes');
select set_config('prueba.desde', (select pendientes_desde from public.fe_config where negocio_id = current_setting('prueba.neg_a')::uuid)::text, false);
-- empieza de cero: lo anterior es de antes de activar
update public.ventas set fecha = fecha - interval '10 days' where negocio_id = current_setting('prueba.neg_a')::uuid;
create function pg_temp.cual(p text) returns bigint language sql as $$ select current_setting('prueba.' || p)::bigint $$;
create function pg_temp.lista(variadic p text[]) returns jsonb language sql as $$ select jsonb_agg(pg_temp.cual(x)) from unnest(p) x $$;

\echo == Pendientes
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(public.fe_tickets('{}') @> '{"cantidad": 0, "activa": true}', 'las ventas de antes de activar no aparecen');
select set_config('prueba.tc1', public.guardar_cliente('{"nombre": "Cliente tickets", "documento": "27-00000000-6", "condicion_iva": "1", "direccion": "Calle 5"}') ->> 'id', false),
  set_config('prueba.tc2', public.guardar_cliente('{"nombre": "Otro de tickets"}') ->> 'id', false);
select set_config('prueba.t1', pg_temp.vender('tk1', 0, 'ab1', 'ab2')::text, false), set_config('prueba.t2', pg_temp.vender('tk2', 0, 'ab1')::text, false), set_config('prueba.t3', pg_temp.vender('tk3', 115, 'ab1', 'ab2')::text, false),
  set_config('prueba.t4', pg_temp.vender('tk4', 0, 'ab3')::text, false), set_config('prueba.t5', pg_temp.vender('tk5', 0, 'ab1')::text, false), set_config('prueba.t6', pg_temp.vender('tk6', 0, 'ab1', 'ab2')::text, false);
reset role;
update public.ventas set cliente_id = pg_temp.cual('tc1') where id in (pg_temp.cual('t1'), pg_temp.cual('t2'));
update public.ventas set cliente_id = pg_temp.cual('tc2') where id = pg_temp.cual('t5');
set local role authenticated;
select pruebas.ok((public.fe_tickets('{}') ->> 'cantidad')::int = 6 and public.fe_tickets('{}') -> 'clientes' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('tc1'), 'nombre', 'Cliente tickets', 'cantidad', 2)), 'todos, con los clientes');
select pruebas.ok((public.fe_tickets(jsonb_build_object('cliente', pg_temp.cual('tc1'))) ->> 'importe')::numeric = 3525 and (public.fe_tickets('{"cliente": "sin"}') ->> 'cantidad')::int = 3, 'por cliente y sin cliente');
select pruebas.ok((public.fe_tickets('{"texto": "OTRO DE"}') ->> 'cantidad')::int = 1 and (public.fe_tickets(jsonb_build_object('texto', '#' || (public.venta(pg_temp.cual('t3')) ->> 'numero'))) ->> 'cantidad')::int = 1, 'por texto');
select pruebas.ok((public.fe_tickets('{"hasta": "2001-01-01"}') ->> 'cantidad')::int = 0 and (public.fe_tickets(jsonb_build_object('desde', current_date - 2)) ->> 'cantidad')::int = 6, 'por fechas');
select pruebas.falla($$select public.fe_tickets('{"desde": "ayer"}')$$, 'fecha', 'fecha mal');
select pruebas.falla($$select public.fe_tickets('{"cliente": "x"}')$$, 'no es válida', 'cliente mal');
select pruebas.devolver(pg_temp.cual('t6'), 0, 1);
select pruebas.ok(public.fe_tickets('{}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('t6'), 'importe', 1105)), 'lo devuelto se descuenta');
select public.fe_pedir(current_setting('prueba.tk4')::uuid, '{}') ->> 'estado';
select pruebas.ok((public.fe_tickets('{}') ->> 'cantidad')::int = 5, 'el que se factura solo deja de estar pendiente');

\echo == Antes de armar
select set_config('prueba.pa', public.fe_para_armar(pg_temp.lista('t1', 't3'))::text, false);
select pruebas.ok(current_setting('prueba.pa')::jsonb @> '{"importe": 4515, "cliente": "Cliente tickets", "datos": {"doc_tipo": 80, "condicion_iva": 1}}' and jsonb_array_length(current_setting('prueba.pa')::jsonb -> 'tickets') = 2, 'con un cliente y otro sin cliente, los datos del cliente');
select pruebas.ok((select sum((i ->> 'importe')::numeric) = 2200 from jsonb_array_elements(current_setting('prueba.pa')::jsonb -> 'tickets' -> 1 -> 'ticket' -> 'items') i), 'los renglones llevan el descuento adentro');
select pruebas.falla($$select public.fe_para_armar(pg_temp.lista('t1', 't5'))$$, 'distintos clientes', 'de dos clientes no');
select pruebas.falla($$select public.fe_para_armar('[]')$$, 'Elegí', 'sin tickets');
select pruebas.falla($$select public.fe_para_armar('[1, 999999999]')$$, 'no existe', 'uno que no existe');
select pruebas.falla($$select public.fe_para_armar(pg_temp.lista('t4'))$$, 'ya tiene factura', 'uno ya facturado');
select pruebas.falla($$select public.fe_para_armar(pg_temp.lista('mv1'))$$, '.', 'uno de antes');

\echo == Armarla
select pruebas.falla($$select public.fe_armar(jsonb_build_object('ventas', pg_temp.lista('t1', 't2', 't3'), 'importe', 1))$$, 'cambió', 'si el importe no es el que se mostró');
select set_config('prueba.f1', public.fe_armar(jsonb_build_object('ventas', pg_temp.lista('t1', 't2', 't3'), 'importe', 5725, 'receptor', current_setting('prueba.pa')::jsonb -> 'datos')) ->> 'id', false);
select set_config('prueba.f1j', public.fe_comprobante(pg_temp.cual('f1'))::text, false);
select pruebas.ok(current_setting('prueba.f1j')::jsonb @> '{"letra": "A", "estado": "pendiente", "armada": true, "importe": 5725, "receptor": "Cliente tickets"}' and jsonb_array_length(current_setting('prueba.f1j')::jsonb -> 'tickets') = 3
  and jsonb_array_length(current_setting('prueba.f1j')::jsonb -> 'detalle' -> 'items') = 5, 'una sola factura, A, con los tres');
select pruebas.ok(public.fe_tickets('{}') @> '{"cantidad": 2}' and public.fe_de_venta(pg_temp.cual('t3')) @> jsonb_build_object('id', pg_temp.cual('f1')), 'ya no están pendientes y cada venta muestra su factura');
select pruebas.ok(public.fe_de_ventas(array[pg_temp.cual('t2')]) -> current_setting('prueba.t2') @> '[{"armada": true}]', 'también en la lista de Caja');
select pruebas.falla($$select public.fe_armar(jsonb_build_object('ventas', pg_temp.lista('t2'), 'importe', 1210))$$, 'ya tiene factura', 'no se factura dos veces');
select pruebas.ok(public.fe_pedir(current_setting('prueba.tk3')::uuid, '{}') @> jsonb_build_object('id', pg_temp.cual('f1')), 'ni pidiéndola sola');
select pruebas.ok(public.fe_listar(jsonb_build_object('texto', public.venta(pg_temp.cual('t3')) ->> 'numero')) -> 'comprobantes' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('f1'))), 'se busca por cualquiera de sus tickets');
reset role;
select pruebas.ok((select pruebas.cierra(detalle) from public.fe_comprobantes where id = pg_temp.cual('f1')), 'los impuestos cierran');
select pruebas.ok((select (detalle -> 'iva') @> '[{"codigo": "21"}, {"codigo": "10.5"}]' from public.fe_comprobantes where id = pg_temp.cual('f1')), 'cada uno con su IVA');
select pruebas.ok(pruebas.emitir(pg_temp.cual('f1')) = 5725, 'se emite');
reset role;

\echo == Sus notas no salen solas
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.devolver(pg_temp.cual('t2'), 0, 1);
select jsonb_array_length(public.fe_revisar_notas());      -- (puede encolar las de las pruebas anteriores)
select pruebas.ok(public.fe_comprobante(pg_temp.cual('f1')) -> 'relacionados' = '[]', 'al devolver un ticket no sale ninguna');
select pruebas.ok(public.fe_comprobante(pg_temp.cual('f1')) -> 'detalle' = current_setting('prueba.f1j')::jsonb -> 'detalle', 'y la factura no cambia');
select pruebas.falla($$select public.fe_soltar(pg_temp.cual('f1'))$$, 'ya salió', 'ni se sueltan sus tickets');

\echo == Un ticket cambia antes de emitir
select set_config('prueba.t7', pg_temp.vender('tk7', 0, 'ab1')::text, false), set_config('prueba.t8', pg_temp.vender('tk8', 0, 'ab1', 'ab2')::text, false);
select set_config('prueba.f2', public.fe_armar(jsonb_build_object('ventas', pg_temp.lista('t7', 't8'), 'importe', 3525)) ->> 'id', false);
select pruebas.devolver(pg_temp.cual('t8'), 1, 1);
reset role;
set local role service_role;
select pruebas.ok(public.fe_srv_tomar(current_setting('prueba.neg_a')::uuid, pg_temp.cual('f2')) ->> 'accion' = 'listo', 'no se emite');
reset role;
select pruebas.ok((select estado = 'cancelado' and error ~ 'armala' from public.fe_comprobantes where id = pg_temp.cual('f2')), 'y dice por qué');
set local role authenticated;
select pruebas.ok(public.fe_tickets('{}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('t7'), 'importe', 1210), jsonb_build_object('id', pg_temp.cual('t8'), 'importe', 1210)), 'los tickets vuelven a pendientes, con lo que queda');

\echo == Rechazada: corregir o soltar
select set_config('prueba.f3', public.fe_armar(jsonb_build_object('ventas', pg_temp.lista('t7', 't8'), 'importe', 2420)) ->> 'id', false);
reset role;
update public.fe_comprobantes set estado = 'rechazado', error = 'x' where id = pg_temp.cual('f3');
set local role authenticated;
select pruebas.falla($$select public.fe_pedir(current_setting('prueba.tk8')::uuid, '{}')$$, 'varios tickets', 'un ticket de esa no se pide solo');
select pruebas.ok(public.fe_para_armar(null, pg_temp.cual('f3')) @> '{"importe": 2420}', 'se muestra para corregir');
select set_config('prueba.f4', public.fe_armar(jsonb_build_object('reemplaza', pg_temp.cual('f3'), 'importe', 2420, 'receptor', '{"doc_tipo": 96, "doc_nro": "12345678", "nombre": "Juan"}'::jsonb)) ->> 'id', false);
select pruebas.ok(public.fe_comprobante(pg_temp.cual('f4')) @> '{"estado": "pendiente", "letra": "B", "receptor": "Juan", "importe": 2420}' and public.fe_comprobante(pg_temp.cual('f3')) ->> 'estado' = 'cancelado', 'la corregida reemplaza a la otra');
select pruebas.falla($$select public.fe_armar(jsonb_build_object('reemplaza', pg_temp.cual('f4'), 'importe', 2420))$$, 'no se puede corregir', 'una pendiente no se reemplaza');
select pruebas.ok(public.fe_soltar(pg_temp.cual('f4')) ->> 'estado' = 'cancelado', 'se suelta');
select pruebas.ok(public.fe_tickets('{}') -> 'tickets' @> jsonb_build_array(jsonb_build_object('id', pg_temp.cual('t7'))), 'soltar los deja pendientes');

\echo == El tope, sobre el total
reset role;
update public.fe_parametros set tope_sin_identificar = 2000;
set local role authenticated;
select pruebas.falla($$select public.fe_armar(jsonb_build_object('ventas', pg_temp.lista('t7', 't8'), 'importe', 2420))$$, 'identificar', 'juntos pasan el tope');
reset role;
update public.fe_parametros set tope_sin_identificar = 10000000;

\echo == El empleado, la clase C y otro negocio
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select pruebas.ok((public.fe_tickets('{}') ->> 'cantidad')::int > 0 and public.fe_tickets('{}') ->> 'importe' is null, 'el empleado los ve, sin el total');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true}');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select set_config('prueba.f5', public.fe_armar(jsonb_build_object('ventas', pg_temp.lista('t7', 't8'), 'importe', 2420)) ->> 'id', false);
select pruebas.ok(public.fe_comprobante(pg_temp.cual('f5')) @> '{"letra": "C", "importe": 2420}' and not (public.fe_comprobante(pg_temp.cual('f5')) -> 'detalle') ? 'neto' and not (public.fe_comprobante(pg_temp.cual('f5')) -> 'detalle' -> 'items' -> 0) ? 'iva', 'en C, sin IVA; la arma también el empleado');
reset role;
select pruebas.ok(pruebas.emitir(pg_temp.cual('f5')) = 2420, 'y se emite');
reset role;
select pruebas.ok((select pendientes_desde::text = current_setting('prueba.desde') from public.fe_config where negocio_id = current_setting('prueba.neg_a')::uuid), 'guardar los datos no mueve desde cuándo');
set local role authenticated;
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select pruebas.ok(public.fe_tickets('{}') @> '{"cantidad": 0}', 'B no ve los de A');
select pruebas.falla($$select public.fe_armar(jsonb_build_object('ventas', pg_temp.lista('t5'), 'importe', 1210))$$, '.', 'ni los factura');
select pruebas.falla($$select public.fe_soltar(pg_temp.cual('f1'))$$, '.', 'ni los suelta');
select pruebas.falla($$select * from public.fe_comprobante_ventas$$, 'permission denied', 'la tabla no se lee directo');
select pruebas.falla($$select public.fe_ticket(public.mi_negocio(), 1, true)$$, 'permission denied', 'ni las internas');
reset role;
update public.negocios set modulos = array_remove(modulos, 'factura_electronica') where id = current_setting('prueba.neg_b')::uuid;
set local role authenticated;
select pruebas.falla($$select public.fe_tickets('{}')$$, '.', 'sin el módulo, nada');
reset role;

\echo == Todas las pruebas de los tickets pendientes dieron bien
