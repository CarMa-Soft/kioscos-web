-- =====================================================================
-- Pruebas: ficha completa del cliente (DNI/CUIT, email, localidad y condición de IVA con los códigos de ARCA). Negocio C.
-- =====================================================================
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));

\echo == Alta con los datos nuevos
select set_config('prueba.cc1', public.guardar_cliente('{"nombre": "Ficha Completa SRL", "telefono": "3492 372392", "documento": "20-12345678-6",
  "email": " Ventas@Ficha.com.ar ", "direccion": "San Martín 100", "localidad": "Rafaela", "condicion_iva": 6}')::text, false);
select pruebas.ok((select c ->> 'documento' = '20123456786' and (c ->> 'doc_tipo')::int = 80 and c ->> 'email' = 'ventas@ficha.com.ar'
  and c ->> 'localidad' = 'Rafaela' and (c ->> 'condicion_iva')::int = 6 from (select current_setting('prueba.cc1')::jsonb c) x),
  'CUIT sin guiones (tipo 80), email en minúsculas, localidad y monotributo (6)');
select pruebas.ok((select (c ->> 'doc_tipo')::int = 96 and (c ->> 'condicion_iva')::int = 5
  from (select public.guardar_cliente('{"nombre": "Con DNI", "documento": "28.456.789"}') c) x), 'con DNI: tipo 96 y consumidor final');
select pruebas.ok((public.guardar_cliente('{"nombre": "Sin datos nuevos"}') ->> 'condicion_iva')::int = 5, 'sin decir nada: consumidor final');

\echo == Lo que no vale
select pruebas.falla($$select public.guardar_cliente('{"nombre": "Doc malo", "documento": "123"}')$$, 'DNI tiene 7 u 8', 'un documento corto');
select pruebas.falla($$select public.guardar_cliente('{"nombre": "CUIT malo", "documento": "20-12345678-5"}')$$, 'CUIT no es válido', 'un CUIT con el verificador mal');
select pruebas.falla($$select public.guardar_cliente('{"nombre": "Mono con DNI", "documento": "28456789", "condicion_iva": 6}')$$, 'hace falta el CUIT',
  'monotributo con DNI');
select pruebas.falla($$select public.guardar_cliente('{"nombre": "Mail malo", "email": "sin-arroba"}')$$, 'Revisá el email', 'un email sin arroba');
select pruebas.falla($$select public.guardar_cliente('{"nombre": "IVA malo", "condicion_iva": 2}')$$, 'IVA inválida', 'una condición de IVA que no existe');

\echo == Editar desde otra pantalla (sin los datos nuevos) no los borra
select public.guardar_cliente(jsonb_build_object('id', (current_setting('prueba.cc1')::jsonb ->> 'id')::bigint, 'nombre', 'Ficha Completa SRL', 'telefono', '3492 000000',
  'direccion', 'San Martín 100'));   -- (como las otras pantallas: nombre, teléfono, dirección y notas)
select pruebas.ok((select c ->> 'documento' = '20123456786' and (c ->> 'condicion_iva')::int = 6 and c ->> 'telefono' = '3492 000000'
  from (select public.cuenta_cliente((current_setting('prueba.cc1')::jsonb ->> 'id')::bigint) c) x), 'conserva el CUIT y la condición, y cambia el teléfono');
reset role;

\echo == Para la factura (cliente_fiscal): la forma de la factura electrónica
select pruebas.ok(public.cliente_fiscal((current_setting('prueba.cc1')::jsonb ->> 'id')::bigint)
  = '{"doc_tipo": 80, "doc_nro": "20123456786", "condicion_iva": 6, "nombre": "Ficha Completa SRL", "domicilio": "San Martín 100, Rafaela"}',
  'tipo, número, condición, nombre y domicilio (dirección y localidad)');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla(format($$select public.cliente_fiscal(%s)$$, current_setting('prueba.cc1')::jsonb ->> 'id'), 'permission denied', 'la app no la llama directo');
select pruebas.ok((public.guardar_cliente(jsonb_build_object('id', (current_setting('prueba.cc1')::jsonb ->> 'id')::bigint, 'nombre', 'Ficha Completa SRL',
  'documento', '', 'email', '')) ->> 'documento') is null, 'si el documento viene vacío, se borra (y vuelve a consumidor final)');
reset role;

\echo == Todas las pruebas de la ficha completa del cliente dieron bien
