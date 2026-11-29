-- =====================================================================
-- Factura electrónica (ARCA), etapa 1: configuración, certificado y acceso. Todavía no emite nada.
--   - Solo para los negocios con el módulo factura_electronica, y apagada hasta que el dueño la activa (fe_config.activa).
--   - SOLO HOMOLOGACIÓN: la base no deja otro entorno (el check de fe_config, fe_certificados y fe_tickets).
--   - La clave privada y el ticket de acceso los cifra la función "arca" (AES-256-GCM, con la clave maestra de sus secretos):
--     acá se guardan cifrados, sin ningún permiso para la app, y tampoco sirven en la copia de seguridad.
--   - fe_srv_*: solo las llama la función "arca" (con la clave de servicio), después de que fe_permiso() controló al usuario.
-- =====================================================================
create table public.fe_config (
  negocio_id uuid primary key references public.negocios (id) on delete cascade,
  activa boolean not null default false,
  entorno text not null default 'homologacion' check (entorno = 'homologacion'),
  cuit text check (cuit ~ '^\d{11}$'),                       -- el emisor (solo números)
  razon_social text not null default '',
  condicion_iva text check (condicion_iva in ('monotributo', 'responsable_inscripto', 'exento')),
  punto_venta integer check (punto_venta between 1 and 99998),
  iibb text not null default '',
  inicio_actividades date,
  domicilio text not null default '',
  modo text not null default 'ticket' check (modo in ('ticket', 'factura', 'forma')),   -- qué viene marcado al cobrar
  formas_factura text[] not null default '{}',               -- con modo 'forma': con estas formas de pago viene marcada Factura
  actualizado timestamptz not null default now()
);

create table public.fe_certificados (
  id uuid primary key,                                       -- lo genera la función: va en el cifrado de la clave
  negocio_id uuid not null references public.negocios (id) on delete cascade,
  entorno text not null default 'homologacion' check (entorno = 'homologacion'),
  alias text not null check (alias ~ '^[a-zA-Z0-9]{3,40}$'),
  cuit text not null check (cuit ~ '^\d{11}$'),              -- de quién es el certificado (en homologación, la persona que lo pide en WSASS)
  clave_cifrada text not null,
  csr text not null,
  certificado text,
  desde timestamptz,
  vence timestamptz,
  estado text not null default 'pendiente' check (estado in ('pendiente', 'activo', 'reemplazado')),
  creado timestamptz not null default now(),
  usuario_id bigint not null,
  unique (id, negocio_id),
  foreign key (usuario_id, negocio_id) references public.usuarios (id, negocio_id),
  check (estado <> 'activo' or (certificado is not null and vence is not null))
);
create unique index fe_certificados_activo on public.fe_certificados (negocio_id, entorno) where estado = 'activo';
create unique index fe_certificados_pendiente on public.fe_certificados (negocio_id, entorno) where estado = 'pendiente';

-- El ticket de acceso (TA) de cada negocio: dura 12 horas y se reutiliza
create table public.fe_tickets (
  negocio_id uuid not null references public.negocios (id) on delete cascade,
  entorno text not null default 'homologacion' check (entorno = 'homologacion'),
  certificado_id uuid,
  cifrado text,                                              -- { token, sign }
  vence timestamptz,
  no_antes timestamptz,                                      -- no pedir otro antes de este momento (hay un pedido en curso o falló)
  error text,
  primary key (negocio_id, entorno),
  foreign key (certificado_id, negocio_id) references public.fe_certificados (id, negocio_id) on delete cascade
);

alter table public.fe_config enable row level security;
alter table public.fe_certificados enable row level security;
alter table public.fe_tickets enable row level security;
revoke all on public.fe_config, public.fe_certificados, public.fe_tickets from public, anon, authenticated, service_role;

-- ---------- Controles ----------
-- El dueño de un negocio con el módulo. Devuelve el negocio.
create or replace function public.fe_requiere_dueno()
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_admin();
  perform public.requiere_modulo('factura_electronica');
  return v_neg;
end;
$$;

-- ---------- La pantalla (solo el dueño) ----------
create or replace function public.fe_configuracion()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); c public.fe_config;
begin
  select * into c from public.fe_config where negocio_id = v_neg;
  return jsonb_build_object(
    'activa', coalesce(c.activa, false), 'entorno', coalesce(c.entorno, 'homologacion'), 'cuit', c.cuit, 'razon_social', coalesce(c.razon_social, ''),
    'condicion_iva', c.condicion_iva, 'punto_venta', c.punto_venta, 'iibb', coalesce(c.iibb, ''), 'inicio_actividades', c.inicio_actividades,
    'domicilio', coalesce(c.domicilio, ''), 'modo', coalesce(c.modo, 'ticket'), 'formas_factura', to_jsonb(coalesce(c.formas_factura, '{}')),
    'certificado', (select jsonb_build_object('alias', x.alias, 'cuit', x.cuit, 'desde', x.desde, 'vence', x.vence)
                    from public.fe_certificados x where x.negocio_id = v_neg and x.estado = 'activo'),
    'pedido', (select jsonb_build_object('alias', x.alias, 'cuit', x.cuit, 'csr', x.csr, 'creado', x.creado)
               from public.fe_certificados x where x.negocio_id = v_neg and x.estado = 'pendiente'));
end;
$$;

create or replace function public.fe_guardar_config(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); v_cuit text; v_cond text; v_pv text; v_inicio date; v_modo text; v_formas text[]; v_activa boolean;
begin
  v_cuit := regexp_replace(coalesce(public.cuit_valido(p ->> 'cuit'), ''), '\D', '', 'g');   -- corta si no es válido
  v_cuit := nullif(v_cuit, '');
  v_cond := nullif(p ->> 'condicion_iva', '');
  v_pv := nullif(btrim(coalesce(p ->> 'punto_venta', '')), '');
  v_modo := coalesce(nullif(p ->> 'modo', ''), 'ticket');
  v_activa := coalesce((p ->> 'activa')::boolean, false);
  if v_cond is not null and v_cond not in ('monotributo', 'responsable_inscripto', 'exento') then
    raise exception 'La condición frente al IVA no es válida' using errcode = '22023';
  end if;
  if v_pv is not null and (v_pv !~ '^\d{1,5}$' or v_pv::integer not between 1 and 99998) then
    raise exception 'El punto de venta tiene que ser un número entre 1 y 99998' using errcode = '22023';
  end if;
  if v_modo not in ('ticket', 'factura', 'forma') then raise exception 'La opción de qué viene marcado no es válida' using errcode = '22023'; end if;
  begin
    v_inicio := nullif(p ->> 'inicio_actividades', '')::date;
  exception when others then
    raise exception 'La fecha de inicio de actividades no es válida' using errcode = '22023';
  end;
  if greatest(length(p ->> 'razon_social'), length(p ->> 'domicilio')) > 120 or length(p ->> 'iibb') > 40 then
    raise exception 'Algún texto es demasiado largo' using errcode = '22023';
  end if;
  if jsonb_typeof(p -> 'formas_factura') = 'array' then
    select coalesce(array_agg(distinct left(f, 40)), '{}') into v_formas from jsonb_array_elements_text(p -> 'formas_factura') f;
    if cardinality(v_formas) > 30 then raise exception 'Son demasiadas formas de pago' using errcode = '22023'; end if;
  else
    v_formas := '{}';
  end if;
  if v_activa then
    if v_cuit is null or v_cond is null or v_pv is null or coalesce(btrim(p ->> 'razon_social'), '') = '' or coalesce(btrim(p ->> 'domicilio'), '') = ''
       or v_inicio is null then
      raise exception 'Para activar la factura completá el CUIT, la razón social, la condición frente al IVA, el punto de venta, el domicilio y el inicio de actividades'
        using errcode = '22023';
    end if;
    if not exists (select 1 from public.fe_certificados where negocio_id = v_neg and estado = 'activo' and vence > now()) then
      raise exception 'Para activar la factura falta cargar un certificado vigente' using errcode = '22023';
    end if;
  end if;
  insert into public.fe_config (negocio_id, activa, cuit, razon_social, condicion_iva, punto_venta, iibb, inicio_actividades, domicilio, modo, formas_factura)
    values (v_neg, v_activa, v_cuit, btrim(coalesce(p ->> 'razon_social', '')), v_cond, v_pv::integer, btrim(coalesce(p ->> 'iibb', '')), v_inicio,
            btrim(coalesce(p ->> 'domicilio', '')), v_modo, v_formas)
    on conflict (negocio_id) do update set activa = excluded.activa, cuit = excluded.cuit, razon_social = excluded.razon_social,
      condicion_iva = excluded.condicion_iva, punto_venta = excluded.punto_venta, iibb = excluded.iibb, inicio_actividades = excluded.inicio_actividades,
      domicilio = excluded.domicilio, modo = excluded.modo, formas_factura = excluded.formas_factura, actualizado = now();
  return public.fe_configuracion();
end;
$$;

-- Quién llama a la función "arca" (se llama como el usuario): corta si no es el dueño o no tiene el módulo
create or replace function public.fe_permiso()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno();
begin
  return jsonb_build_object('negocio_id', v_neg, 'usuario_id', public.usuario_actual_id(),
    'cuit', (select c.cuit from public.fe_config c where c.negocio_id = v_neg),
    'razon_social', coalesce((select c.razon_social from public.fe_config c where c.negocio_id = v_neg), ''),
    'punto_venta', (select c.punto_venta from public.fe_config c where c.negocio_id = v_neg));
end;
$$;

-- ---------- La función "arca" (solo con la clave de servicio) ----------
-- Un pedido de certificado nuevo reemplaza al pendiente; el activo sigue hasta que se carga el certificado nuevo
create or replace function public.fe_srv_nuevo_pedido(p_neg uuid, p_usuario bigint, p_id uuid, p_alias text, p_cuit text, p_clave text, p_csr text)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  perform 1 from public.negocios where id = p_neg for update;
  delete from public.fe_certificados where negocio_id = p_neg and estado = 'pendiente';
  insert into public.fe_certificados (id, negocio_id, alias, cuit, clave_cifrada, csr, usuario_id)
    values (p_id, p_neg, p_alias, p_cuit, p_clave, p_csr, p_usuario);
end;
$$;

create or replace function public.fe_srv_certificado(p_neg uuid, p_estado text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'cuit', c.cuit, 'clave', c.clave_cifrada, 'certificado', c.certificado, 'vence', c.vence)
    from public.fe_certificados c where c.negocio_id = p_neg and c.estado = p_estado;
$$;

create or replace function public.fe_srv_cargar_certificado(p_neg uuid, p_id uuid, p_certificado text, p_desde timestamptz, p_vence timestamptz)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  perform 1 from public.negocios where id = p_neg for update;
  perform 1 from public.fe_certificados where id = p_id and negocio_id = p_neg and estado = 'pendiente';
  if not found then raise exception 'El pedido de certificado cambió: generá uno nuevo' using errcode = 'P0002'; end if;
  update public.fe_certificados set estado = 'reemplazado' where negocio_id = p_neg and estado = 'activo';
  update public.fe_certificados set estado = 'activo', certificado = p_certificado, desde = p_desde, vence = p_vence where id = p_id;
  delete from public.fe_tickets where negocio_id = p_neg;      -- el ticket era del certificado anterior
end;
$$;

-- El ticket de acceso: el vigente, o 'pedir' (una sola llamada a la vez lo pide; las demás esperan)
create or replace function public.fe_srv_ticket(p_neg uuid, p_certificado uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare t public.fe_tickets;
begin
  perform 1 from public.negocios where id = p_neg for update;
  select * into t from public.fe_tickets where negocio_id = p_neg;
  if t.cifrado is not null and t.certificado_id = p_certificado and t.vence > now() + interval '10 minutes' then
    return jsonb_build_object('estado', 'vigente', 'cifrado', t.cifrado);
  end if;
  if t.no_antes > now() then
    return jsonb_build_object('estado', 'esperar', 'error', t.error, 'segundos', ceil(extract(epoch from t.no_antes - now())));
  end if;
  insert into public.fe_tickets (negocio_id, certificado_id, no_antes) values (p_neg, p_certificado, now() + interval '60 seconds')
    on conflict (negocio_id, entorno) do update set certificado_id = excluded.certificado_id, cifrado = null, vence = null, no_antes = excluded.no_antes, error = null;
  return jsonb_build_object('estado', 'pedir');
end;
$$;

create or replace function public.fe_srv_guardar_ticket(p_neg uuid, p_certificado uuid, p_cifrado text, p_vence timestamptz)
returns void language sql volatile security definer set search_path = '' as $$
  update public.fe_tickets set cifrado = p_cifrado, vence = p_vence, no_antes = null, error = null
    where negocio_id = p_neg and certificado_id = p_certificado;
$$;

-- El ingreso falló: ARCA pide esperar 60 segundos antes de reintentar
create or replace function public.fe_srv_error_ticket(p_neg uuid, p_certificado uuid, p_error text)
returns void language sql volatile security definer set search_path = '' as $$
  update public.fe_tickets set no_antes = now() + interval '60 seconds', error = left(p_error, 300)
    where negocio_id = p_neg and certificado_id = p_certificado;
$$;

revoke all on function public.fe_requiere_dueno(), public.fe_configuracion(), public.fe_guardar_config(jsonb), public.fe_permiso(),
  public.fe_srv_nuevo_pedido(uuid, bigint, uuid, text, text, text, text), public.fe_srv_certificado(uuid, text),
  public.fe_srv_cargar_certificado(uuid, uuid, text, timestamptz, timestamptz), public.fe_srv_ticket(uuid, uuid),
  public.fe_srv_guardar_ticket(uuid, uuid, text, timestamptz), public.fe_srv_error_ticket(uuid, uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.fe_configuracion(), public.fe_guardar_config(jsonb), public.fe_permiso() to authenticated;
grant execute on function public.fe_srv_nuevo_pedido(uuid, bigint, uuid, text, text, text, text), public.fe_srv_certificado(uuid, text),
  public.fe_srv_cargar_certificado(uuid, uuid, text, timestamptz, timestamptz), public.fe_srv_ticket(uuid, uuid),
  public.fe_srv_guardar_ticket(uuid, uuid, text, timestamptz), public.fe_srv_error_ticket(uuid, uuid, text) to service_role;
