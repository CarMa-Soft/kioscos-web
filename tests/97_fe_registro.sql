-- =====================================================================
-- Pruebas: el registro de ARCA (factura electrónica, etapa 5). Negocio A (Ana, dueña; Eva, empleada), negocio B (Beto).
-- =====================================================================
select set_config('prueba.ru', (select min(id) from public.usuarios where negocio_id = current_setting('prueba.neg_a')::uuid)::text, false);
select set_config('prueba.rub', (select min(id) from public.usuarios where negocio_id = current_setting('prueba.neg_b')::uuid)::text, false);
create function pg_temp.anotar(p jsonb, p_comprobante bigint default null) returns void language sql as $$
  select public.fe_srv_registrar(current_setting('prueba.neg_a')::uuid, current_setting('prueba.ru')::bigint, p_comprobante, '{"operacion": "FECAESolicitar", "resultado": "ok"}' || p) $$;

\echo == Anotar (solo la función arca)
set local role service_role;
select pg_temp.anotar('{"resultado": "rechazo", "codigo": "10015", "mensaje": "Documento mal", "ms": 800, "enviado": "<FeCAEReq/>", "recibido": "<Resultado>R</Resultado>"}', current_setting('prueba.lf')::bigint);
select pg_temp.anotar(jsonb_build_object('fecha', (current_date - 100) || 'T15:00:00Z', 'operacion', 'FECompUltimoAutorizado', 'resultado', 'sin_respuesta'));
select pg_temp.anotar('{}', current_setting('prueba.lf')::bigint);
select pg_temp.anotar(jsonb_build_object('mensaje', repeat('m', 5000), 'recibido', repeat('r', 50000), 'codigo', repeat('c', 500)));
select pg_temp.anotar('{"fecha": "2020-01-01T15:00:00Z", "operacion": "FEDummy"}');
select pruebas.falla($$select pg_temp.anotar('{"enviado": "<ar:Auth><ar:Token>x"}')$$, 'check', 'el ticket de acceso no entra');
select pruebas.falla($$select pg_temp.anotar('{"recibido": "<sign>x</sign>"}')$$, 'check', 'ni la firma');
select pruebas.falla($$select pg_temp.anotar('{"enviado": "<ns:in0>x"}')$$, 'check', 'ni el pedido de ingreso');
select pruebas.falla($$select pg_temp.anotar('{"mensaje": "-----BEGIN RSA PRIVATE KEY-----"}')$$, 'check', 'ni una clave');
select pruebas.falla($$select pg_temp.anotar('{"resultado": "otro"}')$$, 'check', 'resultado conocido');
select pruebas.falla(format('select public.fe_srv_registrar(%L, %s, null, %L)', current_setting('prueba.neg_a'), current_setting('prueba.rub'), '{"operacion": "FEDummy", "resultado": "ok"}'), 'foreign key', 'ni un usuario de otro negocio');
select pruebas.falla(format('select public.fe_srv_registrar(%L, null, %s, %L)', current_setting('prueba.neg_b'), current_setting('prueba.lf'), '{"operacion": "FEDummy", "resultado": "ok"}'), 'foreign key', 'ni un comprobante de otro negocio');
select pruebas.falla($$select count(*) from public.fe_registro$$, 'permission denied', 'la tabla no se lee directo');
reset role;

\echo == Ver
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok((public.fe_ver_registro('{}') ->> 'cantidad')::int = 4, 'todas (lo de hace más de un año se borra)');
select pruebas.ok(public.fe_ver_registro('{"ver": "rechazos"}') @> '{"cantidad": 1, "llamadas": [{"codigo": "10015", "mensaje": "Documento mal", "comprobante": {"letra": "A", "numero": 4321}}]}', 'los rechazos, con el motivo y el comprobante');
select pruebas.ok(not (public.fe_ver_registro('{"ver": "rechazos"}') -> 'llamadas' -> 0 ? 'recibido'), 'la lista, sin lo enviado y recibido');
select pruebas.ok((public.fe_ver_registro('{"ver": "sin_respuesta"}') ->> 'cantidad')::int = 1, 'las que quedaron sin respuesta');
select pruebas.ok((public.fe_ver_registro(jsonb_build_object('desde', current_date - 100, 'hasta', current_date - 100)) ->> 'cantidad')::int = 1 and (public.fe_ver_registro(jsonb_build_object('hasta', current_date - 101)) ->> 'cantidad')::int = 0, 'por fechas');
select pruebas.ok((public.fe_ver_registro(jsonb_build_object('comprobante_id', current_setting('prueba.lf')::bigint, 'desde', '2001-01-01', 'hasta', '2001-01-01')) ->> 'cantidad')::int = 2, 'el historial de un comprobante');
select pruebas.falla($$select public.fe_ver_registro('{"desde": "ayer"}')$$, 'fecha', 'fecha mal');
select set_config('prueba.rr', public.fe_ver_registro('{"ver": "rechazos"}') -> 'llamadas' -> 0 ->> 'id', false);
select pruebas.ok(public.fe_ver_llamada(current_setting('prueba.rr')::bigint) @> '{"enviado": "<FeCAEReq/>", "recibido": "<Resultado>R</Resultado>", "ms": 800}', 'una, con lo enviado y recibido');
select pruebas.ok(public.fe_permiso_emitir() ? 'usuario_id', 'se sabe quién emite');

\echo == Permisos y otro negocio
select pruebas.falla(format('select public.fe_srv_registrar(%L, null, null, %L)', current_setting('prueba.neg_a'), '{}'), 'permission denied', 'la app no anota');
select pruebas.falla($$select count(*) from public.fe_registro$$, 'permission denied', 'ni lee la tabla');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select pruebas.falla($$select public.fe_ver_registro('{}')$$, '.', 'el empleado no lo ve');
select pruebas.falla(format('select public.fe_ver_llamada(%s)', current_setting('prueba.rr')), '.', 'ni una');
reset role;
update public.negocios set modulos = array_append(modulos, 'factura_electronica') where id = current_setting('prueba.neg_b')::uuid and not 'factura_electronica' = any (modulos);
set local role authenticated;
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select pruebas.ok(public.fe_ver_registro(jsonb_build_object('comprobante_id', current_setting('prueba.lf')::bigint)) @> '{"cantidad": 0}' and public.fe_ver_registro('{}') @> '{"cantidad": 0}', 'B no ve lo de A');
select pruebas.falla(format('select public.fe_ver_llamada(%s)', current_setting('prueba.rr')), 'No se encontró', 'ni una');
reset role;

\echo == Todas las pruebas del registro de ARCA dieron bien
