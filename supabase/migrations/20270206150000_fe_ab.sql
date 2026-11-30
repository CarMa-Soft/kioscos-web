-- =====================================================================
-- Factura electrónica (ARCA), etapa 3, parte 2: Factura A (tipo 1) y B (tipo 6) de los responsables inscriptos. Solo cambia lo nuestro (fe_*).
--   - fe_alicuotas: las alícuotas de IVA, iguales para todos los negocios. Las mantiene CarMa-Soft (editor SQL): una nueva se agrega con un
--     insert y sale sola en las pantallas; una que no va más, ofrecer = false. Cada factura guarda el porcentaje con que salió.
--   - fe_calcular: del total cobrado (precios finales) saca el neto y el IVA por alícuota. Los descuentos y recargos de la venta se reparten
--     entre los renglones en proporción. Siempre: neto + IVA + exento + no gravado + tributos = total, al centavo.
--   - Impuestos internos: cada negocio elige cómo van (fe_config.internos_modo; sin valor de fábrica: lo define su contador):
--     'informar' (parte del precio gravado, solo se muestran), 'no_gravado' o 'tributo' (tributo 4 de ARCA).
-- =====================================================================
create table public.fe_alicuotas (
  codigo text primary key check (codigo ~ '^[a-z0-9._]{1,20}$'),
  nombre text not null,
  tipo text not null check (tipo in ('gravado', 'exento', 'no_gravado')),
  pct numeric(5, 2) check (pct >= 0 and pct < 100),
  arca_id smallint unique,                                   -- el código de ARCA (FEParamGetTiposIva)
  orden smallint not null,
  ofrecer boolean not null default true,
  check ((tipo = 'gravado') = (pct is not null)),
  check ((tipo = 'gravado') = (arca_id is not null))
);
insert into public.fe_alicuotas (codigo, nombre, tipo, pct, arca_id, orden) values
  ('21', '21%', 'gravado', 21, 5, 1), ('10.5', '10,5%', 'gravado', 10.5, 4, 2), ('27', '27%', 'gravado', 27, 6, 3), ('5', '5%', 'gravado', 5, 8, 4),
  ('2.5', '2,5%', 'gravado', 2.5, 9, 5), ('0', '0%', 'gravado', 0, 3, 6), ('exento', 'Exento', 'exento', null, null, 7), ('no_gravado', 'No gravado', 'no_gravado', null, null, 8);
alter table public.fe_alicuotas enable row level security;
revoke all on public.fe_alicuotas from public, anon, authenticated, service_role;

alter table public.fe_productos drop constraint fe_productos_iva_check;
alter table public.fe_productos add constraint fe_productos_iva foreign key (iva) references public.fe_alicuotas (codigo);
alter table public.fe_config drop constraint fe_config_iva_defecto_check;
alter table public.fe_config add constraint fe_config_iva_defecto foreign key (iva_defecto) references public.fe_alicuotas (codigo);
alter table public.fe_config add column internos_modo text check (internos_modo in ('informar', 'no_gravado', 'tributo'));

-- Las que se pueden elegir
create or replace function public.fe_iva_valido(p text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.fe_alicuotas where codigo = p and ofrecer);
$$;

alter table public.fe_comprobantes drop constraint fe_comprobantes_tipo_check;
alter table public.fe_comprobantes add constraint fe_comprobantes_tipo_check check (tipo in (1, 6, 11, 13));   -- 1 = Factura A, 6 = Factura B
drop index public.fe_comprobantes_venta;
create unique index fe_comprobantes_venta on public.fe_comprobantes (venta_id) where tipo in (1, 6, 11) and estado <> 'cancelado';   -- una factura por venta

create or replace function public.fe_letra(p_tipo integer)
returns text language sql immutable set search_path = '' as $$
  select case when p_tipo in (1, 3) then 'A' when p_tipo in (6, 8) then 'B' else 'C' end;
$$;

-- Del detalle de la venta (precios finales) saca los importes de la factura. p_previo: el detalle de cuando se pidió (o null); sus
-- renglones conservan el IVA y los internos que tenían, y la forma de facturar los internos.
create or replace function public.fe_calcular(p_neg uuid, d jsonb, p_previo jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  f public.fe_config; a public.fe_alicuotas; x public.fe_productos; i jsonb; v_prev jsonb; v_items jsonb[]; v_f numeric[]; v_n integer; v_mayor integer := 1;
  v_total numeric := (d ->> 'importe')::numeric; v_suma numeric; v_acum numeric := 0; v_modo text; v_int numeric; v_base numeric; v_sal jsonb := '[]'; v_iva jsonb := '[]';
  v_bruto jsonb := '{}'; v_k text; v_neto numeric := 0; v_ivat numeric := 0; v_exento numeric := 0; v_nogr numeric := 0; v_trib numeric := 0; v_internos numeric := 0; v_g numeric; v_na numeric;
  v_cod text; v_tipo text; v_pct numeric; v_arca integer; v_itipo text; v_ival numeric;
begin
  select * into f from public.fe_config where negocio_id = p_neg;
  v_modo := coalesce(p_previo ->> 'internos_modo', f.internos_modo, 'informar');
  v_items := array(select e from jsonb_array_elements(d -> 'items') with ordinality t(e, o) order by o);
  v_suma := (select sum((e ->> 'importe')::numeric) from unnest(v_items) e);
  if coalesce(v_suma, 0) <= 0 then
    v_items := array[jsonb_build_object('nombre', 'Venta', 'cantidad', 1, 'por_peso', false, 'importe', v_total)]; v_suma := v_total;
  end if;
  v_n := cardinality(v_items);
  -- lo que se cobró de verdad por cada renglón; los centavos que sobran van al más grande
  for k in 1..v_n loop
    v_f[k] := round((v_items[k] ->> 'importe')::numeric * v_total / v_suma, 2);
    v_acum := v_acum + v_f[k];
    if v_f[k] > v_f[v_mayor] then v_mayor := k; end if;
  end loop;
  v_f[v_mayor] := v_f[v_mayor] + v_total - v_acum;

  for k in 1..v_n loop
    i := v_items[k];
    v_prev := (select e from jsonb_array_elements(coalesce(p_previo -> 'items', '[]'::jsonb)) e where e ->> 'id' = i ->> 'id' and e ? 'iva' limit 1);
    if v_prev is not null then
      v_cod := v_prev ->> 'iva'; v_tipo := v_prev ->> 'iva_tipo'; v_pct := (v_prev ->> 'pct')::numeric; v_arca := (v_prev ->> 'arca_id')::integer;
      v_itipo := v_prev ->> 'internos_tipo'; v_ival := (v_prev ->> 'internos_valor')::numeric;
    else
      select * into x from public.fe_productos where producto_id = (i ->> 'producto_id')::bigint and negocio_id = p_neg;
      select * into a from public.fe_alicuotas where codigo = coalesce(x.iva, f.iva_defecto);
      v_cod := a.codigo; v_tipo := a.tipo; v_pct := a.pct; v_arca := a.arca_id; v_itipo := x.internos_tipo; v_ival := x.internos;
    end if;
    v_int := least(greatest(round(case v_itipo when 'pct' then v_f[k] * v_ival / 100 when 'monto' then (i ->> 'cantidad')::numeric * v_ival else 0 end, 2), 0), greatest(v_f[k], 0));
    v_internos := v_internos + v_int;
    v_base := v_f[k] - case when v_modo = 'informar' then 0 else v_int end;
    if v_modo = 'no_gravado' then v_nogr := v_nogr + v_int; elsif v_modo = 'tributo' then v_trib := v_trib + v_int; end if;
    if v_tipo = 'exento' then v_exento := v_exento + v_base;
    elsif v_tipo = 'no_gravado' then v_nogr := v_nogr + v_base;
    else
      v_bruto := jsonb_set(v_bruto, array[v_cod], jsonb_build_object('pct', v_pct, 'arca_id', v_arca, 'bruto', coalesce((v_bruto -> v_cod ->> 'bruto')::numeric, 0) + v_base));
    end if;
    v_sal := v_sal || jsonb_build_array(i || jsonb_build_object('final', v_f[k], 'iva', v_cod, 'iva_tipo', v_tipo, 'pct', v_pct, 'arca_id', v_arca, 'internos_tipo', v_itipo,
      'internos_valor', v_ival, 'internos', v_int, 'neto', round(v_base / (1 + coalesce(v_pct, 0) / 100), 2)));
  end loop;

  for v_k in select key from jsonb_each(v_bruto) order by (value ->> 'arca_id')::integer loop
    v_g := (v_bruto -> v_k ->> 'bruto')::numeric;
    if v_g <= 0 then continue; end if;
    v_na := round(v_g / (1 + (v_bruto -> v_k ->> 'pct')::numeric / 100), 2);
    v_iva := v_iva || jsonb_build_array(jsonb_build_object('codigo', v_k, 'arca_id', (v_bruto -> v_k ->> 'arca_id')::integer, 'pct', (v_bruto -> v_k ->> 'pct')::numeric, 'base', v_na, 'importe', v_g - v_na));
    v_neto := v_neto + v_na; v_ivat := v_ivat + v_g - v_na;
  end loop;
  if v_neto + v_ivat + v_exento + v_nogr + v_trib <> v_total then raise exception 'Los impuestos de la venta no cierran con el total' using errcode = 'P0001'; end if;
  return d || jsonb_build_object('items', v_sal, 'iva', v_iva, 'neto', v_neto, 'iva_total', v_ivat, 'exento', v_exento, 'no_gravado', v_nogr, 'tributos', v_trib,
    'internos', v_internos, 'internos_modo', v_modo);
end;
$$;

-- Lo que la función arca le manda a ARCA (null en la clase C: el neto es el total)
create or replace function public.fe_importes(d jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select case when d ? 'neto' then jsonb_build_object('neto', d -> 'neto', 'iva_total', d -> 'iva_total', 'exento', d -> 'exento', 'no_gravado', d -> 'no_gravado', 'tributos', d -> 'tributos', 'iva', d -> 'iva') end;
$$;

create or replace function public.fe_emite(p_neg uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.fe_config c join public.negocios n on n.id = c.negocio_id
    where c.negocio_id = p_neg and c.activa and 'factura_electronica' = any (n.modulos)
      and (c.condicion_iva in ('monotributo', 'exento') or (c.condicion_iva = 'responsable_inscripto' and c.internos_modo is not null))
      and exists (select 1 from public.fe_certificados x where x.negocio_id = p_neg and x.estado = 'activo' and x.vence > now()));
$$;

create or replace function public.fe_estado()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); c public.fe_config;
begin
  perform public.requiere_usuario();
  if not public.fe_emite(v_neg) then return jsonb_build_object('activa', false); end if;
  select * into c from public.fe_config where negocio_id = v_neg;
  return jsonb_build_object('activa', true, 'ri', c.condicion_iva = 'responsable_inscripto', 'letra', case when c.condicion_iva = 'responsable_inscripto' then 'B' else 'C' end,
    'modo', c.modo, 'formas_factura', to_jsonb(c.formas_factura), 'tope', (select tope_sin_identificar from public.fe_parametros));
end;
$$;

-- Para "Probar la conexión": comparar con las de ARCA
create or replace function public.fe_srv_alicuotas()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_agg(jsonb_build_object('arca_id', arca_id, 'nombre', nombre, 'ofrecer', ofrecer) order by orden) from public.fe_alicuotas where tipo = 'gravado';
$$;

-- ---------- Igual que antes, con lo nuevo ----------
create or replace function public.fe_configuracion()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); c public.fe_config;
begin
  select * into c from public.fe_config where negocio_id = v_neg;
  return jsonb_build_object(
    'activa', coalesce(c.activa, false), 'entorno', coalesce(c.entorno, 'homologacion'), 'cuit', c.cuit, 'razon_social', coalesce(c.razon_social, ''),
    'condicion_iva', c.condicion_iva, 'punto_venta', c.punto_venta, 'iibb', coalesce(c.iibb, ''), 'inicio_actividades', c.inicio_actividades,
    'domicilio', coalesce(c.domicilio, ''), 'modo', coalesce(c.modo, 'ticket'), 'formas_factura', to_jsonb(coalesce(c.formas_factura, '{}')), 'internos_modo', c.internos_modo,
    'certificado', (select jsonb_build_object('alias', x.alias, 'cuit', x.cuit, 'desde', x.desde, 'vence', x.vence)
                    from public.fe_certificados x where x.negocio_id = v_neg and x.estado = 'activo'),
    'pedido', (select jsonb_build_object('alias', x.alias, 'cuit', x.cuit, 'csr', x.csr, 'creado', x.creado)
               from public.fe_certificados x where x.negocio_id = v_neg and x.estado = 'pendiente'));
end;
$$;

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
  return public.fe_configuracion();
end;
$$;

create or replace function public.fe_comprobante_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', c.id, 'venta_id', c.venta_id, 'venta_numero', v.numero, 'clave', v.clave, 'tipo', c.tipo, 'letra', public.fe_letra(c.tipo), 'estado', c.estado,
      'importe', c.importe, 'detalle', c.detalle, 'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'receptor', c.receptor,
      'domicilio', c.domicilio, 'emisor', c.emisor, 'punto_venta', c.punto_venta, 'numero', c.numero, 'fecha', c.fecha, 'cae', c.cae, 'cae_vence', c.cae_vence,
      'observaciones', c.observaciones, 'error', c.error, 'entorno', c.entorno,
      'asociado', (select jsonb_build_object('tipo', a.tipo, 'punto_venta', a.punto_venta, 'numero', a.numero, 'fecha', a.fecha, 'cuit', a.emisor ->> 'cuit')
                     from public.fe_comprobantes a where a.id = c.asociado_id))
    from public.fe_comprobantes c join public.ventas v on v.id = c.venta_id where c.id = p_id;
$$;

create or replace function public.fe_detalle(p_venta bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  with r as (
    select i.id, i.producto_id, i.nombre, i.por_peso, i.cantidad - public.devuelto_item(i.id) as queda, i.cantidad, i.importe
      from public.venta_items i where i.venta_id = p_venta
  ), q as (
    select id, producto_id, nombre, por_peso, queda, round(importe * queda / cantidad, 2) as importe from r where queda > 0.0005 and cantidad > 0
  ), t as (
    select v.total - public.devuelto_venta(v.id) as importe from public.ventas v where v.id = p_venta
  )
  select jsonb_build_object('importe', t.importe, 'ajuste', t.importe - coalesce((select sum(importe) from q), 0),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'producto_id', producto_id, 'nombre', nombre, 'cantidad', queda, 'por_peso', por_peso, 'importe', importe) order by id) from q), '[]'::jsonb))
  from t;
$$;

create or replace function public.fe_pedir(p_clave uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_neg uuid := public.fe_requiere_emitir(); v_u bigint := public.usuario_actual_id(); v public.ventas; c public.fe_comprobantes; d jsonb; v_ri boolean; v_cbte integer;
  v_tipo integer; v_nro text; v_cond integer; v_nombre text; v_dom text;
begin
  perform 1 from public.negocios where id = v_neg for update;
  select * into v from public.ventas where negocio_id = v_neg and clave = p_clave;
  if not found then return jsonb_build_object('estado', 'sin_venta'); end if;
  select * into c from public.fe_comprobantes where venta_id = v.id and tipo in (1, 6, 11) and estado <> 'cancelado';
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

  -- la letra: un responsable inscripto emite A a otro responsable inscripto o a un monotributista (con CUIT) y B a los demás; el resto, C
  v_ri := (select condicion_iva = 'responsable_inscripto' from public.fe_config where negocio_id = v_neg);
  v_cbte := case when not v_ri then 11 when v_tipo = 80 and v_cond in (1, 6, 13, 16) then 1 else 6 end;
  if v_cbte = 1 and (v_nombre = '' or v_dom = '') then
    raise exception 'Para la Factura A hacen falta la razón social y el domicilio del cliente' using errcode = '22023';
  end if;

  d := public.fe_detalle(v.id);
  if v_ri and (d ->> 'importe')::numeric > 0 then d := public.fe_calcular(v_neg, d, null); end if;   -- el IVA queda como es ahora
  if (d ->> 'importe')::numeric <= 0 then raise exception 'No queda nada de esta venta para facturar' using errcode = 'P0001'; end if;
  if v_tipo = 99 and (d ->> 'importe')::numeric >= (select tope_sin_identificar from public.fe_parametros) then
    raise exception 'Por el importe hay que identificar al cliente: cargá su DNI o CUIT' using errcode = 'P0001', hint = 'documento';
  end if;

  if c.id is not null then
    update public.fe_comprobantes set estado = 'pendiente', tipo = v_cbte, importe = (d ->> 'importe')::numeric, detalle = d, doc_tipo = v_tipo, doc_nro = v_nro,
      condicion_iva = v_cond, receptor = v_nombre, domicilio = v_dom, error = null, numero = null, fecha = null, usuario_id = v_u where id = c.id;
  else
    insert into public.fe_comprobantes (negocio_id, venta_id, usuario_id, tipo, importe, detalle, doc_tipo, doc_nro, condicion_iva, receptor, domicilio)
      values (v_neg, v.id, v_u, v_cbte, (d ->> 'importe')::numeric, d, v_tipo, v_nro, v_cond, v_nombre, v_dom) returning * into c;
  end if;
  return public.fe_comprobante_json(c.id);
end;
$$;

create or replace function public.fe_de_venta(p_venta_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_usuario();
  return (select public.fe_comprobante_json(c.id) || jsonb_build_object('notas',
      coalesce((select jsonb_agg(public.fe_comprobante_json(n.id) order by n.id) from public.fe_comprobantes n where n.asociado_id = c.id and n.estado <> 'cancelado'), '[]'::jsonb))
    from public.fe_comprobantes c where c.negocio_id = v_neg and c.venta_id = p_venta_id and c.tipo in (1, 6, 11) and c.estado <> 'cancelado');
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
  if c.tipo = 13 then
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

  if c.tipo = 13 then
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
      importe = case when c.tipo = 13 then c.importe else (d ->> 'importe')::numeric end, detalle = d, punto_venta = f.punto_venta, numero = null, fecha = null, error = null,
      devoluciones = case when c.tipo = 13 then c.devoluciones else coalesce((select array_agg(x.id) from public.devoluciones x where x.venta_id = c.venta_id), '{}') end,
      emisor = jsonb_build_object('cuit', f.cuit, 'razon_social', f.razon_social, 'condicion_iva', f.condicion_iva, 'iibb', f.iibb,
        'inicio_actividades', f.inicio_actividades, 'domicilio', f.domicilio)
    where id = c.id returning * into c;
  return jsonb_build_object('accion', 'enviar', 'toma', v_toma, 'hoy', public.hoy_negocio(p_neg), 'cuit', f.cuit, 'punto_venta', c.punto_venta, 'tipo', c.tipo,
    'importe', c.importe, 'doc_tipo', c.doc_tipo, 'doc_nro', c.doc_nro, 'condicion_iva', c.condicion_iva, 'asociado', v_asoc, 'importes', public.fe_importes(c.detalle));
end;
$$;

create or replace function public.fe_impuestos()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno();
begin
  return jsonb_build_object(
    'condicion_iva', (select c.condicion_iva from public.fe_config c where c.negocio_id = v_neg),
    'iva_defecto', coalesce((select c.iva_defecto from public.fe_config c where c.negocio_id = v_neg), '21'),
    'alicuotas', (select jsonb_agg(jsonb_build_object('codigo', a.codigo, 'nombre', a.nombre, 'ofrecer', a.ofrecer) order by a.orden) from public.fe_alicuotas a),
    'productos', coalesce((select jsonb_object_agg(p.producto_id, jsonb_build_object('iva', p.iva, 'internos_tipo', p.internos_tipo, 'internos', p.internos))
                             from public.fe_productos p where p.negocio_id = v_neg), '{}'::jsonb));
end;
$$;

revoke all on function public.fe_iva_valido(text), public.fe_letra(integer), public.fe_calcular(uuid, jsonb, jsonb), public.fe_importes(jsonb), public.fe_srv_alicuotas()
  from public, anon, authenticated, service_role;
grant execute on function public.fe_srv_alicuotas() to service_role;
