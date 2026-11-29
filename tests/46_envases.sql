-- =====================================================================
-- Pruebas: módulo de envases retornables (canje, comodato, depósito, venta, devolución y vacíos). Negocio C.
-- =====================================================================
-- atajos: mover envases del cliente de prueba y leer su saldo (se crean antes de pasar al rol de la app)
create function pruebas.mover(p_ent int, p_ret int, p_modo text default null) returns jsonb language sql as $$
  select public.mover_envases(jsonb_build_object('cliente_id', current_setting('prueba.env_cli'), 'tipo_id', current_setting('prueba.bidon'),
    'entregados', p_ent, 'retirados', p_ret, 'modo', p_modo));
$$;
create function pruebas.saldo(p_campo text) returns numeric language sql as $$
  select (public.envases_cliente(current_setting('prueba.env_cli')::bigint) -> 'saldos' -> 0 ->> p_campo)::numeric;
$$;

\echo == Sin el módulo no se puede
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.falla($$select public.envases()$$, 'no tiene el módulo', 'envases() sin el módulo');
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{envases}');

\echo == Tipos de envase
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.abrir_turno(0) where coalesce(public.estado_caja() -> 'turno', 'null') = 'null'::jsonb;
select set_config('prueba.bidon', public.guardar_envase_tipo('{"nombre": "Bidón 20 L", "modo": "comodato", "precio_deposito": 3000, "precio_venta": 8000}') ->> 'id', false);
select pruebas.falla($$select public.guardar_envase_tipo('{"nombre": " bidón 20 l "}')$$, 'Ya hay un envase', 'no repite nombres');
select pruebas.falla($$select public.guardar_envase_tipo('{"nombre": "Sifón", "modo": "deposito"}')$$, 'precio del depósito', 'con depósito pide el precio');
select set_config('prueba.env_cli', public.guardar_cliente('{"nombre": "Cliente de envases"}') ->> 'id', false);
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla($$select public.guardar_envase_tipo('{"nombre": "Garrafa"}')$$, 'dueño', 'la empleada no crea envases');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));

\echo == Entregas
select pruebas.ok((pruebas.mover(2, 0) ->> 'comodato')::int = 2, 'deja 2 sin retirar: quedan en comodato (la forma del envase)');
select pruebas.ok((select (r ->> 'comodato')::int = 0 and (r ->> 'importe')::numeric = 0 from pruebas.mover(2, 2) r), 'canje: deja 2 y retira 2, no cambia nada');
select pruebas.ok(pruebas.saldo('comodato') = 2, 'sigue con 2 en comodato');
select pruebas.ok((select (r ->> 'deposito')::int = 1 and (r ->> 'importe')::numeric = 3000 from pruebas.mover(1, 0, 'deposito') r), 'uno con depósito: cobra 3000');
select pruebas.ok((select (r ->> 'vendidos')::int = 1 and (r ->> 'importe')::numeric = 8000 from pruebas.mover(1, 0, 'venta') r), 'uno vendido: cobra 8000');
select pruebas.ok(pruebas.saldo('deposito') = 1 and pruebas.saldo('plata_deposito') = 3000 and pruebas.saldo('vendidos') = 1, 'saldo: 1 con depósito (3000) y 1 vendido');
reset role;
select pruebas.ok((select count(*) = 2 from public.caja where negocio_id = current_setting('prueba.neg_c')::uuid and tipo = 'ingreso'
  and concepto like '% Bidón 20 L · Cliente de envases' and monto in (3000, 8000)), 'el depósito y la venta entraron a la caja');
set local role authenticated;

\echo == Devoluciones
select pruebas.ok((select (r ->> 'comodato')::int = -2 and (r ->> 'deposito')::int = -1 and (r ->> 'importe')::numeric = -3000 from pruebas.mover(0, 3) r),
  'devuelve 3: primero los 2 prestados, después el del depósito (se le devuelven 3000)');
reset role;
select pruebas.ok((select count(*) = 1 from public.caja where negocio_id = current_setting('prueba.neg_c')::uuid and tipo = 'egreso'
  and concepto like 'Devolución de depósito%' and monto = 3000), 'la devolución del depósito salió de la caja');
set local role authenticated;
select pruebas.falla($$select pruebas.mover(0, 1)$$, 'tiene 0 envase', 'no puede devolver más de los que tiene');
select pruebas.falla($$select pruebas.mover(0, 0)$$, 'cuántos envases', 'sin cantidades');
select pruebas.falla($$select public.mover_envases(jsonb_build_object('cliente_id', current_setting('prueba.env_cli'), 'tipo_id', current_setting('prueba.bidon'),
  'entregados', 1, 'modo', 'deposito', 'forma', 'Fiado'))$$, 'Forma de pago inválida', 'el depósito no se fía');

\echo == Totales y vacíos del negocio
select pruebas.ok((select (t ->> 'comodato')::int = 0 and (t ->> 'deposito')::int = 0 and (t ->> 'plata_deposito')::numeric = 0 and (t ->> 'vacios')::int = 5
  from jsonb_array_elements(public.envases() -> 'tipos') t), 'nadie tiene bidones; el negocio juntó 5 vacíos');
select pruebas.ok((select (t ->> 'vacios')::int = 0 from jsonb_array_elements(public.ajuste_envases(current_setting('prueba.bidon')::bigint, -5, 'A llenar') -> 'tipos') t),
  'manda 5 a llenar: quedan 0 vacíos');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_cami'));
select pruebas.falla(format($$select public.ajuste_envases(%s, 3, 'compra')$$, current_setting('prueba.bidon')), 'dueño', 'la empleada no ajusta vacíos');

\echo == La forma habitual del cliente
select pruebas.ok(public.modo_envase_cliente(current_setting('prueba.env_cli')::bigint, 'deposito') ->> 'modo_envase' = 'deposito', 'la empleada le pone depósito');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.ok((pruebas.mover(1, 0) ->> 'deposito')::int = 1, 'sin decir la forma, usa la del cliente (depósito)');
select pruebas.ok(jsonb_array_length(public.envases() -> 'clientes') = 1, 'la lista de quién tiene envases lo muestra');
reset role;
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{}');

\echo == Todas las pruebas de envases dieron bien
