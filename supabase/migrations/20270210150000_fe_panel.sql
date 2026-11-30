-- =====================================================================
-- Factura electrónica: las alícuotas de IVA y el tope para no identificar al consumidor final, desde el panel de CarMa-Soft. Son los mismos
-- para todos los negocios.
--   - Reemplazo con fecha (fe_alicuotas_cambios): "la 21 pasa a ser la 20 desde el 1/1". Desde ese día las facturas A y B de las ventas nuevas usan
--     la que la reemplaza, sin tocar los productos. Vale el día de la venta. Las facturas de antes no cambian y sus notas llevan la de la factura.
--   - Los reemplazos se aplican en orden de fecha: si la 21 pasa a 20 y después la 20 vuelve a 21, queda en 21.
-- =====================================================================
create table public.fe_alicuotas_cambios (
  id bigint generated always as identity primary key,
  de text not null references public.fe_alicuotas (codigo),
  a text not null references public.fe_alicuotas (codigo),
  desde date not null,
  cuenta uuid,
  creado timestamptz not null default now(),
  unique (de, desde),
  check (de <> a)
);
alter table public.fe_alicuotas_cambios enable row level security;
revoke all on public.fe_alicuotas_cambios from public, anon, authenticated, service_role;

create or replace function public.fe_hoy()
returns date language sql stable set search_path = '' as $$
  select (now() at time zone 'America/Argentina/Buenos_Aires')::date;
$$;

-- Cuál se usa, un día, en lugar de esta
create or replace function public.fe_alicuota_vigente(p_codigo text, p_dia date)
returns text language plpgsql stable security definer set search_path = '' as $$
declare v text := p_codigo; x record;
begin
  for x in select de, a from public.fe_alicuotas_cambios where desde <= p_dia order by desde, id loop
    if x.de = v then v := x.a; end if;
  end loop;
  return v;
end;
$$;

-- Las que se pueden elegir: las que se ofrecen y hoy no están reemplazadas
create or replace function public.fe_iva_valido(p text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.fe_alicuotas where codigo = p and ofrecer and public.fe_alicuota_vigente(codigo, public.fe_hoy()) = codigo);
$$;

-- Igual que antes, con la alícuota vigente el día de la venta
create or replace function public.fe_calcular(p_neg uuid, d jsonb, p_previo jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  f public.fe_config; a public.fe_alicuotas; x public.fe_productos; i jsonb; v_prev jsonb; v_items jsonb[]; v_f numeric[]; v_n integer; v_mayor integer := 1;
  v_total numeric := (d ->> 'importe')::numeric; v_suma numeric; v_acum numeric := 0; v_modo text; v_int numeric; v_base numeric; v_sal jsonb := '[]'; v_iva jsonb := '[]';
  v_bruto jsonb := '{}'; v_k text; v_neto numeric := 0; v_ivat numeric := 0; v_exento numeric := 0; v_nogr numeric := 0; v_trib numeric := 0; v_internos numeric := 0; v_g numeric; v_na numeric;
  v_cod text; v_tipo text; v_pct numeric; v_arca integer; v_itipo text; v_ival numeric; v_dia date;
begin
  select * into f from public.fe_config where negocio_id = p_neg;
  v_modo := coalesce(p_previo ->> 'internos_modo', f.internos_modo, 'informar');
  v_items := array(select e from jsonb_array_elements(d -> 'items') with ordinality t(e, o) order by o);
  v_suma := (select sum((e ->> 'importe')::numeric) from unnest(v_items) e);
  if coalesce(v_suma, 0) <= 0 then
    v_items := array[jsonb_build_object('nombre', 'Venta', 'cantidad', 1, 'por_peso', false, 'importe', v_total)]; v_suma := v_total;
  end if;
  v_n := cardinality(v_items);
  -- el IVA es el del día de la venta (por si una alícuota se reemplazó después)
  v_dia := coalesce((select (v.fecha at time zone public.zona_horaria(p_neg))::date from public.venta_items t join public.ventas v on v.id = t.venta_id
                       where t.id = (v_items[1] ->> 'id')::bigint and v.negocio_id = p_neg), public.hoy_negocio(p_neg));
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
      select * into a from public.fe_alicuotas where codigo = public.fe_alicuota_vigente(coalesce(x.iva, f.iva_defecto), v_dia);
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

-- Igual que antes, con la alícuota vigente de cada uno y los reemplazos que vienen
create or replace function public.fe_impuestos()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.fe_requiere_dueno(); v_hoy date := public.hoy_negocio(v_neg); v_mapa jsonb;
begin
  select jsonb_object_agg(codigo, public.fe_alicuota_vigente(codigo, v_hoy)) into v_mapa from public.fe_alicuotas;
  return jsonb_build_object(
    'condicion_iva', (select c.condicion_iva from public.fe_config c where c.negocio_id = v_neg),
    'iva_defecto', v_mapa ->> coalesce((select c.iva_defecto from public.fe_config c where c.negocio_id = v_neg), '21'),
    'alicuotas', (select jsonb_agg(jsonb_build_object('codigo', a.codigo, 'nombre', a.nombre, 'ofrecer', public.fe_iva_valido(a.codigo)) order by a.orden) from public.fe_alicuotas a),
    'cambios', coalesce((select jsonb_agg(jsonb_build_object('de', k.de, 'a', k.a, 'desde', k.desde) order by k.desde, k.id) from public.fe_alicuotas_cambios k where k.desde > v_hoy), '[]'::jsonb),
    'productos', coalesce((select jsonb_object_agg(p.producto_id, jsonb_build_object('iva', v_mapa ->> p.iva, 'internos_tipo', p.internos_tipo, 'internos', p.internos))
                             from public.fe_productos p where p.negocio_id = v_neg), '{}'::jsonb));
end;
$$;

-- ---------- El panel de CarMa-Soft ----------
create or replace function public.plataforma_fe()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.requiere_plataforma();
  return jsonb_build_object('hoy', public.fe_hoy(), 'tope', (select tope_sin_identificar from public.fe_parametros),
    'alicuotas', (select jsonb_agg(jsonb_build_object('codigo', a.codigo, 'nombre', a.nombre, 'tipo', a.tipo, 'pct', a.pct, 'arca_id', a.arca_id, 'ofrecer', a.ofrecer,
        'vigente', public.fe_alicuota_vigente(a.codigo, public.fe_hoy()), 'productos', (select count(*) from public.fe_productos p where p.iva = a.codigo)) order by a.orden, a.codigo) from public.fe_alicuotas a),
    'cambios', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'de', k.de, 'a', k.a, 'desde', k.desde) order by k.desde desc, k.id desc) from public.fe_alicuotas_cambios k), '[]'::jsonb));
end;
$$;

-- Agregar una: { pct, arca_id } (el código que le puso ARCA)
create or replace function public.plataforma_fe_alicuota(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_pct numeric; v_arca integer; v_cod text;
begin
  perform public.requiere_plataforma();
  v_pct := public.num(p, 'pct', 'El porcentaje');
  if v_pct is null or v_pct < 0 or v_pct >= 100 or v_pct <> round(v_pct, 2) then raise exception 'El porcentaje tiene que estar entre 0 y 100, con hasta dos decimales' using errcode = '22023'; end if;
  if coalesce(p ->> 'arca_id', '') !~ '^[0-9]{1,4}$' then raise exception 'Poné el código que le dio ARCA' using errcode = '22023'; end if;
  v_arca := (p ->> 'arca_id')::integer;
  if exists (select 1 from public.fe_alicuotas where pct = v_pct) then raise exception 'Esa alícuota ya está en la lista' using errcode = '22023'; end if;
  if exists (select 1 from public.fe_alicuotas where arca_id = v_arca) then raise exception 'Ese código de ARCA ya es de otra alícuota' using errcode = '22023'; end if;
  v_cod := trim_scale(v_pct)::text;
  insert into public.fe_alicuotas (codigo, nombre, tipo, pct, arca_id, orden)
    values (v_cod, replace(v_cod, '.', ',') || '%', 'gravado', v_pct, v_arca, (select max(orden) + 1 from public.fe_alicuotas));
  return public.plataforma_fe();
end;
$$;

-- Dejar de ofrecerla (los productos que la tienen la siguen usando) o volver a ofrecerla
create or replace function public.plataforma_fe_ofrecer(p_codigo text, p_ofrecer boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public.requiere_plataforma();
  if not coalesce(p_ofrecer, false) and not exists (select 1 from public.fe_alicuotas where ofrecer and tipo = 'gravado' and codigo <> p_codigo) then
    raise exception 'Tiene que quedar alguna alícuota' using errcode = '22023';
  end if;
  update public.fe_alicuotas set ofrecer = coalesce(p_ofrecer, false) where codigo = p_codigo;
  if not found then raise exception 'La alícuota no existe' using errcode = 'P0002'; end if;
  return public.plataforma_fe();
end;
$$;

-- Programar un reemplazo, de hoy en adelante
create or replace function public.plataforma_fe_cambio(p_de text, p_a text, p_desde date)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public.requiere_plataforma();
  if not exists (select 1 from public.fe_alicuotas where codigo = p_de) or not exists (select 1 from public.fe_alicuotas where codigo = p_a and ofrecer) then
    raise exception 'La alícuota no existe o ya no se ofrece' using errcode = 'P0002';
  end if;
  if p_de = p_a then raise exception 'Elegí otra alícuota' using errcode = '22023'; end if;
  if p_desde is null or p_desde < public.fe_hoy() then raise exception 'La fecha tiene que ser de hoy en adelante' using errcode = '22023'; end if;
  if exists (select 1 from public.fe_alicuotas_cambios where de = p_de and desde = p_desde) then raise exception 'Esa alícuota ya tiene un reemplazo para ese día' using errcode = '22023'; end if;
  insert into public.fe_alicuotas_cambios (de, a, desde, cuenta) values (p_de, p_a, p_desde, auth.uid());
  return public.plataforma_fe();
end;
$$;

-- Sacar un reemplazo que todavía no empezó. Uno que ya empezó se corrige con otro al revés.
create or replace function public.plataforma_fe_quitar_cambio(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public.requiere_plataforma();
  delete from public.fe_alicuotas_cambios where id = p_id and desde > public.fe_hoy();
  if not found then raise exception 'Ese reemplazo ya empezó: se corrige programando otro al revés' using errcode = '22023'; end if;
  return public.plataforma_fe();
end;
$$;

create or replace function public.plataforma_fe_tope(p_tope numeric)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public.requiere_plataforma();
  if p_tope is null or not (p_tope > 0 and p_tope < 1000000000000) then raise exception 'El tope no es válido' using errcode = '22023'; end if;
  update public.fe_parametros set tope_sin_identificar = round(p_tope, 2) where id;
  return public.plataforma_fe();
end;
$$;

revoke all on function public.fe_hoy(), public.fe_alicuota_vigente(text, date), public.fe_iva_valido(text), public.fe_calcular(uuid, jsonb, jsonb), public.fe_impuestos(),
  public.plataforma_fe(), public.plataforma_fe_alicuota(jsonb), public.plataforma_fe_ofrecer(text, boolean), public.plataforma_fe_cambio(text, text, date),
  public.plataforma_fe_quitar_cambio(bigint), public.plataforma_fe_tope(numeric) from public, anon, authenticated, service_role;
grant execute on function public.fe_impuestos(), public.plataforma_fe(), public.plataforma_fe_alicuota(jsonb), public.plataforma_fe_ofrecer(text, boolean),
  public.plataforma_fe_cambio(text, text, date), public.plataforma_fe_quitar_cambio(bigint), public.plataforma_fe_tope(numeric) to authenticated;
