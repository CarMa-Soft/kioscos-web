-- =====================================================================
-- Pruebas: ver los comprobantes (factura electrónica, etapa 5). Negocio A (Ana, dueña; Eva, empleada), negocio B (Beto). Usa lo que emitieron
-- las pruebas anteriores: la venta mv1 tiene una Factura A (a Cliente SA) y dos notas A.
-- =====================================================================
select set_config('prueba.lf', (select id from public.fe_comprobantes where venta_id = current_setting('prueba.mv1')::bigint and tipo = 1)::text, false);
update public.fe_comprobantes set numero = 4321, punto_venta = 3, cae = '98765432109876' where id = current_setting('prueba.lf')::bigint;
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));

\echo == Las de una lista de ventas
select set_config('prueba.ll', public.fe_de_ventas(array[current_setting('prueba.mv1')::bigint, current_setting('prueba.nv4')::bigint])::text, false);
select pruebas.ok(jsonb_array_length(current_setting('prueba.ll')::jsonb -> current_setting('prueba.mv1')) = 3 and current_setting('prueba.ll')::jsonb -> current_setting('prueba.mv1') -> 0 @> '{"letra": "A", "tipo": 1, "numero": 4321, "punto_venta": 3, "estado": "autorizado"}',
  'primero la factura y después sus notas (también las ve el empleado)');
select pruebas.ok(not (current_setting('prueba.ll')::jsonb ? current_setting('prueba.nv4')), 'una venta sin factura no aparece');
select pruebas.ok(public.fe_de_ventas('{}') = '{}', 'sin ventas, nada');

\echo == Buscar
create function pg_temp.hay(p jsonb, p_id text) returns boolean language sql as $$ select public.fe_listar(p) -> 'comprobantes' @> jsonb_build_array(jsonb_build_object('id', current_setting('prueba.' || p_id)::bigint)) $$;
select pruebas.ok(pg_temp.hay('{"texto": "cliente sa"}', 'lf') and pg_temp.hay('{"texto": "27-00000000-6"}', 'lf') and pg_temp.hay('{"texto": "98765432109876"}', 'lf'), 'por cliente, documento y CAE');
select pruebas.ok(pg_temp.hay('{"texto": "4321"}', 'lf') and pg_temp.hay('{"texto": "00003-00004321"}', 'lf') and pg_temp.hay('{"texto": "3-4321"}', 'lf'), 'por número, con o sin punto de venta');
select pruebas.ok(pg_temp.hay(jsonb_build_object('texto', (public.venta(current_setting('prueba.mv1')::bigint) ->> 'numero')), 'lf'), 'por venta');
select pruebas.ok(pg_temp.hay('{"texto": "4321", "desde": "2001-01-01", "hasta": "2001-01-02"}', 'lf'), 'con texto, en todas las fechas');
select pruebas.ok(not pg_temp.hay('{"texto": "cliente_sa"}', 'lf') and not pg_temp.hay('{"texto": "%"}', 'lf'), 'el texto no es un patrón');
select pruebas.ok(not pg_temp.hay('{"texto": "4321", "letra": "B"}', 'lf') and not pg_temp.hay('{"texto": "4321", "clase": "nota"}', 'lf') and pg_temp.hay('{"texto": "4321", "clase": "factura", "letra": "A", "estado": "autorizado"}', 'lf'), 'con los filtros');
select pruebas.ok(public.fe_listar('{"desde": "2001-01-01", "hasta": "2001-01-02"}') @> '{"cantidad": 0, "comprobantes": []}', 'por fechas');
select pruebas.ok((public.fe_listar('{}') ->> 'cantidad')::int > 20 and not exists (select 1 from jsonb_array_elements(public.fe_listar('{}') -> 'comprobantes') x where x ->> 'estado' = 'cancelado'), 'todos, sin los cancelados');
select pruebas.ok(public.fe_listar('{}') ->> 'totales' is null, 'el empleado no ve los totales');
select pruebas.falla($$select public.fe_listar('{"desde": "ayer"}')$$, 'fecha', 'fecha mal');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(public.fe_listar('{"texto": "4321", "clase": "factura", "letra": "A"}') -> 'totales' @> '[{"tipo": 1, "letra": "A", "cantidad": 1, "importe": 2815, "iva": 315}]', 'el dueño sí, con el IVA');

\echo == Uno
select pruebas.ok(public.fe_comprobante(current_setting('prueba.lf')::bigint) @> '{"letra": "A", "receptor": "Cliente SA", "usuario": "Ana"}' and jsonb_array_length(public.fe_comprobante(current_setting('prueba.lf')::bigint) -> 'relacionados') = 2, 'con sus notas');
select pruebas.ok(public.fe_comprobante((public.fe_comprobante(current_setting('prueba.lf')::bigint) -> 'relacionados' -> 0 ->> 'id')::bigint) -> 'relacionados' @> jsonb_build_array(jsonb_build_object('id', current_setting('prueba.lf')::bigint)), 'y desde una nota, su factura');
select pruebas.ok(public.fe_resumen() ? 'pendientes' and public.fe_resumen() ->> 'certificado_vence' is not null, 'el resumen para Hoy');

\echo == Permisos y otro negocio
select pruebas.falla($$select public.fe_corto(null)$$, 'permission denied', 'las internas no se llaman');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select pruebas.falla($$select public.fe_resumen()$$, '.', 'el resumen es del dueño');
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select pruebas.ok(public.fe_listar('{"texto": "4321"}') @> '{"cantidad": 0}' and public.fe_de_ventas(array[current_setting('prueba.mv1')::bigint]) = '{}', 'B no ve los de A');
select pruebas.falla(format('select public.fe_comprobante(%s)', current_setting('prueba.lf')), 'no encontrado', 'ni uno');
reset role;
set local role anon;
select pruebas.como(null);
select pruebas.falla($$select public.fe_listar('{}')$$, 'permission denied', 'sin sesión, nada');
reset role;

\echo == Todas las pruebas de las listas de comprobantes dieron bien
