-- =====================================================================
-- Pruebas: panel de CarMa-Soft (solo las cuentas de plataforma_admins).
-- =====================================================================
insert into auth.users (id, aud, role, email, created_at, updated_at) values
  ('d0000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'admin@carmasoft.test', now(), now()),
  ('d0000000-0000-4000-8000-0000000000b7', 'authenticated', 'authenticated', 'dueno.panel@prueba.test', now(), now()),
  ('d0000000-0000-4000-8000-0000000000b8', 'authenticated', 'authenticated', 'local.panel@prueba.test', now(), now());

\echo == Sin estar en la lista, nadie entra
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000a1');
select pruebas.falla($$select public.plataforma_negocios()$$, 'no es de CarMa-Soft', 'una cuenta cualquiera');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.falla($$select public.plataforma_negocios()$$, 'no es de CarMa-Soft', 'la cuenta de un negocio (aunque sea dueño)');
select pruebas.falla(format($$select public.plataforma_rubro('%s', 'reparto')$$, current_setting('prueba.neg_c')), 'no es de CarMa-Soft', 'ni cambiar su propio rubro');
select pruebas.como(null);
select pruebas.falla($$select public.plataforma_negocios()$$, 'no es de CarMa-Soft', 'sin sesión');
select pruebas.falla($$insert into public.plataforma_admins (cuenta) values ('d0000000-0000-4000-8000-0000000000c3')$$, 'permission denied', 'nadie se agrega a la lista desde la app');
reset role;
insert into public.plataforma_admins (cuenta) values ('d0000000-0000-4000-8000-0000000000a1');

\echo == La cuenta de CarMa-Soft
set local role authenticated;
select pruebas.como('d0000000-0000-4000-8000-0000000000a1');
select pruebas.ok((select n ->> 'rubro' = 'almacen' and n ->> 'dueno' = 'dueno.c@prueba.test' and (n ->> 'usuarios')::int >= 2
  from jsonb_array_elements(public.plataforma_negocios()) n where n ->> 'id' = current_setting('prueba.neg_c')), 've los negocios, con su rubro, el dueño y los usuarios');
select pruebas.ok(public.plataforma_rubro(current_setting('prueba.neg_c')::uuid, 'reparto') ->> 'rubro' = 'reparto', 'cambia el rubro');
select pruebas.ok(public.plataforma_modulos(current_setting('prueba.neg_c')::uuid, '{reparto,envases,encargos}') -> 'modulos' = '["encargos", "envases", "reparto"]',
  'ajusta los módulos');
select pruebas.ok((public.plataforma_activo(current_setting('prueba.neg_c')::uuid, false) ->> 'activo')::boolean = false, 'suspende un negocio');
select pruebas.como('d0000000-0000-4000-8000-0000000000c3', current_setting('prueba.t_carla'));
select pruebas.falla($$select public.datos_inicio()$$, '.', 'el negocio suspendido no puede entrar');
select pruebas.como('d0000000-0000-4000-8000-0000000000a1');
select public.plataforma_activo(current_setting('prueba.neg_c')::uuid, true);
select public.plataforma_rubro(current_setting('prueba.neg_c')::uuid, 'almacen');

\echo == Alta de un negocio
select pruebas.falla($$select public.plataforma_alta_negocio('{"nombre": "Sodería E", "email_dueno": "nadie@prueba.test", "usuario": "Eva", "pin": "5555"}')$$,
  'No existe la cuenta', 'la cuenta del dueño tiene que existir');
select pruebas.falla($$select public.plataforma_alta_negocio('{"nombre": "Sodería E", "email_dueno": "dueno.panel@prueba.test", "usuario": "Eva", "pin": "55"}')$$,
  '4 a 8 números', 'PIN corto');
select set_config('prueba.neg_e', public.plataforma_alta_negocio('{"nombre": "Sodería E", "email_dueno": "dueno.panel@prueba.test", "email_pc": "local.panel@prueba.test",
  "usuario": "Eva", "pin": "5555", "rubro": "reparto"}') ->> 'id', false);
select pruebas.ok((select n ->> 'rubro' = 'reparto' and n ->> 'pc' = 'local.panel@prueba.test' and n -> 'modulos' = '["envases", "reparto"]'
  from jsonb_array_elements(public.plataforma_negocios()) n where n ->> 'id' = current_setting('prueba.neg_e')), 'queda dado de alta, con su rubro y las dos cuentas');
select pruebas.falla($$select public.plataforma_alta_negocio('{"nombre": "Otra", "email_dueno": "dueno.panel@prueba.test", "usuario": "X", "pin": "1234"}')$$,
  'ya pertenece', 'una cuenta no puede ser de dos negocios');
reset role;

\echo == Todas las pruebas del panel de CarMa-Soft dieron bien
