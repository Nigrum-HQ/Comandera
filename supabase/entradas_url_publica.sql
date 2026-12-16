-- Entradas: dirección pública de las entradas (los links y QR que arma el panel usan esta, se abra desde donde se abra).
-- Se aplica encima de entradas.sql + entradas_grupal.sql + entradas_qr_inmediato.sql + entradas_protocolo.sql.

alter table ent_settings add column url_publica text not null default 'https://sanmiguelrhc.com/entradas/';

create or replace function ent_admin_datos(p_pin text) returns json
language plpgsql security definer set search_path = public as $$
begin
  perform _ent_auth(p_pin, array['admin']);
  return json_build_object(
    'settings', (select row_to_json(x) from (select pin_admin, pin_puerta, club, titulo, bajada, fecha, hora, lugar, vestimenta,
                   prefijo, cupo, alias, cbu, titular, whatsapp, ventas_abiertas, url_publica from ent_settings where id = 1) x),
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

create or replace function ent_admin_guardar(p_pin text, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v_url text := btrim(coalesce(p ->> 'url_publica', ''));
begin
  perform _ent_auth(p_pin, array['admin']);
  if p ? 'pin_admin' and length(coalesce(p ->> 'pin_admin', '')) < 4 then raise exception 'El PIN de admin tiene que tener al menos 4 números.'; end if;
  if p ? 'pin_puerta' and p ->> 'pin_puerta' is not null and p ->> 'pin_puerta' <> '' and length(p ->> 'pin_puerta') < 4 then
    raise exception 'El PIN de puerta tiene que tener al menos 4 números.';
  end if;
  if p ? 'url_publica' then
    if v_url !~ '^https?://' then v_url := 'https://' || v_url; end if;
    if v_url !~ '/$' then v_url := v_url || '/'; end if;
    if v_url !~ '^https?://[a-z0-9.-]+\.[a-z]{2,}(/[^\s"<>]*)?$' then raise exception 'Revisá la dirección pública de las entradas.'; end if;
  end if;
  update ent_settings set
    pin_admin = coalesce(nullif(p ->> 'pin_admin', ''), pin_admin),
    pin_puerta = case when p ? 'pin_puerta' then nullif(p ->> 'pin_puerta', '') else pin_puerta end,
    club = case when p ? 'club' then _ent_txt(p ->> 'club', 80) else club end,
    titulo = case when p ? 'titulo' then _ent_txt(p ->> 'titulo', 60) else titulo end,
    bajada = case when p ? 'bajada' then _ent_txt(p ->> 'bajada', 60) else bajada end,
    fecha = case when p ? 'fecha' then _ent_txt(p ->> 'fecha', 40) else fecha end,
    hora = case when p ? 'hora' then _ent_txt(p ->> 'hora', 20) else hora end,
    lugar = case when p ? 'lugar' then _ent_txt(p ->> 'lugar', 60) else lugar end,
    vestimenta = case when p ? 'vestimenta' then _ent_txt(p ->> 'vestimenta', 40) else vestimenta end,
    prefijo = case when p ? 'prefijo' and _ent_txt(p ->> 'prefijo', 6) <> '' then upper(_ent_txt(p ->> 'prefijo', 6)) else prefijo end,
    cupo = case when p ? 'cupo' then nullif(p ->> 'cupo', '')::int else cupo end,
    alias = case when p ? 'alias' then _ent_txt(p ->> 'alias', 60) else alias end,
    cbu = case when p ? 'cbu' then _ent_txt(p ->> 'cbu', 30) else cbu end,
    titular = case when p ? 'titular' then _ent_txt(p ->> 'titular', 80) else titular end,
    whatsapp = case when p ? 'whatsapp' then regexp_replace(coalesce(p ->> 'whatsapp', ''), '\D', '', 'g') else whatsapp end,
    url_publica = case when p ? 'url_publica' then v_url else url_publica end,
    ventas_abiertas = coalesce((p ->> 'ventas_abiertas')::boolean, ventas_abiertas)
  where id = 1;
exception when check_violation then
  raise exception 'El PIN de puerta tiene que ser distinto al de admin.';
end $$;
