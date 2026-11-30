-- =====================================================================
-- Pruebas: impuestos de los productos (factura electrónica, etapa 3, parte 1). Negocio A (Ana, dueña; Eva, empleada), negocio B (Beto).
-- =====================================================================
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select set_config('prueba.ip1', public.guardar_producto('{"nombre": "Imp uno", "precio": "100"}') ->> 'id', false), set_config('prueba.ip2', public.guardar_producto('{"nombre": "Imp dos", "precio": "200"}') ->> 'id', false);
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select set_config('prueba.ipb', public.guardar_producto('{"nombre": "Imp de B", "precio": "100"}') ->> 'id', false);

\echo == De entrada, sin definir
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(public.fe_impuestos() @> '{"iva_defecto": "21", "productos": {}}' and public.fe_impuestos() -> 'productos' = '{}', 'nada definido; el negocio, 21%');
select pruebas.falla($$select public.fe_guardar_iva_defecto('22')$$, 'alícuota', 'alícuota inventada');
select pruebas.falla($$select public.fe_guardar_iva_defecto(null)$$, 'alícuota', 'ni vacía');
select public.fe_guardar_iva_defecto('10.5');
select pruebas.ok(public.fe_impuestos() ->> 'iva_defecto' = '10.5', 'cambia el del negocio');
select pruebas.ok(public.fe_configuracion() ->> 'razon_social' = 'Almacén de prueba', 'sin tocar los datos fiscales');
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true}');
select pruebas.ok(public.fe_impuestos() ->> 'iva_defecto' = '10.5', 'y guardar los datos fiscales no lo cambia');

\echo == Poner y sacar
create function pg_temp.ids(variadic p text[]) returns jsonb language sql as $$ select to_jsonb(array(select current_setting('prueba.' || x)::bigint from unnest(p) x)) $$;
create function pg_temp.imp(p text) returns jsonb language sql as $$ select public.fe_impuestos() -> 'productos' -> current_setting('prueba.' || p) $$;
select pruebas.ok(public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1', 'ip2', 'ip1'), 'iva', '21')) = 2, 'a varios (sin repetir)');
select pruebas.ok(pg_temp.imp('ip1') = '{"iva": "21", "internos_tipo": null, "internos": null}', 'queda la alícuota');
select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1'), 'internos', '{"tipo": "pct", "valor": "8,7"}'::jsonb));
select pruebas.ok(pg_temp.imp('ip1') = '{"iva": "21", "internos_tipo": "pct", "internos": 8.7000}', 'los internos, sin tocar el IVA');
select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1', 'ip2'), 'iva', 'exento', 'internos', '{"tipo": "monto", "valor": 12.5}'::jsonb));
select pruebas.ok(pg_temp.imp('ip2') = '{"iva": "exento", "internos_tipo": "monto", "internos": 12.5000}', 'las dos cosas');
select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1'), 'iva', null));
select pruebas.ok(pg_temp.imp('ip1') = '{"iva": null, "internos_tipo": "monto", "internos": 12.5000}', 'vuelve a sin definir, con sus internos');
select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1'), 'internos', null));
select pruebas.ok(pg_temp.imp('ip1') is null, 'sin nada, no queda guardado');
select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1'), 'iva', null));
select pruebas.ok(pg_temp.imp('ip1') is null, 'sacarle a uno que no tenía no hace nada');

\echo == Lo que no vale
select pruebas.falla($$select public.fe_guardar_impuestos('{"ids": [], "iva": "21"}')$$, 'Elegí los productos', 'sin productos');
select pruebas.falla($$select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1')))$$, 'Elegí qué se cambia', 'sin cambios');
select pruebas.falla($$select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1'), 'iva', '22'))$$, 'alícuota', 'alícuota inventada');
select pruebas.falla($$select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1'), 'internos', '{"tipo": "otro", "valor": 1}'::jsonb))$$, 'porcentaje o un importe', 'tipo inventado');
select pruebas.falla($$select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1'), 'internos', '{"tipo": "pct", "valor": 100}'::jsonb))$$, 'menos del 100', '100%');
select pruebas.falla($$select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1'), 'internos', '{"tipo": "monto", "valor": -1}'::jsonb))$$, 'Poné cuánto', 'negativos');
select pruebas.falla($$select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1'), 'internos', '"x"'::jsonb))$$, 'no son válidos', 'internos con otra forma');

\echo == Permisos y otro negocio
select pruebas.falla($$select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1', 'ipb'), 'iva', '27'))$$, 'no existe', 'no toca productos de otro negocio');
select pruebas.ok(pg_temp.imp('ip1') is null, 'y no cambia ninguno (todo o nada)');
select pruebas.falla($$select * from public.fe_productos$$, 'permission denied', 'la tabla no se lee directo');
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select pruebas.ok(public.fe_impuestos() @> '{"iva_defecto": "21"}' and public.fe_impuestos() -> 'productos' = '{}', 'B ve lo suyo, nada de A');
select pruebas.falla($$select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip2'), 'iva', '27'))$$, 'no existe', 'ni le cambia los impuestos');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select pruebas.falla($$select public.fe_impuestos()$$, '.', 'el empleado no los ve');
select pruebas.falla($$select public.fe_guardar_impuestos(jsonb_build_object('ids', pg_temp.ids('ip1'), 'iva', '21'))$$, '.', 'ni los cambia');
select pruebas.falla($$select public.fe_guardar_iva_defecto('21')$$, '.', 'ni el del negocio');

\echo == Con el producto
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select public.guardar_producto(jsonb_build_object('id', current_setting('prueba.ip2'), 'nombre', 'Imp dos (otro)', 'precio', '300'));
select pruebas.ok(pg_temp.imp('ip2') ->> 'iva' = 'exento', 'guardar el producto no los cambia');
select pruebas.ok(not (public.catalogo() -> 'productos' -> 0) ? 'iva', 'y el catálogo del navegador queda igual');
select public.eliminar_producto(current_setting('prueba.ip2')::bigint);
select pruebas.ok(pg_temp.imp('ip2') is null, 'al borrar el producto se van');
reset role;
select public.admin_modulos(current_setting('prueba.neg_b')::uuid, (select array_remove(modulos, 'factura_electronica') from public.negocios where id = current_setting('prueba.neg_b')::uuid));
set local role authenticated;
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select pruebas.falla($$select public.fe_impuestos()$$, 'no tiene el módulo', 'sin el módulo, nada');
reset role;
set local role anon;
select pruebas.como(null);
select pruebas.falla($$select public.fe_impuestos()$$, 'permission denied', 'sin sesión, nada');
reset role;

\echo == Todas las pruebas de impuestos de los productos dieron bien
