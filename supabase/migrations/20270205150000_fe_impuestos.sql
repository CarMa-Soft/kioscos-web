-- =====================================================================
-- Factura electrónica (ARCA), etapa 3, parte 1: los impuestos de cada producto (para los responsables inscriptos). Todavía no los usa
-- ninguna factura. No cambia productos ni guardar_producto: van en fe_productos.
--   iva: la alícuota del producto, 'exento' o 'no_gravado'. Sin fila o en null: sin definir (vale fe_config.iva_defecto).
--   internos: los impuestos internos incluidos en el precio, en % del precio de venta o en pesos por unidad (o por kilo).
-- =====================================================================
create or replace function public.fe_iva_valido(p text)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p in ('21', '10.5', '27', '5', '2.5', '0', 'exento', 'no_gravado'), false);
$$;

create table public.fe_productos (
  producto_id bigint primary key,
  negocio_id uuid not null,
  iva text check (iva is null or public.fe_iva_valido(iva)),
  internos_tipo text check (internos_tipo in ('pct', 'monto')),
  internos numeric(14, 4) check (internos > 0),
  actualizado timestamptz not null default now(),
  foreign key (producto_id, negocio_id) references public.productos (id, negocio_id) on delete cascade,
  check ((internos_tipo is null) = (internos is null)),
  check (internos_tipo is distinct from 'pct' or internos < 100),
  check (iva is not null or internos is not null)
);
create index fe_productos_negocio on public.fe_productos (negocio_id);
alter table public.fe_productos enable row level security;
revoke all on public.fe_productos from public, anon, authenticated, service_role;

alter table public.fe_config add column iva_defecto text not null default '21' check (public.fe_iva_valido(iva_defecto));

-- La pantalla (solo el dueño): el valor del negocio y lo definido de cada producto
create or replace function public.fe_impuestos()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno();
begin
  return jsonb_build_object(
    'condicion_iva', (select c.condicion_iva from public.fe_config c where c.negocio_id = v_neg),
    'iva_defecto', coalesce((select c.iva_defecto from public.fe_config c where c.negocio_id = v_neg), '21'),
    'productos', coalesce((select jsonb_object_agg(p.producto_id, jsonb_build_object('iva', p.iva, 'internos_tipo', p.internos_tipo, 'internos', p.internos))
                             from public.fe_productos p where p.negocio_id = v_neg), '{}'::jsonb));
end;
$$;

create or replace function public.fe_guardar_iva_defecto(p_iva text)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno();
begin
  if not public.fe_iva_valido(p_iva) then raise exception 'La alícuota de IVA no es válida' using errcode = '22023'; end if;
  insert into public.fe_config (negocio_id, iva_defecto) values (v_neg, p_iva) on conflict (negocio_id) do update set iva_defecto = excluded.iva_defecto, actualizado = now();
end;
$$;

-- Pone impuestos a varios productos: { ids: [...], iva?: '21' | ... | null (sin definir), internos?: { tipo, valor } | null (no tiene) }.
-- Solo cambia lo que viene. Todo o nada. Devuelve cuántos.
create or replace function public.fe_guardar_impuestos(p jsonb)
returns integer language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.fe_requiere_dueno(); v_ids bigint[]; v_hay_iva boolean := p ? 'iva'; v_hay_int boolean := p ? 'internos';
  v_iva text := p ->> 'iva'; v_tipo text; v_valor numeric; v_n integer;
begin
  if jsonb_typeof(p -> 'ids') is distinct from 'array' or jsonb_array_length(p -> 'ids') = 0 then raise exception 'Elegí los productos' using errcode = '22023'; end if;
  if jsonb_array_length(p -> 'ids') > 20000 then raise exception 'Son demasiados productos' using errcode = '22023'; end if;
  if not (v_hay_iva or v_hay_int) then raise exception 'Elegí qué se cambia' using errcode = '22023'; end if;
  if v_iva is not null and not public.fe_iva_valido(v_iva) then raise exception 'La alícuota de IVA no es válida' using errcode = '22023'; end if;
  if v_hay_int and jsonb_typeof(p -> 'internos') = 'object' then
    v_tipo := p -> 'internos' ->> 'tipo';
    v_valor := round(public.num(p -> 'internos', 'valor', 'Impuestos internos'), 4);
    if v_tipo is null or v_tipo not in ('pct', 'monto') then raise exception 'Elegí si los impuestos internos son un porcentaje o un importe' using errcode = '22023'; end if;
    if v_valor is null or v_valor <= 0 then raise exception 'Poné cuánto son los impuestos internos' using errcode = '22023'; end if;
    if v_tipo = 'pct' and v_valor >= 100 then raise exception 'Los impuestos internos tienen que ser menos del 100%% del precio' using errcode = '22023'; end if;
  elsif v_hay_int and jsonb_typeof(p -> 'internos') <> 'null' then
    raise exception 'Los impuestos internos no son válidos' using errcode = '22023';
  end if;
  select array_agg(distinct x::bigint) into v_ids from jsonb_array_elements_text(p -> 'ids') x;
  select count(*) into v_n from public.productos where negocio_id = v_neg and id = any (v_ids);
  if v_n <> cardinality(v_ids) then raise exception 'Hay un producto que no existe' using errcode = 'P0002'; end if;

  -- lo que quedaría sin nada se borra (sin definir y sin internos)
  delete from public.fe_productos f where f.negocio_id = v_neg and f.producto_id = any (v_ids)
    and (case when v_hay_iva then v_iva else f.iva end) is null and (case when v_hay_int then v_valor else f.internos end) is null;
  update public.fe_productos f set iva = case when v_hay_iva then v_iva else f.iva end, internos_tipo = case when v_hay_int then v_tipo else f.internos_tipo end,
      internos = case when v_hay_int then v_valor else f.internos end, actualizado = now()
    where f.negocio_id = v_neg and f.producto_id = any (v_ids);
  if v_iva is not null or v_valor is not null then
    insert into public.fe_productos (producto_id, negocio_id, iva, internos_tipo, internos)
      select x, v_neg, v_iva, v_tipo, v_valor from unnest(v_ids) x on conflict (producto_id) do nothing;
  end if;
  return v_n;
end;
$$;

revoke all on function public.fe_iva_valido(text), public.fe_impuestos(), public.fe_guardar_iva_defecto(text), public.fe_guardar_impuestos(jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.fe_impuestos(), public.fe_guardar_iva_defecto(text), public.fe_guardar_impuestos(jsonb) to authenticated;
