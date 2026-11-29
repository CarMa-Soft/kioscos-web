-- =====================================================================
-- Pruebas: factura electrónica, etapa 1 (configuración, certificado y ticket de acceso). Negocio A (Ana, dueña; Eva,
-- empleada) con el módulo; negocio B (Beto, dueño) sin el módulo y después con él. CUIT inventados.
-- =====================================================================
grant usage on schema pruebas to service_role;
grant execute on all functions in schema pruebas to service_role;
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1');
select set_config('prueba.fe_ana', public.iniciar_usuario(current_setting('prueba.ana')::bigint, '1111') ->> 'token', false);
select set_config('prueba.fe_eva', public.iniciar_usuario(current_setting('prueba.eva')::bigint, '5555') ->> 'token', false);
select pruebas.como('b0000000-0000-4000-8000-0000000000c2');
select set_config('prueba.fe_beto', public.iniciar_usuario(current_setting('prueba.beto')::bigint, '2222') ->> 'token', false);

\echo == Sin el módulo no existe para nadie
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(not (public.datos_inicio() -> 'negocio' -> 'modulos') ? 'factura_electronica', 'ningún negocio lo trae de entrada');
select pruebas.falla($$select public.fe_configuracion()$$, 'no tiene el módulo', 'sin el módulo no se ve la configuración');
select pruebas.falla($$select public.fe_guardar_config('{"razon_social": "X"}')$$, 'no tiene el módulo', 'ni se guarda');
select pruebas.falla($$select public.fe_permiso()$$, 'no tiene el módulo', 'ni se puede usar la función arca');
reset role;
select pruebas.ok((select count(*) = 0 from public.fe_config), 'no hay configuración de ningún negocio');
select pruebas.ok(not exists (select 1 from public.negocios where 'factura_electronica' = any (modulos)), 'la migración no se lo puso a nadie');
select public.admin_modulos(current_setting('prueba.neg_a')::uuid, (select modulos || '{factura_electronica}' from public.negocios where id = current_setting('prueba.neg_a')::uuid));

\echo == Permisos
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_eva'));
select pruebas.falla($$select public.fe_configuracion()$$, '.', 'el empleado no ve la configuración');
select pruebas.falla($$select public.fe_guardar_config('{}')$$, '.', 'ni la guarda');
select pruebas.falla($$select public.fe_permiso()$$, '.', 'ni usa la función arca');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.falla($$select * from public.fe_config$$, 'permission denied', 'las tablas no se leen directo: fe_config');
select pruebas.falla($$select * from public.fe_certificados$$, 'permission denied', 'fe_certificados');
select pruebas.falla($$select * from public.fe_tickets$$, 'permission denied', 'fe_tickets');
select pruebas.falla($$select public.fe_requiere_dueno()$$, 'permission denied', 'ni las funciones internas');
select pruebas.falla($$select public.fe_srv_certificado(public.mi_negocio(), 'activo')$$, 'permission denied', 'ni las de la función arca: fe_srv_certificado');
select pruebas.falla($$select public.fe_srv_ticket(public.mi_negocio(), gen_random_uuid())$$, 'permission denied', 'fe_srv_ticket');
select pruebas.falla($$select public.fe_srv_nuevo_pedido(public.mi_negocio(), 1, gen_random_uuid(), 'abc', '20123456786', 'x', 'y')$$, 'permission denied', 'fe_srv_nuevo_pedido');
reset role;
set local role anon;
select pruebas.como(null);
select pruebas.falla($$select public.fe_configuracion()$$, 'permission denied', 'sin sesión, nada');
reset role;

\echo == Datos fiscales
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(not (public.fe_configuracion() ->> 'activa')::boolean and public.fe_configuracion() ->> 'modo' = 'ticket'
  and public.fe_configuracion() ->> 'entorno' = 'homologacion', 'de fábrica: apagada, en homologación y con Ticket marcado');
select pruebas.falla($$select public.fe_guardar_config('{"cuit": "20-12345678-0"}')$$, 'no es válido', 'CUIT mal');
select pruebas.falla($$select public.fe_guardar_config('{"punto_venta": "0"}')$$, 'entre 1 y 99998', 'punto de venta 0');
select pruebas.falla($$select public.fe_guardar_config('{"punto_venta": "99999"}')$$, 'entre 1 y 99998', 'punto de venta 99999');
select pruebas.falla($$select public.fe_guardar_config('{"condicion_iva": "otra"}')$$, 'condición', 'condición inventada');
select pruebas.falla($$select public.fe_guardar_config('{"modo": "otro"}')$$, 'marcado', 'modo inventado');
select pruebas.falla($$select public.fe_guardar_config('{"inicio_actividades": "ayer"}')$$, 'fecha', 'fecha mal');
select pruebas.falla($$select public.fe_guardar_config('{"activa": true, "cuit": "20-12345678-6"}')$$, 'Para activar', 'no se activa sin los datos');
select set_config('prueba.fe_datos', '{"cuit": "20-12345678-6", "razon_social": "Almacén de prueba", "condicion_iva": "monotributo", "punto_venta": "3",
  "iibb": "123", "inicio_actividades": "2020-01-31", "domicilio": "Calle Falsa 123", "modo": "forma", "formas_factura": ["Tarjeta", "Tarjeta", "Transferencia"]}', false);
select pruebas.ok(public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb) @> '{"cuit": "20123456786", "punto_venta": 3, "activa": false,
  "inicio_actividades": "2020-01-31", "formas_factura": ["Tarjeta", "Transferencia"]}', 'guarda los datos');
select pruebas.falla($$select public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true}')$$, 'certificado vigente', 'no se activa sin certificado');
select pruebas.ok(public.fe_permiso() ->> 'negocio_id' = current_setting('prueba.neg_a') and public.fe_permiso() ->> 'cuit' = '20123456786', 'fe_permiso dice quién es');
reset role;

\echo == Solo homologación
select pruebas.falla($$update public.fe_config set entorno = 'produccion'$$, 'check', 'la base no deja pasar a producción');
select pruebas.falla(format($$insert into public.fe_tickets (negocio_id, entorno) values ('%s', 'produccion')$$, current_setting('prueba.neg_a')), 'check', 'ni guardar un ticket de producción');

\echo == Certificado (lo que hace la función arca)
set local role service_role;
select pruebas.falla($$select * from public.fe_certificados$$, 'permission denied', 'la función arca tampoco lee las tablas directo');
select public.fe_srv_nuevo_pedido(current_setting('prueba.neg_a')::uuid, current_setting('prueba.ana')::bigint, '10000000-0000-4000-8000-000000000001', 'vendalia', '20123456786', 'v1.cifrada1', 'CSR 1');
select public.fe_srv_nuevo_pedido(current_setting('prueba.neg_a')::uuid, current_setting('prueba.ana')::bigint, '10000000-0000-4000-8000-000000000002', 'vendalia', '20123456786', 'v1.cifrada2', 'CSR 2');
select pruebas.ok(public.fe_srv_certificado(current_setting('prueba.neg_a')::uuid, 'pendiente') ->> 'clave' = 'v1.cifrada2', 'un pedido nuevo reemplaza al pendiente');
select pruebas.ok(public.fe_srv_certificado(current_setting('prueba.neg_b')::uuid, 'pendiente') is null, 'el de un negocio no se ve pidiendo el de otro');
select pruebas.falla(format($$select public.fe_srv_nuevo_pedido('%s', %s, gen_random_uuid(), 'x', '20123456786', 'c', 's')$$, current_setting('prueba.neg_b'), current_setting('prueba.ana')),
  'foreign key|check', 'un pedido no queda a nombre de un usuario de otro negocio');
select pruebas.falla($$select public.fe_srv_cargar_certificado(current_setting('prueba.neg_a')::uuid, '10000000-0000-4000-8000-000000000001', 'PEM', now(), now() + interval '1 year')$$,
  'pedido de certificado cambió', 'no se carga sobre un pedido viejo');
select pruebas.falla($$select public.fe_srv_cargar_certificado(current_setting('prueba.neg_b')::uuid, '10000000-0000-4000-8000-000000000002', 'PEM', now(), now() + interval '1 year')$$,
  'pedido de certificado cambió', 'ni sobre el de otro negocio');
select public.fe_srv_cargar_certificado(current_setting('prueba.neg_a')::uuid, '10000000-0000-4000-8000-000000000002', 'PEM', now() - interval '1 day', now() + interval '1 year');
select pruebas.ok(public.fe_srv_certificado(current_setting('prueba.neg_a')::uuid, 'activo') ->> 'certificado' = 'PEM'
  and public.fe_srv_certificado(current_setting('prueba.neg_a')::uuid, 'pendiente') is null, 'queda activo');
reset role;
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(public.fe_configuracion() -> 'certificado' ->> 'alias' = 'vendalia' and public.fe_configuracion()::text !~ 'cifrada|PEM', 'la pantalla ve el certificado, nunca la clave');
select pruebas.ok((public.fe_guardar_config(current_setting('prueba.fe_datos')::jsonb || '{"activa": true}') ->> 'activa')::boolean, 'con certificado se puede activar');
reset role;

\echo == Ticket de acceso
set local role service_role;
select set_config('prueba.fe_cert', '10000000-0000-4000-8000-000000000002', false);
select pruebas.ok(public.fe_srv_ticket(current_setting('prueba.neg_a')::uuid, current_setting('prueba.fe_cert')::uuid) ->> 'estado' = 'pedir', 'el primero lo pide');
select pruebas.ok(public.fe_srv_ticket(current_setting('prueba.neg_a')::uuid, current_setting('prueba.fe_cert')::uuid) ->> 'estado' = 'esperar', 'otro a la vez espera');
select public.fe_srv_error_ticket(current_setting('prueba.neg_a')::uuid, current_setting('prueba.fe_cert')::uuid, 'ARCA no respondió');
select pruebas.ok(public.fe_srv_ticket(current_setting('prueba.neg_a')::uuid, current_setting('prueba.fe_cert')::uuid) @> '{"estado": "esperar", "error": "ARCA no respondió"}', 'después de un error, espera y dice cuál');
reset role;
update public.fe_tickets set no_antes = now() - interval '1 second';
set local role service_role;
select pruebas.ok(public.fe_srv_ticket(current_setting('prueba.neg_a')::uuid, current_setting('prueba.fe_cert')::uuid) ->> 'estado' = 'pedir', 'pasada la espera, se pide de nuevo');
select public.fe_srv_guardar_ticket(current_setting('prueba.neg_a')::uuid, current_setting('prueba.fe_cert')::uuid, 'v1.ticket', now() + interval '12 hours');
select pruebas.ok(public.fe_srv_ticket(current_setting('prueba.neg_a')::uuid, current_setting('prueba.fe_cert')::uuid) @> '{"estado": "vigente", "cifrado": "v1.ticket"}', 'el vigente se reutiliza');
select pruebas.falla($$select public.fe_srv_ticket(current_setting('prueba.neg_b')::uuid, current_setting('prueba.fe_cert')::uuid)$$, 'foreign key', 'otro negocio no usa ese certificado');
reset role;
update public.fe_tickets set vence = now() + interval '5 minutes';
set local role service_role;
select pruebas.ok(public.fe_srv_ticket(current_setting('prueba.neg_a')::uuid, current_setting('prueba.fe_cert')::uuid) ->> 'estado' = 'pedir', 'por vencer, se renueva');
select public.fe_srv_guardar_ticket(current_setting('prueba.neg_a')::uuid, current_setting('prueba.fe_cert')::uuid, 'v1.ticket2', now() + interval '12 hours');
select public.fe_srv_nuevo_pedido(current_setting('prueba.neg_a')::uuid, current_setting('prueba.ana')::bigint, '10000000-0000-4000-8000-000000000003', 'vendalia', '20123456786', 'v1.cifrada3', 'CSR 3');
select pruebas.ok(public.fe_srv_ticket(current_setting('prueba.neg_a')::uuid, current_setting('prueba.fe_cert')::uuid) ->> 'estado' = 'vigente', 'pedir otro certificado no corta el que está en uso');
select public.fe_srv_cargar_certificado(current_setting('prueba.neg_a')::uuid, '10000000-0000-4000-8000-000000000003', 'PEM 3', now(), now() + interval '1 year');
select pruebas.ok(public.fe_srv_ticket(current_setting('prueba.neg_a')::uuid, '10000000-0000-4000-8000-000000000003') ->> 'estado' = 'pedir', 'con el certificado renovado se pide otro ticket');
reset role;

\echo == Otro negocio
select public.admin_modulos(current_setting('prueba.neg_b')::uuid, (select modulos || '{factura_electronica}' from public.negocios where id = current_setting('prueba.neg_b')::uuid));
set local role authenticated;
select pruebas.como('b0000000-0000-4000-8000-0000000000c2', current_setting('prueba.fe_beto'));
select pruebas.ok(public.fe_configuracion() @> '{"activa": false, "razon_social": "", "certificado": null, "pedido": null}', 'con el módulo, B ve lo suyo vacío y nada de A');
select public.fe_guardar_config('{"razon_social": "Otro"}');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.fe_ana'));
select pruebas.ok(public.fe_configuracion() ->> 'razon_social' = 'Almacén de prueba', 'lo que guarda B no toca a A');
reset role;
select public.admin_modulos(current_setting('prueba.neg_a')::uuid, (select array_remove(modulos, 'factura_electronica') from public.negocios where id = current_setting('prueba.neg_a')::uuid));
set local role authenticated;
select pruebas.falla($$select public.fe_configuracion()$$, 'no tiene el módulo', 'al sacar el módulo, no se puede más');
reset role;

\echo == Todas las pruebas de la configuración de factura electrónica dieron bien
