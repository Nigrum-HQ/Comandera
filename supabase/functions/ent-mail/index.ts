// Entradas: manda la entrada por mail (con el PDF adjunto y el link).
//   tipo "compra"     → al terminar la compra (una sola vez por compra). La llama la página de compra.
//   tipo "pagado"     → cuando el club marca "Pagó". La llama el panel con el PIN de admin.
//   tipo "reenviar"   → desde el panel, a pedido (PIN de admin).
// El destinatario sale SIEMPRE de la base (el mail que puso el comprador), nunca del pedido HTTP.
// Secretos (Supabase → Edge Functions → Secrets): RESEND_API_KEY. Opcionales: ENT_MAIL_FROM, ENT_BASE_URL.
import { createClient } from 'npm:@supabase/supabase-js@2';

const BASE = Deno.env.get('ENT_BASE_URL') ?? 'https://sanmiguelrhc.com/entradas/';
const FROM = Deno.env.get('ENT_MAIL_FROM') ?? 'San Miguel RHC <administracion@sanmiguelrhc.com>';
const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'apikey, content-type, authorization, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const json = (b: unknown, status = 200) =>
  new Response(JSON.stringify(b), { status, headers: { ...cors, 'Content-Type': 'application/json' } });
const esc = (s: unknown) => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));

Deno.serve(async req => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return json({ ok: false, error: 'método' }, 405);
  try {
    const { tipo, token, pin, pdf } = await req.json();
    if (!/^[0-9a-f]{32}$/.test(String(token || ''))) return json({ ok: false, error: 'Link inválido' }, 400);
    const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);

    const { data: ped } = await db.from('ent_pedidos')
      .select('id, num, nombre, email, estado, token, total, mail_compra_at').eq('token', token).maybeSingle();
    if (!ped) return json({ ok: false, error: 'La compra no existe' }, 404);
    const { data: s } = await db.from('ent_settings').select('*').eq('id', 1).single();

    if (tipo === 'compra') {
      if (ped.mail_compra_at) return json({ ok: true, ya: true }); // no se reenvía desde la página pública
    } else if (tipo === 'pagado' || tipo === 'reenviar') {
      if (!pin || pin !== s.pin_admin) {
        await new Promise(r => setTimeout(r, 1000));
        return json({ ok: false, error: 'PIN incorrecto' }, 403);
      }
      if (tipo === 'pagado' && ped.estado !== 'pagado') return json({ ok: false, error: 'La compra no está pagada' }, 400);
    } else return json({ ok: false, error: 'tipo' }, 400);

    if (!ped.email) return json({ ok: false, error: 'La compra no tiene mail' });
    const key = Deno.env.get('RESEND_API_KEY');
    if (!key) return json({ ok: false, error: 'Falta configurar el envío de mails (RESEND_API_KEY)' });

    const { data: ents } = await db.from('ent_entradas').select('nombre, dni, tipo').eq('pedido_id', ped.id).order('num');
    const codigo = `${s.prefijo}-${String(ped.num).padStart(3, '0')}`;
    const link = new URL(`e.html?t=${ped.token}`, BASE).href;
    const pagado = ped.estado === 'pagado';
    const nombre = String(ped.nombre).split(' ')[0];

    const filas = (ents ?? []).map(e =>
      `<tr><td style="padding:6px 0;border-bottom:1px solid #eee"><b>${esc(e.nombre)}</b><br><span style="color:#6b7280">${esc(e.tipo)} · DNI ${esc(e.dni)}</span></td></tr>`).join('');
    const html = `<div style="font-family:Arial,Helvetica,sans-serif;max-width:520px;margin:0 auto;color:#16191f">
      <div style="background:#0b0b0d;color:#fff;padding:22px 24px;border-radius:14px 14px 0 0">
        <div style="font-size:12px;letter-spacing:3px;color:#9ca3af">${esc(s.club).toUpperCase()}</div>
        <div style="font-size:26px;font-weight:bold;margin-top:6px">${esc(s.titulo).toUpperCase()}</div>
        <div style="margin-top:6px;color:#cbd5e1">${esc(s.fecha)} · ${esc(s.hora)} · ${esc(s.lugar)} · ${esc(s.vestimenta)}</div>
      </div>
      <div style="border:1px solid #e5e7eb;border-top:0;padding:22px 24px;border-radius:0 0 14px 14px">
        <p style="margin:0 0 12px">¡Hola ${esc(nombre)}! ${pagado
          ? '<b>Tu pago está confirmado:</b> tu entrada ya es válida.'
          : 'Recibimos tu compra. Esta es tu entrada: <b>se activa cuando confirmemos la transferencia</b> (el mismo QR, no hace falta que te mandemos otro).'}</p>
        <p style="margin:0 0 4px;color:#6b7280;font-size:13px">ENTRADA N°</p>
        <p style="margin:0 0 14px;font-size:24px;font-weight:bold;color:#1d4ed8">${esc(codigo)}</p>
        <table style="width:100%;border-collapse:collapse;font-size:14px">${filas}</table>
        <p style="margin:20px 0"><a href="${link}" style="background:#001392;color:#fff;padding:14px 20px;border-radius:12px;text-decoration:none;font-weight:bold;display:inline-block">Ver mi entrada con QR</a></p>
        <p style="margin:0 0 12px;color:#6b7280;font-size:13px">Te adjuntamos la entrada en PDF. En la puerta mostrá el QR (en el celular o impreso) y el DNI de cada persona.</p>
        <p style="margin:0;padding:12px 14px;background:#f2f2f7;border-radius:10px;font-size:13px">¿Perdiste tu entrada? Recuperala con tu apellido y DNI en
        <a href="${new URL('recuperar.html', BASE).href}" style="color:#001392;font-weight:bold">${esc(new URL('recuperar.html', BASE).href.replace(/^https?:\/\//, ''))}</a></p>
      </div></div>`;

    const attachments: { filename: string; content: string }[] = [];
    if (typeof pdf === 'string' && pdf.startsWith('JVBER') && pdf.length < 3_000_000) {
      attachments.push({ filename: `Entrada ${codigo}.pdf`, content: pdf });
    }
    const r = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        from: FROM, to: [ped.email], reply_to: 'administracion@sanmiguelrhc.com',
        subject: pagado ? `✓ Pago confirmado · Entrada ${codigo} · ${s.titulo}` : `Tu entrada ${codigo} · ${s.titulo}`,
        html, attachments,
      }),
    });
    const out = await r.json().catch(() => ({}));
    if (!r.ok) {
      await db.from('ent_pedidos').update({ mail_error: String(out?.message ?? r.status).slice(0, 300) }).eq('id', ped.id);
      return json({ ok: false, error: 'No se pudo mandar el mail' });
    }
    const campo = tipo === 'pagado' ? 'mail_pagado_at' : 'mail_compra_at';
    await db.from('ent_pedidos').update({ [campo]: new Date().toISOString(), mail_error: null }).eq('id', ped.id);
    return json({ ok: true });
  } catch (e) {
    return json({ ok: false, error: String((e as Error).message ?? e) }, 500);
  }
});
