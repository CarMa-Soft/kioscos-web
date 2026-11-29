-- =====================================================================
-- Pruebas: módulos por negocio (los activa solo CarMa-Soft). Negocio C.
-- =====================================================================
\echo == De entrada, los módulos del almacén (rubro almacen)
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.ok(public.datos_inicio() -> 'negocio' -> 'modulos' = '["balanza", "catalogo_general", "encargos"]'::jsonb
  and public.datos_inicio() -> 'negocio' ->> 'rubro' = 'almacen', 'datos_inicio trae el rubro y los módulos (los del almacén)');
select pruebas.ok(not public.tiene_modulo('reparto'), 'no tiene reparto');
select pruebas.falla($$select public.requiere_modulo('reparto')$$, 'permission denied', 'requiere_modulo no se puede llamar desde la app');
select pruebas.falla($$select public.admin_modulos(public.mi_negocio(), '{reparto}')$$, 'permission denied', 'el negocio no se activa módulos');
reset role;

\echo == CarMa-Soft activa módulos
select pruebas.ok(public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{reparto,envases,reparto}') = '{envases,reparto}',
  'quedan los pedidos, sin repetir y ordenados');
select pruebas.falla($$select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{inventado}')$$, 'negocios_modulos_check', 'un módulo que no existe');
select pruebas.falla($$select public.admin_modulos('00000000-0000-4000-8000-000000000000', '{reparto}')$$, 'no encontrado', 'un negocio que no existe');
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.ok(public.datos_inicio() -> 'negocio' -> 'modulos' = '["envases", "reparto"]'::jsonb, 'datos_inicio los muestra');
select pruebas.ok(public.tiene_modulo('reparto') and public.tiene_modulo('envases'), 'tiene_modulo los ve');
reset role;
-- requiere_modulo (la usan las funciones de los módulos, que corren como dueñas)
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select public.requiere_modulo('reparto');
select pruebas.ok(true, 'requiere_modulo deja pasar con el módulo');
select public.admin_modulos(current_setting('prueba.neg_c')::uuid, '{}');
select pruebas.falla($$select public.requiere_modulo('reparto')$$, 'no tiene el módulo', 'requiere_modulo corta sin el módulo');
select pruebas.ok((select modulos = '{}' from public.negocios where id = current_setting('prueba.neg_c')::uuid), 'se pueden sacar todos');

\echo == Todas las pruebas de módulos dieron bien
