-- =====================================================================
-- Factura electrónica (ARCA), etapa 3, parte 3: notas de crédito A (tipo 3) y B (tipo 8). La misma comparación que en la C, por alícuota:
--     falta acreditar = facturado − ya acreditado − lo que queda de la venta
-- Se usan las alícuotas de la factura, aunque los productos hayan cambiado. Si el redondeo deja una alícuota en contra por centavos, se
-- acomoda en la mayor: el total de la nota es siempre exacto. Solo cambia lo nuestro (fe_*).
-- =====================================================================
alter table public.fe_comprobantes drop constraint fe_comprobantes_tipo_check;
alter table public.fe_comprobantes add constraint fe_comprobantes_tipo_check check (tipo in (1, 3, 6, 8, 11, 13));
alter table public.fe_comprobantes drop constraint fe_comprobantes_nota;
alter table public.fe_comprobantes add constraint fe_comprobantes_nota check ((tipo in (3, 8, 13)) = (asociado_id is not null));

-- Los importes de un detalle A o B, por destino y con IVA incluido: { "iva:21": { codigo, pct, arca_id, monto }, "exento": { monto }, … }
create or replace function public.fe_brutos(d jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select coalesce((select jsonb_object_agg('iva:' || (x ->> 'codigo'), jsonb_build_object('codigo', x ->> 'codigo', 'pct', x -> 'pct', 'arca_id', x -> 'arca_id',
        'monto', (x ->> 'base')::numeric + (x ->> 'importe')::numeric)) from jsonb_array_elements(coalesce(d -> 'iva', '[]'::jsonb)) x), '{}'::jsonb)
    || jsonb_build_object('exento', jsonb_build_object('monto', coalesce((d ->> 'exento')::numeric, 0)), 'no_gravado', jsonb_build_object('monto', coalesce((d ->> 'no_gravado')::numeric, 0)),
        'tributos', jsonb_build_object('monto', coalesce((d ->> 'tributos')::numeric, 0)));
$$;

-- a − b, destino por destino
create or replace function public.fe_restar(a jsonb, b jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_object_agg(k, coalesce(a -> k, b -> k) || jsonb_build_object('monto', coalesce((a -> k ->> 'monto')::numeric, 0) - coalesce((b -> k ->> 'monto')::numeric, 0)))
    from (select jsonb_object_keys(a) as k union select jsonb_object_keys(b)) x;
$$;

-- Los importes de la nota de una factura A o B por p_falta: lo que se agrega a su detalle
create or replace function public.fe_importes_nota(c public.fe_comprobantes, p_falta numeric)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v public.ventas; r jsonb; v_resto jsonb; n record; v_mal numeric; v_mayor text; v_iva jsonb := '[]'; v_neto numeric := 0; v_ivat numeric := 0; v_base numeric; v_int numeric; x record;
begin
  select * into v from public.ventas where id = c.venta_id;
  r := public.fe_brutos(c.detalle);
  v_int := coalesce((c.detalle ->> 'internos')::numeric, 0);
  for n in select detalle from public.fe_comprobantes where asociado_id = c.id and estado <> 'cancelado' loop
    r := public.fe_restar(r, public.fe_brutos(n.detalle));
    v_int := v_int - coalesce((n.detalle ->> 'internos')::numeric, 0);
  end loop;
  if not v.anulada and v.total - public.devuelto_venta(v.id) > 0 then
    v_resto := public.fe_calcular(c.negocio_id, public.fe_detalle(v.id), c.detalle);
    r := public.fe_restar(r, public.fe_brutos(v_resto));
    v_int := v_int - coalesce((v_resto ->> 'internos')::numeric, 0);
  end if;
  -- centavos en contra: se sacan del destino más grande (y si no alcanza, del que sigue)
  v_mal := coalesce((select sum((value ->> 'monto')::numeric) from jsonb_each(r) where (value ->> 'monto')::numeric < 0), 0);
  if v_mal < 0 then
    r := (select jsonb_object_agg(key, value || jsonb_build_object('monto', greatest((value ->> 'monto')::numeric, 0))) from jsonb_each(r));
    for x in select key, (value ->> 'monto')::numeric as monto from jsonb_each(r) order by (value ->> 'monto')::numeric desc, key loop
      exit when v_mal >= 0 or x.monto <= 0;
      r := jsonb_set(r, array[x.key, 'monto'], to_jsonb(x.monto - least(x.monto, -v_mal)));
      v_mal := v_mal + least(x.monto, -v_mal);
    end loop;
  end if;
  if (select sum((value ->> 'monto')::numeric) from jsonb_each(r)) <> p_falta then raise exception 'La nota de crédito no cierra con lo que falta acreditar' using errcode = 'P0001'; end if;
  for x in select value from jsonb_each(r) where value ? 'codigo' and (value ->> 'monto')::numeric > 0 order by (value ->> 'arca_id')::integer loop
    v_base := round((x.value ->> 'monto')::numeric / (1 + (x.value ->> 'pct')::numeric / 100), 2);
    v_iva := v_iva || jsonb_build_array(jsonb_build_object('codigo', x.value -> 'codigo', 'arca_id', x.value -> 'arca_id', 'pct', x.value -> 'pct', 'base', v_base, 'importe', (x.value ->> 'monto')::numeric - v_base));
    v_neto := v_neto + v_base; v_ivat := v_ivat + (x.value ->> 'monto')::numeric - v_base;
  end loop;
  return jsonb_build_object('iva', v_iva, 'neto', v_neto, 'iva_total', v_ivat, 'exento', (r -> 'exento' ->> 'monto')::numeric, 'no_gravado', (r -> 'no_gravado' ->> 'monto')::numeric,
    'tributos', (r -> 'tributos' ->> 'monto')::numeric, 'internos', greatest(v_int, 0), 'internos_modo', c.detalle -> 'internos_modo');
end;
$$;

-- Encola la nota de una factura, si falta acreditar algo. Los renglones: los de las devoluciones que la factura y sus notas no tenían en
-- cuenta y, si la venta se anuló, los que quedaban. En A y B llevan el IVA que tenían en la factura.
create or replace function public.fe_acreditar(p_factura bigint, p_usuario bigint)
returns bigint language plpgsql volatile security definer set search_path = '' as $$
declare c public.fe_comprobantes; v public.ventas; v_falta numeric; v_devs bigint[]; v_items jsonb; v_id bigint; v_ab boolean; d jsonb;
begin
  select * into c from public.fe_comprobantes where id = p_factura and asociado_id is null and estado = 'autorizado' for update;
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

-- ---------- Igual que antes, para todas las letras ----------
create or replace function public.fe_revisar_notas()
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_emitir(); v_u bigint := public.usuario_actual_id(); v_ids bigint[]; v_id bigint; v_nuevo bigint; r jsonb := '[]';
begin
  select array_agg(c.id order by c.id) into v_ids from public.fe_comprobantes c join public.ventas v on v.id = c.venta_id
    where c.negocio_id = v_neg and c.asociado_id is null and c.estado = 'autorizado'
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

create or replace function public.fe_reintentar_nota(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_emitir();
begin
  update public.fe_comprobantes set estado = 'pendiente', error = null, usuario_id = public.usuario_actual_id()
    where id = p_id and negocio_id = v_neg and asociado_id is not null and estado = 'rechazado';
  if not found then raise exception 'Esa nota de crédito no está rechazada' using errcode = 'P0002'; end if;
  return public.fe_comprobante_json(p_id);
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
    d := public.fe_detalle(c.venta_id);
    if v.anulada or (d ->> 'importe')::numeric <= 0 then
      update public.fe_comprobantes set estado = 'cancelado', error = 'La venta se anuló o se devolvió antes de emitir la factura' where id = c.id;
      return jsonb_build_object('accion', 'listo');
    end if;
    if c.tipo <> 11 then d := public.fe_calcular(p_neg, d, c.detalle); end if;   -- con el IVA de cuando se pidió
  end if;
  update public.fe_comprobantes set estado = 'enviando', toma = v_toma, tomado_hasta = now() + interval '90 seconds', intentos = intentos + 1,
      importe = case when c.asociado_id is not null then c.importe else (d ->> 'importe')::numeric end, detalle = d, punto_venta = f.punto_venta, numero = null, fecha = null, error = null,
      devoluciones = case when c.asociado_id is not null then c.devoluciones else coalesce((select array_agg(x.id) from public.devoluciones x where x.venta_id = c.venta_id), '{}') end,
      emisor = jsonb_build_object('cuit', f.cuit, 'razon_social', f.razon_social, 'condicion_iva', f.condicion_iva, 'iibb', f.iibb,
        'inicio_actividades', f.inicio_actividades, 'domicilio', f.domicilio)
    where id = c.id returning * into c;
  return jsonb_build_object('accion', 'enviar', 'toma', v_toma, 'hoy', public.hoy_negocio(p_neg), 'cuit', f.cuit, 'punto_venta', c.punto_venta, 'tipo', c.tipo,
    'importe', c.importe, 'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'asociado', v_asoc, 'importes', public.fe_importes(c.detalle));
end;
$$;

revoke all on function public.fe_brutos(jsonb), public.fe_restar(jsonb, jsonb), public.fe_importes_nota(public.fe_comprobantes, numeric) from public, anon, authenticated, service_role;
