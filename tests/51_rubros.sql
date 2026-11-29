-- =====================================================================
-- Pruebas: rubros (el tipo de negocio como plantilla de módulos). Negocio C.
-- =====================================================================
\echo == El rubro reparto
select public.admin_rubro(current_setting('prueba.neg_c')::uuid, 'almacen');
-- el negocio eligió sus formas de pago sin "Transferencia"
update public.config set valor = '["Efectivo", "Débito"]' where negocio_id = current_setting('prueba.neg_c')::uuid and clave = 'formas_pago';
insert into public.config (negocio_id, clave, valor) select current_setting('prueba.neg_c')::uuid, 'formas_pago', '["Efectivo", "Débito"]'
  where not exists (select 1 from public.config where negocio_id = current_setting('prueba.neg_c')::uuid and clave = 'formas_pago');
select pruebas.ok(public.admin_rubro(current_setting('prueba.neg_c')::uuid, 'reparto') = '{"rubro": "reparto", "modulos": ["envases", "reparto"]}',
  'reparto: sus módulos (envases y reparto), sin balanza, catálogo general ni encargos');
select pruebas.ok((select valor ? 'Transferencia' from public.config where negocio_id = current_setting('prueba.neg_c')::uuid and clave = 'formas_pago'),
  'y le suma la forma de pago Transferencia');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.ok(public.datos_inicio() -> 'negocio' ->> 'rubro' = 'reparto' and public.tiene_modulo('reparto') and not public.tiene_modulo('balanza'),
  'la app lo ve');
select pruebas.falla(format($$select public.admin_rubro('%s', 'almacen')$$, current_setting('prueba.neg_c')), 'permission denied', 'el negocio no cambia su rubro');
reset role;

\echo == Otros casos
select pruebas.falla(format($$select public.admin_rubro('%s', 'libreria')$$, current_setting('prueba.neg_c')), 'Rubro desconocido', 'un rubro que todavía no existe');
select pruebas.falla($$select public.admin_rubro('00000000-0000-4000-8000-000000000000', 'almacen')$$, 'no encontrado', 'un negocio que no existe');
select pruebas.ok(public.admin_rubro(current_setting('prueba.neg_c')::uuid, 'almacen') ->> 'rubro' = 'almacen', 'vuelve a almacén');
select pruebas.ok((select modulos = '{balanza,catalogo_general,encargos}' from public.negocios where id = current_setting('prueba.neg_c')::uuid), 'con los módulos del almacén');

\echo == Todas las pruebas de rubros dieron bien
