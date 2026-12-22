-- =====================================================================
-- Pruebas: la factura leída completa una compra que ya entró, sin sumar el stock otra vez. Negocio C: Carla (dueña) y Cami (empleada).
-- =====================================================================
create function pruebas.stock_de(p_id text) returns numeric language sql as $$
  select (p ->> 'stock')::numeric from jsonb_array_elements(public.catalogo() -> 'productos') p where p ->> 'id' = p_id $$;
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.fr_prov', public.guardar_proveedor('{"nombre": "Fotofactura SA"}') ->> 'id', false);
select set_config('prueba.fr_a', public.guardar_producto('{"nombre": "Galletitas foto", "precio": 200, "costo": 100}') ->> 'id', false);
select set_config('prueba.fr_b', public.guardar_producto('{"nombre": "Mermelada foto", "precio": 80, "costo": 50}') ->> 'id', false);
select set_config('prueba.fr_d', public.guardar_producto('{"nombre": "Dulce que no vino", "precio": 80, "costo": 50}') ->> 'id', false);
select set_config('prueba.fr_c', public.recibir_mercaderia(jsonb_build_object('clave', gen_random_uuid(), 'proveedor_id', current_setting('prueba.fr_prov'), 'remito', 'R-400', 'notas', 'vino mojado',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.fr_a'), 'cantidad', 24), jsonb_build_object('producto_id', current_setting('prueba.fr_b'), 'cantidad', 5)),
  'no_cargados', '[{"codigo": "7791234500018", "nombre": "Té nuevo", "cantidad": 6}]'::jsonb)) ->> 'id', false);

\echo == Lo que se controla
select set_config('prueba.fr_p', jsonb_build_object('compra_id', current_setting('prueba.fr_c'), 'comprobante', 'A 0001-00000400', 'notas', 'leída', 'resueltos', true, 'lineas', jsonb_build_array(
  jsonb_build_object('producto_id', current_setting('prueba.fr_a')::bigint, 'codigo', 'G1', 'descripcion', 'GALLET X 12', 'unidades', 12, 'cantidad', 12, 'costo', 110),
  jsonb_build_object('producto_id', current_setting('prueba.fr_a')::bigint, 'codigo', 'G1', 'descripcion', 'GALLET X 12', 'unidades', 12, 'cantidad', 24, 'costo', 110, 'precio_nuevo', 250),
  jsonb_build_object('nuevo', '{"nombre": "Té nuevo", "precio": 300}'::jsonb, 'codigo_barras', '7791234500018', 'descripcion', 'TE X 25', 'unidades', 1, 'cantidad', 6, 'costo', 150, 'entro', 6, 'precio_nuevo', 300),
  jsonb_build_object('producto_id', current_setting('prueba.fr_d')::bigint, 'descripcion', 'DULCE', 'unidades', 1, 'cantidad', 2, 'costo', 60),
  jsonb_build_object('no_llego', true, 'descripcion', 'ALGO QUE NO VINO', 'cantidad', 1, 'costo', 500)),
  'reclamo', '{"monto": 1940, "motivo": "de más"}'::jsonb)::text, false);
select pruebas.falla(format('select public.completar_compra_factura(%L::jsonb #- %L)', current_setting('prueba.fr_p'), '{lineas,2,entro}'), 'cuántos entraron', 'un producto nuevo dice cuántos entraron');
select pruebas.falla(format('select public.completar_compra_factura(%L::jsonb || %L)', current_setting('prueba.fr_p'), '{"lineas": []}'), 'no tiene renglones', 'sin renglones no');
select pruebas.falla(format('select public.completar_compra_factura(%L::jsonb || %L)', current_setting('prueba.fr_p'), '{"comprobante": ""}'), 'número de la factura', 'sin número no');
select pruebas.ok(pruebas.stock_de(current_setting('prueba.fr_a')) = 24 and not exists (select 1 from jsonb_array_elements(public.catalogo() -> 'productos') p where p ->> 'nombre' = 'Té nuevo'), 'si falla, no queda nada a medias');

\echo == Completa la recepción
select set_config('prueba.fr_r', public.completar_compra_factura(current_setting('prueba.fr_p')::jsonb)::text, false);
select pruebas.ok(current_setting('prueba.fr_r')::jsonb ->> 'id' = current_setting('prueba.fr_c') and not (current_setting('prueba.fr_r')::jsonb ->> 'factura_pendiente')::boolean, 'es la misma compra, ya con factura');
select pruebas.ok(pruebas.stock_de(current_setting('prueba.fr_a')) = 24 and pruebas.stock_de(current_setting('prueba.fr_b')) = 5 and pruebas.stock_de(current_setting('prueba.fr_d')) = 0, 'el stock no se suma otra vez');
select pruebas.ok((select (i ->> 'facturado')::numeric = 36 and (i ->> 'costo')::numeric = 110 and (i ->> 'precio_nuevo')::numeric = 250 from jsonb_array_elements(current_setting('prueba.fr_r')::jsonb -> 'items') i
  where i ->> 'producto_id' = current_setting('prueba.fr_a')), 'dos renglones del mismo producto se juntan (36 facturados, entraron 24)');
select pruebas.ok((select (i ->> 'facturado')::numeric = 0 and (i ->> 'costo')::numeric = 50 from jsonb_array_elements(current_setting('prueba.fr_r')::jsonb -> 'items') i
  where i ->> 'producto_id' = current_setting('prueba.fr_b')), 'lo que entró y no está en la factura queda en 0');
select pruebas.ok(jsonb_array_length(current_setting('prueba.fr_r')::jsonb -> 'factura_extra') = 2, 'lo facturado que no entró: con producto y sin producto');
select set_config('prueba.fr_te', (select p ->> 'id' from jsonb_array_elements(public.catalogo() -> 'productos') p where p ->> 'nombre' = 'Té nuevo'), false);
select pruebas.ok(pruebas.stock_de(current_setting('prueba.fr_te')) = 6 and (select p ->> 'codigo' = '7791234500018' and (p ->> 'costo')::numeric = 150 and (p ->> 'precio')::numeric = 300
  from jsonb_array_elements(public.catalogo() -> 'productos') p where p ->> 'id' = current_setting('prueba.fr_te')), 'lo que no estaba cargado se crea y entra lo que se contó');
select pruebas.ok(current_setting('prueba.fr_r')::jsonb #> '{recepcion,no_cargados}' = '[]' and (current_setting('prueba.fr_r')::jsonb ->> 'creados')::int = 1, 'y deja de faltar cargarlo');
select pruebas.ok((current_setting('prueba.fr_r')::jsonb ->> 'total')::numeric = 36 * 110 + 6 * 150 + 2 * 60 + 500, 'sin total, es la suma de lo facturado');
select pruebas.ok(current_setting('prueba.fr_r')::jsonb ->> 'notas' = 'vino mojado · leída', 'las notas del que recibió quedan');
select pruebas.ok((current_setting('prueba.fr_r')::jsonb #>> '{reclamos,0,monto}')::numeric = 1940, 'el reclamo queda anotado');
select pruebas.ok(pruebas.cuadra(current_setting('prueba.fr_prov')::bigint) and pruebas.pendiente(current_setting('prueba.fr_prov')::bigint, current_setting('prueba.fr_c'), null) = 5480, 'la cuenta del proveedor cuadra');
select pruebas.ok((public.preparar_factura(jsonb_build_object('proveedor_id', current_setting('prueba.fr_prov'), 'factura', '{"items": [{"codigo": "G1", "descripcion": "x", "cantidad": 1, "importe": 1}]}'::jsonb)) #>> '{lineas,0,producto_id}') = current_setting('prueba.fr_a'),
  'la próxima factura reconoce el producto');
select pruebas.falla(format('select public.completar_compra_factura(%L::jsonb)', current_setting('prueba.fr_p')), 'ya tiene la factura', 'dos veces no');

\echo == Una compra cargada a mano sin factura
select set_config('prueba.fr_c2', public.registrar_compra(jsonb_build_object('proveedor_id', current_setting('prueba.fr_prov'), 'comprobante', 'R-401', 'factura_pendiente', true,
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.fr_a'), 'cantidad', 10, 'costo', 110)))) ->> 'id', false);
select pruebas.falla(format('select public.completar_compra_factura(%L)', jsonb_build_object('compra_id', current_setting('prueba.fr_c2'), 'comprobante', 'A 2', 'lineas', jsonb_build_array(
  jsonb_build_object('producto_id', current_setting('prueba.fr_d')::bigint, 'cantidad', 1, 'costo', 1, 'entro', 1)))), 'no están en esa compra', 'a esa no se le agregan productos');
select public.completar_compra_factura(jsonb_build_object('compra_id', current_setting('prueba.fr_c2'), 'comprobante', 'A 2', 'total', 1200, 'lineas', jsonb_build_array(
  jsonb_build_object('producto_id', current_setting('prueba.fr_a')::bigint, 'cantidad', 10, 'costo', 120))));
select pruebas.ok(pruebas.stock_de(current_setting('prueba.fr_a')) = 34 and (public.compra(current_setting('prueba.fr_c2')::bigint) ->> 'total')::numeric = 1200, 'se completa igual, sin tocar el stock');

\echo == Permisos
select pruebas.falla(format('select public.producto_de_factura(%s, %L, 1)', current_setting('prueba.fr_prov'), '{}'), 'permission denied', 'la función interna no se llama directo');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla(format('select public.completar_compra_factura(%L::jsonb)', current_setting('prueba.fr_p')), 'dueño|permiso', 'el empleado no');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.tok_a'));
select pruebas.falla(format('select public.completar_compra_factura(%L::jsonb)', current_setting('prueba.fr_p')), 'Compra no encontrada', 'otro negocio tampoco');
reset role;

\echo == Todas las pruebas de la factura que completa una recepción dieron bien
