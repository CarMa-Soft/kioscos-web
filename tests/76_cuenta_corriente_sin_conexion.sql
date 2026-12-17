-- =====================================================================
-- Pruebas: venta sin conexión a cuenta corriente (registrar_venta con p_sin_conexion y la forma 'Fiado'). Negocio C.
-- El cargo lleva la fecha de la venta y el límite no la frena (Vender avisó al cobrar). Usa lo de tests/07 y tests/44.
-- =====================================================================
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.abrir_turno(0) where coalesce(public.estado_caja() -> 'turno', 'null') = 'null'::jsonb;
select set_config('prueba.cs_cli', public.guardar_cliente('{"nombre": "Cliente cuenta sin conexión", "limite": "1500"}') ->> 'id', false);
select set_config('prueba.cs_prod', public.guardar_producto('{"nombre": "Yerba sin conexión", "precio": 1000}') ->> 'id', false);
select set_config('prueba.cs_fecha', (now() - interval '3 hours')::text, false);
select set_config('prueba.cs_clave', gen_random_uuid()::text, false);

\echo == Se sube una venta a cuenta corriente hecha sin conexión
-- la sube Cami (empleada); la hizo Carla. 2.000 a cuenta: pasa el límite de 1.500, pero la mercadería ya se llevó
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select set_config('prueba.cs_v', public.registrar_venta(current_setting('prueba.cs_clave')::uuid,
  format('[{"producto_id": %s, "cantidad": 2, "precio": 1000, "lista": 1000}]', current_setting('prueba.cs_prod'))::jsonb,
  '[{"forma": "Fiado", "base": 2000}]', p_cliente_id => current_setting('prueba.cs_cli')::bigint,
  p_sin_conexion => format('{"fecha": "%s", "usuario_id": %s}', current_setting('prueba.cs_fecha'), current_setting('prueba.carla'))::jsonb)::text, false);
select pruebas.ok((current_setting('prueba.cs_v')::jsonb ->> 'total')::numeric = 2000, 'se registra aunque pase el límite');
reset role;
select pruebas.ok((select sin_conexion and fecha = current_setting('prueba.cs_fecha')::timestamptz from public.ventas
  where clave = current_setting('prueba.cs_clave')::uuid), 'marcada sin conexión, con su fecha');
select pruebas.ok((select c.tipo = 'cargo' and c.monto = 2000 and c.fecha = current_setting('prueba.cs_fecha')::timestamptz
  from public.cc c join public.ventas v on v.id = c.venta_id where v.clave = current_setting('prueba.cs_clave')::uuid),
  'el cargo en la cuenta, con la fecha de la venta (no la de cuando se subió)');
select pruebas.ok(public.saldo_cliente(current_setting('prueba.cs_cli')::bigint) = 2000, 'el cliente debe los 2.000');
select pruebas.ok(not exists (select 1 from public.caja c join public.ventas v on v.id = c.venta_id where v.clave = current_setting('prueba.cs_clave')::uuid),
  'a cuenta corriente no entra a la caja');

\echo == Subirla otra vez no la carga dos veces
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.ok((public.registrar_venta(current_setting('prueba.cs_clave')::uuid,
  format('[{"producto_id": %s, "cantidad": 2, "precio": 1000, "lista": 1000}]', current_setting('prueba.cs_prod'))::jsonb,
  '[{"forma": "Fiado", "base": 2000}]', p_cliente_id => current_setting('prueba.cs_cli')::bigint,
  p_sin_conexion => format('{"fecha": "%s"}', current_setting('prueba.cs_fecha'))::jsonb) ->> 'repetida')::boolean, 'da la misma (repetida)');
reset role;
select pruebas.ok(public.saldo_cliente(current_setting('prueba.cs_cli')::bigint) = 2000, 'el saldo no cambia');

\echo == Sin conexión, con una parte para entregar después
-- vendió 5 Galletitas: se llevó 2 (las que había según la PC) y 3 quedan a nombre de "Rosa"
reset role;
update public.productos set stock = 2 where id = current_setting('prueba.cs_prod')::bigint;
select set_config('prueba.cs_clave2', gen_random_uuid()::text, false);
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select set_config('prueba.cs_v2', public.registrar_venta(current_setting('prueba.cs_clave2')::uuid,
  format('[{"producto_id": %s, "cantidad": 5, "precio": 1000, "lista": 1000, "pendiente": 3}]', current_setting('prueba.cs_prod'))::jsonb,
  '[{"forma": "Efectivo", "base": 5000}]', p_entrega => '{"nombre": "Rosa", "telefono": "1170"}',
  p_sin_conexion => format('{"fecha": "%s", "usuario_id": %s}', current_setting('prueba.cs_fecha'), current_setting('prueba.carla'))::jsonb)::text, false);
select pruebas.ok((current_setting('prueba.cs_v2')::jsonb ->> 'total')::numeric = 5000, 'se cobra todo');
reset role;
select pruebas.ok((select stock = 0 from public.productos where id = current_setting('prueba.cs_prod')::bigint), 'del stock salen solo las 2 que se llevó');
select pruebas.ok((select e.cantidad = 3 and e.a_nombre = 'Rosa' and e.telefono = '1170' and e.creado = current_setting('prueba.cs_fecha')::timestamptz
  from public.entregas_pendientes e join public.ventas v on v.id = e.venta_id where v.clave = current_setting('prueba.cs_clave2')::uuid),
  'quedan 3 para entregar a Rosa, con la fecha de la venta');
select pruebas.ok(public.comprometido(current_setting('prueba.cs_prod')::bigint) = 3, 'cuentan como comprometidas (Pedidos las tiene en cuenta)');

\echo == Lo que sigue igual
-- Carla (abrió el turno), así el error es el de la cuenta corriente y no el del turno
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.falla(format($$select public.registrar_venta(gen_random_uuid(), '[{"producto_id": %s, "cantidad": 1, "precio": 1000, "lista": 1000}]',
  '[{"forma": "Fiado", "base": 1000}]', p_sin_conexion => jsonb_build_object('fecha', now()))$$, current_setting('prueba.cs_prod')),
  'elegir el cliente', 'sin conexión, a cuenta corriente sin cliente no');
select pruebas.falla(format($$select public.registrar_venta(gen_random_uuid(), '[{"producto_id": %s, "cantidad": 1}]', '[{"forma": "Fiado", "base": 1000}]',
  p_cliente_id => %s)$$, current_setting('prueba.cs_prod'), current_setting('prueba.cs_cli')), 'límite', 'con conexión, el límite frena como antes');
reset role;

\echo == Todas las pruebas de cuenta corriente sin conexión dieron bien
