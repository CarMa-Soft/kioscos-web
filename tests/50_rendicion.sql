-- =====================================================================
-- Pruebas: rendición de una salida de reparto (cada entrega pasa a ser venta del cliente). Negocio C.
-- =====================================================================
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{reparto,envases}');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.abrir_turno(0) where coalesce(public.estado_caja() -> 'turno', 'null') = 'null'::jsonb;
select set_config('prueba.rn_rec', public.guardar_recorrido(jsonb_build_object('nombre', 'Rendición prueba', 'dias', jsonb_build_array(1, 2, 3, 4, 5, 6, 7))) ->> 'id', false);
select set_config('prueba.rn1', public.guardar_cliente('{"nombre": "Rinde Uno"}') ->> 'id', false);
select set_config('prueba.rn2', public.guardar_cliente('{"nombre": "Rinde Dos"}') ->> 'id', false);
select set_config('prueba.rn3', public.guardar_cliente('{"nombre": "Rinde Tres"}') ->> 'id', false);
select set_config('prueba.rn_agua', public.guardar_producto('{"nombre": "Agua rendición", "precio": 2000}') ->> 'id', false);
select set_config('prueba.rn_bid', public.guardar_envase_tipo('{"nombre": "Bidón rendición", "modo": "comodato", "precio_deposito": 4000, "precio_venta": 9000}') ->> 'id', false);
select public.envase_producto(current_setting('prueba.rn_agua')::bigint, current_setting('prueba.rn_bid')::bigint);
select public.ordenar_recorrido(current_setting('prueba.rn_rec')::bigint, array[current_setting('prueba.rn1'), current_setting('prueba.rn2'), current_setting('prueba.rn3')]::bigint[]);
select public.guardar_pedido_fijo(current_setting('prueba.rn1')::bigint, jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.rn_agua'), 'cantidad', 2)));
select public.guardar_pedido_fijo(current_setting('prueba.rn2')::bigint, jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.rn_agua'), 'cantidad', 1)));
select set_config('prueba.rn_sal', public.crear_salida(jsonb_build_object('recorrido_id', current_setting('prueba.rn_rec'))) ->> 'id', false);
select set_config('prueba.rn_p1', (select x ->> 'id' from jsonb_array_elements(public.salida(current_setting('prueba.rn_sal')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Rinde Uno'), false);
select set_config('prueba.rn_p2', (select x ->> 'id' from jsonb_array_elements(public.salida(current_setting('prueba.rn_sal')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Rinde Dos'), false);
select set_config('prueba.rn_p3', (select x ->> 'id' from jsonb_array_elements(public.salida(current_setting('prueba.rn_sal')::bigint) -> 'paradas') x where x ->> 'cliente' = 'Rinde Tres'), false);

-- Uno: 2 aguas (4000), canje de 2 bidones, pagó 3000 en efectivo: 1000 a cuenta
select public.marcar_parada(current_setting('prueba.rn_p1')::bigint, jsonb_build_object('estado', 'entregado',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.rn_agua'), 'cantidad', 2)),
  'envases', jsonb_build_array(jsonb_build_object('tipo_id', current_setting('prueba.rn_bid'), 'entregados', 2, 'retirados', 2)), 'efectivo', 3000));
-- Dos: 1 agua (2000) y se queda el bidón con depósito (4000): pagó 6000 por transferencia y 1500 en efectivo de una deuda vieja
select public.marcar_parada(current_setting('prueba.rn_p2')::bigint, jsonb_build_object('estado', 'entregado',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.rn_agua'), 'cantidad', 1)),
  'envases', jsonb_build_array(jsonb_build_object('tipo_id', current_setting('prueba.rn_bid'), 'entregados', 1, 'retirados', 0, 'modo', 'deposito')),
  'transferencia', 6000, 'efectivo', 1500));

\echo == No se rinde con paradas pendientes
select pruebas.falla(format($$select public.rendir_salida(%s, '{"efectivo_contado": 4500}')$$, current_setting('prueba.rn_sal')), 'sin marcar', 'falta marcar a Rinde Tres');
select public.marcar_parada(current_setting('prueba.rn_p3')::bigint, '{"estado": "no_estaba"}');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla(format($$select public.rendir_salida(%s, '{"efectivo_contado": 4500}')$$, current_setting('prueba.rn_sal')), 'dueño', 'la empleada no rinde');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.falla(format($$select public.rendir_salida(%s, '{}')$$, current_setting('prueba.rn_sal')), 'efectivo que entregó', 'sin el efectivo contado');
-- (en las pruebas anteriores el negocio quedó sin "Transferencia" entre sus formas de pago)
select pruebas.falla(format($$select public.rendir_salida(%s, '{"efectivo_contado": 4400}')$$, current_setting('prueba.rn_sal')), 'agregá la forma de pago "Transferencia"',
  'sin la forma de pago Transferencia avisa qué hacer');
select public.guardar_ajustes_cobro('["Débito", "Transferencia"]', '{}', 10);

\echo == Rendir
select set_config('prueba.rn_r', public.rendir_salida(current_setting('prueba.rn_sal')::bigint, '{"efectivo_contado": 4400}')::text, false);
select pruebas.ok((current_setting('prueba.rn_r')::jsonb ->> 'ventas')::int = 2, 'dos ventas (el que no estaba no)');
select pruebas.ok((current_setting('prueba.rn_r')::jsonb ->> 'efectivo_esperado')::numeric = 4500 and (current_setting('prueba.rn_r')::jsonb ->> 'diferencia')::numeric = -100,
  'esperaba 4500 en efectivo, entregó 4400: faltan 100');
select pruebas.ok((current_setting('prueba.rn_r')::jsonb -> 'salida' ->> 'estado') = 'rendida', 'la salida queda rendida');
reset role;
select pruebas.ok((select v.total = 4000 and v.cliente_id = current_setting('prueba.rn1')::bigint
  and (select sum(monto) filter (where forma = 'Efectivo') from public.caja where venta_id = v.id) = 3000
  from public.salida_paradas pa join public.ventas v on v.id = pa.venta_id where pa.id = current_setting('prueba.rn_p1')::bigint),
  'Uno: venta de 4000, 3000 en efectivo a la caja');
select pruebas.ok((select count(*) = 1 and sum(m.vacios) = 2 and sum(m.comodato) = 0 from public.envase_movs m join public.salida_paradas pa on pa.venta_id = m.venta_id
  where pa.id = current_setting('prueba.rn_p1')::bigint), 'Uno: el canje de bidones queda en la venta');
select pruebas.ok((select v.total = 6000 and exists (select 1 from public.venta_items i where i.venta_id = v.id and i.nombre like 'Depósito Bidón rendición%' and i.importe = 4000)
  from public.salida_paradas pa join public.ventas v on v.id = pa.venta_id where pa.id = current_setting('prueba.rn_p2')::bigint),
  'Dos: venta de 6000 con el depósito del bidón como renglón');
select pruebas.ok(public.saldo_cliente(current_setting('prueba.rn1')::bigint) = 1000, 'Uno queda debiendo 1000 (a cuenta)');
select pruebas.ok(public.saldo_cliente(current_setting('prueba.rn2')::bigint) = -1500, 'Dos: los 1500 de más quedan a favor en su cuenta');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.ok((select (x ->> 'deposito')::int = 1 from jsonb_array_elements(public.envases_cliente(current_setting('prueba.rn2')::bigint) -> 'saldos') x
  where (x ->> 'tipo_id')::bigint = current_setting('prueba.rn_bid')::bigint), 'Dos tiene 1 bidón con depósito');
select pruebas.falla(format($$select public.rendir_salida(%s, '{"efectivo_contado": 1}')$$, current_setting('prueba.rn_sal')), 'ya se rindió', 'no se rinde dos veces');
select pruebas.falla(format($$select public.marcar_parada(%s, '{"estado": "no_quiso"}')$$, current_setting('prueba.rn_p1')), 'ya se rindió', 'después de rendir no se cambia');

\echo == Anular una salida sin entregas
select set_config('prueba.rn_rec2', public.guardar_recorrido(jsonb_build_object('nombre', 'Anular prueba', 'dias', jsonb_build_array(1, 2, 3, 4, 5, 6, 7))) ->> 'id', false);
select set_config('prueba.rn_sal2', public.crear_salida(jsonb_build_object('recorrido_id', current_setting('prueba.rn_rec2'))) ->> 'id', false);
select pruebas.ok(public.anular_salida(current_setting('prueba.rn_sal2')::bigint) ->> 'estado' = 'anulada', 'se anula');
select pruebas.ok(public.crear_salida(jsonb_build_object('recorrido_id', current_setting('prueba.rn_rec2'))) ->> 'id' <> current_setting('prueba.rn_sal2'), 'y se puede volver a salir');
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{}');

\echo == Todas las pruebas de la rendición dieron bien
