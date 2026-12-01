-- =====================================================================
-- Factura electrónica: tickets pendientes de facturar. Las ventas que salieron con ticket quedan pendientes; después se juntan varias en una
-- factura "armada" (o se factura una sola, como siempre). No toca las ventas: el ticket manda en caja, stock, cuentas y reportes.
--   - fe_comprobantes.armada: factura de varios tickets (fe_comprobante_ventas). venta_id es la primera. Cada ticket va en una sola factura.
--   - Los renglones llevan lo que se cobró de verdad (descuentos, promociones y recargos adentro) y el IVA de su producto el día de la venta.
--   - Sus notas de crédito no salen solas (no se comparan con la venta): las arma el dueño.
--   - Pendientes: desde que el negocio activó la factura (fe_config.pendientes_desde). Las de antes no aparecen.
-- =====================================================================
alter table public.fe_config add column pendientes_desde timestamptz;
update public.fe_config set pendientes_desde = now() where activa;

alter table public.fe_comprobantes add column armada boolean not null default false;
create table public.fe_comprobante_ventas (
  comprobante_id bigint not null,
  negocio_id uuid not null,
  venta_id bigint not null,
  ticket jsonb not null,                                     -- cómo era el ticket al armarla: { importe, items }
  primary key (comprobante_id, venta_id),
  foreign key (comprobante_id, negocio_id) references public.fe_comprobantes (id, negocio_id) on delete cascade,
  foreign key (venta_id, negocio_id) references public.ventas (id, negocio_id)
);
create index fe_comprobante_ventas_venta on public.fe_comprobante_ventas (venta_id);
alter table public.fe_comprobante_ventas enable row level security;
revoke all on public.fe_comprobante_ventas from public, anon, authenticated, service_role;

-- La factura que ya tiene una venta (sola o con otras)
create or replace function public.fe_factura_de(p_venta bigint)
returns bigint language sql stable security definer set search_path = '' as $$
  select coalesce((select id from public.fe_comprobantes where venta_id = p_venta and tipo in (1, 6, 11) and estado <> 'cancelado'),
    (select c.id from public.fe_comprobante_ventas t join public.fe_comprobantes c on c.id = t.comprobante_id where t.venta_id = p_venta and c.estado <> 'cancelado' limit 1));
$$;

-- Las ventas de un comprobante
create or replace function public.fe_ventas_de(c public.fe_comprobantes)
returns bigint[] language sql stable security definer set search_path = '' as $$
  select case when c.armada then (select array_agg(t.venta_id order by t.venta_id) from public.fe_comprobante_ventas t where t.comprobante_id = coalesce(c.asociado_id, c.id)) else array[c.venta_id] end;
$$;
-- Los tickets de una armada, o null: [{ id, numero }]
create or replace function public.fe_tickets_de(c public.fe_comprobantes)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when c.armada then (select jsonb_agg(jsonb_build_object('id', v.id, 'numero', v.numero) order by v.numero) from public.fe_comprobante_ventas t join public.ventas v on v.id = t.venta_id
    where t.comprobante_id = coalesce(c.asociado_id, c.id)) end;
$$;

-- Los datos del cliente y la letra, controlados (lo que hacía fe_pedir)
create or replace function public.fe_receptor(p_neg uuid, p jsonb, p_importe numeric)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_ri boolean; v_cbte integer; v_tipo integer; v_nro text; v_cond integer; v_nombre text; v_dom text;
begin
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
    if v_nro = (select cuit from public.fe_config where negocio_id = p_neg) then raise exception 'El CUIT del cliente no puede ser el del negocio' using errcode = '22023'; end if;
    if v_cond not in (1, 4, 5, 6, 13, 15, 16) then raise exception 'La condición frente al IVA del cliente no es válida' using errcode = '22023'; end if;
  else
    raise exception 'El tipo de documento no es válido' using errcode = '22023';
  end if;
  if greatest(length(v_nombre), length(v_dom)) > 120 then raise exception 'Algún texto es demasiado largo' using errcode = '22023'; end if;

  -- la letra: un responsable inscripto emite A a otro responsable inscripto o a un monotributista (con CUIT) y B a los demás; el resto, C
  v_ri := (select condicion_iva = 'responsable_inscripto' from public.fe_config where negocio_id = p_neg);
  v_cbte := case when not v_ri then 11 when v_tipo = 80 and v_cond in (1, 6, 13, 16) then 1 else 6 end;
  if v_cbte = 1 and (v_nombre = '' or v_dom = '') then
    raise exception 'Para la Factura A hacen falta la razón social y el domicilio del cliente' using errcode = '22023';
  end if;
  if v_tipo = 99 and p_importe >= (select tope_sin_identificar from public.fe_parametros) then
    raise exception 'Por el importe hay que identificar al cliente: cargá su DNI o CUIT' using errcode = 'P0001', hint = 'documento';
  end if;
  return jsonb_build_object('tipo', v_cbte, 'doc_tipo', v_tipo, 'doc_nro', v_nro, 'condicion_iva', v_cond, 'receptor', v_nombre, 'domicilio', v_dom);
end;
$$;

-- Igual que antes; un ticket de una armada no se pide solo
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

-- Lo que queda de un ticket, con lo cobrado de verdad en cada renglón: { importe, items }. Con IVA, si el negocio es responsable inscripto.
create or replace function public.fe_ticket(p_neg uuid, p_venta bigint, p_ri boolean)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v public.ventas; d jsonb;
begin
  select * into v from public.ventas where id = p_venta;
  d := public.fe_detalle(p_venta);
  if (d ->> 'importe')::numeric <= 0 then return jsonb_build_object('importe', 0, 'items', '[]'::jsonb); end if;
  d := public.fe_calcular(p_neg, d, null);
  return jsonb_build_object('importe', d -> 'importe', 'items', (
    select jsonb_agg((case when p_ri then i else jsonb_build_object('id', i -> 'id', 'producto_id', i -> 'producto_id', 'nombre', i -> 'nombre', 'cantidad', i -> 'cantidad', 'por_peso', i -> 'por_peso') end)
        || jsonb_build_object('id', coalesce(i ->> 'id', (-p_venta)::text)::bigint, 'importe', i -> 'final', 'venta_id', p_venta, 'ticket', v.numero) order by o)
      from jsonb_array_elements(d -> 'items') with ordinality x(i, o)));
end;
$$;

-- Los tickets pendientes: { cliente: id | 'sin' | vacío (todos), desde, hasta, texto (número o cliente) }. Lo último primero, hasta 500.
-- Los importes totales, solo para el dueño.
create or replace function public.fe_tickets(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_neg uuid := public.requiere_negocio(); v_tz text; v_desde date; v_hasta date; v_cli text := coalesce(p ->> 'cliente', ''); v_texto text := lower(btrim(coalesce(p ->> 'texto', '')));
  v_inicio timestamptz; r jsonb;
begin
  perform public.requiere_usuario();
  perform public.requiere_modulo('factura_electronica');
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
        -- (lo mismo que fe_factura_de is null, escrito acá para que sea rápido)
        and not exists (select 1 from public.fe_comprobantes c where c.venta_id = v.id and c.tipo in (1, 6, 11) and c.estado <> 'cancelado')
        and not exists (select 1 from public.fe_comprobante_ventas z join public.fe_comprobantes c on c.id = z.comprobante_id where z.venta_id = v.id and c.estado <> 'cancelado')
  ), t as (
    select * from f where f.total - f.devuelto > 0.004
  ), g as (
    select * from t where (v_cli = '' or (v_cli = 'sin' and t.cliente_id is null) or t.cliente_id::text = v_cli)
      and (v_texto = '' or t.numero::text = ltrim(v_texto, '#') or position(v_texto in lower(t.cliente)) > 0)
  )
  select jsonb_build_object('desde', v_inicio, 'activa', public.fe_emite(v_neg), 'cantidad', (select count(*) from g),
    'importe', case when public.es_admin() then (select coalesce(sum(total - devuelto), 0) from g) end,
    'clientes', coalesce((select jsonb_agg(jsonb_build_object('id', x.cliente_id, 'nombre', x.cliente, 'cantidad', x.n) order by x.cliente) from (
        select cliente_id, cliente, count(*) as n from t where cliente_id is not null group by 1, 2) x), '[]'::jsonb),
    'sin_cliente', (select count(*) from t where cliente_id is null),
    'tickets', coalesce((select jsonb_agg(jsonb_build_object('id', h.id, 'numero', h.numero, 'fecha', h.fecha, 'cliente_id', h.cliente_id, 'cliente', h.cliente, 'importe', h.total - h.devuelto, 'devuelto', h.devuelto,
        'resumen', (select string_agg(i.nombre, ', ' order by i.id) from (select id, nombre from public.venta_items where venta_id = h.id order by id limit 4) i)) order by h.fecha desc, h.id desc)
      from (select * from g order by fecha desc, id desc limit 500) h), '[]'::jsonb)) into r;
  return r;
end;
$$;

-- Los tickets que se van a juntar, controlados
create or replace function public.fe_tomar_tickets(p_neg uuid, p_ventas jsonb)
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
    if public.fe_factura_de(x.id) is not null then raise exception 'El ticket #% ya tiene factura', x.numero using errcode = 'P0001'; end if;
  end loop;
  if (select count(distinct cliente_id) from public.ventas where id = any (v_ids)) > 1 then raise exception 'Los tickets son de distintos clientes: facturalos por separado' using errcode = 'P0001'; end if;
  return v_ids;
end;
$$;

-- Para mostrarla antes de emitir: los tickets con sus renglones y los datos del cliente. p_factura: la rechazada que se corrige.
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
  return jsonb_build_object('tickets', v_tickets, 'importe', (select sum((t -> 'ticket' ->> 'importe')::numeric) from jsonb_array_elements(v_tickets) t), 'cliente_id', v_cliente,
    'cliente', (select nombre from public.clientes where id = v_cliente),
    'datos', case when c.id is not null and c.doc_tipo <> 99 then jsonb_build_object('doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'nombre', c.receptor, 'domicilio', c.domicilio)
      else public.cliente_fiscal(v_cliente) end);
end;
$$;

-- Arma la factura: { ventas: [id], receptor: { doc_tipo, … }, importe (el que se mostró), reemplaza: id de la rechazada que se corrige }.
create or replace function public.fe_armar(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.fe_requiere_emitir(); v_u bigint := public.usuario_actual_id(); v_ids bigint[]; v_id bigint; c public.fe_comprobantes; v_ri boolean; d jsonb; x jsonb; v_tickets jsonb := '{}'; t jsonb;
  v_items jsonb := '[]'; v_total numeric := 0;
begin
  perform 1 from public.negocios where id = v_neg for update;
  v_ri := (select condicion_iva = 'responsable_inscripto' from public.fe_config where negocio_id = v_neg);
  if p ->> 'reemplaza' is null then v_ids := public.fe_tomar_tickets(v_neg, p -> 'ventas');
  else
    select * into c from public.fe_comprobantes where id = (p ->> 'reemplaza')::bigint and negocio_id = v_neg and armada and asociado_id is null and estado = 'rechazado' for update;
    if not found then raise exception 'Esa factura no se puede corregir' using errcode = 'P0002'; end if;
    update public.fe_comprobantes set estado = 'cancelado' where id = c.id;
    v_ids := public.fe_tomar_tickets(v_neg, to_jsonb(public.fe_ventas_de(c)));
  end if;
  foreach v_id in array v_ids loop
    t := public.fe_ticket(v_neg, v_id, v_ri);
    v_tickets := v_tickets || jsonb_build_object(v_id::text, t);
    v_items := v_items || (t -> 'items');
    v_total := v_total + (t ->> 'importe')::numeric;
  end loop;
  if (p ->> 'importe')::numeric is distinct from v_total then raise exception 'Algún ticket cambió: volvé a elegirlos' using errcode = 'P0001', hint = 'cambio'; end if;
  x := public.fe_receptor(v_neg, coalesce(p -> 'receptor', '{}'::jsonb), v_total);
  d := jsonb_build_object('importe', v_total, 'ajuste', 0, 'items', v_items);
  if v_ri then d := public.fe_calcular(v_neg, d, d || jsonb_build_object('internos_modo', (select internos_modo from public.fe_config where negocio_id = v_neg))); end if;
  insert into public.fe_comprobantes (negocio_id, venta_id, usuario_id, tipo, importe, detalle, doc_tipo, doc_nro, condicion_iva, receptor, domicilio, armada)
    values (v_neg, v_ids[1], v_u, (x ->> 'tipo')::integer, v_total, d, (x ->> 'doc_tipo')::integer, x ->> 'doc_nro', (x ->> 'condicion_iva')::integer, x ->> 'receptor', x ->> 'domicilio', true) returning * into c;
  insert into public.fe_comprobante_ventas (comprobante_id, negocio_id, venta_id, ticket) select c.id, v_neg, k::bigint, v from jsonb_each(v_tickets) e(k, v);
  return public.fe_comprobante_json(c.id);
end;
$$;

-- Soltar los tickets de una que no salió: vuelven a quedar pendientes
create or replace function public.fe_soltar(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_emitir();
begin
  perform 1 from public.negocios where id = v_neg for update;
  update public.fe_comprobantes set estado = 'cancelado', error = 'Se soltaron los tickets' where id = p_id and negocio_id = v_neg and armada and asociado_id is null and estado in ('pendiente', 'rechazado');
  if not found then raise exception 'Esa factura ya salió o se está emitiendo: no se pueden soltar sus tickets' using errcode = 'P0001'; end if;
  return public.fe_comprobante_json(p_id);
end;
$$;

-- ---------- Igual que antes, con las armadas ----------
create or replace function public.fe_guardar_config(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); v_cuit text; v_cond text; v_pv text; v_inicio date; v_modo text; v_formas text[]; v_activa boolean; v_internos text;
begin
  v_cuit := regexp_replace(coalesce(public.cuit_valido(p ->> 'cuit'), ''), '\D', '', 'g');   -- corta si no es válido
  v_cuit := nullif(v_cuit, '');
  v_cond := nullif(p ->> 'condicion_iva', '');
  v_pv := nullif(btrim(coalesce(p ->> 'punto_venta', '')), '');
  v_modo := coalesce(nullif(p ->> 'modo', ''), 'ticket');
  v_activa := coalesce((p ->> 'activa')::boolean, false);
  v_internos := case when p ? 'internos_modo' then nullif(p ->> 'internos_modo', '') else (select internos_modo from public.fe_config where negocio_id = v_neg) end;
  if v_internos is not null and v_internos not in ('informar', 'no_gravado', 'tributo') then
    raise exception 'La forma de facturar los impuestos internos no es válida' using errcode = '22023';
  end if;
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
    if v_cond = 'responsable_inscripto' and v_internos is null then
      raise exception 'Para activar la factura elegí cómo van los impuestos internos (consultalo con tu contador)' using errcode = '22023';
    end if;
    if not exists (select 1 from public.fe_certificados where negocio_id = v_neg and estado = 'activo' and vence > now()) then
      raise exception 'Para activar la factura falta cargar un certificado vigente' using errcode = '22023';
    end if;
  end if;
  insert into public.fe_config (negocio_id, activa, cuit, razon_social, condicion_iva, punto_venta, iibb, inicio_actividades, domicilio, modo, formas_factura, internos_modo)
    values (v_neg, v_activa, v_cuit, btrim(coalesce(p ->> 'razon_social', '')), v_cond, v_pv::integer, btrim(coalesce(p ->> 'iibb', '')), v_inicio,
            btrim(coalesce(p ->> 'domicilio', '')), v_modo, v_formas, v_internos)
    on conflict (negocio_id) do update set activa = excluded.activa, cuit = excluded.cuit, razon_social = excluded.razon_social,
      condicion_iva = excluded.condicion_iva, punto_venta = excluded.punto_venta, iibb = excluded.iibb, inicio_actividades = excluded.inicio_actividades,
      domicilio = excluded.domicilio, modo = excluded.modo, formas_factura = excluded.formas_factura, internos_modo = excluded.internos_modo, actualizado = now();
  -- los tickets pendientes de facturar empiezan la primera vez que se activa
  update public.fe_config set pendientes_desde = now() where negocio_id = v_neg and activa and pendientes_desde is null;
  return public.fe_configuracion();
end;
$$;

create or replace function public.fe_comprobante_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'venta_id', c.venta_id, 'venta_numero', v.numero, 'clave', v.clave, 'tipo', c.tipo, 'letra', public.fe_letra(c.tipo), 'estado', c.estado,
      'importe', c.importe, 'detalle', c.detalle, 'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'receptor', c.receptor,
      'domicilio', c.domicilio, 'emisor', c.emisor, 'punto_venta', c.punto_venta, 'numero', c.numero, 'fecha', c.fecha, 'cae', c.cae, 'cae_vence', c.cae_vence,
      'observaciones', c.observaciones, 'error', c.error, 'entorno', c.entorno, 'armada', c.armada,
      'tickets', public.fe_tickets_de(c),
      'asociado', (select jsonb_build_object('tipo', a.tipo, 'punto_venta', a.punto_venta, 'numero', a.numero, 'fecha', a.fecha, 'cuit', a.emisor ->> 'cuit')
                     from public.fe_comprobantes a where a.id = c.asociado_id))
    from public.fe_comprobantes c join public.ventas v on v.id = c.venta_id where c.id = p_id;
$$;

create or replace function public.fe_corto(c public.fe_comprobantes)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'tipo', c.tipo, 'letra', public.fe_letra(c.tipo), 'estado', c.estado, 'punto_venta', c.punto_venta, 'numero', c.numero,
    'importe', c.importe, 'error', c.error, 'venta_id', c.venta_id, 'armada', c.armada,
    'tickets', public.fe_tickets_de(c));
$$;

create or replace function public.fe_de_venta(p_venta_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_usuario();
  return (select public.fe_comprobante_json(c.id) || jsonb_build_object('notas',
      coalesce((select jsonb_agg(public.fe_comprobante_json(n.id) order by n.id) from public.fe_comprobantes n where n.asociado_id = c.id and n.estado <> 'cancelado'), '[]'::jsonb))
    from public.fe_comprobantes c where c.negocio_id = v_neg and c.id = public.fe_factura_de(p_venta_id));
end;
$$;

create or replace function public.fe_de_ventas(p_ids bigint[])
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_usuario();
  if cardinality(p_ids) > 5000 then raise exception 'Son demasiadas ventas' using errcode = '22023'; end if;
  return coalesce((select jsonb_object_agg(x.venta_id, x.l) from (
    select y.venta_id, jsonb_agg(public.fe_corto(c) order by c.asociado_id is not null, c.id) as l from (
        select c.id, c.venta_id from public.fe_comprobantes c where c.negocio_id = v_neg and c.venta_id = any (p_ids)
        union select c.id, t.venta_id from public.fe_comprobante_ventas t join public.fe_comprobantes c on c.id = t.comprobante_id or c.asociado_id = t.comprobante_id
          where t.negocio_id = v_neg and t.venta_id = any (p_ids)) y
      join public.fe_comprobantes c on c.id = y.id where c.estado <> 'cancelado' group by y.venta_id) x), '{}'::jsonb);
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

create or replace function public.fe_revisar_notas()
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_emitir(); v_u bigint := public.usuario_actual_id(); v_ids bigint[]; v_id bigint; v_nuevo bigint; r jsonb := '[]';
begin
  select array_agg(c.id order by c.id) into v_ids from public.fe_comprobantes c join public.ventas v on v.id = c.venta_id
    where c.negocio_id = v_neg and c.asociado_id is null and not c.armada and c.estado = 'autorizado'
      and (v.anulada or exists (select 1 from public.devoluciones d where d.venta_id = v.id)) and public.fe_falta_acreditar(c) >= 0.005;
  if v_ids is null then return r; end if;
  perform 1 from public.negocios where id = v_neg for update;   -- como las devoluciones: de a una
  foreach v_id in array v_ids loop
    v_nuevo := public.fe_acreditar(v_id, v_u);
    if v_nuevo is not null then r := r || jsonb_build_array(public.fe_comprobante_json(v_nuevo)); end if;
  end loop;
  return r;
end;
$$;

create or replace function public.fe_acreditar(p_factura bigint, p_usuario bigint)
returns bigint language plpgsql volatile security definer set search_path = '' as $$
declare c public.fe_comprobantes; v public.ventas; v_falta numeric; v_devs bigint[]; v_items jsonb; v_id bigint; v_ab boolean; d jsonb;
begin
  select * into c from public.fe_comprobantes where id = p_factura and asociado_id is null and not armada and estado = 'autorizado' for update;
  if not found then return null; end if;
  v_falta := public.fe_falta_acreditar(c);
  if v_falta < 0.005 then return null; end if;
  v_ab := c.tipo <> 11;
  select * into v from public.ventas where id = c.venta_id;
  select coalesce(array_agg(x.id order by x.id), '{}') into v_devs from public.devoluciones x
    where x.venta_id = v.id and x.id <> all (c.devoluciones)
      and not exists (select 1 from public.fe_comprobantes n where n.asociado_id = c.id and n.estado <> 'cancelado' and x.id = any (n.devoluciones));
  select coalesce(jsonb_agg(jsonb_build_object('nombre', x.nombre, 'cantidad', x.cantidad, 'por_peso', x.por_peso, 'importe', x.importe)
      || case when v_ab then coalesce((select jsonb_build_object('iva', i -> 'iva', 'iva_tipo', i -> 'iva_tipo', 'pct', i -> 'pct',
            'neto', round((i ->> 'neto')::numeric * x.importe / nullif((i ->> 'final')::numeric, 0), 2))
          from jsonb_array_elements(c.detalle -> 'items') i where (i ->> 'id')::bigint = x.venta_item_id limit 1), '{}'::jsonb) else '{}'::jsonb end order by x.id), '[]'::jsonb)
    into v_items from public.devolucion_items x where x.devolucion_id = any (v_devs);
  if v.anulada then
    if not v_ab then v_items := v_items || (public.fe_detalle(v.id) -> 'items');
    elsif v.total - public.devuelto_venta(v.id) > 0 then
      v_items := v_items || coalesce((select jsonb_agg(i || jsonb_build_object('importe', i -> 'final')) from jsonb_array_elements(public.fe_calcular(c.negocio_id, public.fe_detalle(v.id), c.detalle) -> 'items') i), '[]'::jsonb);
    end if;
  end if;
  if v_items = '[]'::jsonb then
    v_items := jsonb_build_array(jsonb_build_object('nombre', 'Devolución de la venta #' || v.numero, 'cantidad', 1, 'por_peso', false, 'importe', v_falta));
  end if;
  d := jsonb_build_object('importe', v_falta, 'items', v_items, 'ajuste', v_falta - (select sum((i ->> 'importe')::numeric) from jsonb_array_elements(v_items) i));
  if v_ab then d := d || public.fe_importes_nota(c, v_falta); end if;
  insert into public.fe_comprobantes (negocio_id, venta_id, usuario_id, tipo, importe, detalle, doc_tipo, doc_nro, condicion_iva, receptor, domicilio, asociado_id, devoluciones)
    values (c.negocio_id, c.venta_id, p_usuario, case c.tipo when 1 then 3 when 6 then 8 else 13 end, v_falta, d, c.doc_tipo, c.doc_nro, c.condicion_iva, c.receptor, c.domicilio, c.id, v_devs)
    returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.fe_srv_tomar(p_neg uuid, p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c public.fe_comprobantes; o public.fe_comprobantes; a public.fe_comprobantes; f public.fe_config; v public.ventas; d jsonb; v_asoc jsonb;
  v_toma uuid := gen_random_uuid();
begin
  perform 1 from public.negocios where id = p_neg for update;
  select * into c from public.fe_comprobantes where id = p_id and negocio_id = p_neg for update;
  if not found then raise exception 'Comprobante no encontrado' using errcode = 'P0002'; end if;
  if c.estado not in ('pendiente', 'enviando') then return jsonb_build_object('accion', 'listo'); end if;
  if c.asociado_id is not null then
    select * into a from public.fe_comprobantes where id = c.asociado_id;
    v_asoc := jsonb_build_object('tipo', a.tipo, 'punto_venta', a.punto_venta, 'numero', a.numero, 'fecha', a.fecha, 'cuit', a.emisor ->> 'cuit');
  end if;
  if c.estado = 'enviando' then
    if c.tomado_hasta > now() then return jsonb_build_object('accion', 'esperar'); end if;
    update public.fe_comprobantes set toma = v_toma, tomado_hasta = now() + interval '90 seconds', intentos = intentos + 1 where id = c.id;
    return jsonb_build_object('accion', case when c.numero is null then 'enviar' else 'recuperar' end, 'toma', v_toma, 'numero', c.numero, 'fecha', c.fecha,
      'hoy', public.hoy_negocio(p_neg), 'cuit', c.emisor ->> 'cuit', 'punto_venta', c.punto_venta, 'tipo', c.tipo, 'importe', c.importe,
      'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'asociado', v_asoc, 'importes', public.fe_importes(c.detalle));
  end if;

  if not public.fe_emite(p_neg) then raise exception 'La factura electrónica no está activada' using errcode = 'P0001'; end if;
  select * into f from public.fe_config where negocio_id = p_neg;
  select * into o from public.fe_comprobantes where negocio_id = p_neg and punto_venta = f.punto_venta and tipo = c.tipo and estado = 'enviando';
  if found then return jsonb_build_object('accion', case when o.tomado_hasta > now() then 'esperar' else 'otro' end, 'id', o.id); end if;

  if c.asociado_id is not null then
    if a.emisor ->> 'cuit' is distinct from f.cuit then
      update public.fe_comprobantes set estado = 'rechazado', error = 'La factura se emitió con otro CUIT: la nota de crédito no se puede emitir con el de ahora' where id = c.id;
      return jsonb_build_object('accion', 'listo');
    end if;
    d := c.detalle;
  else
    -- la venta pudo cambiar desde que se pidió la factura
    select * into v from public.ventas where id = c.venta_id;
    if (c.tipo = 11) = (f.condicion_iva = 'responsable_inscripto') then
      update public.fe_comprobantes set estado = 'rechazado', error = 'Cambió la condición frente al IVA del negocio: volvé a pedir la factura' where id = c.id;
      return jsonb_build_object('accion', 'listo');
    end if;
    if c.armada then
      -- un ticket que cambió desde que se armó: no se emite, y los demás vuelven a quedar pendientes
      if exists (select 1 from public.fe_comprobante_ventas t join public.ventas x on x.id = t.venta_id
                   where t.comprobante_id = c.id and (x.anulada or x.total - public.devuelto_venta(x.id) <> (t.ticket ->> 'importe')::numeric)) then
        update public.fe_comprobantes set estado = 'cancelado', error = 'Un ticket se anuló o se devolvió antes de emitir la factura: armala de nuevo' where id = c.id;
        return jsonb_build_object('accion', 'listo');
      end if;
      d := c.detalle;
    else
    d := public.fe_detalle(c.venta_id);
    if v.anulada or (d ->> 'importe')::numeric <= 0 then
      update public.fe_comprobantes set estado = 'cancelado', error = 'La venta se anuló o se devolvió antes de emitir la factura' where id = c.id;
      return jsonb_build_object('accion', 'listo');
    end if;
    if c.tipo <> 11 then d := public.fe_calcular(p_neg, d, c.detalle); end if;   -- con el IVA de cuando se pidió
    end if;
  end if;
  update public.fe_comprobantes set estado = 'enviando', toma = v_toma, tomado_hasta = now() + interval '90 seconds', intentos = intentos + 1,
      importe = case when c.asociado_id is not null then c.importe else (d ->> 'importe')::numeric end, detalle = d, punto_venta = f.punto_venta, numero = null, fecha = null, error = null,
      devoluciones = case when c.asociado_id is not null then c.devoluciones else coalesce((select array_agg(x.id) from public.devoluciones x where x.venta_id = any (public.fe_ventas_de(c))), '{}') end,
      emisor = jsonb_build_object('cuit', f.cuit, 'razon_social', f.razon_social, 'condicion_iva', f.condicion_iva, 'iibb', f.iibb,
        'inicio_actividades', f.inicio_actividades, 'domicilio', f.domicilio)
    where id = c.id returning * into c;
  return jsonb_build_object('accion', 'enviar', 'toma', v_toma, 'hoy', public.hoy_negocio(p_neg), 'cuit', f.cuit, 'punto_venta', c.punto_venta, 'tipo', c.tipo,
    'importe', c.importe, 'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'asociado', v_asoc, 'importes', public.fe_importes(c.detalle));
end;
$$;

revoke all on function public.fe_factura_de(bigint), public.fe_ventas_de(public.fe_comprobantes), public.fe_tickets_de(public.fe_comprobantes), public.fe_receptor(uuid, jsonb, numeric),
  public.fe_ticket(uuid, bigint, boolean), public.fe_tickets(jsonb), public.fe_tomar_tickets(uuid, jsonb), public.fe_para_armar(jsonb, bigint), public.fe_armar(jsonb), public.fe_soltar(bigint)
  from public, anon, authenticated, service_role;
grant execute on function public.fe_tickets(jsonb), public.fe_para_armar(jsonb, bigint), public.fe_armar(jsonb), public.fe_soltar(bigint) to authenticated;
