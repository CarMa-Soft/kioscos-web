-- =====================================================================
-- Pruebas: factura electrónica, etapa 4 (nota de crédito C). Sigue a 91_fe_factura_c: negocio A (Ana, dueña; Eva, empleada)
-- con la factura prendida. Siempre tiene que dar: facturado − acreditado = lo que queda de la venta.
-- =====================================================================
grant usage on schema pruebas to service_role;
grant execute on all functions in schema pruebas to service_role;

-- Emite como la función arca (con un CAE de mentira). Devuelve el importe. Se llama como dueño de la base.
create function pruebas.emitir(p_id bigint) returns numeric language plpgsql as $$
declare t jsonb; n uuid := current_setting('prueba.neg_a')::uuid; v_num bigint;
begin
  t := public.fe_srv_tomar(n, p_id);
  if t ->> 'accion' <> 'enviar' then raise exception 'no se pudo tomar: %', t; end if;
  select coalesce(max(numero), 0) + 1 into v_num from public.fe_comprobantes where negocio_id = n and tipo = (t ->> 'tipo')::int;
  perform public.fe_srv_numero(n, p_id, (t ->> 'toma')::uuid, v_num, (t ->> 'hoy')::date);
  return (public.fe_srv_resultado(n, p_id, (t ->> 'toma')::uuid, 'autorizado', '{"cae": "12345678901234", "cae_vence": "2027-03-01"}') ->> 'importe')::numeric;
end $$;
-- facturado − acreditado = lo que queda
create function pruebas.cuadra_fe(p_venta bigint) returns boolean language sql as $$
  select (select importe from public.fe_comprobantes where venta_id = p_venta and tipo = 11 and estado = 'autorizado')
    - coalesce((select sum(importe) from public.fe_comprobantes where venta_id = p_venta and tipo = 13 and estado <> 'cancelado'), 0)
    = (select case when v.anulada then 0 else v.total - public.devuelto_venta(v.id) end from public.ventas v where v.id = p_venta);
$$;
create function pruebas.devolver(p_venta bigint, p_renglon int, p_cant numeric) returns void language sql as $$
  select public.devolver_venta(p_venta, jsonb_build_array(jsonb_build_object('id', (public.venta(p_venta) -> 'items' -> p_renglon ->> 'id')::bigint, 'cantidad', p_cant, 'vuelve_stock', false)), 'Efectivo', null, null);
$$;
grant execute on function pruebas.devolver(bigint, int, numeric) to authenticated;

-- la cola que dejaron las pruebas anteriores se termina de emitir (un comprobante a la vez)
update public.fe_comprobantes set tomado_hasta = now() - interval '1 second' where estado = 'enviando';
select pruebas.emitir(id) from public.fe_comprobantes where negocio_id = current_setting('prueba.neg_a')::uuid and estado = 'enviando';
select pruebas.emitir(id) from public.fe_comprobantes where negocio_id = current_setting('prueba.neg_a')::uuid and estado = 'pendiente';

\echo == Una venta facturada, con descuento
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select set_config('prueba.nk1', gen_random_uuid()::text, false), set_config('prueba.nk2', gen_random_uuid()::text, false), set_config('prueba.nk3', gen_random_uuid()::text, false), set_config('prueba.nk4', gen_random_uuid()::text, false);
select set_config('prueba.nv1', public.registrar_venta(current_setting('prueba.nk1')::uuid, '[{"nombre": "Uno", "importe": 600}, {"nombre": "Dos", "importe": 400}]', '[{"forma": "Efectivo", "base": 900}]', p_descuento => 100) ->> 'id', false);
select set_config('prueba.nf1', public.fe_pedir(current_setting('prueba.nk1')::uuid, '{"doc_tipo": 80, "doc_nro": "27000000006", "condicion_iva": 6, "nombre": "Cliente SRL", "domicilio": "Calle 1"}') ->> 'id', false);
select pruebas.ok(public.fe_revisar_notas() = '[]', 'sin devoluciones no hay notas');
select pruebas.devolver(current_setting('prueba.nv1')::bigint, 1, 1);
select pruebas.ok(public.fe_revisar_notas() = '[]', 'con la factura sin emitir, tampoco');
reset role;
select pruebas.ok(pruebas.emitir(current_setting('prueba.nf1')::bigint) = 540, 'la factura sale por lo que quedaba');
set local role authenticated;
select pruebas.ok(public.fe_revisar_notas() = '[]', 'lo devuelto antes de facturar no se acredita');
reset role;
select pruebas.ok(pruebas.cuadra_fe(current_setting('prueba.nv1')::bigint), 'cuadra');

\echo == Devolución parcial, después de facturar
set local role authenticated;
select set_config('prueba.nv2', public.registrar_venta(current_setting('prueba.nk2')::uuid, '[{"nombre": "Uno", "importe": 600}, {"nombre": "Dos", "importe": 400}]', '[{"forma": "Efectivo", "base": 900}]', p_descuento => 100) ->> 'id', false);
select set_config('prueba.nf2', public.fe_pedir(current_setting('prueba.nk2')::uuid, '{"doc_tipo": 80, "doc_nro": "27000000006", "condicion_iva": 6, "nombre": "Cliente SRL", "domicilio": "Calle 1"}') ->> 'id', false);
reset role;
select pruebas.emitir(current_setting('prueba.nf2')::bigint);
set local role authenticated;
select pruebas.devolver(current_setting('prueba.nv2')::bigint, 1, 1);
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select set_config('prueba.nn', public.fe_revisar_notas()::text, false);
select pruebas.ok(jsonb_array_length(current_setting('prueba.nn')::jsonb) = 1 and current_setting('prueba.nn')::jsonb -> 0 @> '{"tipo": 13, "estado": "pendiente", "importe": 360, "doc_tipo": 80, "doc_nro": "27000000006", "condicion_iva": 6, "receptor": "Cliente SRL"}',
  'una nota por lo devuelto, con el mismo receptor (la puede revisar el empleado)');
select pruebas.ok(current_setting('prueba.nn')::jsonb -> 0 -> 'detalle' @> '{"ajuste": 0, "items": [{"nombre": "Dos", "importe": 360}]}', 'con el renglón devuelto');
select pruebas.ok(public.fe_revisar_notas() = '[]', 'no se repite');
select set_config('prueba.nc2', current_setting('prueba.nn')::jsonb -> 0 ->> 'id', false);
reset role;
set local role service_role;
select set_config('prueba.nt', public.fe_srv_tomar(current_setting('prueba.neg_a')::uuid, current_setting('prueba.nc2')::bigint)::text, false);
select pruebas.ok(current_setting('prueba.nt')::jsonb @> '{"accion": "enviar", "tipo": 13, "importe": 360, "asociado": {"tipo": 11, "punto_venta": 3, "cuit": "20123456786"}}'
  and current_setting('prueba.nt')::jsonb -> 'asociado' ->> 'numero' is not null and current_setting('prueba.nt')::jsonb -> 'asociado' ->> 'fecha' is not null, 'se emite asociada a la factura');
select public.fe_srv_numero(current_setting('prueba.neg_a')::uuid, current_setting('prueba.nc2')::bigint, (current_setting('prueba.nt')::jsonb ->> 'toma')::uuid, 1, '2027-02-05');
select public.fe_srv_resultado(current_setting('prueba.neg_a')::uuid, current_setting('prueba.nc2')::bigint, (current_setting('prueba.nt')::jsonb ->> 'toma')::uuid, 'rechazado', '{"error": "No (10040)"}');
reset role;

\echo == Rechazada: no se crea otra, se reintenta la misma
set local role authenticated;
select pruebas.ok(public.fe_revisar_notas() = '[]', 'una rechazada no genera otra');
select pruebas.ok(public.fe_de_venta(current_setting('prueba.nv2')::bigint) @> '{"tipo": 11, "estado": "autorizado", "notas": [{"tipo": 13, "estado": "rechazado", "error": "No (10040)"}]}', 'la venta muestra la factura y su nota');
select pruebas.ok(public.fe_reintentar_nota(current_setting('prueba.nc2')::bigint) @> '{"estado": "pendiente", "error": null}', 'se reintenta');
select pruebas.falla(format('select public.fe_reintentar_nota(%s)', current_setting('prueba.nc2')), 'no está rechazada', 'solo si está rechazada');
select pruebas.falla(format('select public.fe_reintentar_nota(%s)', current_setting('prueba.nf2')), 'no está rechazada', 'y solo una nota');
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select pruebas.falla(format('select public.fe_reintentar_nota(%s)', current_setting('prueba.nc2')), '.', 'otro negocio no la toca');
select pruebas.ok(public.fe_de_venta(current_setting('prueba.nv2')::bigint) is null, 'ni la ve');
reset role;
select pruebas.ok(pruebas.emitir(current_setting('prueba.nc2')::bigint) = 360, 'se emite');
select pruebas.ok(pruebas.cuadra_fe(current_setting('prueba.nv2')::bigint), 'cuadra');

\echo == Y después se anula: otra nota por lo que quedaba
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select public.anular_venta(current_setting('prueba.nv2')::bigint, null);
select set_config('prueba.nn', public.fe_revisar_notas()::text, false);
select pruebas.ok(current_setting('prueba.nn')::jsonb -> 0 @> '{"tipo": 13, "importe": 540}' and current_setting('prueba.nn')::jsonb -> 0 -> 'detalle' @> '{"ajuste": -60, "items": [{"nombre": "Uno", "importe": 600}]}',
  'por el resto, con los renglones que quedaban');
reset role;
select pruebas.emitir((current_setting('prueba.nn')::jsonb -> 0 ->> 'id')::bigint);
select pruebas.ok(pruebas.cuadra_fe(current_setting('prueba.nv2')::bigint), 'cuadra en cero');
select pruebas.ok((select count(*) = 1 from public.fe_comprobantes where venta_id = current_setting('prueba.nv2')::bigint and tipo = 11), 'una sola factura');
set local role authenticated;
select pruebas.ok(public.fe_revisar_notas() = '[]', 'no queda nada por acreditar');

\echo == Se devuelve mientras la factura se está emitiendo
select set_config('prueba.nv3', public.registrar_venta(current_setting('prueba.nk3')::uuid, '[{"nombre": "Uno", "importe": 300}, {"nombre": "Dos", "importe": 200}]', '[{"forma": "Efectivo", "base": 500}]') ->> 'id', false);
select set_config('prueba.nf3', public.fe_pedir(current_setting('prueba.nk3')::uuid, '{}') ->> 'id', false);
reset role;
select set_config('prueba.nt', public.fe_srv_tomar(current_setting('prueba.neg_a')::uuid, current_setting('prueba.nf3')::bigint)::text, false);
set local role authenticated;
select pruebas.devolver(current_setting('prueba.nv3')::bigint, 0, 1);
select pruebas.ok(public.fe_revisar_notas() = '[]', 'todavía no se sabe si la factura sale');
reset role;
select public.fe_srv_numero(current_setting('prueba.neg_a')::uuid, current_setting('prueba.nf3')::bigint, (current_setting('prueba.nt')::jsonb ->> 'toma')::uuid, 9001, '2027-02-05');
select public.fe_srv_resultado(current_setting('prueba.neg_a')::uuid, current_setting('prueba.nf3')::bigint, (current_setting('prueba.nt')::jsonb ->> 'toma')::uuid, 'autorizado', '{"cae": "12345678901234"}');
set local role authenticated;
select set_config('prueba.nn', public.fe_revisar_notas()::text, false);
select pruebas.ok(current_setting('prueba.nn')::jsonb -> 0 @> '{"importe": 300, "detalle": {"items": [{"nombre": "Uno"}]}}', 'al autorizarse, se acredita lo devuelto');
reset role;
select pruebas.ok(pruebas.cuadra_fe(current_setting('prueba.nv3')::bigint), 'cuadra');

\echo == El negocio cambió de CUIT, o apagó la factura
set local role authenticated;
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true, "cuit": "27-00000000-6"}');
reset role;
set local role service_role;
select pruebas.ok(public.fe_srv_tomar(current_setting('prueba.neg_a')::uuid, (current_setting('prueba.nn')::jsonb -> 0 ->> 'id')::bigint) ->> 'accion' = 'listo', 'con otro CUIT no se emite');
reset role;
select pruebas.ok((select estado = 'rechazado' and error ~ 'otro CUIT' from public.fe_comprobantes where id = (current_setting('prueba.nn')::jsonb -> 0 ->> 'id')::bigint), 'y dice por qué');
set local role authenticated;
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": false}');
select set_config('prueba.nv4', pruebas.venta_libre(current_setting('prueba.nk4')::uuid, 50)::text, false);
select public.anular_venta(current_setting('prueba.nv4')::bigint, null);
select pruebas.falla($$select public.fe_revisar_notas()$$, 'no está activada', 'apagada no revisa; anular y devolver siguen igual');
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true}');
select pruebas.ok(public.fe_revisar_notas() = '[]', 'una venta sin factura no tiene nada que acreditar');

\echo == Permisos
select pruebas.falla($$select public.fe_acreditar(1, 1)$$, 'permission denied', 'las internas no se llaman: fe_acreditar');
select pruebas.falla($$select public.fe_falta_acreditar(null)$$, 'permission denied', 'fe_falta_acreditar');
reset role;
select pruebas.falla(format($$insert into public.fe_comprobantes (negocio_id, venta_id, usuario_id, tipo, importe, detalle, doc_tipo, doc_nro, condicion_iva) values ('%s', %s, %s, 13, 1, '{}', 99, '0', 5)$$,
  current_setting('prueba.neg_a'), current_setting('prueba.nv4'), current_setting('prueba.ana')), 'fe_comprobantes_nota', 'una nota siempre tiene su factura');
select pruebas.ok(not exists (select 1 from pg_trigger t where not t.tgisinternal and t.tgname like 'fe%'), 'sigue sin haber disparadores');
set local role anon;
select pruebas.como(null);
select pruebas.falla($$select public.fe_revisar_notas()$$, 'permission denied', 'sin sesión, nada');
reset role;

\echo == Todas las pruebas de notas de crédito dieron bien
