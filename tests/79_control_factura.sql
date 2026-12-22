-- =====================================================================
-- Pruebas: control de lo recibido contra la factura y reclamos al proveedor. Negocio C: Carla (dueña) y Cami (empleada).
-- (las funciones "stable" no ven lo que se guardó en la misma sentencia: por eso se guarda y se mira en dos pasos)
-- =====================================================================
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.cf_prov', public.guardar_proveedor('{"nombre": "Proveedor que factura de más"}') ->> 'id', false);
select set_config('prueba.cf_a', public.guardar_producto('{"nombre": "Yerba control", "precio": 200, "costo": 100}') ->> 'id', false);
select set_config('prueba.cf_b', public.guardar_producto('{"nombre": "Azúcar control", "precio": 80, "costo": 50}') ->> 'id', false);
select set_config('prueba.cf_c', public.recibir_mercaderia(jsonb_build_object('clave', gen_random_uuid(), 'proveedor_id', current_setting('prueba.cf_prov'), 'remito', 'R-300',
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.cf_a'), 'cantidad', 10, 'rotos', 2), jsonb_build_object('producto_id', current_setting('prueba.cf_b'), 'cantidad', 5)))) ->> 'id', false);

\echo == Cargar la factura con diferencias
select pruebas.falla(format('select public.guardar_reclamo(%s, 100, null)', current_setting('prueba.cf_c')), 'Primero cargá la factura', 'sin factura no hay reclamo');
select set_config('prueba.cf_ia', (select i ->> 'id' from jsonb_array_elements(public.compra(current_setting('prueba.cf_c')::bigint) -> 'items') i where i ->> 'producto_id' = current_setting('prueba.cf_a')), false);
select set_config('prueba.cf_ib', (select i ->> 'id' from jsonb_array_elements(public.compra(current_setting('prueba.cf_c')::bigint) -> 'items') i where i ->> 'producto_id' = current_setting('prueba.cf_b')), false);
select pruebas.falla(format($$select public.cargar_factura_compra('{"id": %s, "comprobante": "A 1", "items": [{"id": %s, "facturado": -1, "costo": 1}]}')$$, current_setting('prueba.cf_c'), current_setting('prueba.cf_ia')),
  'no puede ser negativa', 'facturado negativo no');
select pruebas.falla(format($$select public.cargar_factura_compra('{"id": %s, "comprobante": "A 1", "items": [], "extras": [{"nombre": "", "cantidad": 1, "costo": 1}]}')$$, current_setting('prueba.cf_c')),
  'no llegó', 'lo que no llegó lleva nombre');
select pruebas.falla(format($$select public.cargar_factura_compra('{"id": %s, "comprobante": "A 1", "items": [], "reclamo": {"monto": 99999}}')$$, current_setting('prueba.cf_c')),
  'mayor que la factura', 'el reclamo no supera la factura');
select set_config('prueba.cf_r', public.cargar_factura_compra(jsonb_build_object('id', current_setting('prueba.cf_c'), 'comprobante', 'A 0001-00000300',
  'items', jsonb_build_array(jsonb_build_object('id', current_setting('prueba.cf_ia'), 'facturado', 12, 'costo', 110), jsonb_build_object('id', current_setting('prueba.cf_ib'), 'facturado', 5, 'costo', 50)),
  'extras', '[{"nombre": "Aceite que no vino", "cantidad": 1, "costo": 200}]'::jsonb, 'reclamo', '{"monto": 420, "motivo": "2 yerbas rotas y un aceite"}'::jsonb))::text, false);
select pruebas.ok((current_setting('prueba.cf_r')::jsonb ->> 'total')::numeric = 1770, 'el total es el de la factura: 12 × 110 + 5 × 50 + 200');
select pruebas.ok((select (i ->> 'facturado')::numeric = 12 and (i ->> 'cantidad')::numeric = 10 from jsonb_array_elements(current_setting('prueba.cf_r')::jsonb -> 'items') i where i ->> 'id' = current_setting('prueba.cf_ia')), 'queda lo que entró y lo que facturaron');
select pruebas.ok((select i -> 'facturado' = 'null' from jsonb_array_elements(current_setting('prueba.cf_r')::jsonb -> 'items') i where i ->> 'id' = current_setting('prueba.cf_ib')), 'si es igual, no se anota nada');
select pruebas.ok(current_setting('prueba.cf_r')::jsonb #>> '{factura_extra,0,nombre}' = 'Aceite que no vino', 'queda lo que facturaron y no llegó');
select pruebas.ok((select (p ->> 'stock')::numeric = 10 and (p ->> 'costo')::numeric = 110 from jsonb_array_elements(public.catalogo() -> 'productos') p where p ->> 'id' = current_setting('prueba.cf_a')), 'el stock no cambia y el costo sí');
select pruebas.ok(pruebas.pendiente(current_setting('prueba.cf_prov')::bigint, current_setting('prueba.cf_c'), null) = 1770 and pruebas.cuadra(current_setting('prueba.cf_prov')::bigint),
  'se debe la factura completa hasta que llegue la nota de crédito');
select set_config('prueba.cf_q', (current_setting('prueba.cf_r')::jsonb #>> '{reclamos,0,id}'), false);
select pruebas.ok((select (x ->> 'reclamo')::numeric = 420 from jsonb_array_elements(public.compras()) x where x ->> 'id' = current_setting('prueba.cf_c')), 'en la lista se ve el reclamo pendiente');
select pruebas.ok(jsonb_array_length(public.guardar_reclamo(current_setting('prueba.cf_c')::bigint, 430, 'corregido') -> 'reclamos') = 1, 'cambiarlo no agrega otro');

\echo == Llega la nota de crédito
select pruebas.falla(format('select public.resolver_reclamo(%s, 5000)', current_setting('prueba.cf_q')), 'mayor que la factura', 'la nota no supera la factura');
select pruebas.ok(public.resolver_reclamo(current_setting('prueba.cf_q')::bigint, 400, 'NC A 0001-00000007') #>> '{reclamos,0,estado}' = 'acreditado', 'se acredita, aunque sea por otro importe');
select pruebas.ok(pruebas.pendiente(current_setting('prueba.cf_prov')::bigint, current_setting('prueba.cf_c'), null) = 1370 and pruebas.cuadra(current_setting('prueba.cf_prov')::bigint), 'baja lo que se debe');
select pruebas.falla(format('select public.resolver_reclamo(%s, 1)', current_setting('prueba.cf_q')), 'ya está resuelto', 'dos veces no');
select pruebas.ok(public.reabrir_reclamo(current_setting('prueba.cf_q')::bigint) #>> '{reclamos,0,estado}' = 'pendiente', 'se puede deshacer');
select pruebas.ok(pruebas.pendiente(current_setting('prueba.cf_prov')::bigint, current_setting('prueba.cf_c'), null) = 1770, 'y la deuda vuelve');

\echo == Con la factura ya pagada, queda a favor
select public.pagar_proveedor(current_setting('prueba.cf_prov')::bigint, 1770, false, 'Banco', null, jsonb_build_array(jsonb_build_object('compra_id', current_setting('prueba.cf_c')::bigint, 'monto', 1770)));
select public.resolver_reclamo(current_setting('prueba.cf_q')::bigint, 430, null);
select pruebas.ok((public.cuenta_proveedor(current_setting('prueba.cf_prov')::bigint) ->> 'sin_aplicar')::numeric = 430 and pruebas.cuadra(current_setting('prueba.cf_prov')::bigint), 'los 430 quedan a favor');

\echo == El proveedor no lo reconoce
select public.guardar_reclamo(current_setting('prueba.cf_c')::bigint, 50, 'otro');
select pruebas.falla(format('select public.reabrir_reclamo(%s)', current_setting('prueba.cf_q')), 'otro reclamo pendiente', 'uno pendiente por vez');
select set_config('prueba.cf_q2', (select q ->> 'id' from jsonb_array_elements(public.compra(current_setting('prueba.cf_c')::bigint) -> 'reclamos') q where q ->> 'estado' = 'pendiente'), false);
select pruebas.ok(public.resolver_reclamo(current_setting('prueba.cf_q2')::bigint, 0) #>> '{reclamos,1,estado}' = 'descartado', 'se cierra sin acreditar');
select pruebas.ok((public.cuenta_proveedor(current_setting('prueba.cf_prov')::bigint) ->> 'sin_aplicar')::numeric = 430, 'y la cuenta no cambia');
select public.anular_compra(current_setting('prueba.cf_c')::bigint);
select pruebas.ok(pruebas.cuadra(current_setting('prueba.cf_prov')::bigint), 'anulada la compra, la cuenta cuadra');

\echo == Permisos
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla(format('select public.guardar_reclamo(%s, 1, null)', current_setting('prueba.cf_c')), 'dueño|permiso', 'el empleado no reclama');
select pruebas.falla(format('select public.resolver_reclamo(%s, 1)', current_setting('prueba.cf_q')), 'dueño|permiso', 'ni acredita');
select pruebas.como('a0000000-0000-4000-8000-0000000000c1', current_setting('prueba.tok_a'));
select pruebas.falla(format('select public.resolver_reclamo(%s, 1)', current_setting('prueba.cf_q')), 'Reclamo no encontrado', 'otro negocio no');
select pruebas.falla(format('select public.reabrir_reclamo(%s)', current_setting('prueba.cf_q')), 'Reclamo no encontrado', 'ni lo reabre');
select pruebas.falla('select 1 from public.reclamos_compra', 'permission denied', 'la tabla no se lee directo');
reset role;

\echo == Todas las pruebas del control de la factura dieron bien
