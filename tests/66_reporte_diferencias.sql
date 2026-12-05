-- =====================================================================
-- Pruebas: Reportes → Diferencias de stock (reporte_diferencias). Negocio R (de tests/64 y 65): Rita es la dueña.
-- Se compara el reporte de hoy antes y después de mover Galletitas R (costo 300, stock 12), así no depende de lo anterior.
-- =====================================================================
set local role authenticated;
select pruebas.como('64000000-0000-4000-8000-000000000641', current_setting('prueba.t_rita'));

select set_config('prueba.rd0', public.reporte_diferencias(current_setting('prueba.hoy_rc')::date, current_setting('prueba.hoy_rc')::date)::text, false);

\echo == Ajustes, salidas y entradas del día
select public.ajustar_stock(current_setting('prueba.aj_nuevo')::bigint, 10, 'Rotura');               -- faltan 2: −600
select public.registrar_remito(jsonb_build_object('tipo', 'egreso', 'motivo', 'Vencido',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.aj_nuevo'), 'cantidad', 1))));  -- sale 1: −300
select public.registrar_remito(jsonb_build_object('tipo', 'ingreso', 'motivo', 'Sobrante',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.aj_nuevo'), 'cantidad', 1))));  -- entra 1: +300
select set_config('prueba.rd_robo', public.registrar_remito(jsonb_build_object('tipo', 'egreso', 'motivo', 'Robo',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.aj_nuevo'), 'cantidad', 3)))) ->> 'id', false);
select public.anular_remito(current_setting('prueba.rd_robo')::bigint);                              -- anulada: no cuenta
select public.ajustar_stock(current_setting('prueba.aj_nuevo')::bigint, 11, 'Conteo');                -- sobra 1: +300

select set_config('prueba.rd1', public.reporte_diferencias(current_setting('prueba.hoy_rc')::date, current_setting('prueba.hoy_rc')::date)::text, false);

create or replace function pg_temp.dif(p_clave text) returns numeric language sql as $$
  select (current_setting('prueba.rd1')::jsonb ->> p_clave)::numeric - (current_setting('prueba.rd0')::jsonb ->> p_clave)::numeric $$;

select pruebas.ok(pg_temp.dif('faltante') = 600 and pg_temp.dif('sobrante') = 300 and pg_temp.dif('ajustes') = 2, 'faltante y sobrante de los AJ, al costo');
select pruebas.ok(pg_temp.dif('salidas') = 300 and pg_temp.dif('n_salidas') = 1, 'la salida, sin la anulada');
select pruebas.ok(pg_temp.dif('entradas') = 300 and pg_temp.dif('n_entradas') = 1, 'la entrada');
select pruebas.ok(pg_temp.dif('merma') = 300, 'merma = faltante − sobrante + salidas − entradas');
select pruebas.ok((current_setting('prueba.rd1')::jsonb ->> 'merma')::numeric
  = (current_setting('prueba.rd1')::jsonb ->> 'faltante')::numeric - (current_setting('prueba.rd1')::jsonb ->> 'sobrante')::numeric
  + (current_setting('prueba.rd1')::jsonb ->> 'salidas')::numeric - (current_setting('prueba.rd1')::jsonb ->> 'entradas')::numeric
  + (current_setting('prueba.rd1')::jsonb ->> 'devoluciones')::numeric, 'la merma cuadra con las tarjetas');
select pruebas.ok(current_setting('prueba.rd1')::jsonb ? 'costo_vendido', 'trae el costo de lo vendido');

\echo == Por producto, motivo y comprobante
select pruebas.ok(current_setting('prueba.rd1')::jsonb -> 'por_producto' @> jsonb_build_array(jsonb_build_object('nombre', 'Galletitas R',
  'faltante', 900, 'sobrante', 600, 'valor', -300, 'cantidad', -1, 'veces', 4)), 'Galletitas R: lo que faltó, lo que sobró y cuántas veces');
select pruebas.ok(current_setting('prueba.rd1')::jsonb -> 'por_motivo' @> '[{"tipo": "ajuste", "motivo": "Rotura", "valor": -600, "veces": 1}, {"tipo": "salida", "motivo": "Vencido", "valor": -300}]',
  'por motivo, con su tipo');
select pruebas.ok(not (current_setting('prueba.rd1')::jsonb -> 'por_motivo' @> '[{"motivo": "Robo"}]'), 'la salida anulada no aparece');
select pruebas.ok(current_setting('prueba.rd1')::jsonb -> 'comprobantes' @> '[{"tipo": "salida", "motivo": "Vencido", "productos": 1, "valor": -300, "usuario": "Rita"}]'
  and current_setting('prueba.rd1')::jsonb -> 'comprobantes' @> '[{"tipo": "ajuste", "motivo": "Conteo", "valor": 300}]', 'los comprobantes, con su valor');
select pruebas.ok(current_setting('prueba.rd1')::jsonb -> 'por_usuario' @> '[{"nombre": "Rita"}]', 'por usuario');

\echo == Otro período: nada
select pruebas.ok(public.reporte_diferencias(current_setting('prueba.hoy_rc')::date - 10, current_setting('prueba.hoy_rc')::date - 5)
  @> '{"merma": 0, "faltante": 0, "comprobantes": []}', 'días sin movimientos');
select pruebas.falla(format($$select public.reporte_diferencias('%s', '%s')$$, current_setting('prueba.hoy_rc'), current_setting('prueba.hoy_rc')::date - 1),
  'inválido', 'el rango al revés');
select pruebas.falla(format($$select public.reporte_diferencias('%s', '%s')$$, current_setting('prueba.hoy_rc')::date - 500, current_setting('prueba.hoy_rc')),
  '400', 'no más de 400 días');

\echo == El empleado no lo ve, y otro negocio no ve lo de R
select pruebas.como('64000000-0000-4000-8000-000000000641', current_setting('prueba.t_raul'));
select pruebas.falla(format($$select public.reporte_diferencias('%s', '%s')$$, current_setting('prueba.hoy_rc'), current_setting('prueba.hoy_rc')),
  'dueño', 'el empleado no ve el reporte');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.t_ana'));
select pruebas.ok(not (public.reporte_diferencias(current_setting('prueba.hoy_rc')::date, current_setting('prueba.hoy_rc')::date)::text like '%Galletitas R%'),
  'A no ve las diferencias de R');
reset role;

\echo == Todas las pruebas del reporte de diferencias dieron bien
