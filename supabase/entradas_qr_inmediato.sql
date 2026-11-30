-- Entradas: el QR se entrega al terminar la compra y vale cuando el club marca "Pagó".
-- Además: mail obligatorio (se manda la entrada en PDF) y portal para recuperar la entrada con apellido + DNI.
-- Se aplica encima de entradas.sql + entradas_grupal.sql.

alter table ent_pedidos add column mail_compra_at timestamptz;   -- mail con la entrada (al comprar)
alter table ent_pedidos add column mail_pagado_at timestamptz;   -- mail "pago confirmado"
alter table ent_pedidos add column mail_error text;

-- La compra exige un mail válido y devuelve el token del link (la página muestra la entrada enseguida).
create or replace function ent_comprar(p jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare r json;
begin
  if coalesce(p ->> 'hp', '') <> '' then -- campo trampa: es un bot
    return json_build_object('num', 0, 'codigo', '', 'total', 0, 'estado', 'pendiente', 'token', '');
  end if;
  if coalesce(p ->> 'email', '') !~ '^\S+@\S+\.\S+$' then
    raise exception 'Poné un mail válido: ahí te mandamos la entrada.';
  end if;
  r := _ent_crear_pedido(p, false);
  return json_build_object('num', r ->> 'num', 'codigo', r ->> 'codigo', 'total', (r ->> 'total')::int,
    'estado', r ->> 'estado', 'token', (select token from ent_pedidos where id = (r ->> 'id')::uuid));
end $$;

-- Sin tildes y en minúsculas, para comparar apellidos.
create function _ent_norm(v text) returns text
language sql immutable set search_path = public as $$
  select lower(translate(coalesce(v, ''), 'ÁÉÍÓÚÜÑáéíóúüñ', 'AEIOUUNaeiouun'))
$$;

-- Portal "recuperar mi entrada": apellido + DNI de cualquier persona de la compra (o de quien compró).
create function ent_recuperar(p_apellido text, p_dni text) returns json
language plpgsql security definer set search_path = public as $$
declare v_ap text := _ent_norm(btrim(p_apellido)); v_dni text := regexp_replace(coalesce(p_dni, ''), '\D', '', 'g'); r json;
begin
  if length(v_ap) < 2 or length(v_dni) not between 6 and 9 then
    raise exception 'Poné tu apellido y tu DNI (sin puntos).';
  end if;
  select coalesce(json_agg(json_build_object('codigo', _ent_codigo(p.num), 'token', p.token, 'estado', p.estado) order by p.num), '[]')
    into r
    from ent_pedidos p
    where p.estado <> 'rechazado'
      and (exists (select 1 from ent_entradas e where e.pedido_id = p.id and e.dni = v_dni
                     and _ent_norm(e.nombre) like '%' || v_ap || '%')
           or (p.dni = v_dni and _ent_norm(p.nombre) like '%' || v_ap || '%'));
  if json_array_length(r) = 0 then
    perform pg_sleep(1); -- frena a quien pruebe DNIs al azar
    raise exception 'No encontramos una entrada con ese apellido y DNI. Revisá los datos o escribile al organizador.';
  end if;
  return r;
end $$;

-- Planilla: "QR" = desde cuándo vale (al marcar Pagó).
create or replace function ent_planilla(p_pin text) returns json
language plpgsql security definer set search_path = public as $$
begin
  perform _ent_auth(p_pin, array['admin']);
  return (select coalesce(json_agg(json_build_object(
      'compra', _ent_codigo(p.num), 'fecha_compra', p.created_at, 'compro', p.nombre, 'whatsapp', p.tel,
      'nombre', e.nombre, 'dni', e.dni, 'tipo', e.tipo, 'precio', e.precio,
      'estado', case p.estado when 'pagado' then 'Pagado' when 'pendiente' then 'Por verificar' else 'Rechazado' end,
      'qr_enviado', case when p.estado = 'pagado' then p.estado_at end,
      'ingreso', e.ingreso_at, 'token', p.token)
    order by p.num, e.num), '[]')
    from ent_pedidos p join ent_entradas e on e.pedido_id = p.id);
end $$;

create or replace function ent_admin_datos(p_pin text) returns json
language plpgsql security definer set search_path = public as $$
begin
  perform _ent_auth(p_pin, array['admin']);
  return json_build_object(
    'settings', (select row_to_json(x) from (select pin_admin, pin_puerta, club, titulo, bajada, fecha, hora, lugar, vestimenta,
                   prefijo, cupo, alias, cbu, titular, whatsapp, ventas_abiertas from ent_settings where id = 1) x),
    'tipos', (select coalesce(json_agg(json_build_object('id', t.id, 'nombre', t.nombre, 'detalle', t.detalle, 'precio', t.precio,
                'cupo', t.cupo, 'activo', t.activo) order by t.sort, t.created_at), '[]') from ent_tipos t where t.activo),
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

-- El panel puede corregir el mail de una compra (para reenviar la entrada).
create function ent_admin_email(p_pin text, p_pedido uuid, p_email text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _ent_auth(p_pin, array['admin']);
  if coalesce(p_email, '') !~ '^\S+@\S+\.\S+$' then raise exception 'Ese mail no es válido.'; end if;
  update ent_pedidos set email = _ent_txt(p_email, 120), mail_compra_at = null, mail_error = null where id = p_pedido;
end $$;

revoke execute on function _ent_norm(text) from public, anon, authenticated;
revoke execute on function ent_recuperar(text, text), ent_admin_email(text, uuid, text) from public, authenticated;
grant execute on function ent_recuperar(text, text), ent_admin_email(text, uuid, text) to anon;
