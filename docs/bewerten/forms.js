// Formulare auf den Bewertungsseiten (Spieler + Trainer). Ein persönlicher Link
// für alles: form_portal liefert die Formulare, die für diesen Token gelten.
// Eingebunden über <div id="forms" hidden></div> und FORMS.mount(el).
const FORMS = (() => {
  let host = null;
  let portal = null;
  let photos = {}; // Spielerfotos (rating_media), für die Spieler-Auswahl
  let keep = {};   // Optionen für „Zurück“ (eigene Seite oder eingebettet)

  /** Bereich laden. Standard (eingebettet): ohne Formulare bleibt er ausgeblendet.
   *  opts.standalone = eigene Umfrage-Seite: zeigt Hinweise statt auszublenden. */
  async function mount(el, opts = {}) {
    host = el;
    keep = opts;
    if (!CC.token) {
      if (opts.standalone) CC.message(host, '🔗', 'Link unvollständig', 'Bitte öffne deinen persönlichen Link aus der Nachricht deines Trainers.');
      return;
    }
    try {
      portal = await CC.rpc('form_portal', { p_token: CC.token });
    } catch (e) {
      if (opts.standalone) {
        const ungueltig = /Link ungültig/.test(e.message || '');
        CC.message(host, ungueltig ? '🚫' : '📶', ungueltig ? 'Link ungültig' : 'Keine Verbindung',
          ungueltig ? 'Dieser Link gilt nicht mehr. Lass dir in der App einen neuen erzeugen.' : 'Bitte prüfe dein Internet und lade die Seite neu.');
      }
      return; // Cloud-Stufe fehlt oder offline: eingebettet bleibt der Bereich aus.
    }
    if (!portal || !portal.forms || !portal.forms.length) {
      if (opts.standalone) { CC.message(host, '📋', 'Gerade keine Formulare', 'Im Moment gibt es keine offenen Umfragen oder Wahlen.'); return; }
      host.hidden = true;
      return;
    }
    host.hidden = false;
    showList();
  }

  function statusText(f) {
    if (f.done) return '✓ ausgefüllt' + (f.submitted_at ? ' · ' + CC.fmtDate(f.submitted_at, true) : '');
    if (f.closed) return 'geschlossen';
    return f.deadline ? 'offen · Frist ' + CC.fmtDate(f.deadline, false) : 'offen';
  }

  function showList() {
    const open = portal.forms.filter((f) => !f.done && !f.closed).length;
    host.innerHTML = `<div class="card">
        <h3 class="fh">Formulare${open ? ` <span class="fpill">${open} offen</span>` : ''}</h3>
        ${portal.forms.map((f) => `<button class="frow" data-id="${CC.esc(f.id)}">
            <span class="ftitle">${CC.esc(f.title || 'Formular')}</span>
            <span class="fmeta">${CC.esc(statusText(f))}</span>
          </button>`).join('')}
      </div>`;
    host.querySelectorAll('.frow').forEach((b) => b.addEventListener('click', () => openForm(b.dataset.id)));
  }

  async function openForm(id) {
    host.innerHTML = '<div class="card msg"><p>Lade …</p></div>';
    let d;
    try {
      d = await CC.rpc('form_fill', { p_token: CC.token, p_form: id });
    } catch (e) {
      host.innerHTML = `<div class="card msg"><p>${CC.esc(e.message || 'Formular konnte nicht geladen werden.')}</p>
        <button class="btn" id="fback">Zurück</button></div>`;
      document.getElementById('fback').addEventListener('click', () => mount(host, keep));
      return;
    }
    renderForm(d);
  }

  /** Einzelne Frage als HTML. [a] = bisherige Antwort (Vorbelegung). */
  function questionHtml(q, a, cands) {
    const opts = q.options || [];
    const isChecked = (v) => {
      if (q.type === 'choice') return a === v;
      if (q.type === 'multi' || q.type === 'players') return Array.isArray(a) && a.includes(v);
      if (q.type === 'scale') return a === Number(v);
      if (q.type === 'yesno') return a === (v === 'yes');
      return false;
    };
    let body = '';
    if (q.type === 'choice' || q.type === 'multi') {
      const kind = q.type === 'choice' ? 'radio' : 'checkbox';
      body = opts.map((o) => `<label class="fopt"><input type="${kind}" name="${CC.esc(q.id)}" value="${CC.esc(o)}" ${isChecked(o) ? 'checked' : ''}> ${CC.esc(o)}</label>`).join('');
    } else if (q.type === 'players') {
      body = cands.map((p) => `<label class="fopt fpl"><input type="checkbox" name="${CC.esc(q.id)}" value="${CC.esc(p.id)}" ${isChecked(p.id) ? 'checked' : ''}> ${CC.avatar(p, photos)}<span class="fnm">${CC.esc(p.name)}</span></label>`).join('') ||
        '<p class="fmeta">Keine Spieler im Kader.</p>';
    } else if (q.type === 'scale') {
      body = `<div class="fscale">${[1, 2, 3, 4, 5].map((n) => `<label><input type="radio" name="${CC.esc(q.id)}" value="${n}" ${isChecked(String(n)) ? 'checked' : ''}><span>${n}</span></label>`).join('')}</div>`;
    } else if (q.type === 'yesno') {
      body = `<div class="fscale">
          <label><input type="radio" name="${CC.esc(q.id)}" value="yes" ${isChecked('yes') ? 'checked' : ''}><span>Ja</span></label>
          <label><input type="radio" name="${CC.esc(q.id)}" value="no" ${isChecked('no') ? 'checked' : ''}><span>Nein</span></label>
        </div>`;
    } else if (q.type === 'number') {
      body = `<input class="finput" type="number" step="any" value="${typeof a === 'number' ? a : ''}">`;
    } else if (q.type === 'text') {
      body = `<textarea class="finput" rows="3">${CC.esc(typeof a === 'string' ? a : '')}</textarea>`;
    }
    const hint = q.type === 'players' && q.max_picks > 0 ? `<div class="fmeta">Bis zu ${q.max_picks} Stimmen</div>` : '';
    return `<div class="fq" data-q="${CC.esc(q.id)}" data-type="${CC.esc(q.type)}" data-max="${q.max_picks || 0}">
        <div class="fprompt">${CC.esc(q.prompt || '')}${q.required ? ' <span class="freq">*</span>' : ''}</div>
        ${hint}${body}
      </div>`;
  }

  function renderForm(d) {
    const f = d.form;
    const qs = d.questions || [];
    const ans = d.answers || {};
    const cands = d.candidates || [];
    // Fotos kommen mit den Kandidaten (form_fill, Feld „photo“).
    photos = Object.fromEntries(cands.filter((p) => p.photo).map((p) => [p.id, p.photo]));
    host.innerHTML = `<div class="card">
        <button class="fback" id="fback">← Alle Formulare</button>
        <h3 class="fh">${CC.esc(f.title || 'Formular')}</h3>
        ${f.intro ? `<p class="fintro">${CC.esc(f.intro)}</p>` : ''}
        ${f.deadline ? `<div class="fmeta">Frist ${CC.fmtDate(f.deadline, false)}</div>` : ''}
        ${f.closed ? '<p class="err">Dieses Formular ist geschlossen.</p>' : ''}
        <div id="fqs">${qs.map((q) => questionHtml(q, ans[q.id], cands)).join('')}</div>
        <button class="btn" id="fsend" ${f.closed ? 'disabled' : ''}>Absenden</button>
        <div class="err" id="ferr"></div>
      </div>`;
    document.getElementById('fback').addEventListener('click', () => mount(host, keep));

    // Wahl: nicht mehr Stimmen als erlaubt anklicken.
    host.querySelectorAll('.fq[data-type="players"]').forEach((box) => {
      const max = Number(box.dataset.max) || 0;
      box.addEventListener('change', (e) => {
        if (!max) return;
        const checked = box.querySelectorAll('input:checked');
        if (checked.length > max) {
          e.target.checked = false;
          document.getElementById('ferr').textContent = `Mehr als ${max} Stimmen sind nicht erlaubt.`;
        } else {
          document.getElementById('ferr').textContent = '';
        }
      });
    });

    document.getElementById('fsend').addEventListener('click', () => submit(f.id, qs));
  }

  /** Antworten aus dem Formular einsammeln (leere Felder werden ausgelassen). */
  function collect(qs) {
    const out = {};
    for (const q of qs) {
      const root = host.querySelector(`.fq[data-q="${CSS.escape(q.id)}"]`);
      if (!root) continue;
      if (q.type === 'choice' || q.type === 'scale' || q.type === 'yesno') {
        const c = root.querySelector('input:checked');
        if (!c) continue;
        if (q.type === 'scale') out[q.id] = Number(c.value);
        else if (q.type === 'yesno') out[q.id] = c.value === 'yes';
        else out[q.id] = c.value;
      } else if (q.type === 'multi' || q.type === 'players') {
        const v = [...root.querySelectorAll('input:checked')].map((i) => i.value);
        if (v.length) out[q.id] = v;
      } else if (q.type === 'number') {
        const v = root.querySelector('input').value;
        if (v !== '') out[q.id] = Number(v);
      } else if (q.type === 'text') {
        const v = root.querySelector('textarea').value.trim();
        if (v) out[q.id] = v;
      }
    }
    return out;
  }

  async function submit(formId, qs) {
    const err = document.getElementById('ferr');
    const btn = document.getElementById('fsend');
    err.textContent = '';
    btn.disabled = true;
    try {
      await CC.rpc('form_submit', { p_token: CC.token, p_form: formId, p_answers: collect(qs) });
      host.innerHTML = `<div class="card msg"><p>✓ Danke, deine Antworten sind gespeichert.</p>
        <p class="fmeta">Du kannst das Formular bis zur Frist noch ändern.</p>
        <button class="btn" id="fback">Zurück zur Übersicht</button></div>`;
      document.getElementById('fback').addEventListener('click', () => mount(host, keep));
    } catch (e) {
      err.textContent = e.message || 'Senden fehlgeschlagen – bitte nochmal versuchen.';
      btn.disabled = false;
    }
  }

  return { mount };
})();
