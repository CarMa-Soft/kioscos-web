-- =====================================================================
-- Pruebas: Reportes → Ingresos y egresos (reporte_flujo). Negocio C: Carla (dueña) y Cami (empleada), con el turno abierto
-- de C. Se mira cuánto cambia el reporte de hoy con cada movimiento (otras pruebas ya cargaron cosas en C).
-- =====================================================================
create function pruebas.flujo_grupo(r jsonb, lado text, g text) returns numeric language sql as $$
  select coalesce((select (x ->> 'total')::numeric from jsonb_array_elements(r -> lado) x where x ->> 'grupo' = g), 0);
$$;
create function pruebas.flujo_forma(r jsonb, f text, lado text) returns numeric language sql as $$
  select coalesce((select (x ->> lado)::numeric from jsonb_array_elements(r -> 'por_forma') x where x ->> 'forma' = f), 0);
$$;
-- todo cuadra: los grupos, las formas y los días suman lo mismo que los totales
create function pruebas.flujo_cuadra(r jsonb) returns boolean language sql as $$
  select (select coalesce(sum((x ->> 'total')::numeric), 0) from jsonb_array_elements(r -> 'ingresos') x) = (r ->> 'total_ingresos')::numeric
     and (select coalesce(sum((x ->> 'total')::numeric), 0) from jsonb_array_elements(r -> 'egresos') x) = (r ->> 'total_egresos')::numeric
     and (select coalesce(sum((x ->> 'ingresos')::numeric), 0) from jsonb_array_elements(r -> 'por_forma') x) = (r ->> 'total_ingresos')::numeric
     and (select coalesce(sum((x ->> 'egresos')::numeric), 0) from jsonb_array_elements(r -> 'por_forma') x) = (r ->> 'total_egresos')::numeric
     and (select coalesce(sum((x ->> 'ingresos')::numeric), 0) from jsonb_array_elements(r -> 'por_dia') x) = (r ->> 'total_ingresos')::numeric
     and (select coalesce(sum((x ->> 'egresos')::numeric), 0) from jsonb_array_elements(r -> 'por_dia') x) = (r ->> 'total_egresos')::numeric;
$$;
grant execute on function pruebas.flujo_grupo(jsonb, text, text), pruebas.flujo_forma(jsonb, text, text), pruebas.flujo_cuadra(jsonb) to authenticated;
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.fl_hoy', ((now() at time zone 'America/Argentina/Buenos_Aires')::date)::text, false);
select set_config('prueba.fl_antes', public.reporte_flujo(current_setting('prueba.fl_hoy')::date, current_setting('prueba.fl_hoy')::date)::text, false);
select pruebas.ok(pruebas.flujo_cuadra(current_setting('prueba.fl_antes')::jsonb), 'antes: grupos, formas y días suman lo mismo que los totales');

\echo == Movimientos del día
select public.movimiento_caja('ingreso', 'Aporte del dueño', 1000, 'Efectivo');
select public.movimiento_caja('egreso', 'Pago de la luz', 400, 'Efectivo');
select set_config('prueba.fl_cli', public.guardar_cliente('{"nombre": "Cliente del flujo"}') ->> 'id', false);
select public.cobrar_cliente(current_setting('prueba.fl_cli')::bigint, 700, 'Efectivo');
select set_config('prueba.fl_prov', public.guardar_proveedor('{"nombre": "Proveedor del flujo"}') ->> 'id', false);
select public.pagar_proveedor(current_setting('prueba.fl_prov')::bigint, 2500, false, 'Transferencia del flujo');
select public.pagar_proveedor(current_setting('prueba.fl_prov')::bigint, 300, true, 'Efectivo');
select set_config('prueba.fl_desp', public.reporte_flujo(current_setting('prueba.fl_hoy')::date, current_setting('prueba.fl_hoy')::date)::text, false);

\echo == Cuánto cambió
select pruebas.ok((current_setting('prueba.fl_desp')::jsonb ->> 'total_ingresos')::numeric - (current_setting('prueba.fl_antes')::jsonb ->> 'total_ingresos')::numeric = 1700,
  'ingresos: 1000 a mano + 700 cobrados');
select pruebas.ok((current_setting('prueba.fl_desp')::jsonb ->> 'total_egresos')::numeric - (current_setting('prueba.fl_antes')::jsonb ->> 'total_egresos')::numeric = 3200,
  'egresos: 400 a mano + 2500 por transferencia + 300 con la caja');
select pruebas.ok(pruebas.flujo_grupo(current_setting('prueba.fl_desp')::jsonb, 'ingresos', 'Cobros de cuenta corriente')
  - pruebas.flujo_grupo(current_setting('prueba.fl_antes')::jsonb, 'ingresos', 'Cobros de cuenta corriente') = 700, 'el cobro va en Cobros de cuenta corriente');
select pruebas.ok(pruebas.flujo_grupo(current_setting('prueba.fl_desp')::jsonb, 'ingresos', 'Ingresos cargados a mano')
  - pruebas.flujo_grupo(current_setting('prueba.fl_antes')::jsonb, 'ingresos', 'Ingresos cargados a mano') = 1000, 'el ingreso a mano va en su grupo');
select pruebas.ok(pruebas.flujo_grupo(current_setting('prueba.fl_desp')::jsonb, 'egresos', 'Gastos y retiros cargados a mano')
  - pruebas.flujo_grupo(current_setting('prueba.fl_antes')::jsonb, 'egresos', 'Gastos y retiros cargados a mano') = 400, 'el gasto a mano va en su grupo');
select pruebas.ok(pruebas.flujo_grupo(current_setting('prueba.fl_desp')::jsonb, 'egresos', 'Pagos a proveedores')
  - pruebas.flujo_grupo(current_setting('prueba.fl_antes')::jsonb, 'egresos', 'Pagos a proveedores') = 2800, 'los dos pagos al proveedor (con la caja y por transferencia)');
select pruebas.ok(pruebas.flujo_forma(current_setting('prueba.fl_desp')::jsonb, 'Transferencia del flujo', 'egresos') = 2500, 'el pago por transferencia sale con su forma');
select pruebas.ok((current_setting('prueba.fl_desp')::jsonb ->> 'fuera_de_caja')::numeric - (current_setting('prueba.fl_antes')::jsonb ->> 'fuera_de_caja')::numeric = 2500,
  'lo pagado fuera de la caja');
select pruebas.ok(pruebas.flujo_cuadra(current_setting('prueba.fl_desp')::jsonb), 'después: todo sigue cuadrando');
select pruebas.ok(exists (select 1 from jsonb_array_elements(current_setting('prueba.fl_desp')::jsonb -> 'movimientos') x
  where x ->> 'concepto' = 'Pago de la luz' and x ->> 'grupo' = 'Gastos y retiros cargados a mano' and (x ->> 'de_caja')::boolean), 'el detalle trae el gasto');
select pruebas.ok(not exists (select 1 from jsonb_array_elements(current_setting('prueba.fl_desp')::jsonb -> 'movimientos') x where x ->> 'grupo' = 'Ventas'),
  'el detalle no trae las ventas una por una');

\echo == Controles
select pruebas.falla($$select public.reporte_flujo('2026-01-10', '2026-01-01')$$, 'Rango de fechas inválido', 'rango al revés');
select pruebas.falla($$select public.reporte_flujo('2024-01-01', '2026-01-01')$$, 'no puede pasar de 400 días', 'período demasiado largo');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla($$select public.reporte_flujo(current_date, current_date)$$, 'solo lo puede hacer el dueño', 'la empleada no ve el reporte');
reset role;

\echo == Todas las pruebas de ingresos y egresos dieron bien
