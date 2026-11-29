-- =====================================================================
-- Clientes: ficha más completa (como en GScom). Además de lo que ya tenía: DNI o CUIT, email, localidad y condición frente al
-- IVA. Los datos fiscales usan LOS CÓDIGOS DE ARCA, los mismos de la factura electrónica, para que la ficha del cliente sea el
-- ÚNICO lugar de esos datos (la factura los lee con cliente_fiscal):
--   doc_tipo: 96 DNI, 80 CUIT (sale del largo del número; el CUIT se controla con su dígito verificador)
--   condicion_iva: 5 consumidor final (de entrada), 6 monotributo, 1 responsable inscripto, 4 exento, 13 monotributo social,
--     15 IVA no alcanzado, 16 monotributo trabajador independiente promovido. Distinta de consumidor final: hace falta el CUIT.
-- =====================================================================
alter table public.clientes
  add column doc_tipo smallint check (doc_tipo in (80, 96)),
  add column documento text check (documento ~ '^[0-9]{7,11}$'),
  add column email text check (length(email) <= 120),
  add column localidad text check (length(localidad) <= 80),
  add column condicion_iva smallint not null default 5 check (condicion_iva in (1, 4, 5, 6, 13, 15, 16)),
  add constraint clientes_documento_tipo check ((doc_tipo is null) = (documento is null)
    and (doc_tipo is distinct from 96 or length(documento) in (7, 8)) and (doc_tipo is distinct from 80 or length(documento) = 11));

-- ¿Es un CUIT válido? (11 números con el dígito verificador de ARCA)
create or replace function public.es_cuit(p text)
returns boolean language plpgsql immutable set search_path = '' as $$
declare d text := regexp_replace(coalesce(p, ''), '\D', '', 'g'); s integer := 0; k integer; v integer;
begin
  if length(d) <> 11 then return false; end if;
  for k in 1..10 loop s := s + substr(d, k, 1)::integer * (array[5, 4, 3, 2, 7, 6, 5, 4, 3, 2])[k]; end loop;
  v := 11 - (s % 11);
  v := case v when 11 then 0 when 10 then 9 else v end;
  return v = substr(d, 11, 1)::integer;
end;
$$;

create or replace function public.cliente_json(c public.clientes)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'nombre', c.nombre, 'telefono', c.telefono, 'direccion', c.direccion,
    'limite', c.limite, 'plazo', c.plazo, 'vence_dia', c.vence_dia, 'notas', c.notas, 'activo', c.activo,
    'doc_tipo', c.doc_tipo, 'documento', c.documento, 'email', c.email, 'localidad', c.localidad, 'condicion_iva', c.condicion_iva, 'saldo', public.saldo_cliente(c.id));
$$;

create or replace function public.guardar_cliente(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_id bigint := nullif(p ->> 'id', '')::bigint;
  v_nombre text := btrim(coalesce(p ->> 'nombre', '')); v_limite numeric := round(public.num(p, 'limite', 'Límite'), 2);
  v_hay_plazo boolean := p ? 'plazo'; v_plazo numeric := public.num(p, 'plazo', 'Plazo');
  v_hay_dia boolean := p ? 'vence_dia'; v_dia numeric := public.num(p, 'vence_dia', 'Día de vencimiento');
  c public.clientes; r public.clientes;
  -- datos fiscales, con los códigos de ARCA (los mismos de la factura electrónica)
  v_doc text := nullif(regexp_replace(coalesce(p ->> 'documento', ''), '\D', '', 'g'), '');
  v_tipo smallint; v_iva smallint := coalesce(nullif(p ->> 'condicion_iva', '')::smallint, 5);
  v_email text := nullif(lower(btrim(coalesce(p ->> 'email', ''))), '');
begin
  perform public.requiere_usuario();
  if v_nombre = '' then raise exception 'Falta el nombre' using errcode = '22023'; end if;
  if v_doc is not null then
    v_tipo := case length(v_doc) when 7 then 96 when 8 then 96 when 11 then 80 end;
    if v_tipo is null then raise exception 'El DNI tiene 7 u 8 números y el CUIT 11' using errcode = '22023'; end if;
    if v_tipo = 80 and not public.es_cuit(v_doc) then raise exception 'El CUIT no es válido (revisá los números)' using errcode = '22023'; end if;
  end if;
  if v_iva not in (1, 4, 5, 6, 13, 15, 16) then raise exception 'Condición frente al IVA inválida' using errcode = '22023'; end if;
  if v_iva <> 5 and v_tipo is distinct from 80 then
    raise exception 'Para una condición distinta de consumidor final hace falta el CUIT' using errcode = '22023';
  end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Revisá el email' using errcode = '22023'; end if;
  if v_limite < 0 then raise exception 'El límite no puede ser negativo' using errcode = '22023'; end if;
  if v_plazo is not null and (v_plazo < 0 or v_plazo > 365 or v_plazo <> trunc(v_plazo)) then
    raise exception 'El plazo tiene que ser de 0 a 365 días' using errcode = '22023';
  end if;
  if v_dia is not null and (v_dia < 1 or v_dia > 28 or v_dia <> trunc(v_dia)) then
    raise exception 'El día de vencimiento tiene que ser del 1 al 28' using errcode = '22023';
  end if;
  if exists (select 1 from public.clientes where negocio_id = v_neg and activo and lower(btrim(nombre)) = lower(v_nombre) and id is distinct from v_id) then
    raise exception 'Ya hay un cliente con ese nombre' using errcode = '23505';
  end if;
  if v_id is not null then c := public.requiere_cliente(v_id); end if;
  if not public.es_admin() and v_limite is distinct from coalesce(c.limite, 0) and v_limite is not null then
    raise exception 'El límite de fiado lo cambia solo el dueño' using errcode = '42501';
  end if;
  if not public.es_admin() and v_hay_plazo and v_plazo::integer is distinct from c.plazo then
    raise exception 'El plazo lo cambia solo el dueño' using errcode = '42501';
  end if;
  if not public.es_admin() and v_hay_dia and v_dia::integer is distinct from c.vence_dia then
    raise exception 'El plazo lo cambia solo el dueño' using errcode = '42501';
  end if;
  if v_id is null then
    insert into public.clientes (negocio_id, nombre, telefono, direccion, limite, plazo, vence_dia, notas, doc_tipo, documento, email, localidad, condicion_iva)
      values (v_neg, v_nombre, nullif(btrim(p ->> 'telefono'), ''), nullif(btrim(p ->> 'direccion'), ''), coalesce(v_limite, 0),
        case when v_hay_plazo then v_plazo::integer end, case when v_hay_dia then v_dia::integer end, nullif(btrim(p ->> 'notas'), ''),
        v_tipo, v_doc, v_email, nullif(left(btrim(coalesce(p ->> 'localidad', '')), 80), ''), v_iva)
      returning * into r;
  else
    update public.clientes set nombre = v_nombre, telefono = nullif(btrim(p ->> 'telefono'), ''), direccion = nullif(btrim(p ->> 'direccion'), ''),
        limite = coalesce(v_limite, limite), plazo = case when v_hay_plazo then v_plazo::integer else plazo end,
        vence_dia = case when v_hay_dia then v_dia::integer else vence_dia end, notas = nullif(btrim(p ->> 'notas'), ''),
        -- los datos nuevos solo si vienen (otras pantallas guardan el cliente sin ellos)
        doc_tipo = case when p ? 'documento' then v_tipo else doc_tipo end, documento = case when p ? 'documento' then v_doc else documento end,
        condicion_iva = case when p ? 'condicion_iva' or p ? 'documento' then v_iva else condicion_iva end,
        email = case when p ? 'email' then v_email else email end,
        localidad = case when p ? 'localidad' then nullif(left(btrim(coalesce(p ->> 'localidad', '')), 80), '') else localidad end
      where id = v_id returning * into r;
    -- con otro plazo cambian los vencimientos (se calculan al mostrarlos); lo aplicado no cambia
  end if;
  return public.cliente_json(r);
end;
$$;

-- Los datos del cliente para facturar, con la misma forma que usa la factura electrónica:
-- { doc_tipo, doc_nro, condicion_iva, nombre, domicilio }, o null si el cliente no tiene documento.
create or replace function public.cliente_fiscal(p_cliente_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when c.documento is not null then jsonb_build_object('doc_tipo', c.doc_tipo, 'doc_nro', c.documento,
      'condicion_iva', c.condicion_iva, 'nombre', c.nombre,
      'domicilio', left(concat_ws(', ', nullif(c.direccion, ''), nullif(c.localidad, '')), 120)) end
    from public.clientes c where c.id = p_cliente_id;
$$;

revoke all on function public.cliente_fiscal(bigint) from public, anon, authenticated;
revoke all on function public.es_cuit(text) from public, anon;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 59, 'hora', now());
$$;
