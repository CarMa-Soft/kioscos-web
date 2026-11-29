-- =====================================================================
-- Factura electrónica (ARCA), etapa 2: facturar una venta con Factura C. No cambia ninguna función ni tabla existente.
--   - La venta se registra como siempre; después se pide su factura (fe_pedir, por la clave de la venta) y queda en la cola
--     fe_comprobantes: pendiente → enviando → autorizado / rechazado (cancelado si la venta se anuló antes de emitirla).
--   - La emite la función "arca" con las fe_srv_*: toma el comprobante (uno a la vez por punto de venta y tipo), guarda el
--     número ANTES de pedir el CAE y guarda el resultado. Si se cortó en el medio queda en enviando con su número: la próxima
--     vez primero se consulta a ARCA por ese número. Así nunca se duplica ni queda una factura emitida sin guardar.
--   - toma: cada intento lleva su marca; si otro lo retomó (pasaron 90 segundos), lo que diga el anterior ya no cuenta.
-- =====================================================================
-- Valores que fija CarMa-Soft para todos los negocios (editor SQL)
create table public.fe_parametros (
  id boolean primary key default true check (id),
  tope_sin_identificar numeric(14, 2) not null               -- desde este importe hay que identificar al consumidor final
);
insert into public.fe_parametros (tope_sin_identificar) values (10000000);

-- Datos fiscales de los clientes (los de siempre siguen en clientes)
create table public.fe_clientes (
  cliente_id bigint primary key,
  negocio_id uuid not null,
  doc_tipo smallint not null check (doc_tipo in (80, 96)),
  doc_nro text not null check (doc_nro ~ '^\d{7,11}$'),
  condicion_iva smallint not null,
  nombre text not null default '' check (length(nombre) <= 120),
  domicilio text not null default '' check (length(domicilio) <= 120),
  foreign key (cliente_id, negocio_id) references public.clientes (id, negocio_id) on delete cascade
);

create table public.fe_comprobantes (
  id bigint generated always as identity primary key,
  negocio_id uuid not null references public.negocios (id) on delete cascade,
  entorno text not null default 'homologacion' check (entorno = 'homologacion'),
  venta_id bigint not null,
  usuario_id bigint not null,
  tipo smallint not null check (tipo in (11)),               -- 11 = Factura C
  estado text not null default 'pendiente' check (estado in ('pendiente', 'enviando', 'autorizado', 'rechazado', 'cancelado')),
  importe numeric(14, 2) not null check (importe > 0),
  detalle jsonb not null,                                    -- renglones y ajuste, para imprimirla
  doc_tipo smallint not null check (doc_tipo in (80, 96, 99)),
  doc_nro text not null check (doc_nro ~ '^\d{1,11}$'),
  condicion_iva smallint not null,
  receptor text not null default '' check (length(receptor) <= 120),
  domicilio text not null default '' check (length(domicilio) <= 120),
  emisor jsonb,                                              -- los datos fiscales del negocio al emitirla
  punto_venta integer,
  numero bigint,
  fecha date,
  cae text check (cae ~ '^\d{14}$'),
  cae_vence date,
  observaciones text,
  error text,
  intentos integer not null default 0,
  toma uuid,
  tomado_hasta timestamptz,
  creado timestamptz not null default now(),
  autorizado timestamptz,
  unique (id, negocio_id),
  foreign key (venta_id, negocio_id) references public.ventas (id, negocio_id),
  foreign key (usuario_id, negocio_id) references public.usuarios (id, negocio_id),
  check (estado <> 'autorizado' or (numero is not null and punto_venta is not null and fecha is not null and cae is not null and emisor is not null))
);
create unique index fe_comprobantes_venta on public.fe_comprobantes (venta_id, tipo) where estado <> 'cancelado';      -- una factura por venta
create unique index fe_comprobantes_numero on public.fe_comprobantes (negocio_id, entorno, punto_venta, tipo, numero) where numero is not null;
create unique index fe_comprobantes_enviando on public.fe_comprobantes (negocio_id, entorno, punto_venta, tipo) where estado = 'enviando';
create index fe_comprobantes_cola on public.fe_comprobantes (negocio_id, estado) where estado in ('pendiente', 'enviando', 'rechazado');

alter table public.fe_parametros enable row level security;
alter table public.fe_clientes enable row level security;
alter table public.fe_comprobantes enable row level security;
revoke all on public.fe_parametros, public.fe_clientes, public.fe_comprobantes from public, anon, authenticated, service_role;

-- ---------- Internas ----------
-- ¿El negocio puede emitir ahora? Por ahora solo Factura C (monotributo o exento).
create or replace function public.fe_emite(p_neg uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.fe_config c join public.negocios n on n.id = c.negocio_id
    where c.negocio_id = p_neg and c.activa and 'factura_electronica' = any (n.modulos) and c.condicion_iva in ('monotributo', 'exento')
      and exists (select 1 from public.fe_certificados x where x.negocio_id = p_neg and x.estado = 'activo' and x.vence > now()));
$$;

create or replace function public.fe_requiere_emitir()
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_usuario();
  perform public.requiere_modulo('factura_electronica');
  if not public.fe_emite(v_neg) then raise exception 'La factura electrónica no está activada' using errcode = 'P0001'; end if;
  return v_neg;
end;
$$;

-- Lo que queda de la venta (menos lo devuelto), con sus renglones; el ajuste son los descuentos y recargos de la venta
create or replace function public.fe_detalle(p_venta bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  with r as (
    select i.id, i.nombre, i.por_peso, i.cantidad - public.devuelto_item(i.id) as queda, i.cantidad, i.importe
      from public.venta_items i where i.venta_id = p_venta
  ), q as (
    select id, nombre, por_peso, queda, round(importe * queda / cantidad, 2) as importe from r where queda > 0.0005 and cantidad > 0
  ), t as (
    select v.total - public.devuelto_venta(v.id) as importe from public.ventas v where v.id = p_venta
  )
  select jsonb_build_object('importe', t.importe, 'ajuste', t.importe - coalesce((select sum(importe) from q), 0),
    'items', coalesce((select jsonb_agg(jsonb_build_object('nombre', nombre, 'cantidad', queda, 'por_peso', por_peso, 'importe', importe) order by id) from q), '[]'::jsonb))
  from t;
$$;

create or replace function public.fe_comprobante_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'venta_id', c.venta_id, 'venta_numero', v.numero, 'clave', v.clave, 'tipo', c.tipo, 'letra', 'C', 'estado', c.estado,
      'importe', c.importe, 'detalle', c.detalle, 'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'receptor', c.receptor,
      'domicilio', c.domicilio, 'emisor', c.emisor, 'punto_venta', c.punto_venta, 'numero', c.numero, 'fecha', c.fecha, 'cae', c.cae, 'cae_vence', c.cae_vence,
      'observaciones', c.observaciones, 'error', c.error, 'entorno', c.entorno)
    from public.fe_comprobantes c join public.ventas v on v.id = c.venta_id where c.id = p_id;
$$;

-- ---------- La app ----------
-- Para Vender: qué viene marcado y desde qué importe se pide el documento. Sin el módulo o apagada: { activa: false }
create or replace function public.fe_estado()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); c public.fe_config;
begin
  perform public.requiere_usuario();
  if not public.fe_emite(v_neg) then return jsonb_build_object('activa', false); end if;
  select * into c from public.fe_config where negocio_id = v_neg;
  return jsonb_build_object('activa', true, 'letra', 'C', 'modo', c.modo, 'formas_factura', to_jsonb(c.formas_factura),
    'tope', (select tope_sin_identificar from public.fe_parametros));
end;
$$;

create or replace function public.fe_cliente(p_cliente_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clientes;
begin
  perform public.fe_requiere_emitir();
  c := public.requiere_cliente(p_cliente_id);
  return (select jsonb_build_object('doc_tipo', f.doc_tipo, 'doc_nro', f.doc_nro, 'condicion_iva', f.condicion_iva, 'nombre', f.nombre, 'domicilio', f.domicilio)
            from public.fe_clientes f where f.cliente_id = c.id);
end;
$$;

-- Pide la factura de una venta (por su clave). p: { doc_tipo, doc_nro, condicion_iva, nombre, domicilio, guardar }.
-- Pedirla dos veces devuelve la misma. Una rechazada se vuelve a pedir con los datos nuevos.
-- Si la venta todavía no está en la base (se hizo sin conexión): { estado: 'sin_venta' }.
create or replace function public.fe_pedir(p_clave uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.fe_requiere_emitir(); v_u bigint := public.usuario_actual_id(); v public.ventas; c public.fe_comprobantes; d jsonb;
  v_tipo integer; v_nro text; v_cond integer; v_nombre text; v_dom text;
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into v from public.ventas where negocio_id = v_neg and clave = p_clave;
  if not found then return jsonb_build_object('estado', 'sin_venta'); end if;
  select * into c from public.fe_comprobantes where venta_id = v.id and tipo = 11 and estado <> 'cancelado';
  if found and c.estado <> 'rechazado' then return public.fe_comprobante_json(c.id); end if;
  if v.anulada then raise exception 'La venta está anulada: no se puede facturar' using errcode = 'P0001'; end if;

  if coalesce(p ->> 'doc_tipo', '99') !~ '^\d{2}$' or coalesce(p ->> 'condicion_iva', '5') !~ '^\d{1,2}$' then
    raise exception 'Los datos del cliente no son válidos' using errcode = '22023';
  end if;
  v_tipo := coalesce(p ->> 'doc_tipo', '99')::integer;
  v_cond := coalesce(p ->> 'condicion_iva', '5')::integer;
  v_nro := regexp_replace(coalesce(p ->> 'doc_nro', ''), '\D', '', 'g');
  v_nombre := btrim(coalesce(p ->> 'nombre', ''));
  v_dom := btrim(coalesce(p ->> 'domicilio', ''));
  if v_tipo = 99 then
    v_nro := '0'; v_cond := 5; v_nombre := ''; v_dom := '';
  elsif v_tipo = 96 then
    if v_nro !~ '^\d{7,8}$' then raise exception 'El DNI tiene que tener 7 u 8 números' using errcode = '22023'; end if;
    v_cond := 5;
  elsif v_tipo = 80 then
    v_nro := regexp_replace(coalesce(public.cuit_valido(v_nro), ''), '\D', '', 'g');
    if v_nro = '' then raise exception 'Falta el CUIT' using errcode = '22023'; end if;
    if v_nro = (select cuit from public.fe_config where negocio_id = v_neg) then raise exception 'El CUIT del cliente no puede ser el del negocio' using errcode = '22023'; end if;
    if v_cond not in (1, 4, 5, 6, 13, 15, 16) then raise exception 'La condición frente al IVA del cliente no es válida' using errcode = '22023'; end if;
  else
    raise exception 'El tipo de documento no es válido' using errcode = '22023';
  end if;
  if greatest(length(v_nombre), length(v_dom)) > 120 then raise exception 'Algún texto es demasiado largo' using errcode = '22023'; end if;

  d := public.fe_detalle(v.id);
  if (d ->> 'importe')::numeric <= 0 then raise exception 'No queda nada de esta venta para facturar' using errcode = 'P0001'; end if;
  if v_tipo = 99 and (d ->> 'importe')::numeric >= (select tope_sin_identificar from public.fe_parametros) then
    raise exception 'Por el importe hay que identificar al cliente: cargá su DNI o CUIT' using errcode = 'P0001', hint = 'documento';
  end if;

  if c.id is not null then
    update public.fe_comprobantes set estado = 'pendiente', importe = (d ->> 'importe')::numeric, detalle = d, doc_tipo = v_tipo, doc_nro = v_nro,
      condicion_iva = v_cond, receptor = v_nombre, domicilio = v_dom, error = null, numero = null, fecha = null, usuario_id = v_u where id = c.id;
  else
    insert into public.fe_comprobantes (negocio_id, venta_id, usuario_id, tipo, importe, detalle, doc_tipo, doc_nro, condicion_iva, receptor, domicilio)
      values (v_neg, v.id, v_u, 11, (d ->> 'importe')::numeric, d, v_tipo, v_nro, v_cond, v_nombre, v_dom) returning * into c;
  end if;
  if v_tipo <> 99 and v.cliente_id is not null and coalesce((p ->> 'guardar')::boolean, false) then
    insert into public.fe_clientes (cliente_id, negocio_id, doc_tipo, doc_nro, condicion_iva, nombre, domicilio) values (v.cliente_id, v_neg, v_tipo, v_nro, v_cond, v_nombre, v_dom)
      on conflict (cliente_id) do update set doc_tipo = excluded.doc_tipo, doc_nro = excluded.doc_nro, condicion_iva = excluded.condicion_iva,
        nombre = excluded.nombre, domicilio = excluded.domicilio;
  end if;
  return public.fe_comprobante_json(c.id);
end;
$$;

-- Lo mismo desde el detalle de la venta (por su id)
create or replace function public.fe_pedir_venta(p_venta_id bigint, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_emitir(); v_clave uuid;
begin
  select clave into v_clave from public.ventas where id = p_venta_id and negocio_id = v_neg;
  if not found then raise exception 'Venta no encontrada' using errcode = 'P0002'; end if;
  return public.fe_pedir(v_clave, p);
end;
$$;

-- La factura de una venta (o null), para el detalle de la venta. Se ve aunque después se apague la factura.
create or replace function public.fe_de_venta(p_venta_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_usuario();
  return (select public.fe_comprobante_json(c.id) from public.fe_comprobantes c
    where c.negocio_id = v_neg and c.venta_id = p_venta_id and c.estado <> 'cancelado' order by c.id desc limit 1);
end;
$$;

-- Lo que falta emitir, y lo rechazado
create or replace function public.fe_pendientes()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_usuario();
  return coalesce((select jsonb_agg(public.fe_comprobante_json(x.id) order by x.id) from (
    select c.id from public.fe_comprobantes c where c.negocio_id = v_neg and c.estado in ('pendiente', 'enviando', 'rechazado') order by c.id limit 100) x), '[]'::jsonb);
end;
$$;

-- Quién llama a la función "arca" para emitir (como el usuario: también el empleado)
create or replace function public.fe_permiso_emitir()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_emitir();
begin
  return jsonb_build_object('negocio_id', v_neg);
end;
$$;

-- ---------- La función "arca" (solo con la clave de servicio) ----------
-- Toma un comprobante para emitirlo. accion: 'enviar' (nuevo), 'recuperar' (se cortó con un número ya guardado), 'otro' (hay
-- uno sin terminar del mismo punto de venta: hay que resolver ese primero), 'esperar' (lo tiene otro intento) o 'listo'.
create or replace function public.fe_srv_tomar(p_neg uuid, p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c public.fe_comprobantes; o public.fe_comprobantes; f public.fe_config; v public.ventas; d jsonb; v_toma uuid := gen_random_uuid();
begin
  perform 1 from public.negocios where id = p_neg for update;
  select * into c from public.fe_comprobantes where id = p_id and negocio_id = p_neg for update;
  if not found then raise exception 'Comprobante no encontrado' using errcode = 'P0002'; end if;
  if c.estado not in ('pendiente', 'enviando') then return jsonb_build_object('accion', 'listo'); end if;
  if c.estado = 'enviando' then
    if c.tomado_hasta > now() then return jsonb_build_object('accion', 'esperar'); end if;
    update public.fe_comprobantes set toma = v_toma, tomado_hasta = now() + interval '90 seconds', intentos = intentos + 1 where id = c.id;
    return jsonb_build_object('accion', case when c.numero is null then 'enviar' else 'recuperar' end, 'toma', v_toma, 'numero', c.numero, 'fecha', c.fecha,
      'hoy', public.hoy_negocio(p_neg), 'cuit', c.emisor ->> 'cuit', 'punto_venta', c.punto_venta, 'tipo', c.tipo, 'importe', c.importe,
      'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva);
  end if;

  if not public.fe_emite(p_neg) then raise exception 'La factura electrónica no está activada' using errcode = 'P0001'; end if;
  select * into f from public.fe_config where negocio_id = p_neg;
  select * into o from public.fe_comprobantes where negocio_id = p_neg and punto_venta = f.punto_venta and tipo = c.tipo and estado = 'enviando';
  if found then return jsonb_build_object('accion', case when o.tomado_hasta > now() then 'esperar' else 'otro' end, 'id', o.id); end if;

  -- la venta pudo cambiar desde que se pidió la factura
  select * into v from public.ventas where id = c.venta_id;
  d := public.fe_detalle(c.venta_id);
  if v.anulada or (d ->> 'importe')::numeric <= 0 then
    update public.fe_comprobantes set estado = 'cancelado', error = 'La venta se anuló o se devolvió antes de emitir la factura' where id = c.id;
    return jsonb_build_object('accion', 'listo');
  end if;
  update public.fe_comprobantes set estado = 'enviando', toma = v_toma, tomado_hasta = now() + interval '90 seconds', intentos = intentos + 1,
      importe = (d ->> 'importe')::numeric, detalle = d, punto_venta = f.punto_venta, numero = null, fecha = null, error = null,
      emisor = jsonb_build_object('cuit', f.cuit, 'razon_social', f.razon_social, 'condicion_iva', f.condicion_iva, 'iibb', f.iibb,
        'inicio_actividades', f.inicio_actividades, 'domicilio', f.domicilio)
    where id = c.id returning * into c;
  return jsonb_build_object('accion', 'enviar', 'toma', v_toma, 'hoy', public.hoy_negocio(p_neg), 'cuit', f.cuit, 'punto_venta', c.punto_venta, 'tipo', c.tipo,
    'importe', c.importe, 'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva);
end;
$$;

-- El número y la fecha con que se va a pedir el CAE: se guardan antes de pedirlo
create or replace function public.fe_srv_numero(p_neg uuid, p_id bigint, p_toma uuid, p_numero bigint, p_fecha date)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  update public.fe_comprobantes set numero = p_numero, fecha = p_fecha, tomado_hasta = now() + interval '90 seconds'
    where id = p_id and negocio_id = p_neg and estado = 'enviando' and toma = p_toma;
  if not found then raise exception 'Otro intento tomó este comprobante' using errcode = 'P0001'; end if;
end;
$$;

-- Cómo terminó. p_estado: 'autorizado', 'rechazado', 'pendiente' (seguro que ARCA no lo autorizó: se vuelve a intentar con otro
-- número) o 'enviando' (no se sabe: la próxima vez se consulta por ese número)
create or replace function public.fe_srv_resultado(p_neg uuid, p_id bigint, p_toma uuid, p_estado text, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  if p_estado not in ('autorizado', 'rechazado', 'pendiente', 'enviando') then raise exception 'Estado desconocido' using errcode = '22023'; end if;
  update public.fe_comprobantes set estado = p_estado, cae = p ->> 'cae', cae_vence = (p ->> 'cae_vence')::date, observaciones = left(p ->> 'observaciones', 1000),
      error = left(p ->> 'error', 500), autorizado = case when p_estado = 'autorizado' then now() end,
      numero = case when p_estado in ('pendiente', 'rechazado') then null else numero end,
      fecha = case when p_estado in ('pendiente', 'rechazado') then null else fecha end,
      toma = null, tomado_hasta = case when p_estado = 'enviando' then now() + interval '60 seconds' end
    where id = p_id and negocio_id = p_neg and estado = 'enviando' and toma = p_toma;
  if not found then raise exception 'Otro intento tomó este comprobante' using errcode = 'P0001'; end if;
  return public.fe_comprobante_json(p_id);
end;
$$;

create or replace function public.fe_srv_comprobante(p_neg uuid, p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.fe_comprobante_json(c.id) from public.fe_comprobantes c where c.id = p_id and c.negocio_id = p_neg;
$$;

revoke all on function public.fe_emite(uuid), public.fe_requiere_emitir(), public.fe_detalle(bigint), public.fe_comprobante_json(bigint), public.fe_estado(),
  public.fe_cliente(bigint), public.fe_pedir(uuid, jsonb), public.fe_pedir_venta(bigint, jsonb), public.fe_de_venta(bigint), public.fe_pendientes(), public.fe_permiso_emitir(),
  public.fe_srv_tomar(uuid, bigint), public.fe_srv_numero(uuid, bigint, uuid, bigint, date), public.fe_srv_resultado(uuid, bigint, uuid, text, jsonb),
  public.fe_srv_comprobante(uuid, bigint) from public, anon, authenticated, service_role;
grant execute on function public.fe_estado(), public.fe_cliente(bigint), public.fe_pedir(uuid, jsonb), public.fe_pedir_venta(bigint, jsonb), public.fe_de_venta(bigint), public.fe_pendientes(),
  public.fe_permiso_emitir() to authenticated;
grant execute on function public.fe_srv_tomar(uuid, bigint), public.fe_srv_numero(uuid, bigint, uuid, bigint, date),
  public.fe_srv_resultado(uuid, bigint, uuid, text, jsonb), public.fe_srv_comprobante(uuid, bigint) to service_role;
