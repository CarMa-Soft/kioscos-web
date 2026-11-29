-- =====================================================================
-- Módulo "envases": envases retornables (bidones, sifones, garrafas, cajones) para sodería, agua, gas y bebidas.
-- En cada entrega se anota cuántos LLENOS dejó y cuántos VACÍOS retiró, por tipo de envase.
--   - Canje (lo de todos los días): deja 2, retira 2. El saldo del cliente no cambia.
--   - Deja más de los que retira: la diferencia queda en COMODATO (préstamo: los debe), con DEPÓSITO (paga una garantía por
--     envase, que se le devuelve) o se VENDE (pasa a ser suyo). Se propone la forma del cliente, o si no tiene, la del envase.
--   - Retira más de los que deja: el cliente devuelve; baja primero lo que tiene en comodato y después lo que tiene con
--     depósito (y se le devuelve esa plata).
-- La plata (depósito cobrado o devuelto, venta del envase) entra o sale de la caja del turno.
-- Los vacíos que se retiran suman a los vacíos del negocio; con "ajuste" se anotan los que se compran, se mandan a llenar o se rompen.
-- Todo requiere el módulo 'envases' (negocios.modulos, lo activa CarMa-Soft).
-- =====================================================================
create table public.envase_tipos (
  id bigint generated always as identity primary key,
  negocio_id uuid not null references public.negocios (id) on delete cascade,
  nombre text not null check (length(btrim(nombre)) between 1 and 60),
  modo text not null default 'comodato' check (modo in ('comodato', 'deposito', 'venta')),   -- qué se propone si deja de más
  precio_deposito numeric(14, 2) not null default 0 check (precio_deposito >= 0),
  precio_venta numeric(14, 2) not null default 0 check (precio_venta >= 0),
  activo boolean not null default true,
  creado timestamptz not null default now(),
  unique (id, negocio_id)
);
create unique index envase_tipos_nombre_unico on public.envase_tipos (negocio_id, lower(btrim(nombre))) where activo;

-- La forma habitual de un cliente (si no, la del envase)
alter table public.clientes add column modo_envase text check (modo_envase in ('comodato', 'deposito', 'venta'));

create table public.envase_movs (
  id bigint generated always as identity primary key,
  negocio_id uuid not null,
  tipo_id bigint not null,
  cliente_id bigint,                              -- null: movimiento de los vacíos del negocio (ajuste)
  venta_id bigint,
  fecha timestamptz not null default now(),
  usuario_id bigint not null,
  entregados integer not null default 0 check (entregados >= 0),   -- llenos que dejó
  retirados integer not null default 0 check (retirados >= 0),     -- vacíos que trajo
  comodato integer not null default 0,           -- cuánto cambia lo que el cliente tiene prestado
  deposito integer not null default 0,           -- cuánto cambia lo que el cliente tiene con depósito
  vendidos integer not null default 0 check (vendidos >= 0),
  vacios integer not null default 0,             -- cuánto cambian los vacíos del negocio
  importe numeric(14, 2) not null default 0,     -- + cobrado al cliente (depósito o venta), - devuelto
  forma text,
  concepto text,
  caja_id bigint,
  check (cliente_id is null or entregados - retirados = comodato + deposito + vendidos),
  check (cliente_id is not null or (entregados = 0 and retirados = 0 and comodato = 0 and deposito = 0 and vendidos = 0)),
  foreign key (tipo_id, negocio_id) references public.envase_tipos (id, negocio_id),
  foreign key (cliente_id, negocio_id) references public.clientes (id, negocio_id),
  foreign key (venta_id, negocio_id) references public.ventas (id, negocio_id),
  foreign key (usuario_id, negocio_id) references public.usuarios (id, negocio_id)
);
create index envase_movs_cliente on public.envase_movs (cliente_id) where cliente_id is not null;
create index envase_movs_tipo on public.envase_movs (tipo_id);

alter table public.envase_tipos enable row level security;
alter table public.envase_movs enable row level security;
revoke all on public.envase_tipos, public.envase_movs from anon, authenticated;

-- Los tipos de envase con sus totales: en comodato, con depósito (y la plata), vendidos y vacíos en el negocio
create or replace function public.envases()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_modulo('envases');
  return jsonb_build_object(
    'tipos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'nombre', t.nombre, 'modo', t.modo,
        'precio_deposito', t.precio_deposito, 'precio_venta', t.precio_venta,
        'comodato', coalesce(s.comodato, 0), 'deposito', coalesce(s.deposito, 0), 'plata_deposito', coalesce(s.plata, 0),
        'vacios', coalesce(s.vacios, 0), 'clientes', coalesce(s.clientes, 0)) order by lower(t.nombre))
      from public.envase_tipos t
      left join lateral (select sum(m.comodato) comodato, sum(m.deposito) deposito, sum(m.vacios) vacios,
          sum(case when m.deposito <> 0 then m.importe else 0 end) plata,
          count(distinct m.cliente_id) filter (where m.cliente_id is not null) clientes
        from public.envase_movs m where m.tipo_id = t.id) s on true
      where t.negocio_id = v_neg and t.activo), '[]'::jsonb),
    -- quién tiene envases (comodato o depósito), por cliente y tipo
    'clientes', coalesce((select jsonb_agg(x order by x ->> 'cliente', x ->> 'tipo') from (
        select jsonb_build_object('cliente_id', c.id, 'cliente', c.nombre, 'tipo_id', t.id, 'tipo', t.nombre,
          'comodato', sum(m.comodato), 'deposito', sum(m.deposito)) x
        from public.envase_movs m join public.clientes c on c.id = m.cliente_id join public.envase_tipos t on t.id = m.tipo_id
        where m.negocio_id = v_neg
        group by c.id, c.nombre, t.id, t.nombre
        having sum(m.comodato) <> 0 or sum(m.deposito) <> 0) q), '[]'::jsonb));
end;
$$;

-- Alta o cambio de un tipo de envase (solo dueño). p: { id?, nombre, modo, precio_deposito, precio_venta, activo? }
create or replace function public.guardar_envase_tipo(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_id bigint := nullif(p ->> 'id', '')::bigint; t public.envase_tipos;
  v_nombre text := btrim(coalesce(p ->> 'nombre', '')); v_modo text := coalesce(nullif(p ->> 'modo', ''), 'comodato');
  v_dep numeric := coalesce(round(public.num(p, 'precio_deposito', 'Precio del depósito'), 2), 0);
  v_ven numeric := coalesce(round(public.num(p, 'precio_venta', 'Precio de venta'), 2), 0);
begin
  perform public.requiere_modulo('envases');
  perform public.requiere_admin();
  if v_nombre = '' then raise exception 'Escribí el nombre del envase' using errcode = '22023'; end if;
  if v_modo not in ('comodato', 'deposito', 'venta') then raise exception 'Forma inválida' using errcode = '22023'; end if;
  if v_dep < 0 or v_ven < 0 then raise exception 'Los precios no pueden ser negativos' using errcode = '22023'; end if;
  if v_modo = 'deposito' and v_dep = 0 then raise exception 'Poné el precio del depósito' using errcode = '22023'; end if;
  if v_modo = 'venta' and v_ven = 0 then raise exception 'Poné el precio de venta del envase' using errcode = '22023'; end if;
  begin
    if v_id is null then
      insert into public.envase_tipos (negocio_id, nombre, modo, precio_deposito, precio_venta)
        values (v_neg, left(v_nombre, 60), v_modo, v_dep, v_ven) returning * into t;
    else
      update public.envase_tipos set nombre = left(v_nombre, 60), modo = v_modo, precio_deposito = v_dep, precio_venta = v_ven,
          activo = coalesce((p ->> 'activo')::boolean, activo)
        where id = v_id and negocio_id = v_neg returning * into t;
      if not found then raise exception 'Envase no encontrado' using errcode = 'P0002'; end if;
    end if;
  exception when unique_violation then
    raise exception 'Ya hay un envase con ese nombre' using errcode = '23505';
  end;
  return to_jsonb(t);
end;
$$;

-- Saldo de envases de un cliente (por tipo) y sus últimos movimientos
create or replace function public.envases_cliente(p_cliente_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); c public.clientes;
begin
  perform public.requiere_modulo('envases');
  select * into c from public.clientes where id = p_cliente_id and negocio_id = v_neg;
  if not found then raise exception 'Cliente no encontrado' using errcode = 'P0002'; end if;
  return jsonb_build_object('cliente_id', c.id, 'modo_envase', c.modo_envase,
    'saldos', coalesce((select jsonb_agg(jsonb_build_object('tipo_id', t.id, 'tipo', t.nombre, 'modo', coalesce(c.modo_envase, t.modo),
        'precio_deposito', t.precio_deposito, 'precio_venta', t.precio_venta,
        'comodato', coalesce(s.comodato, 0), 'deposito', coalesce(s.deposito, 0), 'plata_deposito', coalesce(s.plata, 0),
        'vendidos', coalesce(s.vendidos, 0)) order by lower(t.nombre))
      from public.envase_tipos t
      left join lateral (select sum(m.comodato) comodato, sum(m.deposito) deposito, sum(m.vendidos) vendidos,
          sum(case when m.deposito <> 0 then m.importe else 0 end) plata
        from public.envase_movs m where m.tipo_id = t.id and m.cliente_id = c.id) s on true
      where t.negocio_id = v_neg and (t.activo or s.comodato <> 0 or s.deposito <> 0)), '[]'::jsonb),
    'movimientos', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'fecha', m.fecha, 'tipo', t.nombre,
        'entregados', m.entregados, 'retirados', m.retirados, 'comodato', m.comodato, 'deposito', m.deposito,
        'vendidos', m.vendidos, 'importe', m.importe, 'forma', m.forma, 'venta_id', m.venta_id,
        'usuario', public.nombre_usuario(m.usuario_id)) order by m.fecha desc, m.id desc)
      from (select * from public.envase_movs where cliente_id = c.id order by fecha desc, id desc limit 50) m
      join public.envase_tipos t on t.id = m.tipo_id), '[]'::jsonb));
end;
$$;

-- Entrega y/o retiro de envases de un cliente.
-- p: { cliente_id, tipo_id, entregados, retirados, modo? (si deja de más; si no, el del cliente o el del envase), forma?, venta_id? }
-- Si hay plata (depósito o venta del envase, o devolución del depósito), va a la caja del turno con esa forma de pago.
create or replace function public.mover_envases(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_usuario();
  c public.clientes; t public.envase_tipos; tu public.turnos;
  v_ent integer := coalesce(public.num(p, 'entregados', 'Entregados'), 0)::integer;
  v_ret integer := coalesce(public.num(p, 'retirados', 'Retirados'), 0)::integer;
  v_modo text; v_forma text := coalesce(nullif(p ->> 'forma', ''), 'Efectivo');
  v_dif integer; v_com integer := 0; v_dep integer := 0; v_vend integer := 0; v_imp numeric := 0;
  v_tiene_com integer; v_tiene_dep integer; v_plata_dep numeric; v_baja integer; v_caja bigint; v_id bigint; v_concepto text;
begin
  perform public.requiere_modulo('envases');
  perform 1 from public.negocios where id = v_neg for update;   -- de a uno por negocio (saldos y caja)
  select * into c from public.clientes where id = nullif(p ->> 'cliente_id', '')::bigint and negocio_id = v_neg;
  if not found then raise exception 'Cliente no encontrado' using errcode = 'P0002'; end if;
  select * into t from public.envase_tipos where id = nullif(p ->> 'tipo_id', '')::bigint and negocio_id = v_neg;
  if not found then raise exception 'Envase no encontrado' using errcode = 'P0002'; end if;
  if v_ent < 0 or v_ret < 0 or v_ent > 999 or v_ret > 999 then raise exception 'Cantidad de envases inválida' using errcode = '22023'; end if;
  if v_ent = 0 and v_ret = 0 then raise exception 'Poné cuántos envases dejó o retiró' using errcode = '22023'; end if;
  if v_ent > 0 and not t.activo then raise exception 'El envase "%" está dado de baja', t.nombre using errcode = '22023'; end if;
  v_modo := coalesce(nullif(p ->> 'modo', ''), c.modo_envase, t.modo);
  if v_modo not in ('comodato', 'deposito', 'venta') then raise exception 'Forma inválida' using errcode = '22023'; end if;

  select coalesce(sum(comodato), 0), coalesce(sum(deposito), 0), coalesce(sum(case when deposito <> 0 then importe else 0 end), 0)
    into v_tiene_com, v_tiene_dep, v_plata_dep
    from public.envase_movs where cliente_id = c.id and tipo_id = t.id;

  v_dif := v_ent - v_ret;
  if v_dif > 0 then
    if v_modo = 'comodato' then v_com := v_dif;
    elsif v_modo = 'deposito' then
      if t.precio_deposito <= 0 then raise exception 'El envase "%" no tiene precio de depósito', t.nombre using errcode = '22023'; end if;
      v_dep := v_dif; v_imp := round(v_dif * t.precio_deposito, 2);
    else
      if t.precio_venta <= 0 then raise exception 'El envase "%" no tiene precio de venta', t.nombre using errcode = '22023'; end if;
      v_vend := v_dif; v_imp := round(v_dif * t.precio_venta, 2);
    end if;
  elsif v_dif < 0 then
    -- devuelve: primero lo prestado, después lo que tiene con depósito (y se le devuelve lo que pagó por esos)
    if -v_dif > v_tiene_com + v_tiene_dep then
      raise exception 'El cliente tiene % envase(s) "%" y devuelve %', v_tiene_com + v_tiene_dep, t.nombre, -v_dif using errcode = '22023';
    end if;
    v_baja := least(-v_dif, v_tiene_com); v_com := -v_baja;
    v_baja := -v_dif - v_baja;
    if v_baja > 0 then
      v_dep := -v_baja;
      v_imp := -round(v_plata_dep * v_baja / v_tiene_dep, 2);   -- lo que pagó por cada uno (promedio)
    end if;
  end if;

  if v_imp <> 0 then
    tu := public.requiere_turno();
    if not (v_forma = any (public.formas_pago(v_neg))) then raise exception 'Forma de pago inválida' using errcode = '22023'; end if;
    v_concepto := left(case when v_vend > 0 then 'Venta de envases' when v_imp > 0 then 'Depósito de envases' else 'Devolución de depósito de envases' end
      || ' · ' || abs(coalesce(nullif(v_vend, 0), v_dep)) || ' ' || t.nombre || ' · ' || c.nombre, 120);
    insert into public.caja (negocio_id, turno_id, usuario_id, tipo, concepto, monto, forma, venta_id)
      values (v_neg, tu.id, v_u, case when v_imp > 0 then 'ingreso' else 'egreso' end, v_concepto, abs(v_imp), v_forma,
              nullif(p ->> 'venta_id', '')::bigint)
      returning id into v_caja;
  end if;

  insert into public.envase_movs (negocio_id, tipo_id, cliente_id, venta_id, usuario_id, entregados, retirados,
      comodato, deposito, vendidos, vacios, importe, forma, caja_id)
    values (v_neg, t.id, c.id, nullif(p ->> 'venta_id', '')::bigint, v_u, v_ent, v_ret,
      v_com, v_dep, v_vend, v_ret, v_imp, case when v_imp <> 0 then v_forma end, v_caja)
    returning id into v_id;
  return jsonb_build_object('id', v_id, 'comodato', v_com, 'deposito', v_dep, 'vendidos', v_vend, 'importe', v_imp,
    'saldo', public.envases_cliente(c.id));
end;
$$;

-- Vacíos del negocio (solo dueño): compra de envases (+), se mandan a llenar o se rompen (-), diferencia de conteo (±)
create or replace function public.ajuste_envases(p_tipo_id bigint, p_cantidad integer, p_concepto text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio(); v_u bigint := public.requiere_admin();
begin
  perform public.requiere_modulo('envases');
  if not exists (select 1 from public.envase_tipos where id = p_tipo_id and negocio_id = v_neg) then
    raise exception 'Envase no encontrado' using errcode = 'P0002';
  end if;
  if coalesce(p_cantidad, 0) = 0 or abs(p_cantidad) > 99999 then raise exception 'Cantidad inválida' using errcode = '22023'; end if;
  if coalesce(btrim(p_concepto), '') = '' then raise exception 'Escribí el motivo' using errcode = '22023'; end if;
  insert into public.envase_movs (negocio_id, tipo_id, usuario_id, vacios, concepto)
    values (v_neg, p_tipo_id, v_u, p_cantidad, left(btrim(p_concepto), 120));
  return public.envases();
end;
$$;

-- La forma habitual de envases de un cliente (null: la de cada envase)
create or replace function public.modo_envase_cliente(p_cliente_id bigint, p_modo text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_neg uuid := public.requiere_negocio();
begin
  perform public.requiere_modulo('envases');
  perform public.requiere_usuario();
  if p_modo is not null and p_modo not in ('comodato', 'deposito', 'venta') then raise exception 'Forma inválida' using errcode = '22023'; end if;
  update public.clientes set modo_envase = p_modo where id = p_cliente_id and negocio_id = v_neg;
  if not found then raise exception 'Cliente no encontrado' using errcode = 'P0002'; end if;
  return public.envases_cliente(p_cliente_id);
end;
$$;

revoke all on function public.envases(), public.guardar_envase_tipo(jsonb), public.envases_cliente(bigint), public.mover_envases(jsonb),
  public.ajuste_envases(bigint, integer, text), public.modo_envase_cliente(bigint, text) from public, anon;
grant execute on function public.envases(), public.guardar_envase_tipo(jsonb), public.envases_cliente(bigint), public.mover_envases(jsonb),
  public.ajuste_envases(bigint, integer, text), public.modo_envase_cliente(bigint, text) to authenticated;

create or replace function public.estado_app()
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('app', 'Comercia', 'base', 48, 'hora', now());
$$;
