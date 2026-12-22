-- =====================================================================
-- Pruebas: recepción de mercadería (recibir_mercaderia, recepciones, corregir_recepcion). Negocio C: Carla (dueña) y Cami (empleada).
-- =====================================================================
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.re_prov', public.guardar_proveedor('{"nombre": "Distribuidora Recepción", "plazo": 10}') ->> 'id', false);
select set_config('prueba.re_a', public.guardar_producto('{"nombre": "Aceite recepción", "precio": 200, "costo": 100, "bulto": 12}') ->> 'id', false);
select set_config('prueba.re_b', public.guardar_producto('{"nombre": "Harina recepción", "precio": 80, "costo": 50}') ->> 'id', false);
select set_config('prueba.re_c', public.guardar_producto('{"nombre": "Sin costo recepción", "precio": 90}') ->> 'id', false);
select set_config('prueba.re_clave', gen_random_uuid()::text, false);
select set_config('prueba.re_p', jsonb_build_object('clave', current_setting('prueba.re_clave'), 'proveedor_id', current_setting('prueba.re_prov'), 'remito', 'R-100',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.re_a'), 'cantidad', 24, 'rotos', 2),
                             jsonb_build_object('producto_id', current_setting('prueba.re_b'), 'cantidad', '10'),
                             jsonb_build_object('producto_id', current_setting('prueba.re_b'), 'cantidad', 5)),
  'no_cargados', '[{"codigo": "779000", "nombre": "Vinagre nuevo", "cantidad": 6}]'::jsonb)::text, false);

\echo == El empleado, solo si el dueño lo permite
select public.guardar_config('recibe_empleado', 'false');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla('select public.recepciones()', 'permiso para recibir', 'sin permiso no ve la pantalla');
select pruebas.falla(format('select public.recibir_mercaderia(%L)', current_setting('prueba.re_p')), 'permiso para recibir', 'ni recibe');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.guardar_config('recibe_empleado', 'true');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));

\echo == Recibir
select set_config('prueba.re_r', public.recibir_mercaderia(current_setting('prueba.re_p')::jsonb)::text, false);
select pruebas.ok(jsonb_array_length(current_setting('prueba.re_r')::jsonb -> 'items') = 2, 'el mismo producto dos veces, un renglón');
select pruebas.ok(current_setting('prueba.re_r') !~ 'costo|total', 'la respuesta no trae costos');
select pruebas.ok(public.recepciones()::text !~ 'costo|total|saldo', 'ni la lista');
select pruebas.ok(public.recibir_mercaderia(current_setting('prueba.re_p')::jsonb) ->> 'id' = current_setting('prueba.re_r')::jsonb ->> 'id', 'la misma clave otra vez no recibe de nuevo');
select pruebas.ok(public.recibir_mercaderia(current_setting('prueba.re_p')::jsonb || jsonb_build_object('clave', gen_random_uuid())) ? 'repetido', 'el mismo remito avisa y no anota');
select pruebas.falla(format($$select public.recibir_mercaderia('{"clave": "%s", "proveedor_id": %s, "items": []}')$$, gen_random_uuid(), current_setting('prueba.re_prov')), 'no tiene productos', 'vacía no');
select pruebas.falla(format($$select public.recibir_mercaderia('{"clave": "%s", "proveedor_id": %s, "items": [{"producto_id": %s, "cantidad": -3}]}')$$, gen_random_uuid(),
  current_setting('prueba.re_prov'), current_setting('prueba.re_a')), 'negativa', 'cantidades negativas no');
select pruebas.falla(format($$select public.corregir_recepcion('{"id": %s, "items": []}')$$, current_setting('prueba.re_r')::jsonb ->> 'id'), 'dueño|permiso', 'el empleado no corrige');
select pruebas.falla(format($$select public.recepcion_json(%s)$$, current_setting('prueba.re_r')::jsonb ->> 'id'), 'permission denied', 'la función interna no se llama directo');

select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.re_c1', public.compra((current_setting('prueba.re_r')::jsonb ->> 'id')::bigint)::text, false);
select pruebas.ok((current_setting('prueba.re_c1')::jsonb ->> 'factura_pendiente')::boolean and (current_setting('prueba.re_c1')::jsonb ->> 'total')::numeric = 3150,
  'para el dueño, una compra con factura pendiente al costo estimado (24×100 + 15×50)');
select pruebas.ok((current_setting('prueba.re_c1')::jsonb #>> '{recepcion,rotos,0,cantidad}')::numeric = 2 and current_setting('prueba.re_c1')::jsonb #>> '{recepcion,no_cargados,0,nombre}' = 'Vinagre nuevo',
  'con lo roto y lo que no estaba cargado');
select pruebas.ok(pruebas.cuadra(current_setting('prueba.re_prov')::bigint), 'la cuenta del proveedor cuadra');
reset role;
select pruebas.ok((select stock from public.productos where id = current_setting('prueba.re_a')::bigint) = 24
  and (select stock from public.productos where id = current_setting('prueba.re_b')::bigint) = 15, 'el stock entró (lo roto no)');
select pruebas.ok((select count(*) from public.movimientos_stock where compra_id = (current_setting('prueba.re_r')::jsonb ->> 'id')::bigint and tipo = 'compra' and motivo like 'Recepción de Distribuidora%') = 2,
  'y quedó en la ficha de stock');

\echo == El dueño corrige lo contado
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.re_c2', public.corregir_recepcion(jsonb_build_object('id', current_setting('prueba.re_r')::jsonb ->> 'id', 'resueltos', true, 'items', jsonb_build_array(
  jsonb_build_object('producto_id', current_setting('prueba.re_a'), 'cantidad', 20), jsonb_build_object('producto_id', current_setting('prueba.re_c'), 'cantidad', 6))))::text, false);
select pruebas.ok((current_setting('prueba.re_c2')::jsonb ->> 'total')::numeric = 2000 and jsonb_array_length(current_setting('prueba.re_c2')::jsonb -> 'items') = 2, 'cambia, saca y agrega');
select pruebas.ok((current_setting('prueba.re_c2')::jsonb #>> '{recepcion,corregida,contado,0,cantidad}')::numeric = 24
  and jsonb_array_length(current_setting('prueba.re_c2')::jsonb #> '{recepcion,no_cargados}') = 0, 'queda lo que se había contado');
reset role;
select pruebas.ok((select sum(pendiente) from public.deudas_proveedor(current_setting('prueba.re_prov')::bigint)) = 2000, 'la deuda baja con la corrección');
select pruebas.ok((select array_agg(stock order by id) from public.productos where id in (current_setting('prueba.re_a')::bigint, current_setting('prueba.re_b')::bigint, current_setting('prueba.re_c')::bigint))
  = array[20, 0, 6]::numeric[], 'el stock queda como lo corregido');
select pruebas.ok((select costo from public.productos where id = current_setting('prueba.re_a')::bigint) = 100, 'el costo del producto no cambia al recibir');

\echo == Llega la factura
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.re_c3', public.cargar_factura_compra(jsonb_build_object('id', current_setting('prueba.re_r')::jsonb ->> 'id', 'comprobante', 'A 0001-00000100', 'items',
  (select jsonb_agg(jsonb_build_object('id', i -> 'id', 'costo', case when i ->> 'nombre' like 'Aceite%' then 110 else 40 end))
   from jsonb_array_elements(current_setting('prueba.re_c2')::jsonb -> 'items') i)))::text, false);
select pruebas.ok((current_setting('prueba.re_c3')::jsonb ->> 'total')::numeric = 2440 and pruebas.cuadra(current_setting('prueba.re_prov')::bigint), 'con los costos de la factura (20×110 + 6×40)');
select pruebas.falla(format($$select public.corregir_recepcion('{"id": %s, "items": []}')$$, current_setting('prueba.re_r')::jsonb ->> 'id'), 'Ya tiene la factura', 'con factura ya no se corrige');
reset role;
select pruebas.ok((select costo from public.productos where id = current_setting('prueba.re_a')::bigint) = 110, 'y el costo del producto se actualiza');

\echo == Sin costo conocido y con un proveedor escrito a mano
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.re_d', public.guardar_producto('{"nombre": "Nuevo sin costo", "precio": 10}') ->> 'id', false);
select set_config('prueba.re_r2', public.recibir_mercaderia(jsonb_build_object('clave', gen_random_uuid(), 'proveedor', 'El de la camioneta', 'remito', 'R-7',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.re_d'), 'cantidad', 4)))) ->> 'id', false);
select pruebas.ok(public.corregir_recepcion(jsonb_build_object('id', current_setting('prueba.re_r2'), 'proveedor_id', current_setting('prueba.re_prov'),
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.re_d'), 'cantidad', 4)))) ->> 'proveedor' = 'Distribuidora Recepción', 'el dueño le pone el proveedor');
select public.cargar_factura_compra(jsonb_build_object('id', current_setting('prueba.re_r2'), 'comprobante', 'A 0001-00000101', 'total', 500));
reset role;
select pruebas.ok((select sum(pendiente) from public.deudas_proveedor(current_setting('prueba.re_prov')::bigint)) = 2940, 'recién con la factura queda la deuda (2.440 + 500)');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.anular_compra(current_setting('prueba.re_r2')::bigint);
select pruebas.ok(pruebas.cuadra(current_setting('prueba.re_prov')::bigint), 'anulada, la cuenta cuadra');
reset role;
select pruebas.ok((select stock from public.productos where id = current_setting('prueba.re_d')::bigint) = 0, 'y el stock vuelve');

\echo == Otro negocio no la ve ni la toca
set local role authenticated;
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.tok_a'));
select pruebas.falla(format($$select public.corregir_recepcion('{"id": %s, "items": []}')$$, current_setting('prueba.re_r2')), 'Recepción no encontrada', 'otro negocio no la corrige');
select pruebas.ok(jsonb_array_length(public.recepciones() -> 'recepciones') = 0, 'ni la ve');
reset role;

\echo == Todas las pruebas de recepción de mercadería dieron bien
