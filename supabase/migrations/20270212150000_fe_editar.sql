-- =====================================================================
-- Factura electrónica: en las facturas de tickets, el dueño puede cambiar el nombre, la cantidad y el precio de un renglón o sacarlo (no
-- facturable), y marcar un ticket entero como no facturable. No cambia las ventas: el ticket manda en caja, stock, cuentas y reportes.
--   - fe_comprobantes.cambios (null = sin cambios): { pedido, renglones: [{ ticket, antes, despues | null }], tickets (lo que sumaban), usuario, fecha }.
--     Lo ve solo el dueño. Cómo era cada ticket queda además en fe_comprobante_ventas.
--   - El IVA no se cambia: es el de su producto el día de la venta.
-- =====================================================================
alter table public.fe_comprobantes add column cambios jsonb;
create table public.fe_descartes (
  venta_id bigint primary key,
  negocio_id uuid not null,
  usuario_id bigint not null,
  motivo text not null default '' check (length(motivo) <= 200),
  fecha timestamptz not null default now(),
  foreign key (venta_id, negocio_id) references public.ventas (id, negocio_id) on delete cascade,
  foreign key (usuario_id, negocio_id) references public.usuarios (id, negocio_id)
);
create index fe_descartes_negocio on public.fe_descartes (negocio_id);
alter table public.fe_descartes enable row level security;
revoke all on public.fe_descartes from public, anon, authenticated, service_role;

-- Marcar tickets como no facturables, o volverlos a pendientes (dueño). Devuelven cuántos.
create or replace function public.fe_descartar(p_ventas jsonb, p_motivo text)
returns integer language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); v_ids bigint[];
begin
  perform 1 from public.negocios where id = v_neg for update;
  if length(btrim(coalesce(p_motivo, ''))) > 200 then raise exception 'El motivo es demasiado largo' using errcode = '22023'; end if;
  v_ids := public.fe_tomar_tickets(v_neg, p_ventas, true);
  insert into public.fe_descartes (venta_id, negocio_id, usuario_id, motivo) select x, v_neg, public.usuario_actual_id(), btrim(coalesce(p_motivo, '')) from unnest(v_ids) x;
  return cardinality(v_ids);
end;
$$;
create or replace function public.fe_recuperar(p_ventas jsonb)
returns integer language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); v_n integer;
begin
  if jsonb_typeof(p_ventas) is distinct from 'array' then raise exception 'Elegí los tickets' using errcode = '22023'; end if;
  delete from public.fe_descartes where negocio_id = v_neg and venta_id in (select e::bigint from jsonb_array_elements_text(p_ventas) e);
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;

-- ---------- Igual que antes, con los cambios y los descartes ----------
drop function public.fe_tomar_tickets(uuid, jsonb);
create or replace function public.fe_pedir(p_clave uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.fe_requiere_emitir(); v_u bigint := public.usuario_actual_id(); v public.ventas; c public.fe_comprobantes; d jsonb; v_ri boolean; x jsonb;
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into v from public.ventas where negocio_id = v_neg and clave = p_clave;
  if not found then return jsonb_build_object('estado', 'sin_venta'); end if;
  select * into c from public.fe_comprobantes where id = public.fe_factura_de(v.id);
  if found and c.estado <> 'rechazado' then return public.fe_comprobante_json(c.id); end if;
  if c.armada then raise exception 'Ese ticket está en una factura de varios tickets que ARCA rechazó: corregila en Comprobantes' using errcode = 'P0001'; end if;
  if exists (select 1 from public.fe_descartes where venta_id = v.id) then raise exception 'Ese ticket está marcado como no facturable: volvelo a pendiente en Comprobantes' using errcode = 'P0001'; end if;
  if v.anulada then raise exception 'La venta está anulada: no se puede facturar' using errcode = 'P0001'; end if;

  v_ri := (select condicion_iva = 'responsable_inscripto' from public.fe_config where negocio_id = v_neg);
  d := public.fe_detalle(v.id);
  x := public.fe_receptor(v_neg, p, (d ->> 'importe')::numeric);
  if v_ri and (d ->> 'importe')::numeric > 0 then d := public.fe_calcular(v_neg, d, null); end if;   -- el IVA queda como es ahora
  if (d ->> 'importe')::numeric <= 0 then raise exception 'No queda nada de esta venta para facturar' using errcode = 'P0001'; end if;
  if c.id is not null then
    update public.fe_comprobantes set estado = 'pendiente', tipo = (x ->> 'tipo')::integer, importe = (d ->> 'importe')::numeric, detalle = d, doc_tipo = (x ->> 'doc_tipo')::integer, doc_nro = x ->> 'doc_nro',
      condicion_iva = (x ->> 'condicion_iva')::integer, receptor = x ->> 'receptor', domicilio = x ->> 'domicilio', error = null, numero = null, fecha = null, usuario_id = v_u where id = c.id;
  else
    insert into public.fe_comprobantes (negocio_id, venta_id, usuario_id, tipo, importe, detalle, doc_tipo, doc_nro, condicion_iva, receptor, domicilio)
      values (v_neg, v.id, v_u, (x ->> 'tipo')::integer, (d ->> 'importe')::numeric, d, (x ->> 'doc_tipo')::integer, x ->> 'doc_nro', (x ->> 'condicion_iva')::integer, x ->> 'receptor', x ->> 'domicilio') returning * into c;
  end if;
  return public.fe_comprobante_json(c.id);
end;
$$;

create or replace function public.fe_tomar_tickets(p_neg uuid, p_ventas jsonb, p_descartar boolean default false)
returns bigint[] language plpgsql stable security definer set search_path = '' as $$
declare v_ids bigint[]; x record;
begin
  if jsonb_typeof(p_ventas) is distinct from 'array' or jsonb_array_length(p_ventas) = 0 then raise exception 'Elegí los tickets' using errcode = '22023'; end if;
  if jsonb_array_length(p_ventas) > 300 then raise exception 'Son demasiados tickets: hasta 300 por factura' using errcode = '22023'; end if;
  select array_agg(distinct e::bigint order by e::bigint) into v_ids from jsonb_array_elements_text(p_ventas) e;
  if (select count(*) from public.ventas where negocio_id = p_neg and id = any (v_ids)) <> cardinality(v_ids) then raise exception 'Hay un ticket que no existe' using errcode = 'P0002'; end if;
  for x in select v.* from public.ventas v where v.id = any (v_ids) order by v.numero loop
    if x.anulada then raise exception 'El ticket #% está anulado', x.numero using errcode = 'P0001'; end if;
    if x.total - public.devuelto_venta(x.id) <= 0.004 then raise exception 'Del ticket #% no queda nada para facturar', x.numero using errcode = 'P0001'; end if;
    if x.fecha < (select pendientes_desde from public.fe_config where negocio_id = p_neg) then raise exception 'El ticket #% es de antes de activar la factura', x.numero using errcode = 'P0001'; end if;
    if exists (select 1 from public.fe_descartes where venta_id = x.id) then raise exception 'El ticket #% está marcado como no facturable', x.numero using errcode = 'P0001'; end if;
    if public.fe_factura_de(x.id) is not null then raise exception 'El ticket #% ya tiene factura', x.numero using errcode = 'P0001'; end if;
  end loop;
  if not p_descartar and (select count(distinct cliente_id) from public.ventas where id = any (v_ids)) > 1 then raise exception 'Los tickets son de distintos clientes: facturalos por separado' using errcode = 'P0001'; end if;
  return v_ids;
end;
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
        and not exists (select 1 from public.fe_comprobantes c where c.venta_id = v.id and c.tipo in (1, 6, 11) and c.estado <> 'cancelado')
        and not exists (select 1 from public.fe_comprobante_ventas z join public.fe_comprobantes c on c.id = z.comprobante_id where z.venta_id = v.id and c.estado <> 'cancelado')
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

create or replace function public.fe_para_armar(p_ventas jsonb, p_factura bigint default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_emitir(); v_ids bigint[]; v_ri boolean; c public.fe_comprobantes; v_cliente bigint; v_tickets jsonb;
begin
  v_ri := (select condicion_iva = 'responsable_inscripto' from public.fe_config where negocio_id = v_neg);
  if p_factura is null then v_ids := public.fe_tomar_tickets(v_neg, p_ventas);
  else
    select * into c from public.fe_comprobantes where id = p_factura and negocio_id = v_neg and armada and asociado_id is null and estado = 'rechazado';
    if not found then raise exception 'Esa factura no se puede corregir' using errcode = 'P0002'; end if;
    v_ids := public.fe_ventas_de(c);
  end if;
  select jsonb_agg(jsonb_build_object('id', v.id, 'numero', v.numero, 'fecha', v.fecha, 'ticket', public.fe_ticket(v_neg, v.id, v_ri)) order by v.numero) into v_tickets from public.ventas v where v.id = any (v_ids);
  v_cliente := (select max(cliente_id) from public.ventas where id = any (v_ids));
  return jsonb_build_object('tickets', v_tickets, 'importe', (select sum((t -> 'ticket' ->> 'importe')::numeric) from jsonb_array_elements(v_tickets) t), 'cliente_id', v_cliente, 'importe_factura', c.importe, 'cambios', case when public.es_admin() then c.cambios -> 'pedido' end,
    'cliente', (select nombre from public.clientes where id = v_cliente),
    'datos', case when c.id is not null and c.doc_tipo <> 99 then jsonb_build_object('doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'nombre', c.receptor, 'domicilio', c.domicilio)
      else public.cliente_fiscal(v_cliente) end);
end;
$$;

create or replace function public.fe_armar(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.fe_requiere_emitir(); v_u bigint := public.usuario_actual_id(); v_ids bigint[]; v_id bigint; c public.fe_comprobantes; v_ri boolean; d jsonb; x jsonb; v_tickets jsonb := '{}'; t jsonb;
  v_items jsonb := '[]'; v_total numeric := 0; v_tick numeric := 0; v_cambios jsonb := coalesce(nullif(p -> 'cambios', 'null'::jsonb), '{}'::jsonb); v_mios boolean; i jsonb; v_k jsonb; v_log jsonb := '[]'; v_sal jsonb := '[]';
  v_nom text; v_cant numeric; v_pre numeric; v_imp numeric; v_antes jsonb;
begin
  if jsonb_typeof(v_cambios) <> 'object' then raise exception 'Los cambios no son válidos' using errcode = '22023'; end if;
  v_mios := v_cambios <> '{}'::jsonb;
  if v_mios then perform public.requiere_admin(); end if;      -- cambiar o sacar renglones: solo el dueño
  perform 1 from public.negocios where id = v_neg for update;
  v_ri := (select condicion_iva = 'responsable_inscripto' from public.fe_config where negocio_id = v_neg);
  if p ->> 'reemplaza' is null then v_ids := public.fe_tomar_tickets(v_neg, p -> 'ventas');
  else
    select * into c from public.fe_comprobantes where id = (p ->> 'reemplaza')::bigint and negocio_id = v_neg and armada and asociado_id is null and estado = 'rechazado' for update;
    if not found then raise exception 'Esa factura no se puede corregir' using errcode = 'P0002'; end if;
    update public.fe_comprobantes set estado = 'cancelado' where id = c.id;
    if not p ? 'cambios' then v_cambios := coalesce(c.cambios -> 'pedido', '{}'::jsonb); end if;      -- se corrige el cliente: los cambios del dueño siguen
    v_ids := public.fe_tomar_tickets(v_neg, to_jsonb(public.fe_ventas_de(c)));
  end if;
  foreach v_id in array v_ids loop
    t := public.fe_ticket(v_neg, v_id, v_ri);
    v_tickets := v_tickets || jsonb_build_object(v_id::text, t);
    v_items := v_items || (t -> 'items');
    v_tick := v_tick + (t ->> 'importe')::numeric;
  end loop;
  if (p ->> 'importe')::numeric is distinct from v_tick then raise exception 'Algún ticket cambió: volvé a elegirlos' using errcode = 'P0001', hint = 'cambio'; end if;
  -- los cambios: { "id del renglón": { nombre, cantidad, precio, sacar } }
  if v_mios and exists (select 1 from jsonb_object_keys(v_cambios) q where q not in (select e ->> 'id' from jsonb_array_elements(v_items) e)) then
    raise exception 'Algún ticket cambió: volvé a elegirlos' using errcode = 'P0001', hint = 'cambio';
  end if;
  for i in select e from jsonb_array_elements(v_items) with ordinality y(e, o) order by o loop
    v_k := v_cambios -> (i ->> 'id');
    v_antes := jsonb_build_object('nombre', i -> 'nombre', 'cantidad', i -> 'cantidad', 'importe', i -> 'importe');
    if coalesce((v_k ->> 'sacar')::boolean, false) then
      v_log := v_log || jsonb_build_array(jsonb_build_object('ticket', i -> 'ticket', 'antes', v_antes, 'despues', null));
      continue;
    end if;
    if v_k is not null then
      v_nom := btrim(coalesce(v_k ->> 'nombre', i ->> 'nombre'));
      v_cant := coalesce(public.num(v_k, 'cantidad', 'La cantidad'), (i ->> 'cantidad')::numeric);
      v_pre := public.num(v_k, 'precio', 'El precio');
      if v_nom = '' or length(v_nom) > 120 then raise exception 'El nombre tiene que tener entre 1 y 120 letras' using errcode = '22023'; end if;
      if not (v_cant > 0 and v_cant < 1000000) or v_cant <> round(v_cant, 3) then raise exception 'La cantidad de "%" no es válida', v_nom using errcode = '22023'; end if;
      if v_pre is not null and not (v_pre > 0 and v_pre < 1000000000) then raise exception 'El precio de "%" no es válido', v_nom using errcode = '22023'; end if;
      v_imp := case when v_pre is not null then round(v_cant * v_pre, 2) when v_cant <> (i ->> 'cantidad')::numeric then round((i ->> 'importe')::numeric * v_cant / (i ->> 'cantidad')::numeric, 2)
        else (i ->> 'importe')::numeric end;
      if v_nom <> i ->> 'nombre' or v_cant <> (i ->> 'cantidad')::numeric or v_imp <> (i ->> 'importe')::numeric then
        i := i || jsonb_build_object('nombre', v_nom, 'cantidad', v_cant, 'importe', v_imp);
        v_log := v_log || jsonb_build_array(jsonb_build_object('ticket', i -> 'ticket', 'antes', v_antes, 'despues', jsonb_build_object('nombre', v_nom, 'cantidad', v_cant, 'importe', v_imp)));
      end if;
    end if;
    v_sal := v_sal || jsonb_build_array(i);
    v_total := v_total + (i ->> 'importe')::numeric;
  end loop;
  v_items := v_sal;
  if v_total <= 0 then raise exception 'No queda nada para facturar' using errcode = 'P0001'; end if;
  x := public.fe_receptor(v_neg, coalesce(p -> 'receptor', '{}'::jsonb), v_total);
  d := jsonb_build_object('importe', v_total, 'ajuste', 0, 'items', v_items);
  if v_ri then d := public.fe_calcular(v_neg, d, d || jsonb_build_object('internos_modo', (select internos_modo from public.fe_config where negocio_id = v_neg))); end if;
  insert into public.fe_comprobantes (negocio_id, venta_id, usuario_id, tipo, importe, detalle, doc_tipo, doc_nro, condicion_iva, receptor, domicilio, armada, cambios)
    values (v_neg, v_ids[1], v_u, (x ->> 'tipo')::integer, v_total, d, (x ->> 'doc_tipo')::integer, x ->> 'doc_nro', (x ->> 'condicion_iva')::integer, x ->> 'receptor', x ->> 'domicilio', true,
      case when v_log <> '[]'::jsonb then jsonb_build_object('pedido', v_cambios, 'renglones', v_log, 'tickets', v_tick, 'usuario', case when v_mios then v_u else coalesce((c.cambios ->> 'usuario')::bigint, v_u) end, 'fecha', case when v_mios then to_jsonb(now()) else coalesce(c.cambios -> 'fecha', to_jsonb(now())) end) end) returning * into c;
  insert into public.fe_comprobante_ventas (comprobante_id, negocio_id, venta_id, ticket) select c.id, v_neg, e.clave::bigint, e.valor from jsonb_each(v_tickets) e(clave, valor);
  return public.fe_comprobante_json(c.id);
end;
$$;

create or replace function public.fe_corto(c public.fe_comprobantes)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'tipo', c.tipo, 'letra', public.fe_letra(c.tipo), 'estado', c.estado, 'punto_venta', c.punto_venta, 'numero', c.numero,
    'importe', c.importe, 'error', c.error, 'venta_id', c.venta_id, 'armada', c.armada, 'editada', case when public.es_admin() then c.cambios is not null end,
    'tickets', public.fe_tickets_de(c));
$$;

create or replace function public.fe_comprobante(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); c public.fe_comprobantes; v_factura bigint;
begin
  perform public.requiere_usuario();
  select * into c from public.fe_comprobantes where id = p_id and negocio_id = v_neg;
  if not found then raise exception 'Comprobante no encontrado' using errcode = 'P0002'; end if;
  v_factura := coalesce(c.asociado_id, c.id);
  return public.fe_comprobante_json(c.id) || jsonb_build_object('creado', c.creado, 'autorizado', c.autorizado, 'intentos', c.intentos,
    'cambios', case when public.es_admin() and c.cambios is not null then jsonb_build_object('renglones', c.cambios -> 'renglones', 'tickets', c.cambios -> 'tickets', 'fecha', c.cambios -> 'fecha', 'usuario', public.nombre_usuario((c.cambios ->> 'usuario')::bigint)) end, 'usuario', public.nombre_usuario(c.usuario_id),
    'relacionados', coalesce((select jsonb_agg(public.fe_corto(x) order by x.id) from public.fe_comprobantes x
      where x.negocio_id = v_neg and x.estado <> 'cancelado' and x.id <> c.id and (x.id = v_factura or x.asociado_id = v_factura)), '[]'::jsonb));
end;
$$;

revoke all on function public.fe_tomar_tickets(uuid, jsonb, boolean), public.fe_descartar(jsonb, text), public.fe_recuperar(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.fe_descartar(jsonb, text), public.fe_recuperar(jsonb) to authenticated;
