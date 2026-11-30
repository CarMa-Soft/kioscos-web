-- =====================================================================
-- Factura electrónica: los datos fiscales del cliente salen de su ficha (clientes: documento y condición frente al IVA, con los
-- códigos de ARCA), que es el único lugar de esos datos. La factura solo los lee (cliente_fiscal). fe_clientes, que era de la etapa 2
-- y no llegó a usarse, se saca.
-- =====================================================================
create or replace function public.fe_cliente(p_cliente_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.clientes;
begin
  perform public.fe_requiere_emitir();
  c := public.requiere_cliente(p_cliente_id);
  return public.cliente_fiscal(c.id);
end;
$$;

-- Igual que antes, sin guardar los datos del cliente. p: { doc_tipo, doc_nro, condicion_iva, nombre, domicilio }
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
  return public.fe_comprobante_json(c.id);
end;
$$;

drop table public.fe_clientes;
