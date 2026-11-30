-- =====================================================================
-- Factura electrónica (ARCA), etapa 4: nota de crédito C (tipo 13). Solo cambia lo nuestro (fe_*): devolver_venta y anular_venta no
-- saben nada de esto, y no hay disparadores. Se compara:
--     falta acreditar = facturado − ya acreditado − lo que queda de la venta
-- y por esa diferencia se encola una nota (fe_revisar_notas, que la app llama al devolver o anular y cada minuto). Así da igual cuándo
-- pasó la devolución: antes de facturar, mientras se emitía, con la factura apagada o sin internet.
-- =====================================================================
alter table public.fe_comprobantes drop constraint fe_comprobantes_tipo_check;
alter table public.fe_comprobantes add constraint fe_comprobantes_tipo_check check (tipo in (11, 13));   -- 13 = Nota de crédito C
alter table public.fe_comprobantes
  add column asociado_id bigint,                             -- la factura que acredita
  add column devoluciones bigint[] not null default '{}',    -- las devoluciones que ya tiene en cuenta (para los renglones de la nota)
  add constraint fe_comprobantes_asociado foreign key (asociado_id, negocio_id) references public.fe_comprobantes (id, negocio_id),
  add constraint fe_comprobantes_nota check ((tipo = 13) = (asociado_id is not null));
drop index public.fe_comprobantes_venta;
create unique index fe_comprobantes_venta on public.fe_comprobantes (venta_id) where tipo = 11 and estado <> 'cancelado';   -- una factura por venta
create index fe_comprobantes_notas on public.fe_comprobantes (asociado_id) where asociado_id is not null;

create or replace function public.fe_comprobante_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'venta_id', c.venta_id, 'venta_numero', v.numero, 'clave', v.clave, 'tipo', c.tipo, 'letra', 'C', 'estado', c.estado,
      'importe', c.importe, 'detalle', c.detalle, 'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'receptor', c.receptor,
      'domicilio', c.domicilio, 'emisor', c.emisor, 'punto_venta', c.punto_venta, 'numero', c.numero, 'fecha', c.fecha, 'cae', c.cae, 'cae_vence', c.cae_vence,
      'observaciones', c.observaciones, 'error', c.error, 'entorno', c.entorno,
      'asociado', (select jsonb_build_object('tipo', a.tipo, 'punto_venta', a.punto_venta, 'numero', a.numero, 'fecha', a.fecha, 'cuit', a.emisor ->> 'cuit')
                     from public.fe_comprobantes a where a.id = c.asociado_id))
    from public.fe_comprobantes c join public.ventas v on v.id = c.venta_id where c.id = p_id;
$$;

-- Lo que falta acreditar de una factura autorizada
create or replace function public.fe_falta_acreditar(c public.fe_comprobantes)
returns numeric language sql stable security definer set search_path = '' as $$
  select c.importe - coalesce((select sum(n.importe) from public.fe_comprobantes n where n.asociado_id = c.id and n.estado <> 'cancelado'), 0)
      - case when v.anulada then 0 else greatest(v.total - public.devuelto_venta(v.id), 0) end
    from public.ventas v where v.id = c.venta_id;
$$;

-- Encola la nota de una factura, si falta acreditar algo. Los renglones: los de las devoluciones que la factura y sus notas no tenían en
-- cuenta y, si la venta se anuló, los que quedaban.
create or replace function public.fe_acreditar(p_factura bigint, p_usuario bigint)
returns bigint language plpgsql volatile security definer set search_path = '' as $$
declare c public.fe_comprobantes; v public.ventas; v_falta numeric; v_devs bigint[]; v_items jsonb; v_id bigint;
begin
  select * into c from public.fe_comprobantes where id = p_factura and tipo = 11 and estado = 'autorizado' for update;
  if not found then return null; end if;
  v_falta := public.fe_falta_acreditar(c);
  if v_falta < 0.005 then return null; end if;
  select * into v from public.ventas where id = c.venta_id;
  select coalesce(array_agg(d.id order by d.id), '{}') into v_devs from public.devoluciones d
    where d.venta_id = v.id and d.id <> all (c.devoluciones)
      and not exists (select 1 from public.fe_comprobantes n where n.asociado_id = c.id and n.estado <> 'cancelado' and d.id = any (n.devoluciones));
  select coalesce(jsonb_agg(jsonb_build_object('nombre', x.nombre, 'cantidad', x.cantidad, 'por_peso', x.por_peso, 'importe', x.importe) order by x.id), '[]'::jsonb)
    into v_items from public.devolucion_items x where x.devolucion_id = any (v_devs);
  if v.anulada then v_items := v_items || (public.fe_detalle(v.id) -> 'items'); end if;
  if v_items = '[]'::jsonb then
    v_items := jsonb_build_array(jsonb_build_object('nombre', 'Devolución de la venta #' || v.numero, 'cantidad', 1, 'por_peso', false, 'importe', v_falta));
  end if;
  insert into public.fe_comprobantes (negocio_id, venta_id, usuario_id, tipo, importe, detalle, doc_tipo, doc_nro, condicion_iva, receptor, domicilio, asociado_id, devoluciones)
    values (c.negocio_id, c.venta_id, p_usuario, 13, v_falta,
      jsonb_build_object('importe', v_falta, 'items', v_items, 'ajuste', v_falta - (select sum((i ->> 'importe')::numeric) from jsonb_array_elements(v_items) i)),
      c.doc_tipo, c.doc_nro, c.condicion_iva, c.receptor, c.domicilio, c.id, v_devs)
    returning id into v_id;
  return v_id;
end;
$$;

-- Revisa las facturas del negocio y encola las notas que falten. Devuelve las nuevas (para emitirlas enseguida).
create or replace function public.fe_revisar_notas()
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_emitir(); v_u bigint := public.usuario_actual_id(); v_ids bigint[]; v_id bigint; v_nuevo bigint; r jsonb := '[]';
begin
  select array_agg(c.id order by c.id) into v_ids from public.fe_comprobantes c join public.ventas v on v.id = c.venta_id
    where c.negocio_id = v_neg and c.tipo = 11 and c.estado = 'autorizado'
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

-- Una nota rechazada se vuelve a intentar tal cual (la factura se corrige con fe_pedir_venta)
create or replace function public.fe_reintentar_nota(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_emitir();
begin
  update public.fe_comprobantes set estado = 'pendiente', error = null, usuario_id = public.usuario_actual_id()
    where id = p_id and negocio_id = v_neg and tipo = 13 and estado = 'rechazado';
  if not found then raise exception 'Esa nota de crédito no está rechazada' using errcode = 'P0002'; end if;
  return public.fe_comprobante_json(p_id);
end;
$$;

-- La factura de una venta, con sus notas de crédito
create or replace function public.fe_de_venta(p_venta_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_usuario();
  return (select public.fe_comprobante_json(c.id) || jsonb_build_object('notas',
      coalesce((select jsonb_agg(public.fe_comprobante_json(n.id) order by n.id) from public.fe_comprobantes n where n.asociado_id = c.id and n.estado <> 'cancelado'), '[]'::jsonb))
    from public.fe_comprobantes c where c.negocio_id = v_neg and c.venta_id = p_venta_id and c.tipo = 11 and c.estado <> 'cancelado');
end;
$$;

-- Igual que antes, más las notas: no cambian de importe al tomarlas, y llevan la factura que acreditan
create or replace function public.fe_srv_tomar(p_neg uuid, p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c public.fe_comprobantes; o public.fe_comprobantes; a public.fe_comprobantes; f public.fe_config; v public.ventas; d jsonb; v_asoc jsonb;
  v_toma uuid := gen_random_uuid();
begin
  perform 1 from public.negocios where id = p_neg for update;
  select * into c from public.fe_comprobantes where id = p_id and negocio_id = p_neg for update;
  if not found then raise exception 'Comprobante no encontrado' using errcode = 'P0002'; end if;
  if c.estado not in ('pendiente', 'enviando') then return jsonb_build_object('accion', 'listo'); end if;
  if c.tipo = 13 then
    select * into a from public.fe_comprobantes where id = c.asociado_id;
    v_asoc := jsonb_build_object('tipo', a.tipo, 'punto_venta', a.punto_venta, 'numero', a.numero, 'fecha', a.fecha, 'cuit', a.emisor ->> 'cuit');
  end if;
  if c.estado = 'enviando' then
    if c.tomado_hasta > now() then return jsonb_build_object('accion', 'esperar'); end if;
    update public.fe_comprobantes set toma = v_toma, tomado_hasta = now() + interval '90 seconds', intentos = intentos + 1 where id = c.id;
    return jsonb_build_object('accion', case when c.numero is null then 'enviar' else 'recuperar' end, 'toma', v_toma, 'numero', c.numero, 'fecha', c.fecha,
      'hoy', public.hoy_negocio(p_neg), 'cuit', c.emisor ->> 'cuit', 'punto_venta', c.punto_venta, 'tipo', c.tipo, 'importe', c.importe,
      'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'asociado', v_asoc);
  end if;

  if not public.fe_emite(p_neg) then raise exception 'La factura electrónica no está activada' using errcode = 'P0001'; end if;
  select * into f from public.fe_config where negocio_id = p_neg;
  select * into o from public.fe_comprobantes where negocio_id = p_neg and punto_venta = f.punto_venta and tipo = c.tipo and estado = 'enviando';
  if found then return jsonb_build_object('accion', case when o.tomado_hasta > now() then 'esperar' else 'otro' end, 'id', o.id); end if;

  if c.tipo = 13 then
    if a.emisor ->> 'cuit' is distinct from f.cuit then
      update public.fe_comprobantes set estado = 'rechazado', error = 'La factura se emitió con otro CUIT: la nota de crédito no se puede emitir con el de ahora' where id = c.id;
      return jsonb_build_object('accion', 'listo');
    end if;
    d := c.detalle;
  else
    -- la venta pudo cambiar desde que se pidió la factura
    select * into v from public.ventas where id = c.venta_id;
    d := public.fe_detalle(c.venta_id);
    if v.anulada or (d ->> 'importe')::numeric <= 0 then
      update public.fe_comprobantes set estado = 'cancelado', error = 'La venta se anuló o se devolvió antes de emitir la factura' where id = c.id;
      return jsonb_build_object('accion', 'listo');
    end if;
  end if;
  update public.fe_comprobantes set estado = 'enviando', toma = v_toma, tomado_hasta = now() + interval '90 seconds', intentos = intentos + 1,
      importe = case when c.tipo = 13 then c.importe else (d ->> 'importe')::numeric end, detalle = d, punto_venta = f.punto_venta, numero = null, fecha = null, error = null,
      devoluciones = case when c.tipo = 13 then c.devoluciones else coalesce((select array_agg(x.id) from public.devoluciones x where x.venta_id = c.venta_id), '{}') end,
      emisor = jsonb_build_object('cuit', f.cuit, 'razon_social', f.razon_social, 'condicion_iva', f.condicion_iva, 'iibb', f.iibb,
        'inicio_actividades', f.inicio_actividades, 'domicilio', f.domicilio)
    where id = c.id returning * into c;
  return jsonb_build_object('accion', 'enviar', 'toma', v_toma, 'hoy', public.hoy_negocio(p_neg), 'cuit', f.cuit, 'punto_venta', c.punto_venta, 'tipo', c.tipo,
    'importe', c.importe, 'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'asociado', v_asoc);
end;
$$;

revoke all on function public.fe_falta_acreditar(public.fe_comprobantes), public.fe_acreditar(bigint, bigint), public.fe_revisar_notas(),
  public.fe_reintentar_nota(bigint) from public, anon, authenticated, service_role;
grant execute on function public.fe_revisar_notas(), public.fe_reintentar_nota(bigint) to authenticated;
