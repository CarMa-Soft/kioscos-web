-- =====================================================================
-- Pruebas: "Fiado" se ve como "Cuenta corriente". Al cobrarle a un cliente, el movimiento de caja dice
-- "Cobro cuenta corriente — <cliente>". Negocio C: Cami (empleada) con el turno abierto de C.
-- =====================================================================
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select set_config('prueba.cte', public.guardar_cliente('{"nombre": "Cliente de cuenta corriente"}') ->> 'id', false);

\echo == El cobro entra a la caja con el nombre nuevo
select pruebas.ok((public.cobrar_cliente(current_setting('prueba.cte')::bigint, 700, 'Efectivo') ->> 'saldo')::numeric = -700,
  'el cobro sin deuda queda a favor');
select pruebas.ok(exists (select 1 from jsonb_array_elements(public.estado_caja() -> 'movimientos') m
  where m ->> 'concepto' = 'Cobro cuenta corriente — Cliente de cuenta corriente' and (m ->> 'monto')::numeric = 700),
  'el movimiento de caja dice "Cobro cuenta corriente"');
select pruebas.ok(not exists (select 1 from jsonb_array_elements(public.estado_caja() -> 'movimientos') m where m ->> 'concepto' like 'Cobro fiado%'),
  'no queda ningún "Cobro fiado" en la caja');
reset role;

\echo == Todas las pruebas de cuenta corriente dieron bien
