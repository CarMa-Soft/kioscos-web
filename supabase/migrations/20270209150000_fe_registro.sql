-- =====================================================================
-- Factura electrónica, etapa 5: el registro de lo que se habló con ARCA (cada llamada, con su resultado y el motivo si no salió).
-- =====================================================================
-- Lo escribe solo la función "arca" y lo ve solo el dueño. Nunca guarda el ticket de acceso (token y firma), el certificado ni la clave: los saca
-- la función antes de mandarlo, y estos controles no los dejan entrar. Se conserva un año.
create table public.fe_registro (
  id bigint generated always as identity primary key,
  negocio_id uuid not null references public.negocios (id) on delete cascade,
  usuario_id bigint,
  comprobante_id bigint,
  fecha timestamptz not null default now(),
  operacion text not null check (operacion ~ '^[A-Za-z]{3,60}$'),
  resultado text not null check (resultado in ('ok', 'rechazo', 'error', 'sin_respuesta')),
  codigo text not null default '' check (length(codigo) <= 100),
  mensaje text not null default '' check (length(mensaje) <= 2000),
  ms integer not null default 0,
  enviado text not null default '' check (length(enviado) <= 20000),
  recibido text not null default '' check (length(recibido) <= 20000),
  foreign key (usuario_id, negocio_id) references public.usuarios (id, negocio_id),
  foreign key (comprobante_id, negocio_id) references public.fe_comprobantes (id, negocio_id),
  check ((enviado || recibido || mensaje) !~* '<([a-z0-9_]+:)?(token|sign|auth|in0|logincmsreturn)[ >/]' and (enviado || recibido || mensaje) !~ 'PRIVATE KEY|BEGIN CERT')
);
create index fe_registro_fecha on public.fe_registro (negocio_id, fecha desc);
create index fe_registro_comprobante on public.fe_registro (comprobante_id) where comprobante_id is not null;
alter table public.fe_registro enable row level security;
revoke all on public.fe_registro from public, anon, authenticated, service_role;

-- Quién emite, para anotarlo
create or replace function public.fe_permiso_emitir()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_emitir();
begin
  return jsonb_build_object('negocio_id', v_neg, 'usuario_id', public.usuario_actual_id());
end;
$$;

-- Anotar una llamada (función "arca"). De paso borra lo de hace más de un año.
create or replace function public.fe_srv_registrar(p_neg uuid, p_usuario bigint, p_comprobante bigint, p jsonb)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  insert into public.fe_registro (negocio_id, usuario_id, comprobante_id, fecha, operacion, resultado, codigo, mensaje, ms, enviado, recibido)
    values (p_neg, p_usuario, p_comprobante, coalesce((p ->> 'fecha')::timestamptz, now()), p ->> 'operacion', p ->> 'resultado', left(coalesce(p ->> 'codigo', ''), 100),
      left(coalesce(p ->> 'mensaje', ''), 2000), coalesce((p ->> 'ms')::integer, 0), left(coalesce(p ->> 'enviado', ''), 20000), left(coalesce(p ->> 'recibido', ''), 20000));
  delete from public.fe_registro where negocio_id = p_neg and fecha < now() - interval '1 year';
end;
$$;

-- El registro: { desde, hasta, ver: rechazos|sin_respuesta, comprobante_id }. Lo último primero, hasta 500, sin lo enviado y recibido.
-- Con comprobante_id, su historial completo.
create or replace function public.fe_ver_registro(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); v_tz text := public.zona_horaria(v_neg); v_desde timestamptz; v_hasta timestamptz; v_c bigint := (p ->> 'comprobante_id')::bigint;
begin
  begin
    v_desde := (nullif(p ->> 'desde', '')::date)::timestamp at time zone v_tz;
    v_hasta := (nullif(p ->> 'hasta', '')::date + 1)::timestamp at time zone v_tz;
  exception when others then raise exception 'La fecha no es válida' using errcode = '22023'; end;
  return (with f as (
      select r.* from public.fe_registro r where r.negocio_id = v_neg
        and case when v_c is not null then r.comprobante_id = v_c else (v_desde is null or r.fecha >= v_desde) and (v_hasta is null or r.fecha < v_hasta) end
        and case coalesce(p ->> 'ver', '') when 'rechazos' then r.resultado in ('rechazo', 'error') when 'sin_respuesta' then r.resultado = 'sin_respuesta' else true end)
    select jsonb_build_object('cantidad', (select count(*) from f), 'llamadas', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'fecha', r.fecha, 'operacion', r.operacion, 'resultado', r.resultado, 'codigo', r.codigo, 'mensaje', r.mensaje, 'ms', r.ms,
          'usuario', public.nombre_usuario(r.usuario_id), 'comprobante', case when c.id is not null then public.fe_corto(c) end) order by r.fecha desc, r.id desc)
        from (select * from f order by f.fecha desc, f.id desc limit 500) r left join public.fe_comprobantes c on c.id = r.comprobante_id), '[]'::jsonb)));
end;
$$;

-- Una llamada, con lo enviado y lo recibido
create or replace function public.fe_ver_llamada(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); r public.fe_registro;
begin
  select * into r from public.fe_registro where id = p_id and negocio_id = v_neg;
  if not found then raise exception 'No se encontró en el registro' using errcode = 'P0002'; end if;
  return to_jsonb(r) - 'negocio_id' - 'usuario_id' || jsonb_build_object('usuario', public.nombre_usuario(r.usuario_id),
    'comprobante', (select public.fe_corto(c) from public.fe_comprobantes c where c.id = r.comprobante_id));
end;
$$;

revoke all on function public.fe_permiso_emitir(), public.fe_srv_registrar(uuid, bigint, bigint, jsonb), public.fe_ver_registro(jsonb), public.fe_ver_llamada(bigint)
  from public, anon, authenticated, service_role;
grant execute on function public.fe_permiso_emitir(), public.fe_ver_registro(jsonb), public.fe_ver_llamada(bigint) to authenticated;
grant execute on function public.fe_srv_registrar(uuid, bigint, bigint, jsonb) to service_role;
