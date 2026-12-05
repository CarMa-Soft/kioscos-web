-- =====================================================================
-- Pruebas: motivos de entradas y salidas fijos, más los que el negocio ya usó, con "Otro" al final.
-- Negocio C (Carla, dueña; Yerba es p1). Corre después de 11, que dejó cargados "Sobrante" y "Rotura".
-- =====================================================================
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));

\echo == Un motivo escrito en la pantalla queda en la lista
select public.registrar_remito(jsonb_build_object('tipo', 'egreso', 'motivo', 'Degustación en el local',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.p1'), 'cantidad', 1))));
select set_config('prueba.mot', public.motivos_remito()::text, false);
select pruebas.ok(current_setting('prueba.mot')::jsonb -> 'egreso' ? 'Degustación en el local', 'el motivo nuevo aparece en las salidas');
select pruebas.ok(not current_setting('prueba.mot')::jsonb -> 'ingreso' ? 'Degustación en el local', 'y no en las entradas');
select pruebas.ok(current_setting('prueba.mot')::jsonb -> 'egreso' ->> 0 = 'Vencido', 'los de fábrica van primero');
select pruebas.ok(current_setting('prueba.mot')::jsonb -> 'egreso' ->> -1 = 'Otro' and current_setting('prueba.mot')::jsonb -> 'ingreso' ->> -1 = 'Otro',
  '"Otro" va al final');
select pruebas.ok(current_setting('prueba.mot')::jsonb -> 'egreso' ? 'Rotura' and current_setting('prueba.mot')::jsonb -> 'ingreso' ? 'Sobrante',
  'los que el negocio tenía cargados siguen');
select pruebas.ok(not current_setting('prueba.mot')::jsonb -> 'egreso' ? 'Ajuste de inventario (faltante)'
  and not current_setting('prueba.mot')::jsonb -> 'ingreso' ? 'Ajuste de inventario (sobrante)', 'sin "Ajuste de inventario"');
select pruebas.ok((select count(*) from jsonb_array_elements_text(current_setting('prueba.mot')::jsonb -> 'egreso') x where x = 'Vencido') = 1,
  'sin repetidos');
reset role;

\echo == Todas las pruebas de motivos fijos dieron bien
