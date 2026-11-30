// Entrada en PDF (misma estética que la entrada en pantalla). Necesita vendor/jspdf.umd.min.js,
// vendor/qrcode.js y comun.js. Uso: await EntradaPDF.descargar(e) / await EntradaPDF.base64(e),
// con "e" = lo que devuelve ent_entrada (o el mismo formato armado desde el panel).
const EntradaPDF = (() => {
  const W = 100; // mm de ancho (tamaño celular); el alto crece con la cantidad de personas
  const AZUL = [29, 78, 216], NEGRO = [11, 11, 13], PANEL = [22, 23, 27], GRIS = [156, 163, 175], QRC = [10, 17, 48];
  let logo = null;

  async function cargarLogo() {
    if (logo !== null) return logo;
    try {
      const img = new Image();
      img.src = new URL('logo.png', document.baseURI).href;
      await img.decode();
      const c = document.createElement('canvas');
      c.width = img.naturalWidth; c.height = img.naturalHeight;
      c.getContext('2d').drawImage(img, 0, 0);
      logo = c.toDataURL('image/png');
    } catch (err) { logo = ''; }
    return logo;
  }

  const dni = d => String(d || '').replace(/\D/g, '').replace(/\B(?=(\d{3})+(?!\d))/g, '.');

  async function crear(e) {
    const { jsPDF } = window.jspdf;
    const lg = await cargarLogo();
    const pend = e.estado === 'pendiente';
    const as = e.asistentes || [];
    const medir = new jsPDF({ unit: 'mm' }); medir.setFont('helvetica', 'bold'); medir.setFontSize(25);
    const lineasTit = medir.splitTextToSize(String(e.titulo).toUpperCase(), 86).length;
    const H = 128 + lineasTit * 9.5 + (e.bajada ? 12 : 0) + as.length * 12.5 + 80;
    const doc = new jsPDF({ unit: 'mm', format: [W, H] });

    doc.setFillColor(...NEGRO); doc.rect(0, 0, W, H, 'F');
    doc.setFillColor(...AZUL); doc.rect(0, 0, W / 3, 2.5, 'F');
    doc.setFillColor(...GRIS); doc.rect(W * 2 / 3, 0, W / 3, 2.5, 'F');

    let y = 9;
    if (lg) doc.addImage(lg, 'PNG', 7, y - 1, 15, 15);
    doc.setDrawColor(...AZUL); doc.setLineWidth(0.8); doc.line(25, y + 1.5, 25, y + 11.5);
    doc.setTextColor(255, 255, 255); doc.setFont('helvetica', 'bold'); doc.setFontSize(8.5);
    const club = doc.splitTextToSize(String(e.club).toUpperCase(), 56);
    doc.text(club, 28, club.length > 1 ? y + 5.2 : y + 7.5, { charSpace: 0.3 });

    y += 24;
    doc.setFontSize(25);
    const tit = doc.splitTextToSize(String(e.titulo).toUpperCase(), 86);
    doc.text(tit, 7, y); y += tit.length * 9.5 - 3;
    if (e.bajada) {
      doc.setFontSize(8.5);
      const bw = doc.getTextWidth(String(e.bajada).toUpperCase()) + 0.5 * String(e.bajada).length + 6;
      doc.setFillColor(...AZUL); doc.rect(7, y, Math.min(bw, 86), 7, 'F');
      doc.text(String(e.bajada).toUpperCase(), 10, y + 4.8, { charSpace: 0.5 });
      y += 12;
    }
    doc.setDrawColor(42, 43, 49); doc.setLineWidth(0.3); doc.line(7, y, W - 7, y); y += 6;

    doc.setFont('helvetica', 'normal'); doc.setFontSize(6.5); doc.setTextColor(...GRIS);
    doc.text(as.length > 1 ? `ASISTENTES · ${as.length} PERSONAS` : 'ASISTENTE', 7, y, { charSpace: 1.2 }); y += 3;
    as.forEach(a => {
      doc.setFillColor(...PANEL); doc.rect(7, y, 86, 11, 'F');
      doc.setFillColor(...AZUL); doc.rect(7, y, 0.9, 11, 'F');
      doc.setFont('helvetica', 'bold'); doc.setFontSize(10.5); doc.setTextColor(255, 255, 255);
      doc.text(doc.splitTextToSize(String(a.nombre).toUpperCase(), 80)[0], 10.5, y + 4.8);
      doc.setFont('helvetica', 'normal'); doc.setFontSize(8); doc.setTextColor(96, 165, 250);
      doc.text(`${a.tipo} · DNI ${dni(a.dni) || '-'}`, 10.5, y + 8.9);
      y += 12.5;
    });

    y += 1.5;
    const hechos = [['FECHA', e.fecha], ['HORARIO', e.hora], ['LUGAR', e.lugar], ['VESTIMENTA', e.vestimenta]];
    doc.setDrawColor(42, 43, 49); doc.roundedRect(7, y, 86, 24, 2, 2, 'S');
    doc.line(50, y, 50, y + 24); doc.line(7, y + 12, 93, y + 12);
    hechos.forEach(([k, v], i) => {
      const cx = i % 2 ? 71.5 : 28.5, cy = y + (i < 2 ? 0 : 12);
      doc.setFont('helvetica', 'normal'); doc.setFontSize(6); doc.setTextColor(...GRIS);
      doc.text(k, cx, cy + 4.3, { align: 'center', charSpace: 1 });
      doc.setFont('helvetica', 'bold'); doc.setFontSize(9.5); doc.setTextColor(255, 255, 255);
      doc.text(String(v || '').toUpperCase(), cx, cy + 9.3, { align: 'center' });
    });
    y += 30;

    // Corte punteado
    doc.setDrawColor(58, 59, 66); doc.setLineDashPattern([1.5, 1.2], 0); doc.line(7, y, W - 7, y); doc.setLineDashPattern([], 0);
    y += 5;

    // QR
    const boxH = H - y - 15;
    doc.setFillColor(255, 255, 255); doc.roundedRect(7, y, 86, boxH, 3, 3, 'F');
    const q = qrcode(0, 'M'); q.addData(linkEntrada(e.token)); q.make();
    const n = q.getModuleCount(), lado = 60, cel = lado / n, qx = (W - lado) / 2, qy = y + 6;
    doc.setFillColor(...QRC);
    for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) if (q.isDark(r, c)) doc.rect(qx + c * cel, qy + r * cel, cel + 0.02, cel + 0.02, 'F');
    let ty = qy + lado + 5;
    doc.setFont('helvetica', 'normal'); doc.setFontSize(6.5); doc.setTextColor(107, 114, 128);
    doc.text('ENTRADA N°', W / 2, ty, { align: 'center', charSpace: 1.2 }); ty += 8;
    doc.setFont('helvetica', 'bold'); doc.setFontSize(22); doc.setTextColor(...AZUL);
    doc.text(String(e.codigo), W / 2, ty, { align: 'center' }); ty += 5.5;
    doc.setFont('helvetica', 'normal'); doc.setFontSize(8); doc.setTextColor(107, 114, 128);
    doc.text(as.length > 1 ? `Válida para ${as.length} personas · presentar DNI` : 'Personal · presentar DNI', W / 2, ty, { align: 'center' });
    if (pend) {
      ty += 5;
      doc.setTextColor(180, 83, 9); doc.setFont('helvetica', 'bold');
      doc.text('Se activa cuando el club confirme el pago', W / 2, ty, { align: 'center' });
    }

    // Leyenda para recuperarla
    const rec = new URL('recuperar.html', document.baseURI).href.replace(/^https?:\/\//, '');
    doc.setFont('helvetica', 'normal'); doc.setFontSize(7); doc.setTextColor(...GRIS);
    doc.text(['¿Perdiste tu entrada? Recuperala con tu apellido y DNI en', rec], W / 2, H - 6.5, { align: 'center' });

    doc.setProperties({ title: `Entrada ${e.codigo} · ${e.titulo}` });
    return doc;
  }

  return {
    async descargar(e) { (await crear(e)).save(`Entrada ${e.codigo}.pdf`); },
    async base64(e) { return (await crear(e)).output('datauristring').split(',')[1]; },
  };
})();

// Manda la entrada por mail (función de Supabase ent-mail). No frena nada si falla.
async function mandarMail(args) {
  try {
    const r = await fetch(`${ENT.supabaseUrl}/functions/v1/ent-mail`, {
      method: 'POST',
      headers: { apikey: ENT.supabaseKey, 'Content-Type': 'application/json' },
      body: JSON.stringify(args),
    });
    return await r.json();
  } catch (e) { return { ok: false, error: 'Sin conexión' }; }
}
