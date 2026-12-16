-- Entradas de protocolo: tipos que no se venden al público (solo se cargan desde el panel).
-- Se aplica encima de entradas.sql + entradas_grupal.sql + entradas_qr_inmediato.sql.

alter table ent_tipos add column publico boolean not null default true;
insert into ent_tipos (nombre, detalle, precio, publico, sort)
  values ('Protocolo', 'Invitación del club', 0, false, 9);
update ent_tipos set detalle = '' where nombre = 'Infantiles' and detalle = 'Sin costo';

-- La página pública solo ve los tipos que se venden.
create or replace function ent_info() returns json
language sql stable security definer set search_path = public as $$
  with s as (select * from ent_settings where id = 1), v as (select _ent_vendidas() j)
  select json_build_object(
    'club', s.club, 'titulo', s.titulo, 'bajada', s.bajada, 'fecha', s.fecha, 'hora', s.hora,
    'lugar', s.lugar, 'vestimenta', s.vestimenta, 'alias', s.alias, 'cbu', s.cbu, 'titular', s.titular,
    'whatsapp', s.whatsapp, 'ventas_abiertas', s.ventas_abiertas,
    'quedan', case when s.cupo is not null then greatest(s.cupo - (v.j ->> 'total')::int, 0) end,
    'tipos', (select coalesce(json_agg(json_build_object('id', t.id, 'nombre', t.nombre, 'detalle', t.detalle, 'precio', t.precio,
                'quedan', case when t.cupo is not null then greatest(t.cupo - coalesce((v.j -> 'tipos' ->> t.id::text)::int, 0), 0) end)
              order by t.sort, t.created_at), '[]') from ent_tipos t where t.activo and t.publico))
  from s, v
$$;

-- La compra web no acepta tipos de protocolo (aunque alguien mande el id a mano).
create or replace function ent_comprar(p jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare r json;
begin
  if coalesce(p ->> 'hp', '') <> '' then
    return json_build_object('num', 0, 'codigo', '', 'total', 0, 'estado', 'pendiente', 'token', '');
  end if;
  if coalesce(p ->> 'email', '') !~ '^\S+@\S+\.\S+$' then
    raise exception 'Poné un mail válido: ahí te mandamos la entrada.';
  end if;
  if exists (select 1 from jsonb_array_elements(coalesce(p -> 'entradas', '[]')) it
             join ent_tipos t on t.id::text = it ->> 'tipo_id' where not t.publico) then
    raise exception 'Ese tipo de entrada ya no está disponible. Recargá la página.';
  end if;
  r := _ent_crear_pedido(p, false);
  return json_build_object('num', r ->> 'num', 'codigo', r ->> 'codigo', 'total', (r ->> 'total')::int,
    'estado', r ->> 'estado', 'token', (select token from ent_pedidos where id = (r ->> 'id')::uuid));
end $$;

-- El panel ve todos los tipos, con su marca "publico", y la carga manual devuelve el token.
create or replace function ent_admin_datos(p_pin text) returns json
language plpgsql security definer set search_path = public as $$
begin
  perform _ent_auth(p_pin, array['admin']);
  return json_build_object(
    'settings', (select row_to_json(x) from (select pin_admin, pin_puerta, club, titulo, bajada, fecha, hora, lugar, vestimenta,
                   prefijo, cupo, alias, cbu, titular, whatsapp, ventas_abiertas from ent_settings where id = 1) x),
    'tipos', (select coalesce(json_agg(json_build_object('id', t.id, 'nombre', t.nombre, 'detalle', t.detalle, 'precio', t.precio,
                'cupo', t.cupo, 'activo', t.activo, 'publico', t.publico) order by t.sort, t.created_at), '[]') from ent_tipos t where t.activo),
    'pedidos', (select coalesce(json_agg(json_build_object(
                  'id', p.id, 'num', p.num, 'codigo', _ent_codigo(p.num), 'token', p.token, 'created_at', p.created_at,
                  'nombre', p.nombre, 'dni', p.dni, 'tel', p.tel,
                  'email', p.email, 'vinculo', p.vinculo, 'total', p.total, 'estado', p.estado, 'estado_at', p.estado_at,
                  'enviado_at', p.enviado_at, 'origen', p.origen, 'nota', p.nota,
                  'mail_compra_at', p.mail_compra_at, 'mail_pagado_at', p.mail_pagado_at, 'mail_error', p.mail_error,
                  'comprobante', exists (select 1 from ent_comprobantes c where c.pedido_id = p.id),
                  'entradas', (select json_agg(json_build_object('id', e.id, 'num', e.num, 'nombre', e.nombre, 'dni', e.dni,
                                 'tipo', e.tipo, 'precio', e.precio, 'ingreso_at', e.ingreso_at) order by e.num)
                               from ent_entradas e where e.pedido_id = p.id))
                order by p.num desc), '[]') from ent_pedidos p));
end $$;

create or replace function ent_admin_tipo(p_pin text, p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p ->> 'id', '')::uuid;
begin
  perform _ent_auth(p_pin, array['admin']);
  if v_id is null then
    insert into ent_tipos (nombre, detalle, precio, cupo, publico, sort)
    values (coalesce(nullif(_ent_txt(p ->> 'nombre', 30), ''), 'Entrada'), _ent_txt(p ->> 'detalle', 60),
            coalesce((p ->> 'precio')::int, 0), nullif(p ->> 'cupo', '')::int, coalesce((p ->> 'publico')::boolean, true),
            coalesce((select max(sort) + 1 from ent_tipos), 0))
    returning id into v_id;
  else
    update ent_tipos set
      nombre = case when p ? 'nombre' and _ent_txt(p ->> 'nombre', 30) <> '' then _ent_txt(p ->> 'nombre', 30) else nombre end,
      detalle = case when p ? 'detalle' then _ent_txt(p ->> 'detalle', 60) else detalle end,
      precio = case when p ? 'precio' then (p ->> 'precio')::int else precio end,
      cupo = case when p ? 'cupo' then nullif(p ->> 'cupo', '')::int else cupo end,
      publico = coalesce((p ->> 'publico')::boolean, publico),
      activo = coalesce((p ->> 'activo')::boolean, activo)
    where id = v_id;
    if not found then raise exception 'Ese tipo de entrada no existe'; end if;
  end if;
  return v_id;
end $$;

create or replace function ent_admin_cargar(p_pin text, p jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare r json;
begin
  perform _ent_auth(p_pin, array['admin']);
  r := _ent_crear_pedido(p, true);
  return (r::jsonb || jsonb_build_object('token', (select token from ent_pedidos where id = (r ->> 'id')::uuid)))::json;
end $$;
