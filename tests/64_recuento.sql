-- =====================================================================
-- Pruebas: recuento de stock (AJ-0001). Usa un negocio nuevo (R).
-- =====================================================================

\echo == Negocio R, solo para estas pruebas
insert into auth.users (id, aud, role, email, created_at, updated_at) values
  ('64000000-0000-4000-8000-000000000641', 'authenticated', 'authenticated', 'local.recuento@prueba.test', now(), now()),
  ('64000000-0000-4000-8000-000000000642', 'authenticated', 'authenticated', 'dueno.recuento@prueba.test', now(), now());
select set_config('prueba.neg_rc', public.admin_alta_negocio('Prueba Recuento', 'dueno.recuento@prueba.test', 'local.recuento@prueba.test', 'Rita', '6464')::text, false);
select set_config('prueba.rita', (select id from public.usuarios where nombre = 'Rita' and negocio_id = current_setting('prueba.neg_rc')::uuid)::text, false);
select set_config('prueba.hoy_rc', ((now() at time zone 'America/Argentina/Buenos_Aires')::date)::text, false);
set local role authenticated;

select pruebas.como('64000000-0000-4000-8000-000000000641');
select set_config('prueba.t_rita', public.iniciar_usuario(current_setting('prueba.rita')::bigint, '6464') ->> 'token', false);
select pruebas.como('64000000-0000-4000-8000-000000000641', current_setting('prueba.t_rita'));
select set_config('prueba.rc_emp', public.guardar_usuario(null, 'Raul', 'empleado', true, '4646') ->> 'id', false);
select public.abrir_turno(0);
select set_config('prueba.rc_yerba', public.guardar_producto('{"nombre": "Yerba R", "costo": 1000, "precio": 1500, "stock": 10}') ->> 'id', false);
select set_config('prueba.rc_azucar', public.guardar_producto('{"nombre": "Azúcar R", "costo": 500, "precio": 800, "stock": 5}') ->> 'id', false);
select set_config('prueba.rc_fideos', public.guardar_producto('{"nombre": "Fideos R", "costo": 200, "precio": 400, "stock": 8}') ->> 'id', false);

\echo == Contar
select pruebas.ok(public.recuento_abierto() = 'null'::jsonb, 'sin recuento empezado');
select pruebas.ok((public.contar_recuento(current_setting('prueba.rc_yerba')::bigint, 7) ->> 'stock_al_contar')::numeric = 10,
  'contar empieza el recuento y guarda el stock de ese momento');
select pruebas.falla(format($$select public.contar_recuento(%s, -1)$$, current_setting('prueba.rc_yerba')), 'negativo', 'lo contado no puede ser negativo');
-- mientras se cuenta se venden 2 yerbas: el stock pasa a 8
select public.registrar_venta(gen_random_uuid(), format('[{"producto_id": %s, "cantidad": 2}]', current_setting('prueba.rc_yerba'))::jsonb,
  '[{"forma": "Efectivo", "base": 3000}]');
select pruebas.ok((public.contar_recuento(current_setting('prueba.rc_yerba')::bigint, 7) ->> 'stock_al_contar')::numeric = 10,
  'corregir lo contado no cambia el stock al contar');
select public.contar_recuento(current_setting('prueba.rc_azucar')::bigint, 8);
select public.contar_recuento(current_setting('prueba.rc_fideos')::bigint, 3);
select pruebas.ok((public.contar_recuento(current_setting('prueba.rc_fideos')::bigint, null) ->> 'quitado')::boolean, 'quitar un producto del recuento');
select public.contar_recuento(current_setting('prueba.rc_fideos')::bigint, 8);
select set_config('prueba.rc1', public.empezar_recuento('{"motivo": "Recuento de diciembre", "notas": "Góndola 1"}')::text, false);
select pruebas.ok(current_setting('prueba.rc1')::jsonb @> '{"estado": "abierto", "motivo": "Recuento de diciembre", "notas": "Góndola 1", "contados": 3, "con_diferencia": 2}',
  'empezar otra vez devuelve el mismo, con el motivo y las notas');
select pruebas.ok((current_setting('prueba.rc1')::jsonb ->> 'faltante')::numeric = 3000 and (current_setting('prueba.rc1')::jsonb ->> 'sobrante')::numeric = 1500
  and (current_setting('prueba.rc1')::jsonb ->> 'neto')::numeric = -1500, 'faltan 3 yerbas ($3000) y sobran 3 azúcares ($1500), al costo');
select pruebas.ok((public.recuento_abierto() ->> 'id') = current_setting('prueba.rc1')::jsonb ->> 'id', 'un solo recuento abierto');

\echo == El empleado no cuenta ni confirma
select pruebas.como('64000000-0000-4000-8000-000000000641');
select set_config('prueba.t_raul', public.iniciar_usuario(current_setting('prueba.rc_emp')::bigint, '4646') ->> 'token', false);
select pruebas.como('64000000-0000-4000-8000-000000000641', current_setting('prueba.t_raul'));
select pruebas.falla(format($$select public.contar_recuento(%s, 1)$$, current_setting('prueba.rc_yerba')), 'dueño', 'el empleado no cuenta');
select pruebas.falla(format($$select public.confirmar_recuento('{"id": %s}')$$, current_setting('prueba.rc1')::jsonb ->> 'id'), 'dueño', 'ni confirma');
select pruebas.falla($$select public.recuento_abierto()$$, 'dueño', 'ni lo ve');
select pruebas.como('64000000-0000-4000-8000-000000000641', current_setting('prueba.t_rita'));

\echo == Confirmar
select pruebas.falla($$select public.confirmar_recuento('{"id": 0}')$$, 'cambió', 'otro recuento no se confirma');
select set_config('prueba.rc1c', public.confirmar_recuento(jsonb_build_object('id', current_setting('prueba.rc1')::jsonb -> 'id'))::text, false);
select pruebas.ok(current_setting('prueba.rc1c')::jsonb @> '{"estado": "confirmado", "etiqueta": "AJ-0001", "numero": 1}', 'queda AJ-0001');
select pruebas.ok((select stock from public.productos where id = current_setting('prueba.rc_yerba')::bigint) = 5,
  'yerba: 8 (después de la venta) − 3 de diferencia = 5');
select pruebas.ok((select stock from public.productos where id = current_setting('prueba.rc_azucar')::bigint) = 8, 'azúcar: 5 + 3 = 8');
select pruebas.ok((select stock from public.productos where id = current_setting('prueba.rc_fideos')::bigint) = 8, 'fideos: sin cambio');
select pruebas.ok((select x from jsonb_array_elements(current_setting('prueba.rc1c')::jsonb -> 'items') x where (x ->> 'producto_id') = current_setting('prueba.rc_yerba'))
  @> '{"stock_al_contar": 10, "contado": 7, "stock_antes": 8, "diferencia": -3, "stock_despues": 5, "costo": 1000, "valor": -3000}',
  'el renglón guarda el stock al contar, el de antes, la diferencia, el costo y el después');
select pruebas.ok((select count(*) from public.movimientos_stock where recuento_id = (current_setting('prueba.rc1')::jsonb ->> 'id')::bigint) = 2,
  'solo los que tienen diferencia mueven el stock');
select pruebas.ok(public.recuento_abierto() = 'null'::jsonb, 'ya no hay recuento abierto');
select pruebas.falla(format($$select public.confirmar_recuento('{"id": %s}')$$, current_setting('prueba.rc1')::jsonb ->> 'id'), 'No hay un recuento', 'no se confirma dos veces');
-- el costo cambia después: el comprobante no
reset role;
update public.productos set costo = 9999 where id = current_setting('prueba.rc_yerba')::bigint;
set local role authenticated;
select pruebas.ok((public.recuento((current_setting('prueba.rc1')::jsonb ->> 'id')::bigint) ->> 'faltante')::numeric = 3000, 'el comprobante guarda el costo de ese día');
select pruebas.ok(jsonb_array_length(public.recuentos()) = 1 and (public.recuentos() -> 0 ->> 'neto')::numeric = -1500, 'la lista con sus totales');

\echo == En la ficha de stock
select set_config('prueba.rc_ficha', public.ficha_stock(current_setting('prueba.rc_yerba')::bigint, current_setting('prueba.hoy_rc')::date,
  current_setting('prueba.hoy_rc')::date)::text, false);
select pruebas.ok(current_setting('prueba.rc_ficha')::jsonb -> 'movimientos' -> -1 @> format('{"tipo": "recuento", "numero": "AJ-0001", "detalle": "Recuento de diciembre", "cantidad": -3, "stock": 5, "recuento_id": %s}',
  current_setting('prueba.rc1')::jsonb ->> 'id')::jsonb, 'el movimiento con su número y el motivo');

\echo == Anular
select pruebas.ok(public.anular_recuento((current_setting('prueba.rc1')::jsonb ->> 'id')::bigint) ->> 'estado' = 'anulado', 'se anula');
select pruebas.ok((select stock from public.productos where id = current_setting('prueba.rc_yerba')::bigint) = 8
  and (select stock from public.productos where id = current_setting('prueba.rc_azucar')::bigint) = 5, 'el stock vuelve');
select pruebas.ok((select count(*) from public.movimientos_stock where tipo = 'recuento_anulado' and recuento_id = (current_setting('prueba.rc1')::jsonb ->> 'id')::bigint) = 2,
  'con su movimiento al revés');
select pruebas.falla(format($$select public.anular_recuento(%s)$$, current_setting('prueba.rc1')::jsonb ->> 'id'), 'Ya estaba anulado', 'no se anula dos veces');

\echo == Otro recuento, descartar y vacío
select public.contar_recuento(current_setting('prueba.rc_yerba')::bigint, 8);
select set_config('prueba.rc2', public.recuento_abierto()::text, false);
select pruebas.falla(format($$select public.anular_recuento(%s)$$, current_setting('prueba.rc2')::jsonb ->> 'id'), 'todavía no se confirmó', 'el abierto no se anula');
select pruebas.ok(public.confirmar_recuento(jsonb_build_object('id', current_setting('prueba.rc2')::jsonb -> 'id'))
  @> '{"etiqueta": "AJ-0002", "con_diferencia": 0}', 'el siguiente es AJ-0002; sin diferencias, igual queda');
select public.contar_recuento(current_setting('prueba.rc_azucar')::bigint, 1);
select public.descartar_recuento();
select pruebas.ok(public.recuento_abierto() = 'null'::jsonb and (select stock from public.productos where id = current_setting('prueba.rc_azucar')::bigint) = 5,
  'descartar no mueve nada');
select set_config('prueba.rc3', public.empezar_recuento()::text, false);
select pruebas.falla(format($$select public.confirmar_recuento('{"id": %s}')$$, current_setting('prueba.rc3')::jsonb ->> 'id'), 'No contaste', 'vacío no se confirma');
select public.descartar_recuento();

\echo == Cada negocio ve lo suyo
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.t_ana'));
select pruebas.falla(format($$select public.recuento(%s)$$, current_setting('prueba.rc1')::jsonb ->> 'id'), 'No se encontró', 'A no ve el recuento de R');
select pruebas.falla(format($$select public.anular_recuento(%s)$$, current_setting('prueba.rc1')::jsonb ->> 'id'), 'No se encontró', 'ni lo anula');
select pruebas.falla(format($$select public.contar_recuento(%s, 1)$$, current_setting('prueba.rc_yerba')), 'Producto no encontrado', 'ni cuenta productos de R');
select pruebas.ok(not exists (select 1 from jsonb_array_elements(public.recuentos()) x where x ->> 'id' = current_setting('prueba.rc1')::jsonb ->> 'id'),
  'ni lo ve en su lista');
select pruebas.falla($$select * from public.recuentos$$, 'permission denied', 'la tabla no se lee directo');
reset role;

\echo == Todas las pruebas del recuento dieron bien
