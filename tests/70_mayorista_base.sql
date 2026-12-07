-- =====================================================================
-- Pruebas: mayorista, etapa 1. Descuento fijo por cliente (ficha, Vender con el tope del empleado, precios del reparto),
-- unidades por bulto del producto y el rubro 'mayorista'. Negocio C: Carla (dueña) y Cami (empleada), con el turno abierto.
-- =====================================================================
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));

\echo == El descuento del cliente
select set_config('prueba.my_cli', public.guardar_cliente('{"nombre": "Mayorista Uno", "descuento": "15"}') ->> 'id', false);
select pruebas.ok((select (c ->> 'descuento')::numeric = 15 from jsonb_array_elements(public.clientes()) c
  where (c ->> 'id')::bigint = current_setting('prueba.my_cli')::bigint), 'clientes() trae el descuento fijo');
select pruebas.falla(format($$select public.guardar_cliente('{"id": %s, "nombre": "Mayorista Uno", "descuento": 100}')$$, current_setting('prueba.my_cli')),
  'de 0 a 99', 'el descuento no llega al 100%');
select pruebas.ok(public.guardar_cliente(jsonb_build_object('id', current_setting('prueba.my_cli'), 'nombre', 'Mayorista Uno', 'telefono', '3410000'))
  ->> 'descuento' = '15.00', 'guardarlo sin el descuento (otras pantallas) no lo cambia');
select pruebas.ok(public.guardar_cliente(jsonb_build_object('id', current_setting('prueba.my_cli'), 'nombre', 'Mayorista Uno', 'descuento', 0))
  ->> 'descuento' is null, '0 lo saca');
select public.guardar_cliente(jsonb_build_object('id', current_setting('prueba.my_cli'), 'nombre', 'Mayorista Uno', 'descuento', '15'));

\echo == Unidades por bulto
select set_config('prueba.my_gas', public.guardar_producto('{"nombre": "Gaseosa mayorista", "precio": "1000", "stock": "200", "bulto": "12"}') ->> 'id', false);
select pruebas.ok((select (p ->> 'bulto')::int = 12 from jsonb_array_elements(public.catalogo() -> 'productos') p
  where (p ->> 'id')::bigint = current_setting('prueba.my_gas')::bigint), 'el catálogo trae el bulto');
select pruebas.falla(format($$select public.guardar_producto('{"id": %s, "nombre": "Gaseosa mayorista", "bulto": 1}')$$, current_setting('prueba.my_gas')),
  'de 2 en adelante', 'un bulto de 1 no');
select pruebas.falla(format($$select public.guardar_producto('{"id": %s, "nombre": "Gaseosa mayorista", "bulto": 2.5}')$$, current_setting('prueba.my_gas')),
  'número entero', 'bulto con decimales no');
select pruebas.ok(public.guardar_producto(jsonb_build_object('id', current_setting('prueba.my_gas'), 'nombre', 'Gaseosa mayorista', 'precio', 1000))
  ->> 'bulto' = '12', 'guardarlo sin el bulto (otras pantallas) no lo cambia');
select pruebas.ok(public.guardar_producto(jsonb_build_object('id', current_setting('prueba.my_gas'), 'nombre', 'Gaseosa mayorista', 'bulto', 0))
  ->> 'bulto' is null, '0 lo saca');
select public.guardar_producto(jsonb_build_object('id', current_setting('prueba.my_gas'), 'nombre', 'Gaseosa mayorista', 'bulto', 12));

\echo == La empleada vende con el descuento del cliente
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select set_config('prueba.my_items', format('[{"producto_id": %s, "cantidad": 12}]', current_setting('prueba.my_gas')), false);
select pruebas.falla($$select public.registrar_venta(gen_random_uuid(), current_setting('prueba.my_items')::jsonb, '[{"forma": "Efectivo", "base": 10200}]',
  p_descuento => 1800)$$, 'necesita la autorización', 'sin cliente, el 15% pasa su tope del 10%');
select pruebas.ok((public.registrar_venta(gen_random_uuid(), current_setting('prueba.my_items')::jsonb, '[{"forma": "Efectivo", "base": 10200}]',
  p_cliente_id => current_setting('prueba.my_cli')::bigint, p_descuento => 1800) ->> 'total')::numeric = 10200,
  'con el cliente que tiene 15%, vende sin autorización: 12.000 − 1.800');
select pruebas.falla($$select public.registrar_venta(gen_random_uuid(), current_setting('prueba.my_items')::jsonb, '[{"forma": "Efectivo", "base": 9600}]',
  p_cliente_id => current_setting('prueba.my_cli')::bigint, p_descuento => 2400)$$, 'tu tope es 15%', 'más que el del cliente, sí la necesita');
select pruebas.falla(format($$select public.guardar_cliente('{"id": %s, "nombre": "Mayorista Uno", "descuento": 20}')$$, current_setting('prueba.my_cli')),
  'lo cambia solo el dueño', 'la empleada no cambia el descuento');
select pruebas.ok(public.guardar_cliente(jsonb_build_object('id', current_setting('prueba.my_cli'), 'nombre', 'Mayorista Uno', 'telefono', '3410001'))
  ->> 'descuento' = '15.00', 'la empleada edita la ficha sin tocar el descuento');

\echo == Rubro mayorista
reset role;
select set_config('prueba.my_mods', (select modulos::text from public.negocios where id = current_setting('prueba.neg_c')::uuid), false);
select set_config('prueba.my_rubro', (select rubro from public.negocios where id = current_setting('prueba.neg_c')::uuid), false);
select pruebas.ok(public.admin_rubro(current_setting('prueba.neg_c')::uuid, 'mayorista') = '{"rubro": "mayorista", "modulos": ["reparto"]}',
  'el rubro mayorista trae el reparto');

\echo == El reparto, con el descuento del cliente
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.ok((select (r -> 'pedido' -> 0 ->> 'precio')::numeric = 850
  from (select public.guardar_pedido_fijo(current_setting('prueba.my_cli')::bigint, jsonb_build_array(
    jsonb_build_object('producto_id', current_setting('prueba.my_gas'), 'cantidad', 24))) r) x), 'el pedido fijo, a 1.000 − 15%');
select set_config('prueba.my_env', public.crear_envio(jsonb_build_object('cliente_id', current_setting('prueba.my_cli'),
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.my_gas'), 'cantidad', 12)))) ->> 'id', false);
select pruebas.ok((select (pa -> 'pedido' -> 0 ->> 'precio')::numeric = 850 and (pa ->> 'descuento')::numeric = 15
  from jsonb_array_elements(public.salida(current_setting('prueba.my_env')::bigint) -> 'paradas') pa where pa ->> 'cliente' = 'Mayorista Uno'),
  'la hoja de ruta lleva el precio con descuento y el % del cliente');

\echo == Se deja el negocio C como estaba
reset role;
update public.negocios set rubro = current_setting('prueba.my_rubro') where id = current_setting('prueba.neg_c')::uuid;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, current_setting('prueba.my_mods')::text[]);
