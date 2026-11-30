-- =====================================================================
-- Factura electrónica, etapa 5: ver los comprobantes. Solo consultas (no cambian nada).
-- =====================================================================
-- Lo mínimo para una lista
create or replace function public.fe_corto(c public.fe_comprobantes)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'tipo', c.tipo, 'letra', public.fe_letra(c.tipo), 'estado', c.estado, 'punto_venta', c.punto_venta, 'numero', c.numero,
    'importe', c.importe, 'error', c.error, 'venta_id', c.venta_id);
$$;

-- Caja: los comprobantes de las ventas de la lista, { "venta": [...] }
create or replace function public.fe_de_ventas(p_ids bigint[])
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_usuario();
  if cardinality(p_ids) > 5000 then raise exception 'Son demasiadas ventas' using errcode = '22023'; end if;
  return coalesce((select jsonb_object_agg(x.venta_id, x.l) from (
    select c.venta_id, jsonb_agg(public.fe_corto(c) order by c.asociado_id is not null, c.id) as l from public.fe_comprobantes c
      where c.negocio_id = v_neg and c.venta_id = any (p_ids) and c.estado <> 'cancelado' group by c.venta_id) x), '{}'::jsonb);
end;
$$;

-- Los comprobantes: { desde, hasta, clase: factura|nota, letra, estado: autorizado|pendiente|rechazado, texto }. Con texto (número, cliente, documento,
-- CAE o venta) busca en todas las fechas. Hasta 500. Los totales, solo para el dueño.
create or replace function public.fe_listar(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_tz text; v_texto text := lower(btrim(coalesce(p ->> 'texto', ''))); v_num text; v_desde date; v_hasta date; r jsonb;
begin
  perform public.requiere_usuario();
  v_tz := public.zona_horaria(v_neg);
  if length(v_texto) > 60 then raise exception 'El texto a buscar es demasiado largo' using errcode = '22023'; end if;
  begin
    v_desde := nullif(p ->> 'desde', '')::date; v_hasta := nullif(p ->> 'hasta', '')::date;
  exception when others then raise exception 'La fecha no es válida' using errcode = '22023'; end;
  v_num := regexp_replace(v_texto, '[^0-9]', '', 'g');
  with f as (
    select c, v.numero as venta, coalesce(c.fecha, (c.creado at time zone v_tz)::date) as dia
      from public.fe_comprobantes c join public.ventas v on v.id = c.venta_id
      where c.negocio_id = v_neg and c.estado <> 'cancelado'
        and (nullif(p ->> 'clase', '') is null or (p ->> 'clase' = 'nota') = (c.asociado_id is not null))
        and (nullif(p ->> 'letra', '') is null or public.fe_letra(c.tipo) = p ->> 'letra')
        and (nullif(p ->> 'estado', '') is null or c.estado = p ->> 'estado' or (p ->> 'estado' = 'pendiente' and c.estado = 'enviando'))
  ), g as (
    select * from f where case when v_texto = '' then (v_desde is null or f.dia >= v_desde) and (v_hasta is null or f.dia <= v_hasta)
      else position(v_texto in lower((f.c).receptor)) > 0
        or (v_num <> '' and (
          v_num = (f.c).cae or v_num = (f.c).doc_nro or v_num = f.venta::text or v_num = (f.c).numero::text or ltrim(v_num, '0') = (f.c).numero::text
          or v_num = lpad((f.c).punto_venta::text, 5, '0') || lpad((f.c).numero::text, 8, '0') or v_texto = (f.c).punto_venta || '-' || (f.c).numero)) end
  )
  select jsonb_build_object(
    'cantidad', (select count(*) from g),
    'comprobantes', coalesce((select jsonb_agg(public.fe_corto(h.c) || jsonb_build_object('dia', h.dia, 'venta_numero', h.venta, 'receptor', (h.c).receptor,
        'doc_tipo', (h.c).doc_tipo, 'doc_nro', (h.c).doc_nro, 'cae', (h.c).cae, 'observaciones', (h.c).observaciones) order by h.dia desc, (h.c).id desc)
      from (select * from g order by g.dia desc, (g.c).id desc limit 500) h), '[]'::jsonb),
    'totales', case when public.es_admin() then coalesce((select jsonb_agg(jsonb_build_object('tipo', t.tipo, 'letra', public.fe_letra(t.tipo), 'cantidad', t.n, 'importe', t.importe, 'iva', t.iva) order by t.tipo) from (
        select (g.c).tipo as tipo, count(*) as n, sum((g.c).importe) as importe, sum(coalesce(((g.c).detalle ->> 'iva_total')::numeric, 0)) as iva from g where (g.c).estado = 'autorizado' group by 1) t), '[]'::jsonb) end)
    into r;
  return r;
end;
$$;

-- Uno, para verlo o imprimirlo, con los relacionados (su factura y las notas de esa factura)
create or replace function public.fe_comprobante(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); c public.fe_comprobantes; v_factura bigint;
begin
  perform public.requiere_usuario();
  select * into c from public.fe_comprobantes where id = p_id and negocio_id = v_neg;
  if not found then raise exception 'Comprobante no encontrado' using errcode = 'P0002'; end if;
  v_factura := coalesce(c.asociado_id, c.id);
  return public.fe_comprobante_json(c.id) || jsonb_build_object('creado', c.creado, 'autorizado', c.autorizado, 'intentos', c.intentos, 'usuario', public.nombre_usuario(c.usuario_id),
    'relacionados', coalesce((select jsonb_agg(public.fe_corto(x) order by x.id) from public.fe_comprobantes x
      where x.negocio_id = v_neg and x.estado <> 'cancelado' and x.id <> c.id and (x.id = v_factura or x.asociado_id = v_factura)), '[]'::jsonb));
end;
$$;

-- Hoy (dueño): si hay algo para mirar
create or replace function public.fe_resumen()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno();
begin
  return jsonb_build_object(
    'activa', coalesce((select c.activa from public.fe_config c where c.negocio_id = v_neg), false),
    'pendientes', (select count(*) from public.fe_comprobantes c where c.negocio_id = v_neg and c.estado in ('pendiente', 'enviando')),
    'rechazados', (select count(*) from public.fe_comprobantes c where c.negocio_id = v_neg and c.estado = 'rechazado'),
    'certificado_vence', (select x.vence from public.fe_certificados x where x.negocio_id = v_neg and x.estado = 'activo'));
end;
$$;

create index fe_comprobantes_venta_id on public.fe_comprobantes (venta_id);

revoke all on function public.fe_corto(public.fe_comprobantes), public.fe_de_ventas(bigint[]), public.fe_listar(jsonb), public.fe_comprobante(bigint), public.fe_resumen()
  from public, anon, authenticated, service_role;
grant execute on function public.fe_de_ventas(bigint[]), public.fe_listar(jsonb), public.fe_comprobante(bigint), public.fe_resumen() to authenticated;
