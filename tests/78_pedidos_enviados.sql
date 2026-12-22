-- =====================================================================
-- Pruebas: pedidos a proveedores enviados y su vínculo con lo que llega. Negocio C: Carla (dueña) y Cami (empleada).
-- Usa el proveedor de tests/77 (prueba.re_prov).
-- =====================================================================
create function pruebas.a_pedir(p_id text) returns numeric language sql as $$
  select (i ->> 'cantidad')::numeric from jsonb_array_elements(public.pedidos() -> 'proveedores') g, jsonb_array_elements(g -> 'items') i where i ->> 'producto_id' = p_id $$;
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.guardar_config('recibe_empleado', 'true');
select set_config('prueba.pe_a', public.guardar_producto(jsonb_build_object('nombre', 'Arroz pedido', 'precio', 200, 'costo', 100, 'stock_min', 10)) ->> 'id', false);
select set_config('prueba.pe_b', public.guardar_producto(jsonb_build_object('nombre', 'Fideos pedido', 'precio', 80, 'costo', 50, 'stock_min', 5)) ->> 'id', false);
select set_config('prueba.pe_c', public.guardar_producto('{"nombre": "Sal no pedida", "precio": 30, "costo": 10}') ->> 'id', false);
select set_config('prueba.pe_otro', public.guardar_proveedor('{"nombre": "Otro que no es"}') ->> 'id', false);
select public.pedido_proveedor(current_setting('prueba.pe_a')::bigint, current_setting('prueba.re_prov')::bigint);
select public.pedido_proveedor(current_setting('prueba.pe_b')::bigint, current_setting('prueba.re_prov')::bigint);

\echo == Marcar el pedido como enviado
select pruebas.ok(pruebas.a_pedir(current_setting('prueba.pe_a')) = 20, 'antes de pedir, lo propone (hasta el doble del mínimo)');
select set_config('prueba.pe_p', jsonb_build_object('clave', gen_random_uuid(), 'proveedor_id', current_setting('prueba.re_prov'), 'items', jsonb_build_array(
  jsonb_build_object('producto_id', current_setting('prueba.pe_a'), 'cantidad', 20), jsonb_build_object('producto_id', current_setting('prueba.pe_b'), 'cantidad', '3')))::text, false);
select set_config('prueba.pe_1', public.enviar_pedido(current_setting('prueba.pe_p')::jsonb)::text, false);
select pruebas.ok(current_setting('prueba.pe_1')::jsonb ->> 'estado' = 'abierto' and jsonb_array_length(current_setting('prueba.pe_1')::jsonb -> 'items') = 2, 'queda guardado con lo que tiene que llegar');
select pruebas.ok(public.enviar_pedido(current_setting('prueba.pe_p')::jsonb) ->> 'id' = current_setting('prueba.pe_1')::jsonb ->> 'id', 'la misma clave no lo repite');
select pruebas.ok(pruebas.a_pedir(current_setting('prueba.pe_a')) is null, 'lo que está en camino no se propone de nuevo');
select pruebas.ok(pruebas.a_pedir(current_setting('prueba.pe_b')) = 7, 'si no alcanza el mínimo, propone lo que falta (10 − 3)');
select pruebas.falla(format($$select public.enviar_pedido('{"clave": "%s", "proveedor_id": %s, "items": []}')$$, gen_random_uuid(), current_setting('prueba.re_prov')), 'no tiene productos', 'vacío no');
select pruebas.falla(format($$select public.enviar_pedido('{"clave": "%s", "proveedor_id": %s, "items": [{"producto_id": %s, "cantidad": 0}]}')$$, gen_random_uuid(), current_setting('prueba.re_prov'),
  current_setting('prueba.pe_a')), 'Revisá la cantidad', 'en cero no');

\echo == El empleado recibe contra el pedido
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla('select public.pedidos_enviados()', 'dueño|permiso', 'el empleado no ve los pedidos con costos');
select pruebas.ok((select count(*) = 1 and bool_and(not x ? 'items') from jsonb_array_elements(public.recepciones() -> 'pedidos') x where x ->> 'id' = current_setting('prueba.pe_1')::jsonb ->> 'id'),
  've que hay un pedido, sin las cantidades');
select pruebas.ok(public.comparar_pedido((current_setting('prueba.pe_1')::jsonb ->> 'id')::bigint)::text !~ 'costo', 'la comparación no trae costos');
select pruebas.falla(format($$select public.recibir_mercaderia('{"clave": "%s", "proveedor_id": %s, "pedido_id": %s, "items": [{"producto_id": %s, "cantidad": 1}]}')$$, gen_random_uuid(),
  current_setting('prueba.pe_otro'), current_setting('prueba.pe_1')::jsonb ->> 'id', current_setting('prueba.pe_a')), 'otro proveedor', 'un pedido de otro proveedor no');
select set_config('prueba.pe_r', public.recibir_mercaderia(jsonb_build_object('clave', gen_random_uuid(), 'proveedor_id', current_setting('prueba.re_prov'), 'pedido_id', current_setting('prueba.pe_1')::jsonb ->> 'id',
  'remito', 'R-200', 'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.pe_a'), 'cantidad', 15, 'rotos', 1),
  jsonb_build_object('producto_id', current_setting('prueba.pe_b'), 'cantidad', 3), jsonb_build_object('producto_id', current_setting('prueba.pe_c'), 'cantidad', 2)))) ->> 'id', false);
select pruebas.ok(public.comparar_pedido((current_setting('prueba.pe_1')::jsonb ->> 'id')::bigint) #> '{items,0,falta}' = '5'
  and jsonb_array_length(public.comparar_pedido((current_setting('prueba.pe_1')::jsonb ->> 'id')::bigint) -> 'items') = 1, 'siguen faltando 5 (lo roto no cuenta como recibido)');

select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.pe_2', public.pedido_enviado((current_setting('prueba.pe_1')::jsonb ->> 'id')::bigint)::text, false);
select pruebas.ok(current_setting('prueba.pe_2')::jsonb ->> 'estado' = 'abierto' and current_setting('prueba.pe_2')::jsonb #>> '{sin_pedir,0,nombre}' = 'Sal no pedida', 'sigue abierto, y se ve lo que vino sin pedir');
select pruebas.ok(public.compra(current_setting('prueba.pe_r')::bigint) #>> '{pedido,numero}' = current_setting('prueba.pe_1')::jsonb ->> 'numero', 'la compra dice de qué pedido es');
select pruebas.falla(format('select public.estado_pedido_enviado(%s, %L)', current_setting('prueba.pe_1')::jsonb ->> 'id', 'anulado'), 'Ya llegó', 'con algo recibido no se anula');

\echo == La próxima entrega, vinculada después desde Compras
select set_config('prueba.pe_c2', public.registrar_compra(jsonb_build_object('proveedor_id', current_setting('prueba.re_prov'), 'comprobante', 'A 0001-00000200',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.pe_a'), 'cantidad', 5, 'costo', 100)))) ->> 'id', false);
select pruebas.ok(public.vincular_pedido(current_setting('prueba.pe_c2')::bigint, (current_setting('prueba.pe_1')::jsonb ->> 'id')::bigint) -> 'pedido' <> 'null', 'se vincula una compra ya cargada');
select pruebas.ok(public.pedido_enviado((current_setting('prueba.pe_1')::jsonb ->> 'id')::bigint) ->> 'estado' = 'completo', 'con eso está completo');
select pruebas.ok(not exists (select 1 from jsonb_array_elements(public.recepciones() -> 'pedidos') x where x ->> 'id' = current_setting('prueba.pe_1')::jsonb ->> 'id'), 'y ya no se espera');
select public.anular_compra(current_setting('prueba.pe_c2')::bigint);
select pruebas.ok(public.pedido_enviado((current_setting('prueba.pe_1')::jsonb ->> 'id')::bigint) ->> 'estado' = 'abierto', 'si esa compra se anula, vuelve a faltar');
select pruebas.ok(public.vincular_pedido(current_setting('prueba.pe_r')::bigint, null) -> 'pedido' = 'null', 'se puede sacar el vínculo');
select pruebas.ok((public.pedido_enviado((current_setting('prueba.pe_1')::jsonb ->> 'id')::bigint) #>> '{items,0,recibido}')::numeric = 0, 'y deja de contar como recibido');
select public.vincular_pedido(current_setting('prueba.pe_r')::bigint, (current_setting('prueba.pe_1')::jsonb ->> 'id')::bigint);

\echo == Cerrar: lo que falta no va a venir
select pruebas.ok(pruebas.a_pedir(current_setting('prueba.pe_a')) is null, 'stock 15 y 5 en camino: no hace falta pedir');
select pruebas.ok(public.estado_pedido_enviado((current_setting('prueba.pe_1')::jsonb ->> 'id')::bigint, 'cerrado') ->> 'estado' = 'cerrado', 'se cierra');
select pruebas.falla(format('select public.vincular_pedido(%s, %s)', current_setting('prueba.pe_r'), current_setting('prueba.pe_1')::jsonb ->> 'id'), 'cerrado', 'cerrado no se vincula');
select pruebas.ok(public.estado_pedido_enviado((current_setting('prueba.pe_1')::jsonb ->> 'id')::bigint, 'abierto') ->> 'estado' = 'abierto', 'y se puede volver a abrir');

\echo == Otro negocio no lo ve ni lo toca
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.tok_a'));
select pruebas.ok(public.pedidos_enviados() = '[]'::jsonb, 'no los ve');
select pruebas.falla(format('select public.pedido_enviado(%s)', current_setting('prueba.pe_1')::jsonb ->> 'id'), 'Pedido no encontrado', 'ni uno');
select pruebas.falla(format('select public.comparar_pedido(%s)', current_setting('prueba.pe_1')::jsonb ->> 'id'), 'Pedido no encontrado', 'ni lo compara');
select pruebas.falla(format('select public.estado_pedido_enviado(%s, %L)', current_setting('prueba.pe_1')::jsonb ->> 'id', 'cerrado'), 'Pedido no encontrado', 'ni lo cierra');
select pruebas.falla('select 1 from public.pedidos_compra', 'permission denied', 'la tabla no se lee directo');
reset role;

\echo == Todas las pruebas de pedidos enviados dieron bien
