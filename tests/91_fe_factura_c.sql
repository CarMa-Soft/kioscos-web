-- =====================================================================
-- Pruebas: factura electrónica, etapa 2 (Factura C de una venta). Sigue a 90_fe_config: negocio A (Ana, dueña; Eva,
-- empleada) con sus datos fiscales y un certificado de mentira; negocio B (Beto). CUIT y documentos inventados.
-- =====================================================================
grant usage on schema pruebas to service_role;
grant execute on all functions in schema pruebas to service_role;

-- Una venta por renglones libres ("Varios") del usuario actual: devuelve su id. Abre la caja si hace falta.
create function pruebas.venta_libre(p_clave uuid, p_importe numeric) returns bigint language plpgsql as $$
begin
  if jsonb_typeof(public.estado_caja() -> 'turno') = 'null' then perform public.abrir_turno(0); end if;
  return (public.registrar_venta(p_clave, jsonb_build_array(jsonb_build_object('nombre', 'Cosa', 'importe', p_importe)),
    jsonb_build_array(jsonb_build_object('forma', 'Efectivo', 'base', p_importe))) ->> 'id')::bigint;
end $$;
grant execute on function pruebas.venta_libre(uuid, numeric) to authenticated;

update public.config set valor = 'true' where clave = 'varios' and negocio_id = current_setting('prueba.neg_a')::uuid;
select set_config('prueba.fc1', 'f1000000-0000-4000-8000-000000000001', false), set_config('prueba.fc2', 'f1000000-0000-4000-8000-000000000002', false),
  set_config('prueba.fc3', 'f1000000-0000-4000-8000-000000000003', false), set_config('prueba.fc4', 'f1000000-0000-4000-8000-000000000004', false);

\echo == Sin el módulo, o apagada
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select set_config('prueba.fv1', pruebas.venta_libre(current_setting('prueba.fc1')::uuid, 1500.50)::text, false);
select pruebas.ok(public.fe_estado() = '{"activa": false}', 'sin el módulo, Vender no muestra nada');
select pruebas.falla(format($$select public.fe_pedir('%s', '{}')$$, current_setting('prueba.fc1')), 'no tiene el módulo', 'ni se puede pedir');
select pruebas.ok(public.fe_de_venta(current_setting('prueba.fv1')::bigint) is null and public.fe_pendientes() = '[]', 'la venta no tiene factura');
reset role;
select pruebas.ok((select count(*) = 0 from public.fe_comprobantes), 'vender sin factura no encola nada');
select pruebas.ok(not exists (select 1 from pg_trigger t where not t.tgisinternal and t.tgrelid in ('public.ventas'::regclass, 'public.venta_items'::regclass, 'public.devoluciones'::regclass)
  and t.tgname like 'fe%'), 'no hay disparadores nuevos en ventas ni devoluciones');
select public.admin_modulos(current_setting('prueba.neg_a')::uuid, (select modulos || '{factura_electronica}' from public.negocios where id = current_setting('prueba.neg_a')::uuid));
set local role authenticated;
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": false}');
select pruebas.ok(public.fe_estado() = '{"activa": false}', 'con el módulo pero apagada, tampoco');
select pruebas.falla(format($$select public.fe_pedir('%s', '{}')$$, current_setting('prueba.fc1')), 'no está activada', 'ni se puede pedir apagada');
select pruebas.falla($$select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true, "condicion_iva": "responsable_inscripto"}')$$, 'impuestos internos', 'un responsable inscripto tiene que elegir cómo van los internos');
select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true}');
select pruebas.ok(public.fe_estado() @> '{"activa": true, "letra": "C", "modo": "forma", "formas_factura": ["Tarjeta", "Transferencia"], "tope": 10000000}', 'prendida');

\echo == Permisos
select pruebas.falla($$select * from public.fe_comprobantes$$, 'permission denied', 'fe_comprobantes no se lee directo');
select pruebas.falla($$select * from public.fe_parametros$$, 'permission denied', 'fe_parametros');
select pruebas.falla($$select public.fe_srv_tomar(public.mi_negocio(), 1)$$, 'permission denied', 'fe_srv_tomar es de la función arca');
select pruebas.falla($$select public.fe_srv_resultado(public.mi_negocio(), 1, gen_random_uuid(), 'autorizado', '{}')$$, 'permission denied', 'fe_srv_resultado');
select pruebas.falla($$select public.fe_comprobante_json(1)$$, 'permission denied', 'las internas no se llaman');
select pruebas.falla($$select public.fe_detalle(1)$$, 'permission denied', 'fe_detalle');

\echo == Pedir la factura
select pruebas.ok(public.fe_pedir(gen_random_uuid(), '{}') = '{"estado": "sin_venta"}', 'una venta que todavía no subió');
select pruebas.falla(format($$select public.fe_pedir('%s', '{"doc_tipo": 96, "doc_nro": "123"}')$$, current_setting('prueba.fc1')), '7 u 8', 'DNI mal');
select pruebas.falla(format($$select public.fe_pedir('%s', '{"doc_tipo": 80, "doc_nro": "20-12345678-0", "condicion_iva": 1}')$$, current_setting('prueba.fc1')), 'no es válido', 'CUIT mal');
select pruebas.falla(format($$select public.fe_pedir('%s', '{"doc_tipo": 80, "doc_nro": "20123456786", "condicion_iva": 1}')$$, current_setting('prueba.fc1')), 'no puede ser el del negocio', 'el CUIT del propio negocio');
select pruebas.falla(format($$select public.fe_pedir('%s', '{"doc_tipo": 80, "doc_nro": "27000000006", "condicion_iva": 99}')$$, current_setting('prueba.fc1')), 'condición', 'condición inventada');
select pruebas.falla(format($$select public.fe_pedir('%s', '{"doc_tipo": "x"}')$$, current_setting('prueba.fc1')), 'no son válidos', 'tipo de documento inventado');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select set_config('prueba.f1', public.fe_pedir(current_setting('prueba.fc1')::uuid, '{"doc_tipo": 99, "doc_nro": "123", "condicion_iva": 1, "nombre": "X"}') ->> 'id', false);
select pruebas.ok(public.fe_de_venta(current_setting('prueba.fv1')::bigint) @> '{"estado": "pendiente", "importe": 1500.50, "doc_tipo": 99, "doc_nro": "0", "condicion_iva": 5, "receptor": "", "letra": "C", "tipo": 11}',
  'el empleado la pide; a consumidor final, sin datos');
select pruebas.ok(public.fe_pedir(current_setting('prueba.fc1')::uuid, '{}') ->> 'id' = current_setting('prueba.f1')
  and public.fe_pedir_venta(current_setting('prueba.fv1')::bigint, '{}') ->> 'id' = current_setting('prueba.f1'), 'pedirla dos veces es la misma');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select set_config('prueba.fv2', pruebas.venta_libre(current_setting('prueba.fc2')::uuid, 10000000)::text, false);
select pruebas.falla(format($$select public.fe_pedir('%s', '{}')$$, current_setting('prueba.fc2')), 'identificar al cliente', 'desde el tope hay que identificar');
select set_config('prueba.f2', public.fe_pedir(current_setting('prueba.fc2')::uuid, '{"doc_tipo": 96, "doc_nro": "12.345.678", "condicion_iva": 1, "nombre": "Juana"}') ->> 'id', false);
select pruebas.ok(public.fe_de_venta(current_setting('prueba.fv2')::bigint) @> '{"doc_tipo": 96, "doc_nro": "12345678", "condicion_iva": 5, "receptor": "Juana"}', 'con DNI es consumidor final');

\echo == Otro negocio
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select pruebas.ok(public.fe_de_venta(current_setting('prueba.fv1')::bigint) is null and public.fe_pendientes() = '[]', 'B no ve las facturas de A');
select pruebas.falla(format($$select public.fe_pedir_venta(%s, '{}')$$, current_setting('prueba.fv1')), '.', 'ni puede pedirlas');
reset role;
select pruebas.ok(not public.fe_emite(current_setting('prueba.neg_b')::uuid), 'B no está activado');
set local role service_role;
select pruebas.falla(format($$select public.fe_srv_tomar('%s', %s)$$, current_setting('prueba.neg_b'), current_setting('prueba.f1')), 'no encontrado', 'no se toma el de otro negocio');
select pruebas.ok(public.fe_srv_comprobante(current_setting('prueba.neg_b')::uuid, current_setting('prueba.f1')::bigint) is null, 'ni se ve');

\echo == Emitir: uno a la vez, con el número guardado antes
select set_config('prueba.na', current_setting('prueba.neg_a'), false);
select set_config('prueba.t1', public.fe_srv_tomar(current_setting('prueba.na')::uuid, current_setting('prueba.f1')::bigint)::text, false);
select pruebas.ok(current_setting('prueba.t1')::jsonb @> '{"accion": "enviar", "punto_venta": 3, "tipo": 11, "importe": 1500.50, "cuit": "20123456786"}', 'se toma para enviar');
select pruebas.ok(public.fe_srv_tomar(current_setting('prueba.na')::uuid, current_setting('prueba.f1')::bigint) ->> 'accion' = 'esperar', 'otro intento del mismo espera');
select pruebas.ok(public.fe_srv_tomar(current_setting('prueba.na')::uuid, current_setting('prueba.f2')::bigint) ->> 'accion' = 'esperar', 'y otro comprobante del mismo punto de venta también');
select pruebas.falla(format($$select public.fe_srv_numero('%s', %s, gen_random_uuid(), 1, current_date)$$, current_setting('prueba.na'), current_setting('prueba.f1')), 'Otro intento', 'sin la marca del intento no se guarda');
select public.fe_srv_numero(current_setting('prueba.na')::uuid, current_setting('prueba.f1')::bigint, (current_setting('prueba.t1')::jsonb ->> 'toma')::uuid, 1, '2027-02-01');
reset role;
\echo == Se cortó: se retoma y se recupera por su número
update public.fe_comprobantes set tomado_hasta = now() - interval '1 second' where id = current_setting('prueba.f1')::bigint;
set local role service_role;
select pruebas.ok(public.fe_srv_tomar(current_setting('prueba.na')::uuid, current_setting('prueba.f2')::bigint) @> jsonb_build_object('accion', 'otro', 'id', current_setting('prueba.f1')::bigint), 'antes de emitir otro hay que resolver el que quedó');
select set_config('prueba.t1b', public.fe_srv_tomar(current_setting('prueba.na')::uuid, current_setting('prueba.f1')::bigint)::text, false);
select pruebas.ok(current_setting('prueba.t1b')::jsonb @> '{"accion": "recuperar", "numero": 1, "fecha": "2027-02-01"}', 'se recupera con el número que tenía');
select pruebas.falla(format($$select public.fe_srv_resultado('%s', %s, '%s', 'pendiente', '{}')$$, current_setting('prueba.na'), current_setting('prueba.f1'), current_setting('prueba.t1')::jsonb ->> 'toma'),
  'Otro intento', 'lo que diga el intento viejo ya no cuenta');
select pruebas.ok(public.fe_srv_resultado(current_setting('prueba.na')::uuid, current_setting('prueba.f1')::bigint, (current_setting('prueba.t1b')::jsonb ->> 'toma')::uuid, 'enviando', '{"error": "ARCA no respondió"}')
  @> '{"estado": "enviando", "numero": 1, "error": "ARCA no respondió"}', 'si no se sabe, sigue en enviando con su número');
reset role;
update public.fe_comprobantes set tomado_hasta = now() - interval '1 second' where id = current_setting('prueba.f1')::bigint;
set local role service_role;
select set_config('prueba.t1c', public.fe_srv_tomar(current_setting('prueba.na')::uuid, current_setting('prueba.f1')::bigint)::text, false);
select pruebas.falla(format($$select public.fe_srv_resultado('%s', %s, '%s', 'autorizado', '{}')$$, current_setting('prueba.na'), current_setting('prueba.f1'), current_setting('prueba.t1c')::jsonb ->> 'toma'),
  'check', 'no queda autorizada sin CAE');
select pruebas.ok(public.fe_srv_resultado(current_setting('prueba.na')::uuid, current_setting('prueba.f1')::bigint, (current_setting('prueba.t1c')::jsonb ->> 'toma')::uuid, 'autorizado',
  '{"cae": "12345678901234", "cae_vence": "2027-02-11", "observaciones": "obs"}') @> '{"estado": "autorizado", "cae": "12345678901234", "numero": 1, "cae_vence": "2027-02-11", "observaciones": "obs", "error": null}', 'autorizada');
select pruebas.ok(public.fe_srv_tomar(current_setting('prueba.na')::uuid, current_setting('prueba.f1')::bigint) ->> 'accion' = 'listo', 'no se vuelve a emitir');
reset role;
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select pruebas.ok(public.fe_pedir(current_setting('prueba.fc1')::uuid, '{}') @> '{"estado": "autorizado", "numero": 1}' and public.fe_de_venta(current_setting('prueba.fv1')::bigint) -> 'emisor' ->> 'razon_social' = 'Almacén de prueba',
  'pedirla de nuevo devuelve la misma, con los datos del emisor');
reset role;

\echo == Rechazada: se corrige y se vuelve a pedir
set local role service_role;
select set_config('prueba.t2', public.fe_srv_tomar(current_setting('prueba.na')::uuid, current_setting('prueba.f2')::bigint)::text, false);
select public.fe_srv_numero(current_setting('prueba.na')::uuid, current_setting('prueba.f2')::bigint, (current_setting('prueba.t2')::jsonb ->> 'toma')::uuid, 2, '2027-02-01');
select pruebas.ok(public.fe_srv_resultado(current_setting('prueba.na')::uuid, current_setting('prueba.f2')::bigint, (current_setting('prueba.t2')::jsonb ->> 'toma')::uuid, 'rechazado', '{"error": "No (10015)"}')
  @> '{"estado": "rechazado", "numero": null, "error": "No (10015)"}', 'rechazada: suelta el número');
reset role;
set local role authenticated;
select pruebas.ok(jsonb_array_length(public.fe_pendientes()) = 1, 'aparece para corregir');
select pruebas.ok(public.fe_pedir(current_setting('prueba.fc2')::uuid, '{"doc_tipo": 80, "doc_nro": "27-00000000-6", "condicion_iva": 1, "nombre": "Otra SA"}') @> jsonb_build_object('id', current_setting('prueba.f2')::bigint, 'estado', 'pendiente', 'doc_nro', '27000000006', 'error', null),
  'se pide de nuevo, la misma, con otros datos');
reset role;

\echo == La venta cambió antes de emitir
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select set_config('prueba.fv3', pruebas.venta_libre(current_setting('prueba.fc3')::uuid, 700)::text, false);
select set_config('prueba.f3', public.fe_pedir(current_setting('prueba.fc3')::uuid, '{}') ->> 'id', false);
select public.anular_venta(current_setting('prueba.fv3')::bigint, null);
select pruebas.ok(jsonb_array_length(public.fe_pendientes()) = 2, 'todavía en la cola');
reset role;
set local role service_role;
select pruebas.ok(public.fe_srv_tomar(current_setting('prueba.na')::uuid, current_setting('prueba.f3')::bigint) ->> 'accion' = 'listo', 'una venta anulada no se emite');
reset role;
select pruebas.ok((select estado = 'cancelado' from public.fe_comprobantes where id = current_setting('prueba.f3')::bigint), 'queda cancelada');
set local role authenticated;
select pruebas.falla(format($$select public.fe_pedir('%s', '{}')$$, current_setting('prueba.fc3')), 'anulada', 'ni se puede volver a pedir');
-- devolución parcial de una venta con dos renglones y un descuento
select set_config('prueba.fv4', public.registrar_venta(current_setting('prueba.fc4')::uuid, '[{"nombre": "Uno", "importe": 600}, {"nombre": "Dos", "importe": 400}]',
  '[{"forma": "Efectivo", "base": 900}]', p_descuento => 100) ->> 'id', false);
select set_config('prueba.f4', public.fe_pedir(current_setting('prueba.fc4')::uuid, '{}') ->> 'id', false);
select pruebas.ok(public.fe_de_venta(current_setting('prueba.fv4')::bigint) @> '{"importe": 900, "detalle": {"ajuste": -100}}', 'el descuento va como ajuste');
select public.devolver_venta(current_setting('prueba.fv4')::bigint,
  jsonb_build_array(jsonb_build_object('id', (public.venta(current_setting('prueba.fv4')::bigint) -> 'items' -> 1 ->> 'id')::bigint, 'cantidad', 1, 'vuelve_stock', false)), 'Efectivo', null, null);
reset role;
set local role service_role;
select pruebas.ok(public.fe_srv_tomar(current_setting('prueba.na')::uuid, current_setting('prueba.f4')::bigint) @> '{"accion": "enviar", "importe": 540}', 'se emite por lo que quedó');
reset role;
select pruebas.ok((select jsonb_array_length(detalle -> 'items') = 1 and (detalle ->> 'ajuste')::numeric = -60 from public.fe_comprobantes where id = current_setting('prueba.f4')::bigint), 'con los renglones que quedaron');

\echo == Datos fiscales del cliente
set local role authenticated;
select set_config('prueba.fcli', public.guardar_cliente('{"nombre": "Cliente FE"}') ->> 'id', false);
select pruebas.ok(public.fe_cliente(current_setting('prueba.fcli')::bigint) is null, 'un cliente sin documento');
select public.guardar_cliente(jsonb_build_object('id', current_setting('prueba.fcli'), 'nombre', 'Cliente FE', 'documento', '27-00000000-6', 'condicion_iva', 6, 'direccion', 'Calle 1', 'localidad', 'Pueblo'));
select pruebas.ok(public.fe_cliente(current_setting('prueba.fcli')::bigint) = '{"doc_tipo": 80, "doc_nro": "27000000006", "condicion_iva": 6, "nombre": "Cliente FE", "domicilio": "Calle 1, Pueblo"}', 'los datos salen de su ficha');
select set_config('prueba.fc5', gen_random_uuid()::text, false);
select public.registrar_venta(current_setting('prueba.fc5')::uuid, '[{"nombre": "Uno", "importe": 100}]', '[{"forma": "Efectivo", "base": 100}]', p_cliente_id => current_setting('prueba.fcli')::bigint);
select public.fe_pedir(current_setting('prueba.fc5')::uuid, '{"doc_tipo": 96, "doc_nro": "12345678", "nombre": "Otro nombre", "domicilio": "Otra calle", "guardar": true}');
select pruebas.ok(public.fe_cliente(current_setting('prueba.fcli')::bigint) @> '{"doc_tipo": 80, "doc_nro": "27000000006", "nombre": "Cliente FE", "domicilio": "Calle 1, Pueblo"}', 'facturar con otros datos no cambia la ficha');
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select pruebas.falla(format('select public.fe_cliente(%s)', current_setting('prueba.fcli')), '.', 'B no los ve');
reset role;
set local role anon;
select pruebas.como(null);
select pruebas.falla($$select public.fe_estado()$$, 'permission denied', 'sin sesión, nada');
select pruebas.falla($$select public.fe_pedir(gen_random_uuid(), '{}')$$, 'permission denied', 'ni pedir');
reset role;

\echo == Todas las pruebas de Factura C dieron bien
