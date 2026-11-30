-- =====================================================================
-- Pruebas: Factura A y B (factura electrónica, etapa 3, parte 2). Negocio A (Ana, dueña; Eva, empleada) como responsable inscripto.
-- =====================================================================
grant usage on schema pruebas to service_role;
grant execute on all functions in schema pruebas to service_role;
-- la cola de antes, afuera
update public.fe_comprobantes set estado = 'cancelado', numero = null where negocio_id = current_setting('prueba.neg_a')::uuid and estado in ('pendiente', 'enviando', 'rechazado');

create function pruebas.cierra(d jsonb) returns boolean language sql as $$
  select (d ->> 'neto')::numeric + (d ->> 'iva_total')::numeric + (d ->> 'exento')::numeric + (d ->> 'no_gravado')::numeric + (d ->> 'tributos')::numeric = (d ->> 'importe')::numeric
    and (d ->> 'neto')::numeric = (select coalesce(sum((x ->> 'base')::numeric), 0) from jsonb_array_elements(d -> 'iva') x)
    and (d ->> 'iva_total')::numeric = (select coalesce(sum((x ->> 'importe')::numeric), 0) from jsonb_array_elements(d -> 'iva') x)
    -- lo que controla ARCA (10051): cada importe con su alícuota, con un centavo de margen
    and not exists (select 1 from jsonb_array_elements(d -> 'iva') x where abs((x ->> 'base')::numeric * (x ->> 'pct')::numeric / 100 - (x ->> 'importe')::numeric) > 0.01)
    and (d ->> 'importe')::numeric = (select sum((x ->> 'final')::numeric) from jsonb_array_elements(d -> 'items') x);
$$;

\echo == Alícuotas
select pruebas.ok((select count(*) = 8 from public.fe_alicuotas) and (select arca_id = 5 and pct = 21 from public.fe_alicuotas where codigo = '21')
  and (select arca_id = 4 from public.fe_alicuotas where codigo = '10.5') and (select arca_id = 3 from public.fe_alicuotas where codigo = '0'), 'las de ARCA');
select pruebas.falla($$insert into public.fe_alicuotas (codigo, nombre, tipo, orden) values ('x', 'X', 'gravado', 9)$$, 'check', 'una gravada necesita porcentaje y código de ARCA');
insert into public.fe_alicuotas (codigo, nombre, tipo, pct, arca_id, orden) values ('15', '15%', 'gravado', 15, 99, 9);
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(public.fe_impuestos() -> 'alicuotas' @> '[{"codigo": "15", "nombre": "15%", "ofrecer": true}]', 'una nueva sale sola en la pantalla');
select public.fe_guardar_iva_defecto('15');
select public.fe_guardar_iva_defecto('21');
reset role;
update public.fe_alicuotas set ofrecer = false where codigo = '15';
set local role authenticated;
select pruebas.falla($$select public.fe_guardar_iva_defecto('15')$$, 'alícuota', 'la que no va más no se elige');
select pruebas.falla($$select * from public.fe_alicuotas$$, 'permission denied', 'la tabla no se lee directo');
select pruebas.falla($$select public.fe_calcular(public.mi_negocio(), '{}', null)$$, 'permission denied', 'ni se llama a la cuenta');
select pruebas.falla($$select public.fe_srv_alicuotas()$$, 'permission denied', 'fe_srv_alicuotas es de la función arca');

\echo == Activar
select pruebas.falla($$select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true, "condicion_iva": "responsable_inscripto", "internos_modo": "otro"}')$$, 'internos no es válida', 'forma inventada');
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true, "condicion_iva": "responsable_inscripto", "internos_modo": "informar"}');
select pruebas.ok(public.fe_estado() @> '{"activa": true, "ri": true}' and public.fe_configuracion() ->> 'internos_modo' = 'informar', 'un responsable inscripto ya factura');
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true, "condicion_iva": "responsable_inscripto"}');
select pruebas.ok(public.fe_configuracion() ->> 'internos_modo' = 'informar', 'sin mandarlo, queda el que estaba');

\echo == La cuenta: 21%, 10,5% y exento, del ejemplo
select set_config('prueba.ab1', public.guardar_producto('{"nombre": "AB gaseosa", "precio": "1210", "stock": "100"}') ->> 'id', false), set_config('prueba.ab2', public.guardar_producto('{"nombre": "AB pan", "precio": "1105", "stock": "100"}') ->> 'id', false),
  set_config('prueba.ab3', public.guardar_producto('{"nombre": "AB diario", "precio": "500", "stock": "100"}') ->> 'id', false);
select public.fe_guardar_impuestos(jsonb_build_object('ids', jsonb_build_array(current_setting('prueba.ab2')::bigint), 'iva', '10.5'));
select public.fe_guardar_impuestos(jsonb_build_object('ids', jsonb_build_array(current_setting('prueba.ab3')::bigint), 'iva', 'exento'));
create function pg_temp.vender(p_clave text, p_desc numeric, variadic p text[]) returns bigint language plpgsql as $$
declare k uuid := gen_random_uuid(); v_items jsonb; v_tot numeric;
begin
  perform set_config('prueba.' || p_clave, k::text, false);
  select jsonb_agg(jsonb_build_object('producto_id', current_setting('prueba.' || x)::bigint, 'cantidad', 1)), sum((c ->> 'precio')::numeric) into v_items, v_tot
    from unnest(p) x join jsonb_array_elements(public.catalogo() -> 'productos') c on (c ->> 'id') = current_setting('prueba.' || x);
  return (public.registrar_venta(k, v_items, jsonb_build_array(jsonb_build_object('forma', 'Efectivo', 'base', v_tot - p_desc)), p_descuento => p_desc) ->> 'id')::bigint;
end $$;
select set_config('prueba.av1', pg_temp.vender('ak1', 0, 'ab1', 'ab2', 'ab3')::text, false);
select set_config('prueba.af1', public.fe_pedir(current_setting('prueba.ak1')::uuid, '{}')::text, false);
select pruebas.ok(current_setting('prueba.af1')::jsonb @> '{"tipo": 6, "letra": "B", "importe": 2815, "condicion_iva": 5}', 'a consumidor final, B');
select pruebas.ok(current_setting('prueba.af1')::jsonb -> 'detalle' @> '{"neto": 2000, "iva_total": 315, "exento": 500, "no_gravado": 0, "tributos": 0, "iva": [{"arca_id": 4, "base": 1000, "importe": 105}, {"arca_id": 5, "base": 1000, "importe": 210}]}', 'neto, IVA por alícuota y exento');
select pruebas.ok(pruebas.cierra(current_setting('prueba.af1')::jsonb -> 'detalle'), 'cierra');

\echo == La letra según el receptor
select set_config('prueba.av2', pg_temp.vender('ak2', 0, 'ab1')::text, false);
select pruebas.falla(format($$select public.fe_pedir('%s', '{"doc_tipo": 80, "doc_nro": "27000000006", "condicion_iva": 1}')$$, current_setting('prueba.ak2')), 'razón social y el domicilio', 'la A pide razón social y domicilio');
select pruebas.ok(public.fe_pedir(current_setting('prueba.ak2')::uuid, '{"doc_tipo": 80, "doc_nro": "27000000006", "condicion_iva": 1, "nombre": "Cliente SA", "domicilio": "Calle 1"}') @> '{"tipo": 1, "letra": "A"}', 'a un responsable inscripto, A');
select set_config('prueba.av3', pg_temp.vender('ak3', 0, 'ab1')::text, false);
select pruebas.ok(public.fe_pedir(current_setting('prueba.ak3')::uuid, '{"doc_tipo": 80, "doc_nro": "27000000006", "condicion_iva": 6, "nombre": "Mono", "domicilio": "Calle 1"}') @> '{"tipo": 1}', 'a un monotributista, A');
select set_config('prueba.av4', pg_temp.vender('ak4', 0, 'ab1')::text, false);
select pruebas.ok(public.fe_pedir(current_setting('prueba.ak4')::uuid, '{"doc_tipo": 80, "doc_nro": "27000000006", "condicion_iva": 4}') @> '{"tipo": 6}', 'a un exento, B');
select set_config('prueba.av5', pg_temp.vender('ak5', 0, 'ab1')::text, false);
select pruebas.ok(public.fe_pedir(current_setting('prueba.ak5')::uuid, '{"doc_tipo": 96, "doc_nro": "12345678", "condicion_iva": 1}') @> '{"tipo": 6, "condicion_iva": 5}', 'con DNI, B');

\echo == Con descuento, redondeos feos y Varios
select set_config('prueba.av6', pg_temp.vender('ak6', 333.33, 'ab1', 'ab2', 'ab3')::text, false);
select set_config('prueba.af6', (public.fe_pedir(current_setting('prueba.ak6')::uuid, '{}') -> 'detalle')::text, false);
select pruebas.ok(pruebas.cierra(current_setting('prueba.af6')::jsonb) and (current_setting('prueba.af6')::jsonb ->> 'importe')::numeric = 2481.67, 'el descuento se reparte y cierra');
select set_config('prueba.ak7', gen_random_uuid()::text, false);
select public.registrar_venta(current_setting('prueba.ak7')::uuid, '[{"nombre": "Varios", "importe": 0.01}, {"nombre": "Otro", "importe": 99.99}, {"nombre": "Otro más", "importe": 33.33}]', '[{"forma": "Efectivo", "base": 133.33}]');
select set_config('prueba.af7', (public.fe_pedir(current_setting('prueba.ak7')::uuid, '{}') -> 'detalle')::text, false);
select pruebas.ok(pruebas.cierra(current_setting('prueba.af7')::jsonb) and (current_setting('prueba.af7')::jsonb -> 'iva') @> '[{"arca_id": 5}]', 'Varios usa el IVA del negocio, y cierra');
reset role;
-- muchas combinaciones al azar: siempre cierra
do $$
declare g int; items jsonb; tot numeric; d jsonb;
begin
  for g in 1..300 loop
    select jsonb_agg(jsonb_build_object('id', s, 'nombre', 'p', 'cantidad', 1, 'importe', round((random() * 5000 + 0.01)::numeric, 2),
      'producto_id', case s % 4 when 0 then current_setting('prueba.ab1')::bigint when 1 then current_setting('prueba.ab2')::bigint when 2 then current_setting('prueba.ab3')::bigint end)) into items from generate_series(1, 1 + g % 8) s;
    tot := round((select sum((x ->> 'importe')::numeric) from jsonb_array_elements(items) x) * (0.5 + (g % 11) * 0.06), 2);
    d := public.fe_calcular(current_setting('prueba.neg_a')::uuid, jsonb_build_object('importe', tot, 'items', items), null);
    if not pruebas.cierra(d) then raise exception 'PRUEBA FALLIDA: no cierra %', d; end if;
  end loop;
  raise notice 'ok: cierra con 300 ventas al azar';
end $$;

\echo == Impuestos internos: las tres formas
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select set_config('prueba.ab4', public.guardar_producto('{"nombre": "AB con internos", "precio": "1000", "stock": "100"}') ->> 'id', false);
select public.fe_guardar_impuestos(jsonb_build_object('ids', jsonb_build_array(current_setting('prueba.ab4')::bigint), 'iva', '21', 'internos', '{"tipo": "pct", "valor": 10}'::jsonb));
create function pg_temp.con(p_modo text, p_clave text) returns jsonb language plpgsql as $$
begin
  perform public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || jsonb_build_object('activa', true, 'condicion_iva', 'responsable_inscripto', 'internos_modo', p_modo));
  perform pg_temp.vender(p_clave, 0, 'ab4');
  return public.fe_pedir(current_setting('prueba.' || p_clave)::uuid, '{}') -> 'detalle';
end $$;
select set_config('prueba.d1', pg_temp.con('informar', 'ai1')::text, false), set_config('prueba.d2', pg_temp.con('no_gravado', 'ai2')::text, false), set_config('prueba.d3', pg_temp.con('tributo', 'ai3')::text, false);
select pruebas.ok(current_setting('prueba.d1')::jsonb @> '{"neto": 826.45, "iva_total": 173.55, "no_gravado": 0, "tributos": 0, "internos": 100}' and pruebas.cierra(current_setting('prueba.d1')::jsonb), 'informar: adentro del precio gravado');
select pruebas.ok(current_setting('prueba.d2')::jsonb @> '{"neto": 743.80, "iva_total": 156.20, "no_gravado": 100, "tributos": 0, "internos": 100}' and pruebas.cierra(current_setting('prueba.d2')::jsonb), 'no gravado');
select pruebas.ok(current_setting('prueba.d3')::jsonb @> '{"neto": 743.80, "iva_total": 156.20, "no_gravado": 0, "tributos": 100, "internos": 100}' and pruebas.cierra(current_setting('prueba.d3')::jsonb), 'tributo');
select public.fe_guardar_impuestos(jsonb_build_object('ids', jsonb_build_array(current_setting('prueba.ab4')::bigint), 'internos', '{"tipo": "monto", "valor": 5000}'::jsonb));
select set_config('prueba.d4', pg_temp.con('no_gravado', 'ai4')::text, false);
select pruebas.ok(current_setting('prueba.d4')::jsonb @> '{"neto": 0, "no_gravado": 1000, "iva": []}' and pruebas.cierra(current_setting('prueba.d4')::jsonb), 'los internos nunca pasan el precio');

\echo == El IVA queda como era al pedirla
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true, "condicion_iva": "responsable_inscripto", "internos_modo": "tributo"}');
select public.fe_guardar_impuestos(jsonb_build_object('ids', jsonb_build_array(current_setting('prueba.ab1')::bigint, current_setting('prueba.ab2')::bigint), 'iva', '27'));
reset role;
set local role service_role;
select set_config('prueba.at', public.fe_srv_tomar(current_setting('prueba.neg_a')::uuid, (current_setting('prueba.af1')::jsonb ->> 'id')::bigint)::text, false);
select pruebas.ok(current_setting('prueba.at')::jsonb @> '{"accion": "enviar", "tipo": 6, "importe": 2815, "importes": {"neto": 2000, "iva_total": 315, "exento": 500, "iva": [{"arca_id": 4, "base": 1000, "importe": 105}, {"arca_id": 5, "base": 1000, "importe": 210}]}}',
  'aunque el producto y el negocio cambien');
select public.fe_srv_numero(current_setting('prueba.neg_a')::uuid, (current_setting('prueba.af1')::jsonb ->> 'id')::bigint, (current_setting('prueba.at')::jsonb ->> 'toma')::uuid, 1, '2027-02-06');
select pruebas.ok(public.fe_srv_resultado(current_setting('prueba.neg_a')::uuid, (current_setting('prueba.af1')::jsonb ->> 'id')::bigint, (current_setting('prueba.at')::jsonb ->> 'toma')::uuid, 'autorizado', '{"cae": "12345678901234"}') @> '{"letra": "B", "estado": "autorizado"}', 'se emite');
select pruebas.ok(public.fe_srv_alicuotas() @> '[{"arca_id": 5, "ofrecer": true}, {"arca_id": 99, "ofrecer": false}]', 'la función ve las alícuotas');
reset role;
\echo == Devuelta en parte antes de emitirla: conserva el IVA de lo que queda
set local role authenticated;
select pruebas.devolver(current_setting('prueba.av6')::bigint, 2, 1);
reset role;
select set_config('prueba.a6', (select id from public.fe_comprobantes where venta_id = current_setting('prueba.av6')::bigint)::text, false);
set local role service_role;
select set_config('prueba.at', public.fe_srv_tomar(current_setting('prueba.neg_a')::uuid, current_setting('prueba.a6')::bigint)::text, false);
reset role;
select pruebas.ok((select pruebas.cierra(detalle) and not detalle -> 'iva' @> '[{"pct": 27}]' and jsonb_array_length(detalle -> 'items') = 2 and importe = detalle -> 'importe' from (select detalle, to_jsonb(importe) as importe from public.fe_comprobantes where id = current_setting('prueba.a6')::bigint) x), 'cierra por lo que quedó, con el IVA de antes');

\echo == Cambió la condición del negocio
set local role authenticated;
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true}');
reset role;
select set_config('prueba.a2', (select id from public.fe_comprobantes where venta_id = current_setting('prueba.av2')::bigint)::text, false);
set local role service_role;
select pruebas.ok(public.fe_srv_tomar(current_setting('prueba.neg_a')::uuid, current_setting('prueba.a2')::bigint) ->> 'accion' = 'listo', 'una A pendiente no sale de un monotributista');
reset role;
select pruebas.ok((select estado = 'rechazado' and error ~ 'condición' from public.fe_comprobantes where id = current_setting('prueba.a2')::bigint), 'y dice por qué');
set local role authenticated;
select pruebas.ok(public.fe_pedir(current_setting('prueba.ak2')::uuid, '{}') @> '{"tipo": 11, "letra": "C", "estado": "pendiente"}', 'al volver a pedirla sale C');
select pruebas.ok(not (public.fe_pedir(current_setting('prueba.ak2')::uuid, '{}') -> 'detalle') ? 'neto', 'sin IVA');
select pruebas.falla($$select public.fe_letra(1)$$, 'permission denied', 'las internas no se llaman');
reset role;

\echo == Todas las pruebas de Factura A y B dieron bien
