-- =====================================================================
-- Control de facturas al vender (opcional, con o sin factura electrónica): cada venta queda como "no se factura", "pendiente de emitir"
-- o "emitida" (hecha por fuera de la app, con su número si se quiere). Usa lo mismo que los tickets no facturables de ARCA (fe_descartes):
-- sin fila = pendiente; con fila = no se factura, o emitida aparte. Si la venta tiene factura de ARCA, manda esa.
-- =====================================================================
alter table public.fe_descartes add column emitida boolean not null default false, add column numero text not null default '' check (length(numero) <= 40);

-- Desde cuándo se controla; null si el negocio no lo activó
create or replace function public.control_facturas_desde(p_neg uuid)
returns timestamptz language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  v := (select valor from public.config where negocio_id = p_neg and clave = 'control_facturas');
  if jsonb_typeof(v) is distinct from 'object' or v -> 'activo' is distinct from 'true'::jsonb then return null; end if;
  return (v ->> 'desde')::timestamptz;
exception when others then return null;
end;
$$;

-- Prender o apagar (dueño). La fecha de la primera vez se conserva: las ventas de antes no aparecen como pendientes.
create or replace function public.activar_control_facturas(p_activo boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v jsonb;
begin
  perform public.requiere_admin();
  if p_activo is null then raise exception 'Elegí si se activa' using errcode = '22023'; end if;
  v := jsonb_build_object('activo', p_activo, 'desde', now());
  insert into public.config (negocio_id, clave, valor) values (v_neg, 'control_facturas', v)
    on conflict (negocio_id, clave) do update set valor = case when jsonb_typeof(public.config.valor) = 'object' and public.config.valor ? 'desde'
      then public.config.valor || jsonb_build_object('activo', p_activo) else excluded.valor end
    returning valor into v;
  return v;
end;
$$;

-- Toda venta nace como "no se factura" (también las del reparto y las que se suben después); Vender manda lo que se eligió, si es otra cosa.
-- Nunca frena una venta.
create or replace function public.ventas_control_facturas()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if public.control_facturas_desde(new.negocio_id) is not null then
    insert into public.fe_descartes (venta_id, negocio_id, usuario_id) values (new.id, new.negocio_id, new.usuario_id) on conflict (venta_id) do nothing;
  end if;
  return null;
exception when others then return null;
end;
$$;
create trigger ventas_control_facturas after insert on public.ventas for each row execute function public.ventas_control_facturas();

-- Cambia cómo queda la factura de una venta (clave, la que manda Vender) o de varias (ventas). p: {clave | ventas, estado, numero}.
-- 'sin_venta': todavía no subió. Lo puede hacer cualquier usuario; queda quién fue.
create or replace function public.facturacion_ventas(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario(); v_est text := coalesce(p ->> 'estado', ''); v_nro text := btrim(coalesce(p ->> 'numero', '')); v_ids bigint[]; x record;
begin
  if public.control_facturas_desde(v_neg) is null then raise exception 'El control de facturas no está activado' using errcode = 'P0001'; end if;
  if v_est not in ('no', 'pendiente', 'emitida') then raise exception 'Elegí cómo queda la factura' using errcode = '22023'; end if;
  if length(v_nro) > 40 then raise exception 'El número de factura es demasiado largo' using errcode = '22023'; end if;
  perform 1 from public.negocios where id = v_neg for update;
  if nullif(p ->> 'clave', '') is not null then
    select array_agg(id) into v_ids from public.ventas where negocio_id = v_neg and clave = (p ->> 'clave')::uuid;
    if v_ids is null then return jsonb_build_object('estado', 'sin_venta'); end if;
  else
    if jsonb_typeof(p -> 'ventas') is distinct from 'array' or jsonb_array_length(p -> 'ventas') not between 1 and 300 then raise exception 'Elegí las ventas (hasta 300)' using errcode = '22023'; end if;
    select array_agg(distinct e::bigint) into v_ids from jsonb_array_elements_text(p -> 'ventas') e;
    if (select count(*) from public.ventas where negocio_id = v_neg and id = any (v_ids)) <> cardinality(v_ids) then raise exception 'Hay una venta que no existe' using errcode = 'P0002'; end if;
  end if;
  for x in select v.id, v.numero, v.anulada from public.ventas v where v.id = any (v_ids) order by v.numero loop
    if x.anulada then raise exception 'La venta #% está anulada', x.numero using errcode = 'P0001'; end if;
    if public.fe_factura_de(x.id) is not null then
      if v_est = 'pendiente' then continue; end if;
      raise exception 'La venta #% ya tiene una factura de ARCA', x.numero using errcode = 'P0001';
    end if;
    if v_est = 'pendiente' then delete from public.fe_descartes where venta_id = x.id and negocio_id = v_neg;
    else
      insert into public.fe_descartes (venta_id, negocio_id, usuario_id, emitida, numero) values (x.id, v_neg, v_u, v_est = 'emitida', case when v_est = 'emitida' then v_nro else '' end)
        on conflict (venta_id) do update set usuario_id = excluded.usuario_id, emitida = excluded.emitida, numero = excluded.numero, motivo = '', fecha = now();
    end if;
  end loop;
  return jsonb_build_object('estado', v_est, 'cantidad', cardinality(v_ids));
end;
$$;

-- Las ventas desde que se activó, con el estado de su factura. p: {estado: '' | no | pendiente | emitida, texto, desde, hasta, venta_id}.
-- Las pendientes salen todas, sin mirar las fechas. Con venta_id, esa sola aunque esté anulada o devuelta. Los importes totales, solo para el dueño.
create or replace function public.control_facturas(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_inicio timestamptz; v_tz text; v_desde date; v_hasta date; v_est text := coalesce(p ->> 'estado', ''); v_texto text := lower(btrim(coalesce(p ->> 'texto', '')));
  v_venta bigint := nullif(p ->> 'venta_id', '')::bigint; r jsonb;
begin
  perform public.requiere_usuario();
  v_inicio := public.control_facturas_desde(v_neg);
  if v_inicio is null then raise exception 'El control de facturas no está activado' using errcode = 'P0001'; end if;
  if v_est not in ('', 'no', 'pendiente', 'emitida') or length(v_texto) > 60 then raise exception 'La búsqueda no es válida' using errcode = '22023'; end if;
  v_tz := public.zona_horaria(v_neg);
  begin
    v_desde := nullif(p ->> 'desde', '')::date; v_hasta := nullif(p ->> 'hasta', '')::date;
  exception when others then raise exception 'La fecha no es válida' using errcode = '22023'; end;
  with f as (
    select v.id, v.numero, v.fecha, v.cliente_id, k.nombre as cliente, v.total - coalesce((select sum(d.total) from public.devoluciones d where d.venta_id = v.id), 0) as importe,
        coalesce(a.estado, b.estado) as arca,
        case when coalesce(a.estado, b.estado) = 'autorizado' then 'emitida' when coalesce(a.estado, b.estado) is not null then 'pendiente' when x.emitida then 'emitida' when x.venta_id is not null then 'no' else 'pendiente' end as estado,
        case when a.id is not null then lpad(a.punto_venta::text, 5, '0') || '-' || lpad(a.numero::text, 8, '0') when b.id is not null then lpad(b.punto_venta::text, 5, '0') || '-' || lpad(b.numero::text, 8, '0') else nullif(x.numero, '') end as factura,
        x.usuario_id, x.fecha as cambiado
      from public.ventas v left join public.clientes k on k.id = v.cliente_id left join public.fe_descartes x on x.venta_id = v.id
        left join lateral (select c.* from public.fe_comprobantes c where c.venta_id = v.id and c.tipo in (1, 6, 11) and c.estado <> 'cancelado' and not c.liberada limit 1) a on true
        left join lateral (select c.* from public.fe_comprobante_ventas z join public.fe_comprobantes c on c.id = z.comprobante_id where z.venta_id = v.id and c.estado <> 'cancelado' and not c.liberada limit 1) b on true
      where v.negocio_id = v_neg and v.fecha >= v_inicio and case when v_venta is null then not v.anulada else v.id = v_venta end
  ), t as (
    select * from f where (importe > 0.004 or v_venta is not null) and (estado = 'pendiente' or ((v_desde is null or fecha >= v_desde::timestamp at time zone v_tz) and (v_hasta is null or fecha < (v_hasta + 1)::timestamp at time zone v_tz)))
  ), g as (
    select * from t where (v_est = '' or estado = v_est) and (v_texto = '' or numero::text = ltrim(v_texto, '#') or position(v_texto in lower(cliente)) > 0 or position(v_texto in lower(factura)) > 0)
  )
  select jsonb_build_object('desde', v_inicio, 'cantidad', (select count(*) from g),
    'grupos', coalesce((select jsonb_object_agg(estado, jsonb_build_object('cantidad', n) || case when public.es_admin() then jsonb_build_object('importe', imp) else '{}'::jsonb end) from (select estado, count(*) n, sum(importe) imp from t group by 1) z), '{}'::jsonb),
    'ventas', coalesce((select jsonb_agg(jsonb_build_object('id', h.id, 'numero', h.numero, 'fecha', h.fecha, 'cliente_id', h.cliente_id, 'cliente', h.cliente, 'importe', h.importe, 'estado', h.estado, 'arca', h.arca, 'factura', h.factura,
        'usuario', public.nombre_usuario(h.usuario_id), 'cambiado', h.cambiado) order by h.fecha desc, h.id desc) from (select * from g order by fecha desc, id desc limit 500) h), '[]'::jsonb)) into r;
  return r;
end;
$$;

-- ---------- Igual que antes, sin contar las emitidas aparte como "no facturables" ----------
create or replace function public.fe_tickets(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_tz text; v_desde date; v_hasta date; v_cli text := coalesce(p ->> 'cliente', ''); v_texto text := lower(btrim(coalesce(p ->> 'texto', '')));
  v_inicio timestamptz; v_desc boolean := coalesce(p ->> 'ver', '') = 'descartados'; r jsonb;
begin
  perform public.requiere_usuario();
  perform public.requiere_modulo('factura_electronica');
  if v_desc then perform public.requiere_admin(); end if;
  v_tz := public.zona_horaria(v_neg);
  if length(v_texto) > 60 or v_cli !~ '^(|sin|[0-9]{1,18})$' then raise exception 'La búsqueda no es válida' using errcode = '22023'; end if;
  begin
    v_desde := nullif(p ->> 'desde', '')::date; v_hasta := nullif(p ->> 'hasta', '')::date;
  exception when others then raise exception 'La fecha no es válida' using errcode = '22023'; end;
  select pendientes_desde into v_inicio from public.fe_config where negocio_id = v_neg;
  with f as (
    select v.id, v.numero, v.fecha, v.cliente_id, k.nombre as cliente, v.total, coalesce((select sum(d.total) from public.devoluciones d where d.venta_id = v.id), 0) as devuelto
      from public.ventas v left join public.clientes k on k.id = v.cliente_id
      where v.negocio_id = v_neg and not v.anulada and v.fecha >= v_inicio
        and (v_desde is null or v.fecha >= v_desde::timestamp at time zone v_tz) and (v_hasta is null or v.fecha < (v_hasta + 1)::timestamp at time zone v_tz)
        and (case when v_desc then exists (select 1 from public.fe_descartes x where x.venta_id = v.id and not x.emitida) else not exists (select 1 from public.fe_descartes x where x.venta_id = v.id) end)
        -- (lo mismo que fe_factura_de is null, escrito acá para que sea rápido)
        and not exists (select 1 from public.fe_comprobantes c where c.venta_id = v.id and c.tipo in (1, 6, 11) and c.estado <> 'cancelado' and not c.liberada)
        and not exists (select 1 from public.fe_comprobante_ventas z join public.fe_comprobantes c on c.id = z.comprobante_id where z.venta_id = v.id and c.estado <> 'cancelado' and not c.liberada)
  ), t as (
    select * from f where f.total - f.devuelto > 0.004
  ), g as (
    select * from t where (v_cli = '' or (v_cli = 'sin' and t.cliente_id is null) or t.cliente_id::text = v_cli)
      and (v_texto = '' or t.numero::text = ltrim(v_texto, '#') or position(v_texto in lower(t.cliente)) > 0)
  )
  select jsonb_build_object('desde', v_inicio, 'activa', public.fe_emite(v_neg), 'descartados', case when public.es_admin() then (select count(*) from public.fe_descartes where negocio_id = v_neg and not emitida) end, 'cantidad', (select count(*) from g),
    'importe', case when public.es_admin() then (select coalesce(sum(total - devuelto), 0) from g) end,
    'clientes', coalesce((select jsonb_agg(jsonb_build_object('id', x.cliente_id, 'nombre', x.cliente, 'cantidad', x.n) order by x.cliente) from (
        select cliente_id, cliente, count(*) as n from t where cliente_id is not null group by 1, 2) x), '[]'::jsonb),
    'sin_cliente', (select count(*) from t where cliente_id is null),
    'tickets', coalesce((select jsonb_agg(jsonb_build_object('id', h.id, 'numero', h.numero, 'fecha', h.fecha, 'cliente_id', h.cliente_id, 'cliente', h.cliente, 'importe', h.total - h.devuelto, 'devuelto', h.devuelto,
        'descarte', case when v_desc then (select jsonb_build_object('motivo', x.motivo, 'fecha', x.fecha, 'usuario', public.nombre_usuario(x.usuario_id)) from public.fe_descartes x where x.venta_id = h.id) end,
        'resumen', (select string_agg(i.nombre, ', ' order by i.id) from (select id, nombre from public.venta_items where venta_id = h.id order by id limit 4) i)) order by h.fecha desc, h.id desc)
      from (select * from g order by fecha desc, id desc limit 500) h), '[]'::jsonb)) into r;
  return r;
end;
$$;

create or replace function public.fe_recuperar(p_ventas jsonb)
returns integer language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); v_n integer;
begin
  if jsonb_typeof(p_ventas) is distinct from 'array' then raise exception 'Elegí los tickets' using errcode = '22023'; end if;
  delete from public.fe_descartes where negocio_id = v_neg and not emitida and venta_id in (select e::bigint from jsonb_array_elements_text(p_ventas) e);
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;

create or replace function public.fe_reporte(p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); v_tz text := public.zona_horaria(v_neg); v_inicio timestamptz; r jsonb;
begin
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then raise exception 'Elegí un período de hasta 400 días' using errcode = '22023'; end if;
  select pendientes_desde into v_inicio from public.fe_config where negocio_id = v_neg;
  with v as (
    select v.id, v.fecha, v.total - coalesce((select sum(d.total) from public.devoluciones d where d.venta_id = v.id), 0) as importe,
        (select c.estado from public.fe_comprobantes c where c.venta_id = v.id and c.tipo in (1, 6, 11) and c.estado <> 'cancelado' and not c.liberada) as sola,
        (select c.estado from public.fe_comprobante_ventas z join public.fe_comprobantes c on c.id = z.comprobante_id where z.venta_id = v.id and c.estado <> 'cancelado' and not c.liberada limit 1) as armada,
        (select x.emitida from public.fe_descartes x where x.venta_id = v.id) as aparte
      from public.ventas v where v.negocio_id = v_neg and not v.anulada and v.fecha >= p_desde::timestamp at time zone v_tz and v.fecha < (p_hasta + 1)::timestamp at time zone v_tz
  ), g as (
    select case when coalesce(sola, armada) = 'autorizado' then 'facturado' when coalesce(sola, armada) is not null then 'sin_salir' when aparte then 'aparte' when not aparte then 'no_facturable'
        when v_inicio is null or fecha < v_inicio then 'antes' else 'pendiente' end as grupo, count(*) as n, sum(importe) as importe from v where importe > 0.004 group by 1
  ), e as (
    select c.*, c.asociado_id is not null as nota from public.fe_comprobantes c where c.negocio_id = v_neg and c.estado = 'autorizado' and c.fecha between p_desde and p_hasta
  )
  select jsonb_build_object('vendido', (select coalesce(sum(importe), 0) from g), 'grupos', coalesce((select jsonb_object_agg(grupo, jsonb_build_object('cantidad', n, 'importe', importe)) from g), '{}'::jsonb),
    'emitido', (select jsonb_build_object('facturas', count(*) filter (where not nota), 'importe', coalesce(sum(importe) filter (where not nota), 0), 'notas', count(*) filter (where nota),
        'acreditado', coalesce(sum(importe) filter (where nota), 0),
        'iva', coalesce(sum(coalesce((detalle ->> 'iva_total')::numeric, 0) * case when nota then -1 else 1 end), 0),
        'editadas', count(*) filter (where cambios is not null), 'editadas_tickets', coalesce(sum((cambios ->> 'tickets')::numeric), 0), 'editadas_importe', coalesce(sum(importe) filter (where cambios is not null), 0)) from e)) into r;
  return r;
end;
$$;

revoke all on function public.control_facturas_desde(uuid), public.activar_control_facturas(boolean), public.ventas_control_facturas(), public.facturacion_ventas(jsonb), public.control_facturas(jsonb) from public, anon, authenticated;
grant execute on function public.activar_control_facturas(boolean), public.facturacion_ventas(jsonb), public.control_facturas(jsonb) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Vendalia', 'base', 80, 'hora', now());
$$;
