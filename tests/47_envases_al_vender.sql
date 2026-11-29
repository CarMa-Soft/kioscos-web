-- =====================================================================
-- Pruebas: envases al vender (registrar_venta con p_envases; productos.envase_tipo_id). Negocio C.
-- =====================================================================
-- atajos (se crean antes de pasar al rol de la app): vender sodas al cliente (o sin cliente) con envases y renglones de envase
create function pruebas.vender_soda(p_clave uuid, p_cant int, p_envases jsonb, p_cobro_envase numeric default 0, p_cliente boolean default true)
returns jsonb language sql as $$
  select public.registrar_venta(p_clave,
    jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.soda')::bigint, 'cantidad', p_cant))
      || case when p_cobro_envase > 0 then jsonb_build_array(jsonb_build_object('nombre', 'Envases', 'importe', p_cobro_envase, 'envase', true)) else '[]'::jsonb end,
    jsonb_build_array(jsonb_build_object('forma', 'Efectivo', 'base', p_cant * 500 + p_cobro_envase)),
    p_cliente_id => case when p_cliente then current_setting('prueba.sif_cli')::bigint end, p_envases => p_envases);
$$;
create function pruebas.envase_sif(p_ent int, p_ret int, p_modo text default null) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('tipo_id', current_setting('prueba.sif')::bigint, 'entregados', p_ent, 'retirados', p_ret, 'modo', p_modo));
$$;
create function pruebas.sif_cliente(p_campo text) returns numeric language sql as $$
  select (x ->> p_campo)::numeric from jsonb_array_elements(public.envases_cliente(current_setting('prueba.sif_cli')::bigint) -> 'saldos') x
    where (x ->> 'tipo_id')::bigint = current_setting('prueba.sif')::bigint;
$$;

select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{envases}');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.abrir_turno(0) where coalesce(public.estado_caja() -> 'turno', 'null') = 'null'::jsonb;
select set_config('prueba.sif', public.guardar_envase_tipo('{"nombre": "Sifón 1,5 L", "modo": "comodato", "precio_deposito": 1000, "precio_venta": 4000}') ->> 'id', false);
select set_config('prueba.soda', public.guardar_producto('{"nombre": "Soda sifón 1,5 L", "precio": 500}') ->> 'id', false);
select set_config('prueba.sif_cli', public.guardar_cliente('{"nombre": "Cliente de sifones"}') ->> 'id', false);

\echo == El envase del producto
select public.envase_producto(current_setting('prueba.soda')::bigint, current_setting('prueba.sif')::bigint);
select pruebas.ok(public.productos_con_envase() ->> current_setting('prueba.soda') = current_setting('prueba.sif'), 'la soda va en sifón');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla(format($$select public.envase_producto(%s, null)$$, current_setting('prueba.soda')), 'dueño', 'la empleada no lo cambia');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));

\echo == Canje dentro de la venta
select set_config('prueba.sv1', gen_random_uuid()::text, false);
select pruebas.ok((pruebas.vender_soda(current_setting('prueba.sv1')::uuid, 3, pruebas.envase_sif(3, 3)) ->> 'total')::numeric = 1500, 'vende 3 sodas y canjea 3 sifones');
reset role;
select pruebas.ok((select count(*) = 1 and sum(vacios) = 3 and sum(comodato) = 0 from public.envase_movs m join public.ventas v on v.id = m.venta_id
  where v.clave = current_setting('prueba.sv1')::uuid), 'el movimiento queda atado a la venta, con 3 vacíos');
set local role authenticated;
select pruebas.ok((pruebas.vender_soda(current_setting('prueba.sv1')::uuid, 3, pruebas.envase_sif(3, 3)) ->> 'repetida')::boolean, 'la misma venta otra vez: repetida');
reset role;
select pruebas.ok((select count(*) = 1 from public.envase_movs m join public.ventas v on v.id = m.venta_id where v.clave = current_setting('prueba.sv1')::uuid),
  'y no anota los envases dos veces');
set local role authenticated;

\echo == De más: comodato y depósito cobrado en la venta
select pruebas.ok((pruebas.vender_soda(gen_random_uuid(), 2, pruebas.envase_sif(2, 0)) ->> 'total')::numeric = 1000, 'deja 2 sin retirar: comodato, sin cobrar');
select pruebas.ok(pruebas.sif_cliente('comodato') = 2, 'el cliente tiene 2 sifones prestados');
select pruebas.ok((pruebas.vender_soda(gen_random_uuid(), 1, pruebas.envase_sif(1, 0, 'deposito'), 1000) ->> 'total')::numeric = 1500,
  'uno con depósito: el depósito se cobra en la venta (total 1500)');
select pruebas.ok(pruebas.sif_cliente('deposito') = 1 and pruebas.sif_cliente('plata_deposito') = 1000, 'queda 1 con depósito de 1000');
reset role;
select pruebas.ok(not exists (select 1 from public.caja where negocio_id = current_setting('prueba.neg_c')::uuid and concepto like 'Depósito de envases%Sifón%'),
  'el depósito no entra aparte a la caja (ya está en la venta)');
set local role authenticated;
select pruebas.falla($$select pruebas.vender_soda(gen_random_uuid(), 1, pruebas.envase_sif(1, 0, 'deposito'), 500)$$, 'no coincide', 'cobrar otro importe por el envase');
select pruebas.falla($$select pruebas.vender_soda(gen_random_uuid(), 1, pruebas.envase_sif(1, 0, 'comodato'), 700)$$, 'no coincide', 'cobrar un envase prestado');

\echo == Devuelve dentro de una venta
select pruebas.ok((pruebas.vender_soda(gen_random_uuid(), 1, pruebas.envase_sif(1, 4)) ->> 'total')::numeric = 500, 'deja 1 y trae 4: devuelve 3');
select pruebas.ok(pruebas.sif_cliente('comodato') = 0 and pruebas.sif_cliente('deposito') = 0, 'ya no tiene sifones');
reset role;
select pruebas.ok(exists (select 1 from public.caja where negocio_id = current_setting('prueba.neg_c')::uuid and tipo = 'egreso'
  and concepto like 'Devolución de depósito%Sifón%' and monto = 1000 and forma = 'Efectivo'), 'el depósito se le devuelve en efectivo, de la caja');
set local role authenticated;

\echo == Sin cliente
select pruebas.ok((pruebas.vender_soda(gen_random_uuid(), 2, pruebas.envase_sif(2, 2), 0, false) ->> 'total')::numeric = 1000, 'canje sin cliente');
select pruebas.ok((pruebas.vender_soda(gen_random_uuid(), 1, pruebas.envase_sif(1, 0, 'venta'), 4000, false) ->> 'total')::numeric = 4500, 'vende el sifón sin cliente');
select pruebas.falla($$select pruebas.vender_soda(gen_random_uuid(), 1, pruebas.envase_sif(1, 0, 'comodato'), 0, false)$$, 'elegir el cliente', 'prestar sin cliente');
select pruebas.falla($$select pruebas.vender_soda(gen_random_uuid(), 1, pruebas.envase_sif(0, 1), 0, false)$$, 'elegir el cliente', 'devolver sin cliente');
select pruebas.falla($$select public.mover_envases(jsonb_build_object('tipo_id', current_setting('prueba.sif'), 'entregados', 1))$$, 'Falta el cliente', 'fuera de una venta, siempre con cliente');

\echo == Sin el módulo, la venta con envases no pasa
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{}');
set local role authenticated;
select pruebas.falla($$select pruebas.vender_soda(gen_random_uuid(), 1, pruebas.envase_sif(1, 1))$$, 'no tiene el módulo', 'envases sin el módulo');
select pruebas.ok((pruebas.vender_soda(gen_random_uuid(), 1, null) ->> 'total')::numeric = 500, 'la venta común sigue igual');
reset role;

\echo == Todas las pruebas de envases al vender dieron bien
