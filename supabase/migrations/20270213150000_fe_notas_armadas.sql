-- =====================================================================
-- Factura electrónica: notas de crédito de las facturas armadas (de varios tickets o con cambios) y el reporte de lo vendido y lo facturado.
--   - La nota la arma el dueño: elige renglones, cantidades e importes, hasta lo que queda de cada uno. El IVA es el de la factura.
--   - Si un ticket se devuelve o anula después de facturado, se avisa (fe_cambiados) hasta que se hace la nota o se dice que no hace falta.
--   - Acreditada por el total, los tickets pueden volver a pendientes (liberada): esa factura deja de ser la de esas ventas.
-- =====================================================================
alter table public.fe_comprobantes add column liberada boolean not null default false;
alter table public.fe_comprobantes add column anuladas bigint[] not null default '{}';   -- ventas anuladas que ya se tuvieron en cuenta (como devoluciones)
drop index public.fe_comprobantes_venta;
create unique index fe_comprobantes_venta on public.fe_comprobantes (venta_id) where tipo in (1, 6, 11) and estado <> 'cancelado' and not liberada;

-- Lo que queda sin acreditar de una factura (las notas rechazadas cuentan: se reintentan o se cancelan)
create or replace function public.fe_queda(c public.fe_comprobantes)
returns numeric language sql stable security definer set search_path = '' as $$
  select c.importe - coalesce((select sum(n.importe) from public.fe_comprobantes n where n.asociado_id = c.id and n.estado <> 'cancelado'), 0);
$$;

-- Los tickets de una armada que cambiaron después de facturarla y todavía no se tuvieron en cuenta
create or replace function public.fe_cambiados(c public.fe_comprobantes)
returns bigint[] language sql stable security definer set search_path = '' as $$
  select case when c.armada and c.asociado_id is null and c.estado = 'autorizado' and not c.liberada and public.fe_queda(c) > 0.004 then coalesce((
    select array_agg(v.id) from public.ventas v where v.id = any (public.fe_ventas_de(c))
      and ((v.anulada and v.id <> all (c.anuladas) and not exists (select 1 from public.fe_comprobantes n where n.asociado_id = c.id and n.estado <> 'cancelado' and v.id = any (n.anuladas)))
        or exists (select 1 from public.devoluciones d where d.venta_id = v.id and d.id <> all (c.devoluciones)
             and not exists (select 1 from public.fe_comprobantes n where n.asociado_id = c.id and n.estado <> 'cancelado' and d.id = any (n.devoluciones))))), '{}') else '{}' end;
$$;

-- Las devoluciones y anulaciones de los tickets, hasta ahora
create or replace function public.fe_devs(c public.fe_comprobantes)
returns bigint[] language sql stable security definer set search_path = '' as $$
  select coalesce((select array_agg(d.id) from public.devoluciones d where d.venta_id = any (public.fe_ventas_de(c))), '{}');
$$;
create or replace function public.fe_anuladas(c public.fe_comprobantes)
returns bigint[] language sql stable security definer set search_path = '' as $$
  select coalesce((select array_agg(v.id) from public.ventas v where v.anulada and v.id = any (public.fe_ventas_de(c))), '{}');
$$;

-- Los renglones de una factura armada, con lo que queda de cada uno y lo que se propone acreditar (lo devuelto o anulado que falta)
create or replace function public.fe_renglones(c public.fe_comprobantes)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', r.i -> 'id', 'ticket', r.i -> 'ticket', 'nombre', r.i -> 'nombre', 'por_peso', r.i -> 'por_peso', 'cantidad', r.i -> 'cantidad', 'importe', r.i -> 'importe',
      'queda_cantidad', greatest((r.i ->> 'cantidad')::numeric - r.cant, 0), 'queda', (r.i ->> 'importe')::numeric - r.imp,
      'propuesto', case when r.anulada then greatest((r.i ->> 'cantidad')::numeric - r.cant, 0) else least(r.dev, greatest((r.i ->> 'cantidad')::numeric - r.cant, 0)) end) order by r.o), '[]'::jsonb)
  from (select i, o,
      coalesce((select sum((x ->> 'cantidad')::numeric) from public.fe_comprobantes n, jsonb_array_elements(n.detalle -> 'items') x where n.asociado_id = c.id and n.estado <> 'cancelado' and x ->> 'id' = i ->> 'id'), 0) as cant,
      coalesce((select sum((x ->> 'importe')::numeric) from public.fe_comprobantes n, jsonb_array_elements(n.detalle -> 'items') x where n.asociado_id = c.id and n.estado <> 'cancelado' and x ->> 'id' = i ->> 'id'), 0) as imp,
      coalesce((select v.anulada and v.id = any (public.fe_cambiados(c)) from public.ventas v where v.id = (i ->> 'venta_id')::bigint), false) as anulada,
      coalesce((select sum(d.cantidad) from public.devolucion_items d where d.venta_item_id = (i ->> 'id')::bigint and d.devolucion_id <> all (c.devoluciones)
        and not exists (select 1 from public.fe_comprobantes n where n.asociado_id = c.id and n.estado <> 'cancelado' and d.devolucion_id = any (n.devoluciones))), 0) as dev
    from jsonb_array_elements(c.detalle -> 'items') with ordinality y(i, o)) r;
$$;

create or replace function public.fe_armada_mia(p_neg uuid, p_id bigint)
returns public.fe_comprobantes language plpgsql stable security definer set search_path = '' as $$
declare c public.fe_comprobantes;
begin
  select * into c from public.fe_comprobantes where id = p_id and negocio_id = p_neg and armada and asociado_id is null and estado = 'autorizado';
  if not found then raise exception 'Esa factura no existe o no es de varios tickets' using errcode = 'P0002'; end if;
  return c;
end;
$$;

-- Para armar la nota (dueño)
create or replace function public.fe_para_acreditar(p_factura bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); c public.fe_comprobantes;
begin
  c := public.fe_armada_mia(v_neg, p_factura);
  return public.fe_comprobante_json(c.id) || jsonb_build_object('queda', public.fe_queda(c), 'renglones', public.fe_renglones(c),
    'cambiados', coalesce((select jsonb_agg(v.numero order by v.numero) from public.ventas v where v.id = any (public.fe_cambiados(c))), '[]'::jsonb));
end;
$$;

-- La nota: { factura, renglones: { "id": { cantidad, importe } }, queda (lo que se mostró) }. La deja pendiente de emitir.
create or replace function public.fe_acreditar_armada(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_emitir(); c public.fe_comprobantes; r jsonb; v_x jsonb; v_cant numeric; v_imp numeric; v_items jsonb := '[]'; v_total numeric := 0; d jsonb; v_id bigint; v_n integer := 0; v_orig jsonb;
begin
  perform public.requiere_admin();
  perform 1 from public.negocios where id = v_neg for update;
  c := public.fe_armada_mia(v_neg, (p ->> 'factura')::bigint);
  if c.liberada then raise exception 'Esa factura ya se acreditó por el total' using errcode = 'P0001'; end if;
  if (p ->> 'queda')::numeric is distinct from public.fe_queda(c) then raise exception 'La factura cambió: volvé a abrirla' using errcode = 'P0001', hint = 'cambio'; end if;
  if jsonb_typeof(p -> 'renglones') is distinct from 'object' or p -> 'renglones' = '{}'::jsonb then raise exception 'Elegí qué acreditar' using errcode = '22023'; end if;
  for r in select e from jsonb_array_elements(public.fe_renglones(c)) e loop
    v_x := p -> 'renglones' -> (r ->> 'id');
    if v_x is null then continue; end if;
    v_n := v_n + 1;
    v_cant := public.num(v_x, 'cantidad', 'La cantidad'); v_imp := public.num(v_x, 'importe', 'El importe');
    if v_imp is null or not (v_imp > 0 and v_imp <= (r ->> 'queda')::numeric) or v_imp <> round(v_imp, 2) then
      raise exception 'El importe de "%" tiene que ser hasta %', r ->> 'nombre', r ->> 'queda' using errcode = '22023';
    end if;
    if v_cant is null or not (v_cant > 0 and v_cant <= greatest((r ->> 'queda_cantidad')::numeric, (r ->> 'cantidad')::numeric)) or v_cant <> round(v_cant, 3) then
      raise exception 'La cantidad de "%" no es válida', r ->> 'nombre' using errcode = '22023';
    end if;
    v_orig := (select e from jsonb_array_elements(c.detalle -> 'items') e where e ->> 'id' = r ->> 'id' limit 1);
    v_items := v_items || jsonb_build_array(v_orig || jsonb_build_object('cantidad', v_cant, 'importe', v_imp));
    v_total := v_total + v_imp;
  end loop;
  if v_n <> (select count(*) from jsonb_object_keys(p -> 'renglones')) then raise exception 'Hay un renglón que no es de esa factura' using errcode = '22023'; end if;
  if v_total > public.fe_queda(c) then raise exception 'No se puede acreditar más de lo que queda' using errcode = 'P0001'; end if;
  d := jsonb_build_object('importe', v_total, 'ajuste', 0, 'items', v_items);
  if c.tipo <> 11 then d := public.fe_calcular(v_neg, d, c.detalle); end if;      -- con el IVA de la factura
  insert into public.fe_comprobantes (negocio_id, venta_id, usuario_id, tipo, importe, detalle, doc_tipo, doc_nro, condicion_iva, receptor, domicilio, asociado_id, armada, devoluciones, anuladas)
    values (v_neg, c.venta_id, public.usuario_actual_id(), case c.tipo when 1 then 3 when 6 then 8 else 13 end, v_total, d, c.doc_tipo, c.doc_nro, c.condicion_iva, c.receptor, c.domicilio, c.id, true,
      public.fe_devs(c), public.fe_anuladas(c)) returning id into v_id;
  return public.fe_comprobante_json(v_id);
end;
$$;

-- Una nota que no salió se puede cancelar (dueño)
create or replace function public.fe_cancelar_nota(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno();
begin
  perform 1 from public.negocios where id = v_neg for update;
  update public.fe_comprobantes set estado = 'cancelado', error = 'Se canceló la nota' where id = p_id and negocio_id = v_neg and armada and asociado_id is not null and estado in ('pendiente', 'rechazado');
  if not found then raise exception 'Esa nota ya salió o se está emitiendo: no se puede cancelar' using errcode = 'P0001'; end if;
  return public.fe_comprobante_json(p_id);
end;
$$;

-- "No hace falta nota" por lo que cambió en sus tickets (dueño)
create or replace function public.fe_sin_nota(p_factura bigint)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); c public.fe_comprobantes;
begin
  c := public.fe_armada_mia(v_neg, p_factura);
  update public.fe_comprobantes set devoluciones = public.fe_devs(c), anuladas = public.fe_anuladas(c) where id = c.id;
end;
$$;

-- Acreditada por el total: sus tickets vuelven a pendientes (dueño)
create or replace function public.fe_liberar(p_factura bigint)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); c public.fe_comprobantes;
begin
  perform 1 from public.negocios where id = v_neg for update;
  c := public.fe_armada_mia(v_neg, p_factura);
  if c.liberada then return; end if;
  if c.importe <> coalesce((select sum(importe) from public.fe_comprobantes where asociado_id = c.id and estado = 'autorizado'), 0) then
    raise exception 'Primero tiene que salir la nota de crédito por el total' using errcode = 'P0001';
  end if;
  update public.fe_comprobantes set liberada = true where id = c.id;
end;
$$;

-- El reporte (dueño). vendido: lo vendido en esos días, según cómo está hoy cada ticket (suma el total). emitido: los comprobantes de esos días.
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
        exists (select 1 from public.fe_descartes x where x.venta_id = v.id) as descartada
      from public.ventas v where v.negocio_id = v_neg and not v.anulada and v.fecha >= p_desde::timestamp at time zone v_tz and v.fecha < (p_hasta + 1)::timestamp at time zone v_tz
  ), g as (
    select case when coalesce(sola, armada) = 'autorizado' then 'facturado' when coalesce(sola, armada) is not null then 'sin_salir' when descartada then 'no_facturable'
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

-- ---------- Igual que antes, con lo nuevo ----------
create or replace function public.fe_factura_de(p_venta bigint)
returns bigint language sql stable security definer set search_path = '' as $$
  select coalesce((select id from public.fe_comprobantes where venta_id = p_venta and tipo in (1, 6, 11) and estado <> 'cancelado' and not liberada),
    (select c.id from public.fe_comprobante_ventas t join public.fe_comprobantes c on c.id = t.comprobante_id where t.venta_id = p_venta and c.estado <> 'cancelado' and not c.liberada limit 1));
$$;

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
        and v_desc = exists (select 1 from public.fe_descartes x where x.venta_id = v.id)
        -- (lo mismo que fe_factura_de is null, escrito acá para que sea rápido)
        and not exists (select 1 from public.fe_comprobantes c where c.venta_id = v.id and c.tipo in (1, 6, 11) and c.estado <> 'cancelado' and not c.liberada)
        and not exists (select 1 from public.fe_comprobante_ventas z join public.fe_comprobantes c on c.id = z.comprobante_id where z.venta_id = v.id and c.estado <> 'cancelado' and not c.liberada)
  ), t as (
    select * from f where f.total - f.devuelto > 0.004
  ), g as (
    select * from t where (v_cli = '' or (v_cli = 'sin' and t.cliente_id is null) or t.cliente_id::text = v_cli)
      and (v_texto = '' or t.numero::text = ltrim(v_texto, '#') or position(v_texto in lower(t.cliente)) > 0)
  )
  select jsonb_build_object('desde', v_inicio, 'activa', public.fe_emite(v_neg), 'descartados', case when public.es_admin() then (select count(*) from public.fe_descartes where negocio_id = v_neg) end, 'cantidad', (select count(*) from g),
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

create or replace function public.fe_comprobante(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); c public.fe_comprobantes; v_factura bigint;
begin
  perform public.requiere_usuario();
  select * into c from public.fe_comprobantes where id = p_id and negocio_id = v_neg;
  if not found then raise exception 'Comprobante no encontrado' using errcode = 'P0002'; end if;
  v_factura := coalesce(c.asociado_id, c.id);
  return public.fe_comprobante_json(c.id) || jsonb_build_object('creado', c.creado, 'autorizado', c.autorizado, 'intentos', c.intentos, 'liberada', c.liberada, 'queda', case when c.armada and c.asociado_id is null then public.fe_queda(c) end,
    'cambiados', case when c.armada and c.asociado_id is null and public.es_admin() then (select jsonb_agg(v.numero order by v.numero) from public.ventas v where v.id = any (public.fe_cambiados(c))) end,
    'cambios', case when public.es_admin() and c.cambios is not null then jsonb_build_object('renglones', c.cambios -> 'renglones', 'tickets', c.cambios -> 'tickets', 'fecha', c.cambios -> 'fecha', 'usuario', public.nombre_usuario((c.cambios ->> 'usuario')::bigint)) end, 'usuario', public.nombre_usuario(c.usuario_id),
    'relacionados', coalesce((select jsonb_agg(public.fe_corto(x) order by x.id) from public.fe_comprobantes x
      where x.negocio_id = v_neg and x.estado <> 'cancelado' and x.id <> c.id and (x.id = v_factura or x.asociado_id = v_factura)), '[]'::jsonb));
end;
$$;

create or replace function public.fe_de_venta(p_venta_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_usuario();
  return (select public.fe_comprobante_json(c.id) || jsonb_build_object('cambiado', c.armada and p_venta_id = any (public.fe_cambiados(c)), 'notas',
      coalesce((select jsonb_agg(public.fe_comprobante_json(n.id) order by n.id) from public.fe_comprobantes n where n.asociado_id = c.id and n.estado <> 'cancelado'), '[]'::jsonb))
    from public.fe_comprobantes c where c.negocio_id = v_neg and c.id = public.fe_factura_de(p_venta_id));
end;
$$;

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
        and (coalesce(p ->> 'cambiadas', '') <> 'true' or (c.armada and c.asociado_id is null and c.estado = 'autorizado' and not c.liberada and cardinality(public.fe_cambiados(c)) > 0))
        and (nullif(p ->> 'letra', '') is null or public.fe_letra(c.tipo) = p ->> 'letra')
        and (nullif(p ->> 'estado', '') is null or c.estado = p ->> 'estado' or (p ->> 'estado' = 'pendiente' and c.estado = 'enviando'))
  ), g as (
    select * from f where case when v_texto = '' then (v_desde is null or f.dia >= v_desde) and (v_hasta is null or f.dia <= v_hasta)
      else position(v_texto in lower((f.c).receptor)) > 0
        or (v_num <> '' and (
          v_num = (f.c).cae or v_num = (f.c).doc_nro or v_num = f.venta::text or exists (select 1 from jsonb_array_elements(public.fe_tickets_de(f.c)) k where k ->> 'numero' = v_num) or v_num = (f.c).numero::text or ltrim(v_num, '0') = (f.c).numero::text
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

create or replace function public.fe_resumen()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno();
begin
  return jsonb_build_object(
    'activa', coalesce((select c.activa from public.fe_config c where c.negocio_id = v_neg), false),
    'pendientes', (select count(*) from public.fe_comprobantes c where c.negocio_id = v_neg and c.estado in ('pendiente', 'enviando')),
    'por_acreditar', (select count(*) from public.fe_comprobantes c where c.negocio_id = v_neg and c.armada and c.asociado_id is null and c.estado = 'autorizado' and not c.liberada and cardinality(public.fe_cambiados(c)) > 0),
    'rechazados', (select count(*) from public.fe_comprobantes c where c.negocio_id = v_neg and c.estado = 'rechazado'),
    'certificado_vence', (select x.vence from public.fe_certificados x where x.negocio_id = v_neg and x.estado = 'activo'));
end;
$$;

revoke all on function public.fe_queda(public.fe_comprobantes), public.fe_cambiados(public.fe_comprobantes), public.fe_devs(public.fe_comprobantes), public.fe_anuladas(public.fe_comprobantes),
  public.fe_renglones(public.fe_comprobantes), public.fe_armada_mia(uuid, bigint), public.fe_para_acreditar(bigint), public.fe_acreditar_armada(jsonb), public.fe_cancelar_nota(bigint), public.fe_sin_nota(bigint),
  public.fe_liberar(bigint), public.fe_reporte(date, date) from public, anon, authenticated, service_role;
grant execute on function public.fe_para_acreditar(bigint), public.fe_acreditar_armada(jsonb), public.fe_cancelar_nota(bigint), public.fe_sin_nota(bigint), public.fe_liberar(bigint), public.fe_reporte(date, date) to authenticated;
