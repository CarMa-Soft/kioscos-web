-- =====================================================================
-- Motivos de entradas y salidas de mercadería: ya no se editan en Ajustes. La lista son los de fábrica, más los que el
-- negocio ya usó o tenía cargados, con "Otro" al final. Un motivo nuevo se escribe en la misma pantalla ("＋ Otro
-- motivo…") y desde ahí aparece en la lista. registrar_remito ya acepta cualquier texto.
-- Se sacan "Ajuste de inventario (sobrante/faltante)": corregir el número contado es "Ajustar stock" (Conteo).
-- guardar_motivos_remito queda en la base sin uso.
-- =====================================================================
create or replace function public.motivos_remito(p_neg uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  with fab(tipo, motivo, orden) as (values
      ('ingreso', 'Transferencia desde otro local', 1),
      ('egreso', 'Vencido', 1), ('egreso', 'Roto / dañado', 2), ('egreso', 'Consumo propio', 3), ('egreso', 'Robo / faltante', 4),
      ('egreso', 'Transferencia a otro local', 5), ('egreso', 'Muestra / regalo', 6)),
  propios as (
    select r.tipo, r.motivo from public.remitos r where r.negocio_id = p_neg
    union
    select t.tipo, x.motivo from public.config c
      cross join (values ('ingreso'), ('egreso')) t(tipo)
      cross join lateral jsonb_array_elements_text(case when jsonb_typeof(c.valor -> t.tipo) = 'array' then c.valor -> t.tipo else '[]'::jsonb end) x(motivo)
      where c.negocio_id = p_neg and c.clave = 'motivos_remito' and jsonb_typeof(c.valor) = 'object'),
  lista as (
    select tipo, motivo, 0 as g, orden from fab
    union all
    select distinct p.tipo, btrim(p.motivo), 1, 0 from propios p
      where btrim(p.motivo) <> '' and btrim(p.motivo) not ilike 'Ajuste de inventario%' and lower(btrim(p.motivo)) <> 'otro'
        and not exists (select 1 from fab f where f.tipo = p.tipo and lower(f.motivo) = lower(btrim(p.motivo)))
    union all
    select t, 'Otro', 2, 0 from (values ('ingreso'), ('egreso')) v(t))
  select jsonb_build_object(
    'ingreso', (select jsonb_agg(motivo order by g, orden, lower(motivo)) from lista where tipo = 'ingreso'),
    'egreso', (select jsonb_agg(motivo order by g, orden, lower(motivo)) from lista where tipo = 'egreso'));
$$;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 64, 'hora', now());
$$;
