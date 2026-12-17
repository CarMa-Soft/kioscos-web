-- =====================================================================
-- Pruebas: el reparto usa el día del negocio (hoy_negocio), no el del servidor (UTC). Negocio C.
-- Para que la prueba valga a cualquier hora, se le pone al negocio una zona horaria en la que hoy es otro día que en UTC:
-- antes de las 12 UTC, UTC−12 (ahí todavía es ayer: como las 21 a 24 hs de Argentina); después, UTC+14 (ahí ya es mañana).
-- =====================================================================
reset role;
select set_config('prueba.dn_mods', (select modulos::text from public.negocios where id = current_setting('prueba.neg_c')::uuid), false);
select public.admin_modulos(current_setting('prueba.neg_c')::uuid,
  (select array_agg(distinct m) from unnest(current_setting('prueba.dn_mods')::text[] || array['reparto']) m));
select set_config('prueba.dn_zona', coalesce((select valor::text from public.config where negocio_id = current_setting('prueba.neg_c')::uuid
  and clave = 'zona_horaria'), ''), false);
insert into public.config (negocio_id, clave, valor)
  values (current_setting('prueba.neg_c')::uuid, 'zona_horaria',
          to_jsonb(case when extract(hour from now() at time zone 'UTC') < 12 then 'Etc/GMT+12' else 'Etc/GMT-14' end))
  on conflict (negocio_id, clave) do update set valor = excluded.valor;
select set_config('prueba.dn_hoy', public.hoy_negocio(current_setting('prueba.neg_c')::uuid)::text, false);
select pruebas.ok(current_setting('prueba.dn_hoy')::date <> current_date, 'en la zona del negocio hoy es otro día que en el servidor');

set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select set_config('prueba.dn_rec', public.guardar_recorrido(jsonb_build_object('nombre', 'Día del negocio',
  'dias', jsonb_build_array(extract(isodow from current_setting('prueba.dn_hoy')::date)::int))) ->> 'id', false);
select set_config('prueba.dn_rec_utc', public.guardar_recorrido(jsonb_build_object('nombre', 'Día del servidor',
  'dias', jsonb_build_array(extract(isodow from current_date)::int))) ->> 'id', false);
select set_config('prueba.dn_cli', public.guardar_cliente('{"nombre": "Cliente día negocio"}') ->> 'id', false);
select set_config('prueba.dn_prod', public.guardar_producto('{"nombre": "Bidón día negocio", "precio": 1000}') ->> 'id', false);

\echo == Un pedido para hoy (el día del negocio) se acepta
select set_config('prueba.dn_ped', public.guardar_pedido_reparto(jsonb_build_object('cliente_id', current_setting('prueba.dn_cli'),
  'recorrido_id', current_setting('prueba.dn_rec'), 'fecha', current_setting('prueba.dn_hoy'),
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.dn_prod'), 'cantidad', 2)))) ->> 'id', false);
select pruebas.ok(current_setting('prueba.dn_ped')::bigint > 0, 'pedido para hoy del negocio: se anota');
select pruebas.falla(format($$select public.guardar_pedido_reparto(jsonb_build_object('cliente_id', %s, 'primero', true, 'fecha', %L,
  'items', jsonb_build_array(jsonb_build_object('producto_id', %s, 'cantidad', 1))))$$, current_setting('prueba.dn_cli'),
  (current_setting('prueba.dn_hoy')::date - 1)::text, current_setting('prueba.dn_prod')), 'La fecha ya pasó', 'ayer del negocio: ya pasó');

\echo == Toca hoy y la salida llevan la fecha del negocio
select pruebas.ok((select count(*) = 1 from jsonb_array_elements(public.salidas() -> 'hoy') x where (x ->> 'id')::bigint = current_setting('prueba.dn_rec')::bigint)
  and not exists (select 1 from jsonb_array_elements(public.salidas() -> 'hoy') x where (x ->> 'id')::bigint = current_setting('prueba.dn_rec_utc')::bigint),
  'toca hoy: el recorrido del día del negocio, no el del día del servidor');
select set_config('prueba.dn_sal', public.crear_salida(jsonb_build_object('recorrido_id', current_setting('prueba.dn_rec'))) ->> 'id', false);
select pruebas.ok((public.salida(current_setting('prueba.dn_sal')::bigint) ->> 'fecha') = current_setting('prueba.dn_hoy'), 'la salida queda con la fecha del negocio');
select pruebas.ok(exists (select 1 from jsonb_array_elements(public.salida(current_setting('prueba.dn_sal')::bigint) -> 'paradas') x
  where x ->> 'cliente' = 'Cliente día negocio'), 'el pedido de hoy entra en la salida de hoy');
select pruebas.ok((select (x ->> 'salida_id')::bigint = current_setting('prueba.dn_sal')::bigint from jsonb_array_elements(public.salidas() -> 'hoy') x
  where (x ->> 'id')::bigint = current_setting('prueba.dn_rec')::bigint), 'salidas() encuentra la salida de hoy del recorrido');
select set_config('prueba.dn_env', public.crear_envio(jsonb_build_object('cliente_id', current_setting('prueba.dn_cli'),
  'items', jsonb_build_array(jsonb_build_object('producto_id', current_setting('prueba.dn_prod'), 'cantidad', 1)))) ->> 'id', false);
select pruebas.ok((public.salida(current_setting('prueba.dn_env')::bigint) ->> 'fecha') = current_setting('prueba.dn_hoy'), 'el envío rápido también');

\echo == Se deja todo como estaba
select public.anular_salida(current_setting('prueba.dn_sal')::bigint);
select public.anular_salida(current_setting('prueba.dn_env')::bigint);
select public.cancelar_pedido_reparto((x ->> 'id')::bigint) from jsonb_array_elements(public.pedidos_reparto(current_setting('prueba.dn_cli')::bigint)) x
  where x ->> 'estado' in ('pendiente', 'en_salida');
reset role;
delete from public.config where negocio_id = current_setting('prueba.neg_c')::uuid and clave = 'zona_horaria';
insert into public.config (negocio_id, clave, valor)
  select current_setting('prueba.neg_c')::uuid, 'zona_horaria', current_setting('prueba.dn_zona')::jsonb where current_setting('prueba.dn_zona') <> '';
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, current_setting('prueba.dn_mods')::text[]);
